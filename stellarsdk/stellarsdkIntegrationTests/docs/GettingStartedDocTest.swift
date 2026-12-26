//
//  GettingStartedDocTest.swift
//  stellarsdkIntegrationTests
//
//  Runs the examples of docs/getting-started.md that need testnet.
//

import XCTest
import stellarsdk

private let sdk = StellarSDK.testNet()

class GettingStartedDocTest: XCTestCase {

    /// docs/getting-started.md, "Create Account on Public Network"
    func testCreateAccount() async throws {
        let sourceKeyPair = try KeyPair.generateRandomKeyPair()
        try await fundTestAccountAndAwaitVisibility(accountId: sourceKeyPair.accountId, horizon: sdk)
        let newKeyPair = try KeyPair.generateRandomKeyPair()

        let accDetailsResponse = await sdk.accounts.getAccountDetails(accountId: sourceKeyPair.accountId)
        switch accDetailsResponse {
        case .success(let sourceAccount):
            let createOp = try CreateAccountOperation(
                sourceAccountId: nil,
                destinationAccountId: newKeyPair.accountId,
                startBalance: 10.0
            )
            let transaction = try Transaction(
                sourceAccount: sourceAccount,
                operations: [createOp],
                memo: Memo.none
            )
            try transaction.sign(keyPair: sourceKeyPair, network: Network.testnet)
            let submitResult = await sdk.transactions.submitTransaction(transaction: transaction)
            switch submitResult {
            case .success(let details):
                XCTAssertEqual(details.transactionHash, try transaction.getTransactionHash(network: .testnet))
            case .destinationRequiresMemo(let destinationAccountId):
                throw HorizonTestError.destinationRequiresMemo(accountId: destinationAccountId)
            case .failure(let error):
                throw HorizonTestError.request(error)
            }
        case .failure(let error):
            throw HorizonTestError.request(error)
        }

        let newAccount = try await readIngested {
            try await sdk.accounts.getAccountDetails(accountId: newKeyPair.accountId).get()
        }
        XCTAssertEqual(newAccount.balances.map(\.balance), ["10.0000000"])
    }

    /// docs/getting-started.md, "Complete Payment Example"
    /// docs/getting-started.md, "Query Account Data"
    func testPaymentAndAccountData() async throws {
        let (senderKeyPair, receiverKeyPair) = try await sdk.twoFundedKeyPairs()
        let destination = receiverKeyPair.accountId

        let sequenceNumberBefore: Int64
        let payment: TransactionResponse
        let accDetailsResponse = await sdk.accounts.getAccountDetails(accountId: senderKeyPair.accountId)
        switch accDetailsResponse {
        case .success(let senderAccount):
            sequenceNumberBefore = senderAccount.sequenceNumber
            let paymentOp = try PaymentOperation(
                sourceAccountId: nil,
                destinationAccountId: destination,
                asset: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
                amount: 100
            )
            let transaction = try Transaction(
                sourceAccount: senderAccount,
                operations: [paymentOp],
                memo: Memo.text("Coffee payment")
            )
            try transaction.sign(keyPair: senderKeyPair, network: Network.testnet)
            let submitResult = await sdk.transactions.submitTransaction(transaction: transaction)
            switch submitResult {
            case .success(let details):
                payment = details
            case .destinationRequiresMemo(let accountId):
                throw HorizonTestError.destinationRequiresMemo(accountId: accountId)
            case .failure(let error):
                throw HorizonTestError.request(error)
            }
        case .failure(let error):
            throw HorizonTestError.request(error)
        }

        let shown = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: payment.transactionHash).get()
        }
        XCTAssertEqual(shown.memo, .text("Coffee payment"))
        let operations = try await sdk.operations.getOperations(forTransaction: payment.transactionHash).get().records
        let paid = try XCTUnwrap(operations.first as? PaymentOperationResponse)
        XCTAssertEqual(paid.amount, "100.0000000")
        XCTAssertEqual(paid.to, destination)

        let accountResponse = await sdk.accounts.getAccountDetails(accountId: senderKeyPair.accountId)
        switch accountResponse {
        case .success(let account):
            XCTAssertEqual(account.sequenceNumber, sequenceNumberBefore + 1)
            var xlmBalances: [String] = []
            for balance in account.balances {
                switch balance.assetType {
                case AssetTypeAsString.NATIVE:
                    xlmBalances.append(balance.balance)
                default:
                    XCTFail("the account holds \(balance.assetCode ?? balance.assetType)")
                }
            }
            // 10,000 XLM of Friendbot without the payment and the fee of 100 stroops.
            XCTAssertEqual(xlmBalances, ["9899.9999900"])
            XCTAssertEqual(account.signers.map { "\($0.key) (weight: \($0.weight))" }, ["\(senderKeyPair.accountId) (weight: 1)"])
        case .failure(let error):
            throw HorizonTestError.request(error)
        }
    }

    /// docs/getting-started.md, "Health Check"
    /// docs/getting-started.md, "Latest Ledger Info"
    func testSorobanRpcServer() async throws {
        let server = SorobanServer(endpoint: testnetRpcUrl)

        let healthResponse = await server.getHealth()
        switch healthResponse {
        case .success(let health):
            XCTAssertEqual(health.status, HealthStatus.HEALTHY)
            XCTAssertGreaterThan(health.oldestLedger, 0)
            XCTAssertLessThanOrEqual(health.oldestLedger, health.latestLedger)
        case .failure(let error):
            throw SorobanTestError.request(error)
        }

        let network = try await server.getNetwork().get()
        XCTAssertEqual(network.passphrase, "Test SDF Network ; September 2015")
        let ledgerResponse = await server.getLatestLedger()
        switch ledgerResponse {
        case .success(let ledger):
            XCTAssertGreaterThan(ledger.sequence, 0)
            XCTAssertEqual(ledger.protocolVersion, network.protocolVersion)
        case .failure(let error):
            throw SorobanTestError.request(error)
        }
    }
}
