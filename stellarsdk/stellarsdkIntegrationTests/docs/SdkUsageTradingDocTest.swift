//
//  SdkUsageTradingDocTest.swift
//  stellarsdkIntegrationTests
//
//  Runs the trading examples of docs/sdk-usage.md: operations and queries for offers, the order
//  book, trades and payment paths.
//

import XCTest
import stellarsdk

private let sdk = StellarSDK.testNet()

class SdkUsageTradingDocTest: XCTestCase {

    /// docs/sdk-usage.md, "Create Sell Offer"
    /// docs/sdk-usage.md, "Create Buy Offer"
    /// docs/sdk-usage.md, "Update Offer"
    /// docs/sdk-usage.md, "Cancel Offer"
    /// docs/sdk-usage.md, "Passive Sell Offer"
    /// docs/sdk-usage.md, "Get Single Offer"
    /// docs/sdk-usage.md, "Offers by Account"
    /// docs/sdk-usage.md, "Offers by Asset"
    /// docs/sdk-usage.md, "Order Book Queries"
    func testOffersAndOrderBook() async throws {
        let (traderKeyPair, issuerKeyPair) = try await sdk.twoFundedKeyPairs()
        let traderAccount = try await sdk.accounts.getAccountDetails(accountId: traderKeyPair.accountId).get()
        let usdTrustAsset = ChangeTrustAsset(type: AssetType.ASSET_TYPE_CREDIT_ALPHANUM4, code: "USD", issuer: issuerKeyPair)!
        let usdAsset = Asset(type: AssetType.ASSET_TYPE_CREDIT_ALPHANUM4, code: "USD", issuer: issuerKeyPair)!

        /// Submits operations of the trader and returns the offers the trader has afterwards.
        func offers(after operations: [stellarsdk.Operation]) async throws -> [OfferResponse] {
            let transaction = try await sdk.submit(operations, source: traderAccount, signers: [traderKeyPair])
            _ = try await readIngested {
                try await sdk.transactions.getTransactionDetails(transactionHash: transaction.transactionHash).get()
            }
            let response = await sdk.offers.getOffers(
                forAccount: traderKeyPair.accountId,
                limit: 50
            )
            switch response {
            case .success(let page):
                return page.records
            case .failure(let error):
                throw HorizonTestError.request(error)
            }
        }

        let sellOp = ManageSellOfferOperation(
            sourceAccountId: nil,
            selling: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
            buying: usdAsset,
            amount: 100,
            price: Price(numerator: 1, denominator: 5),  // 0.20
            offerId: 0  // 0 = new offer
        )
        let afterSell = try await offers(after: [ChangeTrustOperation(sourceAccountId: nil, asset: usdTrustAsset), sellOp])
        XCTAssertEqual(afterSell.map(Self.amountAndPrice), ["100.0000000 at 0.2000000"])
        let sellOfferId = try XCTUnwrap(afterSell.first).id

        let buyOp = ManageBuyOfferOperation(
            sourceAccountId: nil,
            selling: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
            buying: usdAsset,
            amount: 50,
            price: Price(numerator: 1, denominator: 5),  // 0.20
            offerId: 0
        )
        let afterBuy = try await offers(after: [buyOp])
        // The price of a buy offer is in the asset it sells: 50 USD at 0.20 XLM. The network stores
        // it as the offer that sells 10 XLM at 5 USD.
        XCTAssertEqual(afterBuy.map(Self.amountAndPrice), ["100.0000000 at 0.2000000", "10.0000000 at 5.0000000"])
        let buyOfferId = try XCTUnwrap(afterBuy.last).id

        let passiveOp = CreatePassiveSellOfferOperation(
            sourceAccountId: nil,
            selling: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
            buying: usdAsset,
            amount: 100,
            price: Price(numerator: 1, denominator: 5)  // 0.20
        )
        let afterPassive = try await offers(after: [passiveOp])
        XCTAssertEqual(afterPassive.map(Self.amountAndPrice), ["100.0000000 at 0.2000000", "10.0000000 at 5.0000000", "100.0000000 at 0.2000000"])
        let passiveOfferId = try XCTUnwrap(afterPassive.last).id

        let updateOp = ManageSellOfferOperation(
            sourceAccountId: nil,
            selling: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
            buying: usdAsset,
            amount: 150,
            price: Price(numerator: 11, denominator: 50),  // 0.22
            offerId: try XCTUnwrap(Int64(sellOfferId))
        )
        let afterUpdate = try await offers(after: [updateOp])
        XCTAssertEqual(afterUpdate.map(\.id), [sellOfferId, buyOfferId, passiveOfferId])
        XCTAssertEqual(afterUpdate.first.map(Self.amountAndPrice), "150.0000000 at 0.2200000")

        let cancelOp = ManageSellOfferOperation(
            sourceAccountId: nil,
            selling: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
            buying: usdAsset,
            amount: 0,       // zero amount cancels the offer
            price: Price(numerator: 1, denominator: 5),
            offerId: try XCTUnwrap(Int64(sellOfferId))
        )
        let afterCancel = try await offers(after: [cancelOp])
        XCTAssertEqual(afterCancel.map(\.id), [buyOfferId, passiveOfferId])

        let response = await sdk.offers.getOfferDetails(offerId: buyOfferId)
        switch response {
        case .success(let offer):
            XCTAssertEqual("\(offer.amount) \(offer.selling.assetCode ?? "XLM")", "10.0000000 XLM")
            XCTAssertEqual(offer.buying.assetCode, "USD")
            XCTAssertEqual(offer.price, "5.0000000")
        case .failure(let error):
            throw HorizonTestError.request(error)
        }

        let offersResponse = await sdk.offers.getOffers(
            seller: nil,
            sellingAssetType: "native",
            buyingAssetType: "credit_alphanum4",
            buyingAssetCode: "USD",
            buyingAssetIssuer: issuerKeyPair.accountId
        )
        switch offersResponse {
        case .success(let page):
            XCTAssertEqual(page.records.map(\.id), [buyOfferId, passiveOfferId])
        case .failure(let error):
            throw HorizonTestError.request(error)
        }

        let orderBookResponse = await sdk.orderbooks.getOrderbook(
            sellingAssetType: "native",
            buyingAssetType: "credit_alphanum4",
            buyingAssetCode: "USD",
            buyingAssetIssuer: issuerKeyPair.accountId
        )
        switch orderBookResponse {
        case .success(let orderBook):
            XCTAssertTrue(orderBook.bids.isEmpty)
            XCTAssertEqual(orderBook.asks.map { "\($0.amount) XLM at \($0.price) USD" }, [
                "100.0000000 XLM at 0.2000000 USD",
                "10.0000000 XLM at 5.0000000 USD"
            ])
        case .failure(let error):
            throw HorizonTestError.request(error)
        }
    }

    /// docs/sdk-usage.md, "Trades by Account"
    /// docs/sdk-usage.md, "Trades by Asset Pair"
    /// docs/sdk-usage.md, "Trades by Offer"
    /// docs/sdk-usage.md, "Trade Aggregations (OHLCV)"
    func testTradeQueries() async throws {
        let (makerKeyPair, issuerKeyPair) = try await sdk.twoFundedKeyPairs()
        let native = try XCTUnwrap(Asset(type: AssetType.ASSET_TYPE_NATIVE))
        let usd = try XCTUnwrap(ChangeTrustAsset(canonicalForm: "USD:\(issuerKeyPair.accountId)"))
        let makerAccount = try await sdk.accounts.getAccountDetails(accountId: makerKeyPair.accountId).get()
        let creation = try await sdk.submit([
            ChangeTrustOperation(sourceAccountId: nil, asset: usd),
            ManageSellOfferOperation(sourceAccountId: nil, selling: native, buying: usd, amount: 100, price: Price(numerator: 1, denominator: 5), offerId: 0)
        ], source: makerAccount, signers: [makerKeyPair])
        _ = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: creation.transactionHash).get()
        }
        let offers = try await sdk.offers.getOffers(forAccount: makerKeyPair.accountId).get().records
        let offerId = try XCTUnwrap(offers.first).id

        let fill = try await sdk.submit([
            ManageSellOfferOperation(sourceAccountId: issuerKeyPair.accountId, selling: usd, buying: native, amount: 20, price: Price(numerator: 5, denominator: 1), offerId: 0)
        ], source: makerAccount, signers: [makerKeyPair, issuerKeyPair])
        _ = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: fill.transactionHash).get()
        }

        let accountResponse = await sdk.trades.getTrades(
            forAccount: makerKeyPair.accountId,
            order: .descending,
            limit: 50
        )
        let tradeId: String
        switch accountResponse {
        case .success(let page):
            XCTAssertEqual(page.records.count, 1)
            let trade = try XCTUnwrap(page.records.first)
            tradeId = trade.id
            // Without an asset pair in the request, Horizon chooses which asset is the base.
            XCTAssertEqual(Set([
                "\(trade.baseAmount) \(trade.baseAssetCode ?? "XLM")",
                "\(trade.counterAmount) \(trade.counterAssetCode ?? "XLM")"
            ]), ["100.0000000 XLM", "20.0000000 USD"])
        case .failure(let error):
            throw HorizonTestError.request(error)
        }

        let pairResponse = await sdk.trades.getTrades(
            baseAssetType: "native",
            counterAssetType: "credit_alphanum4",
            counterAssetCode: "USD",
            counterAssetIssuer: issuerKeyPair.accountId,
            order: .descending,
            limit: 50
        )
        switch pairResponse {
        case .success(let page):
            XCTAssertEqual(page.records.map { "\($0.baseAmount) XLM for \($0.counterAmount) USD" }, ["100.0000000 XLM for 20.0000000 USD"])
            XCTAssertEqual(page.records.map { "\($0.price.n)/\($0.price.d)" }, ["1/5"])
        case .failure(let error):
            throw HorizonTestError.request(error)
        }

        let offerResponse = await sdk.trades.getTrades(offerId: offerId)
        switch offerResponse {
        case .success(let page):
            XCTAssertEqual(page.records.map(\.id), [tradeId])
        case .failure(let error):
            throw HorizonTestError.request(error)
        }

        let secondsPerHour = 3600
        let closeTime = Int(fill.createdAt.timeIntervalSince1970)
        let hourOfTrade = closeTime - closeTime % secondsPerHour
        // Horizon leaves out an hour that is not over at the end time.
        let endTime = Int64((hourOfTrade + secondsPerHour) * 1000)
        let startTime = endTime - Int64(24 * secondsPerHour * 1000)
        let aggregationResponse = await sdk.tradeAggregations.getTradeAggregations(
            startTime: startTime,
            endTime: endTime,
            resolution: Int64(secondsPerHour * 1000),
            baseAssetType: "native",
            counterAssetType: "credit_alphanum4",
            counterAssetCode: "USD",
            counterAssetIssuer: issuerKeyPair.accountId,
            limit: 24
        )
        switch aggregationResponse {
        case .success(let page):
            XCTAssertEqual(page.records.count, 1)
            let candle = try XCTUnwrap(page.records.first)
            XCTAssertEqual(candle.timestamp, String(hourOfTrade * 1000))
            XCTAssertEqual([candle.openPrice, candle.highPrice, candle.lowPrice, candle.closePrice], Array(repeating: "0.2000000", count: 4))
            XCTAssertEqual(candle.baseVolume, "100.0000000")
            XCTAssertEqual(candle.counterVolume, "20.0000000")
        case .failure(let error):
            throw HorizonTestError.request(error)
        }
    }

    /// docs/sdk-usage.md, "Strict Send Paths"
    /// docs/sdk-usage.md, "Strict Receive Paths"
    func testPaymentPaths() async throws {
        let (senderKeyPair, issuerKeyPair) = try await sdk.twoFundedKeyPairs()
        let native = try XCTUnwrap(Asset(type: AssetType.ASSET_TYPE_NATIVE))
        let usd = try XCTUnwrap(Asset(canonicalForm: "USD:\(issuerKeyPair.accountId)"))
        let issuerAccount = try await sdk.accounts.getAccountDetails(accountId: issuerKeyPair.accountId).get()
        let creation = try await sdk.submit([
            ManageSellOfferOperation(sourceAccountId: nil, selling: usd, buying: native, amount: 100, price: Price(numerator: 5, denominator: 1), offerId: 0)
        ], source: issuerAccount, signers: [issuerKeyPair])
        _ = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: creation.transactionHash).get()
        }

        let sendPaths = try await awaitPaths {
            await sdk.paymentPaths.strictSend(
                sourceAmount: "100",
                sourceAssetType: "native",
                destinationAssets: "USD:\(issuerKeyPair.accountId)"
            )
        }
        XCTAssertEqual(sendPaths.map(\.destinationAmount), ["20.0000000"])

        let receivePaths = try await awaitPaths {
            await sdk.paymentPaths.strictReceive(
                sourceAccount: senderKeyPair.accountId,
                destinationAssetType: "credit_alphanum4",
                destinationAssetCode: "USD",
                destinationAssetIssuer: issuerKeyPair.accountId,
                destinationAmount: "100"
            )
        }
        XCTAssertEqual(receivePaths.map(\.sourceAmount), ["500.0000000"])
    }

    private static func amountAndPrice(of offer: OfferResponse) -> String {
        return "\(offer.amount) at \(offer.price)"
    }

    /// Asks for payment paths until there is one. The path search reads an order book that Horizon
    /// keeps in memory, and that one can be behind the ledgers Horizon serves.
    ///
    /// - Throws: `HorizonTestError.notIngested` when there is no path after 30 seconds.
    private func awaitPaths(_ search: () async -> PaymentPathsResponseEnum) async throws -> [PaymentPathResponse] {
        let deadline = Date().addingTimeInterval(30)
        while true {
            switch await search() {
            case .success(let paths):
                if !paths.records.isEmpty {
                    return paths.records
                }
            case .failure(let error):
                throw HorizonTestError.request(error)
            }
            guard Date() < deadline else {
                throw HorizonTestError.notIngested(lastAnswer: "no payment path")
            }
            try await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }
}
