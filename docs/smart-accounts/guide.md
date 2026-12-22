# Build a wallet with the Smart Account Kit

This guide shows the tasks of a wallet app in the order in which an app grows. The [onboarding guide](onboarding.md) explains the terms, and the [API reference](api-reference.md) documents every call.

The examples are `async` code and need `import stellarsdk`.

## Set up the kit

Your app works with one object, the kit. You supply the platform parts below it (passkey provider, storage, and optionally an adapter for external wallets), and the kit talks to the Soroban RPC, the relayer, and the indexer:

```text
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
|  +---------------------------+                                        |
|  | externalSigners           |                                        |
|  | (OZExternalSignerManager) |                                        |
|  +---------------------------+                                        |
+-----------------------------------------------------------------------+
        |                    |                      |
        v                    v                      v
+------------------+  +------------------+  +-------------------------+
| WebAuthnProvider |  | OZStorageAdapter |  | OZExternalWalletAdapter |
| (platform impl)  |  | (platform impl)  |  | (optional)              |
+------------------+  +------------------+  +-------------------------+

        OZSmartAccountKit also uses:

+----------------+  +------------------+  +---------------------+
| SorobanServer  |  | OZRelayerClient  |  | OZIndexerClient     |
| (Soroban RPC)  |  | (fee sponsoring) |  | (creation lookup)   |
+----------------+  +------------------+  +---------------------+
```

`OZSmartAccountKit` is the single entry point. It holds the configuration and the connection state (`isConnected`, `isHeadless`, `credentialId`, `contractId`) and exposes all operations through its managers.

`WebAuthnProvider` is the protocol behind the passkey prompt: it shows the system prompt and returns the passkey's data. Use `AppleWebAuthnProvider`, or implement the protocol yourself.

`OZStorageAdapter` persists the passkey records and the session. The SDK brings `OZKeychainStorageAdapter` for production, `OZUserDefaultsStorageAdapter` for development, and `OZInMemoryStorageAdapter` for tests; [Choose storage](webauthn-apple.md#choose-storage) compares them.

`kit.externalSigners` is the one place for signers that are not passkeys. Set an adapter for external wallets, such as Freighter or WalletConnect, or for Ed25519 signers, such as a hardware key or a signing service, in the configuration, or register keys at runtime. The [demo app](https://github.com/Soneso/ios-oz-smartaccount-demo) has examples.

The kit exposes its operations through these properties:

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

[WebAuthn on iOS and macOS](webauthn-apple.md) sets up the provider and ends with this kit for testnet:

```swift
import stellarsdk

let provider = try AppleWebAuthnProvider(rpId: "wallet.example.com", rpName: "Example Wallet")

let config = try OZSmartAccountConfig(
    rpcUrl: "https://soroban-testnet.stellar.org",
    networkPassphrase: Network.testnet.passphrase,
    accountWasmHash: "c514d35ea67eaea9bfc1fb3327854c0c06111bc1ddebd4fe217c504c1004b9e1",
    webauthnVerifierAddress: "CB26VN37RCVNTHJZDEPK6IRO2MMTS3Z2IEO5JD5BINY2OOJ5KKJG7NKY",
    relayerUrl: "https://smart-account-relayer-proxy-next.soneso.workers.dev",
    webauthnProvider: provider,
    storage: OZKeychainStorageAdapter()
)
let kit = OZSmartAccountKit.create(config: config)
```

The first four arguments are required: `rpcUrl` and `networkPassphrase` name the network, `accountWasmHash` the account build that new wallets run, and `webauthnVerifierAddress` the contract that verifies passkey signatures. `relayerUrl` names the server that submits the wallet's transactions and pays their fees; with the default deployer, the kit submits only through it. The URL above is our testnet proxy in front of OpenZeppelin's relayer. [Network values](api-reference.md#network-values) lists the testnet and mainnet values, and [OZSmartAccountConfig](api-reference.md#ozsmartaccountconfig) every field with its default.

`kit.disconnect()` ends the connection and deletes the saved session; the passkey records stay for the next connect. `kit.close()` releases the kit's HTTP clients and event listeners when your app no longer needs the kit.

## Create a wallet and send a transfer

This example creates a wallet on testnet, funds it, and sends 10 XLM:

```swift
let xlm = "CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC"  // native XLM token contract on testnet

func createAndSend(_ kit: OZSmartAccountKit, recipient: String) async throws {
    // Shows the passkey prompt, deploys the wallet, connects the kit to it,
    // and funds it with testnet XLM from Friendbot.
    let wallet = try await kit.walletOperations.createWallet(
        userName: "Alice",
        autoSubmit: true,
        autoFund: true,
        nativeTokenContract: xlm
    )
    print("Wallet \(wallet.contractId), funded: \(wallet.fundResult?.success == true)")

    // The transfer needs the funds from Friendbot.
    guard wallet.fundResult?.success == true else { return }

    // Shows the passkey prompt to sign the transfer.
    // recipient: an existing testnet account (G...) or a contract (C...).
    let result = try await kit.transactionOperations.transfer(
        tokenContract: xlm,
        recipient: recipient,
        amount: "10"
    )
    if result.success {
        print("Transfer succeeded: \(result.hash ?? "")")
    } else {
        print("Transfer failed: \(result.error ?? "unknown error")")
    }
}
```

`createWallet` registers a passkey, derives the wallet's address from the passkey, and deploys the wallet contract with the passkey as its only signer. With `autoSubmit: true`, it submits the deployment, waits until the network confirms it, connects the kit to the wallet, and saves a session. `autoFund` works only on testnet and sends the XLM through `nativeTokenContract`; a failed funding shows in `fundResult` and leaves the wallet in place, and `kit.transactionOperations.fundWallet(nativeTokenContract:)` funds it later.

`transfer` sends to any account or contract except the wallet itself, converts the decimal amount with the token's decimals, and returns the outcome in `OZTransactionResult`. [contractCall](api-reference.md#contractcall) calls a function of any other contract the same way. [The lifecycle chapter](onboarding.md#5-end-to-end-lifecycle) of the onboarding guide shows what happens behind these two calls.

## Handle errors

A call of the kit ends in one of three ways:

- It throws a subclass of `SmartAccountException` when the kit could not carry it out.
- It throws Swift's `CancellationError` when your app cancels the task.
- It returns a result with `success == false` and the reason in `error` when the network refused the transaction of a call that returns an `OZTransactionResult`, such as a transfer or a manager call. Check the result before a step that depends on it. A refused wallet deployment throws.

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

[Errors](api-reference.md#errors) lists every type and code, and the contract error codes that a `SimulationFailed` reports. A passkey error right after the setup usually comes from the domain association; see [Troubleshooting](webauthn-apple.md#troubleshooting).

## Reconnect at app start

At app launch, restore the saved session without a prompt. If none restores, show a **Connect** button that prompts for the passkey:

```swift
// At launch: no passkey prompt. Returns .connected or nil.
func restore(_ kit: OZSmartAccountKit) async throws -> Bool {
    if case let .connected(_, contractId, _)? = try await kit.walletOperations.connectWallet() {
        print("Reconnected to \(contractId)")
        return true
    }
    return false
}

// When the user taps Connect: restores a saved session, or prompts for the passkey.
func connect(_ kit: OZSmartAccountKit) async throws {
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
}
```

`connectWallet` returns an [OZConnectWalletResult](api-reference.md#ozconnectwalletresult), or `nil` when it did not connect. `.connected` carries the passkey's credential ID, the wallet's address, and `restoredFromSession`, which is `true` when the saved session restored the connection.

A session lasts 7 days (`sessionExpiryMs`), counted from the connect or restore that saved it. A failed RPC or indexer request during a connect throws and keeps the session, so the app can try again.

The restore without a prompt works only for a wallet this device has approved. When the saved session belongs to a wallet without an approval on this device, `connectWallet()` keeps the session and returns `nil`, and the app shows the Connect button. [Device approval](#device-approval) explains when a device approves a wallet, and [When a connect fails](#when-a-connect-fails) lists the errors of a connect.

With `OZConnectWalletOptions(fresh: true)`, the connect always prompts, for example before a sensitive operation. [connectWallet](api-reference.md#connectwallet) lists every option.

## Add signers

A wallet starts with one signer, the passkey that created it, on context rule 0 (the Default rule, which matches every operation). With that passkey alone, the wallet is lost when the passkey is lost. A rule without policies needs a signature from every one of its signers, so a second passkey that can sign on its own needs a threshold of 1 on the rule. The threshold is a [policy](onboarding.md#policies), a contract that adds a condition to a rule. Install the threshold first, then add the passkey. The connected passkey authorizes both steps:

```swift
let thresholdPolicy = "CAZ2WFUDXGX265LOEARFEOYYUL6F4BYWXZLGUAWZNJY3MRFPNLSZVS4S"  // simple threshold policy on testnet

func addSecondPasskey(_ kit: OZSmartAccountKit) async throws -> String {
    // 1. One signer of rule 0 is enough from now on.
    let policy = try await kit.policyManager.addSimpleThreshold(
        contextRuleId: 0,
        policyAddress: thresholdPolicy,
        threshold: 1
    )
    guard policy.success else {
        throw SmartAccountTransactionException.submissionFailed(reason: policy.error ?? "add_policy failed")
    }

    // 2. Create the second passkey (one prompt) and add it to rule 0 (one prompt
    //    of the connected passkey).
    let added = try await kit.signerManager.addNewPasskeySigner(contextRuleId: 0, userName: "Alice, security key")
    guard added.transactionResult.success else {
        throw SmartAccountTransactionException.submissionFailed(
            reason: added.transactionResult.error ?? "add_signer failed"
        )
    }
    return added.credentialId
}
```

From now on, each of the two passkeys signs alone. On this device, the new passkey connects with the credential ID the function returns, through `connectWallet(options: OZConnectWalletOptions(credentialId:))`. On another device, it needs one more step, which [Connect an added passkey on another device](#connect-an-added-passkey-on-another-device) shows.

Keep this order: once a rule 0 without policies holds a second signer, every transaction through rule 0 needs both signers, also the one that installs the threshold. [Sign with several signers](#sign-with-several-signers) shows such a call.

A passkey is one kind of signer. `signerManager.addDelegated(contextRuleId:address:)` adds a Stellar account (a *delegated* signer), and `addEd25519(contextRuleId:verifierAddress:publicKey:)` an Ed25519 key; `removeSigner(contextRuleId:signerId:)` and `removeSignerBySigner(contextRuleId:signer:)` remove a signer. A rule holds at most 15 signers. To give a signer less than the whole wallet, put it on a rule of its own, as [Limit what a signer can do](#limit-what-a-signer-can-do) shows.

## Connect on another device

### Device approval

A passkey connect checks that the wallet was created the way your configuration accepts and that the passkey controls it. The wallet must run code you accept. Its creation transaction must come from an accepted deployer with this passkey as its only signer. The passkey must sign a fresh challenge that the WebAuthn verifier contract accepts. These checks need network reads and a passkey prompt.

When the checks pass, the kit stores an *approval* in the passkey's record in the storage adapter. It also stores one when this device creates the wallet, once the network confirms the creation, and when this device adds the passkey to the wallet. An approval covers one passkey and one wallet on this device.

With an approval, a connect skips the creation check and the prompt:

- `connectWallet()` restores a saved session silently, without a passkey prompt.
- `connectWallet(options: OZConnectWalletOptions(credentialId:))` connects without a prompt, unless you set `fresh: true`.

Every connect, with or without an approval, still reads the wallet's code and the passkey's context rule from the network.

The kit trusts the approvals it reads, so keep the records in storage that only your app can write, such as `OZKeychainStorageAdapter`.

### Which passkey connects where

| Situation on this device | What a passkey connect does |
|---|---|
| The device created the wallet. | Restores the session silently. |
| The passkey that created the wallet arrived through iCloud Keychain, or the app's storage was cleared. | Prompts, verifies the wallet's creation, and stores an approval. |
| The passkey was added to the wallet on this device. | Connects with its credential ID, without a prompt. |
| The passkey was added to the wallet on another device. | Throws `SmartAccountWalletException.NotFound`, or `ProvenanceUnverified` when the connect names the wallet's `contractId`. See [Connect an added passkey on another device](#connect-an-added-passkey-on-another-device). |
| Neither the passkey that created the wallet nor a passkey this device approved is available. | Only `connectToContract` reaches the wallet; see [Connect by address without a passkey](#connect-by-address-without-a-passkey). |

When the app's storage is cleared, an added passkey loses its record. It connects again after `confirmPasskeySigner` from a connection with a passkey this device approved.

The creation check needs the transaction that created the wallet:

- It takes the transaction's hash from the passkey's record, or from the indexer when the record holds no hash that leads to the creation. Testnet and mainnet have a default indexer; on another network, set `indexerUrl`.
- It reads the transaction from the RPC, and from Horizon when the transaction is older than the RPC's history. `horizonUrl` defaults to SDF Horizon on testnet and mainnet, which keeps about one year of history; set `.custom(url)` with a full-history server for older wallets or for another network, or `.disabled` to read from the RPC only.

### Connect an added passkey on another device

Only the passkey that created a wallet leads to the wallet's address. On a device other than the one that added it, a passkey added later connects only after `signerManager.confirmPasskeySigner(credentialId:)`, called while the kit is connected with a passkey this device approved. The device therefore needs another passkey of the wallet, such as the one that created it; with the added passkey alone, it cannot connect by passkey.

```swift
// On the other device. The first connect restores a saved session, or the user picks
// a passkey this device can approve, such as the one that created the wallet.
// Then the added passkey prompts.
func connectAdded(_ kit: OZSmartAccountKit, addedCredentialId: String) async throws {
    guard case let .connected(_, contractId, _)? = try await kit.walletOperations.connectWallet(
        options: OZConnectWalletOptions(prompt: true)
    ) else {
        // Several wallets: let the user pick, as in "Reconnect at app start".
        return
    }
    _ = try await kit.signerManager.confirmPasskeySigner(credentialId: addedCredentialId)
    _ = try await kit.walletOperations.connectWallet(
        options: OZConnectWalletOptions(credentialId: addedCredentialId, contractId: contractId)
    )
}
```

The user sees several passkey prompts, so tell them which passkey to pick in each: first one this device approved, then the added one. Take `addedCredentialId` from your own records, such as your backend, or let the user pick the added passkey with `walletOperations.authenticatePasskey()`, whose result holds its ID.

### Connect by address without a passkey

`walletOperations.connectToContract(contractId:)` connects the kit to a wallet by its address, without a passkey. Backends and agents that sign with their own keys use it. It checks only that the contract exists and runs accepted code. It does not check the wallet's creation or who controls it, so do not show such a wallet as a verified deposit address.

After `connectToContract`, every call names its signers in `selectedSigners`, and a transfer or a contract call goes through `kit.multiSignerManager`, also with one signer. The connection removes a saved session and saves none, and `addNewPasskeySigner` and `confirmPasskeySigner` refuse it.

### When a connect fails

A connect throws these `SmartAccountWalletException` errors for the wallet. The silent restore at launch returns `nil` instead and deletes the session; for `IndexerBehind`, it throws and keeps the session:

| Error | Meaning | What to do |
|---|---|---|
| `NotFound` | No wallet was found for the passkey. | Offer to create a wallet. A passkey added on another device needs `confirmPasskeySigner` first. A wallet of a former deployer needs that deployer in `acceptedDeployers`. |
| `CodeNotAccepted` | The wallet runs code your configuration does not accept. | Do not retry; show that the wallet runs unknown code. See [Accepted account code](trust-and-deployment.md#accepted-account-code). |
| `ProvenanceUnverified` | The wallet's creation could not be verified; `reason` says why. | Depends on the `reason`; [SmartAccountWalletProvenanceReason](api-reference.md#smartaccountwalletprovenancereason) lists each with what to do. |
| `OwnershipUnverified` | The passkey could not prove that it is a signer of the wallet. | Connect with another passkey of the wallet, or confirm this one with `confirmPasskeySigner`. |
| `IndexerBehind` | The indexer has not reached the wallet's creation yet. | Retry later. |

`CodeNotAccepted`, `ProvenanceUnverified`, and `OwnershipUnverified` end any connection to that wallet and delete its session. Log the `reason` of `ProvenanceUnverified`: most causes lie in your configuration or in a server, and the user cannot remove them.

## Limit what a signer can do

A policy is a contract that adds a condition to a context rule, such as a spending limit or a signature threshold. A rule holds at most 5 policies.

The spending limit policy caps the amount a rule may transfer of one token within a rolling window of ledgers. It works only on a rule for that token contract, a `callContract` rule, and it allows only `transfer` calls through that rule. A rule with this policy needs a signature from at least one of its signers.

This example gives the user a daily allowance key: a Stellar account that may send up to 100 XLM per day and nothing else. The passkey stays unrestricted on rule 0.

```swift
let spendingLimitPolicy = "CC3CEYQAP6NPNFIYSWL5MVZRCPJZGWX4XO7WDEJOUVGO2FZX5OONYPA5"  // on testnet

// allowanceAccount: the G... address of the allowance key.
func addDailyAllowance(_ kit: OZSmartAccountKit, allowanceAccount: String) async throws {
    let limit = try OZPolicyInstallParams.spendingLimit(
        spendingLimit: "1000000000",  // 100 XLM in stroops (7 decimals)
        periodLedgers: 17_280         // about one day at five seconds per ledger
    ).toScVal()

    let rule = try await kit.contextRuleManager.addContextRule(
        contextType: .callContract(contractAddress: xlm),
        name: "daily-allowance",
        signers: [try OZDelegatedSigner(address: allowanceAccount)],
        policies: [spendingLimitPolicy: limit]
    )
    print("Allowance rule added: \(rule.success)")
}

// Later: the allowance key spends without the passkey.
// allowanceSecret: the S... secret key of allowanceAccount.
func spendAllowance(
    _ kit: OZSmartAccountKit, allowanceAccount: String, allowanceSecret: String, recipient: String
) async throws -> OZTransactionResult {
    _ = try await kit.externalSigners.addFromSecret(secretKey: allowanceSecret)
    return try await kit.multiSignerManager.multiSignerTransfer(
        tokenContract: xlm,
        recipient: recipient,
        amount: "25",
        selectedSigners: [.wallet(accountId: allowanceAccount)]
    )
}
```

`policyManager.addSpendingLimit(contextRuleId:policyAddress:spendingLimit:periodLedgers:)` adds the same policy to an existing `callContract` rule and takes the limit as a decimal amount; pass `decimals` for a token that does not use 7.

A policy restricts only the transactions its own rule authorizes. A signer that also belongs to an unrestricted rule, such as rule 0, can authorize the same transfer through that rule without the limit. To make a limit binding, give the limited signer no other rule, as the allowance key in the example has none. [Context rules](onboarding.md#context-rules) explains why any matching rule can authorize a call.

The other policies:

- `addSimpleThreshold(contextRuleId:policyAddress:threshold:)` requires any `threshold` of the rule's signers.
- `addWeightedThreshold(contextRuleId:policyAddress:signerWeights:threshold:)` gives each signer a weight and requires the weights of the signing signers to reach `threshold`.
- `addPolicy(contextRuleId:policyAddress:installParams:)` installs any policy contract with the install parameters it defines.

## Sign with several signers

`transfer` and `contractCall` sign with the connected passkey alone. A call that another signer signs, or several signers together, names them in `selectedSigners`:

- The methods of the signer, policy, and context rule managers take `selectedSigners`. An empty list, the default, signs with the connected passkey alone. A non-empty list signs with exactly the listed signers; list the connected passkey too if it must sign.
- For transfers and contract calls, `kit.multiSignerManager` offers `multiSignerTransfer`, `multiSignerContractCall`, and `multiSignerExecuteAndSubmit`, which take `selectedSigners`; the [API reference](api-reference.md#multi-signer-operations) lists them.

The kit picks the context rule from the signers that sign. When it cannot choose one rule, the call throws `SmartAccountValidationException.InvalidInput`; name the rules through `resolveContextRuleIds`, as [Context rule resolution](api-reference.md#context-rule-resolution) describes.

A delegated signer signs as `.wallet(accountId:)` and an Ed25519 signer as `.ed25519(verifierAddress:publicKey:)`. Register their keys before the call, at runtime with `kit.externalSigners.addFromSecret(secretKey:)` or `addEd25519FromRawKey(secretKeyBytes:verifierAddress:)`, or with the `externalWallet` and `externalEd25519Adapter` adapters in the configuration.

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

This example sends a transfer from a wallet whose rule 0 holds the connected passkey and a delegated account and has no policy, so both must sign:

```swift
// delegatedAccount: the G... address of the delegated signer on rule 0.
// delegatedSecret: its S... secret key.
func sendWithBoth(
    _ kit: OZSmartAccountKit, delegatedAccount: String, delegatedSecret: String, recipient: String
) async throws -> OZTransactionResult {
    _ = try await kit.externalSigners.addFromSecret(secretKey: delegatedSecret)
    let bothSigners: [OZSelectedSigner] = [
        try await selectedPasskey(kit, credentialId: kit.credentialId!),
        .wallet(accountId: delegatedAccount)
    ]
    // Shows one passkey prompt; the delegated account signs with its registered key.
    return try await kit.multiSignerManager.multiSignerTransfer(
        tokenContract: xlm,
        recipient: recipient,
        amount: "10",
        selectedSigners: bothSigners
    )
}
```

## Deploy a wallet later

`createWallet(autoSubmit: false)` registers the passkey and returns the signed deployment without submitting it: `relayerPayload` for a relayer, or `signedTransactionXdr` for your own deployer. A wallet created this way, and one whose deployment failed, keeps its passkey record on the device. To find a credential ID after a creation that threw, read `kit.credentialManager.getPendingCredentials()`.

- If the wallet is not on chain, deploy it with `deployPendingCredential(credentialId:)`. It connects the kit once the network confirms the deployment. If you passed `policies` to `createWallet`, pass the same map here.
- If the wallet is on chain, because you submitted the deployment yourself or a failed call had already sent it, connect with `connectWallet(options: OZConnectWalletOptions(credentialId:))`.

When you do not know whether the wallet is on chain, connect first: the connect throws `NotFound` when the wallet is not on chain.

```swift
func finishCreation(_ kit: OZSmartAccountKit) async throws {
    // The record of the creation that did not finish. With several records, let the user pick one.
    guard let pending = try await kit.credentialManager.getPendingCredentials().first else { return }
    do {
        // Connects when the wallet is on chain.
        _ = try await kit.walletOperations.connectWallet(
            options: OZConnectWalletOptions(credentialId: pending.credentialId)
        )
    } catch is SmartAccountWalletException.NotFound {
        // Not on chain: deploy it. The kit connects once the network confirms the deployment.
        let result = try await kit.walletOperations.deployPendingCredential(credentialId: pending.credentialId)
        print("Deployed \(result.contractId), transaction \(result.transactionHash ?? "")")
    }
}
```

## Go to mainnet

On mainnet, your app needs a submission route of its own, and we recommend a deployer of your own. [Before mainnet](trust-and-deployment.md) has the checklist and each of these settings.
