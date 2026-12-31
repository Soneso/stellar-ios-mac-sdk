# Soroban Smart Contracts

Deploy and interact with Soroban smart contracts using the Stellar iOS/macOS SDK.

**Protocol details**: [Soroban Documentation](https://developers.stellar.org/docs/smart-contracts)

## Quick Start

Install WASM, deploy a contract, and call a method in one go.

```swift
import stellarsdk
import Foundation

let keyPair = try KeyPair(secretSeed: secretSeed) // secretSeed: your funded testnet account's secret seed ("S...")
let rpcUrl = "https://soroban-testnet.stellar.org"

// 1. Install WASM
let wasmData = try Data(contentsOf: URL(fileURLWithPath: "/path/to/hello.wasm"))
let wasmHash = try await SorobanClient.install(
    installRequest: InstallRequest(
        rpcUrl: rpcUrl,
        network: Network.testnet,
        sourceAccountKeyPair: keyPair,
        wasmBytes: wasmData,
        enableServerLogging: false
    )
)

// 2. Deploy
let client = try await SorobanClient.deploy(
    deployRequest: DeployRequest(
        rpcUrl: rpcUrl,
        network: Network.testnet,
        sourceAccountKeyPair: keyPair,
        wasmHash: wasmHash,
        enableServerLogging: false
    )
)

// 3. Invoke
let result = try await client.invokeMethod(
    name: "hello",
    args: [SCValXDR.symbol("World")]
)
if let vec = result.vec {
    print("\(vec[0].symbol!), \(vec[1].symbol!)") // Hello, World
}
```

## SorobanServer

Direct communication with Soroban RPC nodes for low-level operations.

### Connecting to RPC

Connect to a Soroban RPC node to send requests and receive responses.

```swift
import stellarsdk

let server = SorobanServer(endpoint: "https://soroban-testnet.stellar.org")

// Optional: enable debug logging
server.enableLogging = true
```

### Health Check

Verify the RPC node is operational before making requests.

```swift
import stellarsdk

let server = SorobanServer(endpoint: "https://soroban-testnet.stellar.org")

let healthResponse = await server.getHealth()
switch healthResponse {
case .success(let health):
    if health.status == HealthStatus.HEALTHY {
        print("Node healthy")
    }
case .failure(let error):
    print("Error: \(error)")
}
```

### Network Information

Get network passphrase and protocol version.

```swift
import stellarsdk

let server = SorobanServer(endpoint: "https://soroban-testnet.stellar.org")

let networkResponse = await server.getNetwork()
switch networkResponse {
case .success(let network):
    print("Passphrase: \(network.passphrase)")
    print("Protocol version: \(network.protocolVersion)")
case .failure(let error):
    print("Error: \(error)")
}
```

### Latest Ledger

Get the current ledger sequence for transaction timing.

```swift
import stellarsdk

let server = SorobanServer(endpoint: "https://soroban-testnet.stellar.org")

let ledgerResponse = await server.getLatestLedger()
switch ledgerResponse {
case .success(let ledger):
    print("Sequence: \(ledger.sequence)")
case .failure(let error):
    print("Error: \(error)")
}
```

### Account Data

Load account information (needed for transaction building).

```swift
import stellarsdk

let server = SorobanServer(endpoint: "https://soroban-testnet.stellar.org")

// Returns Account via result enum (not AccountResponse like Horizon)
let accountResponse = await server.getAccount(accountId: "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ")
switch accountResponse {
case .success(let account):
    print("Sequence: \(account.sequenceNumber)")
case .failure(let error):
    print("Error: \(error)")
}
```

### Contract Data

Read persistent or temporary data stored by a contract.

```swift
import stellarsdk

let server = SorobanServer(endpoint: "https://soroban-testnet.stellar.org")

let contractDataResponse = await server.getContractData(
    contractId: "CB3FU6M3TOAGRBLN5WDLXL6A7VR5SSRGULMXQQOABNMPS25YRJ4CN5VV", // example contract id — use your deployed contract's id
    key: SCValXDR.symbol("counter"), // a key your contract stores
    durability: ContractDataDurability.persistent
)

switch contractDataResponse {
case .success(let entry):
    print("Last modified: \(entry.lastModifiedLedgerSeq)")
case .failure(let error):
    print("Error: \(error)")
}
```

### Contract Info

Load contract specification and metadata.

```swift
import stellarsdk

let server = SorobanServer(endpoint: "https://soroban-testnet.stellar.org")

// By contract ID
let infoResponse = await server.getContractInfoForContractId(contractId: "CB3FU6M3TOAGRBLN5WDLXL6A7VR5SSRGULMXQQOABNMPS25YRJ4CN5VV") // example contract id — use your deployed contract's id
switch infoResponse {
case .success(let info):
    print("Spec entries: \(info.specEntries.count)")
case .rpcFailure(let error):
    print("RPC error: \(error)")
case .parsingFailure(let error):
    print("Parsing error: \(error)")
}

// By WASM ID (hash of uploaded code)
let wasmId = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef" // example wasm hash
let infoResponse2 = await server.getContractInfoForWasmId(wasmId: wasmId)
```

### Get Ledger Entries

Query raw ledger entries by their keys. Use when you need direct access to ledger state data.

```swift
import stellarsdk

let server = SorobanServer(endpoint: "https://soroban-testnet.stellar.org")

// Build ledger key for contract data
let contractDataKey = LedgerKeyContractDataXDR(
    contract: try SCAddressXDR(contractId: "CB3FU6M3TOAGRBLN5WDLXL6A7VR5SSRGULMXQQOABNMPS25YRJ4CN5VV"), // example contract id — use your deployed contract's id
    key: SCValXDR.symbol("counter"), // a key your contract stores
    durability: ContractDataDurability.persistent
)
let ledgerKey = LedgerKeyXDR.contractData(contractDataKey)
let base64Key = ledgerKey.xdrEncoded!

// Request ledger entries
let entriesResponse = await server.getLedgerEntries(base64EncodedKeys: [base64Key])

switch entriesResponse {
case .success(let result):
    for entry in result.entries {
        print("Last modified: \(entry.lastModifiedLedgerSeq)")
    }
case .failure(let error):
    print("Error: \(error)")
}
```

### Load Contract Code

Helper methods to load contract bytecode from the network. An instance created from a CAP-85
external reference resolves automatically; a Stellar Asset Contract has no wasm bytecode on
chain and fails with a message saying so.

```swift
import stellarsdk

let server = SorobanServer(endpoint: "https://soroban-testnet.stellar.org")

// By contract ID
let codeResponse = await server.getContractCodeForContractId(contractId: "CB3FU6M3TOAGRBLN5WDLXL6A7VR5SSRGULMXQQOABNMPS25YRJ4CN5VV") // example contract id — use your deployed contract's id
switch codeResponse {
case .success(let contractCode):
    print("Code size: \(contractCode.code.count) bytes")
case .failure(let error):
    print("Error: \(error)")
}

// By WASM ID
let wasmId = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef" // example wasm hash
let codeResponse2 = await server.getContractCodeForWasmId(wasmId: wasmId)
```

### External Reference Executables (CAP-85)

From Protocol 28 on, a contract can be created from an external reference: instead of
carrying its own wasm hash, the instance names an owner contract and a tag, and the owner
holds a persistent contract data entry under that tag whose value is the 32-byte hash of an
already uploaded wasm. `getContractCodeForContractId` and `getContractInfoForContractId`
resolve such instances without any extra step. To resolve a reference directly, use
`getExternalRefWasmHash`:

```swift
import stellarsdk

let server = SorobanServer(endpoint: "https://soroban-testnet.stellar.org")

// Read the contract instance to inspect its executable.
// example contract id — use your deployed contract's id
let dataResponse = await server.getContractData(contractId: "CB3FU6M3TOAGRBLN5WDLXL6A7VR5SSRGULMXQQOABNMPS25YRJ4CN5VV",
                                                key: SCValXDR.ledgerKeyContractInstance,
                                                durability: ContractDataDurability.persistent)
if case .success(let entry) = dataResponse,
   let entryData = try? LedgerEntryDataXDR(fromBase64: entry.xdr),
   case .externalRef(let ref)? = entryData.contractData?.val.contractInstance?.executable {
    // The tag entry on the owner contract holds the wasm hash the instance runs.
    let hashResponse = await server.getExternalRefWasmHash(ref: ref)
    if case .success(let wasmHash) = hashResponse {
        print("runs wasm \(wasmHash.base16EncodedString())")
    }
}
```

`getExternalRefWasmHash` returns the 32-byte wasm hash. The failure message states which
condition fired: the owner is not a contract address, the owner has no entry under the tag,
the entry is not a contract data entry, or the entry value does not hold a 32-byte wasm
hash. The owner contract is read, never invoked.

An executable tag is an XDR string and may carry arbitrary bytes.
`ContractExecutableExternalRefXDR.tag` carries the raw bytes (`Data`), with a `tagString`
view reading them as UTF-8 when they spell text; a failure message names a tag through its
byte escape, so a binary tag appears as `\xNN` escapes inside quotes.

The tag also surfaces as an SCVal: `SCValXDR.executableTag` carries the raw bytes
(`Data`). The `executableTag(_ string:)` factory encodes a text tag as UTF-8 exactly
once, and `executableTagString` is the UTF-8 view — nil when the value is another arm
or the bytes are not valid UTF-8.

To deploy a contract from an external reference, see "Deployment from an External
Reference (Protocol 28)" under Installing and Deploying.

## SorobanClient

High-level API for contract interaction.

### Creating a Client

Set up a SorobanClient instance for interacting with a specific contract.

```swift
import stellarsdk

let client = try await SorobanClient.forClientOptions(
    options: ClientOptions(
        sourceAccountKeyPair: try KeyPair(secretSeed: secretSeed), // secretSeed: your funded account's secret seed ("S...")
        contractId: "CB3FU6M3TOAGRBLN5WDLXL6A7VR5SSRGULMXQQOABNMPS25YRJ4CN5VV", // example contract id — use your deployed contract's id
        network: Network.testnet,
        rpcUrl: "https://soroban-testnet.stellar.org"
    )
)

let methodNames = client.methodNames
let spec = client.getContractSpec()
```

### Invoking Methods

Call contract functions to read data or submit state changes.

```swift
import stellarsdk

let client = try await SorobanClient.forClientOptions(
    options: ClientOptions(
        sourceAccountKeyPair: try KeyPair(secretSeed: secretSeed), // secretSeed: your funded account's secret seed ("S...")
        contractId: "CB3FU6M3TOAGRBLN5WDLXL6A7VR5SSRGULMXQQOABNMPS25YRJ4CN5VV", // example contract id — use your deployed contract's id
        network: Network.testnet,
        rpcUrl: "https://soroban-testnet.stellar.org"
    )
)

// Read-only (returns simulation result)
let balance = try await client.invokeMethod(
    name: "balance",
    args: [SCValXDR.address(try SCAddressXDR(accountId: "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ"))]
)

// Write (auto-signs and submits)
let result = try await client.invokeMethod(
    name: "transfer",
    args: [
        SCValXDR.address(try SCAddressXDR(accountId: "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ")), // from
        SCValXDR.address(try SCAddressXDR(accountId: "GCZHXL5HXQX5ABDM26LHYRCQZ5OJFHLOPLZX47WEBP3V2PF5AVFK2A5D")), // to
        SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 1000)),
    ]
)

// Custom options
let result2 = try await client.invokeMethod(
    name: "expensive_op",
    args: [],
    methodOptions: MethodOptions(
        fee: 10000,
        timeoutInSeconds: 30,
        restore: true // Auto-restore expired state
    )
)
```

## Stellar Asset Contracts (SAC)

Every classic asset, XLM included, has a Stellar Asset Contract: the token contract built into the network for that asset. Its contract id derives from the asset and the network. `SACClient` opens that contract without an RPC request and adds typed calls that take and return amounts in base units. `SorobanClient.forClientOptions` opens a SAC too, with the generic `invokeMethod` and `buildInvokeMethodTx` calls.

### Opening a SAC Client

Derive the contract id from the asset, then open a client from the asset or from the id.

```swift
import stellarsdk

// The id depends on the asset and the network only; deriving it sends no request
let contractId = try Asset(type: AssetType.ASSET_TYPE_NATIVE)!.contractId(network: Network.testnet)
print(contractId) // CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC

// The source account signs what the client submits. Opening sends no request,
// but the account must exist on the network before the client's first call.
let keyPair = try KeyPair.generateRandomKeyPair()

// From an asset
let client = try SACClient.forAsset(
    asset: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
    sourceAccountKeyPair: keyPair,
    network: Network.testnet,
    rpcUrl: "https://soroban-testnet.stellar.org"
)

// From a contract id: the "C..." strkey or the 64 character hex of the id
let clientFromId = try SACClient.forContractId(
    contractId: contractId,
    sourceAccountKeyPair: keyPair,
    network: Network.testnet,
    rpcUrl: "https://soroban-testnet.stellar.org"
)
print(client.contractId == clientFromId.contractId) // true
```

### Read-Only Client

A read-only client needs no keypair and no funded account. Use it to show token details and balances.

```swift
import stellarsdk

// An account to read, funded with testnet XLM by Friendbot
let holder = try KeyPair.generateRandomKeyPair()
guard case .success = await StellarSDK.testNet().accounts.createTestAccount(accountId: holder.accountId) else {
    throw StellarSDKError.invalidArgument(message: "Friendbot could not fund \(holder.accountId)")
}

let reader = try SACClient.readOnlyForAsset(
    asset: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
    network: Network.testnet,
    rpcUrl: "https://soroban-testnet.stellar.org"
)

let decimals = try await reader.decimals() // 7 for every SAC
let name = try await reader.name()         // "native"; "CODE:ISSUER" for an issued asset
let symbol = try await reader.symbol()     // "native"; the asset code for an issued asset
let balance = try await reader.balance(holder: try SCAddressXDR(accountId: holder.accountId))
print("\(name) (\(symbol)), \(decimals) decimals, balance: \(balance) base units")

// Reads only simulate, and they never restore archived state: a read that needs
// archived ledger entries throws AssembledTransactionError.restoreNeeded.
// A transaction this client builds allows signAuthEntries(signerKeyPair:) with an
// authorizing account's keypair, but refuses envelope signing, submission, and restoration.
// transferAndSend throws AssembledTransactionError.missingPrivateKey before any request.
```

Transactions built by a read-only client allow `signAuthEntries(signerKeyPair:)` with an authorizing account's keypair, but refuse envelope signing, submission, and restoration. The refusal is `AssembledTransactionError.missingPrivateKey`. The reads behave the same on a client opened with a keypair: they simulate and never sign, submit, or restore.

### Reading a Balance

`balance(holder:)` returns base units as a decimal string, because the contract counts amounts as signed 128-bit integers. A SAC has 7 decimals, so one token is 10,000,000 base units. The holder is an account (`G...`) or a contract (`C...`).

```swift
import stellarsdk
import Foundation

// reader: the read-only XLM client from "Read-Only Client" above
// holder: the funded account's KeyPair from the same example

// An account holder
let accountBalance = try await reader.balance(holder: try SCAddressXDR(accountId: holder.accountId))
print(accountBalance) // base units: "100000000000" is 10,000 XLM

// A contract holder that never received the asset reads "0"
let contractId = try Data(KeyPair.generateRandomKeyPair().publicKey.bytes).encodeContractId()
let contractBalance = try await reader.balance(holder: try SCAddressXDR(contractId: contractId))
print(contractBalance) // 0
```

An account is different: an account without a trustline for an issued asset, or an account that does not exist, fails the simulation with the contract's error. The read throws `AssembledTransactionError.simulationFailed`, and `reportedContractError?.code` is 13 for a missing trustline and 6 for a missing account.

```swift
import stellarsdk

// asset: an issued Asset whose SAC is deployed on testnet, see "Deploy Stellar Asset Contract (SAC)"
let reader = try SACClient.readOnlyForAsset(
    asset: asset,
    network: Network.testnet,
    rpcUrl: "https://soroban-testnet.stellar.org"
)

// A funded account that has no trustline for the asset
let account = try KeyPair.generateRandomKeyPair()
guard case .success = await StellarSDK.testNet().accounts.createTestAccount(accountId: account.accountId) else {
    throw StellarSDKError.invalidArgument(message: "Friendbot could not fund \(account.accountId)")
}

do {
    let balance = try await reader.balance(holder: try SCAddressXDR(accountId: account.accountId))
    print(balance)
} catch let error as AssembledTransactionError {
    switch error.reportedContractError?.code {
    case 13:
        print("The account has no trustline for the asset")
    case 6:
        print("The account does not exist")
    default:
        throw error
    }
}
```

The contract keeps balances per base address. A muxed account (`M...`) holder throws `StellarSDKError.invalidArgument` before any request, and the message names the base account to query. A muxed contract (`W...`) holder throws it too, so query its base `C...` address.

### Sending a Transfer

`transfer` and `transferAndSend` take the amount in base units. `SACClient.toBaseUnits(_:)` converts a decimal amount with up to 7 fractional digits; the largest amount is `17014118346046923173168730371588.4105727`. `transferAndSend` transfers from the client's source account: it builds the transfer, signs it, sends it, and waits for the result. `transfer` returns the simulated transaction for you to sign and send.

```swift
import stellarsdk

// Two accounts funded with testnet XLM by Friendbot
let sender = try KeyPair.generateRandomKeyPair()
let receiver = try KeyPair.generateRandomKeyPair()
for keyPair in [sender, receiver] {
    guard case .success = await StellarSDK.testNet().accounts.createTestAccount(accountId: keyPair.accountId) else {
        throw StellarSDKError.invalidArgument(message: "Friendbot could not fund \(keyPair.accountId)")
    }
}

let client = try SACClient.forAsset(
    asset: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
    sourceAccountKeyPair: sender,
    network: Network.testnet,
    rpcUrl: "https://soroban-testnet.stellar.org"
)

// 12.5 XLM in base units
let amount = try SACClient.toBaseUnits("12.5")
print(amount) // 125000000

// The source account is the sender
let response = try await client.transferAndSend(
    to: try SCAddressXDR(accountId: receiver.accountId),
    amount: amount
)
print(response.status) // SUCCESS

// A muxed account (M...) receiver is credited at its base account,
// and the transfer event carries the muxed id
let muxedReceiver = try MuxedAccount(accountId: receiver.accountId, id: 4242)
let tx = try await client.transfer(
    from: try SCAddressXDR(accountId: sender.accountId),
    to: try SCAddressXDR(accountId: muxedReceiver.accountId),
    amount: "25000000" // 2.5 XLM
)
let muxedResponse = try await tx.signAndSend()
print(muxedResponse.status) // SUCCESS

for encodedEvent in (muxedResponse.events?.contractEventsXdr ?? []).flatMap({ $0 }) {
    let event = try ContractEventXDR(xdr: encodedEvent)
    if case .v0(let body) = event.body, body.topics.first?.symbol == "transfer" {
        let muxedId = body.data.map?.first(where: { $0.key.symbol == "to_muxed_id" })?.val.u64
        print(muxedId ?? 0) // 4242
    }
}
```

Both calls take `methodOptions`, which set the fee and the timeout (with `simulate: false`, `transfer` returns an unsimulated transaction and `transferAndSend` throws), and the other functions of the contract, such as `approve` or `mint`, go through `client.sorobanClient.buildInvokeMethodTx`. Only `FAILED` is a failure: `transferAndSend` throws `SorobanClientError.invokeFailed` for it. A transaction that is not confirmed within the timeout throws `AssembledTransactionError.pollInterrupted` with its hash. It may still succeed, so poll that hash again with `SorobanServer.pollTransaction(hash:)` before you send another transfer; a returned `NOT_FOUND` status means the transaction is still not confirmed.

### Transfers Authorized by Another Account

A transfer needs the authorization of `from`. When `from` is the client's source account, the envelope signature covers it. Any other sender authorizes with its own entry. The steps below apply to a transaction a client opened with a keypair has simulated; with `simulate: false`, call `simulate()` before inspecting or completing authorization entries.

An account (`G...`) sender appears in `needsNonInvokerSigningBy()` and signs its entry with `signAuthEntries(signerKeyPair:)`:

```swift
import stellarsdk

// submitter pays the fee and submits; sender owns the funds and authorizes the transfer
let submitter = try KeyPair.generateRandomKeyPair()
let sender = try KeyPair.generateRandomKeyPair()
let receiver = try KeyPair.generateRandomKeyPair()
for keyPair in [submitter, sender, receiver] {
    guard case .success = await StellarSDK.testNet().accounts.createTestAccount(accountId: keyPair.accountId) else {
        throw StellarSDKError.invalidArgument(message: "Friendbot could not fund \(keyPair.accountId)")
    }
}

let client = try SACClient.forAsset(
    asset: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
    sourceAccountKeyPair: submitter,
    network: Network.testnet,
    rpcUrl: "https://soroban-testnet.stellar.org"
)

let tx = try await client.transfer(
    from: try SCAddressXDR(accountId: sender.accountId),
    to: try SCAddressXDR(accountId: receiver.accountId),
    amount: try SACClient.toBaseUnits("10")
)

// The sender is not the source account, so its authorization entry is still unsigned
print(try tx.needsNonInvokerSigningBy() == [sender.accountId]) // true

// The sender signs its entry, then the submitter signs the envelope and sends
try await tx.signAuthEntries(signerKeyPair: sender)
let response = try await tx.signAndSend()
print(response.status) // SUCCESS
```

A contract (`C...`) sender, such as a smart wallet, authorizes through its own `__check_auth`. `needsNonInvokerSigningBy()` reports it as the 64 character hex of its contract id, and `signAuthEntries` does not sign for it. Read the entries from `try tx.getSimulationData().auth` and complete the contract's entry yourself:

1. Set `signatureExpirationLedger` before computing the payload: set the field of the entry's `SorobanAddressCredentialsXDR` in its arm (`.address`, `.addressV2`, or `.addressWithDelegates`) and assign the arm back to `entry.credentials`. Signatures commit to it.
2. Produce the value the wallet's `__check_auth` verifies. `entry.buildPreimage(network:)` returns a `HashIDPreimageXDR`; the wallet's signers sign `Data(try XDREncoder.encode(preimage)).sha256Hash`, the hash of its XDR bytes. `entry.sign(signer:network:signatureExpirationLedger:forAddress:)` writes the account format, a vector of public key and signature maps; other formats go into the credentials' `signature`.
3. Attach the entries with `tx.tx!.setSorobanAuth(auth: entries)` on the returned `AssembledTransaction`. Do not call `simulate()` on it again: it replaces the entries with the simulation's.
4. Re-simulate with `SorobanServer(endpoint:).simulateTransaction(simulateTxRequest: SimulateTransactionRequest(transaction: tx.tx!, authMode: "enforce"))`. It returns `SimulateTransactionResponseEnum`: switch on it, throw the `.failure` error, throw on the `.success` response's `error`, and require its `transactionData` and `minResourceFee`.
5. Assign that `transactionData` with `tx.tx!.setSorobanTransactionData(data:)`, and set `tx.tx!.setFee(fee:)` to the inclusion fee (`MethodOptions.fee`, 100 by default) plus that `minResourceFee`. `addResourceFee` adds to a fee that already holds the first simulation's resource fee. The signed entries stay.
6. Sign and submit with `tx.signAndSend()`; `sign()` clones the current transaction and blocks only on unsigned account nodes. For entries that delegate signers co-sign, see [Delegated Authorization](#delegated-authorization).

An issued asset's SAC is deployed once per network, and its id equals `asset.contractId(network:)`, so the id is known before the deployment. See [Deploy Stellar Asset Contract (SAC)](#deploy-stellar-asset-contract-sac) for the deployment.

## Installing and Deploying

Put your contract on the network. Install uploads the WASM bytecode once; deploy creates contract instances from that code.

### Installation

Upload WASM bytecode (do once per contract version):

```swift
import stellarsdk
import Foundation

let wasmData = try Data(contentsOf: URL(fileURLWithPath: "/path/to/contract.wasm"))
let wasmHash = try await SorobanClient.install(
    installRequest: InstallRequest(
        rpcUrl: "https://soroban-testnet.stellar.org",
        network: Network.testnet,
        sourceAccountKeyPair: try KeyPair(secretSeed: secretSeed), // secretSeed: your funded account's secret seed ("S...")
        wasmBytes: wasmData,
        enableServerLogging: false
    )
)
```

### Deployment

Create contract instance from installed WASM:

```swift
import stellarsdk

// wasmHash: the wasm hash returned by the install step
// Basic deployment
let client = try await SorobanClient.deploy(
    deployRequest: DeployRequest(
        rpcUrl: "https://soroban-testnet.stellar.org",
        network: Network.testnet,
        sourceAccountKeyPair: try KeyPair(secretSeed: secretSeed), // secretSeed: your funded account's secret seed ("S...")
        wasmHash: wasmHash,
        enableServerLogging: false
    )
)

// With constructor (protocol 22+)
let client2 = try await SorobanClient.deploy(
    deployRequest: DeployRequest(
        rpcUrl: "https://soroban-testnet.stellar.org",
        network: Network.testnet,
        sourceAccountKeyPair: try KeyPair(secretSeed: secretSeed), // secretSeed: your funded account's secret seed ("S...")
        wasmHash: wasmHash,
        constructorArgs: [SCValXDR.symbol("MyToken"), SCValXDR.u32(8)],
        enableServerLogging: false
    )
)
```

### Deployment from an External Reference (Protocol 28)

Create a contract instance that runs the wasm named by a CAP-85 external reference:
the owner contract holds a persistent entry under a tag, and its value is the hash of
the wasm the instance runs. There is no install step; the owner already holds the tag
entry. The reference is resolved before the transaction is built, so an unresolvable
reference throws `SorobanClientError.deployFailed` naming the owner and the tag rather
than failing on-chain.

```swift
import stellarsdk

let client = try await SorobanClient.deployFromExternalRef(
    deployRequest: DeployFromExternalRefRequest(
        rpcUrl: "https://soroban-testnet.stellar.org",
        network: Network.testnet,
        sourceAccountKeyPair: try KeyPair(secretSeed: secretSeed), // secretSeed: your funded account's secret seed ("S...")
        executableOwner: "CB3FU6M3TOAGRBLN5WDLXL6A7VR5SSRGULMXQQOABNMPS25YRJ4CN5VV", // "C..." strkey or the 64 character hex of the id
        tag: "token-v1", // Tag of the executable entry on the owner; matched byte for byte
        enableServerLogging: false
    )
)
```

`constructorArgs` and `salt` work as in `DeployRequest`; the create operation uses the
`CREATE_CONTRACT_V2` host function form with an empty constructor-argument vector when
`constructorArgs` is not given, as `deploy` does. `DeployFromExternalRefRequest.tag`
carries the tag as raw bytes (`Data`); the `String` initializer takes a text tag and
encodes it as UTF-8 exactly once, and the same bytes resolve the owner's entry and build
the create operation. The contract spec is loaded from the
resolved wasm before submission and the returned client is ready to invoke.
The client's spec is a snapshot: it comes from the wasm the tag named at deployment
time. Re-pointing the tag later changes the code the deployed instance runs, not the
spec this client holds; build a fresh client with `SorobanClient.forClientOptions` to
pick up the new spec.
The underlying create operations can also be built directly with
`InvokeHostFunctionOperation.forCreatingContractFromExternalRef` and
`forCreatingContractFromExternalRefWithConstructor`, next to their wasm siblings. Both
builders throw `StellarSDKError.invalidArgument` for an executable owner that is not a
contract address — only a contract can hold the tag entry.

### Deriving a Contract Id Before Deploying

`ContractIdUtils.deriveContractId` returns the contract id ("C...") a deployment by a
given deployer with a given salt creates on a given network. The id derives from the
deployer, the salt and the network only; the executable (wasm hash, external reference
or Stellar asset) does not enter the derivation. Use it when the address is needed
before the deployment, for example in constructor arguments of another contract.

```swift
import Security
import stellarsdk
import Foundation

let deployer = try SCAddressXDR(accountId: "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ")
var salt = Data(count: 32)
let status = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
guard status == errSecSuccess else {
    fatalError("SecRandomCopyBytes failed (OSStatus \(status)); the salt must not stay zeroed")
}

let futureContractId = try ContractIdUtils.deriveContractId(
    deployer: deployer,
    salt: salt,
    network: Network.testnet
)

// Deploying with the same deployer and salt creates exactly this contract id
```

## AssembledTransaction

Fine-grained control over the transaction lifecycle. Use `buildInvokeMethodTx()` instead of `invokeMethod()` when you need to inspect simulation results, modify the transaction before you submit it, or handle multi-signature workflows.

### Building Without Submitting

Build a transaction to inspect it before submission.

```swift
import stellarsdk

let client = try await SorobanClient.forClientOptions(
    options: ClientOptions(
        sourceAccountKeyPair: try KeyPair(secretSeed: secretSeed), // secretSeed: your funded account's secret seed ("S...")
        contractId: "CB3FU6M3TOAGRBLN5WDLXL6A7VR5SSRGULMXQQOABNMPS25YRJ4CN5VV", // example contract id — use your deployed contract's id
        network: Network.testnet,
        rpcUrl: "https://soroban-testnet.stellar.org"
    )
)

// Build without submitting
let tx = try await client.buildInvokeMethodTx(
    name: "transfer",
    args: [
        SCValXDR.address(try SCAddressXDR(accountId: "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ")), // from
        SCValXDR.address(try SCAddressXDR(accountId: "GCZHXL5HXQX5ABDM26LHYRCQZ5OJFHLOPLZX47WEBP3V2PF5AVFK2A5D")), // to
        SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 1000)),
    ]
)
```

### Accessing Simulation Results

Get simulation data including return values and resource estimates.

```swift
import stellarsdk

// Access simulation results
let simData = try tx.getSimulationData()
let returnValue = simData.returnedValue
let minResourceFee = tx.simulationResponse?.minResourceFee
```

### Read-Only vs Write Calls

Check if a call is read-only (simulation only) or requires submission.

```swift
import stellarsdk

if try tx.isReadCall() {
    // Read-only: result available from simulation
    let result = try tx.getSimulationData().returnedValue
} else {
    // Write: must sign and submit
    let response = try await tx.signAndSend()
    let result = response.resultValue
}
```

### Modifying Before Submission

Skip automatic simulation to modify the transaction (e.g., adjust fees) before simulating.

```swift
import stellarsdk

// Build without auto-simulation
let tx = try await client.buildInvokeMethodTx(
    name: "my_method",
    args: [],
    methodOptions: MethodOptions(simulate: false)
)

// Modify the raw transaction (e.g. adjust the fee)
tx.raw?.setFee(fee: 200_000)

// Now simulate and submit
try await tx.simulate()
let response = try await tx.signAndSend()
```

## Authorization

Handle multi-party signing for operations like swaps, escrow, and transfers that require consent from multiple accounts.

### Check Who Needs to Sign

Before submission, check which accounts need to authorize the transaction.

```swift
import stellarsdk

let alice = try KeyPair(secretSeed: aliceSecretSeed) // aliceSecretSeed: Alice's secret seed ("S...")
let bob = try KeyPair(secretSeed: bobSecretSeed) // bobSecretSeed: Bob's secret seed ("S...")

let client = try await SorobanClient.forClientOptions(
    options: ClientOptions(
        sourceAccountKeyPair: alice,
        contractId: "CCGVRJBQSZDJI6VDIXCI3XGFLIK5I6HWCTNXTHWYBYHSWCCNPCH5JSU6", // the swap contract
        network: Network.testnet,
        rpcUrl: "https://soroban-testnet.stellar.org"
    )
)

let tx = try await client.buildInvokeMethodTx(
    name: "swap",
    args: [
        SCValXDR.address(try SCAddressXDR(accountId: alice.accountId)),
        SCValXDR.address(try SCAddressXDR(accountId: bob.accountId)),
        SCValXDR.address(try SCAddressXDR(contractId: "CAQFZ2FHCOA3QLPDVU3XO44TM5TSTLRA7Q47FQADE53UUCJDODNTQIWP")), // token A contract
        SCValXDR.address(try SCAddressXDR(contractId: "CBUXFDH3BH5VJKHZMBAR7LEILDY37SKZ7OCAQ7OIWBQANQUBQNPZ6PKG")), // token B contract
        SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 1000)), // amountA
        SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 4500)), // minBForA
        SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 5000)), // amountB
        SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 950)),  // minAForB
    ]
)

// Check who needs to sign: the addresses of the unsigned nodes,
// accounts as G... strkeys and contracts as hex ids
let neededSigners = try tx.needsNonInvokerSigningBy()
// e.g., ["GBOB..."] - Bob needs to authorize
```

### Local Signing

Sign auth entries when you have the private key locally.

```swift
import stellarsdk

// Sign Bob's auth entries (Bob's keypair available locally)
try await tx.signAuthEntries(signerKeyPair: bob)

// Submit (Alice signs the transaction envelope)
let response = try await tx.signAndSend()
```

Every signature on an entry commits to the entry's single `signatureExpirationLedger`, so the first signer of an entry chooses it. For an entry that carries no signature yet, `signAuthEntries` writes `validUntilLedgerSeq`, or the latest ledger plus 100 when you pass none. It fetches the latest ledger at most once per call, and only when an entry needs the default. Once any node of an entry carries a signature, the stored value stays, and a different `validUntilLedgerSeq` throws `StellarSDKError.invalidArgument` naming both values. The transaction's entries are replaced only after every matching entry is signed, so a failed call leaves them unchanged.

### Remote Signing

Sign auth entries when the private key is on another server (e.g., custody service).

```swift
import stellarsdk

// sendToRemoteServer(_:): your async transport shipping the base64 entry to the remote signer and returning the signed base64
// tx: the AssembledTransaction from buildInvokeMethodTx above
// Only have Bob's public key locally
let bobPublicKey = try KeyPair(accountId: "GCZHXL5HXQX5ABDM26LHYRCQZ5OJFHLOPLZX47WEBP3V2PF5AVFK2A5D") // Bob's account id

try await tx.signAuthEntries(
    signerKeyPair: bobPublicKey,
    authorizeEntryCallback: { (entry, network) async throws in
        // Send to remote server for signing
        let base64Entry = entry.xdrEncoded!
        let signedBase64 = try await sendToRemoteServer(base64Entry) // Your implementation
        return try SorobanAuthorizationEntryXDR(fromBase64: signedBase64)
    }
)

// Submit after all auth entries are signed
let response = try await tx.signAndSend()
```

`signAuthEntries` writes the expiration into the entry before the callback receives it, so the remote signer signs with the value the entry carries.

### Protocol 27 Credentials (CAP-71)

Protocol 27 adds two address-credential arms to `SorobanCredentialsXDR`:

- `.addressV2` -- carries the same `SorobanAddressCredentialsXDR` body as the legacy `.address` arm, but the signature payload additionally binds the credential address.
- `.addressWithDelegates` -- address credentials plus a tree of delegate signatures, allowing additional addresses to co-sign one authorization entry.

`ADDRESS_V2` is the default arm for simulation: `useUpgradedAuth` defaults to `true` on `MethodOptions` and `SimulateTransactionRequest`. The legacy `.address` arm stays fully valid, and entry construction is arm-explicit — the `SorobanCredentialsXDR` cases name the arm directly. Set `useUpgradedAuth` to `false` on a network below protocol 27, where the newer arms invalidate the transaction.

All signing APIs (`signAuthEntries`, `SorobanAuthorizationEntryXDR.sign`, SEP-45) support all three arms and preserve the arm on write-back. Their credential addresses are account (`G...`) or contract (`C...`) addresses, and a muxed address (`M...` or `W...`) throws `StellarSDKError.invalidArgument`.

A signature value of void or an empty vector is an unsigned placeholder; `SorobanAuthorizationEntryXDR.carriesSignature(_:)` exposes the check. `needsNonInvokerSigningBy` reports the address of every node that carries no signature, at the top level of an entry and in the delegate nodes of a `WITH_DELEGATES` entry. `sign` and `signAndSend` throw `AssembledTransactionError.multipleSignersRequired` while one of those nodes is an account, at the top level or at any delegate depth. A contract address never stops them, because the contract's `__check_auth` decides which signatures it needs.

#### V2 Entries from Simulation

Simulation requests `ADDRESS_V2` credential arms by default (`useUpgradedAuth` is `true`, and the key is always sent in the JSON-RPC params). A supporting RPC records V2 arms in recording mode; RPC servers without support silently ignore the flag and return legacy `ADDRESS` entries. Detect whether the flag was honored by inspecting the credential arm of the returned entries, never by expecting an error. Set `useUpgradedAuth` to `false` to request legacy `ADDRESS` entries, for example on a network below protocol 27.

```swift
import stellarsdk

// client is the SorobanClient from "Creating a Client" above;
// args are the SCValXDR method arguments
// Contract client: ADDRESS_V2 entries are requested by default
let tx = try await client.buildInvokeMethodTx(
    name: "swap",
    args: args
)

// Detect whether the RPC honored the flag
let entries = try tx.getSimulationData().auth ?? []
let gotV2 = entries.contains { entry in
    if case .addressV2 = entry.credentials { return true }
    return false
}

// Low-level: request legacy ADDRESS entries on the request
// (transaction and server as in the simulation examples above)
let request = SimulateTransactionRequest(transaction: transaction, useUpgradedAuth: false)
let simEnum = await server.simulateTransaction(simulateTxRequest: request)
```

#### Delegated Authorization

A `WITH_DELEGATES` entry lets delegate addresses co-sign a single authorization entry. Simulation never returns `WITH_DELEGATES` entries; clients assemble the tree from an `ADDRESS` or `ADDRESS_V2` entry using `SorobanAuthorizationEntryXDR.withDelegates`.

Rules enforced by the host and handled by the SDK builder:

- Every delegate array must be sorted ascending by the XDR-encoded bytes of the delegate address, with no duplicates within one array. The builder sorts automatically and throws on duplicates -- always construct trees through `withDelegates` rather than assembling the XDR by hand.
- Every signer in the tree -- top-level and delegates at any depth -- signs the same payload, which is bound to the top-level credential address. Delegates carry no nonce and no expiration; only the top-level credentials do.
- An account authenticates with its own signatures, so a `G...` top level signs even when its delegates sign. A custom account contract whose `__check_auth` accepts the delegates' signatures can leave its top-level signature void.

```swift
import stellarsdk

let server = SorobanServer(endpoint: "https://soroban-testnet.stellar.org")
let sourceKeyPair = try KeyPair(secretSeed: sourceSecretSeed) // sourceSecretSeed: the funded account that submits the transaction ("S...")
let topLevelKeyPair = try KeyPair(secretSeed: topLevelSecretSeed) // topLevelSecretSeed: the top-level signer's secret seed ("S...")
let delegateKeyPair = try KeyPair(secretSeed: delegateSecretSeed) // delegateSecretSeed: a delegate signer's secret seed ("S...")

// Build and simulate the invocation to obtain its authorization entry. The contract's
// increment(user, value) calls user.require_auth(), so the call needs the top-level
// account's authorization.
let invokeOp = try InvokeHostFunctionOperation.forInvokingContract(
    contractId: "CB3FU6M3TOAGRBLN5WDLXL6A7VR5SSRGULMXQQOABNMPS25YRJ4CN5VV", // example contract id: use your deployed contract's id
    functionName: "increment",
    functionArguments: [
        SCValXDR.address(try SCAddressXDR(accountId: topLevelKeyPair.accountId)),
        SCValXDR.u32(1)
    ]
)
guard case .success(let account) = await server.getAccount(accountId: sourceKeyPair.accountId) else {
    throw StellarSDKError.invalidArgument(message: "Could not load the source account")
}
let transaction = try Transaction(
    sourceAccount: account,
    operations: [invokeOp],
    memo: nil
)
let simEnum = await server.simulateTransaction(
    simulateTxRequest: SimulateTransactionRequest(transaction: transaction)
)
guard case .success(let sim) = simEnum else {
    throw StellarSDKError.invalidArgument(message: "Transaction simulation failed")
}

// The top-level account is not the transaction source, so simulation returns address
// credentials for it. A protocol-27 RPC returns an ADDRESS_V2 entry by default;
// withDelegates also accepts a legacy ADDRESS entry.
guard let entry = sim.sorobanAuth?.first(where: {
    $0.credentials.addressCredentials?.address.accountId == topLevelKeyPair.accountId
}) else {
    throw StellarSDKError.invalidArgument(message: "Simulation returned no address credentials for the top-level account")
}

// Latest ledger, used to set the signature expiration
guard case .success(let latestLedger) = await server.getLatestLedger() else {
    throw StellarSDKError.invalidArgument(message: "Could not load the latest ledger")
}

// Build the WITH_DELEGATES entry; the builder sorts delegate arrays and
// resets the top-level signature to void
var delegated = try SorobanAuthorizationEntryXDR.withDelegates(
    entry: entry,
    delegates: [
        SorobanDelegateDescriptor(address: delegateKeyPair.accountId)
    ],
    expirationLedger: latestLedger.sequence + 100
)

// Top-level signer: the top-level address is an account, which authenticates
// with its own signature.
// When one node needs multiple classical (G-address) signatures, add them in
// ascending public-key order -- the host requires that order and the SDK
// appends signatures in the order you call sign.
try delegated.sign(signer: topLevelKeyPair, network: Network.testnet)

// Delegate signer: forAddress routes the signature into the matching node
try delegated.sign(
    signer: delegateKeyPair,
    network: Network.testnet,
    forAddress: delegateKeyPair.accountId
)

transaction.setSorobanAuth(auth: [delegated])

// Re-simulate in enforcing mode before submitting. The first (recording) simulation does not
// run the authorizing account's __check_auth, so it understates the resource fee and — for a
// custom (contract) account whose __check_auth reads storage or calls into delegates — omits the
// footprint entries that authorization touches. Re-simulate with the signed entry attached and
// authMode "enforce", then apply the returned data, keeping the signed auth:
//   let reEnum = await server.simulateTransaction(
//       simulateTxRequest: SimulateTransactionRequest(transaction: transaction, authMode: "enforce"))
//   guard case .success(let reSim) = reEnum, let txData = reSim.transactionData else { return }
//   transaction.setSorobanTransactionData(data: txData)
//   if let fee = reSim.minResourceFee { transaction.addResourceFee(resourceFee: fee) }
//   transaction.setSorobanAuth(auth: [delegated])
```

`SorobanDelegateDescriptor` supports nesting via `nestedDelegates` and accepts a pre-built `signature` (default `.void`) for nodes signed externally, such as contract addresses. `forAddress` matches every node in the tree (top-level or delegate, depth-first) and throws when no node matches. Delegate addresses and `forAddress` targets are account (`G...`) or contract (`C...`) addresses too, and a muxed address (`M...` or `W...`) throws `StellarSDKError.invalidArgument`.

## Type Conversions

Convert between Swift native types and Soroban XDR values.

### Creating SCValXDR

Create XDR values manually for contract arguments.

#### Primitives

Basic data types like numbers, booleans, and strings.

```swift
import stellarsdk
import Foundation

let boolVal = SCValXDR.bool(true)
let u32Val = SCValXDR.u32(42)
let i32Val = SCValXDR.i32(-42)
let u64Val = SCValXDR.u64(1_000_000)
let i64Val = SCValXDR.i64(-1_000_000)
let stringVal = SCValXDR.string("Hello")
let symbolVal = SCValXDR.symbol("transfer")
let bytesVal = SCValXDR.bytes(Data([0xDE, 0xAD, 0xBE, 0xEF]))
let voidVal = SCValXDR.void
```

#### Big Integers (128/256-bit)

Handle integers that exceed Swift's native integer range using hi/lo parts.

```swift
import stellarsdk

// 128-bit using hi/lo parts
let u128Val = SCValXDR.u128(UInt128PartsXDR(hi: 0, lo: 1000))
let i128Val = SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 1000))

// 256-bit using four 64-bit parts
let u256Val = SCValXDR.u256(UInt256PartsXDR(hiHi: 0, hiLo: 0, loHi: 0, loLo: 1000))
let i256Val = SCValXDR.i256(Int256PartsXDR(hiHi: 0, hiLo: 0, loHi: 0, loLo: 1000))

// For large values, use ContractSpec.nativeToXdrSCVal with a String:
let spec = ContractSpec(entries: [])
let largeU128 = try spec.nativeToXdrSCVal(
    val: "340282366920938463463374607431768211455",
    ty: SCSpecTypeDefXDR.u128
)
```

#### Addresses

Account, contract, and muxed contract addresses for referencing entities on the network.

```swift
import stellarsdk

// Account address (G...)
let account = SCValXDR.address(try SCAddressXDR(accountId: "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ"))

// Contract address (C...)
let contract = SCValXDR.address(try SCAddressXDR(contractId: "CB3FU6M3TOAGRBLN5WDLXL6A7VR5SSRGULMXQQOABNMPS25YRJ4CN5VV"))

// Muxed contract address (W...), for a MuxedAddress parameter
let muxedContract = SCValXDR.address(try SCAddressXDR(muxedContractId: "WA3D5KRYM6CB7OWQ6TWYRR3Z4T7GNZLKERYNZGGA5SOAOPIFY6YQGAAAAAAAAAPCIA6IG"))

// The same muxed contract address from its contract ID and 64-bit ID
let sameMuxedContract = SCValXDR.address(try SCAddressXDR(contractId: "CA3D5KRYM6CB7OWQ6TWYRR3Z4T7GNZLKERYNZGGA5SOAOPIFY6YQGAXE", id: 123456))
```

#### Collections

Arrays (vectors) and key-value pairs (maps) for structured data.

```swift
import stellarsdk

// Vector (array)
let vec = SCValXDR.vec([
    SCValXDR.symbol("a"),
    SCValXDR.symbol("b"),
])

// Map (key-value pairs). The host requires the keys in its ScMap key order;
// SCValXDR.sortedMap(_:) sorts entries into it.
let map = SCValXDR.map([
    SCMapEntryXDR(key: SCValXDR.symbol("age"), val: SCValXDR.u32(30)),
    SCMapEntryXDR(key: SCValXDR.symbol("name"), val: SCValXDR.string("Alice")),
])
```

### Using ContractSpec

Auto-convert native Swift values based on the contract specification. The spec is loaded from the contract and knows the expected types.

```swift
import stellarsdk

// client: a SorobanClient for the deployed contract (see above)
let spec = client.getContractSpec()

// Convert function arguments (uses spec to determine types)
let args = try spec.funcArgsToXdrSCValues(name: "swap", args: [
    "a": "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ",        // Auto-converts to Address
    "b": "GCZHXL5HXQX5ABDM26LHYRCQZ5OJFHLOPLZX47WEBP3V2PF5AVFK2A5D",
    "token_a": "CAQFZ2FHCOA3QLPDVU3XO44TM5TSTLRA7Q47FQADE53UUCJDODNTQIWP", // Contract address
    "token_b": "CBUXFDH3BH5VJKHZMBAR7LEILDY37SKZ7OCAQ7OIWBQANQUBQNPZ6PKG",
    "amount_a": 1000,         // Auto-converts to i128
    "min_b_for_a": 450,
    "amount_b": 500,
    "min_a_for_b": 950,
])

// Explore contract functions
let functions = spec.funcs()
let swapFunc = spec.getFunc(name: "swap")
```

An `Address` parameter takes a `G...` or `C...` strkey or an account or contract `SCAddressXDR`. A `MuxedAddress` parameter also takes `M...` and `W...` strkeys and the matching `SCAddressXDR` values. Any other address kind, a malformed string, an address that does not encode, and any other value type throw `ContractSpecError.invalidType`. For an address parameter, a prebuilt `SCValXDR` passes through unchanged, and `nil` is accepted only for void and option types.

### Advanced Type Conversions

For low-level control, use `nativeToXdrSCVal()` with explicit type definitions.

#### Void and Option (Nullable)

Empty values and nullable types for optional data.

```swift
import stellarsdk

// Void
let voidVal = try spec.nativeToXdrSCVal(val: nil, ty: SCSpecTypeDefXDR.void)

// Option (nullable) - returns string or void
let optionType = SCSpecTypeDefXDR.option(
    SCSpecTypeOptionXDR(valueType: SCSpecTypeDefXDR.string)
)
let strVal = try spec.nativeToXdrSCVal(val: "a string", ty: optionType)  // String value
let noneVal = try spec.nativeToXdrSCVal(val: nil, ty: optionType)        // Void (none)
```

#### Vectors with Element Type

Strongly-typed arrays where all elements share the same type.

```swift
import stellarsdk

let vecType = SCSpecTypeDefXDR.vec(
    SCSpecTypeVecXDR(elementType: SCSpecTypeDefXDR.symbol)
)
let val = try spec.nativeToXdrSCVal(val: ["a", "b", "c"], ty: vecType)
```

#### Maps with Key/Value Types

Strongly-typed key-value mappings with specific types for keys and values.

```swift
import stellarsdk

// spec: the contract's spec, obtained from the client
let mapType = SCSpecTypeMapXDR(
    keyType: SCSpecTypeDefXDR.string,
    valueType: SCSpecTypeDefXDR.address
)
let mapTypeDef = SCSpecTypeDefXDR.map(mapType)
let val = try spec.nativeToXdrSCVal(val: [
    "alice": "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ",
    "bob": "GCZHXL5HXQX5ABDM26LHYRCQZ5OJFHLOPLZX47WEBP3V2PF5AVFK2A5D",
], ty: mapTypeDef)
```

`ContractSpec` emits the entries in the host's key order and throws `StellarSDKError.invalidArgument` when two keys convert to values that are equal in that order.

#### Tuples

Fixed-size collections of values where each position has a specific type.

```swift
import stellarsdk

let tupleType = SCSpecTypeTupleXDR(valueTypes: [
    SCSpecTypeDefXDR.string,
    SCSpecTypeDefXDR.bool,
    SCSpecTypeDefXDR.u32,
])
let tupleTypeDef = SCSpecTypeDefXDR.tuple(tupleType)
let val = try spec.nativeToXdrSCVal(val: ["hello", true, 42], ty: tupleTypeDef)
```

#### Bytes and BytesN

Binary data of variable or fixed length for hashes, keys, and raw data.

```swift
import stellarsdk
import Foundation

// spec: the contract's spec, obtained from the client
// Variable-length bytes
let val = try spec.nativeToXdrSCVal(val: Data(count: 32), ty: SCSpecTypeDefXDR.bytes)

// Fixed-length bytes (e.g., 32 bytes for a hash)
let fixedType = SCSpecTypeDefXDR.bytesN(SCSpecTypeBytesNXDR(n: 32))
let fixedVal = try spec.nativeToXdrSCVal(val: Data(count: 32), ty: fixedType)
```

A `bytesN` value must hold exactly the declared number of bytes, counted in UTF-8 for a `String`; another length throws `ContractSpecError.invalidType` naming both lengths.

#### User-Defined Types (Enum, Struct, Union)

**Enum** -- pass the integer value:

```swift
import stellarsdk

let enumType = SCSpecTypeDefXDR.udt(SCSpecTypeUDTXDR(name: "MyEnum"))
let val = try spec.nativeToXdrSCVal(val: 2, ty: enumType) // Enum case with value 2
```

**Struct** -- pass a dictionary:

```swift
import stellarsdk

let structType = SCSpecTypeDefXDR.udt(SCSpecTypeUDTXDR(name: "MyStruct"))
let val = try spec.nativeToXdrSCVal(val: [
    "field1": 100,
    "field2": "hello",
    "field3": true,
] as [String: Any], ty: structType)
```

A struct with named fields becomes a map whose entries follow the host's key order.

**Union** -- use `NativeUnionVal`:

```swift
import stellarsdk

let unionType = SCSpecTypeDefXDR.udt(SCSpecTypeUDTXDR(name: "MyUnion"))

// Void case (no values)
let val = try spec.nativeToXdrSCVal(val: NativeUnionVal(tag: "voidCase"), ty: unionType)

// Tuple case (with values)
let tupleVal = try spec.nativeToXdrSCVal(
    val: NativeUnionVal(tag: "tupleCase", values: ["hello", 42]),
    ty: unionType
)
```

### Reading Return Values

Access return values by their XDR type.

```swift
import stellarsdk

let result = try await client.invokeMethod(name: "get_data", args: [])

// Direct types (no unwrapping needed)
let name = result.string
let symbol = result.symbol
let flag = result.bool

// Numeric values
let count = result.u32
let bigVal = result.i64

// i128 extraction (common for token balances)
if let i128 = result.i128 {
    let hi = i128.hi
    let lo = i128.lo
    // Or use the convenience string representation
    let valueString = result.i128String
}

// Iterate vector elements
if let vec = result.vec {
    for item in vec {
        print(item.symbol ?? "")
    }
}

// Access map entries
if let map = result.map {
    for entry in map {
        print("\(entry.key.symbol ?? ""): \(entry.val.string ?? "")")
    }
}
```

#### Converting to Native Swift Values

`toNative()` walks a returned value and hands back native Swift values. It is opt-in: `SorobanClient`, simulation results and transaction responses keep giving you `SCValXDR`, and you call `toNative()` where native values read better than per-arm unwrapping. The method never throws, so every value produces a result.

| SCValXDR arm | Native result |
|---|---|
| `bool` | `Bool` |
| `void` | `nil` |
| `u32`, `i32`, `u64`, `i64` | `UInt32`, `Int32`, `UInt64`, `Int64` |
| `timepoint`, `duration` | `UInt64` |
| `u128`, `i128`, `u256`, `i256` | decimal `String` |
| `bytes` | `Data` |
| `string` | `String` for valid UTF-8; otherwise the original `SCValXDR` |
| `symbol` | `String` |
| `address` | strkey `String` (`G`, `M`, `C`, `B`, `L` or `W`) via `SCAddressXDR.toStrKey()` |
| `vec` | `[Any?]`, element order preserved |
| `map` | `[AnyHashable: Any?]` |
| `error`, `contractInstance`, `ledgerKeyContractInstance`, `ledgerKeyNonce`, `executableTag` | the `SCValXDR` itself |

Integers keep their exact width, so a `u64` above `Int.max` survives the conversion. The 128 and 256 bit arms come as decimal strings; cast them to `String`, not to a number. Addresses come as the strkey that Soroban tooling speaks, and the raw `SCAddressXDR` stays reachable through the `address` accessor.

Where no native representation exists, the conversion hands the value back unchanged, and `is SCValXDR` tells you that happened. This includes the five fallback arms, strings with invalid UTF-8, addresses without a strkey encoding, and maps without a dictionary representation.

**Map keys.** A map converts as a whole or not at all. Keys take the same conversion as values wherever Swift's `Hashable` allows it. Symbols and valid UTF-8 strings become `String`. The fixed width integers keep their width, and 128 and 256 bit keys become decimal strings. Byte keys stay `Data`, and address keys become their strkey. A `void`, `vec` or `map` key has no dictionary counterpart, and neither has a key of one of the five fallback arms. A string key with invalid UTF-8 also has no dictionary counterpart. Such a key leaves the whole map as the `SCValXDR` itself.

The second thing that leaves a map unconverted is a pair of keys that turn out equal. Dictionary keys compare as `AnyHashable`, which reads the fixed width integers as one number: a `u32` key `5` and a `u64` key `5` are the same key, so a map carrying both falls back. The same holds for a 128 or 256 bit key and a `symbol` of the same digits, since the wide integer key is its decimal string. `Bool` takes no part in the numeric reading, so a `bool` key `true` and a `u32` key `1` are two keys and the map converts.

A fallback stays local: an enclosing vec or map still converts, with the problematic map sitting inside it as an `SCValXDR`.

Swift dictionaries carry no order, so the entry order of a `map` is not preserved. Read the entries of the `SCValXDR` itself when the order matters.

```swift
import stellarsdk

// A u64 above Int.max keeps its value: the result is a UInt64.
let balance = SCValXDR.u64(18446744073709551615)
if let nativeBalance = balance.toNative() as? UInt64 {
    print(nativeBalance)  // 18446744073709551615
}

// A map with symbol keys becomes a dictionary. Look an entry up by its key and
// cast it to the type the conversion gives. The host requires the keys in its
// ScMap key order; SCValXDR.sortedMap(_:) sorts entries into it.
let record = SCValXDR.map([
    SCMapEntryXDR(key: SCValXDR.symbol("age"), val: SCValXDR.u32(30)),
    SCMapEntryXDR(key: SCValXDR.symbol("amount"),
                  val: try! SCValXDR.i128(stringValue: "170141183460469231731687303715884105727")),
    SCMapEntryXDR(key: SCValXDR.symbol("name"), val: SCValXDR.string("Alice")),
])
if let fields = record.toNative() as? [AnyHashable: Any?] {
    print(fields.count)                       // 3
    print(fields["name"] as? String ?? "")    // Alice
    print(fields["age"] as? UInt32 ?? 0)      // 30
    // A 128 or 256 bit value comes as its decimal string.
    print(fields["amount"] as? String ?? "")  // 170141183460469231731687303715884105727
}

// A key with no Swift dictionary counterpart, here a vec, leaves the whole map
// unconverted: the result is the SCValXDR itself.
let byVecKey = SCValXDR.map([
    SCMapEntryXDR(key: SCValXDR.vec([SCValXDR.u32(1)]), val: SCValXDR.u32(2)),
])
let converted = byVecKey.toNative()
print(converted is SCValXDR)  // true
```

## Events

Query contract events emitted during execution. Useful for tracking transfers, state changes, and other contract activity.

### Basic Event Query

Query events starting from a specific ledger.

```swift
import stellarsdk

let server = SorobanServer(endpoint: "https://soroban-testnet.stellar.org")

// Get events starting 1000 ledgers back
guard case .success(let latest) = await server.getLatestLedger() else {
    throw StellarSDKError.invalidArgument(message: "Could not load the latest ledger")
}
let eventsResponse = await server.getEvents(startLedger: Int(latest.sequence) - 1000)

switch eventsResponse {
case .success(let result):
    for event in result.events {
        print("Ledger: \(event.ledger)")
        print("Contract: \(event.contractId)")
        print("Type: \(event.type)")
    }
case .failure(let error):
    print("Error: \(error)")
}
```

### Filtering by Contract and Topic

Filter events by contract ID and topic values.

```swift
import stellarsdk

let server = SorobanServer(endpoint: "https://soroban-testnet.stellar.org")

let contractId = "CB3FU6M3TOAGRBLN5WDLXL6A7VR5SSRGULMXQQOABNMPS25YRJ4CN5VV" // example contract id — use your deployed contract's id

// Filter: "transfer" as first topic, any further topics
let topicFilter = TopicFilter(segmentMatchers: [
    SCValXDR.symbol("transfer").xdrEncoded!,
    "**", // Wildcard for all further topics
])

let filter = EventFilter(
    type: "contract",
    contractIds: [contractId],
    topics: [topicFilter]
)

// Start 1000 ledgers back
guard case .success(let latest) = await server.getLatestLedger() else {
    throw StellarSDKError.invalidArgument(message: "Could not load the latest ledger")
}
let eventsResponse = await server.getEvents(
    startLedger: Int(latest.sequence) - 1000,
    eventFilters: [filter]
)

switch eventsResponse {
case .success(let result):
    for event in result.events {
        print("Ledger: \(event.ledger)")
    }
case .failure(let error):
    print("Error: \(error)")
}
```

## Error Handling

Handle errors at different stages: client creation, simulation, and transaction submission.

### Debug Logging

Enable logging to diagnose issues.

```swift
import stellarsdk

let client = try await SorobanClient.forClientOptions(
    options: ClientOptions(
        sourceAccountKeyPair: try KeyPair(secretSeed: secretSeed), // secretSeed: your funded account's secret seed ("S...")
        contractId: "CB3FU6M3TOAGRBLN5WDLXL6A7VR5SSRGULMXQQOABNMPS25YRJ4CN5VV", // example contract id — use your deployed contract's id
        network: Network.testnet,
        rpcUrl: "https://soroban-testnet.stellar.org",
        enableServerLogging: true // Debug JSON-RPC requests/responses
    )
)
```

### Method Not Found

Handle invalid method names or arguments.

```swift
import stellarsdk

do {
    let tx = try await client.buildInvokeMethodTx(
        name: "nonexistent",
        args: []
    )
} catch {
    print("Error: \(error)")
}
```

### Simulation Errors

`buildInvokeMethodTx` simulates the call and throws `AssembledTransactionError.simulationFailed` when the simulation fails. The error's `reportedContractError` holds the contract error code, if the simulation reports one.

```swift
import stellarsdk

let tx: AssembledTransaction
do {
    tx = try await client.buildInvokeMethodTx(
        name: "my_method",
        args: []
    )
} catch let error as AssembledTransactionError {
    guard case .simulationFailed(let message) = error else { throw error }
    print("Simulation failed: \(message)")
    if let reported = error.reportedContractError {
        print("Contract error code: \(reported.code)")
    }
    throw error
}
```

### Transaction Failures

Handle failures after submission.

```swift
import stellarsdk

do {
    let response = try await tx.signAndSend()

    if response.status == GetTransactionResponse.STATUS_FAILED {
        print("Transaction failed: \(response.resultXdr ?? "unknown")")
    } else if response.status == GetTransactionResponse.STATUS_SUCCESS {
        print("Success!")
    }
} catch {
    print("Submission error: \(error)")
}
```

### Auto-Restore Expired State

Automatically restore expired contract state before invocation.

```swift
import stellarsdk

// If contract state has expired, restore it automatically
let result = try await client.invokeMethod(
    name: "my_method",
    args: [],
    methodOptions: MethodOptions(restore: true)
)
```

## Contract Bindings

Generate type-safe Swift classes from contract specifications. This provides IDE autocompletion and compile-time type checking.

### Generate Bindings

Use [stellar-contract-bindings](https://github.com/lightsail-network/stellar-contract-bindings) to generate Swift classes:

```bash
pip install stellar-contract-bindings

stellar-contract-bindings swift \
  --contract-id YOUR_CONTRACT_ID \
  --rpc-url https://soroban-testnet.stellar.org \
  --output ./generated \
  --class-name TokenClient
```

Or use the [web interface](https://stellar-contract-bindings.fly.dev/).

### Use Generated Client

The generated client provides type-safe method calls with native Swift types.

```swift
import stellarsdk
// import your generated bindings — TokenClient below is produced by the bindings generator

let clientOptions = ClientOptions(
    sourceAccountKeyPair: try KeyPair(secretSeed: secretSeed), // secretSeed: your funded account's secret seed ("S...")
    contractId: "CAQFZ2FHCOA3QLPDVU3XO44TM5TSTLRA7Q47FQADE53UUCJDODNTQIWP", // the token contract
    network: Network.testnet,
    rpcUrl: "https://soroban-testnet.stellar.org"
)
let tokenClient = try await TokenClient.forClientOptions(options: clientOptions)

// Type-safe calls with native Swift types
let balance = try await tokenClient.balance(id: try SCAddressXDR(accountId: "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ"))
let mintTx = try await tokenClient.buildMintTx(
    to: try SCAddressXDR(accountId: "GCZHXL5HXQX5ABDM26LHYRCQZ5OJFHLOPLZX47WEBP3V2PF5AVFK2A5D"),
    amount: "1000"
)
```

## Low-Level Operations

Manual operations for custom workflows requiring full control over the transaction process.

### Upload WASM

Upload contract bytecode to the network. Returns a WASM hash for deployment.

```swift
import stellarsdk
import Foundation

let keyPair = try KeyPair(secretSeed: secretSeed) // secretSeed: your funded testnet account's secret seed ("S...")
let server = SorobanServer(endpoint: "https://soroban-testnet.stellar.org")

// Build upload operation
let wasmData = try Data(contentsOf: URL(fileURLWithPath: "/path/to/contract.wasm"))
let uploadOp = try InvokeHostFunctionOperation.forUploadingContractWasm(
    contractCode: wasmData
)

// Load account for sequence number
let accountEnum = await server.getAccount(accountId: keyPair.accountId)
guard case .success(let account) = accountEnum else {
    throw StellarSDKError.invalidArgument(message: "Could not load the source account")
}

// Build and simulate transaction
let transaction = try Transaction(
    sourceAccount: account,
    operations: [uploadOp],
    memo: nil
)

let simEnum = await server.simulateTransaction(
    simulateTxRequest: SimulateTransactionRequest(transaction: transaction)
)
guard case .success(let sim) = simEnum else {
    throw StellarSDKError.invalidArgument(message: "Transaction simulation failed")
}

if let txData = sim.transactionData {
    transaction.setSorobanTransactionData(data: txData)
}
if let minFee = sim.minResourceFee {
    transaction.addResourceFee(resourceFee: minFee)
}
try transaction.sign(keyPair: keyPair, network: Network.testnet)

// Submit
let sendEnum = await server.sendTransaction(transaction: transaction)
guard case .success(let sendResponse) = sendEnum else {
    throw StellarSDKError.invalidArgument(message: "Transaction submission failed")
}

// Poll for result
var status = GetTransactionResponse.STATUS_NOT_FOUND
while status == GetTransactionResponse.STATUS_NOT_FOUND {
    try await Task.sleep(nanoseconds: 3_000_000_000)
    let txEnum = await server.getTransaction(transactionHash: sendResponse.transactionId)
    if case .success(let txResponse) = txEnum {
        status = txResponse.status
        if status == GetTransactionResponse.STATUS_SUCCESS {
            let wasmHash = txResponse.wasmId
        }
    }
}
```

### Create Contract Instance

Deploy a contract instance from an uploaded WASM hash.

```swift
import stellarsdk

let sourceAddress = try SCAddressXDR(accountId: keyPair.accountId)
let createOp = try InvokeHostFunctionOperation.forCreatingContract(
    wasmId: wasmHash,
    address: sourceAddress
)

// Build, simulate, set auth, sign, and send
let accountEnum = await server.getAccount(accountId: keyPair.accountId)
guard case .success(let account) = accountEnum else { return }

let transaction = try Transaction(
    sourceAccount: account,
    operations: [createOp],
    memo: nil
)

let simEnum = await server.simulateTransaction(
    simulateTxRequest: SimulateTransactionRequest(transaction: transaction)
)
guard case .success(let sim) = simEnum else { return }

if let txData = sim.transactionData {
    transaction.setSorobanTransactionData(data: txData)
}
transaction.setSorobanAuth(auth: sim.sorobanAuth)
if let minFee = sim.minResourceFee {
    transaction.addResourceFee(resourceFee: minFee)
}
try transaction.sign(keyPair: keyPair, network: Network.testnet)

let sendEnum = await server.sendTransaction(transaction: transaction)
```

### Create Contract with Constructor (Protocol 22+)

Deploy contracts that have constructors.

```swift
import stellarsdk

let sourceAddress = try SCAddressXDR(accountId: keyPair.accountId)
let createOp = try InvokeHostFunctionOperation.forCreatingContractWithConstructor(
    wasmId: wasmHash,
    address: sourceAddress,
    constructorArguments: [SCValXDR.symbol("MyToken"), SCValXDR.u32(8)]
)

// Build, simulate, sign, and send (same pattern)
```

### Invoke Contract (Low-Level)

Invoke a contract method without using SorobanClient.

```swift
import stellarsdk

let invokeOp = try InvokeHostFunctionOperation.forInvokingContract(
    contractId: contractId,
    functionName: "hello",
    functionArguments: [SCValXDR.symbol("World")]
)

// Build transaction
let accountEnum = await server.getAccount(accountId: keyPair.accountId)
guard case .success(let account) = accountEnum else { return }

let transaction = try Transaction(
    sourceAccount: account,
    operations: [invokeOp],
    memo: nil
)

// Simulate to get resource requirements
let simEnum = await server.simulateTransaction(
    simulateTxRequest: SimulateTransactionRequest(transaction: transaction)
)
guard case .success(let sim) = simEnum else { return }

if let txData = sim.transactionData {
    transaction.setSorobanTransactionData(data: txData)
}
if let minFee = sim.minResourceFee {
    transaction.addResourceFee(resourceFee: minFee)
}
try transaction.sign(keyPair: keyPair, network: Network.testnet)

// Submit and poll for result
let sendEnum = await server.sendTransaction(transaction: transaction)
// Poll getTransaction until success, then get result:
// let result = txResponse.resultValue
```

### Deploy Stellar Asset Contract (SAC)

Wrap a classic Stellar asset as a Soroban token contract. The protocol requires a `FROM_ASSET` contract ID preimage, so SAC deployment uses `InvokeHostFunctionOperation.forDeploySACWithAsset` with the asset to wrap.

```swift
import stellarsdk

let usdcIssuer = try KeyPair(accountId: "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ") // the asset issuer's account id
let usdcAsset = Asset(type: AssetType.ASSET_TYPE_CREDIT_ALPHANUM4, code: "USDC", issuer: usdcIssuer)!

let sacOp = try InvokeHostFunctionOperation.forDeploySACWithAsset(asset: usdcAsset)

// Build, simulate, sign, and send
```

### Direct Authorization Signing

For advanced auth workflows, sign authorization entries directly.

```swift
import stellarsdk

// Get auth entries from simulation
let auth = sim.sorobanAuth

let latestLedgerEnum = await server.getLatestLedger()
guard case .success(let latestLedger) = latestLedgerEnum else { return }

if var authEntries = auth {
    for i in 0..<authEntries.count {
        // Sign the entry. The expiration (~50 seconds at 5s/ledger) is stamped
        // into the credentials before the signature payload is hashed.
        try authEntries[i].sign(
            signer: signerKeyPair,
            network: Network.testnet,
            signatureExpirationLedger: latestLedger.sequence + 10
        )
    }

    // Set signed auth on transaction
    transaction.setSorobanAuth(auth: authEntries)
}
```

`sign` supports all three address-credential arms (`ADDRESS`, `ADDRESS_V2`, `ADDRESS_WITH_DELEGATES`) and preserves the arm on write-back. See [Protocol 27 Credentials](#protocol-27-credentials-cap-71) for the V2 and delegated variants.

> **Tip**: Contract IDs must be C-prefixed strkey format.

## Contract Parser

Parse contract bytecode to access specifications (SEP-48), metadata (SEP-46), the SEPs a contract declares (SEP-47), and environment information without deploying.

### Parse from Bytecode

Parse a local WASM file directly.

```swift
import stellarsdk
import Foundation

let bytecode = try Data(contentsOf: URL(fileURLWithPath: "/path/to/contract.wasm"))
let contractInfo = try SorobanContractParser.parseContractByteCode(byteCode: bytecode)

// Contract spec (functions, structs, unions)
for entry in contractInfo.specEntries {
    print(entry)
}

// Contract meta (arbitrary metadata as key-value pairs)
let meta = contractInfo.metaEntries

// SEP numbers declared in the contract's "sep" meta entries
let supportedSeps = contractInfo.supportedSeps
```

### Parse from Network

Load and parse contract info from a deployed contract. A contract created from a CAP-85
external reference (Protocol 28) is resolved automatically.

```swift
import stellarsdk

let server = SorobanServer(endpoint: "https://soroban-testnet.stellar.org")

// By contract ID
let infoEnum = await server.getContractInfoForContractId(contractId: "CB3FU6M3TOAGRBLN5WDLXL6A7VR5SSRGULMXQQOABNMPS25YRJ4CN5VV") // example contract id — use your deployed contract's id

// By WASM ID
let wasmId = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef" // example wasm hash
let infoEnum2 = await server.getContractInfoForWasmId(wasmId: wasmId)

switch infoEnum {
case .success(let contractInfo):
    // Use ContractSpec for type conversions
    let spec = ContractSpec(entries: contractInfo.specEntries)
    let functions = spec.funcs()

    for func_ in functions {
        print("Function: \(func_.name)")
    }
case .rpcFailure(let error):
    print("RPC error: \(error)")
case .parsingFailure(let error):
    print("Parsing error: \(error)")
}
```

## Further Reading

- [SorobanClientTest.swift](https://github.com/Soneso/stellar-ios-mac-sdk/blob/master/stellarsdk/stellarsdkIntegrationTests/soroban/SorobanClientTest.swift) -- High-level API tests
- [Soroban Docs](https://developers.stellar.org/docs/smart-contracts) -- Protocol details
- [Soroban Examples](https://github.com/stellar/soroban-examples) -- Official example contracts
- [RPC API Reference](https://developers.stellar.org/docs/data/rpc/api-reference) -- Soroban RPC methods
- [SEP Protocols](sep/README.md) -- Stellar Ecosystem Proposals

---

**Navigation:** [← SDK Usage](sdk-usage.md) | [SEP Protocols →](sep/README.md)
