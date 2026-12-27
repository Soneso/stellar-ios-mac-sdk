//
//  SorobanTestSupport.swift
//  stellarsdkIntegrationTests
//
//  Created by Soneso on 26.12.26.
//  Copyright © 2026 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

let testnetRpcUrl = "https://soroban-testnet.stellar.org"

/// The reason an RPC request, a simulation, a transaction or a read did not give what a test asked
/// for. A test that lets it propagate fails with `description`, one line without the response.
enum SorobanTestError: LocalizedError, CustomStringConvertible {
    case request(SorobanRpcRequestError)
    case contractCode(SorobanContractParserError)
    case missingWasm(name: String)
    case simulation(message: String)
    case transaction(message: String)
    case notServed(message: String)

    var description: String {
        switch self {
        case .request(let error):
            return error.summary
        case .contractCode(let error):
            return "The contract code does not parse: \(error)"
        case .missingWasm(let name):
            return "The test bundle has no file \(name).wasm"
        case .simulation(let message):
            return "The simulation reports: \(oneLine(message))"
        case .transaction(let message), .notServed(let message):
            return message
        }
    }

    var errorDescription: String? {
        return description
    }
}

/// The start of a message as one line. A message can hold an event log or the page of a proxy.
private func oneLine(_ message: String) -> String {
    return String(message.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(300))
}

private extension SorobanRpcRequestError {
    var summary: String {
        switch self {
        case .requestFailed(let message):
            return "requestFailed: \(oneLine(message))"
        case .errorResponse(let error):
            return "errorResponse \(error.code): \(oneLine(error.message ?? "no message"))"
        case .parsingResponseFailed(let message, _):
            return "parsingResponseFailed: \(oneLine(message))"
        }
    }
}

// MARK: - Results

// Each `get()` returns the value of an RPC result or throws `SorobanTestError`.

extension GetHealthResponseEnum {
    func get() throws -> GetHealthResponse {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw SorobanTestError.request(error)
        }
    }
}

extension GetNetworkResponseEnum {
    func get() throws -> GetNetworkResponse {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw SorobanTestError.request(error)
        }
    }
}

extension GetFeeStatsResponseEnum {
    func get() throws -> GetFeeStatsResponse {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw SorobanTestError.request(error)
        }
    }
}

extension GetVersionInfoResponseEnum {
    func get() throws -> GetVersionInfoResponse {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw SorobanTestError.request(error)
        }
    }
}

extension GetLatestLedgerResponseEnum {
    func get() throws -> GetLatestLedgerResponse {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw SorobanTestError.request(error)
        }
    }
}

extension GetLedgersResponseEnum {
    func get() throws -> GetLedgersResponse {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw SorobanTestError.request(error)
        }
    }
}

extension GetLedgerEntriesResponseEnum {
    func get() throws -> GetLedgerEntriesResponse {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw SorobanTestError.request(error)
        }
    }
}

extension GetContractDataResponseEnum {
    func get() throws -> LedgerEntry {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw SorobanTestError.request(error)
        }
    }
}

extension GetContractCodeResponseEnum {
    func get() throws -> ContractCodeEntryXDR {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw SorobanTestError.request(error)
        }
    }
}

extension GetContractInfoEnum {
    func get() throws -> SorobanContractInfo {
        switch self {
        case .success(let response): return response
        case .parsingFailure(let error): throw SorobanTestError.contractCode(error)
        case .rpcFailure(let error): throw SorobanTestError.request(error)
        }
    }
}

extension GetExternalRefWasmHashResponseEnum {
    func get() throws -> Data {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw SorobanTestError.request(error)
        }
    }
}

extension GetAccountResponseEnum {
    func get() throws -> Account {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw SorobanTestError.request(error)
        }
    }
}

extension SimulateTransactionResponseEnum {
    func get() throws -> SimulateTransactionResponse {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw SorobanTestError.request(error)
        }
    }
}

extension SendTransactionResponseEnum {
    func get() throws -> SendTransactionResponse {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw SorobanTestError.request(error)
        }
    }
}

extension GetTransactionResponseEnum {
    func get() throws -> GetTransactionResponse {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw SorobanTestError.request(error)
        }
    }
}

extension GetTransactionsResponseEnum {
    func get() throws -> GetTransactionsResponse {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw SorobanTestError.request(error)
        }
    }
}

extension GetEventsResponseEnum {
    func get() throws -> GetEventsResponse {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw SorobanTestError.request(error)
        }
    }
}

// MARK: - Contract code

/// 32 random bytes, the size of a salt and of a hash.
func randomBytes32() -> Data {
    return Data((0..<32).map { _ in UInt8.random(in: .min ... .max) })
}

/// The code of the test contract in the file `name`.wasm.
func contractWasm(_ name: String) throws -> Data {
    guard let url = Bundle.module.url(forResource: name, withExtension: "wasm") else {
        throw SorobanTestError.missingWasm(name: name)
    }
    return try Data(contentsOf: url)
}

/// The code of a test contract with a random custom section at its end. The network stores code by
/// its hash, so it does not have this code yet.
func newContractWasm(_ name: String) throws -> Data {
    let customSectionId: UInt8 = 0
    let sectionName = Data("test_run".utf8)
    let payload = randomBytes32()
    // WebAssembly writes sizes as unsigned LEB128, which is a single byte below 128.
    let nameSize = UInt8(sectionName.count)
    let sectionSize = UInt8(1 + sectionName.count + payload.count)
    return try contractWasm(name) + Data([customSectionId, sectionSize, nameSize]) + sectionName + payload
}

// MARK: - Contract clients

/// The options of a client on testnet whose transactions `source` signs and pays.
func testnetClientOptions(contractId: String, source: KeyPair) -> ClientOptions {
    return ClientOptions(sourceAccountKeyPair: source, contractId: contractId, network: .testnet, rpcUrl: testnetRpcUrl)
}

struct SharedContract {
    let contractId: String
    let deployer: KeyPair
}

extension SorobanServer {

    /// Installs the code of a test contract with `source` and returns its hash. The next transaction
    /// of `source` can follow at once.
    func installContract(_ name: String, source: KeyPair) async throws -> String {
        let before = try await latestAccountState(of: source)
        let request = InstallRequest(rpcUrl: testnetRpcUrl, network: .testnet, sourceAccountKeyPair: source,
                                     wasmBytes: try contractWasm(name), enableServerLogging: false)
        // Without force the call sends nothing when the network has the code, and it does not tell.
        let wasmHash = try await SorobanClient.install(installRequest: request, force: true)
        try await awaitTransaction(of: source, after: before)
        return wasmHash
    }

    /// Installs a test contract and deploys an instance of it, both with `source`. The next
    /// transaction of `source` can follow at once.
    func deployContract(_ name: String, source: KeyPair, constructorArgs: [SCValXDR]? = nil) async throws -> SorobanClient {
        let wasmHash = try await installContract(name, source: source)
        return try await deployContract(wasmHash: wasmHash, source: source, constructorArgs: constructorArgs)
    }

    /// Deploys an instance of installed code with `source`. The next transaction of `source` can
    /// follow at once.
    func deployContract(wasmHash: String, source: KeyPair, constructorArgs: [SCValXDR]? = nil) async throws -> SorobanClient {
        let before = try await latestAccountState(of: source)
        let request = DeployRequest(rpcUrl: testnetRpcUrl, network: .testnet, sourceAccountKeyPair: source,
                                    wasmHash: wasmHash, constructorArgs: constructorArgs, enableServerLogging: false)
        let client = try await SorobanClient.deploy(deployRequest: request)
        try await awaitTransaction(of: source, after: before)
        return client
    }

    /// Deploys a test contract that the tests of a class share, with a new account. In a `static let`
    /// this happens once, for the test that asks first.
    func sharedContract(_ name: String) -> Task<SharedContract, Error> {
        return Task {
            let deployer = try await fundedKeyPair()
            let contractId = try await deployContract(name, source: deployer).contractId
            return SharedContract(contractId: contractId, deployer: deployer)
        }
    }

    /// Deploys a token contract with 8 decimals. `name` is also its symbol, and `admin` may mint it.
    func deployToken(_ name: String, admin: KeyPair) async throws -> SorobanClient {
        let adminAddress = SCValXDR.address(try SCAddressXDR(accountId: admin.accountId))
        return try await deployContract("soroban_token_contract", source: admin,
                                        constructorArgs: [adminAddress, .u32(8), .string(name), .string(name)])
    }
}

// MARK: - Token contracts

extension SorobanServer {

    /// Mints `amount` of a token to `holder` and waits until the RPC serves the ledger. The source
    /// account of `token` must be the admin of the token.
    func mint(_ amount: Int, of token: SorobanClient, to holder: KeyPair) async throws {
        let args = try token.getContractSpec().funcArgsToXdrSCValues(name: "mint", args: ["to": holder.accountId, "amount": amount])
        try await awaitSuccess(try await token.buildInvokeMethodTx(name: "mint", args: args).signAndSend())
    }
}

/// Checks the balance of an account in a token contract, in the smallest unit of the token.
func assertTokenBalance(of holder: KeyPair, in token: SorobanClient, equals expected: String,
                        file: StaticString = #filePath, line: UInt = #line) async throws {
    let args = try token.getContractSpec().funcArgsToXdrSCValues(name: "balance", args: ["id": holder.accountId])
    let balance = try await token.invokeMethod(name: "balance", args: args)
    XCTAssertEqual(balance.i128String, expected, file: file, line: line)
}

// MARK: - Accounts

/// What the RPC holds of the account entry of a transaction source.
struct AccountState {
    /// Grows by one with each transaction of the account, also with a failed one.
    let sequenceNumber: Int64
    let lastModifiedLedger: Int
}

extension SorobanServer {

    /// A new account that this server serves, and `horizon` when a test passes it.
    func fundedKeyPair(horizon: StellarSDK? = nil) async throws -> KeyPair {
        let keyPair = try KeyPair.generateRandomKeyPair()
        try await fundTestAccountAndAwaitVisibility(accountId: keyPair.accountId, horizon: horizon, rpc: self)
        return keyPair
    }

    /// The account entry of `keyPair` in the latest ledger.
    func latestAccountState(of keyPair: KeyPair) async throws -> AccountState {
        return try await accountState(of: keyPair, asOf: try await latestLedgerSequence())
    }

    /// The account entry of `keyPair` in `ledger` or a later one.
    func accountState(of keyPair: KeyPair, asOf ledger: Int) async throws -> AccountState {
        let key = LedgerKeyXDR.account(LedgerKeyAccountXDR(accountID: keyPair.publicKey))
        let response = try await ledgerEntries([try XCTUnwrap(key.xdrEncoded)], asOf: ledger)
        let entry = try XCTUnwrap(response.entries.first)
        let account = try XCTUnwrap(entry.valueXdr?.account)
        return AccountState(sequenceNumber: account.sequenceNumber, lastModifiedLedger: entry.lastModifiedLedgerSeq)
    }

    /// Waits for the transaction that an SDK call sent for `source` without returning its ledger,
    /// and returns the account entry after it. The account entry shows every transaction of its
    /// account. The entries of a contract do not show a call that writes nothing.
    ///
    /// - Parameter before: The account entry before the SDK call.
    /// - Throws: `SorobanTestError.notServed` when the account entry does not change in 60 seconds.
    @discardableResult
    func awaitTransaction(of source: KeyPair, after before: AccountState) async throws -> AccountState {
        let deadline = Date().addingTimeInterval(60)
        while true {
            let state = try await accountState(of: source, asOf: before.lastModifiedLedger + 1)
            if state.lastModifiedLedger > before.lastModifiedLedger {
                try await awaitLedger(state.lastModifiedLedger)
                return state
            }
            guard Date() < deadline else {
                throw SorobanTestError.notServed(message: "The RPC shows no transaction of \(source.accountId) after ledger \(before.lastModifiedLedger)")
            }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }
}

// MARK: - Reading after writing

extension SorobanServer {

    func latestLedgerSequence() async throws -> Int {
        return Int(try await getLatestLedger().get().sequence)
    }

    /// Waits until three answers in a row, one second apart, know `ledger`.
    ///
    /// Several RPC instances answer on testnet and take in ledgers at different times. After a
    /// single good answer the next request, such as a simulation, can still reach one that lags.
    ///
    /// - Throws: `SorobanTestError.notServed` after 60 seconds.
    func awaitLedger(_ ledger: Int) async throws {
        let requiredAnswers = 3
        let deadline = Date().addingTimeInterval(60)
        var goodAnswers = 0
        while true {
            let latest = try await latestLedgerSequence()
            goodAnswers = latest >= ledger ? goodAnswers + 1 : 0
            if goodAnswers == requiredAnswers {
                return
            }
            guard Date() < deadline else {
                throw SorobanTestError.notServed(message: "The RPC did not serve ledger \(ledger) in time, last answer: ledger \(latest)")
            }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    /// Reads ledger entries and repeats the request only while the answer is older than `ledger`.
    ///
    /// - Parameter keys: Ledger keys as base64 XDR.
    /// - Throws: `SorobanTestError.notServed` after 60 seconds.
    func ledgerEntries(_ keys: [String], asOf ledger: Int) async throws -> GetLedgerEntriesResponse {
        let deadline = Date().addingTimeInterval(60)
        while true {
            let response = try await getLedgerEntries(base64EncodedKeys: keys).get()
            if response.latestLedger >= ledger {
                return response
            }
            guard Date() < deadline else {
                throw SorobanTestError.notServed(message: "The RPC did not serve entries of ledger \(ledger) in time, last answer: ledger \(response.latestLedger)")
            }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    /// Checks that a transaction is successful, waits until the RPC serves its ledger and returns
    /// the ledger. The contract client returns the response of a failed transaction as well.
    @discardableResult
    func awaitSuccess(_ response: GetTransactionResponse) async throws -> Int {
        guard response.status == GetTransactionResponse.STATUS_SUCCESS, let ledger = response.ledger else {
            throw SorobanTestError.transaction(message: "The transaction ended with status \(response.status), result \(response.resultXdr ?? "none")")
        }
        try await awaitLedger(ledger)
        return ledger
    }

    /// Waits until the RPC serves the transaction `hash` and its ledger, and checks that the
    /// transaction is successful.
    func successfulTransaction(_ hash: String) async throws -> GetTransactionResponse {
        let response = try await pollTransaction(hash: hash, maxAttempts: 60).get()
        try await awaitSuccess(response)
        return response
    }
}

// MARK: - Transactions by hand

extension SorobanServer {

    /// An unsigned transaction with the sequence number the RPC reports.
    func buildTransaction(_ operation: stellarsdk.Operation, source: KeyPair) async throws -> Transaction {
        let account = try await getAccount(accountId: source.accountId).get()
        return try Transaction(sourceAccount: account, operations: [operation], memo: Memo.none)
    }

    /// Simulates a transaction with one Soroban operation and checks what every successful
    /// simulation holds.
    ///
    /// - Throws: `SorobanTestError.simulation` when the simulation reports an error.
    func simulate(_ request: SimulateTransactionRequest,
                  file: StaticString = #filePath, line: UInt = #line) async throws -> SimulateTransactionResponse {
        let simulation = try await simulateTransaction(simulateTxRequest: request).get()
        if let error = simulation.error {
            throw SorobanTestError.simulation(message: error)
        }
        if request.transaction.operations.first is InvokeHostFunctionOperation {
            XCTAssertEqual(simulation.results?.count, 1, file: file, line: line)
        }
        XCTAssertNotNil(simulation.footprint, file: file, line: line)
        XCTAssertGreaterThan(try XCTUnwrap(simulation.minResourceFee, file: file, line: line), 0, file: file, line: line)
        return simulation
    }

    /// Signs a prepared transaction with its source account, sends it and waits until the RPC
    /// serves its ledger.
    ///
    /// - Returns: The successful transaction.
    func signAndSend(_ transaction: Transaction, source: KeyPair,
                     file: StaticString = #filePath, line: UInt = #line) async throws -> GetTransactionResponse {
        try transaction.sign(keyPair: source, network: .testnet)
        let envelope = try transaction.encodedEnvelope()
        XCTAssertEqual(try Transaction(envelopeXdr: envelope).encodedEnvelope(), envelope, file: file, line: line)

        let hash = try transaction.getTransactionHash(network: .testnet)
        let sent = try await sendTransaction(transaction: transaction).get()
        guard sent.status == SendTransactionResponse.STATUS_PENDING else {
            throw SorobanTestError.transaction(message: "The RPC answered with status \(sent.status), result \(sent.errorResultXdr ?? "none")")
        }
        XCTAssertEqual(sent.transactionId, hash, file: file, line: line)

        let response = try await successfulTransaction(hash)
        XCTAssertEqual(response.txHash, hash, file: file, line: line)
        XCTAssertEqual(response.envelopeXdr, envelope, file: file, line: line)
        return response
    }
}

extension Transaction {

    /// Takes over the transaction data, the authorization and the resource fee of a simulation.
    ///
    /// - Parameter signedAuth: Signed entries that stand in for those of the simulation.
    func apply(_ simulation: SimulateTransactionResponse, signedAuth: [SorobanAuthorizationEntryXDR]? = nil) throws {
        setSorobanTransactionData(data: try XCTUnwrap(simulation.transactionData))
        setSorobanAuth(auth: signedAuth ?? simulation.sorobanAuth)
        addResourceFee(resourceFee: try XCTUnwrap(simulation.minResourceFee))
    }
}

// MARK: - Authorization

/// Checks that `signature` is a list with the signature of `signer` over `entry` as its only element.
func assertSignature(_ signature: SCValXDR, of signer: KeyPair, over entry: SorobanAuthorizationEntryXDR,
                     file: StaticString = #filePath, line: UInt = #line) throws {
    let payload = Data(try XDREncoder.encode(entry.buildPreimage(network: .testnet))).sha256Hash
    // The same key and payload always give the same Ed25519 signature.
    let accountSignature = AccountEd25519Signature(publicKey: signer.publicKey, signature: signer.sign([UInt8](payload)))
    let expected = SCValXDR.vec([SCValXDR(accountEd25519Signature: accountSignature)])
    XCTAssertEqual(signature.xdrEncoded, expected.xdrEncoded, file: file, line: line)
}
