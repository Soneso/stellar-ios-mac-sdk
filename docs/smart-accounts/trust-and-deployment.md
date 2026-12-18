# Trust and deployment

This page is for shipping smart-account wallets to production. It explains what the kit checks before it connects to a wallet or signs for it, which values your configuration must list for those checks, and how deployments and transactions reach the network. The [SDK guide](README.md) covers the first integration; the [onboarding guide](onboarding.md) explains the concepts.

Before you ship, set these:

- Storage that only your app can write, such as `OZKeychainStorageAdapter`; see [Device approval](#device-approval).
- A deployer of your own, as `deployerKeypair` or `deployerSigner`; see [Deployers and policy sets](#deployers-and-policy-sets).
- A mainnet submission route; see [Submission routes](#submission-routes).
- The account builds you accept; see [Accepted account code](#accepted-account-code). When you later change the build, the deployer, or `defaultPolicies`, keep the former value in the matching list. Keep `webauthnVerifierAddress` unchanged: every passkey signer names its verifier, so wallets created with another verifier do not connect.
- On a network other than testnet and mainnet, `indexerUrl`, to verify a wallet that the device has not approved and holds no usable creation hash for; see [Device approval](#device-approval).

## Device approval

A passkey connect checks that the wallet was created the way your configuration accepts and that the passkey controls it. The wallet must run code you accept. Its creation transaction must come from an accepted deployer with this passkey as its only signer. The passkey must sign a fresh challenge that the WebAuthn verifier contract accepts. These checks need network reads and a passkey prompt.

When the checks pass, the kit stores an *approval* in the passkey's record in the storage adapter. It also stores one when this device creates the wallet, once the network confirms the creation, and when this device adds the passkey to the wallet. An approval covers one passkey and one wallet on this device.

With an approval, a connect skips the creation check and the prompt:

- `connectWallet()` restores a saved session silently, without a passkey prompt. Without an approval, it keeps the session and returns `nil`.
- `connectWallet(options: OZConnectWalletOptions(credentialId:))` connects without a prompt, unless you set `fresh: true`.

Every connect, with or without an approval, still reads the wallet's code and the passkey's context rule from the network.

The kit trusts the approvals it reads, so keep the records in storage that only your app can write, such as `OZKeychainStorageAdapter`.

| Situation on this device | What a passkey connect does |
|---|---|
| The device created the wallet. | Restores the session silently. |
| The passkey arrived through iCloud Keychain, or the app's storage was cleared. | Prompts, verifies the wallet's creation, and stores an approval. |
| The passkey was added to the wallet on another device. | Throws `SmartAccountWalletException.NotFound`, or `ProvenanceUnverified` when the connect names the wallet's `contractId`. Connect with a passkey this device approved, then call `signerManager.confirmPasskeySigner(credentialId:)` for the added passkey. |
| The wallet runs code that `acceptedWasmHashes` does not list. | Throws `SmartAccountWalletException.CodeNotAccepted`. See [Accepted account code](#accepted-account-code). |
| The wallet was created by a deployer that the configuration does not list. | Throws `NotFound`, or `OwnershipUnverified` when the passkey's record names the wallet. See [Deployers and policy sets](#deployers-and-policy-sets). |
| The wallet was created with a build that `acceptedBirthWasmHashes` does not list, or, without an approval, with a policy map the configuration does not list. | Throws `ProvenanceUnverified`. See [Deployers and policy sets](#deployers-and-policy-sets). |

The creation check reads the creation transaction's hash from the passkey's record, or from the indexer when the record holds no hash that leads to the creation. Testnet and mainnet have a default indexer; on another network without `indexerUrl`, a check that needs the indexer fails with `ProvenanceUnverified` and the reason `.creationHashUnknown`. When the indexer has not reached the wallet's creation yet, the connect throws `IndexerBehind`; retry later. The kit reads the transaction from the RPC, and from Horizon when the transaction is older than the RPC's history. `horizonUrl` defaults to SDF Horizon on testnet and mainnet; set `.custom(url)` for another network or `.disabled` to read from the RPC only. [Reconnect to a wallet](README.md#reconnect-to-a-wallet) lists the errors a connect throws.

## Accepted account code

A smart account is a contract, and the WASM hash of its instance names the code it runs. The kit signs with the digest scheme of that code and relies on its `__check_auth`, so your app pins the builds it knows. The kit refuses to connect to a wallet that runs other code, and it asks no signer to sign for one.

Two lists hold the accepted builds. Both default to `accountWasmHash` alone, the build that `createWallet` deploys, and both must contain it:

- `acceptedWasmHashes`: the builds a wallet may run now. Every connect and every signing operation of the wallet checks it.
- `acceptedBirthWasmHashes`: the builds a wallet may have been created with. A passkey connect checks the build stored with the passkey's record when this device approved the wallet or added the passkey, and otherwise the build in the creation transaction.

When you move new wallets to a new build, keep the old hash in both lists while older wallets still run it:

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

Every hash in `acceptedWasmHashes` needs a digest scheme, the digest its `__check_auth` checks. The kit knows three builds:

| Build | WASM hash | Digest scheme |
|---|---|---|
| stellar-contracts 1e513890 | `1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a` | `.legacyConcat` |
| stellar-accounts 0.7.3 | `203e2970d9fed24fb5fca2e0aeebb3c1e4648b76dd6601567178e6474c9fec6f` | `.legacyConcat` |
| stellar-accounts 0.8.0 | `c514d35ea67eaea9bfc1fb3327854c0c06111bc1ddebd4fe217c504c1004b9e1` | `.preimageV1` |

Map every other build in `authDigestSchemes`, as the example does for `86b49fe0...`; an entry there takes precedence over the table. With a wrong scheme, the contract rejects the authorization after every signer has signed, and nothing executes. The initializer throws `SmartAccountConfigurationException.InvalidConfig` for an empty list, an entry that is not 64 hexadecimal characters, a list without `accountWasmHash`, and an accepted hash without a digest scheme.

When the kit refuses a wallet, it throws `SmartAccountWalletException.CodeNotAccepted`; the silent restore returns `nil` instead. A retry gives the same result: tell the user that the wallet runs code your app does not know. If you upgraded your wallets on purpose, add the hash from `actualWasmHash` to `acceptedWasmHashes`.

```swift
import stellarsdk

do {
    _ = try await kit.walletOperations.connectWallet(
        options: OZConnectWalletOptions(prompt: true)
    )
} catch let error as SmartAccountWalletException.CodeNotAccepted {
    print("Unknown wallet code: \(error.actualWasmHash ?? "no WASM code")")
}
```

### Use your own build

To deploy your own account build, clone [OpenZeppelin stellar-contracts](https://github.com/OpenZeppelin/stellar-contracts), then build and upload the WASM:

```bash
stellar contract build --package multisig-account-example

stellar contract upload \
  --network testnet \
  --source <deployer-secret> \
  --wasm target/wasm32v1-none/release/multisig_account_example.wasm
```

The upload prints the WASM hash. Use it as `accountWasmHash`, and map it in `authDigestSchemes` to the digest scheme the build implements, `.preimageV1` for a stellar-accounts 0.8 build. Uploaded code on the network has a time to live (TTL); a WASM entry whose TTL ran out must be restored before new wallets can use it, and a testnet reset removes it.

### Upgrade wallets

A wallet changes its code with its own `upgrade` function, which its signers authorize. To upgrade the wallets of your app:

1. Upload the new WASM.
2. Ship an app version that lists the new hash in `acceptedWasmHashes`, with an `authDigestSchemes` entry when the table above does not list the build. Keep the old hash while some wallets still run it. `acceptedBirthWasmHashes` stays as it is, because an upgrade does not change how a wallet was created.
3. Call `upgrade` through `transactionOperations.adminContractCall(...)`, or `multiSignerManager.multiSignerAdminContractCall(...)` when several signers must sign. [adminContractCall(...)](api-reference.md#admincontractcall) shows the call; the kit refuses a target hash outside `acceptedWasmHashes`.

## Deployers and policy sets

The deployer is the Stellar account that authorizes the creation of each wallet; [Deployer](onboarding.md#deployer) explains its role. A wallet's address derives from the deployer's address and the passkey's credential ID. A passkey connect therefore finds a wallet at the addresses derived from the configured deployer and the deployers in `acceptedDeployers`, or through the passkey's record. When you change the deployer, list the former one in `acceptedDeployers` so that the wallets it created keep connecting.

Anyone can sign with the shared default deployer, whose key derives from a public string, so the kit sends its deployments and wallet transactions only through a relayer. It keeps wallet addresses the same across apps that use it. For production, use a deployer of your own, which also shows your app as the creator on chain. Every deployer must exist as an account on the network, and the signatures of its deployments must reach the account's medium threshold. The shared default deployer exists on testnet and mainnet; on testnet, fund your own deployer with Friendbot.

A wallet can start with policies on its Default rule, set by `defaultPolicies` in the configuration or by the `policies` argument of `createWallet` and `deployPendingCredential`. The creation check accepts a wallet only when its creation installed `defaultPolicies` or one of the maps in `acceptedPolicySets`. A `policies` argument must equal one of these maps; otherwise the call throws `SmartAccountValidationException.InvalidInput` (code 7003) before the passkey prompt. When you change `defaultPolicies`, add the former map to `acceptedPolicySets`.

## Submission routes

Every deployment and wallet transaction goes to the network through a relayer or through the Soroban RPC. The relayer is a service that submits the transaction and pays its fees. Through the RPC, your deployer account is the transaction's source and pays the fees. Which routes exist depends on the deployer:

| Deployer | `relayerUrl` set | `relayerUrl` not set |
|---|---|---|
| Shared default, also set as `deployerKeypair` | Relayer | Refused: `SmartAccountTransactionException.SubmissionFailed` before any prompt; `createWallet(autoSubmit: false)` returns the signed `relayerPayload` |
| `deployerSigner` | Relayer | Refused; `createWallet(autoSubmit: false)` returns the signed `relayerPayload` |
| Your own funded `deployerKeypair` | Relayer, or the RPC with `forceMethod: .rpc` | RPC |

A relayer must return the hash of the transaction it submits for a deployment ([sendXdr](api-reference.md#sendxdr)). A relayer that filters submissions must allow your deployer address and your account WASM hash. The demo app's relayer works only on testnet. On mainnet, your app needs its own route:

- Your own proxy in front of `https://channels.openzeppelin.com`, the mainnet endpoint of OpenZeppelin's managed [Channels service](https://docs.openzeppelin.com/relayer/1.10.x/guides/stellar-channels-guide), which pays the fees. The proxy keeps the Channels API key on your server and applies your allowlists and rate limits; the kit's [reference proxy](https://github.com/stellar/smart-account-kit/tree/main/relayer-proxy) shows this pattern on testnet.
- A self-hosted OpenZeppelin Relayer with the [Channels plugin](https://docs.openzeppelin.com/relayer/plugins/channels), where a funded account of yours pays the fees.
- Your own funded `deployerKeypair` without a relayer, which sources and pays every wallet transaction.

## Deployer signer

To deploy wallets from your own deployer account while its keys stay on your backend, set `deployerSigner` (an `OZDeployerSigner`) instead of `deployerKeypair`. Its `address` is the deployer's account (`G...`) address.

The kit builds the deployment as it does for the shared default deployer and hands the signer the deployer's authorization entry, complete except for its signature; [OZDeployerSigner](api-reference.md#ozdeployersigner-protocol) defines the contract. The kit deploys the entry the signer returns as it is, and the network accepts it when its signatures reach the account's medium threshold. If the signer throws or does not return a valid entry, the call throws `SmartAccountTransactionException.SigningFailed` (code 5002). `deployPendingCredential` tries the deployment again, also after the network refused the signatures.

This signer forwards the entry to your signing backend:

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

Before it signs, the backend checks that the entry creates one of your wallets. A signature on anything else lets a caller deploy other code, or other wallets, with your deployer. `signDeployerEntry` signs with `signingKey`, a signer of the deployer account. It signs only an entry of your deployer address that creates your account WASM from that address, with no sub-invocations, your constructor policies, and exactly one External signer that names your WebAuthn verifier. Its key data, 256 bytes at most, holds a 65-byte P-256 public key followed by a credential ID. The salt must equal the SHA-256 of that credential ID. The signature covers the backend's network, so an entry for another network does not verify there. When the account's keys reach its medium threshold only together, the backend calls `sign(signer:network:)` once per key. The call appends each signature, and the network requires them in ascending order of the raw public keys, which can differ from the order of their `G...` addresses.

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

An app released with the secret key of your own deployer account as `deployerKeypair` moves to a `deployerSigner` without new wallet addresses, because addresses derive from the deployer's address. Add a signer whose weight reaches the account's medium threshold, and keep its key on your backend. Release an update with a `deployerSigner` for the same address. Once your users have updated, set the account's `masterKeyWeight` to 0. Before that, the remaining signers' weights must also reach the high threshold, or nobody can change the account's signers or thresholds again. From then on, app versions with the old key can no longer create wallets or pay transaction fees with it; they still connect to their wallets.

## Connect by contract address

`walletOperations.connectToContract(contractId:)` connects the kit to a wallet by its address, without a passkey. It serves backends, agents, and wallets that a passkey connect refuses, such as a wallet recovered with a backup signer ([Recover a wallet](README.md#recover-a-wallet)). It checks only that the contract exists and runs accepted code. It does not check the wallet's creation or who controls it, so do not show such a wallet as a verified deposit address.

After `connectToContract`, every call names its signers in `selectedSigners`; a passkey that signs this way passed no connect check. The connection saves no session, and `addNewPasskeySigner` and `confirmPasskeySigner` refuse it.

## Compatibility flags

Two flags keep the kit working with software that predates Protocol 27. Both default to `true`; set one to `false` only for the case it names:

- `useUpgradedAuth`: the credential type of the kit's own simulations. Set it to `false` when your relayer reads submitted authorization entries with pre-Protocol 27 schemas and rejects the `ADDRESS_V2` credential.
- `useUpgradedAuthForWalletSigners`: the credential type of the entries that delegated `OZSelectedSigner.wallet` signers sign. Set it to `false` when the wallet software cannot sign the address-bound preimage.

## Security advisories

- [GHSA-jpg9-m7w4-c7wc](https://github.com/OpenZeppelin/stellar-contracts/security/advisories/GHSA-jpg9-m7w4-c7wc): a contract address as a delegated signer can let anyone authorize the account. The kit adds only account (`G...`) addresses as delegated signers and refuses contract addresses in `addDelegated`, `addContextRule`, and its signing paths.
- The [security note](README.md) in the SDK guide describes the audit status of this SDK and of the OpenZeppelin contracts.
