# Smart Accounts Reference

Passkey-authenticated smart accounts on Stellar using OpenZeppelin Soroban contracts. Core production API: kit setup, wallet creation, connection, transactions, signer types, credentials, the external-signer manager, events, and the indexer.

All examples assume `import stellarsdk`.

Standard import:

```swift
import stellarsdk
```

Every smart-account operation runs in an `async` context and most are `throws`. The kit, its operations modules, and several collaborators are reference types; `OZExternalSignerManager` and every `OZStorageAdapter` implementation (`OZInMemoryStorageAdapter`, `OZUserDefaultsStorageAdapter`, `OZKeychainStorageAdapter`) are Swift `actor`s, so direct calls require `await` even for synchronous-looking methods.

Related references:

- [Context Rules, Policies, and Multi-Signer](./smart_accounts_policies.md) — signer management on context rules, context rules, policies, multi-signer ceremonies.
- [WebAuthn Setup](./smart_accounts_webauthn.md) — `WebAuthnProvider` implementations on iOS / macOS, `OZStorageAdapter` (Keychain / UserDefaults), allow-credential handling.

## Table of Contents

- [Overview](#overview)
- [Installation](#installation)
- [Configuration](#configuration)
- [Kit Lifecycle](#kit-lifecycle)
- [Creating a Wallet](#creating-a-wallet)
- [Connecting to a Wallet](#connecting-to-a-wallet)
- [Standalone Passkey Authentication](#standalone-passkey-authentication)
- [Signer Types](#signer-types)
- [Transactions](#transactions)
- [Credential Management](#credential-management)
- [External Signer Manager](#external-signer-manager)
- [Events](#events)
- [Indexer](#indexer)
- [Deterministic Address Derivation](#deterministic-address-derivation)
- [Deployer Details](#deployer-details)
- [Error Handling](#error-handling)
- [Contract Limits](#contract-limits)

---

## Overview

A smart account is a Soroban contract whose authorization logic lives on-chain. Instead of a classical Stellar account secured by an Ed25519 secret key, the smart-account contract verifies signatures against configured signers and applies context rules and policies.

Supported signer types:

- **WebAuthn passkey** (secp256r1) verified by an on-chain verifier contract.
- **Delegated** Stellar account (`G…`) using Soroban's native `require_auth` (see [OZDelegatedSigner](#ozdelegatedsigner)).
- **Ed25519** external signer verified by a verifier contract.

Architecture. `OZSmartAccountKit.create(config:)` is the single entry point. The kit exposes the operations modules and per-domain managers as properties:

- `walletOperations` (`OZWalletOperations`)
- `transactionOperations` (`OZTransactionOperations`)
- `signerManager` (`OZSignerManager`)
- `policyManager` (`OZPolicyManager`)
- `contextRuleManager` (`OZContextRuleManager`)
- `credentialManager` (`OZCredentialManager`)
- `multiSignerManager` (`OZMultiSignerManager`)
- `externalSigners` (`OZExternalSignerManager`, non-optional actor)
- `events` (`OZSmartAccountEventEmitter`)

The config carries two platform adapters — a `WebAuthnProvider` and an `OZStorageAdapter` — plus two optional external-signer adapters: `OZExternalWalletAdapter` (`externalWallet`) for `G…` custody, and `OZExternalEd25519SignerAdapter` (`externalEd25519Adapter`) for Ed25519 custody. Internally the kit owns a `SorobanServer` (RPC), an optional `OZRelayerClient` (fee sponsoring), and an optional `OZIndexerClient` (credential lookup).

The `contextRuleManager` and `credentialManager` properties return the concrete manager types directly.

---

## Installation

Smart accounts ship in the main `stellarsdk` module. A single import exposes every public symbol on this page:

```swift
import stellarsdk
```

Public types live under two source areas: a protocol-agnostic `core` layer (signer types, errors, `WebAuthnProvider`, utilities) and an OpenZeppelin-specific `oz` layer (kit, managers, config, results). Both are part of the same module — no separate import is required.

---

## Configuration

`OZSmartAccountConfig` is a struct with four required fields and several optional ones. Its initializer is `throws`: it validates inputs and throws `SmartAccountConfigurationException` on invalid values.

### Required fields

| Field | Type | Description |
|-------|------|-------------|
| `rpcUrl` | `String` | Soroban RPC endpoint URL |
| `networkPassphrase` | `String` | Stellar network passphrase (testnet or mainnet) |
| `accountWasmHash` | `String` | SHA-256 hash (**hex**, 64 chars) of the smart-account WASM |
| `webauthnVerifierAddress` | `String` | `C…` address of the deployed WebAuthn verifier contract |

```swift
// WRONG: accountWasmHash: "YWJjMTIzZGVm..." — base64 is NOT accepted
// CORRECT: accountWasmHash must be a 64-character hex string ([0-9a-fA-F]{64}).
//          The initializer throws SmartAccountConfigurationException.InvalidConfig otherwise.
// WRONG: webauthnVerifierAddress: "GA7Q..." — must be a C-address, not a G-address
// CORRECT: webauthnVerifierAddress: "CB26VN37..." — validated via isValidContractId()
```

### Optional fields

| Field | Type | Default | Notes |
|-------|------|---------|-------|
| `deployerKeypair` | `KeyPair?` | `nil` | `nil` together with a `nil` `deployerSigner` means use the default deterministic deployer |
| `deployerSigner` | `OZDeployerSigner?` | `nil` | Signs the deployment authorization of your own deployer account whose secret key stays on your backend. Excludes `deployerKeypair`. See [Deployer signer](#deployer-signer) |
| `sessionExpiryMs` | `Int64` | `604_800_000` (7 days) | How long `connectWallet()` without `credentialId` can restore the session, counted from the connect or restore that saved it |
| `signatureExpirationLedgers` | `Int` | `StellarProtocolConstants.ledgersPerHour` (~1 h) | Auth-entry expiration in ledgers. Replay-protection window — consider shortening for high-value transfers. Must be `>= 1`. No client-side upper bound; the host enforces the network `maxEntryTTL` (CAP-0046-11) at submission. |
| `timeoutInSeconds` | `Int` | `30` | Transaction TimeBounds window in seconds (`max_time = now + N`; `0` = no expiry). Must be `>= 0` |
| `relayerUrl` | `String?` | `nil` | Enables a fee-sponsoring relayer. Required to submit with the default deployer or a `deployerSigner` |
| `indexerUrl` | `String?` | `nil` | Indexer a passkey connect reads for a wallet's creation transaction only when this device neither approved the wallet nor added the passkey to it, and no creation hash stored with the credential is confirmed through the RPC or Horizon. This device approved a wallet for a passkey when that passkey's stored credential records that this device verified the wallet's creation and the passkey. Its lookups list unverified candidates. `nil` uses the testnet or mainnet default. A URL without HTTPS (or `http://localhost`) or host throws `InvalidConfig` |
| `webauthnProvider` | `WebAuthnProvider?` | `nil` | Platform passkey implementation |
| `storage` | `OZStorageAdapter` | `OZInMemoryStorageAdapter()` | Credential/session persistence. The default is tests-only — see warning below |
| `externalWallet` | `OZExternalWalletAdapter?` | `nil` | `G…` wallet adapter (adapter custody) injected into `externalSigners` |
| `externalEd25519Adapter` | `OZExternalEd25519SignerAdapter?` | `nil` | Ed25519 adapter (adapter custody) injected into `externalSigners` |
| `maxContextRuleScanId` | `UInt32` | `50` | Highest context-rule ID to scan when listing |
| `useUpgradedAuth` | `Bool` | `true` | Credential arm for the kit's internal simulations and the `fundWallet` source-account conversion (`true` = protocol-27 `ADDRESS_V2`). `false` is the legacy opt-out for relayers that parse auth XDR with pre-protocol-27 schemas. Does NOT affect delegated wallet entries |
| `useUpgradedAuthForWalletSigners` | `Bool` | `true` | Credential arm for delegated external-wallet auth entries (`OZSelectedSigner.wallet`). `false` is the legacy opt-out for wallet software that cannot sign the address-bound preimage. Independent of `useUpgradedAuth` |
| `authDigestSchemes` | `[String: OZAuthDigestScheme]` | `[:]` | Account WASM hash (64 hex chars, any case) to the digest its `__check_auth` checks. An entry overrides the built-in table of three builds (see [Accepted account code](#accepted-account-code)). Every hash in `acceptedWasmHashes` needs a scheme from one of the two. With a wrong scheme the contract rejects every authorization after the signers have signed. Throws `SmartAccountConfigurationException.InvalidConfig` for a key that is not 64 hex chars, or for two case variants of one key with different schemes |
| `acceptedWasmHashes` | `[String]?` | `nil` (`accountWasmHash` alone) | Account builds the kit connects to and signs for, as WASM hashes (64 hex chars, any case). The property holds the applied list: lowercase, without duplicates, in list order. Throws `SmartAccountConfigurationException.InvalidConfig` for an empty list, an entry that is not 64 hex chars, a list without `accountWasmHash`, or a hash without a digest scheme. See [Accepted account code](#accepted-account-code) |
| `acceptedDeployers` | `[String]` | `[]` | Deployer accounts (`G…`) besides the configured deployer whose wallets a passkey connect accepts, such as a former deployer |
| `acceptedBirthWasmHashes` | `[String]?` | `nil` (`accountWasmHash` alone) | Account builds a wallet may have been created with; a list must contain `accountWasmHash` |
| `acceptedPolicySets` | `[[String: SCValXDR]]` | `[]` | Policy maps a wallet may have been created with besides `defaultPolicies`, keyed by policy contract address |
| `horizonUrl` | `OZHorizonUrl` | `.networkDefault` | Horizon a passkey connect reads a wallet's creation transaction from when the transaction is older than the RPC's history: `.networkDefault` (SDF Horizon on testnet and mainnet), `.disabled`, or `.custom` with an HTTPS or `http://localhost` URL |

> **The default `OZInMemoryStorageAdapter` is tests-only.** It holds credentials in process memory; they are lost when the process exits, and the on-chain smart account becomes unreachable. Production apps pass a persistent adapter (`OZKeychainStorageAdapter` on Apple platforms). See [smart_accounts_webauthn.md](./smart_accounts_webauthn.md).

### Initializer construction (primary path)

The direct throwing memberwise initializer is the idiomatic in-app path. It is the single place that surfaces every optional field — including `relayerUrl`, `indexerUrl`, `externalWallet`, `externalEd25519Adapter`, and `maxContextRuleScanId`. It `throws SmartAccountConfigurationException` on invalid input.

```swift
import stellarsdk

// myWebAuthnProvider, myWalletAdapter, myEd25519Adapter, myHardwareAdapter: your adapter implementations
// accountWasmHash: a build that checks the legacy digest and is not in the built-in table,
// so authDigestSchemes maps it
let config = try OZSmartAccountConfig(
    rpcUrl: "https://soroban-testnet.stellar.org",
    networkPassphrase: Network.testnet.passphrase,
    accountWasmHash: "86b49fe03f7df0ad1c2a28bd8361b923ab57096e09f397f92f0c00ae3bd06d28",
    webauthnVerifierAddress: "CB26VN37RCVNTHJZDEPK6IRO2MMTS3Z2IEO5JD5BINY2OOJ5KKJG7NKY",
    relayerUrl: "https://relayer.example.com",        // fee-sponsoring relayer; required to submit with the default deployer
    indexerUrl: "https://indexer.example.com",        // optional: testnet/mainnet default; names creation transactions
    webauthnProvider: myWebAuthnProvider,             // required for createWallet / transfer
    storage: OZKeychainStorageAdapter(),                // use persistent storage in production
    externalWallet: myWalletAdapter,                  // optional: G… adapter custody
    externalEd25519Adapter: myEd25519Adapter,         // optional: Ed25519 adapter custody
    maxContextRuleScanId: 50,                         // optional: highest context-rule ID to scan
    useUpgradedAuth: true,                            // default: ADDRESS_V2 for simulations + fundWallet
    useUpgradedAuthForWalletSigners: true,            // default: ADDRESS_V2 for delegated wallet entries
    authDigestSchemes: ["86b49fe03f7df0ad1c2a28bd8361b923ab57096e09f397f92f0c00ae3bd06d28": .legacyConcat]
)
```

### Builder alternative

`OZSmartAccountConfig.builder(...)` is a fluent alternative — `build()` calls the same validated, throwing initializer. Use it when chaining reads more clearly than a long argument list.

```swift
import stellarsdk

// myWebAuthnProvider: your WebAuthnProvider implementation
let config = try OZSmartAccountConfig.builder(
    rpcUrl: "https://soroban-testnet.stellar.org",
    networkPassphrase: Network.testnet.passphrase,
    accountWasmHash: "86b49fe03f7df0ad1c2a28bd8361b923ab57096e09f397f92f0c00ae3bd06d28",
    webauthnVerifierAddress: "CB26VN37RCVNTHJZDEPK6IRO2MMTS3Z2IEO5JD5BINY2OOJ5KKJG7NKY"
)
    .authDigestSchemes(["86b49fe03f7df0ad1c2a28bd8361b923ab57096e09f397f92f0c00ae3bd06d28": .legacyConcat])
    .webauthnProvider(myWebAuthnProvider)
    .storage(OZKeychainStorageAdapter())
    .relayerUrl("https://relayer.example.com")
    .build()
```

Legacy compatibility setters (both default to `true`; set `false` only for pre-protocol-27 peers):

- `.useUpgradedAuth(false)` — the relayer parses submitted auth XDR with pre-protocol-27 schemas. Affects the kit's internal simulations and the `fundWallet` source-account conversion only.
- `.useUpgradedAuthForWalletSigners(false)` — the wallet software cannot sign the address-bound preimage type. Affects delegated external-wallet entries only.

### createDefaultDeployer

The deterministic default deployer is a static factory:

```swift
// async because it derives a keypair via SHA-256 + Ed25519 seed derivation
let defaultDeployer: KeyPair = try await OZSmartAccountConfig.createDefaultDeployer()
print(defaultDeployer.accountId)   // always the same G-address
```

When `deployerKeypair` and `deployerSigner` are `nil`, this default is used automatically. See [Deployer Details](#deployer-details).

### Accepted account code

The WASM hash of a smart account's instance names the code it runs. The kit signs with that code's digest scheme and trusts its `__check_auth`, so it connects to and signs for only the builds in `acceptedWasmHashes`. The default is `accountWasmHash` alone; an explicit list contains `accountWasmHash`. A connect to an existing wallet that runs other code fails before the kit connects, and the kit asks no signer for such a wallet.

Every accepted hash, `accountWasmHash` included, needs a digest scheme: from the built-in table or from `authDigestSchemes`. There is no default scheme.

| WASM hash | Build | Scheme |
|-----------|-------|--------|
| `1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a` | stellar-contracts 1e513890 | `.legacyConcat` |
| `203e2970d9fed24fb5fca2e0aeebb3c1e4648b76dd6601567178e6474c9fec6f` | stellar-accounts 0.7.3 | `.legacyConcat` |
| `c514d35ea67eaea9bfc1fb3327854c0c06111bc1ddebd4fe217c504c1004b9e1` | stellar-accounts 0.8.0 | `.preimageV1` |

```swift
import stellarsdk

// WRONG: acceptedWasmHashes lists 86b49fe0... without an authDigestSchemes entry. The initializer throws
//        SmartAccountConfigurationException.InvalidConfig with "Invalid configuration: acceptedWasmHashes
//        entry <hash in lowercase> has no digest scheme; add it to authDigestSchemes"
// CORRECT: map every listed build that the built-in table lacks
let config = try OZSmartAccountConfig(
    rpcUrl: "https://soroban-testnet.stellar.org",
    networkPassphrase: Network.testnet.passphrase,
    accountWasmHash: "c514d35ea67eaea9bfc1fb3327854c0c06111bc1ddebd4fe217c504c1004b9e1",  // built in: .preimageV1
    webauthnVerifierAddress: "CB26VN37RCVNTHJZDEPK6IRO2MMTS3Z2IEO5JD5BINY2OOJ5KKJG7NKY",
    authDigestSchemes: ["86b49fe03f7df0ad1c2a28bd8361b923ab57096e09f397f92f0c00ae3bd06d28": .legacyConcat],
    acceptedWasmHashes: [
        "c514d35ea67eaea9bfc1fb3327854c0c06111bc1ddebd4fe217c504c1004b9e1",  // the build createWallet deploys
        "86b49fe03f7df0ad1c2a28bd8361b923ab57096e09f397f92f0c00ae3bd06d28"   // wallets that still run an earlier build
    ],
    // Every passkey connect also checks the build a wallet was created with: the build stored
    // with the credential for a wallet this device approved or added the passkey to, otherwise
    // the one in the creation transaction. Wallets created with the earlier build need its hash here.
    acceptedBirthWasmHashes: [
        "c514d35ea67eaea9bfc1fb3327854c0c06111bc1ddebd4fe217c504c1004b9e1",
        "86b49fe03f7df0ad1c2a28bd8361b923ab57096e09f397f92f0c00ae3bd06d28"
    ]
)
```

A refused wallet throws `SmartAccountWalletException.CodeNotAccepted` (code 2005). Do not retry: show the user that the wallet runs code the app does not know. If you upgraded the wallets on purpose, add the hash from `actualWasmHash` to `acceptedWasmHashes` and map an own build in `authDigestSchemes`.

```swift
import stellarsdk

// kit: an OZSmartAccountKit whose config has a webauthnProvider (see the initializer example)
do {
    _ = try await kit.walletOperations.connectWallet(options: OZConnectWalletOptions(prompt: true))
} catch let e as SmartAccountWalletException.CodeNotAccepted {
    // Not retryable. actualWasmHash is nil when the account runs no WASM code.
    print("Wallet code not accepted: \(e.actualWasmHash ?? "no WASM code")")
}
```

---

## Kit Lifecycle

### Create the kit

`OZSmartAccountKit.create(config:)` is synchronous — it wires collaborators and returns immediately. It does not load sessions or perform any network call. Create the kit **once** for the app's lifetime and keep it alive; do not recreate it per connect. `disconnect()` is the per-session teardown; `close()` is only for final shutdown / replacing the kit.

```swift
let kit = OZSmartAccountKit.create(config: config)
```

### Connection state

The kit exposes synchronous read-only properties reflecting in-memory state only:

```swift
let connected: Bool      = kit.isConnected    // true when a contract is bound (credential optional)
let headless: Bool       = kit.isHeadless     // true for a connectToContract connection (no passkey)
let credId: String?      = kit.credentialId   // Base64URL, no padding; nil for a headless connection
let contractId: String?  = kit.contractId     // C-address (56 chars)
```

After an app restart `isConnected` is always `false`. Call `kit.walletOperations.connectWallet()` to restore the session from storage.

### Disconnect (per-session teardown)

Clears in-memory connection state and the stored session, then emits `walletDisconnected`. It does **not** tear down the kit: event subscriptions on `events`, the external-signer manager, and every manager stay usable, so the same kit handles the next `connectWallet`. Stored credentials remain so the user can reconnect later. Safe to call when nothing is connected.

```swift
try await kit.disconnect()   // ends the session; kit stays alive for the next connect
```

### Close (final shutdown only)

`close()` is for final shutdown or replacing the kit, not for ending a session. It releases the HTTP resources the kit owns (Soroban RPC, indexer, relayer) and removes every listener on `events`. It does not clear session state — call `disconnect()` first when an active session is open. `close()` is idempotent.

After `close()`, accessing the operations/manager properties (`walletOperations`, `transactionOperations`, `signerManager`, `policyManager`, `contextRuleManager`, `credentialManager`, `multiSignerManager`) **traps** — the kit nils its strong references to break the retain cycle. `externalSigners` and the config remain valid.

```swift
// WRONG: read kit.transactionOperations after `await kit.close()` — runtime trap
// CORRECT: call close() last; do not touch managers afterward
let kit = OZSmartAccountKit.create(config: config)
do {
    // ... use kit.walletOperations, kit.transactionOperations, etc.
    try await kit.disconnect()
}
await kit.close()   // close() is not throwing; managers must not be accessed after this
```

---

## Creating a Wallet

`walletOperations.createWallet(...)` runs a WebAuthn registration ceremony, derives a deterministic contract address, and optionally deploys the smart-account contract. Policies for the Default rule can be installed at deploy via the `policies` parameter or `OZSmartAccountConfig.defaultPolicies`; see [Context Rules, Policies, and Multi-Signer](./smart_accounts_policies.md).

> **Account-loss risk — add a backup signer before funding.** A freshly created wallet has exactly one signer: the passkey on the device that ran `createWallet`. If that device is lost, wiped, or the OS resets the authenticator (with iCloud passkey sync unavailable), the account and any funds it holds become permanently inaccessible. Before funding a production wallet, add at least one backup signer — see [Signer Management in smart_accounts_policies.md](./smart_accounts_policies.md).

### Signature

```swift
public func createWallet(
    userName: String = "Smart Account User",
    autoSubmit: Bool = false,
    autoFund: Bool = false,
    nativeTokenContract: String? = nil,
    forceMethod: OZSubmissionMethod? = nil
) async throws -> OZCreateWalletResult
```

### OZCreateWalletResult

```swift
public struct OZCreateWalletResult {
    public let credentialId: String         // Base64URL, no padding
    public let contractId: String           // deterministic C-address
    public let publicKey: Data              // 65 bytes, uncompressed secp256r1
    public let signedTransactionXdr: String?               // custom deployerKeypair only
    public let relayerPayload: OZRelayerDeploymentPayload? // shared default deployer or deployerSigner only
    public let fundResult: OZFundWalletResult?             // set when autoFund ran
    public let transactionHash: String?     // nil unless autoSubmit succeeded
    public let nickname: String?
    public let sessionSaveError: SmartAccountStorageException? // WriteFailed of the session save, else nil
}
```

A custom `deployerKeypair` signs the deploy transaction (`signedTransactionXdr`). The shared default deployer, or a `deployerSigner` for your deployer, signs only the authorization entry of the wallet creation: `relayerPayload` holds the host function (`func`) and that entry (`auth`) as base64 XDR. To submit yourself, pass the `forceMethod` of your route to the call (a custom deployer's fee depends on it). Wrap `signedTransactionXdr` in `Transaction(envelopeXdr:)` for `SorobanServer.sendTransaction`, or decode it to `TransactionEnvelopeXDR` for `sendXdr`. For `send(hostFunction:authEntries:)`, decode `func` and each `auth` value to `HostFunctionXDR` and `SorobanAuthorizationEntryXDR`. `fundResult` (`OZFundWalletResult`) holds `success`, the funded `amount`, the funding `transactionHash`, and the `error`. When the session save after the confirmed creation throws `SmartAccountStorageException.WriteFailed`, the call still funds with `autoFund` and returns, and `sessionSaveError` holds that error; an adapter error that is not a `SmartAccountStorageException` arrives there as `WriteFailed` with the adapter error as `cause`. A failed approval write, a `ReadFailed` of the save and a cancellation still throw. A non-nil `sessionSaveError` means the session was not confirmed as saved: the wallet stays usable in this process, but the next app start may not restore it by itself.

```swift
// WRONG: wallet.transactionHash is always set — it is nil when autoSubmit == false
// CORRECT: transactionHash only after a successful autoSubmit
// WRONG: wallet.publicKey.count == 32 — that is Ed25519, not secp256r1
// CORRECT: wallet.publicKey.count == 65 (0x04 prefix + 32-byte X + 32-byte Y)
```

### autoSubmit vs autoFund

| Flag | Meaning |
|------|---------|
| `autoSubmit` | Submit the deployment immediately and connect the kit to the new wallet once the network confirms it. With the shared default deployer or a `deployerSigner` it needs a relayer: without one, or with `forceMethod: .rpc`, it throws `SubmissionFailed` (5003) before the passkey prompt. When `false`, `transactionHash` and `fundResult` are `nil`, and the kit keeps its previous connection: submit later with `deployPendingCredential(...)`, or submit the deployment yourself and connect by credential ID (see [Create-then-deploy-later](#create-then-deploy-later)). |
| `autoFund` | After deploy, fund the new smart account via Friendbot (**testnet only**). Whenever `autoFund == true` you must pass a non-`nil` `nativeTokenContract` or the call throws `SmartAccountValidationException.InvalidInput`; once `webauthnProvider` is set this is the first validation, thrown before the WebAuthn ceremony or any network call. Funding only runs when `autoSubmit == true`; with `autoSubmit: false` the funding step is skipped (nothing is deployed yet). A funding failure does not throw: the call returns the wallet with the error in `fundResult`, connected; fund again with `fundWallet`. |

Production coupling rule: drive `autoFund` from `autoSubmit` (you can only fund what you deploy), and pass `nativeTokenContract` ONLY when funding — `nil` otherwise:

```swift
let autoFund = autoSubmit
let wallet = try await kit.walletOperations.createWallet(
    userName: "Alice",
    autoSubmit: autoSubmit,
    autoFund: autoFund,
    nativeTokenContract: autoFund ? nativeTokenContractCAddress : nil
)
```

```swift
// WRONG: createWallet(autoFund: true) — nativeTokenContract is required when autoFund is true
//        Throws SmartAccountValidationException.InvalidInput before any WebAuthn or network side effect.
// CORRECT:
let wallet = try await kit.walletOperations.createWallet(
    userName: "Alice",
    autoSubmit: true,
    autoFund: true,
    nativeTokenContract: "CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC"
)
```

### Basic example

```swift
// Create and deploy in one call
let wallet = try await kit.walletOperations.createWallet(
    userName: "Alice",
    autoSubmit: true
)
print("Contract:    \(wallet.contractId)")
print("Credential:  \(wallet.credentialId)")
print("Deploy hash: \(wallet.transactionHash ?? "<not submitted>")")
```

### Create-then-deploy-later

```swift
// Step 1: register the credential and build the signed deployment without submitting.
let wallet = try await kit.walletOperations.createWallet(
    userName: "Alice",
    autoSubmit: false
)
// wallet.signedTransactionXdr or wallet.relayerPayload is populated; wallet.transactionHash is nil.
// The credential is stored with deploymentStatus == .pending.

// Step 2: submit later via deployPendingCredential, keyed by the stored credential.
let deploy = try await kit.walletOperations.deployPendingCredential(
    credentialId: wallet.credentialId,
    autoSubmit: true
)
print("Deployed: \(deploy.contractId), tx: \(deploy.transactionHash ?? "")")
```

A call with `autoSubmit: false` neither connects the kit, nor emits `walletConnected`, nor saves a session: the kit keeps its previous connection and session, or stays disconnected. `deployPendingCredential(autoSubmit: true)` in step 2 connects once the network confirms the deployment. To submit the deployment yourself ([OZCreateWalletResult](#ozcreatewalletresult)), wait for the confirmation and connect by credential ID:

```swift
// kit: an OZSmartAccountKit from OZSmartAccountKit.create(config:) (see setup)
// wallet: the OZCreateWalletResult of createWallet(autoSubmit: false) above, whose
// deployment your own RPC or relayer client submitted and the network confirmed.
let cm = kit.credentialManager

// Read the new wallet's stored credential; the connect keeps it and stores it as approved.
let newCredential: OZStoredCredential? = try await cm.getCredential(credentialId: wallet.credentialId)
print("Nickname: \(newCredential?.nickname ?? "<none>")")

// The stored credential supplies the contract address. The connect prompts for the passkey and
// verifies the wallet's creation by the stored hash or the creation transaction the indexer names.
_ = try await kit.walletOperations.connectWallet(
    options: OZConnectWalletOptions(credentialId: wallet.credentialId)
)
// The kit is connected to wallet.contractId and saved its session; fundWallet and transfers use it.
```

```swift
// WRONG: cm.getForConnectedWallet() right after createWallet(autoSubmit: false)
//        returns the credentials of the wallet the kit was connected to before, or [].
// CORRECT: cm.getCredential(credentialId: wallet.credentialId)
// WRONG: kit.walletOperations.connectWallet() without options after your own submission
//        restores the saved session of the previous wallet, or returns nil.
// CORRECT: connectWallet(options: OZConnectWalletOptions(credentialId: wallet.credentialId))
// WRONG: fundWallet(nativeTokenContract:) before that connect
//        funds the previous wallet, or throws SmartAccountWalletException.NotConnected.
// CORRECT: fundWallet(nativeTokenContract:) after that connect
```

### Create, deploy, and fund on testnet

With the default deployer, `createWallet(autoSubmit: true)` needs a configured `relayerUrl`. Without a relayer, set your own `deployerKeypair` and fund its account with Friendbot first on a fresh testnet. Every deployer must exist as an account before the deployment; the default deployer's account exists on testnet and mainnet.

```swift
// deployer: the KeyPair set as deployerKeypair in config
let server = SorobanServer(endpoint: config.rpcUrl)
let accountResponse = await server.getAccount(accountId: deployer.accountId)
if case .failure = accountResponse {
    // Deployer not on-chain yet: fund it via the testnet Friendbot.
    let sdk = StellarSDK.testNet()
    _ = await sdk.accounts.createTestAccount(accountId: deployer.accountId)
    try await Task.sleep(nanoseconds: 5_000_000_000)   // allow propagation
}

let wallet = try await kit.walletOperations.createWallet(
    userName: "Alice",
    autoSubmit: true,
    autoFund: true,
    nativeTokenContract: "CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC"
)
```

### deployPendingCredential

```swift
public func deployPendingCredential(
    credentialId: String,
    autoSubmit: Bool = true,
    autoFund: Bool = false,
    nativeTokenContract: String? = nil,
    forceMethod: OZSubmissionMethod? = nil,
    policies: [String: SCValXDR]? = nil
) async throws -> OZDeployPendingResult

public struct OZDeployPendingResult {
    public let contractId: String
    public let signedTransactionXdr: String?               // as in OZCreateWalletResult
    public let relayerPayload: OZRelayerDeploymentPayload?
    public let fundResult: OZFundWalletResult?
    public let transactionHash: String?   // nil when autoSubmit == false
    public let sessionSaveError: SmartAccountStorageException? // as in OZCreateWalletResult
}
```

The credential must already exist in storage with a valid `publicKey` (created by a prior `createWallet(autoSubmit: false)` or a failed creation). A `.deployed` credential, one with a `contextRuleId`, and one whose stored `contractId` differs from the address derived from the configured deployer throw `SmartAccountCredentialException.Invalid`. A credential without a `contractId` deploys at the derived address. With `autoSubmit: true` the call connects the kit once the network confirms the deployment, and the confirmed creation stores the credential as approved (see [Credential lifecycle](#credential-lifecycle)). With `autoSubmit: false` it returns the signed deployment like `createWallet(autoSubmit: false)`, and the kit's connection and session stay as they are. The credential keeps its stored status and `deploymentError`, so a `failed` credential stays `failed` with the error of the earlier attempt. After the network confirms your own submission, `connectWallet(options: OZConnectWalletOptions(credentialId:))` connects to the wallet whether the credential is `pending` or `failed` (see [Contract lookup](#contract-lookup)).

### Failures

`createWallet` and `deployPendingCredential` throw from `WebAuthnException`, `SmartAccountValidationException`, `SmartAccountTransactionException`, `SmartAccountCredentialException`, or `SmartAccountStorageException`, and throw Swift's `CancellationError` when the app cancels the task that runs them. See [Error Handling](#error-handling).

A canceled call does not mark the stored credential `failed` and does not delete it, though a credential update that has already started may complete. A `createWallet` call canceled before it starts shows no passkey prompt and stores no credential. If passkey registration completes, the call saves the credential as `pending` before reporting cancellation. A transaction the call has already submitted stays submitted, so the wallet can be on chain. The credential stays in storage in every case: a submitted creation leaves it `pending` with the hash. A creation confirmed with `autoSubmit` and a verified connect store the credential as approved. `sync` leaves an approved credential unchanged and returns `true` only when context rule 0 is unexpired and holds the passkey exactly once. For the `pending` credential of a submitted creation, `sync` verifies the creation and reads context rule 0 without approving the credential (see [Credential lifecycle](#credential-lifecycle)).

With `autoSubmit: true`, both wait for the transaction under the hash that the relayer or the RPC returned. They check that the confirmed transaction contains the wallet creation the call built, exactly once. They throw `SmartAccountTransactionException.SubmissionFailed` (5003) at once when that hash is missing or empty. After the confirmation they throw it when the confirmed transaction is unavailable, carries a different hash, or fails that check. When the network confirms no transaction under the hash while they poll, they throw `SmartAccountTransactionException.Timeout` (5004). Before they throw, they try to update the stored credential (see [Credential lifecycle](#credential-lifecycle)). It becomes `pending` after a timeout or a failed check of the confirmed transaction, because the network may still create the wallet, otherwise `failed`. With the shared default deployer, `deployPendingCredential` refuses a missing relayer before it builds the transaction and leaves the credential unchanged.

Both connect the kit, emit `walletConnected` and save the session only after that check passes. An error or a cancellation before that point leaves the kit's previous connection and session in place. With `autoSubmit` and `autoFund` they check the code of the deployed wallet: a build outside `acceptedWasmHashes` throws `SmartAccountWalletException.CodeNotAccepted`, and the kit disconnects from the new wallet and removes its session. Unless the code check refuses the wallet, an error or a cancellation after the connect leaves the kit connected to the new wallet.

### WebAuthn provider required

```swift
// WRONG: call createWallet(...) without setting webauthnProvider in the config
//        Throws WebAuthnException.NotSupported.
// CORRECT: set config.webauthnProvider to a platform implementation first.
```

`webauthnProvider` is required for `createWallet`, `authenticatePasskey`, `connectWallet(options:)` with `prompt: true` or `fresh: true`, a `credentialId` connect to a wallet this device neither approved nor added the passkey to, `addNewPasskeySigner`, `confirmPasskeySigner`, and any passkey-signing flow; without it these throw `WebAuthnException.NotSupported`. A silent `connectWallet()` that restores a live session does NOT need it. See [smart_accounts_webauthn.md](./smart_accounts_webauthn.md).

---

## Connecting to a Wallet

`walletOperations.connectWallet(options:)` restores a session, prompts WebAuthn, or connects directly with known credentials. It supports the two-phase app-launch pattern (silent restore, then user-initiated connect).

### Signature

```swift
public func connectWallet(
    options: OZConnectWalletOptions = OZConnectWalletOptions()
) async throws -> OZConnectWalletResult?
```

### OZConnectWalletOptions

`OZConnectWalletOptions` is a top-level public struct.

```swift
public struct OZConnectWalletOptions {
    public let credentialId: String?   // Base64URL
    public let contractId: String?     // C-address; must be paired with credentialId
    public let fresh: Bool             // skip session, always WebAuthn
    public let prompt: Bool            // restore session, else WebAuthn

    public init(
        credentialId: String? = nil,
        contractId: String? = nil,
        fresh: Bool = false,
        prompt: Bool = false
    )
}
```

### Decision matrix

| Options | Behavior | Returns |
|---------|----------|---------|
| (default) | Silent session restore | Session result or `nil` |
| `prompt: true` | Restore session, else WebAuthn | Non-`nil` on success |
| `fresh: true` | Skip session, always WebAuthn (takes priority over `prompt`) | Non-`nil` on success |
| `credentialId` [+ `contractId`] | Skip the session restore; WebAuthn unless this device approved the wallet or added the passkey, always when `fresh: true` is set | Non-`nil` on success; throws `NotFound`, `ProvenanceUnverified`, `OwnershipUnverified`, `IndexerBehind` or `CodeNotAccepted` (`SmartAccountWalletException`) |

### OZConnectWalletResult

A two-case enum. `.connected` means a single contract was resolved (the kit's connected state is set and a session is saved). `.ambiguous` means several addresses derived from the passkey hold a contract. The connected state is NOT set, and the caller must let the user pick and reconnect with the chosen `contractId`.

```swift
public enum OZConnectWalletResult {
    case connected(credentialId: String, contractId: String, restoredFromSession: Bool)
    case ambiguous(credentialId: String, candidates: [String])   // contract addresses

    public var credentialId: String { get }   // carried by both arms
}
```

`.ambiguous` cannot occur when an explicit `contractId` is supplied, since the named contract is the target. The connect still verifies the wallet and may prompt.

### Phase 1: silent restore at app launch

```swift
let kit = OZSmartAccountKit.create(config: config)

switch try await kit.walletOperations.connectWallet() {
case nil:
    // Nothing restored: show a Connect button.
    break
case .connected(_, let contractId, _):
    print("Reconnected to \(contractId)")
case .ambiguous:
    // Unreachable for silent restore: the restore names the session's contract.
    break
}
```

A restore of a wallet whose code is not in `acceptedWasmHashes` does not throw. It clears that session and continues as for a wallet that is not on-chain: `nil` here, the passkey prompt with `prompt: true`. A connection the kit holds to another wallet stays.

### Phase 2: user taps Connect

```swift
let result = try await kit.walletOperations.connectWallet(
    options: OZConnectWalletOptions(prompt: true)
)
switch result {
case nil:
    break   // unreachable when prompt == true
case .connected(_, let contractId, _):
    print("Connected: \(contractId)")
case .ambiguous(let credentialId, let candidates):
    // Show a picker, then reconnect with the chosen contract.
    let chosen = candidates[0]   // user's selection
    _ = try await kit.walletOperations.connectWallet(
        options: OZConnectWalletOptions(credentialId: credentialId, contractId: chosen)
    )
}
```

### Force fresh authentication

Required for sensitive operations (for example before changing signers):

```swift
let fresh = try await kit.walletOperations.connectWallet(
    options: OZConnectWalletOptions(fresh: true)
)
```

### Direct connect with known credentials

Skips the session restore. The call prompts for the passkey unless this device approved the wallet or added the passkey to it; it always prompts when `fresh: true` is set. The `contractId` must be an address derived from the passkey or the contract of its stored credential; otherwise the call throws `SmartAccountWalletException.ProvenanceUnverified` (`.notDerivedAddress`) before any request. The connect verifies the wallet's code, its creation (unless this device approved the wallet or added the passkey to it) and the passkey's context rule. A `contractId` without a `credentialId` throws `SmartAccountValidationException.InvalidInput`.

```swift
// kit: an OZSmartAccountKit from OZSmartAccountKit.create(config:) (see setup)
let direct = try await kit.walletOperations.connectWallet(
    options: OZConnectWalletOptions(
        credentialId: "x3Kq9VbZp1Lr0TnW8YcF2g",   // Base64URL credential ID
        contractId: "CB3FU6M3TOAGRBLN5WDLXL6A7VR5SSRGULMXQQOABNMPS25YRJ4CN5VV"
    )
)
// Never .ambiguous: the named contract is the target. Throws NotFound when no contract exists
// there.
```

### Contract lookup

The target is the contract that the options, the session, or the stored credential name. A stored credential that names a wallet supplies it whatever its status, so the wallet of a failed deployment that reached the chain, or of a retry you submitted yourself, connects. When that wallet is not on-chain, the connect throws `SmartAccountWalletException.NotFound`: retry with `deployPendingCredential()` or start over with `deleteCredential()`.

Otherwise the SDK reads the passkey's derived addresses, one for the configured deployer and one for each `acceptedDeployers` entry:

- No contract there: throws `SmartAccountWalletException.NotFound`. A passkey added to a wallet connects after `confirmPasskeySigner`.
- One contract: the target.
- Several: returns `.ambiguous(credentialId, candidates)` with those unverified addresses; connection state is NOT set.

When this device neither approved the target nor added the passkey to it, the connect verifies the wallet's creation by the stored transaction hash, otherwise by the transaction the indexer names. It reads that transaction from the RPC, then from Horizon. The indexer supplies only that transaction; a connect never takes the wallet from its lookups. A verified connect stores the credential as approved. A network, HTTP, or RPC failure during contract lookup throws `SmartAccountTransactionException.SubmissionFailed` and keeps the stored session for a retry.

Every connect checks the code of the contract before its creation, from the instance entry it reads, with no extra RPC request. Code outside `acceptedWasmHashes`, or no WASM code, throws `SmartAccountWalletException.CodeNotAccepted` before the kit connects. A connect through the passkey prompt or with a credential ID that is refused with `CodeNotAccepted`, `ProvenanceUnverified` or `OwnershipUnverified` ends the connection to that contract. A session restore keeps its session, even when it has expired, when no stored credential records that this device approved the session's wallet or added the passkey to it. Otherwise it ends the session when the session has expired, and when the restore is refused with one of these errors or finds no wallet (`NotFound`). It clears an ended session and ends a connection made with that session only while that connection is unchanged since the restore began. It emits `sessionExpired` for an expired session it clears, then `walletDisconnected` when it ended a connection, and returns `nil`, or prompts with `prompt: true`. The refusal removes the stored session when it names that contract. It disconnects the kit and emits `walletDisconnected` only when the kit is connected to that contract; another wallet's connection and session stay.

### Headless connect (no passkey)

`connectToContract(contractId:)` binds the kit to an existing smart account by contract address alone: no WebAuthn ceremony, no credential, no persisted session. It verifies the contract exists on-chain and runs a build in `acceptedWasmHashes` (else `SmartAccountWalletException.CodeNotAccepted`), sets the connected state with `credentialId == nil` (`kit.isHeadless == true`), and emits `walletConnectedHeadless`.

```swift
// kit: an OZSmartAccountKit from OZSmartAccountKit.create(config:) (see setup)
let result = try await kit.walletOperations.connectToContract(contractId: "CB3FU6M3TOAGRBLN5WDLXL6A7VR5SSRGULMXQQOABNMPS25YRJ4CN5VV")
```

A headless connection holds no passkey, so the single-passkey operations (`submit`, `transfer`, `contractCall`, `adminContractCall`, `executeAndSubmit`, and any manager call left at the default empty `selectedSigners`) reject it. Operate through the multi-signer path with an explicit non-empty `selectedSigners`. Intended for an autonomous agent or backend service that signs through the external-signer path.

---

## Standalone Passkey Authentication

`authenticatePasskey(...)` runs a WebAuthn ceremony without connecting the kit, for multi-signer authorization.

```swift
public func authenticatePasskey(
    challenge: Data? = nil,        // nil → a fresh 32-byte random challenge is generated
    credentialIds: [String]? = nil // optional allow-list, Base64URL-encoded
) async throws -> OZAuthenticatePasskeyResult

public struct OZAuthenticatePasskeyResult {
    public let credentialId: String          // Base64URL, no padding
    public let signature: OZWebAuthnSignature // normalized (DER → compact r||s, low-S)
    public let publicKey: Data               // 65 bytes if in local storage; empty Data otherwise
}
```

A connect takes no authentication result, and indexer lookups list unverified candidates. To connect, call `connectWallet` with `prompt: true` ([Phase 2](#phase-2-user-taps-connect)):

```swift
// Prompts when no session restores; .ambiguous when several derived addresses hold a wallet.
// The follow-up connect with the chosen contractId prompts again unless this device approved
// that wallet or added the passkey to it.
let result = try await kit.walletOperations.connectWallet(options: OZConnectWalletOptions(prompt: true))
```

---

## Signer Types

Smart-account signers conform to the `OZSmartAccountSigner` protocol:

```swift
public protocol OZSmartAccountSigner: Sendable {
    func toScVal() throws -> SCValXDR
    var uniqueKey: String { get }   // "delegated:<address>" or "external:<verifier>:<keyDataHex>"
}
```

Two concrete types implement it. Using them in context rules and multi-signer ceremonies is covered in [smart_accounts_policies.md](./smart_accounts_policies.md).

### OZDelegatedSigner

A Stellar address that authorizes through Soroban's native `require_auth`. No verifier contract. The type holds a `G…` or `C…` address, so a contract delegate already on a wallet is read as stored. The kit adds only `G…` addresses: `addDelegated`, `addContextRule` and the signing pipelines refuse a contract, because a contract delegate can let anyone authorize the account (GHSA-jpg9-m7w4-c7wc).

```swift
public struct OZDelegatedSigner: OZSmartAccountSigner, Equatable, Hashable {
    public let address: String
    public init(address: String) throws   // throws SmartAccountValidationException.InvalidAddress on bad strkey
}
```

```swift
let accountSigner  = try OZDelegatedSigner(address: "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ")
```

On-chain SCVal: `Vec([Symbol("Delegated"), Address(address)])`.

### OZExternalSigner

A verifier contract plus key-data bytes. Used for passkeys and Ed25519 keys.

```swift
public struct OZExternalSigner: OZSmartAccountSigner, Equatable, Hashable {
    public let verifierAddress: String   // must be a C-address
    public let keyData: Data
    public init(verifierAddress: String, keyData: Data) throws
}
```

On-chain SCVal: `Vec([Symbol("External"), Address(verifierAddress), Bytes(keyData)])`.

Do not construct `OZExternalSigner` directly for passkeys — use the `webAuthn` factory, which assembles `keyData` correctly.

### OZExternalSigner.webAuthn (factory)

```swift
let signer = try OZExternalSigner.webAuthn(
    verifierAddress: "CB26VN37RCVNTHJZDEPK6IRO2MMTS3Z2IEO5JD5BINY2OOJ5KKJG7NKY",
    publicKey: secp256r1PublicKey,   // 65 bytes, uncompressed (0x04 prefix + X + Y)
    credentialId: credentialIdBytes  // raw bytes, NOT Base64URL-encoded
)
```

```swift
// WRONG: OZExternalSigner.WebAuthn(...) — no such PascalCase API
// CORRECT: OZExternalSigner.webAuthn(...) — camelCase static factory
// WRONG: publicKey.count == 33 — that is the compressed format, rejected
// CORRECT: publicKey.count == 65 and publicKey[0] == 0x04
```

The factory validates the 65-byte size, the `0x04` prefix, and that `credentialId` is non-empty raw Data from the WebAuthn ceremony (NOT Base64URL-encoded; an empty `credentialId` throws `SmartAccountValidationException.InvalidInput`); the stored `keyData` is `publicKey || credentialId`.

### OZExternalSigner.ed25519 (factory)

```swift
// ed25519PublicKey: the signer's raw 32-byte Ed25519 public key (Data)
let signer = try OZExternalSigner.ed25519(
    verifierAddress: "CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD2KM",   // Ed25519 verifier contract
    publicKey: ed25519PublicKey   // 32 bytes
)
```

The factory validates `publicKey.count == 32`. No credential-ID suffix — `keyData` is the 32-byte public key.

### OZSmartAccountBuilders (factory + inspection helpers)

`OZSmartAccountBuilders` offers the same factories with descriptive names plus inspection helpers:

```swift
// credentialIdBytes: the passkey credential id (Data)
// otherSigner: another OZExternalSigner built as shown above
// publicKey32: the signer's raw 32-byte Ed25519 public key (Data)
// publicKey65: the passkey's raw 65-byte secp256r1 public key (Data)
// signerList: existing signers fetched from the wallet
let delegated = try OZSmartAccountBuilders.createDelegatedSigner(publicKey: "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ")
let passkey   = try OZSmartAccountBuilders.createWebAuthnSigner(
    webauthnVerifierAddress: "CB26VN37RCVNTHJZDEPK6IRO2MMTS3Z2IEO5JD5BINY2OOJ5KKJG7NKY",
    publicKey: publicKey65,
    credentialId: credentialIdBytes
)
let ed25519Signer = try OZSmartAccountBuilders.createEd25519Signer(
    ed25519VerifierAddress: "CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD2KM",
    publicKey: publicKey32
)

// Inspection
let isPasskey: Bool   = OZSmartAccountBuilders.isExternalSigner(signer: passkey)
let credId: Data?     = OZSmartAccountBuilders.getCredentialIdFromSigner(signer: passkey)
let pubKey: Data?     = OZSmartAccountBuilders.getPublicKeyFromSigner(signer: passkey)   // 65-byte secp256r1 key
let credIdStr: String? = OZSmartAccountBuilders.getCredentialIdStringFromSigner(signer: passkey) // Base64URL

// Matching and dedup
let matches = OZSmartAccountBuilders.signerMatchesCredentialId(signer: passkey, credentialId: "base64url-id")
let same    = OZSmartAccountBuilders.signersEqual(passkey, otherSigner)
let unique  = OZSmartAccountBuilders.collectUniqueSigners(signers: signerList)
```

### Signer constants

```swift
SmartAccountConstants.ed25519PublicKeySize     // 32
SmartAccountConstants.ed25519SecretSeedSize    // 32
SmartAccountConstants.ed25519SignatureSize     // 64
SmartAccountConstants.secp256r1PublicKeySize   // 65
SmartAccountConstants.uncompressedPubkeyPrefix // 0x04
```

---

## Transactions

`kit.transactionOperations` handles token transfers and arbitrary contract calls for the connected smart account. Each state-changing operation runs a WebAuthn ceremony to sign authorization entries.

### OZTransactionResult

```swift
public struct OZTransactionResult {
    public let success: Bool      // true only when confirmed on-chain
    public let hash: String?      // nil only when submission failed before a hash was assigned
    public let ledger: UInt32?    // present after successful confirmation polling
    public let error: String?     // nil on success
}
```

### transfer

SEP-41-compatible token transfer (XLM via the SAC, or any Soroban token). The decimal amount is converted to the token's base units internally. When `decimals` is supplied it is used directly; when it is `nil` (default) the token's on-chain `decimals()` value is fetched automatically via `fetchTokenDecimals(tokenContract:)`. Supply `decimals` to skip the extra RPC round trip when the scale is already known.

```swift
public func transfer(
    tokenContract: String,   // C-address of the token contract
    recipient: String,       // G-address or C-address
    amount: String,          // decimal string, up to `decimals` places
    decimals: Int? = nil,    // token scale; nil = fetch decimals() on-chain
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

Use `fetchTokenDecimals` to read a token's scale once and reuse it:

```swift
public func fetchTokenDecimals(tokenContract: String) async throws -> Int
```

```swift
let decimals = try await kit.transactionOperations.fetchTokenDecimals(
    tokenContract: "CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC"
)
// pass `decimals: decimals` to transfer / multiSignerTransfer to avoid re-fetching
```

```swift
let result = try await kit.transactionOperations.transfer(
    tokenContract: "CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC", // native SAC
    recipient: "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ",
    amount: "10.5"
)
if result.success {
    print("Hash: \(result.hash ?? ""), ledger: \(result.ledger.map(String.init) ?? "")")
} else {
    print("Failed: \(result.error ?? "")")
}
```

```swift
// WRONG: amount: 10 — must be a String
// CORRECT: amount: "10"
// WRONG: amount: "10500000" — that is 10.5 million tokens, not 10.5
// CORRECT: amount: "10.5" — the SDK converts to base units automatically
//          using the token's decimals (fetched on-chain when `decimals` is nil)
// WRONG: transfer to the smart account's own contractId — throws SmartAccountValidationException
// CORRECT: recipient must differ from the connected smart account address
```

Throws `SmartAccountWalletException.NotConnected` when no wallet is connected, `SmartAccountValidationException` for a bad recipient or amount, `SmartAccountValidationException.InvalidInput` (code 7003) for a wallet change in the simulated token call (see [adminContractCall](#admincontractcall)), `SmartAccountTransactionException.*` for simulation/submission failures, and `WebAuthnException.*` on a cancelled biometric prompt. It throws `SmartAccountWalletException.CodeNotAccepted` when the wallet runs code that is not in `acceptedWasmHashes`.

### contractCall

Calls an arbitrary function on an external contract, authorized by the smart account through `require_auth` under a matching `CallContract(target)` rule or a Default rule.

After simulation, a wallet change in the authorization tree of the smart account throws `SmartAccountValidationException.InvalidInput` (code 7003) before the kit asks any signer. Submit the wallet change itself through [adminContractCall](#admincontractcall), so that it is the submitted call and the root of the authorization tree.

```swift
public func contractCall(
    target: String,                  // C-address of the target contract
    targetFn: String,                // function name
    targetArgs: [SCValXDR] = [],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

Example — approve a token spender:

```swift
let from    = try SCAddressXDR(contractId: smartAccountId)
let spender = try SCAddressXDR(contractId: spenderContract)
// 100 XLM in stroops (1 XLM = 10_000_000 stroops). i128(stringValue:) accepts a
// decimal-integer string.
let stroops = String(100 * StellarProtocolConstants.stroopsPerXlm)

let args: [SCValXDR] = [
    .address(from),
    .address(spender),
    try SCValXDR.i128(stringValue: stroops),   // amount as i128
    .u32(720)                                  // expiration ledger
]

let result = try await kit.transactionOperations.contractCall(
    target: tokenContract,
    targetFn: "approve",
    targetArgs: args
)
```

`OZResolveContextRuleIds` is `@Sendable (SorobanAuthorizationEntryXDR, Int) async throws -> [UInt32]`. It overrides automatic context-rule resolution for a single auth entry — see [smart_accounts_policies.md](./smart_accounts_policies.md).

### adminContractCall

Calls `targetFn` on `target` as `contractCall` does and signs on the admin path, the signing path for a call that changes the smart account itself. A wallet change is a call to a wallet function on the connected smart account, at any depth of an authorization entry of that smart account. The wallet functions are `execute`, `upgrade`, `add_policy`, `remove_policy`, `add_signer`, `remove_signer`, `add_context_rule`, `remove_context_rule`, `batch_add_signer`, `update_context_rule_name`, and `update_context_rule_valid_until`.

```swift
public func adminContractCall(
    target: String,                  // C-address of the target contract
    targetFn: String,                // function name
    targetArgs: [SCValXDR] = [],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

The generic methods `transfer`, `contractCall`, `submit`, `fundWallet`, `multiSignerTransfer`, `multiSignerContractCall`, and `submitWithMultipleSigners` refuse every wallet change: one you pass, and one that the simulation of your host function contains. The check runs after simulation and before the kit asks any signer, so the kit signs and submits nothing. It throws `SmartAccountValidationException.InvalidInput` (code 7003) with this message:

```text
Refusing a smart-account mutation on a generic signing path. Use the dedicated admin signing method.
```

Sign a wallet change with the method built for it:

- Signers, policies, and context rules: the methods of `kit.signerManager`, `kit.policyManager`, and `kit.contextRuleManager`.
- `execute`: `executeAndSubmit`, or `multiSignerExecuteAndSubmit` for several signers.
- A wallet function that no manager builds, such as `upgrade` or `batch_add_signer`: `adminContractCall`, or `kit.multiSignerManager.multiSignerAdminContractCall` for several signers (see [smart_accounts_policies.md](./smart_accounts_policies.md#multisigneradmincontractcall)).

These methods sign on the admin path. There, an authorization tree of the smart account holds at most one wallet change, at its root. That root equals the submitted host function byte for byte: the same contract, function, and arguments. A tree without a wallet change passes, so `adminContractCall` signs an ordinary call as `contractCall` does. A nested or second wallet change, and a root that differs from the submitted call, throw `SmartAccountValidationException.InvalidInput` with these messages:

```text
Refusing nested or multiple smart-account mutations in one authorization tree.
The admin authorization root does not match the transaction host function.
```

An `upgrade` root, the contract function `upgrade(new_wasm_hash: BytesN<32>, operator: Address)`, needs a 32-byte hash listed in `acceptedWasmHashes` (see [Accepted account code](#accepted-account-code)) and the smart account itself as `operator`. A hash outside the list throws `SmartAccountValidationException.InvalidInput`:

```text
newWasmHash <hex> is not in `acceptedWasmHashes`, so the SDK would refuse to connect to the wallet after the upgrade
```

After the wallet-change check, the admin path checks the signers that an `add_signer`, `batch_add_signer`, or `add_context_rule` call on the wallet adds. A Delegated signer that `addDelegated` refuses, or a muxed contract address (`W…`) as a Delegated address or External verifier, throws `SmartAccountValidationException`.

`kit.externalSigners.signAuthEntry(address:authEntry:)` and `signEd25519AuthDigest(...)` produce signatures; `OZSmartAccountAuth.signAuthEntry(...)` and `addRawSignatureMapEntry(...)` attach a supplied signature or map entry. None of the four checks whether the entry changes the smart account; the signing pipelines of the kit make that check.

Upgrade the connected wallet. Pass a kit connected with a passkey and configured with a WebAuthn provider. `newWasmHash` is the 64-character hexadecimal hash of the new account WASM. Upload that WASM to the configured network first, and list its hash in the kit's `OZSmartAccountConfig.acceptedWasmHashes`.

```swift
import stellarsdk
import Foundation

func upgradeWallet(
    kit: OZSmartAccountKit,
    newWasmHash: String
) async throws -> OZTransactionResult {
    let walletId = kit.contractId!
    let upgradeArgs: [SCValXDR] = [
        .bytes(try Data(base16Encoded: newWasmHash)),      // new_wasm_hash: BytesN<32>
        .address(try SCAddressXDR(contractId: walletId))   // operator: the smart account itself
    ]

    // WRONG: contractCall(target: walletId, targetFn: "upgrade", targetArgs: upgradeArgs)
    //        throws SmartAccountValidationException.InvalidInput (7003) before the kit asks any signer
    // CORRECT: adminContractCall signs the wallet change
    let result = try await kit.transactionOperations.adminContractCall(
        target: walletId,
        targetFn: "upgrade",
        targetArgs: upgradeArgs
    )
    return result
}
```

### executeAndSubmit

Like `contractCall`, but routes through the smart-account contract's `execute(target, target_fn, target_args)` entry point. Use it when the target contract should see the smart account as the invoker via `execute` rather than via `require_auth`.

```swift
public func executeAndSubmit(
    target: String,
    targetFn: String,
    targetArgs: [SCValXDR] = [],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

It signs on the admin path. Passing the connected wallet as `target` fails simulation with `SmartAccountTransactionException.SimulationFailed` (code 5001), because Soroban prohibits contract re-entry; `multiSignerExecuteAndSubmit` fails the same way. To change the wallet, use the matching manager method or call the wallet function directly through [adminContractCall](#admincontractcall), or [multiSignerAdminContractCall](./smart_accounts_policies.md#multisigneradmincontractcall) for several signers.

### submit (low-level escape hatch)

Escape hatch for arbitrary host functions. `submit` signs on the generic path that `transfer` and `contractCall` use, so it refuses a wallet change (see [adminContractCall](#admincontractcall)). Use `submit` directly when the host function is not `InvokeContract` (for example `CreateContract` or `UploadContractWasm`) or when you need hand-crafted auth entries.

```swift
public func submit(
    hostFunction: HostFunctionXDR,
    auth: [SorobanAuthorizationEntryXDR],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

The SDK simulates the host function, signs auth entries whose address matches the connected smart account, re-simulates (WebAuthn signatures are larger than the simulation placeholders), and submits. Pass an empty `auth` array in most cases: simulation discovers the entries. Supplied entries go into the first simulation. The SDK submits the entries the simulation returns and signs those of the connected smart account. The pipeline signs legacy `ADDRESS` and protocol-27 `ADDRESS_V2` entries (arm preserved). Such an entry for another address throws `SmartAccountValidationException.InvalidInput` (7003) before the passkey signs. Entries carrying `ADDRESS_WITH_DELEGATES` credentials are rejected with `SigningFailed`; sign delegated entries per node via `SorobanAuthorizationEntryXDR.sign(forAddress:)` before submission.

Every signing operation with an auth entry of the smart account, the multi-signer methods included, reads the account's instance entry once before it asks a signer. Code outside `acceptedWasmHashes`, or no WASM code, throws `SmartAccountWalletException.CodeNotAccepted`. The kit signs only with the digest scheme of an accepted build. A missing instance entry throws `SmartAccountTransactionException.SigningFailed` with this message:

```text
Transaction signing failed: Smart account <contractId> has no contract instance entry, so its code cannot be checked before signing
```

```swift
// WRONG: kit.transactionOperations.submit(hostFunction: hf) — auth is a required parameter
// CORRECT: pass [] when you want simulation to discover the entries
let result = try await kit.transactionOperations.submit(
    hostFunction: myHostFunctionXdr,   // e.g. HostFunctionXDR.createContract(...) — see xdr.md
    auth: []
)
```

### fundWallet

Post-deploy testnet top-up helper. Generates a throwaway keypair, funds it via Friendbot, and transfers the balance (minus `OZConstants.friendbotReserveXlm`, 5 XLM) to the connected smart account via the native SAC. The transfer goes through the RPC with the throwaway account as fee payer, also when a relayer is configured; `forceMethod: .relayer` sends it through the relayer. On a network other than testnet it throws `SubmissionFailed` (5003) before any request.

```swift
public func fundWallet(
    nativeTokenContract: String,   // XLM SAC C-address
    forceMethod: OZSubmissionMethod? = nil
) async throws -> String           // funded amount as a decimal XLM string
```

```swift
// WRONG: kit.transactionOperations.fundWallet() — nativeTokenContract is required
// CORRECT:
let amount = try await kit.transactionOperations.fundWallet(
    nativeTokenContract: "CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC"
)
print("Funded \(amount) XLM")
```

Use this after `createWallet(autoSubmit: true, autoFund: false)` to defer funding, or to top up an existing wallet during development. `createWallet(autoFund: true, nativeTokenContract:)` calls it internally. Throws `SmartAccountWalletException.NotConnected`, `SmartAccountValidationException.InvalidAddress`, `SmartAccountValidationException.InvalidInput` (code 7003) for a wallet change in the simulated transfer through `nativeTokenContract` (see [adminContractCall](#admincontractcall)), or `SmartAccountTransactionException.*`.

### OZSubmissionMethod

The kit auto-selects: relayer if `relayerUrl` is configured, otherwise direct Soroban RPC. Override with `forceMethod`. The relayer pays the fees of what it submits. The RPC route uses the deployer account as source and fee payer; a signed envelope to the relayer, sent when an auth entry has source-account credentials, uses it as source. Both need your own `deployerKeypair` with its secret key and an existing account. With the shared default deployer, a `deployerSigner`, or a `deployerKeypair` without a secret key, they throw `SmartAccountTransactionException.SubmissionFailed` (5003) before any signer is asked.

```swift
public enum OZSubmissionMethod {
    case relayer
    case rpc
}

// Force direct RPC even if a relayer is configured.
// The kit's config sets your own funded deployerKeypair, which pays the fee.
let result = try await kit.transactionOperations.transfer(
    tokenContract: tokenId,
    recipient: to,
    amount: "10",
    forceMethod: .rpc
)
// Forcing .relayer with no relayer configured throws SmartAccountTransactionException.SubmissionFailed.
```

### Relayer modes

When a relayer is configured, the SDK auto-selects the submission mode from the simulated auth entries; it is not caller-controllable.

**Trust model.** The relayer receives the signed envelope (or host function + auth entries) and submits on the user's behalf. It cannot steal funds (signatures are bound to the auth payload), but it can drop, delay, or observe submissions. For high-value mainnet transfers, prefer direct RPC (`forceMethod: .rpc`) with your own funded `deployerKeypair`, which then pays the fee, and require HTTPS for the relayer endpoint.

**Wallet deployments.** `createWallet` and `deployPendingCredential` send the signed deploy envelope of a custom deployer with `sendXdr`, and the host function with the signed authorization entry of the shared default deployer or a `deployerSigner` with `send`. A relayer must return the hash of the transaction it submits: for a fee bump, the hash of the fee-bump transaction. An inner hash fails the check in [Failures](#failures).

---

## Credential Management

`kit.credentialManager` manages local credential storage. Credentials are WebAuthn passkeys with metadata about deployment state and usage.

### OZStoredCredential

```swift
public struct OZStoredCredential {
    public let credentialId: String                       // Base64URL, no padding
    public let publicKey: Data                            // 65 bytes (uncompressed secp256r1)
    public let contractId: String?
    public let deploymentStatus: OZCredentialDeploymentStatus // default .pending
    public let deploymentTransactionHash: String?         // submitted deployment or signer addition, failed or unconfirmed
    public let deploymentError: String?
    public let contextRuleId: UInt32?                     // rule of a passkey added to or confirmed on a wallet
    public let birthWasmHash: String?                     // creation build, set once this device verified the wallet
    public let createdAt: Int64                           // ms since epoch
    public let lastUsedAt: Int64?
    public let nickname: String?
    public let isPrimary: Bool
    public let transports: [String]?                      // "usb" | "nfc" | "ble" | "internal" | "hybrid"
    public let deviceType: String?                        // "singleDevice" | "multiDevice"
    public let backedUp: Bool?
}

public enum OZCredentialDeploymentStatus: String {
    case pending = "PENDING"
    case failed = "FAILED"
    case deployed = "DEPLOYED"   // this device verified the wallet; birthWasmHash is set
    case occupied = "OCCUPIED"   // the derived address holds a wallet created outside the configured deployers, builds and policy sets
}
```

### Credential lifecycle

```
pending          --[confirmed creation, verified connect]--> deployed (birthWasmHash set)
pending          --[addition's signer on chain]------------> deployed (contextRuleId set)
pending          --[deploy failure]------------------------> failed (deploymentError set)
pending          --[sync finds a contradicting wallet]-----> occupied (deploymentError set)
occupied/failed  --[sync verifies the wallet, rule 0 read]-> pending
any              --[deleteCredential, sync returns false]----------> deleted from storage
```

A confirmed creation and a verified connect store the credential as approved (`deployed` with `birthWasmHash`). Updating a credential after a failed or unconfirmed deployment is best effort. A failed storage write there does not fail the call, but a cancellation ends `createWallet` or `deployPendingCredential` with `CancellationError` (see [Failures](#failures)). Storing the credential as approved after a confirmed creation throws when the write fails. A credential can stay `pending` after a failed or canceled deployment. Connect or retry it as in [Contract lookup](#contract-lookup), or check it with `cm.sync(credentialId:)` once its wallet is on-chain (see [Syncing with on-chain state](#syncing-with-on-chain-state)). Reconnection uses the session and the approved credential; the indexer only names creation transactions. The public key stays on-chain as part of the context-rule signers.

### Common operations

```swift
// kit: an OZSmartAccountKit from OZSmartAccountKit.create(config:) (see setup)
// publicKey65: the passkey's raw 65-byte secp256r1 public key (Data)
let cm = kit.credentialManager

// Save or replace by ID (refused with AlreadyExists for a deployed credential with birthWasmHash;
// checks key and ID; no deployment metadata captured).
let cred = try await cm.saveCredential(
    credentialId: "x3Kq9VbZp1Lr0TnW8YcF2g",
    publicKey: publicKey65,
    nickname: "MacBook Touch ID",
    contractId: "CB3FU6M3TOAGRBLN5WDLXL6A7VR5SSRGULMXQQOABNMPS25YRJ4CN5VV"
)

// Lookup
let found: OZStoredCredential?       = try await cm.getCredential(credentialId: "x3Kq9VbZp1Lr0TnW8YcF2g")
let all: [OZStoredCredential]        = try await cm.getAllCredentials()
let byContract: [OZStoredCredential] = try await cm.getCredentialsByContract(contractId: "CB3FU6M3TOAGRBLN5WDLXL6A7VR5SSRGULMXQQOABNMPS25YRJ4CN5VV")
let forCurrent: [OZStoredCredential] = try await cm.getForConnectedWallet()
let pending: [OZStoredCredential]    = try await cm.getPendingCredentials()

// Update
try await cm.updateNickname(credentialId: "x3Kq9VbZp1Lr0TnW8YcF2g", nickname: "MacBook Pro Touch ID")

// Delete (refused while sync returns true, and when sync throws, except a permanent ProvenanceUnverified)
try await cm.deleteCredential(credentialId: "x3Kq9VbZp1Lr0TnW8YcF2g")

// Bulk clear (irreversible)
try await cm.clearAll()
```

`deleteCredential` first runs `sync`. While `sync` returns `true` it throws `SmartAccountCredentialException.Invalid`. A `sync` that throws refuses the deletion with its error, except `ProvenanceUnverified` whose `reason.isPermanent` is `true`; then the credential is deleted. A `false` result permits deletion; it does not prove that the passkey has no authority over the wallet. A record the storage cannot read throws `SmartAccountStorageException.ReadFailed` with a message that names `clearAll()`.

### Syncing with on-chain state

`sync` and `syncAll` check each stored credential against its wallet on chain and keep the record, which matters for apps that may be killed mid-deployment.

```swift
let deployed: Bool = try await cm.sync(credentialId: "x3Kq9VbZp1Lr0TnW8YcF2g")
// true  -> the wallet holds the passkey (a credential of a passkey added on this device becomes approved)
// false -> deleteCredential may delete it, which does not prove the passkey has no authority over the wallet;
//          sync keeps the credential (it may become .occupied or .failed)

let summary: OZSyncResult = try await cm.syncAll()
print("Deployed: \(summary.deployed), pending: \(summary.pending), failed: \(summary.failed), occupied: \(summary.occupied)")

public struct OZSyncResult {
    public let deployed: Int
    public let pending: Int
    public let failed: Int
    public let occupied: Int
    public let signerAbsent: Int                            // status deployed, but the rule does not hold the passkey
    public let notApplicable: Int                           // credential of neither kind
    public let outcomes: [String: OZCredentialSyncOutcome]  // keyed by credential ID
    public let errors: [String: Error]                      // each sync that threw
}
```

For an unapproved record of the wallet's creating passkey, when the wallet exists and its creation verifies, `sync` reads context rule 0. When that read does not throw, an `.occupied` or `.failed` credential returns to `.pending`, also when `sync` returns `false`.

`syncAll` continues after a sync that throws. When the creation cannot be checked or a request fails, `sync` emits `credentialSyncFailed` and throws `ProvenanceUnverified`, `IndexerBehind`, `SmartAccountIndexerException` or `SmartAccountTransactionException`; the record stays unchanged.

### Storage adapter

`config.storage` defaults to `OZInMemoryStorageAdapter` (non-persistent, tests-only). Production apps supply an `OZStorageAdapter`:

```swift
public protocol OZStorageAdapter: AnyObject, Sendable {
    func save(credential: OZStoredCredential) async throws
    func get(credentialId: String) async throws -> OZStoredCredential?
    func getByContract(contractId: String) async throws -> [OZStoredCredential]
    func getAll() async throws -> [OZStoredCredential]
    func delete(credentialId: String) async throws
    func update(credentialId: String, updates: OZStoredCredentialUpdate) async throws
    func clear() async throws
    func saveSession(_ session: OZStoredSession) async throws
    func getSession() async throws -> OZStoredSession?
    func clearSession() async throws
}
```

`OZKeychainStorageAdapter` (encrypted, Apple Keychain) and `OZUserDefaultsStorageAdapter` (non-sensitive metadata) ship with the SDK. See [smart_accounts_webauthn.md](./smart_accounts_webauthn.md) for adapter selection.

---

## External Signer Manager

`OZExternalSignerManager` is the kit-owned front door for all external (non-passkey) signers, accessed as `kit.externalSigners` (always non-`nil`). The multi-signer pipeline routes every `G…`-address and Ed25519 signing through it. It is a Swift `actor`, so every call from outside requires `await` — including the synchronous-looking ones.

```swift
// WRONG: kit.externalSignerManager — no such property
// CORRECT: kit.externalSigners — non-optional, kit-owned actor
let mgr = kit.externalSigners
```

It handles two signer kinds, each with two custody models:

| Signer kind | In-memory custody (SDK holds the key) | Adapter custody (SDK never sees the key) |
|---|---|---|
| Wallet / `G…` | `kit.externalSigners.addFromSecret(secretKey:)` at runtime | `config.externalWallet` (`OZExternalWalletAdapter`) at kit construction |
| Ed25519 external | `kit.externalSigners.addEd25519FromRawKey(secretKeyBytes:verifierAddress:)` at runtime | `config.externalEd25519Adapter` (`OZExternalEd25519SignerAdapter`) at kit construction |

Resolution precedence differs by kind: a wallet (`G…`) slot resolves to the in-memory keypair first, then the adapter; an Ed25519 slot resolves to the adapter first, then the in-memory key.

### Two Ed25519 custody paths (alternatives)

For Ed25519, in-memory and adapter custody are **alternatives** for one slot, not layers to combine:

- **In-memory** — `addEd25519FromRawKey(secretKeyBytes:verifierAddress:)`. The raw seed lives in the manager's own registry; resolved from that registry.
- **Adapter** — `config.externalEd25519Adapter`. The seed never enters process memory; the SDK consults the adapter **first** (`canSignEd25519For` / `signEd25519AuthDigest` check the adapter before the in-memory registry).

This precedence ties into cleanup below: clearing the in-memory registry never touches the adapter — adapter custody is cleared separately.

### Multi-signer signer cleanup (runtime footgun — no compile-time signal)

Any in-memory signing material you register on `kit.externalSigners` for a multi-signer submit (`addFromSecret` for delegated `G…` keys, `addEd25519FromRawKey` for Ed25519) MUST be cleared on BOTH success AND failure, so raw key material never persists across operations. Wrap the submit in do/catch (or `defer`) and clear on every path.

The straightforward cleanup is `removeAll()`: it clears the in-memory delegated and Ed25519 keypair registries and disconnects every connected wallet adapter — one call covering everything you registered.

```swift
// Register in-memory material, submit inside do/catch, clear on BOTH paths.
_ = try await kit.externalSigners.addFromSecret(secretKey: delegatedSecretSeed) // S-strkey
_ = try await kit.externalSigners.addEd25519FromRawKey(
    secretKeyBytes: rawSeedBytes,        // exactly 32 bytes
    verifierAddress: ed25519Verifier     // C-address
)
do {
    let result = try await kit.transactionOperations.submit(hostFunction: hf, auth: [])
    // ... use result ...
} catch {
    // handle / rethrow as needed
}
// Clear registered key material whether the submit succeeded or threw.
try? await kit.externalSigners.removeAll()
```

> `removeAll()` does NOT clear an Ed25519 adapter supplied via `config.externalEd25519Adapter` — adapter custody is immutable, set at construction. If you used adapter custody, clear the adapter's own key state separately (e.g. its `clearAll()`).

Use TARGETED removal — `remove(address:)` per delegated `G…` address and `removeEd25519(verifierAddress:publicKey:)` per Ed25519 identity — when you must keep a live wallet session across operations: `removeAll()` disconnects every wallet adapter (and is distinct from `kit.disconnect()`, which only clears the connection session and leaves `externalSigners` untouched), so to keep a connected wallet alive remove just the keys you registered:

```swift
// removeEd25519 has no throws, but OZExternalSignerManager is an actor, so the call still needs await.
try? await kit.externalSigners.remove(address: gAddress)
await kit.externalSigners.removeEd25519(verifierAddress: ed25519Verifier, publicKey: ed25519PublicKey)
```

> Symbols that do not exist (common mistakes) — these appear ONLY as traps, not as live API:
> ```swift
> // WRONG: config.externalSignerManager / kit.externalWallet — no such fields/accessors
> // WRONG: kit.externalSigners.setEd25519Adapter(...) — no such method
> // WRONG: kit.externalSigners.ed25519Adapter = adapter — the adapter is an immutable init param
> // CORRECT: supply the Ed25519 adapter via config.externalEd25519Adapter at kit construction;
> //          register in-memory keys at runtime via addEd25519FromRawKey(...).
> ```

The four registration paths:

```swift
import stellarsdk

// myWebAuthnProvider, myWalletAdapter, myEd25519Adapter, myHardwareAdapter: your adapter implementations
// rpcUrl, networkPassphrase, wasmHash, verifier, authDigestSchemes: as in the standard configuration (see smart_accounts.md)
// rawSeedBytes: the signer's raw 32-byte Ed25519 seed (Data)
let config = try OZSmartAccountConfig.builder(
    rpcUrl: rpcUrl,
    networkPassphrase: networkPassphrase,
    accountWasmHash: wasmHash,
    webauthnVerifierAddress: verifier
)
    .authDigestSchemes(authDigestSchemes)      // the digest scheme of wasmHash
    .externalWallet(myWalletAdapter)            // wallet adapter custody
    .externalEd25519Adapter(myHardwareAdapter)  // Ed25519 adapter custody
    .build()
let kit = OZSmartAccountKit.create(config: config)

// Wallet in-memory custody: register a secret seed at runtime.
let gAddress = try await kit.externalSigners.addFromSecret(
    secretKey: walletSecretSeed   // walletSecretSeed: the wallet account's secret seed ("S...")
)

// Ed25519 in-memory custody: register a raw 32-byte seed at runtime.
let ed25519PublicKey = try await kit.externalSigners.addEd25519FromRawKey(
    secretKeyBytes: rawSeedBytes,   // exactly 32 bytes
    verifierAddress: "CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD2KM"      // Ed25519 verifier contract C-address
)
```

### Wallet-side API

Every member below is actor-isolated: call all of them with `await` from the call site, including the non-async/non-throwing ones (`canSignFor`, `get`, `getAll`, `hasSigners`, `hasWalletAdapter`).

```swift
public actor OZExternalSignerManager {
    public var hasWalletAdapter: Bool { get }   // actor-isolated; access with await

    public func addFromSecret(secretKey: String) async throws -> String   // returns the derived G-address
    public func canSignFor(address: String) async -> Bool
    public func get(address: String) async -> OZExternalSignerInfo?
    public func getAll() async -> [OZExternalSignerInfo]
    public func hasSigners() async -> Bool
    public func signAuthEntry(address: String, authEntry: String) async throws -> OZSignAuthEntryResult
    public func remove(address: String) async throws
    public func removeAll() async throws
}
```

```swift
// WRONG: addFromSecret(secretKey: "GA7Q...") — secret seeds are S-addresses, not G-addresses
// CORRECT: addFromSecret(secretKey: "S...") — a Stellar secret seed
```

`addFromSecret` keypairs are held in memory only and never persisted. A keypair signer takes precedence over a wallet signer with the same `G…` address. `canSignFor` checks keypair signers first, then the wallet adapter. `getAll` lists keypair signers first, then wallet signers deduplicated by address (keypair wins). Throws `SmartAccountSignerException.Invalid` on a bad seed.

`signAuthEntry` signs a Base64-encoded `HashIDPreimage` XDR (`SorobanAuthorization` for legacy `ADDRESS` entries, `SorobanAuthorizationWithAddress` for protocol-27 `ADDRESS_V2` entries): keypair signers SHA-256-hash the preimage and Ed25519-sign locally; wallet signers delegate to the adapter.

```swift
public struct OZSignAuthEntryResult {
    public let signedAuthEntry: String   // Base64 raw 64-byte Ed25519 signature
    public let signerAddress: String?
}
```

### OZExternalSignerInfo and OZExternalSignerType

```swift
public struct OZExternalSignerInfo {
    public let address: String           // G-address
    public let type: OZExternalSignerType
    public let walletName: String?       // only for .wallet
    public let walletId: String?         // only for .wallet
}

public enum OZExternalSignerType: String {
    case keypair = "KEYPAIR"
    case wallet = "WALLET"
}
```

### OZExternalWalletAdapter (consumer-implemented `G…` custody)

`config.externalWallet` takes an object you implement to bridge a real `G…` wallet (Freighter, LOBSTR, a WalletConnect bridge, etc.) into `kit.externalSigners`. The manager-level `signAuthEntry(address:authEntry:)` above is the SDK-side entry point; this protocol is the adapter side you write. Five members are required — `connect`, `disconnect`, `signAuthEntry`, `getConnectedWallets`, and `canSignFor`; the other two (`disconnectByAddress`, `getWalletForAddress`) have default implementations.

```swift
public protocol OZExternalWalletAdapter: AnyObject, Sendable {
    func connect() async throws -> OZConnectedWallet?            // nil if the user cancelled
    func disconnect() async throws
    func disconnectByAddress(address: String) async throws     // default: no-op
    func signAuthEntry(
        preimageXdr: String,                                   // Base64 HashIDPreimage XDR
        options: OZSignAuthEntryOptions?                         // options.address selects the signer
    ) async throws -> OZSignAuthEntryResult                       // .signedAuthEntry = Base64 raw 64-byte Ed25519 sig
    func getConnectedWallets() -> [OZConnectedWallet]
    func canSignFor(address: String) -> Bool
    func getWalletForAddress(address: String) -> OZConnectedWallet?  // default: nil
}

public struct OZConnectedWallet: Sendable, Equatable, Hashable {
    public let address: String      // G-address
    public let walletId: String     // e.g. "freighter"
    public let walletName: String   // display name
    public init(address: String, walletId: String, walletName: String)
}

public struct OZSignAuthEntryOptions: Sendable, Equatable, Hashable {
    public let networkPassphrase: String?
    public let address: String?     // which signer to use when several are connected
}
```

Inside `signAuthEntry`: Base64-decode `preimageXdr`, SHA-256 it, Ed25519-sign the 32-byte hash, and return the 64-byte raw signature as Base64 in `OZSignAuthEntryResult(signedAuthEntry:signerAddress:)`. The SDK handles auth-entry construction and signature wrapping; the adapter only produces the raw signature.

```swift
// WRONG: ignore options?.address when several wallets are connected
// CORRECT: route to the wallet whose address == options?.address; throw if none matches
```

### Ed25519 API

Ed25519 external signers are keyed by the tuple `(verifierAddress, publicKey)`, matching the on-chain `External(verifier, keyData)` slot. Resolution is adapter-first: `config.externalEd25519Adapter` is consulted before the in-memory registry.

```swift
// Register an in-memory key (raw 32-byte seed, NOT an S-strkey). Sync throws, but actor → await.
public func addEd25519FromRawKey(secretKeyBytes: Data, verifierAddress: String) throws -> Data

// Pure getter — sync, but actor-isolated, so callers await it.
public func canSignEd25519For(verifierAddress: String, publicKey: Data) -> Bool

// 64-byte raw Ed25519 signature over the 32-byte authDigest (adapter-first).
public func signEd25519AuthDigest(verifierAddress: String, publicKey: Data, authDigest: Data) async throws -> Data

// Removes the in-memory key for the slot. No-op if absent; does not affect the adapter.
public func removeEd25519(verifierAddress: String, publicKey: Data)
```

```swift
// kit: an OZSmartAccountKit from OZSmartAccountKit.create(config:) (see setup)
// rawSeedBytes: the signer's raw 32-byte Ed25519 seed (Data)
// addEd25519FromRawKey is sync `throws`, but lives on the OZExternalSignerManager
// actor, so call it with `try await`:
let publicKey = try await kit.externalSigners.addEd25519FromRawKey(
    secretKeyBytes: rawSeedBytes,
    verifierAddress: "CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD2KM"
)

// canSignEd25519For is non-async but actor-isolated, so await it too:
let canSign = await kit.externalSigners.canSignEd25519For(
    verifierAddress: "CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD2KM",
    publicKey: publicKey
)
```

`addEd25519FromRawKey` throws `SmartAccountValidationException.InvalidInput` when `secretKeyBytes` is not exactly 32 bytes or `verifierAddress` is not a valid `C…` strkey. For hardware wallets, HSMs, or remote signers, supply `config.externalEd25519Adapter` so the raw seed never enters process memory:

```swift
public protocol OZExternalEd25519SignerAdapter: Sendable {
    func canSignFor(verifierAddress: String, publicKey: Data) -> Bool
    func signAuthDigest(authDigest: Data, publicKey: Data) async throws -> Data
}
```

### Standalone construction (advanced)

The multi-signer pipeline always uses `kit.externalSigners`. Construct a manager directly only for advanced use outside a kit.

```swift
public init(
    networkPassphrase: String,
    walletAdapter: OZExternalWalletAdapter? = nil,
    ed25519Adapter: OZExternalEd25519SignerAdapter? = nil
)
```

---

## Events

`kit.events` is an `OZSmartAccountEventEmitter`. Subscribe to a specific event type via `on(_:listener:)`, to all events via `addListener(_:)`, or once via `once(_:listener:)`.

> Subscribe to `kit.events` BEFORE the first kit use so synchronously-emitted events (e.g. `walletConnected` during a connect) are not missed. `emit` runs each listener synchronously on the calling thread — hop to the main actor inside the closure before touching UI state.

### Event types

```swift
public enum OZSmartAccountEvent {
    case walletConnected(contractId: String, credentialId: String)
    case walletConnectedHeadless(contractId: String)   // connectToContract: no passkey credential
    case walletDisconnected(contractId: String)
    case credentialCreated(credential: OZStoredCredential)
    case credentialDeleted(credentialId: String)
    case sessionExpired(contractId: String, credentialId: String)
    case transactionSigned(contractId: String, credentialId: String?)
    case transactionSubmitted(hash: String, success: Bool)
    case credentialSyncFailed(credentialId: String, error: Error)
}

public enum OZSmartAccountEventType: String {
    case walletConnected = "WalletConnected"
    case walletConnectedHeadless = "WalletConnectedHeadless"
    case walletDisconnected = "WalletDisconnected"
    case credentialCreated = "CredentialCreated"
    case credentialDeleted = "CredentialDeleted"
    case sessionExpired = "SessionExpired"
    case transactionSigned = "TransactionSigned"
    case transactionSubmitted = "TransactionSubmitted"
    case credentialSyncFailed = "CredentialSyncFailed"
}
```

### Type-specific subscription

```swift
let unsub: OZSmartAccountEventUnsubscribe = kit.events.on(.walletConnected) { event in
    if case let .walletConnected(contractId, _) = event {
        print("Connected to \(contractId)")
    }
}
// Later:
unsub()
```

```swift
// WRONG: kit.events.on { event in ... } — `on` requires an event-type discriminator
// CORRECT: kit.events.on(.transactionSubmitted) { event in ... }
//          (use addListener(_:) for a type-agnostic listener)
```

### One-shot subscription

```swift
kit.events.once(.transactionSubmitted) { event in
    if case let .transactionSubmitted(hash, success) = event {
        print("First tx: \(hash), ok=\(success)")
    }
}
```

### Type-agnostic subscription

```swift
let unsub = kit.events.addListener { event in
    switch event {
    case let .walletConnected(contractId, _):
        print("Connected: \(contractId)")
    case let .transactionSubmitted(hash, success):
        print("Tx \(hash): success=\(success)")
    default:
        break
    }
}
```

### Error handler

Listener errors are swallowed by default to protect other listeners. Install an error handler for debugging:

```swift
kit.events.setErrorHandler { event, error in
    print("Listener failed on \(event.eventTypeTag): \(error)")
}
```

### Other API

```swift
kit.events.removeAllListeners(eventType: "WalletConnected")  // clears only that type's listeners
kit.events.removeAllListeners()                              // clears typed + global listeners
let n = kit.events.listenerCount(eventType: "WalletConnected")
```

### transactionSubmitted semantics

`success == true` on `transactionSubmitted` means the network accepted the transaction for inclusion — not that it was confirmed in a ledger. Use `OZTransactionResult.success` (from `transfer`/`contractCall`) for confirmed state.

---

## Indexer

`OZIndexerClient` queries an off-chain index of smart-account contracts keyed by credential ID and signer address. Its lookups list every wallet that holds a passkey as a signer, as unverified candidates. A passkey connect finds the wallet at the passkey's derived addresses and reads the indexer only for a wallet's creation transaction. Use the client also for fetching on-chain state without iterating context rules by hand.

`kit.indexerClient` is populated when `config.indexerUrl` is set, **or** when `OZIndexerClient.defaultIndexerUrls` has a default URL for `config.networkPassphrase` (testnet and mainnet are covered). It is `nil` only for custom networks with no explicit `indexerUrl`.

```swift
// WRONG: kit.indexerClient!.lookupByCredentialId(...) — force-unwrap; guard instead
// CORRECT: guard let indexer = kit.indexerClient else { /* no indexer configured */ return }
```

### Construction

```swift
public init(
    indexerUrl: String,
    timeoutMs: Int64 = OZConstants.defaultIndexerTimeoutMs,  // 10_000
    urlSession: URLSession? = nil
) throws

public static let defaultIndexerUrls: [String: String]
public static func getDefaultUrl(networkPassphrase: String) -> String?
public static func forNetwork(
    networkPassphrase: String,
    timeoutMs: Int64 = OZConstants.defaultIndexerTimeoutMs,
    urlSession: URLSession? = nil
) -> OZIndexerClient?
```

Direct construction (standalone, outside the kit):

```swift
guard let indexer = OZIndexerClient.forNetwork(networkPassphrase: Network.testnet.passphrase) else {
    fatalError("No default indexer URL for this network")
}
```

The initializer throws `SmartAccountConfigurationException.InvalidConfig` for a blank, non-HTTPS (except `http://localhost`), or host-less URL. `close()` releases the underlying `URLSession`; the kit handles this automatically when the client is reached via `kit.indexerClient`.

### lookupByCredentialId

Finds contracts where a WebAuthn credential is registered as a signer, as unverified candidates. Accepts the Base64URL-encoded credential ID; the client converts it to hex for the HTTP call.

```swift
public func lookupByCredentialId(credentialId: String) async throws -> OZCredentialLookupResponse

let response = try await indexer.lookupByCredentialId(credentialId: auth.credentialId)
for c in response.contracts {
    print("\(c.contractId) (\(c.contextRuleCount) rules)")
}
```

Throws `SmartAccountValidationException.InvalidInput` when `credentialId` is not valid Base64URL, `SmartAccountIndexerException.RequestFailed` on HTTP errors and for an answer that is not well-formed in the indexer's schema version 2, or `SmartAccountIndexerException.Timeout`.

### lookupByAddress

Finds contracts where an address is a delegated or native signer. Accepts both `G…` and `C…` addresses.

```swift
public func lookupByAddress(address: String) async throws -> OZAddressLookupResponse
```

```swift
// indexer: an OZIndexerClient (kit.indexerClient, or constructed directly)
let contracts = try await indexer.lookupByAddress(address: "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ").contracts
```

### getContract / getStats / isHealthy

```swift
public func getContract(contractId: String) async throws -> OZContractDetailsResponse
public func getStats() async throws -> OZIndexerStatsResponse
public func isHealthy() async -> Bool   // never throws; false on any error
```

```swift
// indexer: an OZIndexerClient (kit.indexerClient, or constructed directly)
let details = try await indexer.getContract(contractId: "CB3FU6M3TOAGRBLN5WDLXL6A7VR5SSRGULMXQQOABNMPS25YRJ4CN5VV")
for rule in details.contextRules {
    print("Rule \(rule.contextRuleId): \(rule.signers.count) signers, \(rule.policies.count) policies")
}

if await indexer.isHealthy() == false {
    // Fall back to deterministic derivation + on-chain verification.
}
```

### Response types

```swift
public struct OZCredentialLookupResponse {
    public let credentialId: String                  // Base64URL
    public let contracts: [OZIndexedContractSummary] // unverified candidates
    public let count: Int
    public let schema: Int                           // 2
    public let complete: Bool
    public let indexedThroughLedger: Int
    public let incompleteReasons: [String]?
    // init requires schema, complete and indexedThroughLedger; incompleteReasons defaults to nil
}

public struct OZAddressLookupResponse {
    public let signerAddress: String
    public let contracts: [OZIndexedContractSummary]
    public let count: Int
}

public struct OZContractDetailsResponse {
    public let contractId: String
    public let summary: OZIndexedContractSummary
    public let contextRules: [OZIndexedContextRule]
}

public struct OZIndexedContractSummary {
    public let contractId: String
    public let contextRuleCount: Int
    public let externalSignerCount: Int
    public let delegatedSignerCount: Int
    public let nativeSignerCount: Int
    public let firstSeenLedger: Int
    public let lastSeenLedger: Int
    public let contextRuleIds: [Int]
}

public struct OZIndexedContextRule {
    public let contextRuleId: Int
    public let signers: [OZIndexedSigner]
    public let policies: [OZIndexedPolicy]
}

public struct OZIndexedSigner {
    public let signerType: String      // "External" | "Delegated" | "Native"
    public let signerAddress: String?  // populated for Delegated/Native
    public let credentialId: String?   // HEX, populated for External
}

public struct OZIndexedPolicy {
    public let policyAddress: String
    public let installParams: [String: OZJSONValue]?
}
```

To find contracts for a passkey, pass its Base64URL credential ID straight to `lookupByCredentialId(credentialId:)` — the client converts to hex internally. `OZIndexedSigner.credentialId` (hex, from indexer scans) is informational; the realistic flow never cross-compares the two encodings.

---

## Deterministic Address Derivation

A smart account's contract address is deterministic given the same credential ID, deployer, and network passphrase — a direct consequence of how Soroban computes contract IDs.

```swift
public static func deriveContractAddress(
    credentialId: Data,           // raw bytes, NOT Base64URL
    deployerPublicKey: String,    // deployer G-address
    networkPassphrase: String
) throws -> String                // C-address
```

```swift
// Data(base64URLEncoded:) is a throwing initializer (NOT an optional init) — do not force-unwrap.
let credentialIdBytes = try Data(base64URLEncoded: walletResult.credentialId)
let derived = try SmartAccountUtils.deriveContractAddress(
    credentialId: credentialIdBytes,
    deployerPublicKey: deployer.accountId,
    networkPassphrase: Network.testnet.passphrase
)
```

Algorithm:

```
salt          = SHA-256(credentialId)
deployerAddr  = SCAddress::Account(deployerPublicKey)
networkId     = SHA-256(networkPassphrase as UTF-8)
preimage      = HashIDPreimage::ContractID { networkId, FromAddress { deployerAddr, salt } }
contractBytes = SHA-256(XDR_encode(preimage))
contractId    = contractBytes.encodeContractId()
```

Use this for wallet discovery without an indexer: derive the address, then verify it exists via the RPC `getContractData` for the contract-instance ledger key.

### Also exposed

```swift
public static func getContractSalt(credentialId: Data) -> Data
public static func normalizeSignature(_ derSignature: Data) throws -> Data
public static func extractPublicKeyFromRegistration(
    publicKey: Data? = nil,
    authenticatorData: Data? = nil,
    attestationObject: Data? = nil
) throws -> Data
```

`normalizeSignature` converts a DER-encoded secp256r1 signature to 64-byte compact `r || s` with low-S normalization — required for Soroban verification.

---

## Deployer Details

The deployer is the Stellar keypair whose `G…` address authorizes the deployment. Its public key participates in contract-address derivation, so the address is deterministic per deployer + credential.

Every deployer, the shared default included, must exist as an account on the network, and the weights of the deployer's signatures together must meet the account's medium threshold. The network checks this when it verifies the deployer's authorization. The shared default deployer's account exists on testnet and mainnet.

### Default deployer

```swift
// Internally: KeyPair from a seed of SHA-256("openzeppelin-smart-account-kit")
let defaultDeployer = try await OZSmartAccountConfig.createDefaultDeployer()
```

When `deployerKeypair` and `deployerSigner` are `nil`, this default is used. The default deployer's seed is **publicly derivable**: anyone who knows the SDK can reconstruct the keypair. This is safe by design: the deployer has no post-deploy authority. After deployment only the configured signers can authorize operations; the deployer is not a signer, not an admin, and cannot move funds.

Because anyone can derive its key, the kit never uses it as a transaction source or fee payer, so it needs a relayer (see [OZSubmissionMethod](#ozsubmissionmethod)). It also has no attribution.

### Custom deployer

```swift
import stellarsdk

// rpcUrl, passphrase, wasmHash, verifier, authDigestSchemes: as in the standard configuration
// secretSeedString: the secret seed ("S...") of your deployer account
let myDeployer = try KeyPair(secretSeed: secretSeedString)

let config = try OZSmartAccountConfig(
    rpcUrl: rpcUrl,
    networkPassphrase: passphrase,
    accountWasmHash: wasmHash,
    webauthnVerifierAddress: verifier,
    deployerKeypair: myDeployer,
    authDigestSchemes: authDigestSchemes
)
```

A passkey connect accepts only wallets at addresses derived from the configured deployer and the `acceptedDeployers` entries; list a former deployer there. Indexer lookups list candidate wallets, unverified; a connect never takes its wallet from them.

### Deployer signer

`deployerSigner` (`OZDeployerSigner`) deploys from your own deployer account while its secret key stays on your backend. `address` must be the deployer's `G…` address; setting `deployerKeypair` too, or another address kind, throws `SmartAccountConfigurationException.InvalidConfig`. `getDeployer()` then returns the keypair of `address` without a secret key.

- The kit builds the deployment as for the shared default deployer. `signAuthEntry(entryXdr:)` receives the deployer's authorization entry as base64 `SorobanAuthorizationEntry` XDR, complete except for its signature, and returns the signed entry in the same encoding.
- The kit deploys the returned entry as it is; the network accepts it when its signatures reach the deployer account's medium threshold. If the signer throws or does not return a valid entry, the call throws `SmartAccountTransactionException.SigningFailed` (5002). `deployPendingCredential` tries the deployment again, also after the network refused the signatures.
- `autoSubmit: true` needs a relayer: the kit sends the host function with the signed entry. Without `relayerUrl`, or with `forceMethod: .rpc`, it throws `SubmissionFailed` (5003): `createWallet` before the passkey prompt, `deployPendingCredential` before the build. `autoSubmit: false` returns `relayerPayload` and needs no relayer.
- A relayer that filters deployments must allow the deployer address and the account WASM hash.
- Wallet addresses derive from the deployer address, the credential ID, and the network. To move a released app off a `deployerKeypair` of your own deployer account, add a signer whose weight reaches the account's medium threshold, and keep its key on your backend. Release a `deployerSigner` for the same address, and set the account's `masterKeyWeight` to 0 once users have updated. Before that, the remaining signers' weights must also reach the high threshold, or nobody can change the account's signers or thresholds again. From then on, app versions with the old key can no longer create wallets or pay fees with it; they still connect.
- Wallet transactions go only through the relayer, as host function and auth entries; envelope routes throw `SubmissionFailed` (5003). See [OZSubmissionMethod](#ozsubmissionmethod).

```swift
import Foundation
import stellarsdk

final class BackendDeployerSigner: OZDeployerSigner {
    let address: String
    private let signingUrl: URL
    private let sessionToken: String

    init(address: String, signingUrl: URL, sessionToken: String) {
        self.address = address
        self.signingUrl = signingUrl
        self.sessionToken = sessionToken
    }

    func signAuthEntry(entryXdr: String) async throws -> String {
        var request = URLRequest(url: signingUrl)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // The backend signs only for users it has authenticated.
        request.setValue("Bearer \(sessionToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(["entryXdr": entryXdr])
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        // The backend answers {"entryXdr": "<the signed entry, base64 XDR>"}.
        guard let signed = try JSONDecoder().decode([String: String].self, from: data)["entryXdr"] else {
            throw URLError(.cannotParseResponse)
        }
        return signed
    }
}

// deployerAccountId: your deployer's G... address; its secret key stays on the backend
// sessionToken: the signed-in user's token for your backend
let config = try OZSmartAccountConfig(
    // ...required fields...
    deployerSigner: BackendDeployerSigner(
        address: deployerAccountId,
        signingUrl: URL(string: "https://api.example.com/deployer/sign")!,
        sessionToken: sessionToken
    ),
    relayerUrl: "https://relayer.example.com"
)
```

The backend checks that the entry creates one of your wallets before it signs. A signature on anything else lets a caller deploy other code, or other wallets, with your deployer. `signDeployerEntry` signs with `signingKey`, a signer of the deployer account. It signs only an entry of your deployer address that creates your account WASM from that address, with no sub-invocations, your constructor policies, and exactly one External signer that names your WebAuthn verifier. Its key data, 256 bytes at most, holds a 65-byte P-256 public key followed by a credential ID, and the salt must equal the SHA-256 of that credential ID. Signing with the backend's network makes an entry for another network fail. For an account whose keys reach the medium threshold only together, call `sign(signer:network:)` once per key in ascending order of the raw public keys (not of the `G...` strings): it appends in call order.

```swift
import Foundation
import stellarsdk

struct DeployerEntryRefused: Error {
    let reason: String
}

// deployerAddress: your deployer's G... address
// signingKey: a signer of the deployer account with its secret key, from the backend's key store
// network: the network your backend deploys on
// accountWasmHash: the 64-character hex hash of your account WASM
// webauthnVerifierAddress: the C... address of your WebAuthn verifier
// expectedPolicies: your constructor policies as the kit sends them, .map([]) for none
func signDeployerEntry(
    _ entryXdr: String,
    deployerAddress: String,
    signingKey: KeyPair,
    network: Network,
    accountWasmHash: String,
    webauthnVerifierAddress: String,
    expectedPolicies: SCValXDR
) throws -> String {
    var entry = try SorobanAuthorizationEntryXDR(fromBase64: entryXdr)
    guard case .account(let entryAddress) = entry.credentials.addressCredentials?.address,
          entryAddress.accountId == deployerAddress,
          case .createContractV2HostFn(let create) = entry.rootInvocation.function,
          entry.rootInvocation.subInvocations.isEmpty,
          case .fromAddress(let contractIdPreimage) = create.contractIDPreimage,
          case .account(let deployerKey) = contractIdPreimage.address,
          deployerKey.accountId == deployerAddress,
          case .wasm(let wasmHash) = create.executable,
          wasmHash.wrapped == accountWasmHash.data(using: .hexadecimal) else {
        throw DeployerEntryRefused(reason: "not a wallet creation with this deployer and account WASM")
    }
    guard create.constructorArgs.count == 2,
          case .vec(let signers?) = create.constructorArgs[0], signers.count == 1,
          case .vec(let signer?) = signers[0], signer.count == 3,
          case .symbol("External") = signer[0],
          case .address(let verifier) = signer[1],
          try XDREncoder.encode(verifier) == XDREncoder.encode(SCAddressXDR(contractId: webauthnVerifierAddress)),
          case .bytes(let keyData) = signer[2], keyData.count > 65, keyData.count <= 256,
          try XDREncoder.encode(create.constructorArgs[1]) == XDREncoder.encode(expectedPolicies) else {
        throw DeployerEntryRefused(reason: "unexpected constructor arguments")
    }
    // Key data is the 65-byte public key followed by the credential ID.
    guard (try? SmartAccountUtils.extractPublicKeyFromRegistration(publicKey: Data(keyData.prefix(65)))) != nil else {
        throw DeployerEntryRefused(reason: "key data does not start with a P-256 public key")
    }
    let credentialId = Data(keyData.dropFirst(65))
    guard contractIdPreimage.salt.wrapped == credentialId.sha256Hash else {
        throw DeployerEntryRefused(reason: "salt does not match the credential ID")
    }
    try entry.sign(signer: signingKey, network: network)
    return Data(try XDREncoder.encode(entry)).base64EncodedString()
}
```

### Going to mainnet

- Set `networkPassphrase = Network.public.passphrase`.
- Point `rpcUrl` at a mainnet Soroban RPC (not `https://soroban-testnet.stellar.org`).
- Leave `autoFund: false` and do not call `fundWallet`; both are testnet-only ([fundWallet](#fundwallet)). Fund mainnet accounts out-of-band with real XLM.
- Configure a relayer, or replace the default deployer with a funded custom `deployerKeypair`.
- Shorten `signatureExpirationLedgers` for high-value flows.
- Audit the `storage` adapter — `OZInMemoryStorageAdapter` silently loses credentials on process exit, permanently locking users out of mainnet funds.
- Replace testnet-only contract addresses (WASM hash, WebAuthn verifier, policy contracts) with their mainnet values; cross-check against the network passphrase.

---

## Error Handling

Every kit exception is a subclass of `SmartAccountException` carrying a `code: SmartAccountErrorCode` and a `message: String`. The async throwing methods of `OZSmartAccountKit`, its operations and managers, `OZSmartAccountConfig`, and `OZIndexerClient` throw Swift's `CancellationError` when the app cancels their task. They check cancellation before passkey prompts, connection changes, session writes or removal, and stored-credential updates or deletion. A transaction already submitted stays submitted. A `connectWallet` call canceled after it saved the session still connects the kit and emits `walletConnected`, then throws `CancellationError`. `CancellationError` is not a `SmartAccountException`.

```swift
public class SmartAccountException: Error, CustomStringConvertible {
    public let code: SmartAccountErrorCode
    public let message: String
    public let cause: Error?
}
```

### Exception hierarchy

Each domain exception is a subclass with nested concrete classes (`NotConnected`, `NotFound`, etc.) and lowercase static factory methods.

| Base | Codes | Nested variants |
|------|-------|-----------------|
| `SmartAccountConfigurationException` | 1001–1002 | `InvalidConfig`, `MissingConfig` |
| `SmartAccountWalletException` | 2001-2003, 2005-2008 | `NotConnected`, `AlreadyExists`, `NotFound`, `CodeNotAccepted`, `ProvenanceUnverified`, `OwnershipUnverified`, `IndexerBehind` |
| `SmartAccountCredentialException` | 3001–3004 | `NotFound`, `AlreadyExists`, `Invalid`, `DeploymentFailed` |
| `WebAuthnException` | 4001–4004 | `RegistrationFailed`, `AuthenticationFailed`, `NotSupported`, `Cancelled` |
| `SmartAccountTransactionException` | 5001–5004 | `SimulationFailed`, `SigningFailed`, `SubmissionFailed`, `Timeout` |
| `SmartAccountSignerException` | 6001–6002 | `NotFound`, `Invalid` |
| `SmartAccountValidationException` | 7001–7003 | `InvalidAddress`, `InvalidAmount`, `InvalidInput` |
| `SmartAccountStorageException` | 8001–8002 | `ReadFailed`, `WriteFailed` |
| `SmartAccountSessionException` | 9001–9002 | `Expired`, `Invalid` |
| `SmartAccountIndexerException` | 10001–10002 | `RequestFailed`, `Timeout` |

`SmartAccountWalletException.CodeNotAccepted` (2005, `.walletCodeNotAccepted`) carries three properties:

```swift
public let contractId: String?           // the refused smart account
public let actualWasmHash: String?       // lowercase hex; nil when the account runs no WASM code
public let acceptedWasmHashes: [String]  // the list the check applied, lowercase
```

Its two messages:

```text
Smart account <contractId> runs code <actualWasmHash> that is not in acceptedWasmHashes. If the account was upgraded on purpose, add this hash to acceptedWasmHashes.
Smart account <contractId> runs no WASM code, so it cannot match acceptedWasmHashes.
```

### Handling pattern

```swift
// kit: an OZSmartAccountKit from OZSmartAccountKit.create(config:) (see setup)
do {
    let wallet = try await kit.walletOperations.createWallet(userName: "Alice", autoSubmit: true)
    print("Created: \(wallet.contractId)")
} catch let e as WebAuthnException.Cancelled {
    print("User cancelled biometric prompt")
} catch is CancellationError {
    print("Wallet creation cancelled by the app")
} catch let e as WebAuthnException.AuthenticationFailed {
    print("WebAuthn authentication failed: \(e.message)")
} catch let e as WebAuthnException.NotSupported {
    print("WebAuthn not configured: \(e.message)")
} catch let e as SmartAccountConfigurationException.MissingConfig {
    print("Missing configuration: \(e.message)")
} catch let e as SmartAccountTransactionException.SimulationFailed {
    print("Simulation failed: \(e.message)")
} catch let e as SmartAccountWalletException.NotFound {
    print("Wallet not found on-chain: \(e.message)")
} catch let e as SmartAccountException {
    print("Error [\(e.code.code)]: \(e.message)")
}
```

### wrapError (utility)

```swift
let wrapped = SmartAccountException.wrapError(someError, defaultCode: .invalidInput)
```

Wraps a non-SDK error into the appropriate `SmartAccountException` subclass; an existing `SmartAccountException` passes through unchanged.

---

## Contract Limits

OZ smart-account limits and defaults, enforced client-side and on-chain:

| Constant | Value |
|----------|-------|
| `OZConstants.maxSigners` (per context rule) | 15 |
| `OZConstants.maxPolicies` (per context rule) | 5 |
| `OZConstants.defaultSessionExpiryMs` | 604_800_000 (7 days) |
| `OZConstants.defaultTimeoutSeconds` | 30 |
| `OZConstants.defaultRelayerTimeoutMs` | 360_000 (6 min) |
| `OZConstants.defaultIndexerTimeoutMs` | 10_000 |
| `OZConstants.friendbotReserveXlm` | 5 |
| `AppleWebAuthnProvider.defaultTimeoutMs` | 60_000 |

See [smart_accounts_policies.md](./smart_accounts_policies.md) for adding signers and policies under these limits.
