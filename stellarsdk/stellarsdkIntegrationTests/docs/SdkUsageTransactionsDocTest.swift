//
//  SdkUsageTransactionsDocTest.swift
//  stellarsdkIntegrationTests
//
//  Runs the examples of the chapters "Building Transactions" and "Operations" of docs/sdk-usage.md
//  that submit a transaction.
//

import XCTest
import stellarsdk

private let sdk = StellarSDK.testNet()

class SdkUsageTransactionsDocTest: XCTestCase {

    /// docs/sdk-usage.md, "Simple Payments"
    /// docs/sdk-usage.md, "Synchronous Submission"
    func testSimplePayment() async throws {
        let (senderKeyPair, destinationKeyPair) = try await sdk.twoFundedKeyPairs()
        let destinationAccountId = destinationKeyPair.accountId

        let paymentHash: String
        let accResponse = await sdk.accounts.getAccountDetails(accountId: senderKeyPair.accountId)
        switch accResponse {
        case .success(let sender):
            let paymentOp = try PaymentOperation(
                sourceAccountId: nil,
                destinationAccountId: destinationAccountId,
                asset: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
                amount: 100.50
            )
            let transaction = try Transaction(
                sourceAccount: sender,
                operations: [paymentOp],
                memo: Memo.none
            )
            try transaction.sign(keyPair: senderKeyPair, network: Network.testnet)
            paymentHash = try await submit(transaction).transactionHash
        case .failure(let error):
            throw HorizonTestError.request(error)
        }

        _ = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: paymentHash).get()
        }
        let operations = try await sdk.operations.getOperations(forTransaction: paymentHash).get().records
        XCTAssertEqual(operations.count, 1)
        let payment = try XCTUnwrap(operations.first as? PaymentOperationResponse)
        XCTAssertEqual(payment.amount, "100.5000000")
        XCTAssertEqual(payment.assetType, AssetTypeAsString.NATIVE)
        XCTAssertEqual(payment.from, senderKeyPair.accountId)
        XCTAssertEqual(payment.to, destinationAccountId)
    }

    /// docs/sdk-usage.md, "Multi-Operation Transactions"
    func testCreateTrustAndPayInOneTransaction() async throws {
        let assetCode = "USDTOKEN"
        let (funderKeyPair, issuerSigner) = try await sdk.twoFundedKeyPairs()
        let issuerAccountId = issuerSigner.accountId

        let issuerKeyPair = try KeyPair(accountId: issuerAccountId)
        let usdAsset = Asset(type: AssetType.ASSET_TYPE_CREDIT_ALPHANUM12, code: assetCode, issuer: issuerKeyPair)!
        let usdTrustAsset = ChangeTrustAsset(type: AssetType.ASSET_TYPE_CREDIT_ALPHANUM12, code: assetCode, issuer: issuerKeyPair)!
        let issued = try await sdk.submit([
            ChangeTrustOperation(sourceAccountId: nil, asset: usdTrustAsset),
            try PaymentOperation(sourceAccountId: issuerAccountId, destinationAccountId: funderKeyPair.accountId, asset: usdAsset, amount: 100)
        ], source: try await sdk.accounts.getAccountDetails(accountId: funderKeyPair.accountId).get(), signers: [funderKeyPair, issuerSigner])
        _ = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: issued.transactionHash).get()
        }

        let newAccountKeyPair = try KeyPair.generateRandomKeyPair()
        let newAccountId = newAccountKeyPair.accountId
        let accResponse = await sdk.accounts.getAccountDetails(accountId: funderKeyPair.accountId)
        switch accResponse {
        case .success(let funder):
            let createAccountOp = try CreateAccountOperation(
                sourceAccountId: nil,
                destinationAccountId: newAccountId,
                startBalance: 5
            )
            let trustlineOp = ChangeTrustOperation(
                sourceAccountId: newAccountId,
                asset: usdTrustAsset
            )
            let paymentOp = try PaymentOperation(
                sourceAccountId: nil,
                destinationAccountId: newAccountId,
                asset: usdAsset,
                amount: 100
            )
            let transaction = try Transaction(
                sourceAccount: funder,
                operations: [createAccountOp, trustlineOp, paymentOp],
                memo: Memo.none
            )
            try transaction.sign(keyPair: funderKeyPair, network: Network.testnet)
            try transaction.sign(keyPair: newAccountKeyPair, network: Network.testnet)
            _ = try await submit(transaction)
        case .failure(let error):
            throw HorizonTestError.request(error)
        }

        let newAccount = try await readIngested {
            try await sdk.accounts.getAccountDetails(accountId: newAccountId).get()
        }
        XCTAssertEqual(newAccount.balances.count, 2)
        XCTAssertEqual(try newAccount.nativeBalance(), 5)
        let trustline = try XCTUnwrap(newAccount.balances.first { $0.assetCode == assetCode })
        XCTAssertEqual(trustline.assetType, AssetTypeAsString.CREDIT_ALPHANUM12)
        XCTAssertEqual(trustline.assetIssuer, issuerAccountId)
        XCTAssertEqual(trustline.balance, "100.0000000")
    }

    /// docs/sdk-usage.md, "Memos, Time Bounds, and Fees"
    func testMemoTimeBoundsAndFee() async throws {
        let keyPair = try KeyPair.generateRandomKeyPair()
        try await fundTestAccountAndAwaitVisibility(accountId: keyPair.accountId, horizon: sdk)
        let account = try await sdk.accounts.getAccountDetails(accountId: keyPair.accountId).get()
        let operation = ManageDataOperation(sourceAccountId: nil, name: "invoice", data: Data("1234".utf8))

        let now = UInt64(Date().timeIntervalSince1970)
        let timeBounds = TimeBounds(minTime: 0, maxTime: now + 300)
        let transaction = try Transaction(
            sourceAccount: account,
            operations: [operation],
            memo: Memo.text("Payment for invoice #1234"),
            preconditions: TransactionPreconditions(timeBounds: timeBounds),
            maxOperationFee: 200
        )
        try transaction.sign(keyPair: keyPair, network: Network.testnet)
        let hash = try await submit(transaction).transactionHash

        let shown = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: hash).get()
        }
        XCTAssertEqual(shown.memo, .text("Payment for invoice #1234"))
        let shownTimeBounds = try XCTUnwrap(shown.preconditions?.timeBounds)
        XCTAssertEqual(shownTimeBounds.minTime, "0")
        XCTAssertEqual(shownTimeBounds.maxTime, String(now + 300))
        XCTAssertEqual(shown.maxFee, "200")
    }

    /// docs/sdk-usage.md, "Bump Sequence"
    func testBumpSequence() async throws {
        let keyPair = try KeyPair.generateRandomKeyPair()
        try await fundTestAccountAndAwaitVisibility(accountId: keyPair.accountId, horizon: sdk)

        let currentSequence: Int64
        let bump: TransactionResponse
        let accResponse = await sdk.accounts.getAccountDetails(accountId: keyPair.accountId)
        switch accResponse {
        case .success(let account):
            currentSequence = account.sequenceNumber
            let bumpOp = BumpSequenceOperation(
                bumpTo: currentSequence + 100,
                sourceAccountId: nil
            )
            bump = try await sdk.submit([bumpOp], source: account, signers: [keyPair])
        case .failure(let error):
            throw HorizonTestError.request(error)
        }

        let accountAfter = try await readIngested(marker: (\.lastModifiedLedger, atLeast: bump.ledger)) {
            try await sdk.accounts.getAccountDetails(accountId: keyPair.accountId).get()
        }
        XCTAssertEqual(accountAfter.sequenceNumber, currentSequence + 100)
    }

    /// docs/sdk-usage.md, "Sponsor Account Creation"
    func testSponsorAccountCreation() async throws {
        let sponsorKeyPair = try KeyPair.generateRandomKeyPair()
        try await fundTestAccountAndAwaitVisibility(accountId: sponsorKeyPair.accountId, horizon: sdk)
        let newAccountKeyPair = try KeyPair.generateRandomKeyPair()
        let newAccountId = newAccountKeyPair.accountId

        let accResponse = await sdk.accounts.getAccountDetails(accountId: sponsorKeyPair.accountId)
        switch accResponse {
        case .success(let sponsorAccount):
            let transaction = try Transaction(
                sourceAccount: sponsorAccount,
                operations: [
                    BeginSponsoringFutureReservesOperation(sponsoredAccountId: newAccountId),
                    CreateAccountOperation(sourceAccountId: nil, destination: newAccountKeyPair, startBalance: 0),
                    EndSponsoringFutureReservesOperation(sponsoredAccountId: newAccountId)
                ],
                memo: Memo.none
            )
            try transaction.sign(keyPair: sponsorKeyPair, network: Network.testnet)
            try transaction.sign(keyPair: newAccountKeyPair, network: Network.testnet)
            _ = try await submit(transaction)
        case .failure(let error):
            throw HorizonTestError.request(error)
        }

        let newAccount = try await readIngested {
            try await sdk.accounts.getAccountDetails(accountId: newAccountId).get()
        }
        XCTAssertEqual(newAccount.sponsor, sponsorKeyPair.accountId)
        XCTAssertEqual(newAccount.balances.map(\.balance), ["0.0000000"])
    }

    /// The submission that ends the examples of these sections.
    private func submit(_ transaction: Transaction) async throws -> TransactionResponse {
        let submitResponse = await sdk.transactions.submitTransaction(transaction: transaction)
        switch submitResponse {
        case .success(let details):
            return details
        case .destinationRequiresMemo(let destinationAccountId):
            throw HorizonTestError.destinationRequiresMemo(accountId: destinationAccountId)
        case .failure(let error):
            throw HorizonTestError.request(error)
        }
    }
}
