//
//  ErrorHandlingDocOfflineTest.swift
//  stellarsdkUnitTests
//
//  Runs the examples of docs/error-handling.md that need no network.
//

import XCTest
import stellarsdk

class ErrorHandlingDocOfflineTest: XCTestCase {

    private let accountId = "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ"
    private let contractId = "CDZJIDQW5WTPAZ64PGIJGVEIDNK72LL3LKUZWG3G6GWXYQKI2JNIVFNV"

    private var rpcMock: EndpointMock!

    override func setUp() {
        URLProtocol.registerClass(ServerMock.self)
    }

    override func tearDown() {
        ServerMock.removeAll()
    }

    /// docs/error-handling.md, "Soroban Client Errors"
    func testCatchSorobanClientErrors() async throws {
        rpcMock = EndpointMock(method: "POST", host: "soroban-testnet.stellar.org", path: "", body: """
        {"jsonrpc": "2.0", "id": "1",
         "result": {"latestLedger": 1000000, "error": "HostError: Error(Contract, #8)"}}
        """)
        let transfer = SCSpecFunctionV0XDR(doc: "", name: "transfer", inputs: [], outputs: [])
        let client = try SorobanClient.forSpecEntries(
            specEntries: [.functionV0(transfer)],
            options: ClientOptions(sourceAccountKeyPair: try KeyPair(accountId: accountId),
                                   contractId: contractId,
                                   network: .testnet,
                                   rpcUrl: "https://soroban-testnet.stellar.org"),
            readOnly: true)

        let unknownMethod = await errorText(invoking: "transfers", with: client)
        XCTAssertEqual(unknownMethod, "Method does not exist: Method 'transfers' does not exist.")
        XCTAssertEqual(rpcMock.requests.count, 0)

        let failedSimulation = await errorText(invoking: "transfer", with: client)
        XCTAssertEqual(failedSimulation, "Simulation failed: Simulation failed with error: "
            + "HostError: Error(Contract, #8)")
        let request = try rpcMock.singleRequest().jsonFields()
        XCTAssertEqual(request["method"] as? String, "simulateTransaction")
        let envelope = try XCTUnwrap((request["params"] as? [String: Any])?["transaction"] as? String)
        let invocation = try XCTUnwrap(
            Transaction(envelopeXdr: envelope).operations.first as? InvokeHostFunctionOperation)
        XCTAssertEqual(try invocation.hostFunction.toXdrJson(), #"{"invoke_contract":{"#
            + #""contract_address":"\#(contractId)","function_name":"transfer","args":[]}}"#)
    }

    /// docs/error-handling.md, "StellarSDKError"
    func testCatchValidationError() throws {
        let account = try Account(accountId: accountId, sequenceNumber: 1)

        XCTAssertThrowsError(try Transaction(sourceAccount: account, operations: [], memo: nil)) { error in
            guard let error = error as? StellarSDKError else { return XCTFail("\(error)") }
            switch error {
            case .invalidArgument(let message):
                XCTAssertEqual(message, "At least one operation required")
            case .xdrDecodingError, .xdrEncodingError, .encodingError, .decodingError:
                XCTFail("\(error)")
            }
        }
    }

    /// docs/error-handling.md, "Key Validation Errors"
    func testDistinguishMalformedAccountIds() throws {
        XCTAssertEqual(try accountId.decodeEd25519PublicKey(),
                       try Data(base16Encoded: "3f0c34bf93ad0d9971d04ccc90f705511c838aad9734a4a2fb0d7a03fc7fe89a"))

        for malformed in ["NOT_A_VALID_KEY", String(accountId.dropLast())] {
            XCTAssertThrowsError(try malformed.decodeEd25519PublicKey(), malformed) { error in
                guard case KeyUtilsError.invalidEncodedString = error else { return XCTFail("\(error)") }
            }
        }
        XCTAssertThrowsError(try contractId.decodeEd25519PublicKey()) { error in
            guard case KeyUtilsError.invalidVersionByte = error else { return XCTFail("\(error)") }
        }
        XCTAssertThrowsError(try (accountId.dropLast() + "A").decodeEd25519PublicKey()) { error in
            guard case KeyUtilsError.invalidChecksum = error else { return XCTFail("\(error)") }
        }
    }

    // MARK: - Helpers

    /// The text the page's `catch` clauses print for the error of an invocation; nil for a success.
    private func errorText(invoking method: String, with client: SorobanClient) async -> String? {
        do {
            _ = try await client.invokeMethod(name: method, args: [])
            return nil
        } catch let error as SorobanClientError {
            switch error {
            case .methodNotFound(let message):
                return "Method does not exist: \(message)"
            case .invokeFailed, .deployFailed, .installFailed:
                return "\(error)"
            }
        } catch let error as AssembledTransactionError {
            switch error {
            case .simulationFailed(let message):
                return "Simulation failed: \(message)"
            case .restoreNeeded, .automaticRestoreFailed, .missingPrivateKey, .multipleSignersRequired,
                 .sendFailed, .notYetSimulated, .notYetAssembled, .notYetSigned, .isReadCall,
                 .unexpectedTxType, .pollInterrupted:
                return "\(error)"
            }
        } catch {
            return "\(error)"
        }
    }
}
