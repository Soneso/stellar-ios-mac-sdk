//
//  SdkUsageQueriesDocTest.swift
//  stellarsdkIntegrationTests
//
//  Runs the examples of the chapter "Querying Horizon Data" of docs/sdk-usage.md for accounts,
//  transactions, operations, effects, ledgers, payments, assets and pages.
//

import XCTest
import stellarsdk

private let sdk = StellarSDK.testNet()

class SdkUsageQueriesDocTest: XCTestCase {

    /// What the queries of this class ask for: an account that issues an asset, a holder of the
    /// asset, and the transactions between the two.
    private struct History {
        let accountId: String
        let signerId: String
        let holderId: String
        /// Issues an asset with the code of the account's asset.
        let otherIssuerId: String
        let assetCode: String
        /// The code of a second asset of the account.
        let otherAssetCode: String
        /// The sequence number of the account before its first transaction.
        let startSequence: Int64
        /// The first one sets up the account and pays 1000 of the asset to the holder. The next ones
        /// pay 10 XLM to the holder, 20 XLM back and 30 XLM to the holder.
        let transactions: [TransactionResponse]
    }

    private static let history = Task { try await makeHistory() }

    private static func makeHistory() async throws -> History {
        let account = try KeyPair.generateRandomKeyPair()
        let holder = try KeyPair.generateRandomKeyPair()
        let otherIssuer = try KeyPair.generateRandomKeyPair()
        async let accountFunding: Void = fundTestAccountAndAwaitVisibility(accountId: account.accountId, horizon: sdk)
        async let holderFunding: Void = fundTestAccountAndAwaitVisibility(accountId: holder.accountId, horizon: sdk)
        async let otherIssuerFunding: Void = fundTestAccountAndAwaitVisibility(accountId: otherIssuer.accountId, horizon: sdk)
        _ = try await (accountFunding, holderFunding, otherIssuerFunding)

        let signerId = try KeyPair.generateRandomKeyPair().accountId
        let randomHex = randomBytes32().base16EncodedString().uppercased()
        let assetCode = String(randomHex.prefix(12))
        let otherAssetCode = String(randomHex.suffix(12))
        let asset = try XCTUnwrap(ChangeTrustAsset(canonicalForm: "\(assetCode):\(account.accountId)"))
        let otherAsset = try XCTUnwrap(ChangeTrustAsset(canonicalForm: "\(otherAssetCode):\(account.accountId)"))
        let sameCode = try XCTUnwrap(ChangeTrustAsset(canonicalForm: "\(assetCode):\(otherIssuer.accountId)"))
        let native = try XCTUnwrap(Asset(type: AssetType.ASSET_TYPE_NATIVE))

        let source = try await sdk.accounts.getAccountDetails(accountId: account.accountId).get()
        let startSequence = source.sequenceNumber
        let setup = try await sdk.submit([
            ManageDataOperation(sourceAccountId: nil, name: "config", data: Data("production".utf8)),
            try SetOptionsOperation(sourceAccountId: nil, signer: Signer.ed25519PublicKey(accountId: signerId), signerWeight: 1),
            ChangeTrustOperation(sourceAccountId: holder.accountId, asset: asset),
            ChangeTrustOperation(sourceAccountId: holder.accountId, asset: otherAsset),
            ChangeTrustOperation(sourceAccountId: holder.accountId, asset: sameCode),
            try PaymentOperation(sourceAccountId: nil, destinationAccountId: holder.accountId, asset: asset, amount: 1000)
        ], source: source, signers: [account, holder])
        let first = try await sdk.submit([
            try PaymentOperation(sourceAccountId: nil, destinationAccountId: holder.accountId, asset: native, amount: 10)
        ], source: source, signers: [account])
        let back = try await sdk.submit([
            try PaymentOperation(sourceAccountId: holder.accountId, destinationAccountId: account.accountId, asset: native, amount: 20)
        ], source: source, signers: [account, holder])
        let last = try await sdk.submit([
            try PaymentOperation(sourceAccountId: nil, destinationAccountId: holder.accountId, asset: native, amount: 30)
        ], source: source, signers: [account])
        _ = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: last.transactionHash).get()
        }
        return History(accountId: account.accountId,
                       signerId: signerId,
                       holderId: holder.accountId,
                       otherIssuerId: otherIssuer.accountId,
                       assetCode: assetCode,
                       otherAssetCode: otherAssetCode,
                       startSequence: startSequence,
                       transactions: [setup, first, back, last])
    }

    /// docs/sdk-usage.md, "Get Single Account"
    /// docs/sdk-usage.md, "Query by Signer"
    /// docs/sdk-usage.md, "Query by Asset"
    /// docs/sdk-usage.md, "Get Account Data Entry"
    func testAccountQueries() async throws {
        let history = try await Self.history.value

        let response = await sdk.accounts.getAccountDetails(accountId: history.accountId)
        switch response {
        case .success(let account):
            XCTAssertEqual(account.sequenceNumber, history.startSequence + Int64(history.transactions.count))
            // The data entry and the second signer.
            XCTAssertEqual(account.subentryCount, 2)
        case .failure(let error):
            throw HorizonTestError.request(error)
        }

        let signerResponse = await sdk.accounts.getAccounts(
            signer: history.signerId,
            order: .descending,
            limit: 50
        )
        switch signerResponse {
        case .success(let page):
            XCTAssertEqual(page.records.map(\.accountId), [history.accountId])
        case .failure(let error):
            throw HorizonTestError.request(error)
        }

        let assetResponse = await sdk.accounts.getAccounts(
            asset: "\(history.assetCode):\(history.accountId)"
        )
        switch assetResponse {
        case .success(let page):
            XCTAssertEqual(page.records.map(\.accountId), [history.holderId])
        case .failure(let error):
            throw HorizonTestError.request(error)
        }

        let dataResponse = await sdk.accounts.getDataForAccount(accountId: history.accountId, key: "config")
        switch dataResponse {
        case .success(let data):
            XCTAssertEqual(data.value, Data("production".utf8).base64EncodedString())
        case .failure(let error):
            throw HorizonTestError.request(error)
        }
    }

    /// docs/sdk-usage.md, "Get Single Transaction"
    /// docs/sdk-usage.md, "Transactions for Account"
    /// docs/sdk-usage.md, "Get Single Operation"
    /// docs/sdk-usage.md, "Operations for Account"
    /// docs/sdk-usage.md, "Operations in Transaction"
    /// docs/sdk-usage.md, "Handling Operation Types"
    /// docs/sdk-usage.md, "Effect Queries"
    /// docs/sdk-usage.md, "Ledger & Payment Queries"
    func testTransactionOperationEffectAndPaymentQueries() async throws {
        let history = try await Self.history.value
        let setup = history.transactions[0]
        let lastPayment = history.transactions[3]
        let lastPaymentOperationId = try lastPayment.firstOperationId()

        let transactionResponse = await sdk.transactions.getTransactionDetails(transactionHash: setup.transactionHash)
        switch transactionResponse {
        case .success(let tx):
            XCTAssertEqual(tx.ledger, setup.ledger)
            // 100 stroops for each of the six operations.
            XCTAssertEqual(tx.feeCharged, "600")
            XCTAssertEqual(tx.operationCount, 6)
        case .failure(let error):
            throw HorizonTestError.request(error)
        }

        let transactionsResponse = await sdk.transactions.getTransactions(
            forAccount: history.accountId,
            order: .descending,
            limit: 20
        )
        switch transactionsResponse {
        case .success(let page):
            // The oldest one is the transaction in which Friendbot created the account.
            XCTAssertEqual(page.records.dropLast().map(\.transactionHash), history.transactions.reversed().map(\.transactionHash))
            XCTAssertNotEqual(page.records.last?.sourceAccount, history.accountId)
        case .failure(let error):
            throw HorizonTestError.request(error)
        }

        let operationResponse = await sdk.operations.getOperationDetails(operationId: lastPaymentOperationId)
        switch operationResponse {
        case .success(let op):
            XCTAssertEqual(op.transactionHash, lastPayment.transactionHash)
        case .failure(let error):
            throw HorizonTestError.request(error)
        }

        let operationsResponse = await sdk.operations.getOperations(
            forAccount: history.accountId,
            order: .descending,
            limit: 50
        )
        switch operationsResponse {
        case .success(let page):
            XCTAssertEqual(page.records.first?.id, lastPaymentOperationId)
            XCTAssertEqual(page.records.map(\.operationTypeString), ["payment", "payment", "payment", "payment", "set_options", "manage_data", "create_account"])
        case .failure(let error):
            throw HorizonTestError.request(error)
        }

        let inTransactionResponse = await sdk.operations.getOperations(forTransaction: setup.transactionHash)
        switch inTransactionResponse {
        case .success(let page):
            XCTAssertEqual(page.records.map(\.operationTypeString), ["manage_data", "set_options", "change_trust", "change_trust", "change_trust", "payment"])
        case .failure(let error):
            throw HorizonTestError.request(error)
        }

        var handled: [String] = []
        let holderResponse = await sdk.operations.getOperations(forAccount: history.holderId)
        switch holderResponse {
        case .success(let page):
            for op in page.records {
                if let paymentOp = op as? PaymentOperationResponse {
                    handled.append("Payment: \(paymentOp.amount) to \(paymentOp.to)")
                } else if let createOp = op as? AccountCreatedOperationResponse {
                    handled.append("Account created: \(createOp.account)")
                } else if let trustOp = op as? ChangeTrustOperationResponse {
                    handled.append("Trustline changed for: \(trustOp.assetCode ?? "unknown")")
                }
            }
        case .failure(let error):
            throw HorizonTestError.request(error)
        }
        XCTAssertEqual(handled, [
            "Account created: \(history.holderId)",
            "Trustline changed for: \(history.assetCode)",
            "Trustline changed for: \(history.otherAssetCode)",
            "Trustline changed for: \(history.assetCode)",
            "Payment: 1000.0000000 to \(history.holderId)",
            "Payment: 10.0000000 to \(history.holderId)",
            "Payment: 20.0000000 to \(history.accountId)",
            "Payment: 30.0000000 to \(history.holderId)"
        ])

        let accountEffects = await sdk.effects.getEffects(
            forAccount: history.accountId,
            limit: 50
        )
        switch accountEffects {
        case .success(let page):
            // The creation adds the account's own key as a signer.
            XCTAssertEqual(page.records.map(\.effectType), [
                .accountCreated, .signerCreated, .dataCreatedEffect, .signerCreated,
                .accountDebited, .accountDebited, .accountCredited, .accountDebited
            ])
        case .failure(let error):
            throw HorizonTestError.request(error)
        }
        let opEffects = try await sdk.effects.getEffects(forOperation: lastPaymentOperationId).get()
        XCTAssertEqual(opEffects.records.map(\.effectType), [.accountCredited, .accountDebited])

        let ledger = try await sdk.ledgers.getLedger(sequenceNumber: String(lastPayment.ledger)).get()
        XCTAssertEqual(ledger.sequenceNumber, Int64(lastPayment.ledger))
        XCTAssertEqual(ledger.closedAt, lastPayment.createdAt)
        let ledgers = try await sdk.ledgers.getLedgers(order: .descending, limit: 10).get().records
        let newestSequence = try XCTUnwrap(ledgers.first).sequenceNumber
        XCTAssertGreaterThanOrEqual(newestSequence, Int64(lastPayment.ledger))
        XCTAssertEqual(ledgers.map(\.sequenceNumber), (0..<10).map { newestSequence - $0 })

        let paymentsResponse = await sdk.payments.getPayments(
            forAccount: history.accountId
        )
        switch paymentsResponse {
        case .success(let page):
            var amounts: [String] = []
            for payment in page.records {
                if let paymentOp = payment as? PaymentOperationResponse {
                    amounts.append(paymentOp.amount)
                }
            }
            XCTAssertEqual(amounts, ["1000.0000000", "10.0000000", "20.0000000", "30.0000000"])
        case .failure(let error):
            throw HorizonTestError.request(error)
        }
    }

    /// docs/sdk-usage.md, "Find by Code"
    /// docs/sdk-usage.md, "Find by Issuer"
    func testAssetQueries() async throws {
        let history = try await Self.history.value

        let codeResponse = await sdk.assets.getAssets(for: history.assetCode, limit: 20)
        switch codeResponse {
        case .success(let page):
            XCTAssertEqual(Set(page.records.map(\.assetIssuer)), [history.accountId, history.otherIssuerId])
            XCTAssertEqual(page.records.map(\.assetCode), [history.assetCode, history.assetCode])
            let asset = try XCTUnwrap(page.records.first { $0.assetIssuer == history.accountId })
            XCTAssertEqual(asset.accounts.authorized, 1)
            XCTAssertEqual(asset.balances.authorized, 1000)
        case .failure(let error):
            throw HorizonTestError.request(error)
        }

        let issuerResponse = await sdk.assets.getAssets(for: nil, assetIssuer: history.accountId)
        switch issuerResponse {
        case .success(let page):
            XCTAssertEqual(page.records.count, 2)
            let supplies = Dictionary(uniqueKeysWithValues: page.records.map { ($0.assetCode, $0.balances.authorized) })
            XCTAssertEqual(supplies, [history.assetCode: 1000, history.otherAssetCode: 0])
        case .failure(let error):
            throw HorizonTestError.request(error)
        }
    }

    /// docs/sdk-usage.md, "Pagination"
    func testPagination() async throws {
        let history = try await Self.history.value
        let newestFirst = Array(history.transactions.reversed().map(\.transactionHash))

        let response = await sdk.transactions.getTransactions(
            forAccount: history.accountId,
            order: .descending,
            limit: 2
        )
        switch response {
        case .success(let page):
            XCTAssertEqual(page.records.map(\.transactionHash), Array(newestFirst[0..<2]))

            let lastRecord = try XCTUnwrap(page.records.last)
            let nextPageResponse = await sdk.transactions.getTransactions(
                forAccount: history.accountId,
                from: lastRecord.pagingToken,
                order: .descending,
                limit: 2
            )
            XCTAssertEqual(try nextPageResponse.get().records.map(\.transactionHash), Array(newestFirst[2..<4]))
        case .failure(let error):
            throw HorizonTestError.request(error)
        }
    }
}
