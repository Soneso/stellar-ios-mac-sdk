# Smart Account Kit

The Smart Account Kit provides passkey-authenticated smart accounts on Stellar using OpenZeppelin's Soroban contracts. Users authenticate with biometrics (Face ID, Touch ID, or a hardware security key) instead of managing secret keys. The SDK handles wallet creation, contract deployment, transaction signing, signer management, and policy enforcement across iOS and macOS.

> [!CAUTION]
> This SDK's smart-account support, its smart-account demo app, and the relayer proxy that the demo app uses have not received an independent third-party security audit.
> Defects can cause unauthorized transactions, loss of access, or permanent asset loss.
> The OpenZeppelin Stellar contracts behind the smart accounts have a [separate audit](https://www.openzeppelin.com/news/stellar-contracts-rc-v0.7.0-audit) with a different scope.
> The contract builds in current use come from later source revisions than that audit covers.
> Do not store or control assets you cannot afford to lose.
> Limit balances, signer permissions, policy allowances, and relayer permissions.
> Monitor your wallets and keep a recovery path, such as a backup signer.
> Keep a signer that can authorize an upgrade of the wallet contract.
> You use this software and related services at your own risk.
> It comes without warranty under the [Apache License 2.0](../../LICENSE). See also [SECURITY.md](../../SECURITY.md).

New to smart accounts? Start with the [onboarding guide](onboarding.md) for background on how smart accounts, passkeys, and the on-chain contracts work.

For a runnable iOS and macOS reference implementation, see the [demo app](https://github.com/Soneso/ios-oz-smartaccount-demo).

## Overview

A smart account is a Soroban contract that replaces traditional Stellar key management with programmable authorization. Each smart account supports:

- **Passkey authentication**: Users sign transactions with WebAuthn (secp256r1) instead of Ed25519 secret keys
- **Multiple signers**: Combine passkeys, delegated Stellar accounts, and Ed25519 keys on a single account. All three signer types support full multi-signer signing through the `OZMultiSignerManager` pipeline.
- **Context rules**: Define different authorization requirements for different operation types
- **Policies**: Enforce authorization constraints such as spending limits and multi-signature thresholds, or add custom policy contracts
- **Fee sponsoring**: Submit transactions through a relayer so users never pay gas fees
- **Credential lookup**: Optional indexer lookup that lists the smart-account contracts holding a passkey credential, as unverified candidates
- **Session management**: Silent reconnection without re-authentication for 7 days (configurable)

The kit wraps the OpenZeppelin smart account contracts deployed on Soroban. The on-chain contract stores signers and policies; the SDK handles WebAuthn ceremonies, transaction assembly, authorization entry signing, and submission.

## Architecture

The kit is split into two layers: a protocol-agnostic `core/` layer (signer types, signature wrappers, the `WebAuthnProvider` protocol, and crypto helpers usable by any Soroban `CustomAccountInterface` contract) and an OpenZeppelin-specific `oz/` layer (the kit, managers, relayer/indexer clients, and storage adapters).

```
+-----------------------------------------------------------------------+
|                         Your Application                              |
+-----------------------------------------------------------------------+
        |
        v
+-----------------------------------------------------------------------+
|                       OZSmartAccountKit                               |
|  Entry point. Created via OZSmartAccountKit.create(config:).          |
|  Provides sub-managers as properties:                                 |
|                                                                       |
|  +-----------------------+  +----------------------------+            |
|  | walletOperations      |  | transactionOperations      |            |
|  | (OZWalletOperations)  |  | (OZTransactionOperations)  |            |
|  +-----------------------+  +----------------------------+            |
|  +-----------------------+  +------------------------------+          |
|  | signerManager         |  | contextRuleManager           |          |
|  | (OZSignerManager)     |  | (OZContextRuleManager)       |          |
|  +-----------------------+  +------------------------------+          |
|  +-----------------------+  +------------------------------+          |
|  | policyManager         |  | multiSignerManager           |          |
|  | (OZPolicyManager)     |  | (OZMultiSignerManager)       |          |
|  +-----------------------+  +------------------------------+          |
|  +-----------------------+  +------------------------------+          |
|  | credentialManager     |  | events                       |          |
|  | (OZCredentialManager) |  | (OZSmartAccountEventEmitter) |          |
|  +-----------------------+  +------------------------------+          |
+-----------------------------------------------------------------------+
        |                    |                      |
        v                    v                      v
+------------------+  +------------------+  +-----------------------+
| WebAuthnProvider |  | OZStorageAdapter   |  | OZExternalWalletAdapter |
| (platform impl)  |  | (platform impl)  |  | (optional)            |
+------------------+  +------------------+  +-----------------------+

        OZSmartAccountKit also uses:

+----------------+  +------------------+  +---------------------+
| SorobanServer  |  | OZRelayerClient  |  | OZIndexerClient     |
| (Soroban RPC)  |  | (fee sponsoring) |  | (credential lookup) |
+----------------+  +------------------+  +---------------------+
```

**OZSmartAccountKit** is the single entry point. It holds configuration, connection state (`isConnected`, `credentialId`, `contractId`), and exposes all operations through sub-managers. Each sub-manager receives a reference to the kit and uses its Soroban server, relayer, indexer, and storage internally.

**WebAuthnProvider** is a platform-specific protocol you implement, or use the provided implementation. It triggers the OS-level biometric prompt and returns raw WebAuthn attestation/assertion data.

**OZStorageAdapter** persists credentials and sessions. The SDK includes an in-memory adapter for testing and platform-storage adapters for production (see the Configuration Reference).

**External signing** flows through one kit-owned `OZExternalSignerManager`, exposed as `kit.externalSigners` — the single front door for all external (non-passkey) signers. Supply adapters for external wallet signers (e.g. Freighter or WalletConnect) and for raw Ed25519 signers (e.g. an HSM or remote signing service) via configuration, or register in-memory keypairs at runtime. See the [demo app](https://github.com/Soneso/ios-oz-smartaccount-demo) for examples.

The kit and its managers are safe to share across `async` contexts; storage adapters are `public actor` types, so their methods are implicitly async from outside the actor.

## Quick Start

This example configures the kit, creates a wallet, and sends a transfer.

```swift
import stellarsdk

// Step 1: Configure the kit
//
// Required fields come from the OpenZeppelin deployment:
// - rpcUrl: Soroban RPC endpoint
// - networkPassphrase: Stellar network identifier
// - accountWasmHash: SHA-256 hash of the smart account WASM (64-char hex)
// - webauthnVerifierAddress: deployed WebAuthn verifier contract (C-address)
//
// Optional fields configure platform adapters and services.

let provider = try AppleWebAuthnProvider(
    rpId: "wallet.example.com",
    rpName: "Example Wallet"
)

let config = try OZSmartAccountConfig(
    rpcUrl: "https://soroban-testnet.stellar.org",
    networkPassphrase: Network.testnet.passphrase,
    accountWasmHash: "<64-char hex WASM hash>",
    webauthnVerifierAddress: "<C-address of the WebAuthn verifier>",
    relayerUrl: "https://relayer.example.com",   // sponsors fees; required to submit with the default deployer
    indexerUrl: nil,                             // optional: defaults to a per-network URL
    webauthnProvider: provider,
    storage: OZKeychainStorageAdapter()           // optional: defaults to OZInMemoryStorageAdapter
)

// Step 2: Create the kit

let kit = OZSmartAccountKit.create(config: config)

// Step 3: Create a new wallet
//
// Triggers a WebAuthn registration ceremony (biometric prompt), derives a
// deterministic contract address, deploys the smart account contract, and
// funds it via Friendbot (testnet).

let wallet = try await kit.walletOperations.createWallet(
    userName: "Alice",
    autoSubmit: true,
    autoFund: true,
    nativeTokenContract: "<C-address of native XLM SAC>"
)

// wallet.credentialId         -- Base64URL-encoded credential ID
// wallet.contractId           -- Stellar C-address of the deployed contract
// wallet.publicKey            -- 65-byte uncompressed secp256r1 public key
// wallet.transactionHash      -- deployment tx hash (set when autoSubmit = true)
// wallet.fundResult           -- funding outcome; check fundResult?.success

// Step 4: Transfer tokens
//
// Triggers a WebAuthn authentication ceremony (biometric prompt) to sign the
// authorization entry. If a relayer is configured, the transaction is fee-sponsored.

let result = try await kit.transactionOperations.transfer(
    tokenContract: "<C-address of token contract>",
    recipient: "<recipient G-address>",
    amount: "10"  // decimal amount; stroop conversion is automatic
)

if result.success {
    print("Transfer succeeded. Hash: \(result.hash ?? "")")
} else {
    print("Transfer failed: \(result.error ?? "unknown error")")
}

// Step 5: Disconnect when done
//
// Clears in-memory state and stored session. Credentials remain in storage
// for reconnection.

try await kit.disconnect()
```

The build in `accountWasmHash` needs a digest scheme from the built-in table or from `authDigestSchemes`; see [Accepted account code](#accepted-account-code).

### Reconnecting to an Existing Wallet

On app relaunch, use a two-phase connect pattern. Phase 1 silently restores the session without prompting the user. If no session exists, show a connect button and let the user trigger Phase 2.

A connect to a wallet whose build is not in `acceptedWasmHashes` throws `SmartAccountWalletException.CodeNotAccepted` (see [Accepted account code](#accepted-account-code)). A passkey connect also throws `ProvenanceUnverified` when the wallet's creation does not verify; its `reason` names why, and `reason.isPermanent` tells whether a retry can pass. It throws `OwnershipUnverified` when the passkey does not prove control of a signer. These three refusals end the connection to that wallet and remove its session. It throws `IndexerBehind` when the indexer has not caught up with the wallet's creation yet; retry later.

A silent restore reconnects without a prompt only when this device approved the session's wallet or added the passkey to it. This device approved a wallet for a passkey when that passkey's stored credential records that this device verified the wallet's creation and the passkey; it covers that one passkey and that one wallet. The restore clears the session when the session has expired, or when this device neither approved its wallet nor added the passkey to it. It does the same when the restore is refused with one of these three errors or finds no wallet (`NotFound`). It then returns `nil`, or prompts with `prompt: true`; [connectWallet(...)](api-reference.md#connectwallet) gives the events and the connection it ends.

```swift
import stellarsdk

// kit is the OZSmartAccountKit configured in the Quick Start above

// Phase 1: Silent restore at app launch (no biometric prompt)
if let connection = try await kit.walletOperations.connectWallet() {
    switch connection {
    case let .connected(_, contractId, _):
        print("Reconnected to \(contractId)")
    case .ambiguous:
        break  // Unreachable for the silent restore path
    }
} else {
    // No usable session -- show a "Connect" button
}

// Phase 2: User taps "Connect" -- triggers WebAuthn if no session
if let connection = try await kit.walletOperations.connectWallet(
    options: OZConnectWalletOptions(prompt: true)
) {
    switch connection {
    case let .connected(_, contractId, _):
        print("Connected to \(contractId)")
    case let .ambiguous(credentialId, candidates):
        // Several addresses derived from this passkey hold a wallet, none verified yet.
        // Ask the user to pick one and reconnect with the chosen contractId.
        // `showContractPicker` is your own picker UI -- not provided by the SDK.
        let chosen = await showContractPicker(candidates)
        _ = try await kit.walletOperations.connectWallet(
            options: OZConnectWalletOptions(credentialId: credentialId, contractId: chosen)
        )
    }
}
```

Force fresh authentication when needed (e.g., before sensitive operations):

```swift
import stellarsdk

// kit is the OZSmartAccountKit configured in the Quick Start above
let connection = try await kit.walletOperations.connectWallet(
    options: OZConnectWalletOptions(fresh: true)
)
```

Connect with a known credential ID, optionally with the wallet's contract ID. This skips the session restore. The call prompts for the passkey unless this device approved the wallet or added the passkey to it; it always prompts when `fresh: true` is set. The `contractId` must be an address derived from the passkey or the wallet of its stored credential; otherwise the call throws `ProvenanceUnverified` (`.notDerivedAddress`) before any request. The connect verifies the wallet's code, its creation (unless this device approved the wallet) and the passkey's context rule. With a `contractId`, or a stored credential that names the wallet, the result is never `.ambiguous`. A `contractId` without a `credentialId` throws `InvalidInput`.

```swift
import stellarsdk

// kit is the OZSmartAccountKit configured in the Quick Start above
let connection = try await kit.walletOperations.connectWallet(
    options: OZConnectWalletOptions(
        credentialId: "x3Kq9VbZp1Lr0TnW8YcF2g",
        contractId: "CB3FU6M3TOAGRBLN5WDLXL6A7VR5SSRGULMXQQOABNMPS25YRJ4CN5VV"
    )
)
```

### Retrying Failed Deployments

A wallet created with `createWallet(autoSubmit: false)`, or one whose deployment failed, keeps its credential in local storage. After a creation call that threw, take the credential ID from `credentialManager.getPendingCredentials()` or from the earlier `credentialCreated` event. A call with `autoSubmit: false` leaves the kit's connection and session as they are and returns the signed deployment, so you can submit it yourself: `signedTransactionXdr` with a custom deployer, `relayerPayload` for a relayer with the default deployer. The next step depends on whether the wallet is on chain:

- **Not on chain**: deploy it with `deployPendingCredential`. With `autoSubmit: true`, it connects the kit to the wallet once the network confirms the deployment.
- **On chain**, because you submitted the deployment yourself or a failed call had already deployed it: connect with `connectWallet(options: OZConnectWalletOptions(credentialId: wallet.credentialId))` before you fund or use the wallet. Here `wallet` is the `OZCreateWalletResult` of `createWallet(autoSubmit: false)`. `connectWallet()` without options restores the saved session of the previous wallet, if any.

When you do not know, connect first: the connect throws `SmartAccountWalletException.NotFound` when the wallet is not on chain. See [createWallet(...)](api-reference.md#createwallet) and [connectWallet(...)](api-reference.md#connectwallet).

```swift
// kit is the OZSmartAccountKit configured in the Quick Start above
// wallet: the OZCreateWalletResult of createWallet(autoSubmit: false)
let result = try await kit.walletOperations.deployPendingCredential(
    credentialId: wallet.credentialId,
    autoSubmit: true
)
print("Deployed: \(result.contractId), tx: \(String(describing: result.transactionHash))")
```

### Managing Signers

Add additional signers to a context rule so multiple parties can authorize transactions. On a rule without policies, every rule signer must sign. Later calls that this rule authorizes pass all its signers in `selectedSigners`, or the rule gets a threshold policy:

```swift
// ruleSigners: an OZSelectedSigner for each signer rule 0 holds at that call (see Multi-Signer Operations)
// Add a delegated Stellar account as a signer on the Default context rule (ID 0)
let addResult = try await kit.signerManager.addDelegated(
    contextRuleId: 0,
    address: "<delegated G-address>"
)

// Add a new passkey signer (handles WebAuthn registration, credential storage,
// and on-chain signer addition in one step)
let passkeyResult = try await kit.signerManager.addNewPasskeySigner(
    contextRuleId: 0,
    userName: "Alice backup device",
    selectedSigners: ruleSigners
)
// passkeyResult.credentialId      -- Base64URL-encoded credential ID (no padding)
// passkeyResult.publicKey         -- 65-byte uncompressed secp256r1 public key
// passkeyResult.transactionResult -- on-chain submission result

// Low-level alternative: add a passkey signer with pre-extracted cryptographic materials
let lowLevelResult = try await kit.signerManager.addPasskey(
    contextRuleId: 0,
    publicKey: otherPublicKey,       // 65-byte uncompressed secp256r1 key
    credentialId: otherCredentialId, // raw credential ID bytes
    selectedSigners: ruleSigners
)

// Remove a signer by its on-chain signer ID
let removeResult = try await kit.signerManager.removeSigner(
    contextRuleId: 0,
    signerId: 1,
    selectedSigners: ruleSigners
)
```

### Adding Policies

Policies enforce constraints on context rules. Each context rule supports up to 5 policies. Built-in helpers cover the three OpenZeppelin policy contracts: `addSimpleThreshold`, `addWeightedThreshold`, and `addSpendingLimit`.

```swift
// Require 2-of-3 signers to authorize
let thresholdResult = try await kit.policyManager.addSimpleThreshold(
    contextRuleId: 0,
    policyAddress: "<C-address of the simple-threshold policy>",
    threshold: 2,
    selectedSigners: ruleSigners
)

// Limit spending to 1000 XLM per day. The policy installs only on a callContract rule;
// xlmRuleId is the id of the callContract rule for the native XLM token contract.
let limitResult = try await kit.policyManager.addSpendingLimit(
    contextRuleId: xlmRuleId,
    policyAddress: "<C-address of the spending-limit policy>",
    spendingLimit: "1000",
    periodLedgers: UInt32(StellarProtocolConstants.ledgersPerDay),
    selectedSigners: ruleSigners
)
```

For custom policy contracts beyond the built-in types, use `addPolicy` with policy-specific install parameters:

```swift
import stellarsdk

// kit is the OZSmartAccountKit configured in the Quick Start above
let result = try await kit.policyManager.addPolicy(
    contextRuleId: 0,
    policyAddress: "<C-address of the custom policy>",
    installParams: SCValXDR.map([
        SCMapEntryXDR(
            key: SCValXDR.symbol("my_param"),
            val: SCValXDR.u32(42)
        )
    ]),
    selectedSigners: ruleSigners
)
```

### Multi-Signer Operations

When a context rule requires multiple signers, use `kit.multiSignerManager` to coordinate signatures. `multiSignerTransfer()` handles token transfers. `multiSignerContractCall()` handles arbitrary external contract calls, such as governance votes or multisig swaps, authorized through the matching context rule. `multiSignerExecuteAndSubmit()` routes a call through the smart account's `execute` entry point.

All three signer kinds — passkey (`OZSelectedSigner.passkey`), delegated wallet (`OZSelectedSigner.wallet`), and Ed25519 external (`OZSelectedSigner.ed25519`) — may be mixed in the same `selectedSigners` list. Wallet and Ed25519 signers resolve through the kit-owned `kit.externalSigners` manager: register an in-memory key at runtime (`kit.externalSigners.addFromSecret(...)` / `kit.externalSigners.addEd25519FromRawKey(...)`) or supply an adapter at kit construction (`externalWallet` / `externalEd25519Adapter`).

See the [API Reference](api-reference.md#multi-signer-operations) for `OZSelectedSigner` types, custody models, and registration examples.

### Error Handling

Operations throw typed exceptions from the `SmartAccountException` hierarchy. Async throwing kit operations throw Swift's `CancellationError` when the app cancels their task; see [Errors](api-reference.md#errors) for its scope and [createWallet(...)](api-reference.md#createwallet) for the state a canceled creation leaves:

```swift
import stellarsdk

// kit is the OZSmartAccountKit configured in the Quick Start above
do {
    let wallet = try await kit.walletOperations.createWallet(userName: "Alice", autoSubmit: true)
} catch is WebAuthnException.Cancelled {
    print("User cancelled the biometric prompt")
} catch is CancellationError {
    print("Wallet creation cancelled by the app")
} catch let error as WebAuthnException.NotSupported {
    print("WebAuthn not configured: \(error.message)")
} catch let error as SmartAccountTransactionException.SimulationFailed {
    print("Contract simulation failed: \(error.message)")
} catch let error as SmartAccountTransactionException.SubmissionFailed {
    print("Transaction submission failed: \(error.message)")
} catch is SmartAccountWalletException.NotFound {
    print("Wallet not found on-chain")
} catch let error as SmartAccountException {
    print("Error [\(error.code.rawValue)]: \(error.message)")
}
```

## Configuration Reference

`OZSmartAccountConfig` holds all parameters. Four fields are required; the rest have defaults. The constructor validates inputs and throws `SmartAccountConfigurationException` on invalid values.

### Required Fields

| Field | Type | Description |
|-------|------|-------------|
| `rpcUrl` | `String` | Soroban RPC endpoint URL (for example `https://soroban-testnet.stellar.org`). |
| `networkPassphrase` | `String` | Stellar network passphrase. Use `Network.testnet.passphrase` for testnet or `Network.public.passphrase` for mainnet. |
| `accountWasmHash` | `String` | SHA-256 hash (64 hex characters) of the smart account contract WASM binary. Obtained after uploading the contract to the network. |
| `webauthnVerifierAddress` | `String` | Contract address (C-address, 56 characters) of the deployed WebAuthn signature verifier. Must start with `C`. |

### Optional Fields

| Field | Type | Default | Description |
|-------|------|---------|-------------|
| `deployerKeypair` | `KeyPair?` | `nil` (uses default) | Keypair used for contract deployment. If it and `deployerSigner` are `nil`, derived from `SHA-256("openzeppelin-smart-account-kit")`. See [How wallet deployment works](#how-wallet-deployment-works). |
| `deployerSigner` | `OZDeployerSigner?` | `nil` | Signs the deployment authorization of your own deployer account while its secret key stays on your backend. Excludes `deployerKeypair`. See [Deployer signer](onboarding.md#deployer-signer). |
| `sessionExpiryMs` | `Int64` | `604_800_000` (7 days) | Session duration in milliseconds. Sessions enable reconnection without re-authentication. |
| `signatureExpirationLedgers` | `Int` | `720` (~1 hour) | Auth entry expiration in ledgers (~5 seconds per ledger). Prevents replay attacks. Must be `>= 1`. |
| `timeoutInSeconds` | `Int` | `30` | Sets each transaction's TimeBounds (`max_time = now + timeoutInSeconds`; `0` = no expiry), bounding how long a signed transaction stays valid for submission. Must be `>= 0`. |
| `relayerUrl` | `String?` | `nil` | Relayer endpoint for fee-sponsored transactions. When set, users do not pay gas fees. Required to submit deployments and wallet transactions with the default deployer or a `deployerSigner`. |
| `indexerUrl` | `String?` | `nil` | Indexer endpoint. A device's first passkey connect to a wallet whose creation transaction it has not stored reads that transaction's hash from the indexer. Its lookups list unverified candidates. When `nil`, the built-in default of testnet or mainnet. A URL without HTTPS (or `http://localhost`) or without a host throws `InvalidConfig`. |
| `webauthnProvider` | `WebAuthnProvider?` | `nil` | Platform-specific WebAuthn implementation. Required for `createWallet`, `connectWallet` with `prompt: true` or `fresh: true`, a `credentialId` connect to a wallet this device neither approved nor added the passkey to, `authenticatePasskey`, `addNewPasskeySigner`, `confirmPasskeySigner`, and any passkey-signing flow. Without it these throw `WebAuthnException.NotSupported`. |
| `storage` | `OZStorageAdapter` | `OZInMemoryStorageAdapter()` | Credential and session persistence. Use `OZKeychainStorageAdapter` in production. Per-platform adapters and trade-offs are documented in the [iOS](webauthn-ios.md#storage-adapters) and [macOS](webauthn-macos.md#storage-adapters) setup pages. |
| `externalWallet` | `OZExternalWalletAdapter?` | `nil` | Wallet adapter (e.g., Freighter, Lobstr) backing the adapter custody model for `OZSelectedSigner.wallet` signers. The kit injects it into `kit.externalSigners`. |
| `externalEd25519Adapter` | `OZExternalEd25519SignerAdapter?` | `nil` | Ed25519 adapter (hardware wallet, HSM, remote signing service) backing the adapter custody model for `OZSelectedSigner.ed25519` signers. The kit injects it into `kit.externalSigners`. |
| `maxContextRuleScanId` | `UInt32` | `50` | Upper bound on the context-rule IDs scanned when listing rules without an explicit scan limit. |
| `useUpgradedAuth` | `Bool` | `true` | Credential arm for the kit's internal simulations and the `fundWallet` source-account conversion. `true` uses Protocol 27 `ADDRESS_V2` credentials; set `false` only when a relayer service parses submitted auth XDR with pre-protocol-27 schemas and rejects the V2 credential discriminant. Does not affect delegated external-wallet entries — see `useUpgradedAuthForWalletSigners`. |
| `useUpgradedAuthForWalletSigners` | `Bool` | `true` | Credential arm for delegated external-wallet auth entries (`OZSelectedSigner.wallet` signers). `true` builds `ADDRESS_V2` credentials whose signed preimage carries the wallet address; set `false` only when the wallet software cannot sign the address-bound preimage type. Independent of `useUpgradedAuth`. |
| `authDigestSchemes` | `[String: OZAuthDigestScheme]` | `[:]` | Account WASM hashes (64 hex characters) mapped to the digest their `__check_auth` checks. An entry here takes precedence over the built-in table of three builds. Every hash in `acceptedWasmHashes` needs a scheme from one of the two. See [Accepted account code](#accepted-account-code). |
| `acceptedWasmHashes` | `[String]?` | `nil` (`accountWasmHash` alone) | Account builds the kit connects to and signs for, as WASM hashes (64 hex characters). The list contains `accountWasmHash`. See [Accepted account code](#accepted-account-code). |
| `acceptedDeployers` | `[String]` | `[]` | Deployer accounts (G-addresses) besides the configured deployer whose wallets a passkey connect accepts, such as the deployer of the app's older wallets. |
| `acceptedBirthWasmHashes` | `[String]?` | `nil` (`accountWasmHash` alone) | Account builds a wallet may have been created with, as WASM hashes. The list contains `accountWasmHash`. |
| `acceptedPolicySets` | `[[String: SCValXDR]]` | `[]` | Policy maps a wallet may have been created with besides `defaultPolicies`, keyed by policy contract address. |
| `horizonUrl` | `OZHorizonUrl` | `.networkDefault` | Horizon server a passkey connect reads a wallet's creation transaction from when the transaction is older than the RPC's history: `.networkDefault` (SDF Horizon on testnet and mainnet), `.disabled`, or `.custom` with an HTTPS or `http://localhost` URL. |

### Builder Pattern

For configuration with many optional fields, use the builder:

```swift
import stellarsdk

// myExternalWallet is your OZExternalWalletAdapter, backing the delegated wallet
// custody model; drop the .externalWallet(...) line if you do not use one.
// The two useUpgradedAuth* lines are legacy opt-outs (both default to true);
// drop them unless a relayer or wallet cannot handle Protocol 27 credentials.
let config = try OZSmartAccountConfig.builder(
    rpcUrl: "https://soroban-testnet.stellar.org",
    networkPassphrase: Network.testnet.passphrase,
    accountWasmHash: "<64-char hex WASM hash>",
    webauthnVerifierAddress: "<C-address of the WebAuthn verifier>"
)
    .sessionExpiryMs(86_400_000)  // 1 day
    .relayerUrl("https://relayer.example.com")
    .indexerUrl("https://indexer.example.com")
    .signatureExpirationLedgers(1_440)  // ~2 hours
    .storage(OZKeychainStorageAdapter())
    .externalWallet(myExternalWallet)
    .useUpgradedAuth(false)  // relayer parses auth XDR with pre-protocol-27 schemas
    .useUpgradedAuthForWalletSigners(false)  // wallet cannot sign the address-bound preimage
    .build()
```

### Accepted account code

A smart account is a contract, and the WASM hash of its instance names the code it runs. The kit signs with the digest scheme of that code and trusts its `__check_auth`, so an app pins the builds it knows. The kit refuses to connect to an existing wallet that runs other code and asks no signer to sign for it.

By default the kit accepts `accountWasmHash` alone, the build that `createWallet` deploys.

To keep wallets of other builds usable, such as wallets created under an earlier `accountWasmHash`, list their hashes in `acceptedWasmHashes`. The list contains `accountWasmHash`. Every passkey connect also checks the build a wallet was created with. It checks it against `acceptedBirthWasmHashes`, which defaults to `accountWasmHash` alone: for a wallet this device approved or added the passkey to, the build stored with the credential, otherwise the build in the creation transaction. Wallets created under an earlier build need its hash there, and in `acceptedWasmHashes` while they run it.

```swift
import stellarsdk

// New wallets run the stellar-accounts 0.8.0 build. Wallets created earlier
// with the build 86b49fe0... still run it, and it checks the legacy digest.
let config = try OZSmartAccountConfig(
    rpcUrl: "https://soroban-testnet.stellar.org",
    networkPassphrase: Network.testnet.passphrase,
    accountWasmHash: "c514d35ea67eaea9bfc1fb3327854c0c06111bc1ddebd4fe217c504c1004b9e1",
    webauthnVerifierAddress: "CB26VN37RCVNTHJZDEPK6IRO2MMTS3Z2IEO5JD5BINY2OOJ5KKJG7NKY",
    authDigestSchemes: [
        "86b49fe03f7df0ad1c2a28bd8361b923ab57096e09f397f92f0c00ae3bd06d28": .legacyConcat
    ],
    acceptedWasmHashes: [
        "c514d35ea67eaea9bfc1fb3327854c0c06111bc1ddebd4fe217c504c1004b9e1",
        "86b49fe03f7df0ad1c2a28bd8361b923ab57096e09f397f92f0c00ae3bd06d28"
    ],
    acceptedBirthWasmHashes: [
        "c514d35ea67eaea9bfc1fb3327854c0c06111bc1ddebd4fe217c504c1004b9e1",
        "86b49fe03f7df0ad1c2a28bd8361b923ab57096e09f397f92f0c00ae3bd06d28"
    ]
)
```

Every accepted hash needs a digest scheme, from the built-in table or from `authDigestSchemes`:

| Build | WASM hash | Digest scheme |
|-------|-----------|---------------|
| stellar-contracts 1e513890 | `1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a` | `.legacyConcat` |
| stellar-accounts 0.7.3 | `203e2970d9fed24fb5fca2e0aeebb3c1e4648b76dd6601567178e6474c9fec6f` | `.legacyConcat` |
| stellar-accounts 0.8.0 | `c514d35ea67eaea9bfc1fb3327854c0c06111bc1ddebd4fe217c504c1004b9e1` | `.preimageV1` |

Map an own build in `authDigestSchemes` to the digest its `__check_auth` checks, as the example does for `86b49fe0...`. With a wrong scheme, the contract rejects the authorization after the signers have signed. The initializer throws `SmartAccountConfigurationException.InvalidConfig` for an empty list, an entry that is not 64 hex characters, a list without `accountWasmHash`, and a hash without a digest scheme.

When the kit refuses a wallet, it throws `SmartAccountWalletException.CodeNotAccepted`. Do not retry: show the user that the wallet runs code the app does not know. If you upgraded your wallets on purpose, add the hash from `actualWasmHash` to `acceptedWasmHashes` and map an own build in `authDigestSchemes`.

```swift
import stellarsdk

// kit is the OZSmartAccountKit configured in the Quick Start above
do {
    _ = try await kit.walletOperations.connectWallet(
        options: OZConnectWalletOptions(prompt: true)
    )
} catch let error as SmartAccountWalletException.CodeNotAccepted {
    // Not retryable: the wallet runs code that acceptedWasmHashes does not list.
    print("Unknown wallet code: \(error.actualWasmHash ?? "no WASM code")")
}
```

## Testnet contract addresses

The SDK needs two values that depend on the network: a WASM hash (`accountWasmHash`) for the uploaded smart account binary, and a verifier contract address (`webauthnVerifierAddress`). Both can change when contracts are upgraded, testnet is reset, or their TTL expires. They are not bundled with the SDK and must be supplied through `OZSmartAccountConfig`.

Current testnet values are in `DemoConfig.swift` in the [demo app](https://github.com/Soneso/ios-oz-smartaccount-demo):

```
Sources/Config/DemoConfig.swift
```

### Uploading your own WASM

If the testnet hash has expired or you need a custom contract, clone the [OpenZeppelin stellar-contracts](https://github.com/OpenZeppelin/stellar-contracts) repository and build/upload:

```bash
# Build the smart account WASM
stellar contract build --package multisig-account-example

# Upload to testnet and capture the returned hash
stellar contract upload \
  --network testnet \
  --source <deployer-secret> \
  --wasm target/wasm32v1-none/release/multisig_account_example.wasm
```

The command prints a hex string. Use it as `accountWasmHash` in your `OZSmartAccountConfig`. Map that hash in `authDigestSchemes` to the digest scheme the build implements, `.preimageV1` for a stellar-accounts 0.8 build, as [Accepted account code](#accepted-account-code) shows.

## How wallet deployment works

`createWallet` builds and signs the deployment of a Soroban smart account contract, and the SDK submits it when you pass `autoSubmit: true`. The deployer authorizes the deployment and has no privileges over the contract afterward. [Deployer](onboarding.md#deployer) explains who signs and who pays the fees; [createWallet(...)](api-reference.md#createwallet) gives the submission and confirmation rules.

## Deterministic address derivation

Contract address derivation is deterministic: given the same deployer keypair, credential ID, and network passphrase, the SDK always produces the same contract address. This is a correctness property, not a special feature — it follows from how Soroban computes contract addresses.

### Default deployer

[Deployer](onboarding.md#deployer) describes the default and custom deployers.

```swift
import stellarsdk

let deployer = try await OZSmartAccountConfig.createDefaultDeployer()
```

### Custom deployers

Set `deployerKeypair` in the config to use your own deployer:

```swift
let config = try OZSmartAccountConfig(
    // ...required fields...
    deployerKeypair: myFundedKeypair
)
```

To keep the deployer's secret key on your backend, set `deployerSigner` instead, as [Deployer signer](onboarding.md#deployer-signer) shows.

### Deterministic Contract Addresses

Given the same credential ID and deployer, `SmartAccountUtils.deriveContractAddress(...)` computes the same C-address. This enables:

- Wallet discovery without an indexer (derive the address, check if it exists on-chain)
- Consistent address display across applications
- Correctness verification (same inputs produce the same outputs regardless of SDK implementation)

### Signer format compatibility

`OZDelegatedSigner` and `OZExternalSigner` encode to the standard Soroban `SCVal` shapes expected by the OpenZeppelin smart account contract. `OZExternalSigner.webAuthn(...)` packs the 65-byte secp256r1 public key together with the credential ID into the `keyData` blob that the WebAuthn verifier consumes. Signers registered through any compatible client are recognised on-chain.

## Contract limits

The OpenZeppelin smart account contract enforces these limits:

| Limit | Value |
|-------|-------|
| Maximum signers per context rule | 15 |
| Maximum policies per context rule | 5 |

These limits are defined in `OZConstants` and validated client-side before submitting transactions.

## Sub-pages

| Guide | Description |
|-------|-------------|
| [Onboarding Guide](onboarding.md) | Smart account concepts, passkeys, on-chain contract interface, end-to-end lifecycle |
| [WebAuthn Setup: iOS](webauthn-ios.md) | iOS AuthenticationServices integration, apple-app-site-association setup |
| [WebAuthn Setup: macOS](webauthn-macos.md) | macOS AuthenticationServices integration, associated domains setup |
| [API Reference](api-reference.md) | Full API reference for all public classes and methods |
