//
//  SdkUsageStreamingDocTest.swift
//  stellarsdkIntegrationTests
//
//  Runs the examples of the chapter "Streaming (SSE)" of docs/sdk-usage.md.
//

import XCTest
import stellarsdk

private let sdk = StellarSDK.testNet()

class SdkUsageStreamingDocTest: XCTestCase {

    /// docs/sdk-usage.md, "Stream Payments"
    /// docs/sdk-usage.md, "Stream Transactions"
    /// docs/sdk-usage.md, "Stream Operations"
    /// docs/sdk-usage.md, "Stream Effects"
    func testStreamsOfAccount() async throws {
        let (sender, receiverKeyPair) = try await sdk.twoFundedKeyPairs()
        let receiverId = receiverKeyPair.accountId
        let senderAccount = try await sdk.accounts.getAccountDetails(accountId: sender.accountId).get()
        let paymentOp = try PaymentOperation(sourceAccountId: nil, destinationAccountId: receiverId, asset: Asset(type: AssetType.ASSET_TYPE_NATIVE)!, amount: 10)

        let paymentStream = sdk.payments.stream(for: .paymentsForAccount(account: receiverId, cursor: "now"))
        let transactionStream = sdk.transactions.stream(for: .transactionsForAccount(account: receiverId, cursor: "now"))
        let operationStream = sdk.operations.stream(for: .operationsForAccount(account: receiverId, cursor: "now"))
        let effectStream = sdk.effects.stream(for: .effectsForAccount(account: receiverId, cursor: "now"))
        try await withStream(paymentStream.onReceive, close: paymentStream.closeStream) { payments in
            try await payments.waitForOpen()
            try await withStream(transactionStream.onReceive, close: transactionStream.closeStream) { transactions in
                try await transactions.waitForOpen()
                try await withStream(operationStream.onReceive, close: operationStream.closeStream) { operations in
                    try await operations.waitForOpen()
                    try await withStream(effectStream.onReceive, close: effectStream.closeStream) { effects in
                        try await effects.waitForOpen()

                        let submitted = try await sdk.submit([paymentOp], source: senderAccount, signers: [sender])
                        let operationId = try submitted.firstOperationId()

                        let nextPayment = try await payments.next()
                        let payment = try XCTUnwrap(nextPayment as? PaymentOperationResponse)
                        XCTAssertEqual(payment.id, operationId)
                        XCTAssertEqual(payment.transactionHash, submitted.transactionHash)
                        XCTAssertEqual(payment.amount, "10.0000000")
                        XCTAssertEqual(payment.from, sender.accountId)

                        let transaction = try await transactions.next()
                        XCTAssertEqual(transaction.transactionHash, submitted.transactionHash)

                        let operation = try await operations.next()
                        XCTAssertEqual(operation.id, operationId)
                        XCTAssertEqual(operation.operationTypeString, "payment")

                        let nextEffect = try await effects.next()
                        let effect = try XCTUnwrap(nextEffect as? AccountCreditedEffectResponse)
                        XCTAssertEqual(URL(string: effect.links.operation.href)?.lastPathComponent, operationId)
                        XCTAssertEqual(effect.amount, "10.0000000")
                    }
                }
            }
        }
    }

    /// docs/sdk-usage.md, "Stream Ledgers"
    func testStreamLedgers() async throws {
        let streamItem = sdk.ledgers.stream(for: .allLedgers(cursor: "now"))
        try await withStream(streamItem.onReceive, close: streamItem.closeStream) { ledgers in
            try await ledgers.waitForOpen()
            let first = try await ledgers.next()
            let second = try await ledgers.next()
            XCTAssertEqual(second.sequenceNumber, first.sequenceNumber + 1)
            XCTAssertEqual(second.previousHashXdr, first.hashXdr)
        }
    }

    /// docs/sdk-usage.md, "Stream Trades"
    /// docs/sdk-usage.md, "Stream Order Book"
    /// docs/sdk-usage.md, "Stream Offers"
    func testStreamsOfMarket() async throws {
        let (maker, issuer) = try await sdk.twoFundedKeyPairs()
        let makerAccount = try await sdk.accounts.getAccountDetails(accountId: maker.accountId).get()
        let native = try XCTUnwrap(Asset(type: AssetType.ASSET_TYPE_NATIVE))
        let usd = try XCTUnwrap(ChangeTrustAsset(canonicalForm: "USD:\(issuer.accountId)"))
        let offerOperations = [
            ChangeTrustOperation(sourceAccountId: nil, asset: usd),
            ManageSellOfferOperation(sourceAccountId: nil, selling: native, buying: usd, amount: 100, price: Price(numerator: 1, denominator: 5), offerId: 0)
        ]
        let fillOperation = ManageSellOfferOperation(sourceAccountId: issuer.accountId, selling: usd, buying: native, amount: 20, price: Price(numerator: 5, denominator: 1), offerId: 0)

        let tradeStream = sdk.trades.stream(for: .tradesForAccount(account: maker.accountId, cursor: "now"))
        let orderBookStream = sdk.orderbooks.stream(for: .orderbook(
            sellingAssetType: "native",
            sellingAssetCode: nil,
            sellingAssetIssuer: nil,
            buyingAssetType: "credit_alphanum4",
            buyingAssetCode: "USD",
            buyingAssetIssuer: issuer.accountId,
            limit: nil,
            cursor: "now"
        ))
        // Horizon turns the cursor "now" into an ID of the transaction order. Offers are counted
        // separately, so a stream of offers with that cursor never delivers one.
        let offerStream = sdk.offers.stream(for: .offersForAccount(account: maker.accountId, cursor: nil))
        try await withStream(tradeStream.onReceive, close: tradeStream.closeStream) { trades in
            try await trades.waitForOpen()
            try await withStream(offerStream.onReceive, close: offerStream.closeStream) { offers in
                try await offers.waitForOpen()
                try await withStream(orderBookStream.onReceive, close: orderBookStream.closeStream) { orderBooks in
                    try await orderBooks.waitForOpen()
                    let empty = try await orderBooks.next()
                    XCTAssertTrue(empty.bids.isEmpty)
                    XCTAssertTrue(empty.asks.isEmpty)

                    _ = try await sdk.submit(offerOperations, source: makerAccount, signers: [maker])
                    let offer = try await offers.next()
                    XCTAssertEqual("\(offer.amount) at \(offer.price)", "100.0000000 at 0.2000000")
                    let withOffer = try await orderBooks.next()
                    XCTAssertTrue(withOffer.bids.isEmpty)
                    XCTAssertEqual(withOffer.asks.map { "\($0.amount) at \($0.price)" }, ["100.0000000 at 0.2000000"])

                    let fill = try await sdk.submit([fillOperation], source: makerAccount, signers: [maker, issuer])
                    let trade = try await trades.next()
                    // The ID of a trade is the ID of its operation with its position in it from 0 on.
                    XCTAssertEqual(trade.id, "\(try fill.firstOperationId())-0")
                    // Horizon chooses which asset of the trade is the base.
                    XCTAssertEqual(Set([
                        "\(trade.baseAmount) \(trade.baseAssetCode ?? "XLM")",
                        "\(trade.counterAmount) \(trade.counterAssetCode ?? "XLM")"
                    ]), ["100.0000000 XLM", "20.0000000 USD"])
                }
            }
        }
    }
}
