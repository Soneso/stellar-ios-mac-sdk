//
//  Sep29DocTest.swift
//  stellarsdkUnitTests
//
//  Runs the examples of docs/sep/sep-29.md against mocked endpoints.
//

import XCTest
import stellarsdk

class Sep29DocTest: XCTestCase {

    private let sdk = StellarSDK.testNet()

    private var senderKeyPair: KeyPair!
    private var destinationId: String!

    private var destinationMock: EndpointMock!
    private var secondDestinationMock: EndpointMock!
    private var submissionMock: EndpointMock!

    override func setUpWithError() throws {
        URLProtocol.registerClass(ServerMock.self)
        senderKeyPair = try KeyPair.generateRandomKeyPair()
        destinationId = try KeyPair.generateRandomKeyPair().accountId
        submissionMock = .horizonSubmission()
    }

    override func tearDown() {
        ServerMock.removeAll()
    }

    /// docs/sep/sep-29.md, "Quick Example"
    func testRebuildPaymentWithMemoWhenDestinationRequiresIt() async throws {
        destinationMock = .horizonAccount(destinationId, requiresMemo: true)
        let paymentOp = try payment(to: destinationId)

        let transaction = try signedTransaction([paymentOp])
        let submitEnum = await sdk.transactions.submitTransaction(transaction: transaction)

        guard case .destinationRequiresMemo(let accountId) = submitEnum else { return XCTFail("\(submitEnum)") }
        XCTAssertEqual(accountId, destinationId)
        XCTAssertEqual(submissionMock.requests.count, 0)

        let transactionWithMemo = try signedTransaction([paymentOp], memo: Memo.text("user-123"))
        let retryEnum = await sdk.transactions.submitTransaction(transaction: transactionWithMemo)

        guard case .success(let response) = retryEnum else { return XCTFail("\(retryEnum)") }
        XCTAssertEqual(response.transactionHash, "abc123")
        try assertSubmitted(transactionWithMemo)
        XCTAssertEqual(destinationMock.requests.count, 1)
    }

    /// docs/sep/sep-29.md, "Setting Memo Requirement on Your Account"
    func testSetAndRemoveMemoRequirement() async throws {
        for value in [Data("1".utf8), nil] {
            submissionMock = .horizonSubmission()
            let memoRequirement = ManageDataOperation(sourceAccountId: nil, name: "config.memo_required", data: value)

            let submitEnum = await sdk.transactions.submitTransaction(
                transaction: try signedTransaction([memoRequirement]),
                skipMemoRequiredCheck: true
            )

            guard case .success = submitEnum else { return XCTFail("\(submitEnum)") }
            let submitted = try submissionMock.submittedTransaction(signedBy: [senderKeyPair])
            XCTAssertEqual(submitted.operations.count, 1)
            let operation = try XCTUnwrap(submitted.operations.first as? ManageDataOperation)
            XCTAssertEqual(operation.name, "config.memo_required")
            XCTAssertEqual(operation.data, value)
        }
    }

    /// docs/sep/sep-29.md, "Checking Multiple Destinations"
    func testReportFirstDestinationThatRequiresMemo() async throws {
        let secondDestinationId = try KeyPair.generateRandomKeyPair().accountId
        destinationMock = .horizonAccount(destinationId)
        secondDestinationMock = .horizonAccount(secondDestinationId, requiresMemo: true)

        let submitEnum = await sdk.transactions.submitTransaction(
            transaction: try signedTransaction([payment(to: destinationId), payment(to: secondDestinationId)])
        )

        guard case .destinationRequiresMemo(let accountId) = submitEnum else { return XCTFail("\(submitEnum)") }
        XCTAssertEqual(accountId, secondDestinationId)
        XCTAssertEqual(destinationMock.requests.count, 1)
        XCTAssertEqual(secondDestinationMock.requests.count, 1)
        XCTAssertEqual(submissionMock.requests.count, 0)
    }

    /// docs/sep/sep-29.md, "Account Merge Operations"
    func testRebuildAccountMergeWithMemoWhenDestinationRequiresIt() async throws {
        destinationMock = .horizonAccount(destinationId, requiresMemo: true)
        let mergeOp = try AccountMergeOperation(destinationAccountId: destinationId, sourceAccountId: nil)

        let transaction = try signedTransaction([mergeOp])
        let submitEnum = await sdk.transactions.submitTransaction(transaction: transaction)

        guard case .destinationRequiresMemo(let accountId) = submitEnum else { return XCTFail("\(submitEnum)") }
        XCTAssertEqual(accountId, destinationId)
        XCTAssertEqual(submissionMock.requests.count, 0)

        let transactionWithMemo = try signedTransaction([mergeOp], memo: Memo.text("closing-account"))
        let retryEnum = await sdk.transactions.submitTransaction(transaction: transactionWithMemo)

        guard case .success = retryEnum else { return XCTFail("\(retryEnum)") }
        try assertSubmitted(transactionWithMemo)
        XCTAssertEqual(destinationMock.requests.count, 1)
    }

    /// docs/sep/sep-29.md, "Multiplexed Accounts (M-addresses)"
    func testPayToMuxedAccountWithoutLookup() async throws {
        destinationMock = .horizonAccount(destinationId, requiresMemo: true)
        let muxedDestination = try MuxedAccount(accountId: destinationId, id: 12345)

        let transaction = try signedTransaction([payment(to: muxedDestination.accountId)])
        let submitEnum = await sdk.transactions.submitTransaction(transaction: transaction)

        guard case .success = submitEnum else { return XCTFail("\(submitEnum)") }
        XCTAssertEqual(destinationMock.requests.count, 0)
        try assertSubmitted(transaction)
    }

    /// docs/sep/sep-29.md, "Error Handling"
    func testSubmitPaymentToMissingAccount() async throws {
        destinationMock = .horizonMissingAccount(destinationId)

        let transaction = try signedTransaction([payment(to: destinationId)])
        let submitEnum = await sdk.transactions.submitTransaction(transaction: transaction)

        guard case .success = submitEnum else { return XCTFail("\(submitEnum)") }
        XCTAssertEqual(destinationMock.requests.count, 1)
        try assertSubmitted(transaction)
    }

    /// docs/sep/sep-29.md, "Error Handling"
    func testReportFailedLookupOfDestination() async throws {
        destinationMock = EndpointMock(host: EndpointMock.horizonHost, path: "/accounts/\(destinationId!)",
                                       statusCode: 500, body: "{}")

        let submitEnum = await sdk.transactions.submitTransaction(
            transaction: try signedTransaction([payment(to: destinationId)])
        )

        guard case .failure(.internalServerError) = submitEnum else { return XCTFail("\(submitEnum)") }
        XCTAssertEqual(destinationMock.requests.count, 1)
        XCTAssertEqual(submissionMock.requests.count, 0)
    }

    // MARK: - Helpers

    private func payment(to destinationAccountId: String) throws -> PaymentOperation {
        try PaymentOperation(
            sourceAccountId: nil,
            destinationAccountId: destinationAccountId,
            asset: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
            amount: 100.0
        )
    }

    private func signedTransaction(_ operations: [stellarsdk.Operation], memo: Memo = Memo.none) throws -> Transaction {
        let transaction = try Transaction(
            sourceAccount: Account(keyPair: senderKeyPair, sequenceNumber: 1),
            operations: operations,
            memo: memo,
            maxOperationFee: 100
        )
        try transaction.sign(keyPair: senderKeyPair, network: Network.testnet)
        return transaction
    }

    /// Checks that `transaction` was submitted, and nothing else.
    private func assertSubmitted(_ transaction: Transaction, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(try submissionMock.singleRequest(file: file, line: line).formFields(),
                       ["tx": try transaction.encodedEnvelope()], file: file, line: line)
    }
}
