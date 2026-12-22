# Smart accounts API reference

This page lists the public types of the smart-account namespace of `stellarsdk` (iOS and macOS) with their members, parameters, return values, and errors. Read it to look up a call, a configuration field, a network value, or an error. The [guide](guide.md) shows the tasks end to end, the [onboarding guide](onboarding.md) explains the concepts, [Before mainnet](trust-and-deployment.md) covers what a release needs, and [WebAuthn on iOS and macOS](webauthn-apple.md) covers the platform setup.

## Contents

- [Conventions](#conventions)
- [OZSmartAccountKit](#ozsmartaccountkit)
- [OZSmartAccountConfig](#ozsmartaccountconfig)
- [Network values](#network-values)
- [Wallet operations](#wallet-operations)
- [Transaction operations](#transaction-operations)
- [Credential management](#credential-management)
- [Signer management](#signer-management)
- [Context rule management](#context-rule-management)
- [Policy management](#policy-management)
- [Multi-signer operations](#multi-signer-operations)
- [External signer management](#external-signer-management)
- [Events](#events)
- [Errors](#errors)
- [Constants](#constants)
- [WebAuthn provider](#webauthn-provider)
- [Storage and adapters](#storage-and-adapters)
- [Indexer client](#indexer-client)
- [Relayer client](#relayer-client)
- [Auth helpers](#auth-helpers)
- [Builders](#builders)
- [Utilities](#utilities)
- [Signer and signature types](#signer-and-signature-types)
- [Support another smart-account contract](#support-another-smart-account-contract)

## Conventions

These rules hold for every method that names the parameter or behavior. The method entries do not repeat them.

### Signer selection

The signer, policy, and context rule managers take `selectedSigners: [OZSelectedSigner]`, default `[]`.

| `selectedSigners` | Who signs | Requirements |
|---|---|---|
| Empty | The connected passkey alone. `transfer`, `contractCall`, `adminContractCall`, `executeAndSubmit`, and `submit` always sign this way. | A connection made with a passkey. A connection from `connectToContract` throws `SmartAccountValidationException.InvalidInput`. Signing an authorization entry of the wallet needs a `webauthnProvider`; without one, the call throws `InvalidInput` for the field `webauthnProvider`. The passkey prompts once per authorization entry of the wallet. An authorization entry of another address throws `InvalidInput` before the prompt. |
| Not empty | Exactly the listed signers, through the pipeline of [submitWithMultipleSigners](#submitwithmultiplesigners). The connected passkey signs only when it is listed. | Each signing source registered, as [OZSelectedSigner](#ozselectedsigner) describes. |

Both paths pass source-account authorization entries unchanged and throw `SmartAccountTransactionException.SigningFailed` for an entry with `ADDRESS_WITH_DELEGATES` credentials. The kit's pipelines do not submit such an entry, signed or not.

### Submission method

`forceMethod: OZSubmissionMethod?` overrides the route of one call. With `nil`, the default, the kit uses the relayer when `kit.relayerClient` is not `nil`, and the RPC otherwise. `.relayer` without a relayer throws `SmartAccountTransactionException.SubmissionFailed` (5003).

Through the RPC, the deployer account is the transaction's source and pays its fee. The deployer is also the source of the signed envelope the kit sends to the relayer when an authorization entry has source-account credentials. The shared default deployer, a `deployerSigner` deployer, and a `deployerKeypair` without a secret key never take the source role. A call that would need it throws `SubmissionFailed` before any signer is asked; for a signed envelope to a relayer, after the first simulation. A custom `deployerKeypair` whose account does not exist throws `SubmissionFailed` after signing. [Submission routes](trust-and-deployment.md#submission-routes) lists the routes per deployer.

```swift
public enum OZSubmissionMethod: Sendable {
    case relayer
    case rpc
}
```

### Context rule resolution

Every signature names the context rule it uses. The kit chooses one rule for each authorization context of an entry; [Context rules](onboarding.md#context-rules) explains the concept. Methods that sign take `resolveContextRuleIds: OZResolveContextRuleIds?`, default `nil`, to supply the rule IDs yourself.

```swift
public typealias OZResolveContextRuleIds = @Sendable (
    _ entry: SorobanAuthorizationEntryXDR,
    _ index: Int
) async throws -> [UInt32]
```

The kit calls the closure once for each authorization entry of the connected smart account, with the entry and its index in the simulated list. The returned IDs replace the automatic resolution for that entry. An error the closure throws ends the call.

Automatic resolution reads the rules with an ID less than `maxContextRuleScanId` and leaves out a rule whose `validUntil` lies before the latest ledger. When one rule for the context remains, it takes that rule. Among several, three steps compare each rule with the signers that sign; the first step that leaves exactly one rule decides:

1. A rule whose signers are exactly the signers that sign.
2. A rule without policies whose signers all sign.
3. When step 2 finds no rule and at least one signer signs: the one rule with policies whose signers include every signer that signs. Its policies decide on chain.

A Default rule matches any operation. Steps 1 and 2 prefer a rule for the specific context over a Default rule that qualifies in the same step.

Resolution throws `SmartAccountValidationException.InvalidInput`, naming the context, in two cases. It also throws `InvalidInput` for a contract creation from a Stellar Asset Contract executable.

- No rule for the context remains. Add an unexpired rule for the context or a Default rule, raise `maxContextRuleScanId`, or pass the rule ID through the closure. The message lists the rules left out as expired.
- Several rules remain after the three steps. Pass the rule IDs through the closure. The message lists the matching rules.

A rule ID passed through the closure for an expired rule fails in the contract with 3002 `UnvalidatedContext`.

### Wallet changes

A wallet change is a call to one of the wallet's own functions on the connected smart account, at any depth of an authorization entry of that account. The functions are `execute`, `upgrade`, `add_policy`, `remove_policy`, `add_signer`, `remove_signer`, `add_context_rule`, `remove_context_rule`, `batch_add_signer`, `update_context_rule_name`, and `update_context_rule_valid_until`.

| Path | Methods | A wallet change |
|---|---|---|
| Generic | `transfer`, `contractCall`, `submit`, `fundWallet`, `multiSignerTransfer`, `multiSignerContractCall`, `submitWithMultipleSigners` | Refused with `SmartAccountValidationException.InvalidInput` (7003) after the simulation, before any signer is asked. |
| Admin | The methods of the signer, policy, and context rule managers; `executeAndSubmit`, `multiSignerExecuteAndSubmit`, `adminContractCall`, `multiSignerAdminContractCall` | Signed when it is the only wallet change, at the root of the authorization tree, and the root equals the submitted call. A nested or second wallet change, or a root that differs from the submitted call, throws `InvalidInput`. A tree without a wallet change passes. |

On the admin path the kit also checks:

- An `upgrade` root: the first argument is a 32-byte WASM hash listed in `acceptedWasmHashes`, the second is the smart account itself. Otherwise `InvalidInput`.
- The signers that `add_signer`, `batch_add_signer`, or `add_context_rule` adds. A Delegated signer that [addDelegated](#adddelegated) refuses throws `InvalidInput` or `InvalidAddress` (7001), and so does a muxed contract address (`W...`) as a Delegated address or External verifier.

The signing helpers [OZExternalSignerManager.signAuthEntry](#signauthentry), [signEd25519AuthDigest](#signed25519authdigest), [OZSmartAccountAuth.signAuthEntry](#ozsmartaccountauth), and `addRawSignatureMapEntry` make no wallet-change check.

### Account code check

Before it asks a signer for an authorization entry of the smart account, the kit reads the account's instance once. Code that `acceptedWasmHashes` does not list throws `SmartAccountWalletException.CodeNotAccepted`, and a missing instance throws `SmartAccountTransactionException.SigningFailed`. [Accepted account code](trust-and-deployment.md#accepted-account-code) explains the lists.

### Common errors

Every method that signs and submits a wallet transaction can throw these; the method entries list only what is specific to them:

- `SmartAccountWalletException.NotConnected`: no wallet is connected. The read methods of `contextRuleManager` throw it too.
- `SmartAccountWalletException.CodeNotAccepted`: see [Account code check](#account-code-check).
- `SmartAccountValidationException`: an invalid argument, a refused wallet change, or a failed rule resolution.
- `SmartAccountTransactionException`: `SimulationFailed` (5001), `SigningFailed` (5002), `SubmissionFailed` (5003).
- `WebAuthnException`: a passkey prompt failed or was canceled.
- `CancellationError`: see [Cancellation](#cancellation).

### Cancellation

The async throwing methods of `OZSmartAccountKit`, its operations and managers, `OZSmartAccountConfig`, and `OZIndexerClient` throw Swift's `CancellationError` when your app cancels their task. A transaction already submitted stays submitted. The `transactionSubmitted` event carries the hash of a wallet transaction ([Events](#ozsmartaccountevent)), and the stored credential's `deploymentTransactionHash` the hash of a deployment. `CancellationError` is not a `SmartAccountException`.

### Deployment outcomes

`createWallet` and `deployPendingCredential` with `autoSubmit` send the deployment and wait for it. The outcome decides the result and the stored credential:

| Outcome | Call | Stored credential | Kit connection |
|---|---|---|---|
| The network confirms a transaction that contains this wallet creation exactly once | Returns | Approved: `deployed` with `birthWasmHash` | Connected to the new wallet; `walletConnected` emitted; session saved, or the save's error in `sessionSaveError` |
| The confirmed transaction is unavailable, has another hash, or does not contain the creation exactly once | Throws `SubmissionFailed` | `pending` with the hash | Unchanged |
| No confirmation within about 20 seconds | Throws `SmartAccountTransactionException.Timeout` (5004) | `pending` with the hash | Unchanged |
| The relayer or the RPC refuses the deployment, returns no hash, or the transaction fails on chain | Throws `SubmissionFailed` | `failed`, unless the address already holds a contract | Unchanged |

The kit updates the credential on a best-effort basis: a failed write in these cases does not replace the error. A failed write of the approval throws `SmartAccountStorageException`. When the session save throws `SmartAccountStorageException.WriteFailed`, the call still funds with `autoFund` and returns that error in `sessionSaveError`; an adapter error that is not a `SmartAccountStorageException` arrives there as `WriteFailed` with the adapter error as `cause`. A `ReadFailed` of the save and a cancellation still throw. A non-nil `sessionSaveError` means the session was not confirmed as saved: the wallet stays usable in this process, but the next app start may not restore it by itself. A relayer must return the hash of the transaction it submits ([sendXdr](#sendxdr)).

#### After a call that throws

A `SmartAccountTransactionException` or a `SmartAccountStorageException` can come after the network received the creation, so the wallet may exist or still appear. Offering the creation again then gives the user a second passkey and possibly a second wallet; funds the user holds stay in the first. To finish the open creation while your app keeps running:

1. Before `createWallet`, keep the credential IDs that `kit.credentialManager.getAllCredentials()` returns. After the call threw, the record with a new `credentialId` is this call's; that ID is `id`. This holds while your app writes no other credential during the call: it creates one wallet at a time and adds no passkey. Without a new record, the kit sent nothing; offer the creation again.
2. Call `kit.walletOperations.connectWallet(options: OZConnectWalletOptions(credentialId: id))`. The kit checks an existing wallet and connects, usually after one passkey prompt; without one, the call throws `SmartAccountWalletException.NotFound` without a prompt.
3. After `NotFound`, call `deployPendingCredential(credentialId: id)` with the `policies` of the call that threw. After a `SmartAccountTransactionException`, or a `SmartAccountCredentialException.Invalid` for a creation the network already confirmed, repeat step 2 later.

## OZSmartAccountKit

```swift
public final class OZSmartAccountKit: @unchecked Sendable
```

The entry point. It holds the configuration, the managers, the connection state, and the HTTP clients.

#### create

```swift
public static func create(config: OZSmartAccountConfig) -> OZSmartAccountKit
```

Creates a kit for the configuration. It sends no request and loads no session; call [connectWallet](#connectwallet) to restore one.

### Properties

| Property | Type | Description |
|---|---|---|
| `config` | `OZSmartAccountConfig` | The configuration. |
| `events` | `OZSmartAccountEventEmitter` | The [event emitter](#events). |
| `isConnected` | `Bool` | `true` while the kit is connected to a contract, with or without a passkey. In-memory state only. |
| `isHeadless` | `Bool` | `true` for a connection from `connectToContract`, which holds no passkey. |
| `credentialId` | `String?` | Base64URL credential ID of the connected passkey; `nil` when not connected and for a headless connection. |
| `contractId` | `String?` | Address (`C...`) of the connected smart account; `nil` when not connected. |
| `walletOperations` | `OZWalletOperations` | [Wallet operations](#wallet-operations). |
| `transactionOperations` | `OZTransactionOperations` | [Transaction operations](#transaction-operations). |
| `signerManager` | `OZSignerManager` | [Signer management](#signer-management). |
| `contextRuleManager` | `OZContextRuleManager` | [Context rule management](#context-rule-management). |
| `policyManager` | `OZPolicyManager` | [Policy management](#policy-management). |
| `credentialManager` | `OZCredentialManager` | [Credential management](#credential-management). |
| `multiSignerManager` | `OZMultiSignerManager` | [Multi-signer operations](#multi-signer-operations). |
| `externalSigners` | `OZExternalSignerManager` | [External signer management](#external-signer-management), built from `config.externalWallet` and `config.externalEd25519Adapter`. |
| `indexerClient` | `OZIndexerClient?` | [Indexer client](#indexer-client) for `config.effectiveIndexerUrl()`; `nil` when there is none. |
| `relayerClient` | `OZRelayerClient?` | [Relayer client](#relayer-client) for `config.relayerUrl`; `nil` when `relayerUrl` is `nil`. |

#### disconnect

```swift
public func disconnect() async throws
```

Ends the connection, clears the stored session, and emits `walletDisconnected`. When clearing the session throws, the kit is already disconnected and emits no event. Stored credentials stay. Safe to call when no wallet is connected.

Throws:

- `SmartAccountStorageException`: the storage adapter cannot clear the session.

#### close

```swift
public func close() async
```

Releases the HTTP clients, the event emitter, and the managers, and clears the in-memory keys of `externalSigners`. Call it last: a manager or operations property traps after `close()`.

#### getDeployer

```swift
public func getDeployer() async throws -> KeyPair
```

Returns the deployer keypair, as [effectiveDeployer](#effectivedeployer) does.

## OZSmartAccountConfig

```swift
public struct OZSmartAccountConfig: @unchecked Sendable  // also Equatable, Hashable
```

The kit's configuration. The initializer and the builder validate the same rules.

| Field | Default | Description |
|---|---|---|
| `rpcUrl` | Required | Soroban RPC endpoint. |
| `networkPassphrase` | Required | Network passphrase, such as `Network.testnet.passphrase` or `Network.public.passphrase`. |
| `accountWasmHash` | Required | WASM hash (64 hexadecimal characters) of the account build that `createWallet` deploys. |
| `webauthnVerifierAddress` | Required | Address (`C...`) of the WebAuthn verifier contract. |
| `relayerUrl` | `nil` | Relayer endpoint. Required to submit with the shared default deployer or a `deployerSigner`; see [Submission routes](trust-and-deployment.md#submission-routes). |
| `webauthnProvider` | `nil` | Shows the passkey prompts. Without it, `createWallet`, `authenticatePasskey`, `addNewPasskeySigner`, `confirmPasskeySigner`, and every connect that prompts throw `WebAuthnException.NotSupported`, and signing with a passkey throws `SmartAccountValidationException.InvalidInput`. |
| `storage` | `OZInMemoryStorageAdapter()` | Passkey records and the session. Use `OZKeychainStorageAdapter` in production; see [Choose storage](webauthn-apple.md#choose-storage). |
| `deployerKeypair` | `nil` | Your own deployer account with its secret key. Without it and without `deployerSigner`, the kit uses the shared default deployer. |
| `deployerSigner` | `nil` | Your own deployer account, signed on your backend; see [Deployer signer](trust-and-deployment.md#deployer-signer). Excludes `deployerKeypair`. |
| `sessionExpiryMs` | 604,800,000 (7 days) | How long a `connectWallet()` without `credentialId` can restore the saved session, counted from the connect or restore that saved it. |
| `signatureExpirationLedgers` | 720 (about 1 hour) | How many ledgers a wallet signer's signature stays valid. At least 1; the network's `maxEntryTTL` limits it at submission. The deployer's authorization entry of a deployment and the funding with `autoFund` always use 720. |
| `timeoutInSeconds` | 30 | How long a signed transaction stays valid for submission; 0 means no limit. |
| `indexerUrl` | `nil` | Indexer endpoint, HTTPS or `http://localhost`. `nil` uses the default indexer on testnet and mainnet. |
| `horizonUrl` | `.networkDefault` | Horizon server for old creation transactions: `.networkDefault`, `.disabled`, or `.custom(url)`. |
| `defaultPolicies` | `[:]` | Policies installed on rule 0 of every new wallet, keyed by policy contract address. |
| `externalWallet` | `nil` | Wallet adapter, such as Freighter or WalletConnect, that signs for `.wallet(accountId:)` signers. |
| `externalEd25519Adapter` | `nil` | Adapter, such as a hardware key or a signing service, that signs for `.ed25519` signers. |
| `maxContextRuleScanId` | 50 | Listing rules scans the rule IDs below this value. |
| `acceptedWasmHashes`, `acceptedBirthWasmHashes` | `accountWasmHash` alone | Account builds the kit accepts; see [Accepted account code](trust-and-deployment.md#accepted-account-code). |
| `authDigestSchemes` | `[:]` | Digest schemes of builds the kit's own table does not list; see [Accepted account code](trust-and-deployment.md#accepted-account-code). |
| `acceptedDeployers`, `acceptedPolicySets` | none | Former deployers and policy maps whose wallets still connect; see [Deployers and policy sets](trust-and-deployment.md#deployers-and-policy-sets). |
| `useUpgradedAuth`, `useUpgradedAuthForWalletSigners` | `true` | Compatibility with pre-Protocol 27 software; see [Compatibility flags](trust-and-deployment.md#compatibility-flags). |

```swift
public init(
    rpcUrl: String,
    networkPassphrase: String,
    accountWasmHash: String,
    webauthnVerifierAddress: String,
    deployerKeypair: KeyPair? = nil,
    deployerSigner: OZDeployerSigner? = nil,
    sessionExpiryMs: Int64 = OZConstants.defaultSessionExpiryMs,
    signatureExpirationLedgers: Int = StellarProtocolConstants.ledgersPerHour,
    timeoutInSeconds: Int = OZConstants.defaultTimeoutSeconds,
    relayerUrl: String? = nil,
    indexerUrl: String? = nil,
    webauthnProvider: WebAuthnProvider? = nil,
    storage: OZStorageAdapter = OZInMemoryStorageAdapter(),
    externalWallet: OZExternalWalletAdapter? = nil,
    externalEd25519Adapter: OZExternalEd25519SignerAdapter? = nil,
    maxContextRuleScanId: UInt32 = 50,
    defaultPolicies: [String: SCValXDR] = [:],
    useUpgradedAuth: Bool = true,
    useUpgradedAuthForWalletSigners: Bool = true,
    authDigestSchemes: [String: OZAuthDigestScheme] = [:],
    acceptedWasmHashes: [String]? = nil,
    acceptedDeployers: [String] = [],
    acceptedBirthWasmHashes: [String]? = nil,
    acceptedPolicySets: [[String: SCValXDR]] = [],
    horizonUrl: OZHorizonUrl = .networkDefault
) throws
```

Each field is a `public let` of the same name. `acceptedWasmHashes` and `acceptedBirthWasmHashes` hold the lists as the kit applies them: lowercase, without duplicates, `[accountWasmHash]` when you pass `nil`.

Throws `SmartAccountConfigurationException.MissingConfig` for a blank `rpcUrl`, `networkPassphrase`, or `accountWasmHash`, and `InvalidConfig` for:

- An `accountWasmHash`, `authDigestSchemes` key, or list entry that is not 64 hexadecimal characters; two `authDigestSchemes` keys that differ only in case and map to different schemes.
- A `webauthnVerifierAddress` that is not a contract (`C...`) address.
- `signatureExpirationLedgers` less than 1 or a negative `timeoutInSeconds`.
- An empty `acceptedWasmHashes` or `acceptedBirthWasmHashes` list, a list without `accountWasmHash`, and an `acceptedWasmHashes` entry without a digest scheme ([Accepted account code](trust-and-deployment.md#accepted-account-code)).
- A `deployerSigner` together with a `deployerKeypair`, or with an address that is not an account (`G...`) address; an `acceptedDeployers` entry that is not an account address.
- A `relayerUrl`, `indexerUrl`, or `.custom` Horizon URL without a host, or one that uses neither HTTPS nor HTTP to `localhost`, `127.0.0.1`, or `[::1]`. An HTTP URL to these hosts with user information, such as `http://user@localhost`, is refused too.
- `defaultPolicies` or an `acceptedPolicySets` entry with more than 5 policies or a key that is not a contract address.

#### OZHorizonUrl

```swift
public enum OZHorizonUrl: Sendable, Hashable {
    case networkDefault
    case disabled
    case custom(String)
}
```

The Horizon server a passkey connect reads an old creation transaction from. `.networkDefault` is SDF Horizon on testnet and mainnet and none elsewhere; `.disabled` reads none; `.custom` names a URL.

#### builder

```swift
public static func builder(
    rpcUrl: String,
    networkPassphrase: String,
    accountWasmHash: String,
    webauthnVerifierAddress: String
) -> Builder
```

Returns a `Builder` with the four required fields; `Builder.init` takes the same four. The builder has one `@discardableResult` setter per optional field, named like the field and taking its type, such as `relayerUrl(_:)` and `webauthnProvider(_:)`. `build() throws -> OZSmartAccountConfig` validates as the initializer does.

For a configuration with many optional fields, the builder reads better:

```swift
let config = try OZSmartAccountConfig.builder(
    rpcUrl: "https://soroban-testnet.stellar.org",
    networkPassphrase: Network.testnet.passphrase,
    accountWasmHash: "c514d35ea67eaea9bfc1fb3327854c0c06111bc1ddebd4fe217c504c1004b9e1",
    webauthnVerifierAddress: "CB26VN37RCVNTHJZDEPK6IRO2MMTS3Z2IEO5JD5BINY2OOJ5KKJG7NKY"
)
    .relayerUrl("https://smart-account-relayer-proxy-next.soneso.workers.dev")
    .webauthnProvider(provider)
    .storage(OZKeychainStorageAdapter())
    .sessionExpiryMs(86_400_000)  // 1 day
    .build()
```

#### createDefaultDeployer

```swift
public static func createDefaultDeployer() async throws -> KeyPair
```

Derives the shared default deployer from `SHA-256("openzeppelin-smart-account-kit")`. Anyone can derive its key, so it only signs the deployment authorization and never sources a transaction ([Deployers and policy sets](trust-and-deployment.md#deployers-and-policy-sets)).

#### effectiveDeployer

```swift
public func effectiveDeployer() async throws -> KeyPair
```

Returns `deployerKeypair`; with a `deployerSigner`, a keypair of its address without a secret key; otherwise the shared default deployer.

#### effectiveIndexerUrl

```swift
public func effectiveIndexerUrl() -> String?
```

Returns `indexerUrl`, otherwise the default indexer of the network ([Indexer client](#indexer-client)), otherwise `nil`.

#### effectiveHorizonUrl

```swift
public func effectiveHorizonUrl() -> String?
```

Returns the Horizon URL that `horizonUrl` resolves to, or `nil` for `.disabled` and for `.networkDefault` on a network other than testnet and mainnet.

## Network values

### Testnet

The testnet values, taken on 2026-12-14 from the demo app's `DemoConfig.swift`. A testnet reset replaces the contracts; the demo app's file then holds the current values.

| Value | Testnet |
|---|---|
| RPC URL | `https://soroban-testnet.stellar.org` |
| Network passphrase | `Network.testnet.passphrase` |
| Relayer URL (our testnet proxy in front of OpenZeppelin's relayer) | `https://smart-account-relayer-proxy-next.soneso.workers.dev` |
| Account WASM hash (stellar-accounts 0.8.0) | `c514d35ea67eaea9bfc1fb3327854c0c06111bc1ddebd4fe217c504c1004b9e1` |
| WebAuthn verifier | `CB26VN37RCVNTHJZDEPK6IRO2MMTS3Z2IEO5JD5BINY2OOJ5KKJG7NKY` |
| Ed25519 verifier | `CAW2Z46INPO5VIJEILMYSSEOLBVJIIII5GOE3TN5EUURSRM2FJCF7AJ6` |
| Native XLM token contract | `CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC` |
| Simple threshold policy | `CAZ2WFUDXGX265LOEARFEOYYUL6F4BYWXZLGUAWZNJY3MRFPNLSZVS4S` |
| Spending limit policy | `CC3CEYQAP6NPNFIYSWL5MVZRCPJZGWX4XO7WDEJOUVGO2FZX5OONYPA5` |
| Weighted threshold policy | `CDBYLFLUNPAYGE3AHZSMB4TFWECFCCHX6CJFMFO6HRPKK2W5PFU2LCKE` |

### Mainnet

The mainnet account code, verifiers, and policies come from the deployment records of the reference smart-account-kit: [stellar-accounts 0.8](https://github.com/stellar/smart-account-kit/blob/main/docs/deployments-stellar-accounts-0.8-2026-10-25.md) for the account code and the policies, and [Protocol 27](https://github.com/stellar/smart-account-kit/blob/main/docs/deployments-protocol-27-2026-07-09.md) for the verifiers.

| Value | Mainnet |
|---|---|
| RPC URL | the mainnet URL of your RPC provider |
| Network passphrase | `Network.public.passphrase` |
| Relayer URL | your app sets it; see [Submission routes](trust-and-deployment.md#submission-routes) |
| Account WASM hash (stellar-accounts 0.8.0) | `c514d35ea67eaea9bfc1fb3327854c0c06111bc1ddebd4fe217c504c1004b9e1` |
| WebAuthn verifier | `CB7HENHJ7NF34I5FFXQK7D5I3WWQRGB5O5XO77D3NXMT7LM7LOKRQ5YR` |
| Ed25519 verifier | `CBOOZV2BK5OETGL4Q4KGEBESPRLJFN7DOFWDT7OZGLD7EQEZUVOWUEMC` |
| Native XLM token contract | `CAS3J7GYLGXMF6TDJBBYYSE3HQ6BBSMLNUQ34T6TZMYMW2EVH34XOWMA` |
| Simple threshold policy | `CA5YFFXY2ZKR3676EYNKEH6T7QEMWVGGPV7J2POZ27FNHCQGFKD6AIEN` |
| Spending limit policy | `CDB2CVES2QMAL73US4EEAM43B4V3MBEP4K6I2UM7XZ25O4GGQE5CY3UG` |
| Weighted threshold policy | `CD4U2LCISSOJ4JL3OKQDD7F732D67BG3CGHIOSTPWKUNLCYKE4G4MFOT` |

## Wallet operations

```swift
public final class OZWalletOperations: @unchecked Sendable
```

`kit.walletOperations` creates, connects, and deploys wallets. A passkey connect verifies a wallet before the kit uses it; [Device approval](guide.md#device-approval) explains the checks and the approval a device stores.

#### createWallet

```swift
public func createWallet(
    userName: String = "Smart Account User",
    autoSubmit: Bool = false,
    autoFund: Bool = false,
    nativeTokenContract: String? = nil,
    forceMethod: OZSubmissionMethod? = nil,
    policies: [String: SCValXDR]? = nil
) async throws -> OZCreateWalletResult
```

Registers a new passkey, derives the wallet address, stores the credential as `pending`, and builds and signs the deployment.

- `userName`: name stored with the passkey and shown in the prompt.
- `autoSubmit`: submits the deployment and connects the kit after the confirmation; see [Deployment outcomes](#deployment-outcomes). With `false`, the call returns the signed deployment and leaves the connection as it is.
- `autoFund`: funds the new wallet with Friendbot on testnet after the confirmation, as [fundWallet](#fundwallet) does. Needs `nativeTokenContract`; without `autoSubmit`, no funding runs and `fundResult` is `nil`. A funding failure does not throw; it returns in `fundResult`.
- `nativeTokenContract`: address of the XLM token contract (the Stellar Asset Contract of XLM), for `autoFund`.
- `forceMethod`: see [Submission method](#submission-method). When you submit the deployment yourself, pass the route you use, because the fee of a custom deployer's envelope depends on it.
- `policies`: policies for the Default rule, keyed by policy contract address. `nil` uses `defaultPolicies`. A map, an empty one included, must equal `defaultPolicies` or an `acceptedPolicySets` entry ([Deployers and policy sets](trust-and-deployment.md#deployers-and-policy-sets)). The Default rule starts with one signer, so a simple threshold greater than 1 and a spending limit do not install there. A weighted threshold installs when the weights in its map add up to at least the threshold, whichever signers they name; the creating passkey then authorizes alone only when its own weight reaches the threshold.

The deployer decides what the result carries: a custom `deployerKeypair` signs the whole transaction (`signedTransactionXdr`); the shared default deployer and a `deployerSigner` sign only the authorization entry (`relayerPayload`), which needs a relayer.

To submit an unsubmitted deployment yourself, pass `Transaction(envelopeXdr:)` of `signedTransactionXdr` to `SorobanServer.sendTransaction`, or its `TransactionEnvelopeXDR` to [sendXdr](#sendxdr). For [send](#send), decode `relayerPayload.func` to a `HostFunctionXDR` and each `auth` value to a `SorobanAuthorizationEntryXDR`. After the confirmation, connect with `connectWallet(options: OZConnectWalletOptions(credentialId: result.credentialId))`; it prompts once and stores the approval.

Throws, besides the [deployment outcomes](#deployment-outcomes):

- `WebAuthnException.NotSupported`: no `webauthnProvider`.
- `SmartAccountValidationException.InvalidInput` (7003), before the prompt: `autoFund` without `nativeTokenContract`; `policies` outside the accepted maps or with more than 5 entries.
- `SmartAccountTransactionException.SubmissionFailed`, before the prompt: `autoSubmit` with the shared default deployer or a `deployerSigner`, without a relayer or with `forceMethod: .rpc`; any call with a `deployerKeypair` that has no secret key. After the prompt: the account of a custom deployer cannot be fetched.
- `SmartAccountTransactionException.SigningFailed` (5002): the `deployerSigner` throws or does not return a valid entry ([OZDeployerSigner](#ozdeployersigner-protocol)).
- `SmartAccountWalletException.CodeNotAccepted`: with `autoSubmit` and `autoFund`, the new wallet runs code outside `acceptedWasmHashes`. The kit then disconnects from it and removes its session.
- `SmartAccountCredentialException`, `SmartAccountStorageException`: the credential cannot be stored.

A call canceled before the prompt stores nothing. A call canceled after the registration keeps the credential `pending`, or approved when the confirmed deployment was already verified; a deployment it has submitted stays submitted.

#### connectWallet

```swift
public func connectWallet(
    options: OZConnectWalletOptions = OZConnectWalletOptions()
) async throws -> OZConnectWalletResult?
```

Connects the kit to an existing wallet: it restores the saved session, or connects with a passkey.

| `options` | What the call does |
|---|---|
| Default | Restores the saved session without a prompt, or returns `nil`. |
| `prompt: true` | Restores the session; when none restores, prompts for a passkey. |
| `fresh: true` | Skips the session and always prompts. Takes priority over `prompt`. |
| `credentialId` | Skips the session. Prompts unless this device approved the wallet or added the passkey to it; `fresh: true` always prompts. |
| `credentialId` and `contractId` | As `credentialId`, for that wallet. The address must be derived from the passkey or be the contract of its stored credential. |
| `contractId` alone | Throws `SmartAccountValidationException.InvalidInput`. |

| Result | Meaning | Kit |
|---|---|---|
| `nil` | No session restored and no prompt asked for. | Not connected by this call. |
| `.connected(credentialId:contractId:restoredFromSession:)` | One wallet resolved and verified. | Connected; `walletConnected` emitted; session saved, unless the passkey's record approves another wallet: then no session is saved and this wallet prompts on every connect. |
| `.ambiguous(credentialId:candidates:)` | Several addresses derived from the passkey hold a wallet. The candidates are unverified. | Unchanged. Let the user pick one and call again with its `contractId`. |

The wallet is the contract that the options or the passkey's stored credential name, whatever the credential's status. Otherwise the kit reads the addresses derived from the passkey and the configured deployer and each `acceptedDeployers` entry: none holding a wallet throws `NotFound`, one is the wallet, several give `.ambiguous`. A connect never takes the wallet from the indexer.

Before it connects, the kit checks the wallet's code and the passkey's context rule. The verifier contract verifies every passkey signature the call obtained. `fresh: true` skips none of these checks. A record that approves the wallet, or marks a passkey this device added to it, needs no creation check. The kit then uses the creation build stored in the record, which `acceptedBirthWasmHashes` must still list. For any other record, the kit verifies the wallet's creation and stores the approval. The creation check also connects a wallet whose deployment you submitted yourself, and one whose credential is `failed` while the wallet exists.

A session restore runs without a prompt only when the session's credential approved the session's wallet or records a passkey this device added to it. When the credential records neither, the session stays stored, even when it has expired, and the restore makes no network request. An expired session of such a credential is cleared, with the event `sessionExpired`, and so is a session whose restore fails with `ProvenanceUnverified`, `OwnershipUnverified`, `CodeNotAccepted`, or `NotFound`. In all these cases the restore ends a connection with the session's passkey and wallet and emits `walletDisconnected`, and the call returns `nil`, or prompts with `prompt: true`. When the session cannot be cleared, the connection stays, no event is emitted, and the call throws the storage adapter's error. A transport error keeps the session and throws.

A prompted or `credentialId` connect refused with `CodeNotAccepted`, `ProvenanceUnverified`, or `OwnershipUnverified` disconnects the kit from that wallet and removes its session. A failed removal does not stop the disconnect or the `walletDisconnected` event.

Throws:

- `WebAuthnException`: the prompt fails; `NotSupported` without a `webauthnProvider`.
- `SmartAccountValidationException`: `InvalidAddress` for an invalid `contractId`; `InvalidInput` for a `contractId` without `credentialId`.
- `SmartAccountWalletException.NotFound`: no wallet found, a wallet named by the credential is not on chain, or the passkey was added on another device and not confirmed here ([confirmPasskeySigner](#confirmpasskeysigner)).
- `SmartAccountWalletException.CodeNotAccepted`: the wallet runs code outside `acceptedWasmHashes`, or no WASM code.
- `SmartAccountWalletException.ProvenanceUnverified`: the creation does not verify; `reason` names why ([SmartAccountWalletProvenanceReason](#smartaccountwalletprovenancereason)). A `contractId` that is neither derived from the passkey nor the wallet of its stored credential throws it with `.notDerivedAddress` before any request.
- `SmartAccountWalletException.OwnershipUnverified`: the passkey does not prove control of a signer of the wallet.
- `SmartAccountWalletException.IndexerBehind`: the indexer has not reached the creation yet; retry later.
- `SmartAccountTransactionException`: `SubmissionFailed` for a network failure while reading the contract, which keeps the session; `SimulationFailed` for a failed context rule read or verifier call.
- `SmartAccountIndexerException`: the indexer request fails.
- `SmartAccountStorageException`: the session or a credential cannot be read, or the session cannot be saved. A failed save leaves the previous connection. A failed clear of the session throws the storage adapter's error.

A call canceled after it saved the session still connects the kit and emits `walletConnected`, then throws `CancellationError`.

#### connectToContract

```swift
public func connectToContract(contractId: String) async throws -> OZConnectToContractResult
```

Connects the kit to a wallet by its address, without a passkey, for backends and agents that sign with `selectedSigners`. It checks that the contract exists and runs accepted code, clears any saved session (a failed clear is ignored), saves none, and emits `walletConnectedHeadless`. It verifies neither the wallet's creation nor who controls it; [Connect by address without a passkey](guide.md#connect-by-address-without-a-passkey) explains the consequences.

Throws:

- `SmartAccountValidationException.InvalidAddress`: `contractId` is not a contract address.
- `SmartAccountWalletException.NotFound`: no contract at the address.
- `SmartAccountWalletException.CodeNotAccepted`: the contract runs code outside `acceptedWasmHashes`, or no WASM code.
- `SmartAccountTransactionException.SubmissionFailed`: the existence check fails on the network.

#### authenticatePasskey

```swift
public func authenticatePasskey(
    challenge: Data? = nil,
    credentialIds: [String]? = nil
) async throws -> OZAuthenticatePasskeyResult
```

Prompts for a passkey signature over `challenge` without connecting the kit. To connect, use `connectWallet(options: OZConnectWalletOptions(prompt: true))`.

- `challenge`: bytes to sign; `nil` draws 32 random bytes.
- `credentialIds`: Base64URL credential IDs the prompt may offer; `nil` lets the user pick any passkey.

Throws:

- `WebAuthnException`: the prompt fails; `NotSupported` without a `webauthnProvider`.
- `SmartAccountValidationException.InvalidInput`: a malformed entry of `credentialIds`, or a returned signature the kit cannot normalize.
- `SmartAccountStorageException.ReadFailed`: a stored credential cannot be read.

#### deployPendingCredential

```swift
public func deployPendingCredential(
    credentialId: String,
    autoSubmit: Bool = true,
    autoFund: Bool = false,
    nativeTokenContract: String? = nil,
    forceMethod: OZSubmissionMethod? = nil,
    policies: [String: SCValXDR]? = nil
) async throws -> OZDeployPendingResult
```

Builds, signs, and with `autoSubmit` submits the deployment of a stored credential that is not `deployed`, at the address derived from the configured deployer. It continues as [createWallet](#createwallet) does after the registration, with the same parameters and outcomes, shows no passkey prompt, and needs no `webauthnProvider`. `autoSubmit` defaults to `true`. With `false`, the credential keeps its status and `deploymentError`, unless building the deployment fails. The policies do not change the derived address.

Throws, besides those of [createWallet](#createwallet) after the prompt:

- `SmartAccountCredentialException.NotFound`: no stored credential with this ID.
- `SmartAccountCredentialException.Invalid`: the credential is `deployed`, names a context rule, or names a contract other than the derived address.
- `SmartAccountValidationException.InvalidInput`: the signer key data exceeds 256 bytes.

The missing-relayer error and the error for a deployer without a secret key leave the credential unchanged.

### Wallet result types

#### OZCreateWalletResult

```swift
public struct OZCreateWalletResult: Sendable, Hashable {
    public let credentialId: String
    public let contractId: String
    public let publicKey: Data
    public let signedTransactionXdr: String?
    public let relayerPayload: OZRelayerDeploymentPayload?
    public let fundResult: OZFundWalletResult?
    public let transactionHash: String?
    public let nickname: String?
    public let sessionSaveError: SmartAccountStorageException?
    public init(credentialId: String, contractId: String, publicKey: Data,
                signedTransactionXdr: String? = nil, relayerPayload: OZRelayerDeploymentPayload? = nil,
                fundResult: OZFundWalletResult? = nil, transactionHash: String? = nil,
                nickname: String? = nil, sessionSaveError: SmartAccountStorageException? = nil)
}
```

| Field | Description |
|---|---|
| `credentialId` | Base64URL credential ID of the new passkey. |
| `contractId` | Address (`C...`) of the wallet. |
| `publicKey` | Uncompressed P-256 public key, 65 bytes. |
| `signedTransactionXdr` | Base64 signed deployment envelope of a custom `deployerKeypair`; otherwise `nil`. |
| `relayerPayload` | Host function and signed authorization entry for a relayer, with the shared default deployer or a `deployerSigner`; otherwise `nil`. |
| `fundResult` | Funding outcome with `autoFund`; `nil` when no funding ran. |
| `transactionHash` | Hash of the submitted deployment; `nil` without `autoSubmit`. |
| `nickname` | The `userName` of the call. |
| `sessionSaveError` | The `WriteFailed` the session save threw after the confirmed creation; `nil` when the save returned without an error or without `autoSubmit`. See [Deployment outcomes](#deployment-outcomes). Compared by code and message. |

#### OZDeployPendingResult

```swift
public struct OZDeployPendingResult: Sendable, Equatable, Hashable {
    public let contractId: String
    public let signedTransactionXdr: String?
    public let relayerPayload: OZRelayerDeploymentPayload?
    public let fundResult: OZFundWalletResult?
    public let transactionHash: String?
    public let sessionSaveError: SmartAccountStorageException?
    public init(contractId: String, signedTransactionXdr: String? = nil,
                relayerPayload: OZRelayerDeploymentPayload? = nil,
                fundResult: OZFundWalletResult? = nil, transactionHash: String? = nil,
                sessionSaveError: SmartAccountStorageException? = nil)
}
```

The fields mean what they mean in [OZCreateWalletResult](#ozcreatewalletresult).

#### OZRelayerDeploymentPayload

```swift
public struct OZRelayerDeploymentPayload: Sendable, Hashable {
    public let `func`: String   // base64 HostFunctionXDR
    public let auth: [String]   // base64 SorobanAuthorizationEntryXDR values
    public init(func: String, auth: [String])
}
```

#### OZFundWalletResult

```swift
public struct OZFundWalletResult: Sendable, Hashable {
    public let success: Bool
    public let amount: String?
    public let transactionHash: String?
    public let error: SmartAccountException?
    public init(success: Bool, amount: String? = nil, transactionHash: String? = nil,
                error: SmartAccountException? = nil)
}
```

`amount` is the funded XLM, set only on success; `transactionHash` is set when the submission returned one; `error` is set only on failure.

#### OZConnectWalletOptions

```swift
public struct OZConnectWalletOptions: Sendable, Equatable, Hashable {
    public let credentialId: String?
    public let contractId: String?
    public let fresh: Bool
    public let prompt: Bool

    public init(
        credentialId: String? = nil,
        contractId: String? = nil,
        fresh: Bool = false,
        prompt: Bool = false
    )
}
```

[connectWallet](#connectwallet) describes each combination.

#### OZConnectWalletResult

```swift
public enum OZConnectWalletResult: Sendable, Equatable, Hashable {
    case connected(credentialId: String, contractId: String, restoredFromSession: Bool)
    case ambiguous(credentialId: String, candidates: [String])

    public var credentialId: String { get }
}
```

[connectWallet](#connectwallet) describes both cases.

#### OZConnectToContractResult

```swift
public struct OZConnectToContractResult: Sendable, Equatable, Hashable {
    public let contractId: String
    public init(contractId: String)
}
```

#### OZAuthenticatePasskeyResult

```swift
public struct OZAuthenticatePasskeyResult: Sendable, Hashable {
    public let credentialId: String
    public let signature: OZWebAuthnSignature
    public let publicKey: Data
    public init(credentialId: String, signature: OZWebAuthnSignature, publicKey: Data)
}
```

`signature` holds the normalized signature. `publicKey` is the stored 65-byte public key of the passkey, or empty `Data` when this device has no record of it.

## Transaction operations

```swift
public final class OZTransactionOperations: @unchecked Sendable
```

`kit.transactionOperations` signs with the connected passkey and submits. To sign with other signers, use the [multi-signer operations](#multi-signer-operations).

#### transfer

```swift
public func transfer(
    tokenContract: String,
    recipient: String,
    amount: String,
    decimals: Int? = nil,
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

Transfers a SEP-41 token from the connected wallet to `recipient`.

- `amount`: positive decimal string, such as `"10.5"`.
- `decimals`: the token's decimal places; `nil` reads them from the token with [fetchTokenDecimals](#fetchtokendecimals).

Throws:

- `SmartAccountValidationException`: an invalid address or amount, or `recipient` equal to the wallet.

#### contractCall

```swift
public func contractCall(
    target: String,
    targetFn: String,
    targetArgs: [SCValXDR] = [],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

Calls `targetFn` on the contract `target`, with the smart account authorizing the calls that require its authorization. It refuses a [wallet change](#wallet-changes).

`targetFn` holds at most 32 UTF-8 bytes, the size limit of a contract symbol. A longer or blank name throws `SmartAccountValidationException.InvalidInput`, also in `adminContractCall`, `executeAndSubmit`, and their multi-signer forms.

#### adminContractCall

```swift
public func adminContractCall(
    target: String,
    targetFn: String,
    targetArgs: [SCValXDR] = [],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

Calls `targetFn` on `target` as `contractCall` does, on the [admin path](#wallet-changes). Use it for a wallet function that no manager builds, such as `upgrade` or `batch_add_signer`.

This example upgrades the connected wallet. List the new hash in `acceptedWasmHashes` first, as [Upgrade wallets](trust-and-deployment.md#upgrade-wallets) describes:

```swift
let walletId = kit.contractId!
let result = try await kit.transactionOperations.adminContractCall(
    target: walletId,
    targetFn: "upgrade",
    targetArgs: [
        .bytes(try Data(base16Encoded: newWasmHash)),     // new_wasm_hash
        .address(try SCAddressXDR(contractId: walletId))  // operator: the wallet itself
    ]
)
```

#### executeAndSubmit

```swift
public func executeAndSubmit(
    target: String,
    targetFn: String,
    targetArgs: [SCValXDR] = [],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

Calls the wallet's own `execute(target, target_fn, target_args)`, which runs the call after the wallet's rules and policies approve it. Signs on the [admin path](#wallet-changes). The wallet itself as `target` fails the simulation with `SimulationFailed`, because a contract cannot call itself; change the wallet with a manager method or `adminContractCall`.

#### submit

```swift
public func submit(
    hostFunction: HostFunctionXDR,
    auth: [SorobanAuthorizationEntryXDR],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

Signs and submits a host function you built. With an empty `auth`, the simulation supplies the authorization entries. It refuses a [wallet change](#wallet-changes).

#### fundWallet

```swift
public func fundWallet(
    nativeTokenContract: String,
    forceMethod: OZSubmissionMethod? = nil
) async throws -> String
```

Funds the connected wallet on testnet. It creates a temporary account with Friendbot and sends its balance minus the estimated fee of the transfer and 5 XLM to the wallet through `nativeTokenContract`. The temporary account sources and pays the transfer through the RPC, also when a relayer is configured; `forceMethod: .relayer` sends it through the relayer.

Returns the funded amount in XLM as a decimal string, such as `"12.34567"`. A failed funding step throws its error.

Throws:

- `SmartAccountTransactionException.SubmissionFailed`: the network is not testnet; checked before any request.

#### fetchTokenDecimals

```swift
public func fetchTokenDecimals(tokenContract: String) async throws -> Int
```

Reads a SEP-41 token's `decimals()` through a simulation.

Throws:

- `SmartAccountValidationException`: `tokenContract` is not a contract address.
- `SmartAccountTransactionException`: the simulation fails or returns no `u32`.

#### amountToBaseUnits

```swift
public static func amountToBaseUnits(_ amount: String, decimals: Int) throws -> String
```

Converts a positive decimal amount to an integer string in base units, such as `"100.5"` with 7 decimals to `"1005000000"`. It does not check the `i128` range; `transfer` refuses a result outside it with `InvalidAmount`.

Throws:

- `SmartAccountValidationException.InvalidAmount`: `amount` is not a positive decimal number, uses scientific notation, or has more fractional digits than `decimals`; `decimals` is outside `0...38`.

#### OZTransactionResult

```swift
public struct OZTransactionResult: Sendable, Equatable, Hashable {
    public let success: Bool
    public let hash: String?
    public let ledger: UInt32?
    public let error: String?
    public init(success: Bool, hash: String? = nil, ledger: UInt32? = nil, error: String? = nil)
}
```

A simulation failure throws before submission. After it, the outcome is returned:

| Outcome | `success` | `hash` | `ledger` | `error` |
|---|---|---|---|---|
| Confirmed on chain | `true` | set | set when the RPC reports it | `nil` |
| Failed on chain, as polling the RPC finds | `false` | set | set when the RPC reports it | Result XDR, or a reason when the RPC returns none |
| The RPC refused the transaction | `false` | set | `nil` | Error result XDR or reason |
| The relayer refused the transaction, reported that it failed on chain, or accepted it without returning a hash | `false` | `nil` | `nil` | The relayer's error; `"Relayer submission failed"` when the relayer sends none |
| Not confirmed within about 90 seconds, or polling failed | `false` | set | `nil` | Reason |

The RPC send throws `SubmissionFailed` when the request fails, and when the RPC queues the transaction without returning a hash.

## Credential management

```swift
public final class OZCredentialManager: @unchecked Sendable
```

`kit.credentialManager` reads and changes the passkey records in the storage adapter and checks them against their wallets on chain. No connect, creation, or sync removes a record.

| Status | Meaning |
|---|---|
| `pending` | The wallet is not verified yet: a new or unconfirmed deployment, or an added passkey whose addition is not confirmed. |
| `failed` | The deployment or the addition failed. Retry a deployment with [deployPendingCredential](#deploypendingcredential), or connect by credential ID when the wallet exists. Retry an addition with [addPasskey](#addpasskey) and the record's key. |
| `deployed` | With `birthWasmHash` set: this device verified the wallet, the device's approval. |
| `occupied` | The derived address holds a wallet whose creation does not fit the accepted deployers, builds, and policy sets. |

#### createPendingCredential

```swift
public func createPendingCredential(
    credentialId: String,
    publicKey: Data,
    contractId: String,
    nickname: String? = nil,
    transports: [String]? = nil,
    deviceType: String? = nil,
    backedUp: Bool? = nil
) async throws -> OZStoredCredential
```

Stores a new `pending` record. `publicKey` must be a 65-byte uncompressed P-256 point and `credentialId` Base64URL; the record is stored under the unpadded ID.

Throws:

- `SmartAccountValidationException.InvalidInput`: an invalid key or ID.
- `SmartAccountCredentialException.AlreadyExists`: a record with this ID exists.
- `SmartAccountStorageException.WriteFailed`: the write fails.

#### saveCredential

```swift
public func saveCredential(
    credentialId: String,
    publicKey: Data,
    nickname: String? = nil,
    contractId: String? = nil
) async throws -> OZStoredCredential
```

Stores a record with the checks of `createPendingCredential`, replacing an existing one. It stores no WebAuthn metadata and stores a `nil` `contractId` as an empty string.

Throws:

- `SmartAccountCredentialException.AlreadyExists` (3002): the existing record is an approval (`deployed` with `birthWasmHash`).
- `SmartAccountValidationException.InvalidInput`, `SmartAccountStorageException`: as for `createPendingCredential`, and a failed read.

#### sync

```swift
@discardableResult
public func sync(credentialId: String) async throws -> Bool
```

Checks a record against its wallet on chain and returns `true` when the check of the table passes. For a creating passkey that this device has not approved, that check verifies the creation and then reads context rule 0 without approving the record. It approves the record of a passkey added on this device, but not the record of a creating passkey; a verified connect does that.

| Record | Check | Effect on the record |
|---|---|---|
| The wallet's creating passkey, approved | The passkey is in context rule 0. | None |
| The wallet's creating passkey, not approved | The creation verifies as on a passkey connect, and the passkey is in context rule 0. | A contradicting creation makes it `occupied` without reading the rule. After a verified creation and a rule read that does not throw, `failed` or `occupied` becomes `pending`, also when `sync` returns `false`. |
| A passkey added to the wallet | The stored context rule holds the passkey. | Added on this device: approved. Addition failed on chain: `failed`. |
| Neither | None; returns `false`. | None |

Throws, emitting `credentialSyncFailed` first and leaving the record unchanged:

- `SmartAccountWalletException.ProvenanceUnverified`, `IndexerBehind`: the creation cannot be checked.
- `SmartAccountIndexerException`, `SmartAccountTransactionException`: a request fails.

#### syncAll

```swift
public func syncAll() async throws -> OZSyncResult
```

Syncs every record and continues after a sync that throws.

Throws:

- `SmartAccountStorageException.ReadFailed`: the records cannot be read.

#### deleteCredential

```swift
public func deleteCredential(credentialId: String) async throws
```

Runs `sync` first, then deletes the record and emits `credentialDeleted`. Deletion is refused when `sync` returns `true` or throws, unless the wallet's creation can permanently not be checked. A `false` result permits deletion; it does not prove that the passkey has no authority over the wallet.

Throws:

- `SmartAccountCredentialException.Invalid`: `sync` returned `true`.
- The error of `sync`, except a `ProvenanceUnverified` whose `reason.isPermanent` is `true`; that record is deleted.
- `SmartAccountCredentialException.NotFound`: no record with this ID.
- `SmartAccountStorageException`: the record cannot be read (the message names `clearAll()`) or deleted.

#### Lookup and update methods

```swift
public func getCredential(credentialId: String) async throws -> OZStoredCredential?
public func getCredentialsByContract(contractId: String) async throws -> [OZStoredCredential]
public func getAllCredentials() async throws -> [OZStoredCredential]
public func getForConnectedWallet() async throws -> [OZStoredCredential]
public func getPendingCredentials() async throws -> [OZStoredCredential]
public func updateNickname(credentialId: String, nickname: String?) async throws
```

`getForConnectedWallet` returns the records of the connected wallet, and an empty list when no wallet is connected. `getPendingCredentials` returns the records that are `pending`, `failed`, or `occupied`. `updateNickname` throws `SmartAccountCredentialException.NotFound` for an unknown ID; `nil` keeps the stored nickname.

#### clearAll

```swift
public func clearAll() async throws
```

Deletes every record and the session, and disconnects the kit, emitting `walletDisconnected` when it ends a connection. When one step fails, it still runs the others, then throws the first failure.

### Credential types

#### OZStoredCredential

```swift
public struct OZStoredCredential: Sendable, Equatable, Hashable {
    public let credentialId: String
    public let publicKey: Data
    public let contractId: String?
    public let deploymentStatus: OZCredentialDeploymentStatus
    public let deploymentTransactionHash: String?
    public let deploymentError: String?
    public let contextRuleId: UInt32?
    public let birthWasmHash: String?
    public let createdAt: Int64
    public let lastUsedAt: Int64?
    public let nickname: String?
    public let isPrimary: Bool
    public let transports: [String]?
    public let deviceType: String?
    public let backedUp: Bool?

    public init(credentialId: String, publicKey: Data, contractId: String? = nil,
                deploymentStatus: OZCredentialDeploymentStatus = .pending,
                deploymentError: String? = nil, deploymentTransactionHash: String? = nil,
                contextRuleId: UInt32? = nil, birthWasmHash: String? = nil,
                createdAt: Int64 = Int64(Date().timeIntervalSince1970 * 1000), lastUsedAt: Int64? = nil, nickname: String? = nil,
                isPrimary: Bool = false, transports: [String]? = nil, deviceType: String? = nil,
                backedUp: Bool? = nil)
    public func applyUpdate(_ updates: OZStoredCredentialUpdate) -> OZStoredCredential
}
```

| Field | Description |
|---|---|
| `publicKey` | Uncompressed P-256 public key, 65 bytes. |
| `contractId` | The wallet; `nil` or empty before the address is known. |
| `deploymentTransactionHash` | Hash of the wallet's deployment or of the passkey's addition, once known. The record a connect or `confirmPasskeySigner` approves holds none. |
| `contextRuleId` | The rule that holds a passkey added to a wallet; `nil` for the creating passkey. |
| `birthWasmHash` | The build the wallet was created with, set when this device verified the wallet. |
| `createdAt`, `lastUsedAt` | Milliseconds since 1970; `lastUsedAt` changes when the passkey signs a wallet transaction. |
| `transports`, `deviceType`, `backedUp` | WebAuthn metadata from the registration, as [WebAuthnRegistrationResult](#webauthnregistrationresult) describes. |

`applyUpdate` returns a copy with the non-`nil` fields of `updates` applied.

#### OZCredentialDeploymentStatus

```swift
public enum OZCredentialDeploymentStatus: String, Sendable, CaseIterable {
    case pending = "PENDING"
    case failed = "FAILED"
    case deployed = "DEPLOYED"
    case occupied = "OCCUPIED"
}
```

[Credential management](#credential-management) describes the statuses.

#### OZStoredCredentialUpdate

```swift
public struct OZStoredCredentialUpdate: Sendable, Equatable, Hashable {
    public init(
        deploymentStatus: OZCredentialDeploymentStatus? = nil,
        deploymentError: String? = nil,
        deploymentTransactionHash: String? = nil,
        contractId: String? = nil,
        lastUsedAt: Int64? = nil,
        nickname: String? = nil,
        isPrimary: Bool? = nil,
        transports: [String]? = nil,
        deviceType: String? = nil,
        backedUp: Bool? = nil
    )
}
```

A partial update for [OZStorageAdapter.update](#ozstorageadapter-protocol), with a `public let` per parameter. A `nil` field leaves the stored value unchanged; to clear a field, save a full record. An update keeps `contextRuleId` and `birthWasmHash`.

#### OZStoredSession

```swift
public struct OZStoredSession: Sendable, Equatable, Hashable {
    public let credentialId: String
    public let contractId: String
    public let connectedAt: Int64
    public let expiresAt: Int64
    public var isExpired: Bool { get }

    public init(credentialId: String, contractId: String, connectedAt: Int64, expiresAt: Int64)
}
```

The saved session. Times are milliseconds since 1970; `isExpired` is `true` from `expiresAt` on.

#### OZSyncResult

```swift
public struct OZSyncResult: Sendable, Equatable, Hashable {
    public let deployed: Int
    public let pending: Int
    public let failed: Int
    public let occupied: Int
    public let signerAbsent: Int
    public let notApplicable: Int
    public let outcomes: [String: OZCredentialSyncOutcome]
    public let errors: [String: Error]
    public init(deployed: Int, pending: Int, failed: Int, occupied: Int = 0, signerAbsent: Int = 0,
                notApplicable: Int = 0, outcomes: [String: OZCredentialSyncOutcome] = [:],
                errors: [String: Error] = [:])
}
```

The counts match the outcomes. `outcomes` holds the outcome of every record and `errors` each thrown error, keyed by credential ID.

#### OZCredentialSyncOutcome

```swift
public enum OZCredentialSyncOutcome: String, Sendable, Equatable, Hashable {
    case deployed, pending, failed, occupied, signerAbsent, notApplicable, error
}
```

| Case | Meaning |
|---|---|
| `deployed` | `sync` returned `true`. |
| `pending`, `failed`, `occupied` | The record has this status after the sync. |
| `signerAbsent` | The record has status `deployed`, but the wallet's context rule does not hold the passkey. |
| `notApplicable` | The record names a wallet outside the passkey's derived addresses and no context rule. |
| `error` | The sync threw; `errors` holds the error. |

## Signer management

```swift
public final class OZSignerManager: @unchecked Sendable
```

`kit.signerManager` adds and removes the signers of a context rule: passkeys, Delegated Stellar accounts, and Ed25519 keys ([Signers](onboarding.md#signers)). Every change is a [wallet change](#wallet-changes) and takes `selectedSigners`, `forceMethod`, and `resolveContextRuleIds` ([Conventions](#conventions)). The [resolution](#context-rule-resolution) picks the rule that authorizes the change, which can be another rule than the one you change.

#### addNewPasskeySigner

```swift
public func addNewPasskeySigner(
    contextRuleId: UInt32,
    userName: String,
    selectedSigners: [OZSelectedSigner] = [],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZAddPasskeySignerResult
```

Registers a new passkey and adds it to rule `contextRuleId` with [addPasskey](#addpasskey). The kit must be connected with a passkey whose record approves the connected wallet. Before the addition, it stores the new passkey as `pending` with `contextRuleId` and `birthWasmHash` and emits `credentialCreated`; the record gets the addition's hash once the transaction is sent. Without `selectedSigners`, the user sees two prompts: the registration and the signature of the connected passkey.

| Outcome of the addition | Stored record | Call |
|---|---|---|
| Refused by the relayer or the RPC | `failed` | Returns `transactionResult` with `success == false`. |
| Not sent, because the simulation, the signing, or the route check throws | `failed` | Rethrows that error. |
| Unknown, such as a polling timeout | `pending`, with the hash when one is known | Returns `transactionResult` with `success == false`, the reason, and the hash when one is known. Throws `SubmissionFailed` when every poll fails or the RPC send fails in transport. |
| Included in a ledger, and the rule holds the new signer | Approved; the passkey connects on this device without a prompt | Returns. |
| Included in a ledger, and the rule does not hold the new signer | `pending` after a successful transaction, `failed` after a failed one | Returns. |

Throws:

- `SmartAccountWalletException.OwnershipUnverified`: the connected passkey's record does not approve the connected wallet.
- `WebAuthnException.NotSupported`: no `webauthnProvider`.
- `SmartAccountValidationException.InvalidInput`: a connection from `connectToContract`, a rule the wallet does not store, or a registered key that is not a P-256 point.
- `SmartAccountCredentialException.AlreadyExists`: the record of the registered passkey already approves a wallet.
- `SmartAccountStorageException`: the record cannot be stored.

#### confirmPasskeySigner

```swift
public func confirmPasskeySigner(credentialId: String, contextRuleId: UInt32? = nil) async throws -> OZStoredCredential
```

Approves on this device a passkey that another device added to the connected wallet, so that the passkey connects here. It prompts for that passkey, checks the signature with the verifier, sends no transaction, and returns the approved record. The kit must be connected with a passkey whose record approves the wallet. When you know the rule, pass `contextRuleId`; without it, the kit reads every rule with an ID less than `maxContextRuleScanId`.

Throws:

- `SmartAccountSignerException.NotFound`: the rule does not exist; no rule read holds the passkey; or no rule read holds it unexpired and exactly once while the wallet stores rules with IDs from `maxContextRuleScanId` up, which were not read.
- `SmartAccountWalletException.OwnershipUnverified`: the connected passkey's record does not approve the wallet; the verifier refuses the signature; or no rule holds the passkey unexpired and exactly once and every stored rule was read.
- `SmartAccountValidationException.InvalidInput`: a connection without a passkey; the wallet's creating passkey; several signers or another verifier for the credential; a signer key that is not a P-256 point; or a prompt that returns another credential.
- `SmartAccountWalletException.NotConnected`, `WebAuthnException`, `SmartAccountTransactionException`, `SmartAccountStorageException`.

#### addPasskey

```swift
public func addPasskey(
    contextRuleId: UInt32,
    publicKey: Data,
    credentialId: Data,
    selectedSigners: [OZSelectedSigner] = [],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

Adds a registered passkey to rule `contextRuleId`, verified by `config.webauthnVerifierAddress`. `publicKey` is the 65-byte uncompressed P-256 key and `credentialId` the raw ID bytes; together they may hold at most 256 bytes. It stores no record; [addNewPasskeySigner](#addnewpasskeysigner) does.

#### addDelegated

```swift
public func addDelegated(
    contextRuleId: UInt32,
    address: String,
    selectedSigners: [OZSelectedSigner] = [],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

Adds a Stellar account (`G...`) as a Delegated signer of rule `contextRuleId`. It refuses contract addresses ([Security advisories](trust-and-deployment.md#security-advisories)).

Throws:

- `SmartAccountValidationException.InvalidInput`: `address` is the shared default deployer or the wallet itself.
- `SmartAccountValidationException.InvalidAddress`: any other address that is not an account address.

#### addEd25519

```swift
public func addEd25519(
    contextRuleId: UInt32,
    verifierAddress: String,
    publicKey: Data,
    selectedSigners: [OZSelectedSigner] = [],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

Adds a 32-byte Ed25519 public key, verified by the Ed25519 verifier contract `verifierAddress`, to rule `contextRuleId`.

#### removeSigner

```swift
public func removeSigner(
    contextRuleId: UInt32,
    signerId: UInt32,
    selectedSigners: [OZSelectedSigner] = [],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

Removes the signer with ID `signerId`, as listed in [OZParsedContextRule.signerIds](#ozparsedcontextrule). For a rule without policies, the contract refuses to remove the last signer (3004).

#### removeSignerBySigner

```swift
public func removeSignerBySigner(
    contextRuleId: UInt32,
    signer: any OZSmartAccountSigner,
    selectedSigners: [OZSelectedSigner] = [],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

Reads the rule, finds `signer` in it, and removes it with `removeSigner`.

Throws:

- `SmartAccountValidationException`: the rule does not hold `signer`.

#### OZAddPasskeySignerResult

```swift
public struct OZAddPasskeySignerResult: Sendable, Hashable {
    public let credentialId: String       // Base64URL
    public let publicKey: Data            // 65-byte uncompressed P-256 key
    public let transactionResult: OZTransactionResult
    public init(credentialId: String, publicKey: Data, transactionResult: OZTransactionResult)
}
```

## Context rule management

```swift
public final class OZContextRuleManager: @unchecked Sendable
```

`kit.contextRuleManager` adds, reads, changes, and removes the context rules of the connected wallet ([Context rules](onboarding.md#context-rules)). The changes are [wallet changes](#wallet-changes) and take `selectedSigners`, `forceMethod`, and `resolveContextRuleIds`. Before it submits, the kit checks the contract limits of a rule, and refuses an empty name, which the contract accepts:

- a name of 1 to 20 UTF-8 bytes;
- at most 15 signers and at most 5 policies, with at least one signer or policy;
- at most 256 bytes of key data per External signer.

#### addContextRule

```swift
public func addContextRule(
    contextType: OZContextRuleType,
    name: String,
    validUntil: UInt32? = nil,
    signers: [any OZSmartAccountSigner],
    policies: [String: SCValXDR] = [:],
    selectedSigners: [OZSelectedSigner] = [],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

Adds a rule.

- `contextType`: the operations the rule matches.
- `validUntil`: the last ledger the rule applies to; `nil` for no expiry.
- `signers`: the rule's signers. A Delegated signer must be an account address that [addDelegated](#adddelegated) accepts.
- `policies`: policy contract address (`C...`) to install parameters.

Throws:

- `SmartAccountValidationException.InvalidInput`, `InvalidAddress`: a limit or a signer the kit refuses.

#### getContextRule

```swift
public func getContextRule(id: UInt32) async throws -> SCValXDR
```

Reads one rule as raw `SCValXDR` through a simulation. [listContextRules](#listcontextrules) returns parsed rules.

Throws:

- `SmartAccountTransactionException.SimulationFailed`: the rule does not exist, or the read fails.

#### getContextRulesCount

```swift
public func getContextRulesCount() async throws -> UInt32
```

Returns the number of rules the wallet stores.

#### getAllContextRules

```swift
public func getAllContextRules(maxScanId: UInt32? = nil) async throws -> [SCValXDR]
```

Reads the stored rules as raw values in ID order. It reads IDs from 0 up, skips removed rules (contract error 3000), and stops when it has the stored count or reaches `maxScanId`; `nil` uses `config.maxContextRuleScanId`. Any other failed read throws `SmartAccountTransactionException`.

#### listContextRules

```swift
public func listContextRules(maxScanId: UInt32? = nil) async throws -> [OZParsedContextRule]
```

Returns the stored rules parsed, expired rules included, as `getAllContextRules` reads them.

#### updateName

```swift
public func updateName(
    id: UInt32,
    name: String,
    selectedSigners: [OZSelectedSigner] = [],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

Renames a rule. The name has no effect on matching.

#### updateValidUntil

```swift
public func updateValidUntil(
    id: UInt32,
    validUntil: UInt32?,
    selectedSigners: [OZSelectedSigner] = [],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

Sets the last ledger a rule applies to; `nil` removes the expiry.

#### removeContextRule

```swift
public func removeContextRule(
    id: UInt32,
    selectedSigners: [OZSelectedSigner] = [],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

Removes a rule. Its ID stays unused.

#### OZContextRuleType

```swift
public enum OZContextRuleType: Sendable, Hashable, CustomStringConvertible {
    case defaultRule
    case callContract(contractAddress: String)
    case createContract(wasmHash: Data)
    case createContractExternalRef(owner: String, tag: String)

    public func toScVal() throws -> SCValXDR
    public var description: String { get }
}
```

| Case | Matches | `description` |
|---|---|---|
| `defaultRule` | Any operation. | `Default` |
| `callContract` | Calls to the contract `contractAddress`. | `CallContract:<address>` |
| `createContract` | Deployments of the 32-byte WASM hash. | `CreateContract:<hash in lowercase hex>` |
| `createContractExternalRef` | Deployments from the executable reference that the contract `owner` stores under `tag` (CAP-85). A stellar-accounts 0.7 build rejects this case in the simulation. | `CreateContractExternalRef:<owner>:<tag>` |

A deployment of a Stellar Asset Contract matches no specific case; automatic resolution throws `InvalidInput` for it. `toScVal()` returns the contract's encoding, such as `vec([Symbol("CallContract"), Address(contractAddress)])`. [OZBuilders](#ozbuilders) builds validated values.

#### OZParsedContextRule

```swift
public struct OZParsedContextRule: Sendable, Hashable {
    public let id: UInt32
    public let contextType: OZContextRuleType
    public let name: String
    public let signers: [any OZSmartAccountSigner]
    public let signerIds: [UInt32]
    public let policies: [String]
    public let policyIds: [UInt32]
    public let validUntil: UInt32?
    public init(id: UInt32, contextType: OZContextRuleType, name: String,
                signers: [any OZSmartAccountSigner], signerIds: [UInt32], policies: [String],
                policyIds: [UInt32], validUntil: UInt32?)
}
```

`signerIds[i]` is the ID of `signers[i]`, and `policyIds[i]` the ID of the policy contract `policies[i]`. `validUntil` is `nil` for a rule without expiry.

## Policy management

```swift
public final class OZPolicyManager: @unchecked Sendable
```

`kit.policyManager` installs and removes the policies of a context rule ([Policies](onboarding.md#policies)). A rule holds at most 5, and every policy must pass. The changes are [wallet changes](#wallet-changes) and take `selectedSigners`, `forceMethod`, and `resolveContextRuleIds`.

#### addSimpleThreshold

```swift
public func addSimpleThreshold(
    contextRuleId: UInt32,
    policyAddress: String,
    threshold: UInt32,
    selectedSigners: [OZSelectedSigner] = [],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

Installs the simple threshold policy at `policyAddress`: any `threshold` of the rule's signers approve. A `threshold` of 0 throws `SmartAccountValidationException.InvalidInput` before any request.

#### addWeightedThreshold

```swift
public func addWeightedThreshold(
    contextRuleId: UInt32,
    policyAddress: String,
    signerWeights: [OZSignerWeightEntry],
    threshold: UInt32,
    selectedSigners: [OZSelectedSigner] = [],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

Installs the weighted threshold policy: the weights of the signing signers must reach `threshold`. An empty `signerWeights` or a `threshold` of 0 throws `SmartAccountValidationException.InvalidInput` before any request.

#### addSpendingLimit

```swift
public func addSpendingLimit(
    contextRuleId: UInt32,
    policyAddress: String,
    spendingLimit: String,
    periodLedgers: UInt32,
    decimals: Int = 7,
    selectedSigners: [OZSelectedSigner] = [],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

Installs the spending limit policy: the transfers through the rule may spend at most `spendingLimit` within any window of `periodLedgers` ledgers. One ledger takes about 5 seconds, so a day is about 17,280 ledgers. The policy installs only on a `callContract` rule for the token; [Limit what a signer can do](guide.md#limit-what-a-signer-can-do) shows the setup.

- `spendingLimit`: positive decimal amount, converted with `decimals`.
- `decimals`: the token's decimal places; the method does not read them from the token.

Throws:

- `SmartAccountValidationException.InvalidInput`, before any request: a `spendingLimit` that [amountToBaseUnits](#amounttobaseunits) refuses, with its `InvalidAmount` as `cause`; a result outside the `i128` range; a `periodLedgers` of 0.

#### removePolicy

```swift
public func removePolicy(
    contextRuleId: UInt32,
    policyId: UInt32,
    selectedSigners: [OZSelectedSigner] = [],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

Removes the policy with ID `policyId`, as listed in [OZParsedContextRule.policyIds](#ozparsedcontextrule).

#### removePolicyByAddress

```swift
public func removePolicyByAddress(
    contextRuleId: UInt32,
    policyAddress: String,
    selectedSigners: [OZSelectedSigner] = [],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

Reads the rule, finds the policy contract `policyAddress` in it, and removes it with `removePolicy`.

Throws:

- `SmartAccountValidationException`: the rule does not hold the policy.

#### addPolicy

```swift
public func addPolicy(
    contextRuleId: UInt32,
    policyAddress: String,
    installParams: SCValXDR,
    selectedSigners: [OZSelectedSigner] = [],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

Installs any policy contract. `installParams` is the value the policy's `install` function expects: for a custom policy, the value its contract defines; for a built-in policy, `OZPolicyInstallParams.toScVal()`.

This example installs a custom policy whose `install` function expects a map with one parameter:

```swift
// customPolicy: the C... address of your policy contract.
func installCustomPolicy(_ kit: OZSmartAccountKit, customPolicy: String) async throws -> OZTransactionResult {
    let installParams = SCValXDR.map([
        SCMapEntryXDR(key: .symbol("my_param"), val: .u32(42))
    ])
    return try await kit.policyManager.addPolicy(
        contextRuleId: 0,
        policyAddress: customPolicy,
        installParams: installParams
    )
}
```

Throws:

- `SmartAccountValidationException`: `policyAddress` is not a contract address.

#### sortMapByKeyXdr

```swift
public static func sortMapByKeyXdr(_ entries: [SCMapEntryXDR]) -> [SCMapEntryXDR]
```

Returns the entries in the key order that the Soroban host requires for a map, which rejects a map with keys out of order. Use it for maps built from your own data, such as the install parameters of a custom policy.

#### OZPolicyInstallParams

```swift
public enum OZPolicyInstallParams: Sendable {
    case simpleThreshold(threshold: UInt32)
    case weightedThreshold(signerWeights: [OZSignerWeightEntry], threshold: UInt32)
    case spendingLimit(spendingLimit: String, periodLedgers: UInt32)

    public func toScVal() throws -> SCValXDR
}
```

The install parameters of the three built-in policies, for `addPolicy` and for `defaultPolicies`. `spendingLimit` takes an integer amount in base units, unlike `addSpendingLimit`. `toScVal()` returns the encoded map with sorted keys.

Throws (`toScVal`):

- `SmartAccountValidationException.InvalidInput`: a zero threshold, empty `signerWeights`, a spending limit that is not a positive integer or exceeds the range of an `i128`, or a zero period.

#### OZSignerWeightEntry

```swift
public struct OZSignerWeightEntry: Sendable {
    public let signer: any OZSmartAccountSigner
    public let weight: UInt32
    public init(signer: any OZSmartAccountSigner, weight: UInt32)
}
```

A signer and its weight for the weighted threshold policy. The contract accepts a weight of 0 and refuses a threshold greater than the sum of the weights.

## Multi-signer operations

```swift
public class OZMultiSignerManager: @unchecked Sendable
```

`kit.multiSignerManager` signs with the signers you list in `selectedSigners` ([Signer selection](#signer-selection)). An empty list throws `SmartAccountValidationException.InvalidInput`, except in `submitWithMultipleSigners`. For each authorization entry of the wallet, the passkeys sign first, then the Ed25519 signers, then the wallet signers, each kind in list order. Each passkey signature shows a prompt, and a canceled prompt ends the call before the next signer. The methods also work on a connection from `connectToContract`.

Before any signer is asked, the kit checks:

- each wallet signer has a source in `kit.externalSigners` and is not a muxed account (`M...`) or muxed contract (`W...`) address;
- each passkey entry carries `keyData`;
- each Ed25519 entry has a contract verifier address, a 32-byte key, and a registered signing source.

A failed check throws `SmartAccountValidationException.InvalidInput`.

#### multiSignerTransfer

```swift
public func multiSignerTransfer(
    tokenContract: String,
    recipient: String,
    amount: String,
    decimals: Int? = nil,
    selectedSigners: [OZSelectedSigner],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

[transfer](#transfer) signed by `selectedSigners`.

#### multiSignerContractCall

```swift
public func multiSignerContractCall(
    target: String,
    targetFn: String,
    targetArgs: [SCValXDR] = [],
    selectedSigners: [OZSelectedSigner],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

[contractCall](#contractcall) signed by `selectedSigners`. It refuses a [wallet change](#wallet-changes).

#### multiSignerAdminContractCall

```swift
public func multiSignerAdminContractCall(
    target: String,
    targetFn: String,
    targetArgs: [SCValXDR] = [],
    selectedSigners: [OZSelectedSigner],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

[adminContractCall](#admincontractcall) signed by `selectedSigners`, on the admin path.

#### multiSignerExecuteAndSubmit

```swift
public func multiSignerExecuteAndSubmit(
    target: String,
    targetFn: String,
    targetArgs: [SCValXDR] = [],
    selectedSigners: [OZSelectedSigner],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

[executeAndSubmit](#executeandsubmit) signed by `selectedSigners`, on the admin path.

#### submitWithMultipleSigners

```swift
public func submitWithMultipleSigners(
    hostFunction: HostFunctionXDR,
    selectedSigners: [OZSelectedSigner],
    forceMethod: OZSubmissionMethod? = nil,
    resolveContextRuleIds: OZResolveContextRuleIds? = nil
) async throws -> OZTransactionResult
```

Simulates `hostFunction`, has every listed signer sign each authorization entry of the wallet, simulates again for the final fees, and submits. With an empty list, no signer signs. It refuses a [wallet change](#wallet-changes).

#### OZSelectedSigner

```swift
public enum OZSelectedSigner: Sendable, Hashable {
    case passkey(credentialId: String, credentialIdBytes: Data? = nil, keyData: Data? = nil, transports: [String]? = nil)
    case wallet(accountId: String)
    case ed25519(verifierAddress: String, publicKey: Data)
}
```

A signer that signs a call.

| Case | Signs with | Values |
|---|---|---|
| `passkey` | The passkey's prompt. | `credentialId`: Base64URL ID. `keyData`: the signer's key data on chain, the 65-byte public key followed by the credential ID bytes; required, `nil` throws `InvalidInput` before any prompt. `credentialIdBytes` and `transports`: optional; with `credentialIdBytes`, the prompt offers only this passkey. |
| `wallet` | The account's key: a keypair registered with `addFromSecret` ([External signer management](#external-signer-management)), else the `externalWallet` adapter. | `accountId`: the Delegated account (`G...`). |
| `ed25519` | The registered Ed25519 source: the `externalEd25519Adapter` when it can sign, else a key from [addEd25519FromRawKey](#added25519fromrawkey). | `verifierAddress` and the 32-byte `publicKey` of the External signer on chain. |

[Sign with several signers](guide.md#sign-with-several-signers) shows a helper that builds a `passkey` value from a stored record.

## External signer management

```swift
public actor OZExternalSignerManager {
    public init(
        networkPassphrase: String,
        walletAdapter: OZExternalWalletAdapter? = nil,
        ed25519Adapter: OZExternalEd25519SignerAdapter? = nil
    )
}
```

`kit.externalSigners` holds the signing sources of the `wallet` and `ed25519` signers. Each kind has two sources: an adapter from the configuration, or a key you register at runtime. Registered keys stay in memory and are never stored; `kit.close()` clears them. Call the methods with `await`. These methods change only the signing sources of this process; [removeSigner](#removesigner) removes a signer from the wallet.

| Member | Description |
|---|---|
| `var hasWalletAdapter: Bool` | `true` when a wallet adapter is set. |
| `func addFromSecret(secretKey: String) async throws -> String` | Registers the keypair of an `S...` secret key and returns its `G...` address. Throws `SmartAccountSignerException.Invalid` for a malformed key. |
| `func canSignFor(address: String) async -> Bool` | `true` when a keypair or the wallet adapter can sign for the address. |
| `func get(address: String) async -> OZExternalSignerInfo?` | The signer registered for the address. |
| `func getAll() async -> [OZExternalSignerInfo]` | All registered keypair and wallet signers. |
| `func hasSigners() async -> Bool` | `true` when at least one keypair or wallet signer is registered. |
| `func remove(address: String) async throws` | Removes the address's keypair and calls the adapter's `disconnectByAddress(address:)`. An unknown address is no error; the adapter's error is rethrown. |
| `func removeAll() async throws` | Removes all keypairs and Ed25519 keys and calls the adapter's `disconnect()`. |
| `func removeEd25519(verifierAddress: String, publicKey: Data)` | Removes a registered Ed25519 key; an adapter is not affected. |
| `func canSignEd25519For(verifierAddress: String, publicKey: Data) -> Bool` | `true` when the Ed25519 adapter or a registered key can sign for the pair. |

#### addEd25519FromRawKey

```swift
public func addEd25519FromRawKey(secretKeyBytes: Data, verifierAddress: String) throws -> Data
```

Registers an Ed25519 key from its raw 32-byte seed (not an `S...` key) under the pair of `verifierAddress` and its public key, replacing a key registered for the same pair. Returns the 32-byte public key for [OZSelectedSigner.ed25519](#ozselectedsigner). The same key under another verifier is another signer.

Throws:

- `SmartAccountValidationException.InvalidInput`: `verifierAddress` is not a contract address, or the seed is not 32 bytes.
- `SmartAccountSignerException.Invalid`: no keypair derives from the seed.

#### signAuthEntry

```swift
public func signAuthEntry(address: String, authEntry: String) async throws -> OZSignAuthEntryResult
```

Signs the base64 authorization preimage `authEntry` for the account `address`, with its registered keypair or the wallet adapter.

Throws:

- `SmartAccountSignerException.NotFound`: no signer for the address.
- `SmartAccountTransactionException.SigningFailed`: a muxed (`M...` or `W...`) address, or signing fails.

#### signEd25519AuthDigest

```swift
public func signEd25519AuthDigest(
    verifierAddress: String,
    publicKey: Data,
    authDigest: Data
) async throws -> Data
```

Returns the Ed25519 signature of the pair's source over `authDigest`, the digest of the wallet's scheme ([computeEntryAuthDigest](#ozsmartaccountauth)). The adapter signs when its `canSignFor` returns `true`, even when a key is registered for the same pair; otherwise the registered key signs. The method checks the lengths of the digest and of the adapter's signature, but does not verify the signature. The multi-signer methods call it for each `ed25519` signer and refuse a signature that does not verify, with `SmartAccountTransactionException.SigningFailed`.

Throws:

- `SmartAccountValidationException.InvalidInput`: `authDigest` is not 32 bytes, or no source can sign for the pair.
- `SmartAccountTransactionException.SigningFailed`: the adapter throws or returns a signature that is not 64 bytes.

#### OZExternalEd25519SignerAdapter

```swift
public protocol OZExternalEd25519SignerAdapter: Sendable {
    func canSignFor(verifierAddress: String, publicKey: Data) -> Bool
    func signAuthDigest(authDigest: Data, publicKey: Data) async throws -> Data
}
```

An Ed25519 source outside the process, such as a hardware key or a signing service, set as `config.externalEd25519Adapter`. Return `true` from `canSignFor` only when `signAuthDigest` succeeds for that key. `signAuthDigest` returns the 64-byte signature over the 32-byte digest; the kit verifies it and throws `SigningFailed` for an invalid one.

#### OZExternalSignerInfo

```swift
public enum OZExternalSignerType: String, Sendable, Codable, CaseIterable {
    case keypair = "KEYPAIR"
    case wallet = "WALLET"
}

public struct OZExternalSignerInfo: Sendable, Codable, Equatable, Hashable {
    public let address: String
    public let type: OZExternalSignerType
    public let walletName: String?   // set for .wallet
    public let walletId: String?     // set for .wallet
    public init(address: String, type: OZExternalSignerType, walletName: String? = nil,
                walletId: String? = nil)
}
```

## Events

`kit.events` reports what the kit does: connections, credentials, sessions, and transactions. It does not report the contract events of the wallet, such as an added signer or policy. Read those from the RPC with a `SorobanServer` of your own:

```swift
// rpcUrl: your Soroban RPC endpoint; fromLedger: the first ledger to read.
let server = SorobanServer(endpoint: rpcUrl)
let filter = EventFilter(type: "contract", contractIds: [kit.contractId!])
let response = await server.getEvents(startLedger: fromLedger, eventFilters: [filter])
```

The wallet contract emits these events. The first topic is the event name as a `Symbol`, the second a `u32` ID; the data is a map from field name to value.

| Event | ID topic | Data fields |
|---|---|---|
| `context_rule_added` | Rule ID | `name`, `context_type`, `valid_until` (only with an expiry), `signer_ids`, `policy_ids` |
| `context_rule_meta_updated` | Rule ID | `name`, `valid_until` (only with an expiry) |
| `context_rule_removed` | Rule ID | None |
| `signer_added`, `signer_removed` | Rule ID | `signer_id` |
| `policy_added`, `policy_removed` | Rule ID | `policy_id` |
| `signer_registered` | Signer ID | `signer` |
| `signer_deregistered` | Signer ID | None |
| `policy_registered` | Policy ID | `policy` (contract address) |
| `policy_deregistered` | Policy ID | None |

### OZSmartAccountEventEmitter

```swift
public final class OZSmartAccountEventEmitter: @unchecked Sendable {
    public init()
    public func setErrorHandler(_ handler: OZSmartAccountEventErrorHandler?)
    @discardableResult
    public func addListener(_ listener: @escaping OZSmartAccountEventListener) -> OZSmartAccountEventUnsubscribe
    @discardableResult
    public func on(_ eventType: OZSmartAccountEventType,
                   listener: @escaping OZSmartAccountEventListener) -> OZSmartAccountEventUnsubscribe
    @discardableResult
    public func once(_ eventType: OZSmartAccountEventType,
                     listener: @escaping OZSmartAccountEventListener) -> OZSmartAccountEventUnsubscribe
    public func removeAllListeners(eventType: String? = nil)
    public func removeAllListeners()
    public func listenerCount(eventType: String) -> Int
}

public typealias OZSmartAccountEventListener = @Sendable (OZSmartAccountEvent) throws -> Void
public typealias OZSmartAccountEventErrorHandler = @Sendable (OZSmartAccountEvent, Error) -> Void
public typealias OZSmartAccountEventUnsubscribe = @Sendable () -> Void
```

| Member | Description |
|---|---|
| `addListener` | Receives every event. |
| `on` | Receives the events of one type. |
| `once` | Receives the next event of one type. |
| Returned closure | Unsubscribes the listener; calling it again has no effect. It is the only way to remove one listener. |
| `setErrorHandler` | Receives the errors that listeners throw. A throwing listener does not stop delivery to the others; without a handler, its error is dropped. |
| `removeAllListeners(eventType:)` | With a type tag, the raw value of an `OZSmartAccountEventType`, removes the `on` listeners of that type; with `nil`, or without an argument, removes all listeners. |
| `listenerCount(eventType:)` | The `on` listeners of the type tag, a raw value of `OZSmartAccountEventType`, plus all `addListener` listeners. |

Subscription and emission are thread-safe. The emitter calls listeners synchronously and outside its lock, so a listener can unsubscribe itself.

### OZSmartAccountEvent

```swift
public enum OZSmartAccountEvent: Sendable, Equatable, Hashable {
    case walletConnected(contractId: String, credentialId: String)
    case walletConnectedHeadless(contractId: String)
    case walletDisconnected(contractId: String)
    case credentialCreated(credential: OZStoredCredential)
    case credentialDeleted(credentialId: String)
    case sessionExpired(contractId: String, credentialId: String)
    case transactionSigned(contractId: String, credentialId: String?)
    case transactionSubmitted(hash: String, success: Bool)
    case credentialSyncFailed(credentialId: String, error: Error)

    public var eventTypeTag: String { get }
}
```

| Event | Emitted when |
|---|---|
| `walletConnected` | `connectWallet` connects or restores a wallet; `createWallet` or `deployPendingCredential` with `autoSubmit` connects after the confirmation. |
| `walletConnectedHeadless` | `connectToContract` connects. |
| `walletDisconnected` | `disconnect()` or `clearAll()` ends a connection, a session restore ends one, or the kit refuses the connected wallet: a connect refused with `ProvenanceUnverified`, `OwnershipUnverified`, or `CodeNotAccepted`, or a funded deployment or `connectToContract` whose code is not accepted. |
| `credentialCreated` | A passkey is registered by `createWallet` or `addNewPasskeySigner`. Its wallet may not exist yet. |
| `credentialDeleted` | `deleteCredential` deletes a record. |
| `sessionExpired` | A session restore deletes the expired session of a wallet this device approved or added a passkey to. `walletDisconnected` follows when that ended a connection. A storage adapter that returns no expired session prevents it. |
| `transactionSigned` | A method that signs with the connected passkey (empty `selectedSigners`) has signed the authorization entries, before the submission. `credentialId` names the connected passkey, also when only source-account entries passed through, and is `nil` when the simulation returned no entries. The multi-signer path does not emit it. |
| `transactionSubmitted` | The RPC queues a wallet transaction (`success` is `true`), or the relayer returns a hash for one (`success` is the relayer's). `success` reports the send, not the ledger result. Deployments, funding, and a send the RPC refuses emit none. |
| `credentialSyncFailed` | A check of `sync` fails; `sync` then throws the same error. |

`eventTypeTag` returns the type tag, such as `"WalletConnected"`. Two `credentialSyncFailed` events are equal when their credential IDs match and their errors have the same `localizedDescription`.

### OZSmartAccountEventType

```swift
public enum OZSmartAccountEventType: String, Sendable, CaseIterable {
    case walletConnected = "WalletConnected"
    case walletConnectedHeadless = "WalletConnectedHeadless"
    case walletDisconnected = "WalletDisconnected"
    case credentialCreated = "CredentialCreated"
    case credentialDeleted = "CredentialDeleted"
    case sessionExpired = "SessionExpired"
    case transactionSigned = "TransactionSigned"
    case transactionSubmitted = "TransactionSubmitted"
    case credentialSyncFailed = "CredentialSyncFailed"

    public var tag: String { get }  // rawValue
}
```

## Errors

The kit throws subclasses of `SmartAccountException`, one class per area with a final class per error. Catch the final class, such as `WebAuthnException.Cancelled`, or its area. A canceled task throws `CancellationError` instead ([Cancellation](#cancellation)). [Handle errors](guide.md#handle-errors) shows a `catch` sequence.

### SmartAccountException

```swift
public class SmartAccountException: Error, CustomStringConvertible, @unchecked Sendable {
    public let code: SmartAccountErrorCode
    public let message: String
    public let cause: Error?
    public var description: String { get }

    public static func wrapError(
        _ err: Error,
        defaultCode: SmartAccountErrorCode = .invalidInput
    ) -> SmartAccountException
}
```

`description` holds the code, the message, and the cause's message. `wrapError` returns a `SmartAccountException` unchanged and wraps any other error in the class of `defaultCode`, with the error as `cause`.

Each final class has `public init(message: String, cause: Error? = nil)`; in `SmartAccountWalletException.NotConnected`, `WebAuthnException.NotSupported` and `Cancelled`, `SmartAccountTransactionException.Timeout`, and `SmartAccountSessionException.Expired`, `message` has a default. `SimulationFailed` also has `init(message:diagnosticEventsXdr:reportedContractError:cause:)`, which sets the [details](#errors-with-details). The area classes have a static factory per error, which builds the message:

```swift
// SmartAccountConfigurationException
static func invalidConfig(details: String, cause: Error? = nil) -> InvalidConfig
static func missingConfig(param: String, cause: Error? = nil) -> MissingConfig
// SmartAccountWalletException
static func notConnected(details: String? = nil, cause: Error? = nil) -> NotConnected
static func alreadyExists(identifier: String, cause: Error? = nil) -> AlreadyExists
static func notFound(identifier: String, cause: Error? = nil) -> NotFound
static func codeNotAccepted(contractId: String, actualWasmHash: String?,
                            acceptedWasmHashes: [String], cause: Error? = nil) -> CodeNotAccepted
static func provenanceUnverified(contractId: String, reason: SmartAccountWalletProvenanceReason,
                                 details: String, cause: Error? = nil) -> ProvenanceUnverified
static func ownershipUnverified(contractId: String, credentialId: String,
                                details: String, cause: Error? = nil) -> OwnershipUnverified
static func indexerBehind(contractId: String, indexedThroughLedger: Int,
                          latestLedger: Int, cause: Error? = nil) -> IndexerBehind
// SmartAccountCredentialException
static func notFound(credentialId: String, cause: Error? = nil) -> NotFound
static func alreadyExists(credentialId: String, cause: Error? = nil) -> AlreadyExists
static func invalid(reason: String, cause: Error? = nil) -> Invalid
static func deploymentFailed(reason: String, cause: Error? = nil) -> DeploymentFailed
// WebAuthnException
static func registrationFailed(reason: String, cause: Error? = nil) -> RegistrationFailed
static func authenticationFailed(reason: String, cause: Error? = nil) -> AuthenticationFailed
static func notSupported(details: String? = nil, cause: Error? = nil) -> NotSupported
static func cancelled(cause: Error? = nil) -> Cancelled
// SmartAccountTransactionException
static func simulationFailed(reason: String, cause: Error? = nil) -> SimulationFailed
static func simulationFailed(reason: String, diagnosticEventsXdr: [String],
                             reportedContractError: ReportedContractError?,
                             cause: Error? = nil) -> SimulationFailed
static func signingFailed(reason: String, cause: Error? = nil) -> SigningFailed
static func submissionFailed(reason: String, cause: Error? = nil) -> SubmissionFailed
static func timeout(details: String? = nil, cause: Error? = nil) -> Timeout
// SmartAccountSignerException
static func notFound(signerId: String, cause: Error? = nil) -> NotFound
static func invalid(reason: String, cause: Error? = nil) -> Invalid
// SmartAccountValidationException
static func invalidAddress(address: String, cause: Error? = nil) -> InvalidAddress
static func invalidAmount(amount: String, reason: String? = nil, cause: Error? = nil) -> InvalidAmount
static func invalidInput(field: String, reason: String, cause: Error? = nil) -> InvalidInput
// SmartAccountStorageException
static func readFailed(key: String, cause: Error? = nil) -> ReadFailed
static func writeFailed(key: String, cause: Error? = nil) -> WriteFailed
// SmartAccountSessionException
static func expired(sessionId: String? = nil, cause: Error? = nil) -> Expired
static func invalid(reason: String, cause: Error? = nil) -> Invalid
// SmartAccountIndexerException
static func requestFailed(reason: String, cause: Error? = nil) -> RequestFailed
static func timeout(url: String, cause: Error? = nil) -> Timeout
```

### Error classes and codes

| Class | Error | Code | Thrown when |
|---|---|---|---|
| `SmartAccountConfigurationException` | `InvalidConfig` | 1001 | A configuration value, client URL, or provider argument is invalid. |
| | `MissingConfig` | 1002 | A required configuration value is blank. |
| `SmartAccountWalletException` | `NotConnected` | 2001 | A method needs a connected wallet. |
| | `AlreadyExists` | 2002 | Not thrown by the kit. |
| | `NotFound` | 2003 | A connect finds no wallet. |
| | `CodeNotAccepted` | 2005 | The wallet runs code outside `acceptedWasmHashes`. |
| | `ProvenanceUnverified` | 2006 | A wallet's creation does not verify. |
| | `OwnershipUnverified` | 2007 | A passkey does not prove control of a signer of the wallet. |
| | `IndexerBehind` | 2008 | The indexer's answer lacks the wallet and the indexer is behind the network; retry later. |
| `SmartAccountCredentialException` | `NotFound` | 3001 | No stored credential with the ID. |
| | `AlreadyExists` | 3002 | A credential with the ID exists or is approved. |
| | `Invalid` | 3003 | The credential is invalid for the operation. |
| | `DeploymentFailed` | 3004 | Not thrown by the kit. |
| `WebAuthnException` | `RegistrationFailed` | 4001 | The passkey registration fails. |
| | `AuthenticationFailed` | 4002 | The passkey signature fails. |
| | `NotSupported` | 4003 | A passkey prompt is needed and no `webauthnProvider` is set, or the platform has no passkeys. |
| | `Cancelled` | 4004 | The user closed the prompt. |
| `SmartAccountTransactionException` | `SimulationFailed` | 5001 | The simulation fails, often with a contract error. |
| | `SigningFailed` | 5002 | A signature cannot be produced or attached. |
| | `SubmissionFailed` | 5003 | The submission is refused or fails. |
| | `Timeout` | 5004 | A deployment is not confirmed in time, or a new account or contract does not appear in the RPC in time. |
| `SmartAccountSignerException` | `NotFound` | 6001 | No signer or rule holds the requested signer. |
| | `Invalid` | 6002 | A signing key is invalid. |
| `SmartAccountValidationException` | `InvalidAddress` | 7001 | An address has the wrong form. |
| | `InvalidAmount` | 7002 | An amount is invalid. |
| | `InvalidInput` | 7003 | Any other invalid input or refused call. |
| `SmartAccountStorageException` | `ReadFailed` | 8001 | The storage adapter cannot read. |
| | `WriteFailed` | 8002 | The storage adapter cannot write. |
| `SmartAccountSessionException` | `Expired` | 9001 | Not thrown by the kit. |
| | `Invalid` | 9002 | Not thrown by the kit. |
| `SmartAccountIndexerException` | `RequestFailed` | 10001 | An indexer request fails or returns an invalid answer. |
| | `Timeout` | 10002 | An indexer request times out. |

The codes are the cases of `SmartAccountErrorCode`:

```swift
public enum SmartAccountErrorCode: Int, Sendable, CaseIterable {
    case invalidConfig = 1001, missingConfig = 1002
    case walletNotConnected = 2001, walletAlreadyExists = 2002, walletNotFound = 2003
    case walletCodeNotAccepted = 2005, walletProvenanceUnverified = 2006
    case walletOwnershipUnverified = 2007, walletIndexerBehind = 2008
    case credentialNotFound = 3001, credentialAlreadyExists = 3002
    case credentialInvalid = 3003, credentialDeploymentFailed = 3004
    case webAuthnRegistrationFailed = 4001, webAuthnAuthenticationFailed = 4002
    case webAuthnNotSupported = 4003, webAuthnCancelled = 4004
    case transactionSimulationFailed = 5001, transactionSigningFailed = 5002
    case transactionSubmissionFailed = 5003, transactionTimeout = 5004
    case signerNotFound = 6001, signerInvalid = 6002
    case invalidAddress = 7001, invalidAmount = 7002, invalidInput = 7003
    case storageReadFailed = 8001, storageWriteFailed = 8002
    case sessionExpired = 9001, sessionInvalid = 9002
    case indexerRequestFailed = 10001, indexerTimeout = 10002

    public var code: Int { get }  // rawValue
}
```

The codes 3002, 3003, and 3004 also exist as contract error codes with other meanings. A contract error arrives inside a `SmartAccountTransactionException`; an SDK code is the `code` of the exception itself.

### Errors with details

```swift
public final class CodeNotAccepted: SmartAccountWalletException {
    public let contractId: String?
    public let actualWasmHash: String?         // lowercase hex; nil when the wallet runs no WASM
    public let acceptedWasmHashes: [String]    // the list the check applied
}
public final class ProvenanceUnverified: SmartAccountWalletException {
    public let contractId: String?
    public let reason: SmartAccountWalletProvenanceReason?
}
public final class OwnershipUnverified: SmartAccountWalletException {
    public let contractId: String?
    public let credentialId: String?
}
public final class IndexerBehind: SmartAccountWalletException {
    public let contractId: String?
    public let indexedThroughLedger: Int?
    public let latestLedger: Int?
}
public final class SimulationFailed: SmartAccountTransactionException {
    public let diagnosticEventsXdr: [String]               // base64 DiagnosticEventXDR, in order
    public let reportedContractError: ReportedContractError?
}
```

An error made by `init(message:cause:)`, or by `wrapError` from an error of another type, carries `nil` and empty values.

`reportedContractError` holds the contract error code that the simulation reports, with its `provenance`: `.hostError` when the host error names it, `.diagnosticEvents` when the kit took it from the earliest error event of a failed call. The second is a heuristic and can name another contract's error. [OZContractErrorCodes](#ozcontracterrorcodes) decodes it.

### SmartAccountWalletProvenanceReason

```swift
public enum SmartAccountWalletProvenanceReason: Sendable, CaseIterable {
    case notDerivedAddress, birthBuildNotAccepted, birthProfileMismatch, claimMismatch
    case notTopLevelCreation, historyUndecodable, creationHashUnknown, creationHistoryUnavailable
    case indexerMalformed, indexerReducerErrors, indexerTargetIncomplete
    case indexerTargetDuplicate, indexerTargetMissing

    public var isPermanent: Bool { get }
}
```

Why `ProvenanceUnverified` was thrown. `isPermanent` is `true` when a retry of the same check cannot pass; `deleteCredential` then deletes the record. Log the reason: most causes lie in your configuration or in a server, and the user cannot remove them. A changed configuration, such as a full-history `horizonUrl` for `creationHistoryUnavailable`, can make a permanent reason pass.

| Reason | Meaning | Permanent | What to do |
|---|---|---|---|
| `notDerivedAddress` | The wallet is neither at an address derived from the passkey and an accepted deployer nor the contract of the passkey's record. | No | List the deployer in `acceptedDeployers` ([Deployers and policy sets](trust-and-deployment.md#deployers-and-policy-sets)). For an added passkey, see [Connect an added passkey on another device](guide.md#connect-an-added-passkey-on-another-device). |
| `birthBuildNotAccepted` | The wallet was created with a build outside `acceptedBirthWasmHashes`. | No | If your app created wallets with this build, list it ([Accepted account code](trust-and-deployment.md#accepted-account-code)). |
| `birthProfileMismatch` | The creation does not fit the deployer, salt, constructor signer, or policies, or used the CreateContract (v1) operation. | No | List the deployer in `acceptedDeployers` or the policy map in `acceptedPolicySets`. A wallet created in another way opens only [by its address](guide.md#connect-by-address-without-a-passkey). |
| `claimMismatch` | The creation that the record or the indexer names does not match the fetched transaction. | No | Report it to the operator of that server, or use another server. |
| `notTopLevelCreation` | The transaction creates the wallet only inside a contract call, which the envelope cannot prove. | Yes | Open the wallet [by its address](guide.md#connect-by-address-without-a-passkey). |
| `historyUndecodable` | The history source returned a transaction that does not decode. | No | As for `claimMismatch`. |
| `creationHashUnknown` | No creation hash is known: the record holds none that leads to the wallet's creation, and no indexer is configured. | Yes | Set `indexerUrl`. |
| `creationHistoryUnavailable` | Neither the RPC nor Horizon holds the creation transaction. | Yes | Set `horizonUrl` to a server with the full history. |
| `indexerMalformed` | The indexer answer is not a valid schema 2 answer. | No | Use an indexer that answers in the schema the kit reads, or report it to the indexer's operator. |
| `indexerReducerErrors` | The indexer reports reducer errors and does not list the wallet, without being behind. | No | As for `claimMismatch`. |
| `indexerTargetIncomplete` | The indexer lists the wallet as incomplete. | No | As for `claimMismatch`. |
| `indexerTargetDuplicate` | The indexer lists the wallet more than once. | No | As for `claimMismatch`. |
| `indexerTargetMissing` | The current indexer answer does not list the wallet. | Yes | As for `claimMismatch`. |

### OZContractErrorCodes

```swift
public enum OZContractErrorCodes {
    public static let contextRuleNotFound: Int = 3000
    // ... one constant for each code from 3002 to 3018 ...
    public static func decode(_ code: Int) -> OZContractError?
    public static func decodeFromSimulationFailure(
        _ failure: SmartAccountTransactionException.SimulationFailed
    ) -> OZContractError?
    public static func decodeFromMessage(_ message: String?) -> OZContractError?
}

public struct OZContractError: Equatable, Hashable, Sendable {
    public let code: Int
    public let contract: String   // the contract's error enum, such as "SmartAccountError"
    public let name: String       // the variant, such as "UnauthorizedSigner"
    public init(code: Int, contract: String, name: String)
}
```

Names the errors of the OpenZeppelin contracts. They appear as `Error(Contract, #N)` in the messages of `SimulationFailed` and `SubmissionFailed`.

- `decode(_:)` names a known code and returns `nil` for others. Policy variant names repeat across contracts, so read `contract` too.
- `decodeFromSimulationFailure(_:)` decodes `reportedContractError` only.
- `decodeFromMessage(_:)` decodes the first known `Error(Contract, #N)` in a message.

The known codes:

| Contract | Codes |
|---|---|
| Smart account (`SmartAccountError`) | 3000, 3002 to 3018 |
| WebAuthn verifier (`WebAuthnError`) | 3110 to 3119 |
| Simple threshold policy (`SimpleThresholdError`) | 3200 to 3203 |
| Weighted threshold policy (`WeightedThresholdError`) | 3210 to 3214 |
| Spending limit policy (`SpendingLimitError`) | 3220 to 3227 |

The smart account's constants, as [`SmartAccountError`](https://github.com/OpenZeppelin/stellar-contracts/blob/v0.8.0/packages/accounts/src/smart_account/mod.rs) in the OpenZeppelin contracts 0.8.0 defines them:

| Code | Constant | Code | Constant |
|---|---|---|---|
| 3000 | `contextRuleNotFound` | 3010 | `tooManySigners` |
| 3002 | `unvalidatedContext` | 3011 | `tooManyPolicies` |
| 3003 | `externalVerificationFailed` | 3012 | `mathOverflow` |
| 3004 | `noSignersAndPolicies` | 3013 | `keyDataTooLarge` |
| 3005 | `pastValidUntil` | 3014 | `contextRuleIdsLengthMismatch` |
| 3006 | `signerNotFound` | 3015 | `nameTooLong` |
| 3007 | `duplicateSigner` | 3016 | `unauthorizedSigner` |
| 3008 | `policyNotFound` | 3017 | `delegatedSignerIsContextContract` |
| 3009 | `duplicatePolicy` | 3018 | `selfDelegatedSigner` |

## Constants

```swift
public enum OZConstants {
    public static let defaultSessionExpiryMs: Int64 = 604_800_000   // 7 days
    public static let defaultIndexerTimeoutMs: Int64 = 10_000       // 10 seconds
    public static let defaultRelayerTimeoutMs: Int64 = 360_000      // 6 minutes
    public static let friendbotReserveXlm: Int = 5
    public static let rpcVisibilityPollIntervalMs: Int = 1500
    public static let rpcVisibilityTimeoutSeconds: Int = 45
    public static let defaultTimeoutSeconds: Int = 30
    public static let maxSigners: Int = 15
    public static let maxPolicies: Int = 5
    public static let maxNameSize: Int = 20
    public static let maxExternalKeySize: Int = 256
    public static let clientNameHeader: String = "X-Client-Name"
    public static let clientVersionHeader: String = "X-Client-Version"
    public static let clientName: String = "ios-stellar-sdk"
    public static let maxIndexerResponseBytes: Int = 1 * 1024 * 1024
    public static let maxRelayerResponseBytes: Int = 256 * 1024
}

public enum SmartAccountConstants {
    public static let ed25519PublicKeySize: Int = 32
    public static let ed25519SecretSeedSize: Int = 32
    public static let ed25519SignatureSize: Int = 64
    public static let secp256r1PublicKeySize: Int = 65
    public static let uncompressedPubkeyPrefix: UInt8 = 0x04
}
```

| Constant | Use |
|---|---|
| `defaultSessionExpiryMs`, `defaultTimeoutSeconds` | Defaults of `sessionExpiryMs` and `timeoutInSeconds`. |
| `defaultIndexerTimeoutMs`, `defaultRelayerTimeoutMs` | Request timeouts of the HTTP clients the kit creates. |
| `friendbotReserveXlm` | XLM that `fundWallet` leaves on the temporary account. |
| `rpcVisibilityPollIntervalMs`, `rpcVisibilityTimeoutSeconds` | How the kit waits for a new account or contract to appear in the RPC. |
| `maxSigners`, `maxPolicies`, `maxNameSize`, `maxExternalKeySize` | Contract limits per rule: signers, policies, name bytes, and key data bytes per External signer. |
| `clientNameHeader`, `clientVersionHeader`, `clientName` | Headers the indexer and relayer clients send. |
| `maxIndexerResponseBytes`, `maxRelayerResponseBytes` | Largest response body the clients accept. |

Ledger and stroop conversions are in `StellarProtocolConstants` of the core SDK, such as `ledgersPerHour` (720).

## WebAuthn provider

### WebAuthnProvider (protocol)

```swift
public protocol WebAuthnProvider: Sendable {
    func register(challenge: Data, userId: Data, userName: String) async throws -> WebAuthnRegistrationResult
    func authenticate(challenge: Data, allowCredentials: [WebAuthnAllowCredential]?) async throws -> WebAuthnAuthenticationResult
}
```

Runs the passkey prompts. Use `AppleWebAuthnProvider`, or implement the protocol as [Custom WebAuthn provider](webauthn-apple.md#custom-webauthn-provider) describes. A provider throws `WebAuthnException.Cancelled` when the user closes the prompt, `NotSupported` when the platform has no passkeys, and `RegistrationFailed` or `AuthenticationFailed` for other failures.

### AppleWebAuthnProvider

```swift
@available(iOS 16.0, macOS 13.0, *)
public final class AppleWebAuthnProvider: NSObject, WebAuthnProvider, @unchecked Sendable {
    public static let defaultTimeoutMs: Int64 = 60_000
    public let rpId: String
    public let rpName: String
    public let timeout: Int64
    public var presentationContextProvider: ASAuthorizationControllerPresentationContextProviding?

    public init(rpId: String, rpName: String, timeout: Int64 = AppleWebAuthnProvider.defaultTimeoutMs) throws
    public static func create(rpId: String, rpName: String,
                              timeout: Int64 = AppleWebAuthnProvider.defaultTimeoutMs) throws -> AppleWebAuthnProvider
}
```

The provider for the system passkey prompt. `rpId` is the domain that your app's associated domain names; set `presentationContextProvider` on macOS. [WebAuthn on iOS and macOS](webauthn-apple.md) covers the setup and the errors.

Throws (`init`, `create`):

- `SmartAccountConfigurationException.InvalidConfig`: a blank `rpId` or `rpName`, or a `timeout` that is not positive.

### WebAuthnRegistrationResult

```swift
public struct WebAuthnRegistrationResult: Equatable, Hashable, Sendable {
    public let credentialId: Data
    public let publicKey: Data
    public let attestationObject: Data
    public let transports: [String]?
    public let deviceType: String?   // "singleDevice" or "multiDevice"
    public let backedUp: Bool?
    public init(credentialId: Data, publicKey: Data, attestationObject: Data,
                transports: [String]? = nil, deviceType: String? = nil, backedUp: Bool? = nil)
}
```

`publicKey` holds the 65-byte uncompressed point or a P-256 SubjectPublicKeyInfo, or is empty with the key in `attestationObject`. The kit refuses a COSE key in `publicKey`; [extractPublicKeyFromRegistration](#utilities) returns the point.

`deviceType` is `"multiDevice"` when the authenticator reports the passkey as eligible for backup, so that it can sync to other devices, and `"singleDevice"` when the passkey is bound to one device. `backedUp` tells whether the passkey is backed up now. Either is `nil` when the authenticator does not report it.

### WebAuthnAuthenticationResult

```swift
public struct WebAuthnAuthenticationResult: Equatable, Hashable, Sendable {
    public let credentialId: Data
    public let authenticatorData: Data
    public let clientDataJSON: Data
    public let signature: Data   // DER-encoded ECDSA
    public init(credentialId: Data, authenticatorData: Data, clientDataJSON: Data, signature: Data)
}
```

[normalizeSignature](#utilities) converts `signature` to the 64-byte form the verifier contract checks.

### WebAuthnAllowCredential

```swift
public struct WebAuthnAllowCredential: Equatable, Hashable, Sendable {
    public let id: Data
    public let transports: [String]?
    public init(id: Data, transports: [String]? = nil)
    public static func fromId(_ id: Data) -> WebAuthnAllowCredential
    public static func fromIds(_ ids: [Data]) -> [WebAuthnAllowCredential]
}
```

A passkey the prompt may offer. `transports` holds hints such as `"internal"` or `"hybrid"`; `AppleWebAuthnProvider` does not pass them to the system.

## Storage and adapters

### OZStorageAdapter (protocol)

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

Stores the passkey records and the session. The kit reads its [device approvals](guide.md#device-approval) from these records, so a custom adapter must:

- persist every field of `OZStoredCredential`, `contextRuleId` and `birthWasmHash` included, and every status;
- be safe for concurrent calls;
- throw on a failed read or on data it cannot decode, because `nil` means "no record";
- throw `SmartAccountCredentialException.NotFound` from `update` for an unknown ID;
- return an expired session from `getSession` and never clear it on read; the kit handles it as [connectWallet](#connectwallet) describes;
- remove undecodable data in `clear()`, which removes the records and the session.

`save` and `saveSession` overwrite. `delete` of an unknown ID does nothing.

### Built-in adapters

```swift
public final actor OZInMemoryStorageAdapter: OZStorageAdapter {  // also Equatable, Hashable
    public init()
}

@available(iOS 13.0, macOS 10.15, *)
public final actor OZKeychainStorageAdapter: OZStorageAdapter {
    public static let defaultServiceName: String = "com.soneso.stellar.smartaccount"
    public init(serviceName: String = OZKeychainStorageAdapter.defaultServiceName)
}

public final actor OZUserDefaultsStorageAdapter: OZStorageAdapter {
    public static let defaultSuiteName: String = "com.soneso.stellar.smartaccount"
    public init(suiteName: String = OZUserDefaultsStorageAdapter.defaultSuiteName) throws
}
```

[Choose storage](webauthn-apple.md#choose-storage) compares them; use `OZKeychainStorageAdapter` in production. `OZUserDefaultsStorageAdapter.init` throws `SmartAccountStorageException.WriteFailed` when the system refuses the suite name.

### OZExternalWalletAdapter (protocol)

```swift
public protocol OZExternalWalletAdapter: AnyObject, Sendable {
    func connect() async throws -> OZConnectedWallet?
    func disconnect() async throws
    func disconnectByAddress(address: String) async throws
    func signAuthEntry(preimageXdr: String, options: OZSignAuthEntryOptions?) async throws -> OZSignAuthEntryResult
    func getConnectedWallets() -> [OZConnectedWallet]
    func canSignFor(address: String) -> Bool
    func getWalletForAddress(address: String) -> OZConnectedWallet?
}
```

Connects wallet software, such as Freighter, that signs for `OZSelectedSigner.wallet` signers; set it as `config.externalWallet`. The demo app's [ExternalSignerManagerAdapter](https://github.com/Soneso/ios-oz-smartaccount-demo/blob/main/Sources/Wallet/ExternalSignerManagerAdapter.swift) is a working implementation. `connect()` returns `nil` when the user cancels. `disconnectByAddress` and `getWalletForAddress` have default implementations that do nothing and return `nil`.

The SDK calls `signAuthEntry` with the base64 `HashIDPreimage` XDR of an authorization entry, and with options that name the network passphrase and the signing `address`. The adapter decodes the XDR, signs the SHA-256 of the decoded bytes with the Ed25519 key of `address`, and returns the base64 64-byte signature. The SDK verifies the signature against `signerAddress`, or `address` when it is `nil`, and throws `SmartAccountTransactionException.SigningFailed` when the adapter throws or the signature does not verify. The preimage type follows the entry's credential type, which [useUpgradedAuthForWalletSigners](trust-and-deployment.md#compatibility-flags) selects; an adapter that signs the hash of the decoded bytes needs no case for it.

```swift
public struct OZConnectedWallet: Sendable, Equatable, Hashable {
    public let address: String      // G...
    public let walletId: String     // such as "freighter"
    public let walletName: String   // such as "Freighter"
    public init(address: String, walletId: String, walletName: String)
}

public struct OZSignAuthEntryOptions: Sendable, Equatable, Hashable {
    public let networkPassphrase: String?
    public let address: String?     // the account to sign with
    public init(networkPassphrase: String? = nil, address: String? = nil)
}

public struct OZSignAuthEntryResult: Sendable, Equatable, Hashable {
    public let signedAuthEntry: String   // base64 64-byte Ed25519 signature
    public let signerAddress: String?
    public init(signedAuthEntry: String, signerAddress: String? = nil)
}
```

### OZDeployerSigner (protocol)

```swift
public protocol OZDeployerSigner: AnyObject, Sendable {
    var address: String { get }
    func signAuthEntry(entryXdr: String) async throws -> String
}
```

Signs the deployment authorization of your own deployer account while its keys stay on your backend; set it as `config.deployerSigner`. `address` is the deployer's account (`G...`), which must exist. `signAuthEntry` receives the deployer's authorization entry as base64 `SorobanAuthorizationEntry` XDR, complete except for its signature, and returns the signed entry in the same encoding. The kit deploys the returned entry as it is, so the signer may set its own expiration ledger; the network accepts the entry when its signatures reach the account's medium threshold.

If the signer throws or does not return a valid entry, the call throws `SmartAccountTransactionException.SigningFailed` (5002). `deployPendingCredential` tries the deployment again, also after the network refused the signatures. When the caller cancels the task, the call throws `CancellationError`; a `CancellationError` that the signer throws while the task is not canceled is a `SigningFailed`. [Deployer signer](trust-and-deployment.md#deployer-signer) shows an implementation and the checks your backend runs before it signs.

## Indexer client

```swift
public class OZIndexerClient: @unchecked Sendable {
    public static let defaultIndexerUrls: [String: String]
    public init(indexerUrl: String, timeoutMs: Int64 = OZConstants.defaultIndexerTimeoutMs,
                urlSession: URLSession? = nil) throws
    public static func forNetwork(networkPassphrase: String,
                                  timeoutMs: Int64 = OZConstants.defaultIndexerTimeoutMs,
                                  urlSession: URLSession? = nil) -> OZIndexerClient?
    public static func getDefaultUrl(networkPassphrase: String) -> String?
    public func close()
    public final func performCloseInternal()
}
```

Reads which smart accounts list a passkey or address as a signer. Its answers are unverified candidates, because anyone can add a passkey to a wallet. `kit.indexerClient` is the kit's client, which `kit.close()` closes. `defaultIndexerUrls` maps the testnet passphrase to `https://testnet.mercurydata.app/rest/smart-account-indexer` and the mainnet passphrase to `https://mainnet.mercurydata.app/rest/smart-account-indexer`. `forNetwork` returns `nil` for a network without one.

`init` takes the URLs that the configuration accepts for `indexerUrl` ([OZSmartAccountConfig](#ozsmartaccountconfig)) and throws `SmartAccountConfigurationException.InvalidConfig` for any other. Without `urlSession`, the client creates a session that follows no redirects and invalidates it in `close()`. Do not use the client after `close()`. `performCloseInternal()` is the body of `close()`; call `close()`.

The request methods throw `SmartAccountIndexerException.RequestFailed` for a network error, a status other than 2xx, or an answer that does not decode, and `Timeout` for a request that times out.

#### lookupByCredentialId

```swift
public func lookupByCredentialId(credentialId: String) async throws -> OZCredentialLookupResponse
```

Returns the contracts that list the passkey as a signer. `credentialId` takes any valid spelling of the ID: padded or unpadded, in the standard or the URL alphabet.

Throws:

- `SmartAccountValidationException.InvalidInput`, before any request: `credentialId` is empty, only padding, or not Base64.
- `SmartAccountIndexerException.RequestFailed`: also for an answer that is not a valid schema 2 answer for the credential.

#### lookupByAddress

```swift
public func lookupByAddress(address: String) async throws -> OZAddressLookupResponse
```

Returns the contracts that list the account (`G...`) or contract (`C...`) address as a signer.

Throws:

- `SmartAccountValidationException.InvalidAddress`: an invalid address.

#### getContract

```swift
public func getContract(contractId: String) async throws -> OZContractDetailsResponse
```

Returns a smart account's context rules with their signers and policies, as the indexer knows them.

Throws:

- `SmartAccountValidationException.InvalidAddress`: an invalid contract address.

#### getStats

```swift
public func getStats() async throws -> OZIndexerStatsResponse
```

Returns the indexer's event, contract, and credential counts and its ledger range.

#### isHealthy

```swift
public func isHealthy() async -> Bool
```

Returns `true` when the health endpoint answers with status 2xx, JSON content, and `"status": "ok"`. Returns `false` for any failure.

### Indexer response types

All response types are `Decodable`, `Equatable`, and `Sendable`, with a public initializer that takes every field.

```swift
public struct OZCredentialLookupResponse {
    public let credentialId: String          // hex
    public let contracts: [OZIndexedContractSummary]
    public let count: Int
    public let schema: Int
    public let complete: Bool
    public let indexedThroughLedger: Int
    public let incompleteReasons: [String]?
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
```

In `OZCredentialLookupResponse`, `complete` is `true` when the indexer scanned every source and confirmed every candidate through the RPC. `indexedThroughLedger` is the latest ledger the answer reflects, and `incompleteReasons` names why an answer is incomplete, such as `index_behind`.

#### OZIndexedContractSummary

```swift
public struct OZIndexedContractSummary {
    public let contractId: String
    public let contextRuleCount: Int
    public let externalSignerCount: Int
    public let delegatedSignerCount: Int
    public let nativeSignerCount: Int
    public let firstSeenLedger: Int
    public let lastSeenLedger: Int
    public let contextRuleIds: [Int]
    public let birthWasmHash: String?
    public let creationTransactionHash: String?
    public let creationLedger: Int?
    public let currentWasmHash: String?
    public let derivedAddress: Bool?
    public let collision: Bool?
    public let incomplete: Bool?
    public let incompleteReasons: [String]?
}
```

| Field | Description |
|---|---|
| `birthWasmHash` | Hex WASM hash the wallet was created with, when known. |
| `creationTransactionHash`, `creationLedger` | The transaction and ledger that created the wallet, when known. |
| `currentWasmHash` | Hex WASM hash the wallet runs, confirmed through the RPC. |
| `derivedAddress` | Whether the indexer found the wallet at the address derived from its deployer and the credential. |
| `collision` | Whether derived and non-derived candidates exist for the credential. |
| `incomplete`, `incompleteReasons` | Whether a fact the indexer needs for this candidate is missing, and why. |

#### Rules, signers, and policies

```swift
public struct OZIndexedContextRule {
    public let contextRuleId: Int
    public let signers: [OZIndexedSigner]
    public let policies: [OZIndexedPolicy]
}

public struct OZIndexedSigner {
    public let signerType: String        // "External", "Delegated", or "Native"
    public let signerAddress: String?    // set for Delegated signers
    public let credentialId: String?     // hex, set for External signers
}

public struct OZIndexedPolicy {
    public let policyAddress: String
    public let installParams: [String: OZJSONValue]?
}

public typealias OZJSONValue = StellarJSONValue
```

`StellarJSONValue` is a JSON value enum of the core SDK with the cases `string`, `integer`, `double`, `bool`, `array`, `object`, and `null`.

#### Statistics and health

```swift
public struct OZIndexerStatsResponse {
    public let stats: OZIndexerStats
}

public struct OZIndexerStats {
    public let totalEvents: Int64
    public let uniqueContracts: Int64
    public let uniqueCredentials: Int64
    public let firstLedger: Int64
    public let lastLedger: Int64
    public let eventTypes: [OZEventTypeCount]
}

public struct OZEventTypeCount {
    public let eventType: String
    public let count: Int64
}

public struct OZIndexerHealthCheckResponse {
    public let status: String
}
```

## Relayer client

```swift
public class OZRelayerClient: @unchecked Sendable {
    public init(relayerUrl: String, timeoutMs: Int64 = OZConstants.defaultRelayerTimeoutMs,
                urlSession: URLSession? = nil) throws
    public func close()
    public final func performCloseInternal()
}
```

Sends transactions to a relayer, which submits them and pays the fees. `kit.relayerClient` is the kit's client; the kit's methods use it without your help ([Submission method](#submission-method)), and `kit.close()` closes it. `init` takes a URL as the [indexer client](#indexer-client) does, and throws `SmartAccountConfigurationException.InvalidConfig` otherwise. Without `urlSession`, the client creates a session that follows no redirects and invalidates it in `close()`. `performCloseInternal()` is the body of `close()`; call `close()`.

The methods do not throw: every failure, an encoding error included, returns in the response. Check `success`.

#### send

```swift
public func send(
    hostFunction: HostFunctionXDR,
    authEntries: [SorobanAuthorizationEntryXDR],
    perRequestTimeoutMs: Int64? = nil
) async -> OZRelayerResponse
```

Sends a host function with its signed authorization entries. The relayer builds the transaction with its own account. The kit uses it when no entry has source-account credentials.

#### sendXdr

```swift
public func sendXdr(
    transactionEnvelope: TransactionEnvelopeXDR,
    perRequestTimeoutMs: Int64? = nil
) async -> OZRelayerResponse
```

Sends a signed transaction envelope, which the relayer wraps in a fee bump. The kit uses it for transactions that need the source account's signature, such as a deployment by a custom `deployerKeypair`.

For a deployment, the relayer must return in `hash` the hash of the transaction it submits: for a fee bump, the hash of the fee-bump transaction or of its inner transaction. Any other hash fails the kit's confirmation check ([Deployment outcomes](#deployment-outcomes)).

#### OZRelayerResponse

```swift
public struct OZRelayerResponse: Decodable, Equatable, Hashable, Sendable {
    public let success: Bool
    public let transactionId: String?
    public let hash: String?
    public let status: String?
    public let error: String?
    public let errorCode: String?
    public let details: [String: OZJSONValue]?
    public init(success: Bool, transactionId: String? = nil, hash: String? = nil,
                status: String? = nil, error: String? = nil, errorCode: String? = nil,
                details: [String: OZJSONValue]? = nil)
}
```

| Field | Description |
|---|---|
| `success` | Whether the relayer accepted and submitted the transaction. |
| `transactionId` | The relayer's ID for the submission. |
| `hash` | The hash of the submitted transaction. |
| `status` | The relayer's status, such as `"PENDING"`. |
| `error`, `errorCode` | The failure; `errorCode` holds the relayer's code as sent, or `TIMEOUT` when the request times out. |
| `details` | On a failure, the relayer's `data` object; another JSON value sits under the key `"value"`. `nil` on success. |

The type decodes both the wrapped (`{"success": ..., "data": {...}}`) and the flat answer.

#### OZRelayerErrorCodes

```swift
public enum OZRelayerErrorCodes {
    public static let INVALID_PARAMS: String = "INVALID_PARAMS"
    public static let INVALID_XDR: String = "INVALID_XDR"
    public static let POOL_CAPACITY: String = "POOL_CAPACITY"
    public static let SIMULATION_FAILED: String = "SIMULATION_FAILED"
    public static let ONCHAIN_FAILED: String = "ONCHAIN_FAILED"
    public static let INVALID_TIME_BOUNDS: String = "INVALID_TIME_BOUNDS"
    public static let FEE_LIMIT_EXCEEDED: String = "FEE_LIMIT_EXCEEDED"
    public static let UNAUTHORIZED: String = "UNAUTHORIZED"
    public static let TIMEOUT: String = "TIMEOUT"
}
```

The known error codes of the relayer. `errorCode` can hold others.

## Auth helpers

The kit builds and signs authorization entries itself. These helpers serve code that builds or signs entries by hand; none of them checks for a [wallet change](#wallet-changes).

### OZSmartAccountAuth

```swift
public enum OZAuthDigestScheme: String, Sendable, Hashable {
    case legacyConcat
    case preimageV1
}

public struct OZEntryAuthDigest: Sendable {
    public let signaturePayload: Data
    public let authDigest: Data
    public let delegatedAuthArgs: [SCValXDR]
}

public enum OZSmartAccountAuth {
    public static func computeEntryAuthDigest(
        entry: SorobanAuthorizationEntryXDR,
        expirationLedger: UInt32,
        networkPassphrase: String,
        contextRuleIds: [UInt32],
        scheme: OZAuthDigestScheme
    ) async throws -> OZEntryAuthDigest

    @available(*, deprecated, message: "Computes the stellar-accounts 0.7 digest only. Use computeEntryAuthDigest with the OZAuthDigestScheme of the code the wallet runs.")
    public static func buildAuthDigest(signaturePayload: Data, contextRuleIds: [UInt32]) async throws -> Data

    public static func buildAuthPayloadHash(
        entry: SorobanAuthorizationEntryXDR,
        expirationLedger: UInt32,
        networkPassphrase: String
    ) async throws -> Data

    public static func buildSourceAccountAuthPayloadHash(
        entry: SorobanAuthorizationEntryXDR,
        address: SCAddressXDR,
        nonce: Int64,
        expirationLedger: UInt32,
        networkPassphrase: String,
        useUpgradedAuth: Bool = true
    ) async throws -> Data

    public static func signAuthEntry(
        entry: SorobanAuthorizationEntryXDR,
        signer: any OZSmartAccountSigner,
        signature: any OZSmartAccountSignature,
        expirationLedger: UInt32,
        contextRuleIds: [UInt32] = []
    ) async throws -> SorobanAuthorizationEntryXDR

    public static func addRawSignatureMapEntry(
        entry: SorobanAuthorizationEntryXDR,
        signerKey: SCValXDR,
        signatureValue: SCValXDR,
        contextRuleIds: [UInt32] = []
    ) throws -> SorobanAuthorizationEntryXDR
}
```

| Member | Description |
|---|---|
| `OZAuthDigestScheme` | The digest a build's `__check_auth` checks: `.legacyConcat` for stellar-accounts 0.7, `.preimageV1` for 0.8.0. [Accepted account code](trust-and-deployment.md#accepted-account-code) maps builds to schemes. |
| `computeEntryAuthDigest` | Returns the entry's signature payload, the digest that External signers sign, and the `__check_auth` arguments that Delegated signers authorize. `.legacyConcat` hashes `signaturePayload || contextRuleIds.toXDR()`, `.preimageV1` the XDR of `AuthDigestPreimage`. The contract refuses a signature over the other scheme's digest. |
| `buildAuthDigest` | Deprecated: the `.legacyConcat` digest only. |
| `buildAuthPayloadHash` | The signature payload of an entry with address credentials: the hash of `SorobanAuthorization` for `ADDRESS`, of `SorobanAuthorizationWithAddress` for `ADDRESS_V2` and `ADDRESS_WITH_DELEGATES`. |
| `buildSourceAccountAuthPayloadHash` | The payload for replacing source-account credentials with address credentials of `address`, which must be the address of the new credentials. `useUpgradedAuth` selects `ADDRESS_V2` (`true`) or `ADDRESS`. |
| `signAuthEntry` | Attaches a computed signature to the entry and returns a new entry. A non-empty `contextRuleIds` replaces the IDs in the entry. It does not sign. |
| `addRawSignatureMapEntry` | Adds a raw key and value to the entry's signature map, such as a Delegated signer's placeholder. |

`computeEntryAuthDigest` and `buildAuthPayloadHash` throw `SmartAccountTransactionException.SigningFailed` for credentials without an address and for a muxed (`M...` or `W...`) address; `buildSourceAccountAuthPayloadHash` throws it for a muxed `address`.

### OZSmartAccountAuthPayload

```swift
public final class OZSmartAccountAuthPayload {
    public var signers: [SignerEntry]
    public let contextRuleIds: [UInt32]
    public init(signers: [SignerEntry], contextRuleIds: [UInt32])

    public struct SignerEntry: Sendable {
        public let signer: any OZSmartAccountSigner
        public let signatureBytes: Data
        public init(signer: any OZSmartAccountSigner, signatureBytes: Data)
    }
}

public enum OZSmartAccountAuthPayloadCodec {
    public static func read(_ signatureScVal: SCValXDR) throws -> OZSmartAccountAuthPayload
    public static func write(_ payload: OZSmartAccountAuthPayload) throws -> SCValXDR
    public static func upsertSigner(payload: OZSmartAccountAuthPayload,
                                    signer: any OZSmartAccountSigner, signatureBytes: Data)
    public static func signerFromScVal(_ scVal: SCValXDR) throws -> any OZSmartAccountSigner
}
```

The `AuthPayload` map in an entry's signature: the `context_rule_ids` and a signature per signer. `read` accepts `void` (an empty payload) or the map. `write` sorts the signers into the host's map key order. `upsertSigner` adds or replaces a signer's entry. `signerFromScVal` decodes a signer key. The signature bytes depend on the verifier: [toAuthPayloadBytes](#ozsmartaccountsignature-protocol) returns them.

## Builders

### OZBuilders

```swift
public enum OZBuilders {
    public static func createDefaultContextType() -> OZContextRuleType
    public static func createCallContractContextType(contractAddress: String) throws -> OZContextRuleType
    public static func createCreateContractContextType(wasmHashHex: String) throws -> OZContextRuleType
    public static func createCreateContractContextType(wasmHash: Data) throws -> OZContextRuleType
    public static func createCreateContractExternalRefContextType(owner: String, tag: String) throws -> OZContextRuleType
    public static func collectUniqueSignersFromRules(rules: [OZParsedContextRule]) -> [any OZSmartAccountSigner]
}
```

Validated [OZContextRuleType](#ozcontextruletype) values. A contract or owner address that is not a contract address throws `SmartAccountValidationException.InvalidAddress`. A WASM hash that is not 64 hexadecimal characters, with an optional `0x`, or 32 bytes throws `InvalidInput`. `collectUniqueSignersFromRules` returns the rules' signers without duplicates, in first-seen order.

### OZSmartAccountBuilders

```swift
public enum OZSmartAccountBuilders {
    public static func createDelegatedSigner(publicKey: String) throws -> OZDelegatedSigner
    public static func createExternalSigner(verifierAddress: String, keyData: Data) throws -> OZExternalSigner
    public static func createWebAuthnSigner(webauthnVerifierAddress: String, publicKey: Data,
                                            credentialId: Data) throws -> OZExternalSigner
    public static func createEd25519Signer(ed25519VerifierAddress: String, publicKey: Data) throws -> OZExternalSigner

    public static func getCredentialIdFromSigner(signer: any OZSmartAccountSigner) -> Data?
    public static func getPublicKeyFromSigner(signer: any OZSmartAccountSigner) -> Data?
    public static func getCredentialIdStringFromSigner(signer: any OZSmartAccountSigner) -> String?
    public static func isDelegatedSigner(signer: any OZSmartAccountSigner) -> Bool
    public static func isExternalSigner(signer: any OZSmartAccountSigner) -> Bool

    public static func signerMatchesCredential(signer: any OZSmartAccountSigner, credentialId: Data) -> Bool
    public static func signerMatchesCredentialId(signer: any OZSmartAccountSigner, credentialId: String) -> Bool
    public static func signerMatchesAddress(signer: any OZSmartAccountSigner, address: String) -> Bool

    public static func signersEqual(_ a: any OZSmartAccountSigner, _ b: any OZSmartAccountSigner) -> Bool
    public static func getSignerKey(signer: any OZSmartAccountSigner) -> String
    public static func collectUniqueSigners(signers: [any OZSmartAccountSigner]) -> [any OZSmartAccountSigner]
}
```

Builds signers with the checks of their initializers ([Signer and signature types](#signer-and-signature-types)) and inspects them. The inspection helpers treat an External signer with more than 65 bytes of key data as a passkey: the 65-byte public key followed by the credential ID. `getSignerKey` returns `uniqueKey`.

## Utilities

```swift
public enum SmartAccountUtils {
    public static func normalizeSignature(_ derSignature: Data) throws -> Data
    public static func extractPublicKeyFromRegistration(
        publicKey: Data? = nil,
        authenticatorData: Data? = nil,
        attestationObject: Data? = nil
    ) throws -> Data
    public static func extractPublicKeyFromRegistration(
        _ registration: WebAuthnRegistrationResult
    ) throws -> Data
    public static func getContractSalt(credentialId: Data) -> Data
    public static func deriveContractAddress(
        credentialId: Data,
        deployerPublicKey: String,
        networkPassphrase: String
    ) throws -> String
}
```

| Function | Description |
|---|---|
| `normalizeSignature` | Converts a DER ECDSA signature to the 64-byte `r || s` form with low S that the verifier contract checks. |
| `extractPublicKeyFromRegistration(publicKey:authenticatorData:attestationObject:)` | Returns the 65-byte P-256 point of a registration. A non-empty `publicKey` decides alone and must be a raw point or a SubjectPublicKeyInfo; otherwise the COSE key in `authenticatorData`, then in the attestation object, is read. The point is checked on the curve. |
| `extractPublicKeyFromRegistration(_:)` | The same for a [WebAuthnRegistrationResult](#webauthnregistrationresult): its `publicKey`, otherwise the key in its `attestationObject`. |
| `getContractSalt` | The SHA-256 of the credential ID, the salt of the wallet's deployment. |
| `deriveContractAddress` | The wallet address for a credential ID, a deployer account (`G...`), and a network, without a request. |

## Signer and signature types

### OZSmartAccountSigner (protocol)

```swift
public protocol OZSmartAccountSigner: Sendable {
    func toScVal() throws -> SCValXDR
    var uniqueKey: String { get }
}
```

A signer as the contract stores it. `toScVal()` returns its encoding. `uniqueKey` identifies it: `delegated:<address>` or `external:<verifierAddress>:<key data hex>`.

### OZDelegatedSigner

```swift
public struct OZDelegatedSigner: OZSmartAccountSigner, Equatable, Hashable {
    public let address: String
    public init(address: String) throws
}
```

A Stellar address that authorizes with Soroban's own `require_auth`. `address` is an account (`G...`) or contract (`C...`) address; any other form throws `SmartAccountValidationException.InvalidAddress`. The type reads contract delegates already on a wallet, but the kit adds only account addresses ([addDelegated](#adddelegated)). Encoded as `vec([Symbol("Delegated"), Address(address)])`.

### OZExternalSigner

```swift
public struct OZExternalSigner: OZSmartAccountSigner, Equatable, Hashable {
    public let verifierAddress: String
    public let keyData: Data
    public init(verifierAddress: String, keyData: Data) throws
    public static func webAuthn(verifierAddress: String, publicKey: Data, credentialId: Data) throws -> OZExternalSigner
    public static func ed25519(verifierAddress: String, publicKey: Data) throws -> OZExternalSigner
}
```

A key that a verifier contract checks. `verifierAddress` must be a contract address and `keyData` not empty. `webAuthn` takes a 65-byte uncompressed P-256 key and a non-empty credential ID and stores both as `keyData`; `ed25519` takes a 32-byte key. Encoded as `vec([Symbol("External"), Address(verifierAddress), Bytes(keyData)])`.

### OZSmartAccountSignature (protocol)

```swift
public protocol OZSmartAccountSignature: Sendable {
    func toScVal() -> SCValXDR
    func toAuthPayloadBytes() throws -> Data
}
```

A signature for the `AuthPayload`. `toAuthPayloadBytes()` returns the bytes the contract passes to the verifier; it throws `SmartAccountTransactionException.SigningFailed` when the encoding fails.

| Type | `toScVal()` | `toAuthPayloadBytes()` |
|---|---|---|
| `OZWebAuthnSignature` | Map with `authenticator_data`, `client_data`, `signature` | XDR of the map |
| `OZEd25519Signature` | `bytes` of the 64-byte signature | The raw 64 bytes; the verifier refuses an XDR-encoded value |
| `OZPolicySignature` | Empty map | XDR of the empty map |

```swift
public struct OZWebAuthnSignature: OZSmartAccountSignature, Hashable {
    public let authenticatorData: Data
    public let clientData: Data
    public let signature: Data   // 64 bytes, r || s with low S
    public init(authenticatorData: Data, clientData: Data, signature: Data) throws
}

public struct OZEd25519Signature: OZSmartAccountSignature, Hashable {
    public let publicKey: Data   // 32 bytes, for the kit's own check; not sent
    public let signature: Data   // 64 bytes
    public init(publicKey: Data, signature: Data) throws
}

public struct OZPolicySignature: OZSmartAccountSignature, Hashable {
    public static let instance: OZPolicySignature
}
```

The initializers throw `SmartAccountValidationException.InvalidInput` for a wrong length.

## Support another smart-account contract

The smart-account code has two layers, both in the `stellarsdk` module, so `import stellarsdk` covers both. `core` holds what any smart-account contract can use. `oz` implements the OpenZeppelin smart account on it: `OZSmartAccountKit` and the `OZ` types are built for the OpenZeppelin contracts. To support another contract, build your implementation on `core`.

`core` holds:

- The passkey prompt: the `WebAuthnProvider` protocol with its result types, `AppleWebAuthnProvider`, and `WebAuthnAllowCredential`.
- `SmartAccountUtils`: public key extraction, signature normalization, the salt from the credential ID, and the wallet address derivation.
- The error catalog: `SmartAccountException` with its group and concrete classes, and `SmartAccountErrorCode`. `SmartAccountWalletException.ProvenanceUnverified` and `SmartAccountWalletProvenanceReason` serve the creation check of the OpenZeppelin kit and are `oz` types; their code `walletProvenanceUnverified` stays in the catalog.
- `SmartAccountConstants`.

To report an error, throw a concrete class of `core`, such as `SmartAccountValidationException.InvalidInput`, or an `Error` type of your own. The concrete classes have public initializers; `SmartAccountException` and its group classes, such as `SmartAccountWalletException`, have none. `SmartAccountException.wrapError` wraps any other error, with the error as `cause`.
