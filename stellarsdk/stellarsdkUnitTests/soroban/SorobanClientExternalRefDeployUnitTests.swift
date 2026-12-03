//
//  SorobanClientExternalRefDeployUnitTests.swift
//  stellarsdkUnitTests
//
//  Created by Soneso on 19.08.26.
//  Copyright © 2026 Soneso. All rights reserved.
//

import XCTest
@testable import stellarsdk

/// Tests for SorobanClient.deployFromExternalRef(), the external-ref create
/// operation builders and ContractIdUtils.deriveContractId().
///
/// The deploy flow resolves the CAP-85 external reference before the
/// transaction is built and loads the contract spec from the resolved wasm
/// code entry. All RPC calls are served by ServerMock; no network access. The
/// submitted transaction envelope is decoded to verify the external-ref
/// create host function it carries.
final class SorobanClientExternalRefDeployUnitTests: XCTestCase {

    var mockRpcUrl: String!
    var mockContractId: String!
    var ownerContractIdHex: String!
    var executableTag: String!
    var keyPair: KeyPair!
    var wasmHashBytes: Data!
    var tokenWasm: Data!
    var fixedSalt: WrappedData32!

    /// Records every served request as 'tag', 'code', 'contractData',
    /// 'account', 'simulate', 'send' or 'getTx', and the envelopes submitted
    /// via sendTransaction.
    private final class RequestLog: @unchecked Sendable {
        var entries: [String] = []
        var envelopes: [String] = []
    }
    private var requestLog = RequestLog()

    override func setUp() {
        super.setUp()

        URLProtocol.registerClass(ServerMock.self)

        mockRpcUrl = "https://soroban-testnet.stellar.org"
        mockContractId = "CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD2KM"
        ownerContractIdHex = "cdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcd"
        executableTag = "token-v1"
        keyPair = KeyPair(seed: try! Seed(bytes: [UInt8](repeating: 1, count: 32)))
        wasmHashBytes = Data(repeating: 3, count: 32)
        fixedSalt = WrappedData32(Data(repeating: 0x11, count: 32))
        requestLog = RequestLog()

        guard let path = Bundle.module.path(forResource: "soroban_token_contract", ofType: "wasm"),
              let wasm = FileManager.default.contents(atPath: path) else {
            XCTFail("Failed to load soroban_token_contract.wasm")
            return
        }
        tokenWasm = wasm
    }

    override func tearDown() {
        ServerMock.removeAll()
        URLProtocol.unregisterClass(ServerMock.self)
        super.tearDown()
    }

    // MARK: - Fixtures

    private func ownerAddress() -> SCAddressXDR {
        return try! SCAddressXDR(contractId: ownerContractIdHex)
    }

    private func ownerStrKey() -> String {
        return try! ownerContractIdHex.encodeContractIdHex()
    }

    private func accountKey() -> LedgerKeyXDR {
        return .account(LedgerKeyAccountXDR(accountID: keyPair.publicKey))
    }

    private func tagKey(tag: Data? = nil) -> LedgerKeyXDR {
        return .contractData(LedgerKeyContractDataXDR(
            contract: ownerAddress(),
            key: SCValXDR.executableTag(tag ?? Data(executableTag.utf8)),
            durability: .persistent))
    }

    private func tagKeyB64(tag: Data? = nil) -> String {
        return tagKey(tag: tag).xdrEncoded!
    }

    private func codeKey() -> LedgerKeyXDR {
        return .contractCode(LedgerKeyContractCodeXDR(
            hash: WrappedData32(wasmHashBytes)))
    }

    private func instanceKey() -> LedgerKeyXDR {
        return .contractData(LedgerKeyContractDataXDR(
            contract: try! SCAddressXDR(contractId: mockContractId),
            key: SCValXDR.ledgerKeyContractInstance,
            durability: .persistent))
    }

    /// Compares two decoded ledger keys by their fields for the key shapes the
    /// deploy flow requests. Tag and instance keys are both CONTRACT_DATA, so
    /// matching compares the decoded key fields rather than the entry type
    /// alone.
    private static func ledgerKeysEqual(_ lhs: LedgerKeyXDR, _ rhs: LedgerKeyXDR) -> Bool {
        switch (lhs, rhs) {
        case (.account(let a), .account(let b)):
            return a.accountID.bytes == b.accountID.bytes
        case (.contractCode(let a), .contractCode(let b)):
            return a.hash.wrapped == b.hash.wrapped
        case (.contractData(let a), .contractData(let b)):
            guard a.durability == b.durability,
                  case .contract(let contractA) = a.contract,
                  case .contract(let contractB) = b.contract,
                  contractA.wrapped == contractB.wrapped else {
                return false
            }
            switch (a.key, b.key) {
            case (.executableTag(let tagA), .executableTag(let tagB)):
                return tagA == tagB
            case (.ledgerKeyContractInstance, .ledgerKeyContractInstance):
                return true
            default:
                return false
            }
        default:
            return false
        }
    }

    private func tagEntry(tag: Data? = nil) -> LedgerEntryDataXDR {
        return LedgerEntryDataXDR.contractData(ContractDataEntryXDR(
            ext: .void,
            contract: ownerAddress(),
            key: SCValXDR.executableTag(tag ?? Data(executableTag.utf8)),
            durability: .persistent,
            val: SCValXDR.bytes(wasmHashBytes)))
    }

    private func accountEntry() -> LedgerEntryDataXDR {
        return LedgerEntryDataXDR.account(AccountEntryXDR(
            accountID: keyPair.publicKey,
            balance: 100_000_000_0,
            sequenceNumber: 12345,
            numSubEntries: 0,
            flags: 0,
            homeDomain: "",
            thresholds: WrappedData4(Data([1, 0, 0, 0])),
            signers: [],
            ext: .void
        ))
    }

    private func contractCodeEntry(code: Data) -> LedgerEntryDataXDR {
        return LedgerEntryDataXDR.contractCode(ContractCodeEntryXDR(
            ext: .void,
            hash: WrappedData32(wasmHashBytes),
            code: code
        ))
    }

    /// The instance of the deployed contract, running the wasm the tag names.
    private func contractInstanceEntry() -> LedgerEntryDataXDR {
        let instance = SCContractInstanceXDR(executable: .wasm(WrappedData32(wasmHashBytes)), storage: nil)
        return LedgerEntryDataXDR.contractData(ContractDataEntryXDR(
            ext: .void, contract: try! SCAddressXDR(contractId: mockContractId), key: SCValXDR.ledgerKeyContractInstance,
            durability: .persistent, val: SCValXDR.contractInstance(instance)))
    }

    // MARK: - Mock setup

    /// Serves the full external-ref deploy flow: the executable tag entry for
    /// the resolution, the wasm code entry for the spec preload, the source
    /// account, simulate, send and getTransaction. When [tagEntryExists] is
    /// false, the resolution request is answered with no entries. A non-nil
    /// [simulateBody] answers the simulation instead of the successful one, and
    /// a non-nil [code] is served as the wasm code instead of the token
    /// contract. When [firstCodeMissing] is true, the first code read gets no
    /// entry and the contract instance read gets the deployed instance.
    /// Malformed or unexpected JSON-RPC requests fail the test.
    private func setupDeployFlowMock(tagEntryExists: Bool = true, tag: Data? = nil, simulateBody: String? = nil, code: Data? = nil, firstCodeMissing: Bool = false) {
        let log = requestLog
        let expectedTagKey = tagKey(tag: tag)
        let expectedCodeKey = codeKey()
        let expectedInstanceKey = instanceKey()
        let expectedAccountKey = accountKey()
        let servedCode = code ?? tokenWasm!
        let mock = RequestMock(
            host: "soroban-testnet.stellar.org",
            path: "*",
            httpMethod: "POST"
        ) { mock, request in
            // URLProtocol puts the POST body into httpBodyStream, not httpBody.
            var body = request.httpBody
            if body == nil, let stream = request.httpBodyStream {
                body = stream.readfully()
            }
            guard let bodyData = body,
                  let json = (try? JSONSerialization.jsonObject(with: bodyData)) as? [String: Any],
                  let method = json["method"] as? String else {
                XCTFail("Malformed JSON-RPC request: expected a JSON object with a string method")
                return nil
            }
            mock.statusCode = 200
            switch method {
            case "simulateTransaction":
                log.entries.append("simulate")
                return simulateBody ?? self.simulateResponseJson()
            case "sendTransaction":
                guard let params = json["params"] as? [String: Any],
                      let envelope = params["transaction"] as? String else {
                    XCTFail("Malformed sendTransaction request: missing params.transaction")
                    return nil
                }
                log.entries.append("send")
                log.envelopes.append(envelope)
                return """
                {
                    "jsonrpc": "2.0",
                    "id": 1,
                    "result": {
                        "status": "PENDING",
                        "hash": "a1b2c3d4e5f6",
                        "latestLedger": 12345,
                        "latestLedgerCloseTime": "1234567890"
                    }
                }
                """
            case "getTransaction":
                log.entries.append("getTx")
                return self.deploySuccessResponseJson()
            case "getLedgerEntries":
                // Require a single base64 key, decode it as LedgerKeyXDR and
                // match the decoded key against the expected tag, code,
                // instance or account key. Tag and instance entries are both
                // CONTRACT_DATA, so matching compares decoded fields rather
                // than the key type or raw request substrings.
                guard let params = json["params"] as? [String: Any],
                      let keys = params["keys"] as? [String] else {
                    XCTFail("Malformed getLedgerEntries request: missing params.keys string array")
                    return nil
                }
                guard keys.count == 1, let keyB64 = keys.first else {
                    XCTFail("Expected a single key in getLedgerEntries, got \(keys.count)")
                    return nil
                }
                let ledgerKey: LedgerKeyXDR
                do {
                    ledgerKey = try LedgerKeyXDR(fromBase64: keyB64)
                } catch {
                    XCTFail("Failed to decode LedgerKeyXDR from getLedgerEntries key '\(keyB64)': \(error)")
                    return nil
                }
                if Self.ledgerKeysEqual(ledgerKey, expectedTagKey) {
                    log.entries.append("tag")
                    guard tagEntryExists else {
                        return self.emptyEntriesJson()
                    }
                    return self.ledgerEntryResponseJson(entryData: self.tagEntry(tag: tag))
                }
                if Self.ledgerKeysEqual(ledgerKey, expectedCodeKey) {
                    let firstRead = !log.entries.contains("code")
                    log.entries.append("code")
                    if firstCodeMissing && firstRead { return self.emptyEntriesJson() }
                    return self.ledgerEntryResponseJson(entryData: self.contractCodeEntry(code: servedCode))
                }
                if Self.ledgerKeysEqual(ledgerKey, expectedInstanceKey) {
                    log.entries.append("contractData")
                    guard firstCodeMissing else { return self.emptyEntriesJson() }
                    return self.ledgerEntryResponseJson(entryData: self.contractInstanceEntry())
                }
                if Self.ledgerKeysEqual(ledgerKey, expectedAccountKey) {
                    log.entries.append("account")
                    return self.ledgerEntryResponseJson(entryData: self.accountEntry())
                }
                XCTFail("Unexpected getLedgerEntries ledger key: \(ledgerKey) (base64: \(keyB64))")
                return nil
            default:
                XCTFail("Unexpected JSON-RPC method: \(method)")
                return nil
            }
        }
        ServerMock.add(mock: mock)
    }

    private func emptyEntriesJson() -> String {
        return """
        {
            "jsonrpc": "2.0",
            "id": 1,
            "result": {
                "entries": [],
                "latestLedger": 1000000
            }
        }
        """
    }

    private func ledgerEntryResponseJson(entryData: LedgerEntryDataXDR) -> String {
        return """
        {
            "jsonrpc": "2.0",
            "id": 1,
            "result": {
                "entries": [
                    {
                        "key": "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
                        "xdr": "\(entryData.xdrEncoded!)",
                        "lastModifiedLedgerSeq": 999000
                    }
                ],
                "latestLedger": 1000000
            }
        }
        """
    }

    private func simulateResponseJson() -> String {
        let transactionData = SorobanTransactionDataXDR(
            resources: SorobanResourcesXDR(
                footprint: LedgerFootprintXDR(
                    readOnly: [],
                    readWrite: [LedgerKeyXDR.contractData(LedgerKeyContractDataXDR(
                        contract: try! SCAddressXDR(contractId: mockContractId),
                        key: SCValXDR.u32(1),
                        durability: .persistent
                    ))]),
                instructions: 1000,
                diskReadBytes: 100,
                writeBytes: 50
            ),
            resourceFee: 10000
        )
        return """
        {
            "jsonrpc": "2.0",
            "id": 1,
            "result": {
                "transactionData": "\(transactionData.xdrEncoded!)",
                "minResourceFee": "10000",
                "results": [{
                    "auth": [],
                    "xdr": "\(SCValXDR.void.xdrEncoded!)"
                }],
                "latestLedger": 12345
            }
        }
        """
    }

    /// A SUCCESS getTransaction result whose meta returns the created
    /// contract address, as required by GetTransactionResponse.createdContractId.
    private func deploySuccessResponseJson() -> String {
        let createdAddress = try! SCAddressXDR(contractId: mockContractId)
        let meta = TransactionMetaXDR.transactionMetaV3(TransactionMetaV3XDR(
            ext: .void,
            txChangesBefore: LedgerEntryChangesXDR(LedgerEntryChanges: []),
            operations: [],
            txChangesAfter: LedgerEntryChangesXDR(LedgerEntryChanges: []),
            sorobanMeta: SorobanTransactionMetaXDR(
                ext: .void,
                events: [],
                returnValue: SCValXDR.address(createdAddress),
                diagnosticEvents: [])))
        return """
        {
            "jsonrpc": "2.0",
            "id": 1,
            "result": {
                "status": "SUCCESS",
                "latestLedger": 12345,
                "latestLedgerCloseTime": "1234567890",
                "oldestLedger": 100,
                "resultXdr": "AAAAAwAAAAE=",
                "resultMetaXdr": "\(meta.xdrEncoded!)"
            }
        }
        """
    }

    private func deployRequest(constructorArgs: [SCValXDR]? = nil, salt: WrappedData32? = nil, tag: Data? = nil) -> DeployFromExternalRefRequest {
        if let tag = tag {
            return DeployFromExternalRefRequest(
                rpcUrl: mockRpcUrl,
                network: Network.testnet,
                sourceAccountKeyPair: keyPair,
                executableOwner: ownerStrKey(),
                tag: tag,
                constructorArgs: constructorArgs,
                salt: salt,
                enableServerLogging: false
            )
        }
        // Deliberately the String initializer, so the deploy-flow tests cover
        // the text-tag convenience end to end.
        return DeployFromExternalRefRequest(
            rpcUrl: mockRpcUrl,
            network: Network.testnet,
            sourceAccountKeyPair: keyPair,
            executableOwner: ownerStrKey(),
            tag: executableTag,
            constructorArgs: constructorArgs,
            salt: salt,
            enableServerLogging: false
        )
    }

    /// The host function of the invoke host function operation in the
    /// submitted envelope.
    private func submittedHostFunction(
        file: StaticString = #filePath, line: UInt = #line) throws -> HostFunctionXDR? {
        XCTAssertEqual(requestLog.envelopes.count, 1, file: file, line: line)
        guard let envelopeB64 = requestLog.envelopes.first else {
            return nil
        }
        let envelope = try TransactionEnvelopeXDR(xdr: envelopeB64)
        guard case .v1(let env) = envelope,
              case .invokeHostFunctionOp(let invokeOp) = env.tx.operations.first?.body else {
            XCTFail("expected a v1 envelope with an invoke host function operation",
                    file: file, line: line)
            return nil
        }
        return invokeOp.hostFunction
    }

    /// Runs the external-ref deploy flow with a pinned constructor argument and
    /// salt, asserting the returned client, request order and submitted
    /// envelope.
    private func assertDeployResolvesAndPinsTheEnvelope(
        file: StaticString = #filePath, line: UInt = #line) async throws {
        setupDeployFlowMock()

        let client = try await SorobanClient.deployFromExternalRef(
            deployRequest: deployRequest(constructorArgs: [SCValXDR.u32(7)], salt: fixedSalt))

        XCTAssertEqual(client.contractId, mockContractId, file: file, line: line)
        XCTAssertTrue(client.methodNames.contains("transfer"), file: file, line: line)
        // The reference resolves and the spec loads before submission; the
        // contract instance is never read.
        XCTAssertFalse(requestLog.entries.contains("contractData"), file: file, line: line)
        guard let tagIndex = requestLog.entries.firstIndex(of: "tag"),
              let codeIndex = requestLog.entries.firstIndex(of: "code"),
              let sendIndex = requestLog.entries.firstIndex(of: "send") else {
            XCTFail("Expected tag, code and send requests, got: \(requestLog.entries)",
                    file: file, line: line)
            return
        }
        XCTAssertLessThan(tagIndex, codeIndex, file: file, line: line)
        XCTAssertLessThan(codeIndex, sendIndex, file: file, line: line)

        guard let hostFunction = try submittedHostFunction(file: file, line: line),
              case .createContractV2(let createArgs) = hostFunction else {
            XCTFail("expected a createContractV2 host function", file: file, line: line)
            return
        }
        guard case .externalRef(let ref) = createArgs.executable else {
            XCTFail("expected an external ref executable", file: file, line: line)
            return
        }
        XCTAssertEqual(ref.executableOwner.contractId, ownerContractIdHex, file: file, line: line)
        XCTAssertEqual(ref.tag, Data(executableTag.utf8), file: file, line: line)
        guard case .fromAddress(let preimage) = createArgs.contractIDPreimage else {
            XCTFail("expected a fromAddress preimage", file: file, line: line)
            return
        }
        XCTAssertEqual(preimage.salt.wrapped, fixedSalt.wrapped, file: file, line: line)
        XCTAssertEqual(createArgs.constructorArgs.count, 1, file: file, line: line)
        XCTAssertEqual(createArgs.constructorArgs.first?.u32, 7, file: file, line: line)
    }

    // MARK: - deployFromExternalRef

    func testDeployResolvesAndPinsTheEnvelope() async throws {
        try await assertDeployResolvesAndPinsTheEnvelope()
    }

    func testDeployResolvesWhenAccountLedgerKeyContainsAAAABg() async throws {
        // The public key starts with 0x60, so the eight zero header bytes of
        // the account ledger key place "AAAABg" (the CONTRACT_DATA discriminant
        // prefix) at base64 offset 6. Matching decoded keys keeps the account
        // lookup routed to the account entry.
        keyPair = KeyPair(seed: try Seed(bytes: [UInt8](repeating: 0xd8, count: 32)))
        XCTAssertEqual(keyPair.publicKey.bytes.first, 0x60)
        let accountKeyBase64 = try XCTUnwrap(accountKey().xdrEncoded)
        XCTAssertTrue(accountKeyBase64.contains("AAAABg"),
                      "expected account ledger key base64 to contain AAAABg, got \(accountKeyBase64)")

        try await assertDeployResolvesAndPinsTheEnvelope()
        XCTAssertTrue(requestLog.entries.contains("account"))
    }

    func testDeployWithoutConstructorArgsUsesCreateContractV2WithEmptyVector() async throws {
        setupDeployFlowMock()

        let client = try await SorobanClient.deployFromExternalRef(
            deployRequest: deployRequest())

        XCTAssertEqual(client.contractId, mockContractId)

        guard let hostFunction = try submittedHostFunction(),
              case .createContractV2(let createArgs) = hostFunction else {
            XCTFail("expected a createContractV2 host function")
            return
        }
        guard case .externalRef(let ref) = createArgs.executable else {
            XCTFail("expected an external ref executable")
            return
        }
        XCTAssertEqual(ref.executableOwner.contractId, ownerContractIdHex)
        XCTAssertEqual(ref.tag, Data(executableTag.utf8))
        XCTAssertEqual(createArgs.constructorArgs.count, 0)
        guard case .fromAddress(let preimage) = createArgs.contractIDPreimage else {
            XCTFail("expected a fromAddress preimage")
            return
        }
        XCTAssertEqual(preimage.salt.wrapped.count, 32)
    }

    func testDeployWithEmptyConstructorArgsUsesCreateContractV2WithEmptyVector() async throws {
        setupDeployFlowMock()

        let client = try await SorobanClient.deployFromExternalRef(
            deployRequest: deployRequest(constructorArgs: []))

        XCTAssertEqual(client.contractId, mockContractId)

        guard let hostFunction = try submittedHostFunction(),
              case .createContractV2(let createArgs) = hostFunction else {
            XCTFail("expected a createContractV2 host function")
            return
        }
        guard case .externalRef(let ref) = createArgs.executable else {
            XCTFail("expected an external ref executable")
            return
        }
        XCTAssertEqual(ref.executableOwner.contractId, ownerContractIdHex)
        XCTAssertEqual(createArgs.constructorArgs.count, 0)
    }

    func testDeployFailsNamingOwnerAndTagWhenTagEntryMissing() async throws {
        setupDeployFlowMock(tagEntryExists: false)

        do {
            _ = try await SorobanClient.deployFromExternalRef(deployRequest: deployRequest())
            XCTFail("expected deployFailed for an unresolvable reference")
        } catch SorobanClientError.deployFailed(let message) {
            XCTAssertTrue(message.contains("does not resolve"), "unexpected message: \(message)")
            // A contract owner is spelled as its "C..." strkey.
            XCTAssertTrue(message.contains(ownerStrKey()), "unexpected message: \(message)")
            // A text tag renders in the message as its quoted escaped form.
            XCTAssertTrue(message.contains(#""token-v1""#), "unexpected message: \(message)")
        }
        // The failure happened before anything was submitted.
        XCTAssertEqual(requestLog.entries, ["tag"])
    }

    func testDeployFailsBeforeSubmittingWhenTheResolvedCodeDoesNotParse() async throws {
        // The token module followed by a section whose size runs past the end.
        setupDeployFlowMock(code: tokenWasm + Data([0x00, 0xa0, 0x8d, 0x06]))

        do {
            _ = try await SorobanClient.deployFromExternalRef(deployRequest: deployRequest())
            XCTFail("expected the parser error")
        } catch SorobanContractParserError.malformedModule(let offset, let message) {
            XCTAssertEqual(offset, tokenWasm.count + 1)
            XCTAssertEqual(message, "the section at offset \(tokenWasm.count) declares 100000 bytes, but 0 bytes follow its size")
        }
        // Only the reference and the code entry were read: nothing was simulated or submitted.
        XCTAssertEqual(requestLog.entries, ["tag", "code"])
    }

    func testDeployLoadsTheSpecByContractIdWhenTheCodeEntryIsMissing() async throws {
        setupDeployFlowMock(firstCodeMissing: true)

        let client = try await SorobanClient.deployFromExternalRef(deployRequest: deployRequest())

        XCTAssertEqual(client.contractId, mockContractId)
        XCTAssertTrue(client.methodNames.contains("transfer"))
        // The deployment was submitted; the instance and its code were read after it.
        XCTAssertEqual(requestLog.entries, ["tag", "code", "account", "simulate", "send", "getTx", "contractData", "code"])
    }

    func testDeployReportsTheConstructorContractErrorOfAFailedSimulation() async throws {
        setupDeployFlowMock(simulateBody: try SimulationFailureFixtures.body(SimulationFailureFixtures.caseA))

        do {
            _ = try await SorobanClient.deployFromExternalRef(deployRequest: deployRequest(constructorArgs: [SCValXDR.u32(7)]))
            XCTFail("expected simulationFailed")
        } catch let error as AssembledTransactionError {
            guard case .simulationFailed(let message) = error else {
                return XCTFail("expected simulationFailed, got \(error)")
            }
            XCTAssertEqual(message, "Simulation failed with error: HostError: Error(Context, InvalidAction)"
                            + " (contract error in diagnostic events: Error(Contract, #3201), contract "
                            + SimulationFailureFixtures.thresholdPolicy + ")")
            XCTAssertEqual(error.reportedContractError,
                           ReportedContractError(code: 3201, provenance: .diagnosticEvents,
                                                 contractId: SimulationFailureFixtures.thresholdPolicy))
        }
        XCTAssertTrue(requestLog.entries.contains("simulate"))
        XCTAssertFalse(requestLog.entries.contains("send"))
    }

    func testDeployWithBinaryTagUsesTheSameBytesForResolutionAndEnvelope() async throws {
        let binaryTag = Data([0xC0, 0x00, 0xFF, 0xFE])
        setupDeployFlowMock(tag: binaryTag)

        let client = try await SorobanClient.deployFromExternalRef(
            deployRequest: deployRequest(salt: fixedSalt, tag: binaryTag))

        XCTAssertEqual(client.contractId, mockContractId)
        // The mock serves the resolution only for the decoded ledger key built
        // from the exact binary tag bytes; a different executable-tag key fails the test.
        // The "tag" entry therefore pins that the resolution request carried
        // the executable-tag key of the exact bytes.
        XCTAssertTrue(requestLog.entries.contains("tag"), "resolution did not carry the binary-tag ledger key: \(requestLog.entries)")

        guard let hostFunction = try submittedHostFunction(),
              case .createContractV2(let createArgs) = hostFunction,
              case .externalRef(let ref) = createArgs.executable else {
            XCTFail("expected a createContractV2 host function with an external ref executable")
            return
        }
        // The submitted envelope carries the same bytes the resolution used.
        XCTAssertEqual(ref.tag, binaryTag)
        XCTAssertEqual(tagKeyB64(tag: ref.tag), tagKeyB64(tag: binaryTag))
        XCTAssertEqual(ref.executableOwner.contractId, ownerContractIdHex)
    }

    // MARK: - Builders

    func testCreateContractFromExternalRefBuilderRoundTrips() throws {
        let deployer = try SCAddressXDR(accountId: keyPair.accountId)
        let op = try InvokeHostFunctionOperation.forCreatingContractFromExternalRef(
            executableOwner: ownerAddress(), tag: executableTag, address: deployer, salt: fixedSalt)

        guard case .createContract(let createArgs) = op.hostFunction else {
            XCTFail("expected a createContract host function")
            return
        }
        guard case .externalRef(let ref) = createArgs.executable else {
            XCTFail("expected an external ref executable")
            return
        }
        XCTAssertEqual(ref.executableOwner.contractId, ownerContractIdHex)
        XCTAssertEqual(ref.tag, Data(executableTag.utf8))
        guard case .fromAddress(let preimage) = createArgs.contractIDPreimage else {
            XCTFail("expected a fromAddress preimage")
            return
        }
        XCTAssertEqual(preimage.salt.wrapped, fixedSalt.wrapped)

        // Byte-identical re-encode through the XDR layer.
        let encoded = op.hostFunction.xdrEncoded!
        let decoded = try HostFunctionXDR(xdr: encoded)
        XCTAssertEqual(decoded.xdrEncoded!, encoded)
    }

    func testCreateContractFromExternalRefWithConstructorBuilderRoundTrips() throws {
        let deployer = try SCAddressXDR(accountId: keyPair.accountId)
        let op = try InvokeHostFunctionOperation.forCreatingContractFromExternalRefWithConstructor(
            executableOwner: ownerAddress(), tag: executableTag, address: deployer,
            constructorArguments: [SCValXDR.u32(7)], salt: fixedSalt)

        guard case .createContractV2(let createArgs) = op.hostFunction else {
            XCTFail("expected a createContractV2 host function")
            return
        }
        guard case .externalRef(let ref) = createArgs.executable else {
            XCTFail("expected an external ref executable")
            return
        }
        XCTAssertEqual(ref.executableOwner.contractId, ownerContractIdHex)
        XCTAssertEqual(ref.tag, Data(executableTag.utf8))
        XCTAssertEqual(createArgs.constructorArgs.count, 1)
        XCTAssertEqual(createArgs.constructorArgs.first?.u32, 7)

        let encoded = op.hostFunction.xdrEncoded!
        let decoded = try HostFunctionXDR(xdr: encoded)
        XCTAssertEqual(decoded.xdrEncoded!, encoded)
    }

    func testCreateContractFromExternalRefBuilderPassesBinaryTagThrough() throws {
        let binaryTag = Data([0xC0, 0x00, 0xFF, 0xFE])
        let deployer = try SCAddressXDR(accountId: keyPair.accountId)
        let op = try InvokeHostFunctionOperation.forCreatingContractFromExternalRef(
            executableOwner: ownerAddress(), tag: binaryTag, address: deployer, salt: fixedSalt)

        guard case .createContract(let createArgs) = op.hostFunction,
              case .externalRef(let ref) = createArgs.executable else {
            XCTFail("expected a createContract host function with an external ref executable")
            return
        }
        XCTAssertEqual(ref.tag, binaryTag)

        let encoded = op.hostFunction.xdrEncoded!
        let decoded = try HostFunctionXDR(xdr: encoded)
        XCTAssertEqual(decoded.xdrEncoded!, encoded)
        guard case .createContract(let decodedArgs) = decoded,
              case .externalRef(let decodedRef) = decodedArgs.executable else {
            XCTFail("expected the decoded host function to carry an external ref executable")
            return
        }
        XCTAssertEqual(decodedRef.tag, binaryTag)
    }

    func testCreateContractFromExternalRefWithConstructorBuilderPassesBinaryTagThrough() throws {
        let binaryTag = Data([0xC0, 0x00, 0xFF, 0xFE])
        let deployer = try SCAddressXDR(accountId: keyPair.accountId)
        let op = try InvokeHostFunctionOperation.forCreatingContractFromExternalRefWithConstructor(
            executableOwner: ownerAddress(), tag: binaryTag, address: deployer,
            constructorArguments: [SCValXDR.u32(7)], salt: fixedSalt)

        guard case .createContractV2(let createArgs) = op.hostFunction,
              case .externalRef(let ref) = createArgs.executable else {
            XCTFail("expected a createContractV2 host function with an external ref executable")
            return
        }
        XCTAssertEqual(ref.tag, binaryTag)

        let encoded = op.hostFunction.xdrEncoded!
        let decoded = try HostFunctionXDR(xdr: encoded)
        XCTAssertEqual(decoded.xdrEncoded!, encoded)
        guard case .createContractV2(let decodedArgs) = decoded,
              case .externalRef(let decodedRef) = decodedArgs.executable else {
            XCTFail("expected the decoded host function to carry an external ref executable")
            return
        }
        XCTAssertEqual(decodedRef.tag, binaryTag)
    }

    func testBuilderStringOverloadsEncodeTheTagAsUtf8Once() throws {
        // A non-ASCII tag exposes any second encoding pass: the UTF-8 bytes of
        // the text are not themselves valid input for another round.
        let textTag = "tøken-火"
        let deployer = try SCAddressXDR(accountId: keyPair.accountId)

        let op = try InvokeHostFunctionOperation.forCreatingContractFromExternalRef(
            executableOwner: ownerAddress(), tag: textTag, address: deployer, salt: fixedSalt)
        guard case .createContract(let createArgs) = op.hostFunction,
              case .externalRef(let ref) = createArgs.executable else {
            XCTFail("expected a createContract host function with an external ref executable")
            return
        }
        XCTAssertEqual(ref.tag, Data(textTag.utf8))

        let opV2 = try InvokeHostFunctionOperation.forCreatingContractFromExternalRefWithConstructor(
            executableOwner: ownerAddress(), tag: textTag, address: deployer,
            constructorArguments: [], salt: fixedSalt)
        guard case .createContractV2(let createArgsV2) = opV2.hostFunction,
              case .externalRef(let refV2) = createArgsV2.executable else {
            XCTFail("expected a createContractV2 host function with an external ref executable")
            return
        }
        XCTAssertEqual(refV2.tag, Data(textTag.utf8))
    }

    func testBuilderRejectsNonContractExecutableOwner() throws {
        let deployer = try SCAddressXDR(accountId: keyPair.accountId)
        let nonContractOwners: [SCAddressXDR] = [
            try SCAddressXDR(accountId: keyPair.accountId),
            SCAddressXDR.muxedAccount(MuxedAccountMed25519XDR(id: 1, sourceAccountEd25519: [UInt8](repeating: 0, count: 32))),
            SCAddressXDR.claimableBalanceId(ClaimableBalanceIDXDR.claimableBalanceIDTypeV0(WrappedData32(Data(count: 32)))),
            SCAddressXDR.liquidityPoolId(WrappedData32(Data(count: 32))),
        ]

        for owner in nonContractOwners {
            XCTAssertThrowsError(try InvokeHostFunctionOperation.forCreatingContractFromExternalRef(
                executableOwner: owner, tag: executableTag, address: deployer, salt: fixedSalt)) { error in
                guard case StellarSDKError.invalidArgument(let message) = error else {
                    return XCTFail("expected StellarSDKError.invalidArgument, got \(error)")
                }
                XCTAssertTrue(message.contains("only a contract can hold the executable tag entry"),
                              "unexpected message: \(message)")
            }
            XCTAssertThrowsError(try InvokeHostFunctionOperation.forCreatingContractFromExternalRefWithConstructor(
                executableOwner: owner, tag: executableTag, address: deployer,
                constructorArguments: [SCValXDR.u32(7)], salt: fixedSalt)) { error in
                guard case StellarSDKError.invalidArgument(let message) = error else {
                    return XCTFail("expected StellarSDKError.invalidArgument, got \(error)")
                }
                XCTAssertTrue(message.contains("only a contract can hold the executable tag entry"),
                              "unexpected message: \(message)")
            }
        }
    }

    func testBuilderGeneratesRandomSaltWhenOmitted() throws {
        let deployer = try SCAddressXDR(accountId: keyPair.accountId)
        let op = try InvokeHostFunctionOperation.forCreatingContractFromExternalRef(
            executableOwner: ownerAddress(), tag: executableTag, address: deployer)

        guard case .createContract(let createArgs) = op.hostFunction,
              case .fromAddress(let preimage) = createArgs.contractIDPreimage else {
            XCTFail("expected a createContract host function with a fromAddress preimage")
            return
        }
        XCTAssertEqual(preimage.salt.wrapped.count, 32)
    }

    // MARK: - deriveContractId

    func testDeriveContractIdMatchesTheSharedCrossSdkVectors() throws {
        // Shared vectors pinned across the Soneso SDKs; independently computed
        // (js-stellar-base and a hand-encoded preimage), never from this
        // implementation.
        let salt = Data(repeating: 0x11, count: 32)
        let accountDeployer = try SCAddressXDR(
            accountId: "GABAEAQCAIBAEAQCAIBAEAQCAIBAEAQCAIBAEAQCAIBAEAQCAIBAEJXA")

        XCTAssertEqual(
            try ContractIdUtils.deriveContractId(
                deployer: accountDeployer, salt: salt, network: Network.testnet),
            "CADHEGA2PTPG6IJXYA62AY6JUQLQWOHRYX7A6FAZ4GL747OLBDQU7QXR")
        XCTAssertEqual(
            try ContractIdUtils.deriveContractId(
                deployer: accountDeployer, salt: salt, network: Network.public),
            "CC22JLXJCLGHDQDBHJXTOEAFRM7GIS3D7CBQXR7M22HMWYNPUUPH6GKV")

        let contractDeployer = try SCAddressXDR(
            contractId: "3f0918bf77f7e30fe942e4bc2ce903ffa2d80e7f3e1f82ba58877f0eb73df0b7")

        XCTAssertEqual(
            try ContractIdUtils.deriveContractId(
                deployer: contractDeployer, salt: salt, network: Network.testnet),
            "CBU52TQFSCXOGX5OOE6QQKBRD3XNXAS2MRLI2XFKLGEODECDADE32QYU")
        XCTAssertEqual(
            try ContractIdUtils.deriveContractId(
                deployer: contractDeployer, salt: salt, network: Network.public),
            "CAXJ2CGFFIGYDFF55V64NWWUASL7IMAZTVVECYOKOVQWF4KQGXP2HH3U")
    }

    func testDeriveContractIdRejectsWrongSaltLength() throws {
        let deployer = try SCAddressXDR(
            accountId: "GABAEAQCAIBAEAQCAIBAEAQCAIBAEAQCAIBAEAQCAIBAEAQCAIBAEJXA")

        // 31 for the off-by-one, 64 for the likeliest real mistake: a hex
        // string's byte length where raw bytes are expected.
        for length in [31, 64] {
            do {
                _ = try ContractIdUtils.deriveContractId(
                    deployer: deployer,
                    salt: Data(repeating: 0x11, count: length),
                    network: Network.testnet)
                XCTFail("expected invalidArgument for salt length \(length)")
            } catch StellarSDKError.invalidArgument(let message) {
                XCTAssertTrue(message.contains("must be exactly 32 bytes, got \(length)"),
                              "unexpected message: \(message)")
            }
        }
    }
}
