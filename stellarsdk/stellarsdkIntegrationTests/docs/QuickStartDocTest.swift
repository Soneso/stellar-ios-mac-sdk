//
//  QuickStartDocTest.swift
//  stellarsdkIntegrationTests
//
//  Runs the examples of docs/quick-start.md that need testnet.
//

import XCTest
import stellarsdk

private let sdk = StellarSDK.testNet()

class QuickStartDocTest: XCTestCase {

    /// docs/quick-start.md, "Creating Accounts"
    func testCreateAccount() async throws {
        let keyPair = try KeyPair.generateRandomKeyPair()

        let response = await sdk.accounts.createTestAccount(accountId: keyPair.accountId)
        switch response {
        case .success:
            break
        case .failure(let error):
            throw HorizonTestError.request(error)
        }

        let account = try await readIngested {
            try await sdk.accounts.getAccountDetails(accountId: keyPair.accountId).get()
        }
        XCTAssertEqual(account.balances.map(\.balance), ["10000.0000000"])
    }

    /// docs/quick-start.md, "Your First Transaction"
    /// docs/quick-start.md, "Complete Example"
    func testSendPayments() async throws {
        let alice = try KeyPair.generateRandomKeyPair()
        let bob = try KeyPair.generateRandomKeyPair()
        let destination = try KeyPair.generateRandomKeyPair()
        async let aliceFunding: Void = fundTestAccountAndAwaitVisibility(accountId: alice.accountId, horizon: sdk)
        async let bobFunding: Void = fundTestAccountAndAwaitVisibility(accountId: bob.accountId, horizon: sdk)
        async let destinationFunding: Void = fundTestAccountAndAwaitVisibility(accountId: destination.accountId, horizon: sdk)
        _ = try await (aliceFunding, bobFunding, destinationFunding)

        try await assertPayment(of: 10.0, from: alice, to: destination.accountId, readBackAs: "10.0000000")
        try await assertPayment(of: 100.0, from: alice, to: bob.accountId, readBackAs: "100.0000000")

        let bobResponse = await sdk.accounts.getAccountDetails(accountId: bob.accountId)
        switch bobResponse {
        case .success(let bobAccount):
            let xlmBalances = bobAccount.balances.filter { $0.assetType == AssetTypeAsString.NATIVE }
            XCTAssertEqual(xlmBalances.map(\.balance), ["10100.0000000"])
        case .failure(let error):
            throw HorizonTestError.request(error)
        }
    }

    /// Runs the payment that both examples of the page send, and compares it with Horizon's record.
    private func assertPayment(of amount: Decimal, from sender: KeyPair, to destinationId: String, readBackAs expectedAmount: String,
                               file: StaticString = #filePath, line: UInt = #line) async throws {
        let printedHash: String
        let expectedHash: String
        let accountResponse = await sdk.accounts.getAccountDetails(accountId: sender.accountId)
        switch accountResponse {
        case .success(let senderAccount):
            let paymentOp = try PaymentOperation(
                sourceAccountId: nil,
                destinationAccountId: destinationId,
                asset: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
                amount: amount
            )
            let transaction = try Transaction(
                sourceAccount: senderAccount,
                operations: [paymentOp],
                memo: Memo.none
            )
            try transaction.sign(keyPair: sender, network: Network.testnet)
            expectedHash = try transaction.getTransactionHash(network: .testnet)

            let submitResult = await sdk.transactions.submitTransaction(transaction: transaction)
            switch submitResult {
            case .success(let response):
                printedHash = response.transactionHash
            case .destinationRequiresMemo(let accountId):
                throw HorizonTestError.destinationRequiresMemo(accountId: accountId)
            case .failure(let error):
                throw HorizonTestError.request(error)
            }
        case .failure(let error):
            throw HorizonTestError.request(error)
        }

        XCTAssertEqual(printedHash, expectedHash, file: file, line: line)
        let shown = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: printedHash).get()
        }
        XCTAssertEqual(shown.transactionHash, printedHash, file: file, line: line)
        let payments = try await sdk.payments.getPayments(forTransaction: printedHash).get().records
        XCTAssertEqual(payments.count, 1, file: file, line: line)
        let payment = try XCTUnwrap(payments.first as? PaymentOperationResponse, file: file, line: line)
        XCTAssertEqual(payment.amount, expectedAmount, file: file, line: line)
        XCTAssertEqual(payment.to, destinationId, file: file, line: line)
    }
}
