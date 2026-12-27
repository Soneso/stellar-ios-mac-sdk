//
//  ErrorHandlingDocTest.swift
//  stellarsdkIntegrationTests
//
//  Runs the examples of docs/error-handling.md that need testnet, with the example of
//  docs/getting-started.md that shows the same.
//

import XCTest
import stellarsdk

private let sdk = StellarSDK.testNet()

class ErrorHandlingDocTest: XCTestCase {

    /// docs/error-handling.md, "Handling Submission Results"
    /// docs/error-handling.md, "Extracting Result Codes"
    func testExtractResultCodes() async throws {
        let (sourceKeyPair, destinationKeyPair) = try await sdk.twoFundedKeyPairs()
        let account = try await sdk.accounts.getAccountDetails(accountId: sourceKeyPair.accountId).get()
        // Friendbot starts an account with 10,000 XLM.
        let transaction = try Transaction(sourceAccount: account,
                                          operations: [try payment(of: 10_001, to: destinationKeyPair.accountId)],
                                          memo: nil)
        try transaction.sign(keyPair: sourceKeyPair, network: .testnet)

        let submitResponse = await sdk.transactions.submitTransaction(transaction: transaction)
        switch submitResponse {
        case .success(let details):
            XCTFail("the payment above the balance was accepted: \(details.transactionHash)")
        case .destinationRequiresMemo(let destinationAccountId):
            throw HorizonTestError.destinationRequiresMemo(accountId: destinationAccountId)
        case .failure(let error):
            guard case .badRequest(let message, let errorResponse) = error else {
                throw HorizonTestError.request(error)
            }
            XCTAssertTrue(message.contains("tx_failed"))
            let extras = try XCTUnwrap(errorResponse?.extras)
            let resultCodes = try XCTUnwrap(extras.resultCodes)
            XCTAssertEqual(resultCodes.transaction, "tx_failed")
            XCTAssertEqual(resultCodes.operations, ["op_underfunded"])

            let resultXdr = try XCTUnwrap(extras.resultXdr)
            let result = try XDRDecoder.decode(TransactionResultXDR.self, data: try XCTUnwrap(Data(base64Encoded: resultXdr)))
            guard case .failed(let operationResults) = result.result,
                  case .tr(.paymentResult(.underfunded))? = operationResults.first else {
                return XCTFail("the result XDR does not hold an underfunded payment")
            }
        }
    }

    /// docs/error-handling.md, "Fixing tx_bad_seq"
    func testReloadAccountAfterBadSequenceNumber() async throws {
        let (sourceKeyPair, destinationKeyPair) = try await sdk.twoFundedKeyPairs()
        let firstAccount = try await sdk.accounts.getAccountDetails(accountId: sourceKeyPair.accountId).get()
        let staleSequenceNumber = firstAccount.sequenceNumber
        let first = try await sdk.submit([try payment(of: 1, to: destinationKeyPair.accountId)], source: firstAccount, signers: [sourceKeyPair])

        // Horizon answers a repeated transaction with its earlier result, so this one pays another amount.
        let staleAccount = Account(keyPair: sourceKeyPair, sequenceNumber: staleSequenceNumber)
        let staleTransaction = try Transaction(sourceAccount: staleAccount, operations: [try payment(of: 2, to: destinationKeyPair.accountId)], memo: nil)
        try staleTransaction.sign(keyPair: sourceKeyPair, network: .testnet)
        let staleResponse = await sdk.transactions.submitTransaction(transaction: staleTransaction)
        guard case .failure(.badRequest(_, let errorResponse)) = staleResponse else {
            return XCTFail("the used sequence number was not refused as a bad request")
        }
        XCTAssertEqual(errorResponse?.extras?.resultCodes?.transaction, "tx_bad_seq")
        _ = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: first.transactionHash).get()
        }

        let accountResponse = await sdk.accounts.getAccountDetails(accountId: sourceKeyPair.accountId)
        guard case .success(let account) = accountResponse else {
            return XCTFail("the source account was not loaded")
        }
        let transaction = try Transaction(
            sourceAccount: account,
            operations: [try payment(of: 10.0, to: destinationKeyPair.accountId)],
            memo: nil
        )
        try transaction.sign(keyPair: sourceKeyPair, network: .testnet)
        let submitResponse = await sdk.transactions.submitTransaction(transaction: transaction)
        switch submitResponse {
        case .success(let details):
            XCTAssertEqual(details.sourceAccountSequence, String(staleSequenceNumber + 2))
        case .destinationRequiresMemo(let destinationAccountId):
            throw HorizonTestError.destinationRequiresMemo(accountId: destinationAccountId)
        case .failure(let error):
            throw HorizonTestError.request(error)
        }
    }

    /// docs/error-handling.md, "Setting Appropriate Fees"
    func testSetFeeFromFeeStats() async throws {
        let (sourceKeyPair, destinationKeyPair) = try await sdk.twoFundedKeyPairs()
        let account = try await sdk.accounts.getAccountDetails(accountId: sourceKeyPair.accountId).get()

        let feeResponse = await sdk.feeStats.getFeeStats()
        switch feeResponse {
        case .success(let feeStats):
            let fee = try XCTUnwrap(UInt32(feeStats.maxFee.p90), "not a fee: \(feeStats.maxFee.p90)")
            let transaction = try Transaction(
                sourceAccount: account,
                operations: [try payment(of: 10.0, to: destinationKeyPair.accountId)],
                memo: nil,
                maxOperationFee: fee
            )
            try transaction.sign(keyPair: sourceKeyPair, network: .testnet)
            let submitted = try await sdk.transactions.submitTransaction(transaction: transaction).get()
            let shown = try await readIngested {
                try await sdk.transactions.getTransactionDetails(transactionHash: submitted.transactionHash).get()
            }
            XCTAssertEqual(shown.maxFee, String(fee))
        case .failure(let error):
            throw HorizonTestError.request(error)
        }
    }

    /// docs/error-handling.md, "Horizon Query Errors"
    /// docs/getting-started.md, "Horizon Request Errors"
    func testHorizonQueryErrors() async throws {
        let unfundedAccountId = try KeyPair.generateRandomKeyPair().accountId
        let response = await sdk.accounts.getAccountDetails(accountId: unfundedAccountId)
        switch response {
        case .success:
            XCTFail("Horizon returned an account that was never created")
        case .failure(let error):
            switch error {
            case .notFound(let message, let errorResponse):
                XCTAssertTrue(message.contains("Resource Missing"))
                let problem = try XCTUnwrap(errorResponse)
                XCTAssertEqual(problem.httpStatusCode, 404)
                XCTAssertEqual(problem.title, "Resource Missing")
                XCTAssertFalse(try XCTUnwrap(problem.detail).isEmpty)
            default:
                throw HorizonTestError.request(error)
            }
        }

        let malformedResponse = await sdk.accounts.getAccountDetails(accountId: "GINVALIDACCOUNTID")
        switch malformedResponse {
        case .success:
            XCTFail("Horizon returned an account for a malformed ID")
        case .failure(let error):
            switch error {
            case .badRequest(let message, let errorResponse):
                XCTAssertTrue(message.contains("Bad Request"))
                let problem = try XCTUnwrap(errorResponse)
                XCTAssertEqual(problem.httpStatusCode, 400)
                XCTAssertEqual(problem.extras?.invalidField, "account_id")
            default:
                throw HorizonTestError.request(error)
            }
        }
    }

    /// docs/error-handling.md, "Sending Soroban Transactions"
    /// docs/error-handling.md, "Polling Transaction Status"
    func testSorobanTransactionStatus() async throws {
        let sorobanServer = SorobanServer(endpoint: testnetRpcUrl)
        let sourceKeyPair = try await sorobanServer.fundedKeyPair()
        let unsignedTransaction = try await sorobanServer.buildTransaction(try payment(of: 1, to: sourceKeyPair.accountId), source: sourceKeyPair)

        let sendResponse = await sorobanServer.sendTransaction(transaction: unsignedTransaction)
        switch sendResponse {
        case .success(let result):
            XCTAssertEqual(result.status, SendTransactionResponse.STATUS_ERROR)
            XCTAssertEqual(result.transactionId, try unsignedTransaction.getTransactionHash(network: .testnet))
            guard case .badAuth = try XCTUnwrap(result.errorResult).result else {
                return XCTFail("the result does not name the missing signature")
            }
        case .failure(let error):
            throw SorobanTestError.request(error)
        }

        let unknownHash = randomBytes32().base16EncodedString()
        let txResponse = await sorobanServer.getTransaction(transactionHash: unknownHash)
        switch txResponse {
        case .success(let txInfo):
            XCTAssertEqual(txInfo.status, GetTransactionResponse.STATUS_NOT_FOUND)
        case .failure(let error):
            throw SorobanTestError.request(error)
        }
    }

    private func payment(of amount: Decimal, to destinationAccountId: String) throws -> PaymentOperation {
        return try PaymentOperation(
            sourceAccountId: nil,
            destinationAccountId: destinationAccountId,
            asset: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
            amount: amount
        )
    }
}
