# Before mainnet

This page is for developers who take a smart-account app to mainnet, and for those who change an app that users already hold wallets with. It covers which account builds, deployers, and policy maps your configuration must list so that the kit accepts your wallets, and how deployments and transactions reach the network. The [guide](guide.md) covers building the app; the [onboarding guide](onboarding.md) explains the concepts.

## Before you ship

1. Choose a mainnet [submission route](#submission-routes): a relayer of your own, or a funded deployer.
2. Choose your [deployer](#deployers-and-policy-sets) and keep it: wallet addresses depend on it. The shared default works with a relayer; we recommend a deployer of your own.
3. Set `networkPassphrase` to `Network.public.passphrase` and the mainnet contract values from [Network values](api-reference.md#network-values). Use your production domain as the relying party ID of the passkey provider: passkeys created for another relying party ID do not work with it.
4. List every build your wallets run, as [Accepted account code](#accepted-account-code) describes. When you later change the build, the deployer, or `defaultPolicies`, keep the former value in the matching list.
5. Give every wallet a second signer before it holds real value ([guide](guide.md#add-signers)). Know [which passkey connects where](guide.md#which-passkey-connects-where).
6. Use persistent storage that only your app can write, such as `OZKeychainStorageAdapter`; the passkey records it holds let a device reconnect without verifying the wallet's creation again ([Device approval](guide.md#device-approval)).
7. If your wallets can be older than a year, set a Horizon server with the full history, as [Which passkey connects where](guide.md#which-passkey-connects-where) describes.
8. Limit balances, signer permissions, policy allowances, and relayer permissions, and monitor your wallets. Keep a signer that can authorize an upgrade of the wallet contract, such as the signer of a Default rule: an [upgrade](#upgrade-wallets) is how a wallet gets corrected account code.

## Accepted account code

A smart account is a contract, and the WASM hash of its instance names the code it runs. A digest scheme is the way a build computes the value its signers sign. The kit signs with the digest scheme of that code and relies on its `__check_auth`, so your app pins the builds it knows. The kit refuses to connect to a wallet that runs other code, and it asks no signer to sign for one.

Two lists hold the accepted builds. Both default to `accountWasmHash` alone, the build that `createWallet` deploys, and both must contain it:

- `acceptedWasmHashes`: the builds a wallet may run now. Every connect and every signing operation of the wallet checks it.
- `acceptedBirthWasmHashes`: the builds a wallet may have been created with. A passkey connect checks the build stored with the passkey's record when this device approved the wallet or added the passkey, and otherwise the build in the creation transaction. A wallet created with a build outside the list throws `ProvenanceUnverified`.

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

To deploy your own account build, clone [OpenZeppelin stellar-contracts](https://github.com/OpenZeppelin/stellar-contracts), then build the WASM and upload it with an identity of `stellar keys`:

```bash
stellar contract build --package multisig-account-example

stellar contract upload \
  --network testnet \
  --source <identity> \
  --wasm target/wasm32v1-none/release/multisig_account_example.wasm
```

The upload prints the WASM hash. Use it as `accountWasmHash`, and map it in `authDigestSchemes` to the digest scheme the build implements, `.preimageV1` for a stellar-accounts 0.8 build. Uploaded code on the network has a time to live (TTL); a WASM entry whose TTL ran out must be restored before new wallets can use it, and a testnet reset removes it. For local development, deploy the verifier and policy contracts from the same repository yourself.

### Upgrade wallets

A wallet changes its code with its own `upgrade` function, which its signers authorize. To upgrade the wallets of your app:

1. Upload the new WASM.
2. Ship an app version that lists the new hash in `acceptedWasmHashes`, with an `authDigestSchemes` entry when the table above does not list the build. Keep the old hash while some wallets still run it. `acceptedBirthWasmHashes` stays as it is, because an upgrade does not change how a wallet was created.
3. Call `upgrade` through `transactionOperations.adminContractCall(...)`, or `multiSignerManager.multiSignerAdminContractCall(...)` when several signers must sign. [adminContractCall(...)](api-reference.md#admincontractcall) shows the call; the kit refuses a target hash outside `acceptedWasmHashes`.

## Deployers and policy sets

The deployer is the Stellar account that authorizes the creation of each wallet; [Deployer](onboarding.md#deployer) explains its role. A wallet's address derives from the deployer's address and the passkey's credential ID. A passkey connect therefore finds a wallet at the addresses derived from the configured deployer and the deployers in `acceptedDeployers`, or through the passkey's record. When you change the deployer, list the former one in `acceptedDeployers` so that the wallets it created keep connecting. Without the entry, a connect to such a wallet throws `NotFound`, or `OwnershipUnverified` when the passkey's record names the wallet.

Anyone can sign with the shared default deployer, whose key derives from a public string, so the kit sends its deployments and wallet transactions only through a relayer. It keeps wallet addresses the same across apps that use it. For production, use a deployer of your own, which also shows your app as the creator on chain. Set it as `deployerSigner`, with the key on your backend ([Deployer signer](#deployer-signer)): a `deployerKeypair` puts the account's secret key into your app, where it can be extracted. Every deployer must exist as an account on the network, and the signatures of its deployments must reach the account's medium threshold. The shared default deployer exists on testnet and mainnet; on testnet, fund your own deployer with Friendbot.

A wallet can start with policies on its Default rule, set by `defaultPolicies` in the configuration or by the `policies` argument of `createWallet` and `deployPendingCredential`. The creation check accepts a wallet only when its creation installed `defaultPolicies` or one of the maps in `acceptedPolicySets`. A `policies` argument must equal one of these maps; otherwise the call throws `SmartAccountValidationException.InvalidInput` (code 7003) before the passkey prompt. When you change `defaultPolicies`, add the former map to `acceptedPolicySets`; without it, a device that has not approved such a wallet throws `ProvenanceUnverified` on a connect.

`webauthnVerifierAddress` has no such list: once wallets exist, do not change it, because every passkey signer names its verifier and wallets created with another verifier do not connect.

## Submission routes

Every deployment and wallet transaction goes to the network through a relayer or through the Soroban RPC. The relayer is a server that submits the transaction and pays its fees. Through the RPC, your deployer account is the transaction's source and pays the fees.

The testnet proxy of the examples works only on testnet. On mainnet, your app needs a route of its own. We recommend a relayer: it pays the fees, so your users need no XLM for them, and no key that pays has to be in your app. The three routes, starting with the one that needs the least to run:

- Your own proxy in front of `https://channels.openzeppelin.com`, the mainnet endpoint of OpenZeppelin's managed [Channels service](https://docs.openzeppelin.com/relayer/1.10.x/guides/stellar-channels-guide), which pays the fees. The proxy keeps the Channels API key on your server and applies your allowlists and rate limits; a [reference proxy](https://github.com/stellar/smart-account-kit/tree/main/relayer-proxy) shows this pattern on testnet.
- A self-hosted OpenZeppelin Relayer with the [Channels plugin](https://docs.openzeppelin.com/relayer/plugins/channels), where a funded account of yours pays the fees.
- No relayer: your own funded `deployerKeypair`, which sources and pays every wallet transaction. Its secret key ships in your app, where it can be extracted.

Set `relayerUrl` to your proxy on the first route, and to your relayer on the second. The kit posts each transaction there as JSON and sends no API key, so a service that needs a key sits behind a proxy of yours. A relayer must return the hash of the transaction it submits for a deployment ([sendXdr](api-reference.md#sendxdr)). A relayer that filters submissions must allow your deployer address and your account WASM hash.

Which routes a call can take depends on the deployer:

| Deployer | `relayerUrl` set | `relayerUrl` not set |
|---|---|---|
| Shared default, also set as `deployerKeypair` | Relayer | Refused: `SmartAccountTransactionException.SubmissionFailed` before any prompt; `createWallet(autoSubmit: false)` returns the signed `relayerPayload` |
| `deployerSigner` | Relayer | Refused; `createWallet(autoSubmit: false)` returns the signed `relayerPayload` |
| Your own funded `deployerKeypair` | Relayer, or the RPC with `forceMethod: .rpc` | RPC |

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

Your backend must check every entry before it signs it. The entry comes from the app, and an attacker can send your endpoint an entry of their own. A signature on such an entry lets them deploy other code, or a wallet with their signers, with your deployer.

`signDeployerEntry` signs with `signingKey`, a signer of the deployer account, and only if all of this holds:

- The entry asks for the signature of your deployer address and holds no sub-invocations.
- It creates one contract from that address, with your account WASM.
- The wallet gets exactly one signer: an External signer, the kind a passkey is, that names your WebAuthn verifier. Its key data, 256 bytes at most, holds a 65-byte P-256 public key followed by a credential ID.
- The wallet gets your constructor policies.
- The salt equals the SHA-256 of that credential ID, which ties the wallet's address to the passkey.

The signature covers the backend's network, so an entry for another network does not verify there. When the account's keys reach its medium threshold only together, the backend calls `sign(signer:network:)` once per key. The call appends each signature, and the network requires them in ascending order of the raw public keys, which can differ from the order of their `G...` addresses.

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

An app released with the secret key of your own deployer account as `deployerKeypair` moves to a `deployerSigner` without new wallet addresses, because addresses derive from the deployer's address:

1. Add a signer to the deployer account whose weight reaches the account's medium threshold, and keep its key on your backend. The remaining signers' weights must also reach the high threshold, or nobody can change the account's signers or thresholds after step 3.
2. Release an update with a `deployerSigner` for the same address.
3. Once your users have updated, set the account's `masterKeyWeight` to 0.

From then on, app versions with the old key can no longer create wallets or pay transaction fees with it; they still connect to their wallets.

## Compatibility flags

Two flags keep the kit working with software that predates Protocol 27. Both default to `true`; set one to `false` only for the case it names:

- `useUpgradedAuth`: the credential type of the kit's own simulations and of the testnet funding transfer. Set it to `false` when your relayer reads submitted authorization entries with pre-Protocol 27 schemas and rejects the `ADDRESS_V2` credential.
- `useUpgradedAuthForWalletSigners`: the credential type of the entries that delegated `OZSelectedSigner.wallet` signers sign. Set it to `false` when the wallet software cannot sign the address-bound preimage.

## Security advisories

- [GHSA-jpg9-m7w4-c7wc](https://github.com/OpenZeppelin/stellar-contracts/security/advisories/GHSA-jpg9-m7w4-c7wc): a contract address as a delegated signer can let anyone authorize the account. The kit adds only account (`G...`) addresses as delegated signers and refuses contract addresses in `addDelegated`, `addContextRule`, and its signing paths. These also refuse the wallet itself and the shared default deployer, whose secret key derives from a public string.
- The [caution note](README.md) on the overview page describes the audit status of this SDK and of the OpenZeppelin contracts.
