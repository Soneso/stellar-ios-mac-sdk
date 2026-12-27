//
//  HorizonMock.swift
//  stellarsdkUnitTests
//

import XCTest
import stellarsdk

/// Mocks of the Horizon server that `StellarSDK.testNet()` uses.
extension EndpointMock {

    static let horizonHost = "horizon-testnet.stellar.org"

    /// Answers the lookup of an account.
    ///
    /// - Parameters:
    ///   - requiresMemo: Sets the data entry with which an account asks for a memo (SEP-29).
    ///   - controlsAuthorization: Sets the two flags that the issuer of a regulated asset needs (SEP-8).
    static func horizonAccount(_ accountId: String, sequenceNumber: Int64 = 0, requiresMemo: Bool = false,
                               controlsAuthorization: Bool = false) -> EndpointMock {
        EndpointMock(host: horizonHost, path: "/accounts/\(accountId)", body: """
            {
                "_links": {
                    "self": {"href": ""}, "transactions": {"href": ""}, "operations": {"href": ""},
                    "payments": {"href": ""}, "effects": {"href": ""}, "offers": {"href": ""},
                    "trades": {"href": ""}, "data": {"href": ""}
                },
                "account_id": "\(accountId)",
                "sequence": "\(sequenceNumber)",
                "paging_token": "",
                "subentry_count": 0,
                "last_modified_ledger": 1,
                "thresholds": {"low_threshold": 0, "med_threshold": 0, "high_threshold": 0},
                "flags": {"auth_required": \(controlsAuthorization), "auth_revocable": \(controlsAuthorization)},
                "balances": [],
                "signers": [],
                "data": \(requiresMemo ? #"{"config.memo_required": "MQ=="}"# : "{}")
            }
            """)
    }

    /// Answers the lookup of an account that does not exist.
    static func horizonMissingAccount(_ accountId: String) -> EndpointMock {
        EndpointMock(host: horizonHost, path: "/accounts/\(accountId)", statusCode: 404, body: """
            {"type": "https://stellar.org/horizon-errors/not_found", "title": "Resource Missing", "status": 404}
            """)
    }

    /// Accepts every submitted transaction.
    static func horizonSubmission() -> EndpointMock {
        EndpointMock(method: "POST", host: horizonHost, path: "/transactions") { _, request in
            guard let envelope = try? request.formFields()["tx"] else { return nil }
            return """
                {
                    "_links": {
                        "self": {"href": ""}, "account": {"href": ""}, "ledger": {"href": ""},
                        "operations": {"href": ""}, "effects": {"href": ""}, "precedes": {"href": ""},
                        "succeeds": {"href": ""}
                    },
                    "id": "abc123",
                    "hash": "abc123",
                    "successful": true,
                    "paging_token": "1",
                    "ledger": 1,
                    "created_at": "2030-01-01T00:00:00Z",
                    "source_account": "",
                    "source_account_sequence": "1",
                    "fee_account": "",
                    "fee_charged": "100",
                    "max_fee": "100",
                    "operation_count": 1,
                    "memo_type": "none",
                    "signatures": [],
                    "envelope_xdr": "\(envelope)",
                    "result_xdr": "AAAAAAAAAGQAAAAAAAAAAQAAAAAAAAAGAAAAAAAAAAA=",
                    "fee_meta_xdr": "AAAAAA=="
                }
                """
        }
    }

    /// The transaction submitted to `horizonSubmission()`.
    ///
    /// The test fails unless there is exactly one, with exactly the signatures of `signers` in this order.
    func submittedTransaction(signedBy signers: [KeyPair],
                              file: StaticString = #filePath, line: UInt = #line) throws -> Transaction {
        let fields = try singleRequest(file: file, line: line).formFields()
        XCTAssertEqual(Array(fields.keys), ["tx"], file: file, line: line)
        let envelope = try XCTUnwrap(fields["tx"], file: file, line: line)
        return try decodeTransaction(envelope, signedBy: signers, file: file, line: line)
    }
}

/// The transaction in `envelope`; the test fails unless it has exactly the signatures of `signers` for the
/// test network, in this order.
func decodeTransaction(_ envelope: String, signedBy signers: [KeyPair],
                       file: StaticString = #filePath, line: UInt = #line) throws -> Transaction {
    let transaction = try Transaction(envelopeXdr: envelope)
    let hash = try [UInt8](transaction.getTransactionHashData(network: .testnet))
    let signatures = try TransactionEnvelopeXDR(fromBase64: envelope).txSignatures
    XCTAssertEqual(signatures.map(\.hint.wrapped), signers.map { Data($0.publicKey.bytes.suffix(4)) },
                   file: file, line: line)
    for (signature, signer) in zip(signatures, signers) {
        XCTAssertTrue(try signer.verify(signature: [UInt8](signature.signature), message: hash),
                      "signature of \(signer.accountId)", file: file, line: line)
    }
    return transaction
}
