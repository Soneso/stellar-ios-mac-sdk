# Smart Account Kit

The Smart Account Kit lets your iOS or macOS app create and use Stellar smart accounts that users control with passkeys. A user approves transactions with Face ID, Touch ID, or a security key instead of a secret key. A smart account is an OpenZeppelin contract on Soroban; the kit creates it, signs for it, and manages its signers and policies.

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

New to smart accounts? The [onboarding guide](onboarding.md) explains accounts, passkeys, signers, context rules, and policies. The [demo app](https://github.com/Soneso/ios-oz-smartaccount-demo) is a runnable iOS and macOS reference implementation.

## Before you start

- Target iOS 15 or macOS 12, the SDK's minimum. `AppleWebAuthnProvider`, which every passkey prompt needs, requires iOS 16 or macOS 13.
- Set up passkeys for your app as [WebAuthn on iOS and macOS](webauthn-apple.md) describes: an associated domain, its `apple-app-site-association` file, and the `AppleWebAuthnProvider`. Passkey calls fail until the domain and the app name each other.
- Choose a submission route. With the kit's default deployer, every deployment and wallet transaction goes through a relayer, a service that submits it and pays the fees. On testnet, you can use the relayer of the demo app, listed in [Testnet values](#testnet-values). For mainnet, see [Submission routes](trust-and-deployment.md#submission-routes).

### Testnet values

The examples use these testnet values, taken on 2026-12-14 from the demo app's `DemoConfig.swift` and the README of its relayer proxy. A testnet reset replaces the contracts; the demo app's file then holds the current values.

| Value | Testnet |
|---|---|
| Relayer URL (the demo app's relayer proxy) | `https://smart-account-relayer-proxy-next.soneso.workers.dev` |
| Account WASM hash (stellar-accounts 0.8.0) | `c514d35ea67eaea9bfc1fb3327854c0c06111bc1ddebd4fe217c504c1004b9e1` |
| WebAuthn verifier | `CB26VN37RCVNTHJZDEPK6IRO2MMTS3Z2IEO5JD5BINY2OOJ5KKJG7NKY` |
| Ed25519 verifier | `CAW2Z46INPO5VIJEILMYSSEOLBVJIIII5GOE3TN5EUURSRM2FJCF7AJ6` |
| Native XLM token contract | `CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC` |
| Simple threshold policy | `CAZ2WFUDXGX265LOEARFEOYYUL6F4BYWXZLGUAWZNJY3MRFPNLSZVS4S` |
| Spending limit policy | `CC3CEYQAP6NPNFIYSWL5MVZRCPJZGWX4XO7WDEJOUVGO2FZX5OONYPA5` |
| Weighted threshold policy | `CDBYLFLUNPAYGE3AHZSMB4TFWECFCCHX6CJFMFO6HRPKK2W5PFU2LCKE` |

### Mainnet values

The mainnet account code, verifiers, and policies come from the deployment records of the reference smart-account-kit: [stellar-accounts 0.8](https://github.com/stellar/smart-account-kit/blob/main/docs/deployments-stellar-accounts-0.8-2026-10-25.md) for the account code and the policies, and [Protocol 27](https://github.com/stellar/smart-account-kit/blob/main/docs/deployments-protocol-27-2026-07-09.md) for the verifiers.

| Value | Mainnet |
|---|---|
| Relayer URL | your app sets it; see [Submission routes](trust-and-deployment.md#submission-routes) |
| Account WASM hash (stellar-accounts 0.8.0) | `c514d35ea67eaea9bfc1fb3327854c0c06111bc1ddebd4fe217c504c1004b9e1` |
| WebAuthn verifier | `CB7HENHJ7NF34I5FFXQK7D5I3WWQRGB5O5XO77D3NXMT7LM7LOKRQ5YR` |
| Ed25519 verifier | `CBOOZV2BK5OETGL4Q4KGEBESPRLJFN7DOFWDT7OZGLD7EQEZUVOWUEMC` |
| Native XLM token contract | `CAS3J7GYLGXMF6TDJBBYYSE3HQ6BBSMLNUQ34T6TZMYMW2EVH34XOWMA` |
| Simple threshold policy | `CA5YFFXY2ZKR3676EYNKEH6T7QEMWVGGPV7J2POZ27FNHCQGFKD6AIEN` |
| Spending limit policy | `CDB2CVES2QMAL73US4EEAM43B4V3MBEP4K6I2UM7XZ25O4GGQE5CY3UG` |
| Weighted threshold policy | `CD4U2LCISSOJ4JL3OKQDD7F732D67BG3CGHIOSTPWKUNLCYKE4G4MFOT` |

## Quick start

This example creates a wallet on testnet, funds it, and sends 10 XLM:

```swift
import stellarsdk

let provider = try AppleWebAuthnProvider(rpId: "wallet.example.com", rpName: "Example Wallet")

let config = try OZSmartAccountConfig(
    rpcUrl: "https://soroban-testnet.stellar.org",
    networkPassphrase: Network.testnet.passphrase,
    accountWasmHash: "c514d35ea67eaea9bfc1fb3327854c0c06111bc1ddebd4fe217c504c1004b9e1",
    webauthnVerifierAddress: "CB26VN37RCVNTHJZDEPK6IRO2MMTS3Z2IEO5JD5BINY2OOJ5KKJG7NKY",
    relayerUrl: "<relayer URL from Testnet values>",
    webauthnProvider: provider,
    storage: OZKeychainStorageAdapter()
)
let kit = OZSmartAccountKit.create(config: config)

let xlm = "CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC"

// Shows the passkey prompt, deploys the wallet, connects the kit to it,
// and funds it with testnet XLM from Friendbot.
let wallet = try await kit.walletOperations.createWallet(
    userName: "Alice",
    autoSubmit: true,
    autoFund: true,
    nativeTokenContract: xlm
)
print("Wallet \(wallet.contractId), funded: \(wallet.fundResult?.success == true)")

// Shows the passkey prompt to sign the transfer.
let result = try await kit.transactionOperations.transfer(
    tokenContract: xlm,
    recipient: "<an existing testnet account G... or a contract C...>",
    amount: "10"
)
if result.success {
    print("Transfer succeeded: \(result.hash ?? "")")
} else {
    print("Transfer failed: \(result.error ?? "unknown error")")
}
```

`createWallet` registers a passkey, derives the wallet's address from the passkey, and deploys the wallet contract with the passkey as its only signer. With `autoSubmit: true`, it submits the deployment, waits until the network confirms it, connects the kit to the wallet, and saves a session. `autoFund` works only on testnet and sends the XLM through `nativeTokenContract`; a failed funding shows in `fundResult` and does not undo the wallet. `transfer` sends to any account or contract except the wallet itself, converts the decimal amount with the token's decimals, and returns the outcome in `OZTransactionResult`.

The kit groups its operations into managers:

| Property | Use it to |
|---|---|
| `walletOperations` | Create, connect, and deploy wallets |
| `transactionOperations` | Transfer tokens, call contracts, fund on testnet |
| `signerManager` | Add and remove signers |
| `contextRuleManager` | Add, read, and change context rules |
| `policyManager` | Add and remove policies |
| `multiSignerManager` | Sign one transaction with several signers |
| `externalSigners` | Register the keys of delegated and Ed25519 signers |
| `credentialManager` | Read and manage the passkey records on this device |
| `events` | Listen to connection, credential, and transaction events |

You can share the kit and its managers across tasks. `kit.disconnect()` ends the connection and deletes the saved session; the passkey records stay for the next connect.

## Reconnect to a wallet

At app launch, restore the saved session without a prompt. If none restores, show a **Connect** button that prompts for the passkey:

```swift
// At launch: no passkey prompt.
if case let .connected(_, contractId, _)? = try await kit.walletOperations.connectWallet() {
    print("Reconnected to \(contractId)")
}

// When the user taps Connect: restores a saved session, or prompts for the passkey.
switch try await kit.walletOperations.connectWallet(options: OZConnectWalletOptions(prompt: true)) {
case let .connected(_, contractId, _)?:
    print("Connected to \(contractId)")
case let .ambiguous(credentialId, candidates)?:
    // Several addresses derived from this passkey hold a wallet. Let the user
    // pick one; showContractPicker is your own UI.
    let chosen = await showContractPicker(candidates)
    _ = try await kit.walletOperations.connectWallet(
        options: OZConnectWalletOptions(credentialId: credentialId, contractId: chosen)
    )
case nil:
    break
}
```

`.connected` carries the passkey's credential ID, the wallet's address, and `restoredFromSession`, which is `true` when the saved session restored the connection. The silent restore succeeds only on a device that approved the wallet: the device created it, added the passkey to it, or verified it in an earlier connect. The session expiry does not limit a connect with `credentialId`: to a wallet this device approved, it prompts only with `fresh: true`. [Device approval](trust-and-deployment.md#device-approval) explains what the kit checks and when it prompts.

Other ways to connect:

- `OZConnectWalletOptions(fresh: true)` always prompts, for example before a sensitive operation.
- `OZConnectWalletOptions(credentialId:contractId:)` connects a known passkey to a known wallet. The `contractId` is optional; it must be an address derived from the passkey or the wallet of the passkey's record, or the call throws `ProvenanceUnverified`. A `contractId` without a `credentialId` throws `SmartAccountValidationException.InvalidInput`.

A connect throws these `SmartAccountWalletException` errors for the wallet. The silent restore at launch returns `nil` instead, for all but `IndexerBehind`, and deletes the session:

| Error | Meaning | What to do |
|---|---|---|
| `NotFound` | No wallet was found for the passkey. | Offer to create a wallet. A passkey added on another device needs `confirmPasskeySigner` first; see [Add a signer](#add-a-signer). |
| `CodeNotAccepted` | The wallet runs code your configuration does not accept. | Do not retry. See [Accepted account code](trust-and-deployment.md#accepted-account-code). |
| `ProvenanceUnverified` | The wallet's creation could not be verified; `reason` says why. | Retry only when `reason?.isPermanent` is `false`. |
| `OwnershipUnverified` | The passkey could not prove that it is a signer of the wallet. | Connect with another passkey of the wallet. |
| `IndexerBehind` | The indexer has not reached the wallet's creation yet. | Retry later. |

`CodeNotAccepted`, `ProvenanceUnverified`, and `OwnershipUnverified` end any connection to that wallet and delete its session. A failed RPC request throws `SmartAccountTransactionException.SubmissionFailed`, and a failed indexer request `SmartAccountIndexerException`; both keep the session for a retry.

## Finish an interrupted deployment

A wallet whose deployment failed, or one created with `autoSubmit: false`, keeps its passkey record on the device. `createWallet(autoSubmit: false)` returns the signed deployment without submitting it: `relayerPayload` for a relayer, or `signedTransactionXdr` for your own deployer. To find a credential ID after a creation that threw, read `kit.credentialManager.getPendingCredentials()`.

- If the wallet is not on chain, deploy it with `deployPendingCredential(credentialId:)`. It connects the kit once the network confirms the deployment.
- If the wallet is on chain, because you submitted the deployment yourself or a failed call had already sent it, connect with `connectWallet(options: OZConnectWalletOptions(credentialId:))`.

When you do not know, connect first: the connect throws `NotFound` when the wallet is not on chain.

```swift
let result = try await kit.walletOperations.deployPendingCredential(credentialId: credentialId)
print("Deployed \(result.contractId), transaction \(result.transactionHash ?? "")")
```

## Signers

A signer is a key that can approve transactions for the wallet: a passkey, a Stellar account (a *delegated* signer), or an Ed25519 key. Signers belong to context rules. A new wallet has one rule, the Default rule with ID 0, and the creating passkey is its only signer.

A rule without policies needs a signature from every one of its signers. After you add a second signer to rule 0, every transaction that rule 0 authorizes needs both, unless you first give the rule a threshold policy, as [Let any one signer approve](#let-any-one-signer-approve) shows.

The methods of the signer, policy, and context rule managers take `selectedSigners`, the signers that sign the transaction:

- An empty list, the default, signs with the connected passkey alone.
- A non-empty list signs with exactly the listed signers. List the connected passkey too if it must sign.

`transfer` and `contractCall` sign with the connected passkey alone. For a call that several signers sign, `kit.multiSignerManager` offers `multiSignerTransfer`, `multiSignerContractCall`, and `multiSignerExecuteAndSubmit`, which take `selectedSigners`; the [API reference](api-reference.md#multi-signer-operations) lists them. The kit picks the context rule from the signers that sign. When it cannot choose one rule, the call throws `SmartAccountValidationException.InvalidInput`; name the rules through `resolveContextRuleIds`, as [Context rules](onboarding.md#context-rules) describes.

`OZSelectedSigner.passkey` needs the signer's key data. This helper builds it from a passkey record on this device:

```swift
func selectedPasskey(_ kit: OZSmartAccountKit, credentialId: String) async throws -> OZSelectedSigner {
    guard let record = try await kit.credentialManager.getCredential(credentialId: credentialId) else {
        throw SmartAccountCredentialException.notFound(credentialId: credentialId)
    }
    let idBytes = try Data(base64URLEncoded: record.credentialId)
    return .passkey(
        credentialId: record.credentialId,
        credentialIdBytes: idBytes,
        keyData: record.publicKey + idBytes,
        transports: record.transports
    )
}
```

A delegated signer signs as `.wallet(accountId:)` and an Ed25519 signer as `.ed25519(verifierAddress:publicKey:)`. Register their keys before the call, at runtime with `kit.externalSigners.addFromSecret(secretKey:)` or `addEd25519FromRawKey(secretKeyBytes:verifierAddress:)`, or with the `externalWallet` and `externalEd25519Adapter` adapters in the configuration.

### Add a signer

Adding a signer changes the wallet, so a rule of the wallet must authorize the change. On a new wallet, rule 0 authorizes it with the connected passkey alone:

```swift
// Adds a Stellar account the user controls as a delegated signer of rule 0.
let delegatedAccount = "<G... address>"
_ = try await kit.signerManager.addDelegated(contextRuleId: 0, address: delegatedAccount)
```

Rule 0 now holds two signers and no policy, so every later transaction through rule 0 needs both. This call adds a passkey and passes both signers:

```swift
// delegatedSecret: the S... secret key of delegatedAccount.
_ = try await kit.externalSigners.addFromSecret(secretKey: delegatedSecret)
let bothSigners: [OZSelectedSigner] = [
    try await selectedPasskey(kit, credentialId: kit.credentialId!),
    .wallet(accountId: delegatedAccount)
]
// Shows the registration prompt for the new passkey, then the signing prompt.
let added = try await kit.signerManager.addNewPasskeySigner(
    contextRuleId: 0,
    userName: "Alice, security key",
    selectedSigners: bothSigners
)
print("Added: \(added.transactionResult.success)")
```

`addEd25519(contextRuleId:verifierAddress:publicKey:)` adds an Ed25519 key, and `removeSigner(contextRuleId:signerId:)` or `removeSignerBySigner(contextRuleId:signer:)` removes a signer. A rule holds at most 15 signers.

A passkey added on another device connects on this device after `signerManager.confirmPasskeySigner(credentialId:)`, called while the kit is connected with a passkey this device approved.

### Let any one signer approve

To let either of two passkeys approve alone, give rule 0 a simple threshold policy of 1 while it still has one signer, then add the second passkey:

```swift
_ = try await kit.policyManager.addSimpleThreshold(
    contextRuleId: 0,
    policyAddress: "CAZ2WFUDXGX265LOEARFEOYYUL6F4BYWXZLGUAWZNJY3MRFPNLSZVS4S",
    threshold: 1
)
_ = try await kit.signerManager.addNewPasskeySigner(contextRuleId: 0, userName: "Alice, security key")
```

## Backup and recovery

A user who loses the passkey of a wallet without another signer loses the wallet. Give the wallet a backup signer right after you create it.

### Add a backup rule

A backup on rule 0 would make rule 0 need both the passkey and the backup. Put the backup in a rule of its own instead: a second Default rule that holds only the backup signer. The backup then approves any call alone, so protect its key as well as the passkey.

```swift
let backupAccount = "<G... address of a Stellar account the user controls>"
let backupRule = try await kit.contextRuleManager.addContextRule(
    contextType: .defaultRule,
    name: "backup",
    signers: [try OZDelegatedSigner(address: backupAccount)]
)
print("Backup rule added: \(backupRule.success)")
```

Recovery needs the wallet's contract address. Keep it outside the device, for example next to the backup key.

### Recover a wallet

On a new device without the old passkey, the backup signer adds a new passkey and removes the old one:

```swift
// The backup account's key, entered by the user or held by an externalWallet adapter.
_ = try await kit.externalSigners.addFromSecret(secretKey: backupSecret)
let backup = OZSelectedSigner.wallet(accountId: backupAccount)

// 1. Register a new passkey on this device with your AppleWebAuthnProvider.
func randomBytes(_ count: Int) -> Data {
    var bytes = [UInt8](repeating: 0, count: count)
    _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
    return Data(bytes)
}
let registration = try await provider.register(
    challenge: randomBytes(32),
    userId: randomBytes(32),
    userName: "Alice, recovered"
)

// 2. Connect by address. Check that knownContractId is the user's wallet first:
//    the backup adds the new passkey to whatever wallet you name.
_ = try await kit.walletOperations.connectToContract(contractId: knownContractId)

// 3. Add the new passkey to rule 0; the backup rule authorizes.
let added = try await kit.signerManager.addPasskey(
    contextRuleId: 0,
    publicKey: registration.publicKey,
    credentialId: registration.credentialId,
    selectedSigners: [backup]
)
guard added.success else {
    throw SmartAccountTransactionException.submissionFailed(reason: added.error ?? "add_signer failed")
}

// 4. Remove every other passkey from rule 0.
let rules = try await kit.contextRuleManager.listContextRules()
guard let rule0 = rules.first(where: { $0.id == 0 }) else {
    throw SmartAccountValidationException.invalidInput(field: "contextRuleId", reason: "rule 0 not found")
}
for (signer, signerId) in zip(rule0.signers, rule0.signerIds) {
    if let id = OZSmartAccountBuilders.getCredentialIdFromSigner(signer: signer), id != registration.credentialId {
        _ = try await kit.signerManager.removeSigner(contextRuleId: 0, signerId: signerId, selectedSigners: [backup])
    }
}
```

The recovered wallet stays on the address connection. A passkey connect needs this device's approval of the wallet, and only a connection with an approved passkey can approve the new one. At each launch, connect with `connectToContract(contractId:)`. Pass the new passkey in `selectedSigners` as an `OZSelectedSigner.passkey` whose key data is the public key followed by the credential ID, as in the `selectedPasskey` helper in [Signers](#signers). Keep both values from `registration` in your app's storage; its `credentialId` is `Data`, and the `credentialId` string of `.passkey` is its `base64URLEncodedString()`. [Connect by contract address](trust-and-deployment.md#connect-by-contract-address) describes what this connection does not check.

### Replace a passkey

To move a connected wallet to a new passkey, add the new one first, then remove the old one. With both passkeys on rule 0, rule 0 needs both signatures, so the backup authorizes the removal:

```swift
// backup: the backup signer from Recover a wallet, its key registered.
guard let oldId = kit.credentialId,
      let old = try await kit.credentialManager.getCredential(credentialId: oldId) else {
    throw SmartAccountWalletException.notConnected(details: "no connected passkey")
}
let oldSigner = try OZExternalSigner.webAuthn(
    verifierAddress: kit.config.webauthnVerifierAddress,
    publicKey: old.publicKey,
    credentialId: try Data(base64URLEncoded: old.credentialId)
)

let added = try await kit.signerManager.addNewPasskeySigner(contextRuleId: 0, userName: "Alice, new device")
guard added.transactionResult.success else {
    throw SmartAccountTransactionException.submissionFailed(reason: added.transactionResult.error ?? "add_signer failed")
}
// Connect with the new passkey so the kit stays connected after the removal.
_ = try await kit.walletOperations.connectWallet(options: OZConnectWalletOptions(credentialId: added.credentialId))
_ = try await kit.signerManager.removeSignerBySigner(contextRuleId: 0, signer: oldSigner, selectedSigners: [backup])
```

Another device connects with the new passkey after `confirmPasskeySigner(credentialId:)`, called on a connection with a passkey that device approved and that is still a signer of the wallet. A device without such a passkey reaches the wallet through `connectToContract(contractId:)`.

## Policies

A policy is a contract that adds a condition to a context rule, such as a spending limit or a signature threshold. A rule holds at most 5 policies.

### Limit spending of a token

The spending limit policy caps the amount a rule may transfer of one token within a rolling window of ledgers. It works only on a rule for that token contract, a `callContract` rule, and it allows only `transfer` calls through that rule. A rule with this policy needs a signature from at least one of its signers.

This example gives the user a daily allowance key: a Stellar account that may send up to 100 XLM per day and nothing else. The passkey stays unrestricted on rule 0.

```swift
let allowanceAccount = "<G... address of the allowance key>"
let limit = try OZPolicyInstallParams.spendingLimit(
    spendingLimit: "1000000000",  // 100 XLM in stroops (7 decimals)
    periodLedgers: 17_280         // about one day at five seconds per ledger
).toScVal()

_ = try await kit.contextRuleManager.addContextRule(
    contextType: .callContract(contractAddress: xlm),
    name: "daily-allowance",
    signers: [try OZDelegatedSigner(address: allowanceAccount)],
    policies: ["CC3CEYQAP6NPNFIYSWL5MVZRCPJZGWX4XO7WDEJOUVGO2FZX5OONYPA5": limit]
)

// Later: the allowance key spends without the passkey.
_ = try await kit.externalSigners.addFromSecret(secretKey: allowanceSecret)
_ = try await kit.multiSignerManager.multiSignerTransfer(
    tokenContract: xlm,
    recipient: "<G... address>",
    amount: "25",
    selectedSigners: [.wallet(accountId: allowanceAccount)]
)
```

`policyManager.addSpendingLimit(contextRuleId:policyAddress:spendingLimit:periodLedgers:)` adds the same policy to an existing `callContract` rule and takes the limit as a decimal amount.

### Policy scope

A policy restricts only the transactions its own rule authorizes. A signer that also belongs to an unrestricted rule, such as rule 0, can authorize the same transfer through that rule without the limit. To make a limit binding, give the limited signer no other rule, as the allowance key in the example has none. [Context rules](onboarding.md#context-rules) explains why any matching rule can authorize a call.

### Other policies

- `addSimpleThreshold(contextRuleId:policyAddress:threshold:)` requires any `threshold` of the rule's signers.
- `addWeightedThreshold(contextRuleId:policyAddress:signerWeights:threshold:)` gives each signer a weight and requires the weights of the signing signers to reach `threshold`.
- `addPolicy(contextRuleId:policyAddress:installParams:)` installs any policy contract with the install parameters it defines.

## Handle errors

The kit throws subclasses of `SmartAccountException`, grouped by area. A task that your app cancels ends with Swift's `CancellationError`.

```swift
do {
    _ = try await kit.walletOperations.createWallet(userName: "Alice", autoSubmit: true)
} catch is WebAuthnException.Cancelled {
    print("The user closed the passkey prompt")
} catch is CancellationError {
    print("The app canceled the task")
} catch let error as WebAuthnException.NotSupported {
    print("Passkeys are not available: \(error.message)")
} catch let error as SmartAccountTransactionException.SimulationFailed {
    print("The contract rejected the transaction: \(error.message)")
} catch let error as SmartAccountTransactionException.SubmissionFailed {
    print("Submission failed: \(error.message)")
} catch let error as SmartAccountException {
    print("Error \(error.code.rawValue): \(error.message)")
}
```

[Errors](api-reference.md#errors) lists every type and code, and the contract error codes that a `SimulationFailed` reports.

## Configuration reference

`OZSmartAccountConfig` validates its values and throws `SmartAccountConfigurationException` for an invalid one.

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
| `signatureExpirationLedgers` | 720 (about 1 hour) | How many ledgers a signature stays valid. At least 1; the network's `maxEntryTTL` limits it at submission. |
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

For a configuration with many optional fields, the builder reads better:

```swift
let config = try OZSmartAccountConfig.builder(
    rpcUrl: "https://soroban-testnet.stellar.org",
    networkPassphrase: Network.testnet.passphrase,
    accountWasmHash: "c514d35ea67eaea9bfc1fb3327854c0c06111bc1ddebd4fe217c504c1004b9e1",
    webauthnVerifierAddress: "CB26VN37RCVNTHJZDEPK6IRO2MMTS3Z2IEO5JD5BINY2OOJ5KKJG7NKY"
)
    .relayerUrl("<relayer URL from Testnet values>")
    .webauthnProvider(provider)
    .storage(OZKeychainStorageAdapter())
    .sessionExpiryMs(86_400_000)  // 1 day
    .build()
```

## Support another smart-account contract

The smart-account code has two layers, both in the `stellarsdk` module, so `import stellarsdk` covers both. `core` holds what any smart-account contract can use. `oz` implements the OpenZeppelin smart account on it: `OZSmartAccountKit` and the `OZ` types are built for the OpenZeppelin contracts. To support another contract, build your implementation on `core`.

`core` holds:

- The passkey prompt: the `WebAuthnProvider` protocol with its result types, `AppleWebAuthnProvider`, and `WebAuthnAllowCredential`.
- `SmartAccountUtils`: public key extraction, signature normalization, the salt from the credential ID, and the wallet address derivation.
- The error catalog: `SmartAccountException` with its group and concrete classes, and `SmartAccountErrorCode`. `SmartAccountWalletException.ProvenanceUnverified` and `SmartAccountWalletProvenanceReason` serve the creation check of the OpenZeppelin kit and are `oz` types; their code `walletProvenanceUnverified` stays in the catalog.
- `SmartAccountConstants`.

To report an error, throw a concrete class of `core`, such as `SmartAccountValidationException.InvalidInput`, or an `Error` type of your own. The concrete classes have public initializers; `SmartAccountException` and its group classes, such as `SmartAccountWalletException`, have none. `SmartAccountException.wrapError` wraps any other error, with the error as `cause`.

## More documentation

| Page | Read it to |
|---|---|
| [Onboarding guide](onboarding.md) | Understand smart accounts, passkeys, signers, context rules, and policies |
| [WebAuthn on iOS and macOS](webauthn-apple.md) | Set up the associated domain, the provider, and storage |
| [Trust and deployment](trust-and-deployment.md) | Ship to production: device approval, accepted code, deployers, relayers |
| [API reference](api-reference.md) | Look up a type or method |
