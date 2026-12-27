//
//  SorobanTest.swift
//  stellarsdk
//
//  Created by Christian Rogobete.
//  Copyright © 2023 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

private let server = SorobanServer(endpoint: testnetRpcUrl)
private let sdk = StellarSDK.testNet()

/// Tests `SorobanServer` and the Soroban operations in transactions the tests build themselves. The
/// contract client only deploys the events contract.
class SorobanTest: XCTestCase {

    func testNetworkReads() async throws {
        let health = try await server.getHealth().get()
        XCTAssertEqual(health.status, HealthStatus.HEALTHY)
        XCTAssertGreaterThan(health.latestLedger, health.oldestLedger)
        let latestCloseTime = try XCTUnwrap(health.latestLedgerCloseTime.flatMap(Int.init))
        let oldestCloseTime = try XCTUnwrap(health.oldestLedgerCloseTime.flatMap(Int.init))
        XCTAssertGreaterThan(latestCloseTime, oldestCloseTime)

        let network = try await server.getNetwork().get()
        XCTAssertEqual(network.passphrase, "Test SDF Network ; September 2015")
        XCTAssertEqual(network.friendbotUrl, "https://friendbot.stellar.org/")
        XCTAssertGreaterThanOrEqual(network.protocolVersion, 30)
        let versionInfo = try await server.getVersionInfo().get()
        XCTAssertEqual(versionInfo.protocolVersion, network.protocolVersion)
        XCTAssertFalse(versionInfo.version.isEmpty)
        XCTAssertFalse(versionInfo.commitHash.isEmpty)
        XCTAssertFalse(versionInfo.buildTimeStamp.isEmpty)
        XCTAssertFalse(versionInfo.captiveCoreVersion.isEmpty)

        let feeStats = try await server.getFeeStats().get()
        for fees in [feeStats.sorobanInclusionFee, feeStats.inclusionFee] {
            let percentiles = [fees.p10, fees.p20, fees.p30, fees.p40, fees.p50, fees.p60, fees.p70, fees.p80, fees.p90, fees.p99]
            for number in percentiles + [fees.transactionCount] {
                XCTAssertNotNil(UInt64(number), "not a whole number: \(number)")
            }
            let minimum = try XCTUnwrap(UInt64(fees.min))
            let mode = try XCTUnwrap(UInt64(fees.mode))
            let maximum = try XCTUnwrap(UInt64(fees.max))
            XCTAssertLessThanOrEqual(minimum, mode)
            XCTAssertLessThanOrEqual(mode, maximum)
        }

        let latestLedger = try await server.getLatestLedger().get()
        XCTAssertEqual(latestLedger.protocolVersion, network.protocolVersion)
        let header = try decode(LedgerHeaderXDR.self, from: latestLedger.headerXdr)
        XCTAssertEqual(header.ledgerSeq, latestLedger.sequence)
        XCTAssertEqual(Int(header.ledgerVersion), latestLedger.protocolVersion)
        XCTAssertEqual(String(header.scpValue.closeTime), latestLedger.closeTime)
        _ = try decode(LedgerCloseMetaXDR.self, from: latestLedger.metadataXdr)
    }

    func testTransactionsPageByPage() async throws {
        // Ten ledgers of testnet hold far more than the four transactions of the pages.
        let startLedger = try await server.latestLedgerSequence() - 10
        let firstPage = try await server.getTransactions(startLedger: startLedger, paginationOptions: PaginationOptions(limit: 2)).get()
        let cursor = try XCTUnwrap(firstPage.cursor)
        let secondPage = try await server.getTransactions(paginationOptions: PaginationOptions(cursor: cursor, limit: 2)).get()
        let together = try await server.getTransactions(startLedger: startLedger, paginationOptions: PaginationOptions(limit: 4)).get()

        XCTAssertEqual(firstPage.transactions.count, 2)
        XCTAssertEqual(together.transactions.count, 4)
        let paged = firstPage.transactions + secondPage.transactions
        XCTAssertEqual(try paged.map { try XCTUnwrap($0.txHash) }, try together.transactions.map { try XCTUnwrap($0.txHash) })
        XCTAssertEqual(paged.map(\.ledger), together.transactions.map(\.ledger))
        XCTAssertEqual(paged.map(\.applicationOrder), together.transactions.map(\.applicationOrder))

        let unknown = try await server.getTransaction(transactionHash: randomBytes32().base16EncodedString()).get()
        XCTAssertEqual(unknown.status, GetTransactionResponse.STATUS_NOT_FOUND)
    }

    func testLedgersPageByPage() async throws {
        let startLedger = UInt32(try await server.latestLedgerSequence() - 10)
        // The two pages hold four ledgers, the page without a limit at least one more.
        try await server.awaitLedger(Int(startLedger) + 4)
        let firstPage = try await server.getLedgers(startLedger: startLedger, paginationOptions: PaginationOptions(limit: 2)).get()
        let secondPage = try await server.getLedgers(paginationOptions: PaginationOptions(cursor: firstPage.cursor, limit: 2)).get()
        let paged = firstPage.ledgers + secondPage.ledgers
        XCTAssertEqual(firstPage.ledgers.count, 2)
        XCTAssertEqual(paged.map(\.sequence), Array(startLedger ..< startLedger + 4))

        var previousHash: HashXDR?
        for ledger in paged {
            let entry = try decode(LedgerHeaderHistoryEntryXDR.self, from: ledger.headerXdr)
            XCTAssertEqual(entry.header.ledgerSeq, ledger.sequence)
            XCTAssertEqual(String(entry.header.scpValue.closeTime), ledger.ledgerCloseTime)
            // The hash of a ledger is the SHA-256 of its header, and the header holds the hash of the
            // ledger before.
            XCTAssertEqual(ledger.ledgerHash, Data(try XDREncoder.encode(entry.header)).sha256Hash.base16EncodedString())
            XCTAssertEqual(entry.hash.wrapped.base16EncodedString(), ledger.ledgerHash)
            if let previousHash {
                XCTAssertEqual(entry.header.previousLedgerHash, previousHash)
            }
            previousHash = entry.hash

            guard case .v2(let metadata) = try decode(LedgerCloseMetaXDR.self, from: ledger.metadataXdr) else {
                return XCTFail("the metadata of ledger \(ledger.sequence) has another version than 2")
            }
            XCTAssertEqual(metadata.ledgerHeader.xdrEncoded, ledger.headerXdr)
        }

        // Without a limit the page goes on to the latest ledger of the server.
        let withoutLimit = try await server.getLedgers(startLedger: startLedger).get()
        XCTAssertGreaterThan(withoutLimit.ledgers.count, paged.count)
        XCTAssertEqual(withoutLimit.ledgers.map(\.sequence), Array(startLedger ..< startLedger + UInt32(withoutLimit.ledgers.count)))
        XCTAssertEqual(withoutLimit.ledgers.last?.sequence, withoutLimit.latestLedger)
        XCTAssertEqual(withoutLimit.ledgers.prefix(4).map(\.ledgerHash), paged.map(\.ledgerHash))
    }

    func testContractLifecycle() async throws {
        let source = try await server.fundedKeyPair()
        let wasm = try newContractWasm("soroban_hello_world_contract")
        let uploaded = try await simulateAndSend(.forUploadingContractWasm(contractCode: wasm), source: source)
        let wasmId = try XCTUnwrap(uploaded.wasmId)
        XCTAssertEqual(wasmId, wasm.sha256Hash.base16EncodedString())

        let deployer = try SCAddressXDR(accountId: source.accountId)
        let salt = randomBytes32()
        let createOperation = try InvokeHostFunctionOperation.forCreatingContract(wasmId: wasmId, address: deployer, salt: WrappedData32(salt))
        let createTransaction = try await server.buildTransaction(createOperation, source: source)
        let createSimulation = try await server.simulate(SimulateTransactionRequest(transaction: createTransaction))
        let auth = try XCTUnwrap(createSimulation.sorobanAuth)
        XCTAssertEqual(auth.map { $0.credentials.type() }, [SorobanCredentialsType.sourceAccount.rawValue])
        try createTransaction.apply(createSimulation)
        let created = try await server.signAndSend(createTransaction, source: source)
        let contractId = try XCTUnwrap(created.createdContractId).encodeContractIdHex()
        XCTAssertEqual(contractId, try ContractIdUtils.deriveContractId(deployer: deployer, salt: salt, network: .testnet))

        let codeByWasmId = try await server.getContractCodeForWasmId(wasmId: wasmId).get()
        XCTAssertEqual(codeByWasmId.code, wasm)
        let codeByContractId = try await server.getContractCodeForContractId(contractId: contractId).get()
        XCTAssertEqual(codeByContractId.code, wasm)
        let infoByWasmId = try await server.getContractInfoForWasmId(wasmId: wasmId).get()
        let infoByContractId = try await server.getContractInfoForContractId(contractId: contractId).get()
        for info in [infoByWasmId, infoByContractId] {
            XCTAssertEqual(info.specEntries.count, 1)
            XCTAssertEqual(info.funcs.map(\.name), ["hello"])
            XCTAssertEqual(info.metaEntries, [
                "rsver": "1.74.1",
                "rssdkver": "20.0.0#822ce6cc3e461ccc925275b472d77b6ca35b2cd9"
            ])
        }

        try await assertLedgerEntries(of: contractId, wasm: wasm, footprint: try XCTUnwrap(createSimulation.footprint),
                                      uploadLedger: try XCTUnwrap(uploaded.ledger), creationLedger: try XCTUnwrap(created.ledger))

        let friend = SCValXDR.symbol("friend")
        let invoked = try await simulateAndSend(
            .forInvokingContract(contractId: contractId, functionName: "hello", functionArguments: [friend]), source: source)
        XCTAssertEqual(invoked.resultValue?.vec?.map(\.symbol), ["Hello", "friend"])

        let listed = try await transactionInfo(of: invoked)
        let diagnosticEvents = try XCTUnwrap(listed.diagnosticEventsXdr)
        XCTAssertFalse(diagnosticEvents.isEmpty)
        for event in diagnosticEvents {
            XCTAssertEqual(try DiagnosticEventXDR(fromBase64: event).xdrEncoded, event)
        }
        for response in [uploaded, created, invoked] {
            XCTAssertEqual(try XCTUnwrap(response.transactionMeta).xdrEncoded, response.resultMetaXdr)
        }

        let uploadRecord = try await horizonOperation(of: uploaded, as: InvokeHostFunctionOperationResponse.self)
        XCTAssertEqual(uploadRecord.function, "HostFunctionTypeHostFunctionTypeUploadContractWasm")
        let creationRecord = try await horizonOperation(of: created, as: InvokeHostFunctionOperationResponse.self)
        XCTAssertEqual(creationRecord.function, "HostFunctionTypeHostFunctionTypeCreateContract")
        let invocationRecord = try await horizonOperation(of: invoked, as: InvokeHostFunctionOperationResponse.self)
        XCTAssertEqual(invocationRecord.function, "HostFunctionTypeHostFunctionTypeInvokeContract")
        let parameters = try XCTUnwrap(invocationRecord.parameters)
        XCTAssertEqual(parameters.map(\.type), ["Address", "Sym", "Sym"])
        let contractAddress = SCValXDR.address(try SCAddressXDR(contractId: contractId))
        XCTAssertEqual(parameters.map(\.value), [contractAddress, .symbol("hello"), friend].map(\.xdrEncoded))
    }

    func testContractWithConstructor() async throws {
        let source = try await server.fundedKeyPair()
        let uploaded = try await simulateAndSend(.forUploadingContractWasm(contractCode: contractWasm("soroban_token_contract")), source: source)
        let admin = try SCAddressXDR(accountId: source.accountId)
        let created = try await simulateAndSend(.forCreatingContractWithConstructor(
            wasmId: XCTUnwrap(uploaded.wasmId),
            address: admin,
            constructorArguments: [.address(admin), .u32(8), .string("Test Token"), .string("TTK")]), source: source)
        let contractId = try XCTUnwrap(created.createdContractId)

        let decimals = try await simulatedValue(of: "decimals", contractId: contractId, source: source)
        XCTAssertEqual(decimals.u32, 8)
        let name = try await simulatedValue(of: "name", contractId: contractId, source: source)
        XCTAssertEqual(name.string, "Test Token")
        let symbol = try await simulatedValue(of: "symbol", contractId: contractId, source: source)
        XCTAssertEqual(symbol.string, "TTK")
    }

    func testExtendFootprintTtl() async throws {
        let source = try await server.fundedKeyPair()
        let upload = try await uploadNewCode(source: source)
        let deployer = try SCAddressXDR(accountId: source.accountId)
        let created = try await simulateAndSend(.forCreatingContract(wasmId: upload.wasmId, address: deployer), source: source)
        let instanceKey = LedgerKeyXDR.contractData(LedgerKeyContractDataXDR(
            contract: try SCAddressXDR(contractId: try XCTUnwrap(created.createdContractId)),
            key: .ledgerKeyContractInstance,
            durability: .persistent))
        let keys = [upload.codeKey, instanceKey]
        let before = try await lifetimes(of: keys, asOf: try XCTUnwrap(created.ledger))

        // The network leaves an entry as it is that already lives longer than the target.
        let ledgersToExpire = try XCTUnwrap(before.liveUntil.max()) - before.latestLedger + 10_000
        let transaction = try await server.buildTransaction(ExtendFootprintTTLOperation(ledgersToExpire: UInt32(ledgersToExpire)), source: source)
        transaction.setSorobanTransactionData(data: transactionData(readOnly: keys))
        try transaction.apply(try await server.simulate(SimulateTransactionRequest(transaction: transaction)))
        let extended = try await server.signAndSend(transaction, source: source)

        // The new lifetime counts from the ledger that holds the transaction.
        let ledger = try XCTUnwrap(extended.ledger)
        let after = try await lifetimes(of: keys, asOf: ledger)
        XCTAssertEqual(after.liveUntil, [ledger + ledgersToExpire, ledger + ledgersToExpire])
    }

    /// The shortest lifetime of a persistent entry is several days, so a test run has no archived
    /// entry to restore.
    func testRestoreFootprintOfALiveEntry() async throws {
        let source = try await server.fundedKeyPair()
        let upload = try await uploadNewCode(source: source)
        let before = try await lifetimes(of: [upload.codeKey], asOf: upload.ledger)
        XCTAssertGreaterThan(try XCTUnwrap(before.liveUntil.first), before.latestLedger)

        let transaction = try await server.buildTransaction(RestoreFootprintOperation(), source: source)
        transaction.setSorobanTransactionData(data: transactionData(readWrite: [upload.codeKey]))
        let simulation = try await server.simulate(SimulateTransactionRequest(transaction: transaction))
        // The simulation keeps only archived entries in the footprint.
        let footprint = try XCTUnwrap(simulation.footprint).xdrFootprint
        XCTAssertTrue(footprint.readOnly.isEmpty)
        XCTAssertTrue(footprint.readWrite.isEmpty)
        try transaction.apply(simulation)
        let restored = try await server.signAndSend(transaction, source: source)

        let after = try await lifetimes(of: [upload.codeKey], asOf: try XCTUnwrap(restored.ledger))
        XCTAssertEqual(after.liveUntil, before.liveUntil)
        let record = try await horizonOperation(of: restored, as: RestoreFootprintOperationResponse.self)
        XCTAssertEqual(record.operationTypeString, "restore_footprint")
    }

    func testGetEvents() async throws {
        let source = try await server.fundedKeyPair()
        let contractId = try await server.deployContract("soroban_events_contract", source: source).contractId
        let increment = try InvokeHostFunctionOperation.forInvokingContract(contractId: contractId, functionName: "increment")
        let topics = [SCValXDR.symbol("COUNTER"), SCValXDR.symbol("increment")].compactMap(\.xdrEncoded)

        let transaction = try await server.buildTransaction(increment, source: source)
        let simulation = try await server.simulate(SimulateTransactionRequest(transaction: transaction))
        let simulatedEvents = try XCTUnwrap(simulation.events)
            .map { try DiagnosticEventXDR(fromBase64: $0).event }
            .filter { $0.type == ContractEventType.contract.rawValue }
        XCTAssertEqual(simulatedEvents.count, 1)
        guard case .v0(let body)? = simulatedEvents.first?.body else {
            return XCTFail("the simulation holds no contract event")
        }
        XCTAssertEqual(body.topics.map(\.xdrEncoded), topics)
        XCTAssertEqual(body.data.u32, 1)

        try transaction.apply(simulation)
        let first = try await server.signAndSend(transaction, source: source)
        let second = try await simulateAndSend(increment, source: source)

        let startLedger = try XCTUnwrap(first.ledger)
        // The end ledger is exclusive, so the range holds both events.
        let endLedger = try XCTUnwrap(second.ledger) + 1
        func filter(secondTopic: String) -> [EventFilter] {
            return [EventFilter(type: "contract", contractIds: [contractId], topics: [TopicFilter(segmentMatchers: ["*", secondTopic])])]
        }
        let firstPage = try await server.getEvents(startLedger: startLedger, endLedger: endLedger,
                                                   eventFilters: filter(secondTopic: topics[1]),
                                                   paginationOptions: PaginationOptions(limit: 1)).get()
        assertCounterEvent(in: firstPage, of: first, contractId: contractId, topics: topics, counter: 1)
        XCTAssertLessThanOrEqual(try XCTUnwrap(firstPage.oldestLedger), startLedger)
        XCTAssertGreaterThanOrEqual(firstPage.latestLedger, endLedger - 1)
        XCTAssertGreaterThan(try XCTUnwrap(firstPage.latestLedgerCloseTime.flatMap(Int.init)),
                             try XCTUnwrap(firstPage.oldestLedgerCloseTime.flatMap(Int.init)))

        // The network refuses a request that has both a cursor and a ledger.
        let secondPage = try await server.getEvents(eventFilters: filter(secondTopic: topics[1]),
                                                    paginationOptions: PaginationOptions(cursor: try XCTUnwrap(firstPage.cursor), limit: 1)).get()
        assertCounterEvent(in: secondPage, of: second, contractId: contractId, topics: topics, counter: 2)

        let otherTopic = try XCTUnwrap(SCValXDR.symbol("decrement").xdrEncoded)
        let filtered = try await server.getEvents(startLedger: startLedger, endLedger: endLedger, eventFilters: filter(secondTopic: otherTopic)).get()
        XCTAssertTrue(filtered.events.isEmpty)
    }

    // MARK: - Transactions

    private func simulateAndSend(_ operation: InvokeHostFunctionOperation, source: KeyPair,
                                 file: StaticString = #filePath, line: UInt = #line) async throws -> GetTransactionResponse {
        let transaction = try await server.buildTransaction(operation, source: source)
        try transaction.apply(try await server.simulate(SimulateTransactionRequest(transaction: transaction), file: file, line: line))
        return try await server.signAndSend(transaction, source: source, file: file, line: line)
    }

    /// Uploads code the network does not have. The network limits how far a lifetime can grow, so
    /// code that other runs share could already be at the limit.
    private func uploadNewCode(source: KeyPair, file: StaticString = #filePath, line: UInt = #line) async throws
        -> (wasmId: String, codeKey: LedgerKeyXDR, ledger: Int) {
        let wasm = try newContractWasm("soroban_hello_world_contract")
        let uploaded = try await simulateAndSend(.forUploadingContractWasm(contractCode: wasm), source: source, file: file, line: line)
        let wasmId = try XCTUnwrap(uploaded.wasmId, file: file, line: line)
        return (wasmId, .contractCode(try LedgerKeyContractCodeXDR(wasmId: wasmId)), try XCTUnwrap(uploaded.ledger, file: file, line: line))
    }

    /// What a contract function without arguments returns in a simulation.
    private func simulatedValue(of functionName: String, contractId: String, source: KeyPair,
                                file: StaticString = #filePath, line: UInt = #line) async throws -> SCValXDR {
        let operation = try InvokeHostFunctionOperation.forInvokingContract(contractId: contractId, functionName: functionName)
        let transaction = try await server.buildTransaction(operation, source: source)
        let simulation = try await server.simulate(SimulateTransactionRequest(transaction: transaction), file: file, line: line)
        return try XCTUnwrap(simulation.results?.first?.value, file: file, line: line)
    }

    /// Transaction data that names only the footprint. The simulation fills in resources and fee.
    private func transactionData(readOnly: [LedgerKeyXDR] = [], readWrite: [LedgerKeyXDR] = []) -> SorobanTransactionDataXDR {
        let footprint = LedgerFootprintXDR(readOnly: readOnly, readWrite: readWrite)
        return SorobanTransactionDataXDR(resources: SorobanResourcesXDR(footprint: footprint, instructions: 0, diskReadBytes: 0, writeBytes: 0))
    }

    // MARK: - Reads

    /// Decodes base64 XDR and checks that the value encodes to the same text.
    private func decode<Value: XDRCodable>(_ type: Value.Type, from base64: String?,
                                           file: StaticString = #filePath, line: UInt = #line) throws -> Value {
        let base64 = try XCTUnwrap(base64, file: file, line: line)
        let value = try XDRDecoder.decode(type, data: try XCTUnwrap(Data(base64Encoded: base64), file: file, line: line))
        XCTAssertEqual(value.xdrEncoded, base64, file: file, line: line)
        return value
    }

    /// The last ledgers of the given entries, and the ledger of the answer.
    private func lifetimes(of keys: [LedgerKeyXDR], asOf ledger: Int) async throws -> (liveUntil: [Int], latestLedger: Int) {
        let response = try await server.ledgerEntries(keys.compactMap(\.xdrEncoded), asOf: ledger)
        XCTAssertEqual(response.entries.count, keys.count)
        return (try response.entries.map { try XCTUnwrap($0.liveUntilLedgerSeq) }, response.latestLedger)
    }

    /// Checks the code entry and the instance entry of a contract that was not called yet.
    private func assertLedgerEntries(of contractId: String, wasm: Data, footprint: Footprint, uploadLedger: Int, creationLedger: Int) async throws {
        let codeKey = try XCTUnwrap(footprint.contractCodeLedgerKey)
        let instanceKey = try XCTUnwrap(footprint.contractDataLedgerKey)
        let entries = try await server.ledgerEntries([codeKey, instanceKey], asOf: creationLedger).entries
        XCTAssertEqual(entries.map(\.key), [codeKey, instanceKey])
        let code = try XCTUnwrap(entries.first)
        XCTAssertEqual(code.lastModifiedLedgerSeq, uploadLedger)
        XCTAssertEqual(code.valueXdr?.contractCode?.code, wasm)

        let instance = try XCTUnwrap(entries.last)
        XCTAssertEqual(instance.lastModifiedLedgerSeq, creationLedger)
        // The extension of a ledger entry that is not sponsored is the union arm 0 without a value.
        XCTAssertEqual(instance.ext, "AAAAAA==")
        guard case .contractData(let decodedKey)? = instance.ledgerKeyXdr else {
            return XCTFail("the key of the instance is no contract data key")
        }
        XCTAssertEqual(try decodedKey.contract.toStrKey(), contractId)
        XCTAssertEqual(instance.ledgerKeyXdr?.xdrEncoded, instanceKey)
        guard case .wasm(let wasmHash)? = instance.valueXdr?.contractData?.val.contractInstance?.executable else {
            return XCTFail("the instance does not run wasm code")
        }
        XCTAssertEqual(wasmHash.wrapped, wasm.sha256Hash)

        let contractData = try await server.getContractData(contractId: contractId, key: .ledgerKeyContractInstance, durability: .persistent).get()
        XCTAssertEqual(contractData.key, instance.key)
        XCTAssertEqual(contractData.xdr, instance.xdr)
        XCTAssertEqual(contractData.lastModifiedLedgerSeq, instance.lastModifiedLedgerSeq)
        XCTAssertEqual(contractData.liveUntilLedgerSeq, instance.liveUntilLedgerSeq)
        XCTAssertEqual(contractData.ext, instance.ext)
    }

    /// Finds a transaction in the pages of `getTransactions` that start at its ledger. A page holds
    /// at most 200 transactions, and a ledger can hold more.
    private func transactionInfo(of response: GetTransactionResponse) async throws -> TransactionInfo {
        let ledger = try XCTUnwrap(response.ledger)
        let pageSize = 200
        var page = try await server.getTransactions(startLedger: ledger, paginationOptions: PaginationOptions(limit: pageSize)).get()
        var cursors: Set<String> = []
        while true {
            if let transaction = page.transactions.first(where: { $0.txHash == response.txHash }) {
                return transaction
            }
            let cursor = try XCTUnwrap(page.cursor)
            // A page whose last transaction is in a later ledger holds the end of this ledger.
            guard page.transactions.last?.ledger == ledger, cursors.insert(cursor).inserted else {
                throw SorobanTestError.transaction(message: "getTransactions does not list the transaction in ledger \(ledger)")
            }
            page = try await server.getTransactions(paginationOptions: PaginationOptions(cursor: cursor, limit: pageSize)).get()
        }
    }

    /// The only operation of a transaction as Horizon shows it, after a check of the envelope that
    /// Horizon holds.
    private func horizonOperation<Record: OperationResponse>(of response: GetTransactionResponse, as type: Record.Type) async throws -> Record {
        let hash = try XCTUnwrap(response.txHash)
        let transaction = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: hash).get()
        }
        XCTAssertEqual(transaction.operationCount, 1)
        XCTAssertEqual(transaction.transactionEnvelope.xdrEncoded, response.envelopeXdr)
        let operations = try await sdk.operations.getOperations(forTransaction: hash).get()
        XCTAssertEqual(operations.records.count, 1)
        return try XCTUnwrap(operations.records.first as? Record)
    }

    private func assertCounterEvent(in page: GetEventsResponse, of invocation: GetTransactionResponse,
                                    contractId: String, topics: [String], counter: UInt32) {
        XCTAssertEqual(page.events.count, 1)
        let event = page.events.first
        XCTAssertEqual(event?.txHash, invocation.txHash)
        XCTAssertEqual(event?.ledger, invocation.ledger)
        XCTAssertEqual(event?.type, "contract")
        XCTAssertEqual(event?.contractId, contractId)
        XCTAssertEqual(event?.topic, topics)
        XCTAssertEqual(event?.value, SCValXDR.u32(counter).xdrEncoded)
    }
}
