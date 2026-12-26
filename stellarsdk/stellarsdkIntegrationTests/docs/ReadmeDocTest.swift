//
//  ReadmeDocTest.swift
//  stellarsdkIntegrationTests
//
//  Runs the quick examples of README.md.
//

import XCTest
import stellarsdk

private let sdk = StellarSDK.testNet()

class ReadmeDocTest: XCTestCase {

    /// README.md, "Send a payment"
    func testSendPayment() async throws {
        let (senderKeyPair, receiverKeyPair) = try await sdk.twoFundedKeyPairs()
        let receiverId = receiverKeyPair.accountId
        let senderAccount = try await sdk.accounts.getAccountDetails(accountId: senderKeyPair.accountId).get()

        let paymentOp = try PaymentOperation(sourceAccountId: nil,
                                             destinationAccountId: receiverId,
                                             asset: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
                                             amount: 100)
        let transaction = try Transaction(sourceAccount: senderAccount,
                                          operations: [paymentOp],
                                          memo: Memo.none)
        try transaction.sign(keyPair: senderKeyPair, network: .testnet)
        let response = await sdk.transactions.submitTransaction(transaction: transaction)

        let payment = try response.get()
        let receiver = try await readIngested(marker: (\.lastModifiedLedger, atLeast: payment.ledger)) {
            try await sdk.accounts.getAccountDetails(accountId: receiverId).get()
        }
        XCTAssertEqual(receiver.balances.map(\.balance), ["10100.0000000"])
    }

    /// README.md, "Trust an asset"
    func testTrustAsset() async throws {
        let (accountKeyPair, issuerKeyPair) = try await sdk.twoFundedKeyPairs()
        let issuerId = issuerKeyPair.accountId
        let account = try await sdk.accounts.getAccountDetails(accountId: accountKeyPair.accountId).get()

        let usdc = ChangeTrustAsset(canonicalForm: "USDC:\(issuerId)")!
        let trustOp = ChangeTrustOperation(sourceAccountId: nil,
                                           asset: usdc,
                                           limit: nil)
        let transaction = try Transaction(sourceAccount: account,
                                          operations: [trustOp],
                                          memo: Memo.none)
        try transaction.sign(keyPair: accountKeyPair, network: .testnet)
        let response = await sdk.transactions.submitTransaction(transaction: transaction)

        let trust = try response.get()
        let accountAfter = try await readIngested(marker: (\.lastModifiedLedger, atLeast: trust.ledger)) {
            try await sdk.accounts.getAccountDetails(accountId: accountKeyPair.accountId).get()
        }
        let trustline = try XCTUnwrap(accountAfter.balances.first { $0.assetCode == "USDC" })
        XCTAssertEqual(trustline.assetIssuer, issuerId)
        XCTAssertEqual(trustline.balance, "0.0000000")
        // Without a limit the trustline gets the largest amount the network knows, 2^63 - 1 stroops.
        XCTAssertEqual(trustline.limit, "922337203685.4775807")
    }

    /// README.md, "Call a smart contract"
    func testCallSmartContract() async throws {
        let server = SorobanServer(endpoint: testnetRpcUrl)
        let keyPair = try await server.fundedKeyPair()
        let contractId = try await server.deployContract("soroban_hello_world_contract", source: keyPair).contractId

        let client = try await SorobanClient.forClientOptions(
            options: ClientOptions(
                sourceAccountKeyPair: keyPair,
                contractId: contractId,
                network: .testnet,
                rpcUrl: "https://soroban-testnet.stellar.org",
                enableServerLogging: false
            )
        )
        let result = try await client.invokeMethod(name: "hello", args: [SCValXDR.symbol("World")])

        XCTAssertEqual(result.vec?.map(\.symbol), ["Hello", "World"])
    }
}
