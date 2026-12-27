//
//  TradingRemoteTestCase.swift
//  stellarsdkIntegrationTests
//
//  Created by Soneso on 26.12.26.
//  Copyright © 2026 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

private let sdk = StellarSDK.testNet()

/// Type, code and issuer of an asset as Horizon sends them, such as `native` or
/// `credit_alphanum4:IOM:G...`.
private func assetKey(_ type: String, _ code: String?, _ issuer: String?) -> String {
    return [type, code, issuer].compactMap { $0 }.joined(separator: ":")
}

private func assetKey(_ asset: OfferAssetResponse) -> String {
    return assetKey(asset.assetType, asset.assetCode, asset.assetIssuer)
}

/// The asset key of an asset with a code of up to four letters.
private func creditKey(_ asset: Asset) -> String {
    return AssetTypeAsString.CREDIT_ALPHANUM4 + ":" + asset.toCanonicalForm()
}

/// What Horizon tells about an offer, apart from its ID.
private struct OfferFacts: Equatable {
    let seller: String
    let selling: String
    let buying: String
    let amount: String
    let fraction: String
    let price: String
    let sponsor: String?
    let lastModifiedLedger: Int
}

private extension OfferFacts {
    init(_ offer: OfferResponse) {
        self.init(seller: offer.seller,
                  selling: assetKey(offer.selling),
                  buying: assetKey(offer.buying),
                  amount: offer.amount,
                  fraction: "\(offer.priceR.numerator)/\(offer.priceR.denominator)",
                  price: offer.price,
                  sponsor: offer.sponsor,
                  lastModifiedLedger: offer.lastModifiedLedger)
    }
}

private struct PriceLevel: Equatable {
    let fraction: String
    let price: String
    let amount: String
}

private extension PriceLevel {
    init(_ level: OrderbookOfferResponse) {
        self.init(fraction: "\(level.priceR.numerator)/\(level.priceR.denominator)", price: level.price, amount: level.amount)
    }
}

private struct TradeFacts: Equatable {
    let id: String
    let type: String
    let baseAccount: String?
    let baseOfferId: String?
    let baseAsset: String
    let baseAmount: String
    let counterAccount: String?
    let counterAsset: String
    let counterAmount: String
    let fraction: String
    let baseIsSeller: Bool
}

private extension TradeFacts {
    init(_ trade: TradeResponse) {
        self.init(id: trade.id,
                  type: trade.tradeType,
                  baseAccount: trade.baseAccount,
                  baseOfferId: trade.baseOfferId,
                  baseAsset: assetKey(trade.baseAssetType, trade.baseAssetCode, trade.baseAssetIssuer),
                  baseAmount: trade.baseAmount,
                  counterAccount: trade.counterAccount,
                  counterAsset: assetKey(trade.counterAssetType, trade.counterAssetCode, trade.counterAssetIssuer),
                  counterAmount: trade.counterAmount,
                  fraction: "\(trade.price.n)/\(trade.price.d)",
                  baseIsSeller: trade.baseIsSeller)
    }
}

/// What Horizon tells about the trades of one period, apart from their prices.
private struct AggregationFacts: Equatable {
    let timestamp: String
    let tradeCount: String
    let baseVolume: String
    let counterVolume: String
}

private extension AggregationFacts {
    init(_ aggregation: TradeAggregationResponse) {
        self.init(timestamp: aggregation.timestamp,
                  tradeCount: aggregation.tradeCount,
                  baseVolume: aggregation.baseVolume,
                  counterVolume: aggregation.counterVolume)
    }
}

/// A path with its amounts, as the path search finds it or as a payment took it.
private struct PathFacts: Hashable {
    let source: String
    let sourceAmount: String
    let destination: String
    let destinationAmount: String
    let path: [String]
}

private extension PathFacts {
    init(_ found: PaymentPathResponse) {
        self.init(source: assetKey(found.sourceAssetType, found.sourceAssetCode, found.sourceAssetIssuer),
                  sourceAmount: found.sourceAmount,
                  destination: assetKey(found.destinationAssetType, found.destinationAssetCode, found.destinationAssetIssuer),
                  destinationAmount: found.destinationAmount,
                  path: found.path.map { assetKey($0) })
    }

    init(_ payment: PathPaymentOperationResponse) {
        self.init(source: assetKey(payment.sourceAssetType, payment.sourceAssetCode, payment.sourceAssetIssuer),
                  sourceAmount: payment.sourceAmount,
                  destination: assetKey(payment.assetType, payment.assetCode, payment.assetIssuer),
                  destinationAmount: payment.amount,
                  path: payment.path.map { assetKey($0) })
    }
}

class TradingRemoteTestCase: XCTestCase {

    /// A new asset with a seller who holds 10000 IOM and a buyer who trusts IOM.
    private struct Market {
        let issuer: KeyPair
        let seller: KeyPair
        let buyer: KeyPair
        let sellerAccount: AccountResponse
        let iom: ChangeTrustAsset
        let native: Asset

        /// An offer of the seller for 100 IOM.
        func sellOffer(at price: Price) -> ManageSellOfferOperation {
            return ManageSellOfferOperation(sourceAccountId: seller.accountId, selling: iom, buying: native, amount: 100, price: price, offerId: 0)
        }

        /// An offer of the buyer that takes every offer of the seller up to a price of 1/2.
        func buyOffer(amount: Decimal) -> ManageBuyOfferOperation {
            return ManageBuyOfferOperation(sourceAccountId: buyer.accountId, selling: native, buying: iom, amount: amount, price: Price(numerator: 1, denominator: 2), offerId: 0)
        }

        /// What Horizon tells about an offer of the seller for 100 IOM.
        func sellOfferFacts(fraction: String, price: String, sponsor: String? = nil, ledger: Int) -> OfferFacts {
            return OfferFacts(seller: seller.accountId,
                              selling: creditKey(iom),
                              buying: AssetTypeAsString.NATIVE,
                              amount: "100.0000000",
                              fraction: fraction,
                              price: price,
                              sponsor: sponsor,
                              lastModifiedLedger: ledger)
        }
    }

    private func makeMarket() async throws -> Market {
        let issuer = try KeyPair.generateRandomKeyPair()
        let seller = try KeyPair.generateRandomKeyPair()
        let buyer = try KeyPair.generateRandomKeyPair()
        async let issuerFunding: Void = fundTestAccountAndAwaitVisibility(accountId: issuer.accountId, horizon: sdk)
        async let sellerFunding: Void = fundTestAccountAndAwaitVisibility(accountId: seller.accountId, horizon: sdk)
        async let buyerFunding: Void = fundTestAccountAndAwaitVisibility(accountId: buyer.accountId, horizon: sdk)
        _ = try await (issuerFunding, sellerFunding, buyerFunding)

        let iom = try XCTUnwrap(ChangeTrustAsset(canonicalForm: "IOM:" + issuer.accountId))
        let operations = [
            ChangeTrustOperation(sourceAccountId: seller.accountId, asset: iom),
            ChangeTrustOperation(sourceAccountId: buyer.accountId, asset: iom),
            try PaymentOperation(sourceAccountId: issuer.accountId, destinationAccountId: seller.accountId, asset: iom, amount: 10000)
        ]
        let sellerAccount = try await sdk.accounts.getAccountDetails(accountId: seller.accountId).get()
        _ = try await sdk.submit(operations, source: sellerAccount, signers: [seller, buyer, issuer])
        return Market(issuer: issuer,
                      seller: seller,
                      buyer: buyer,
                      sellerAccount: sellerAccount,
                      iom: iom,
                      native: try XCTUnwrap(Asset(type: AssetType.ASSET_TYPE_NATIVE)))
    }

    func testOffersAndOrderBook() async throws {
        let market = try await makeMarket()
        let (sellerId, buyerId, issuerId) = (market.seller.accountId, market.buyer.accountId, market.issuer.accountId)
        let operations = [
            market.sellOffer(at: Price(numerator: 1, denominator: 2)),
            CreatePassiveSellOfferOperation(sourceAccountId: sellerId, selling: market.iom, buying: market.native, amount: 100, price: Price(numerator: 1, denominator: 4)),
            BeginSponsoringFutureReservesOperation(sponsoredAccountId: sellerId, sponsoringAccountId: issuerId),
            market.sellOffer(at: Price(numerator: 2, denominator: 5)),
            EndSponsoringFutureReservesOperation(sponsoredAccountId: sellerId),
            ManageBuyOfferOperation(sourceAccountId: buyerId, selling: market.native, buying: market.iom, amount: 70, price: Price(numerator: 1, denominator: 7), offerId: 0)
        ]
        let transaction = try await sdk.submit(operations, source: market.sellerAccount, signers: [market.seller, market.issuer, market.buyer])
        _ = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: transaction.transactionHash).get()
        }

        let atHalf = market.sellOfferFacts(fraction: "1/2", price: "0.5000000", ledger: transaction.ledger)
        let atQuarter = market.sellOfferFacts(fraction: "1/4", price: "0.2500000", ledger: transaction.ledger)
        let sponsored = market.sellOfferFacts(fraction: "2/5", price: "0.4000000", sponsor: issuerId, ledger: transaction.ledger)

        let firstPage = try await sdk.offers.getOffers(forAccount: sellerId, limit: 2).get()
        XCTAssertEqual(firstPage.records.map { OfferFacts($0) }, [atHalf, atQuarter])
        let secondPage = try await firstPage.getNextPage().get()
        XCTAssertEqual(secondPage.records.map { OfferFacts($0) }, [sponsored])
        let thirdPage = try await secondPage.getNextPage().get()
        XCTAssertTrue(thirdPage.records.isEmpty)

        let byAssets = try await sdk.offers.getOffers(seller: nil,
                                                      sellingAssetType: AssetTypeAsString.CREDIT_ALPHANUM4,
                                                      sellingAssetCode: "IOM",
                                                      sellingAssetIssuer: issuerId,
                                                      buyingAssetType: AssetTypeAsString.NATIVE).get()
        XCTAssertEqual(byAssets.records.map { OfferFacts($0) }, [atHalf, atQuarter, sponsored])
        let bySponsor = try await sdk.offers.getOffers(seller: nil,
                                                       sellingAssetType: AssetTypeAsString.CREDIT_ALPHANUM4,
                                                       sellingAssetCode: "IOM",
                                                       sellingAssetIssuer: issuerId,
                                                       buyingAssetType: AssetTypeAsString.NATIVE,
                                                       sponsor: issuerId).get()
        XCTAssertEqual(bySponsor.records.map { OfferFacts($0) }, [sponsored])
        let ofBuyer = try await sdk.offers.getOffers(seller: nil,
                                                     sellingAssetType: AssetTypeAsString.NATIVE,
                                                     buyingAssetType: AssetTypeAsString.CREDIT_ALPHANUM4,
                                                     buyingAssetCode: "IOM",
                                                     buyingAssetIssuer: issuerId).get()
        // The network stores a buy offer as the sell offer of the other asset: 70 IOM at 1/7 are 10 XLM at 7.
        XCTAssertEqual(ofBuyer.records.map { OfferFacts($0) }, [
            OfferFacts(seller: buyerId,
                       selling: AssetTypeAsString.NATIVE,
                       buying: creditKey(market.iom),
                       amount: "10.0000000",
                       fraction: "7/1",
                       price: "7.0000000",
                       sponsor: nil,
                       lastModifiedLedger: transaction.ledger)
        ])

        let passiveOfferId = try XCTUnwrap(firstPage.records.last).id
        let details = try await sdk.offers.getOfferDetails(offerId: passiveOfferId).get()
        XCTAssertEqual(details.id, passiveOfferId)
        XCTAssertEqual(OfferFacts(details), atQuarter)

        let orderBook = try await sdk.orderbooks.getOrderbook(sellingAssetType: AssetTypeAsString.CREDIT_ALPHANUM4,
                                                              sellingAssetCode: "IOM",
                                                              sellingAssetIssuer: issuerId,
                                                              buyingAssetType: AssetTypeAsString.NATIVE).get()
        XCTAssertEqual(assetKey(orderBook.selling), creditKey(market.iom))
        XCTAssertEqual(assetKey(orderBook.buying), AssetTypeAsString.NATIVE)
        XCTAssertEqual(orderBook.asks.map { PriceLevel($0) }, [
            PriceLevel(fraction: "1/4", price: "0.2500000", amount: "100.0000000"),
            PriceLevel(fraction: "2/5", price: "0.4000000", amount: "100.0000000"),
            PriceLevel(fraction: "1/2", price: "0.5000000", amount: "100.0000000")
        ])
        // The amount of a bid is in the asset the bidder pays with, here XLM.
        XCTAssertEqual(orderBook.bids.map { PriceLevel($0) }, [
            PriceLevel(fraction: "1/7", price: "0.1428571", amount: "10.0000000")
        ])
    }

    func testStreamsOfOffersAndOrderBook() async throws {
        let market = try await makeMarket()
        // Horizon turns the cursor "now" into an ID of the transaction order. Offers are counted
        // separately, so a stream of offers with that cursor never delivers one.
        let offerStream = sdk.offers.stream(for: .offersForAccount(account: market.seller.accountId, cursor: nil))
        let orderBookStream = sdk.orderbooks.stream(for: .orderbook(sellingAssetType: AssetTypeAsString.CREDIT_ALPHANUM4,
                                                                    sellingAssetCode: "IOM",
                                                                    sellingAssetIssuer: market.issuer.accountId,
                                                                    buyingAssetType: AssetTypeAsString.NATIVE,
                                                                    buyingAssetCode: nil,
                                                                    buyingAssetIssuer: nil,
                                                                    limit: nil,
                                                                    cursor: nil))
        try await withStream(offerStream.onReceive, close: offerStream.closeStream) { offers in
            try await offers.waitForOpen()
            try await withStream(orderBookStream.onReceive, close: orderBookStream.closeStream) { orderBooks in
                try await orderBooks.waitForOpen()
                let empty = try await orderBooks.next()
                XCTAssertTrue(empty.asks.isEmpty)
                XCTAssertTrue(empty.bids.isEmpty)

                let transaction = try await sdk.submit([market.sellOffer(at: Price(numerator: 1, denominator: 4))], source: market.sellerAccount, signers: [market.seller])
                let offer = try await offers.next()
                XCTAssertEqual(OfferFacts(offer), market.sellOfferFacts(fraction: "1/4", price: "0.2500000", ledger: transaction.ledger))
                let changed = try await orderBooks.next()
                XCTAssertEqual(changed.asks.map { PriceLevel($0) }, [PriceLevel(fraction: "1/4", price: "0.2500000", amount: "100.0000000")])
                XCTAssertTrue(changed.bids.isEmpty)
            }
        }
    }

    func testTrades() async throws {
        let market = try await makeMarket()
        let (sellerId, buyerId, issuerId) = (market.seller.accountId, market.buyer.accountId, market.issuer.accountId)
        let creation = try await sdk.submit([
            market.sellOffer(at: Price(numerator: 1, denominator: 4)),
            market.sellOffer(at: Price(numerator: 2, denominator: 5))
        ], source: market.sellerAccount, signers: [market.seller])
        _ = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: creation.transactionHash).get()
        }
        let offers = try await sdk.offers.getOffers(forAccount: sellerId).get().records
        XCTAssertEqual(offers.map(\.price), ["0.2500000", "0.4000000"])
        let cheapOfferId = try XCTUnwrap(offers.first).id
        let expensiveOfferId = try XCTUnwrap(offers.last).id

        let accountStream = sdk.trades.stream(for: .tradesForAccount(account: sellerId, cursor: "now"))
        let offerStream = sdk.offers.streamTrades(forOffer: cheapOfferId, cursor: "now")
        var streamedIds: [String] = []
        var submitted: TransactionResponse?
        try await withStream(accountStream.onReceive, close: accountStream.closeStream) { accountTrades in
            try await accountTrades.waitForOpen()
            try await withStream(offerStream.onReceive, close: offerStream.closeStream) { offerTrades in
                try await offerTrades.waitForOpen()
                submitted = try await sdk.submit([market.buyOffer(amount: 150)], source: market.sellerAccount, signers: [market.seller, market.buyer])
                streamedIds = [try await accountTrades.next().id, try await offerTrades.next().id]
            }
        }
        let transaction = try XCTUnwrap(submitted)
        // The trades of an operation are counted from 0 on.
        let operationId = try transaction.firstOperationId()
        let tradeIds = ["\(operationId)-0", "\(operationId)-1"]
        XCTAssertEqual(streamedIds, [tradeIds[0], tradeIds[0]])
        _ = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: transaction.transactionHash).get()
        }

        func trade(_ id: String, offerId: String, iom: String, xlm: String, fraction: String) -> TradeFacts {
            return TradeFacts(id: id,
                              type: "orderbook",
                              baseAccount: sellerId,
                              baseOfferId: offerId,
                              baseAsset: creditKey(market.iom),
                              baseAmount: iom,
                              counterAccount: buyerId,
                              counterAsset: AssetTypeAsString.NATIVE,
                              counterAmount: xlm,
                              fraction: fraction,
                              baseIsSeller: true)
        }
        let byPair = try await sdk.trades.getTrades(baseAssetType: AssetTypeAsString.CREDIT_ALPHANUM4,
                                                    baseAssetCode: "IOM",
                                                    baseAssetIssuer: issuerId,
                                                    counterAssetType: AssetTypeAsString.NATIVE,
                                                    order: .ascending).get()
        // A purchase takes the cheapest offer first and pays the price of the offer.
        XCTAssertEqual(byPair.records.map { TradeFacts($0) }, [
            trade(tradeIds[0], offerId: cheapOfferId, iom: "100.0000000", xlm: "25.0000000", fraction: "1/4"),
            trade(tradeIds[1], offerId: expensiveOfferId, iom: "50.0000000", xlm: "20.0000000", fraction: "2/5")
        ])
        let byBuyer = try await sdk.trades.getTrades(forAccount: buyerId, order: .ascending).get()
        XCTAssertEqual(byBuyer.records.map(\.id), tradeIds)
        let byOffer = try await sdk.offers.getTrades(forOffer: cheapOfferId).get()
        XCTAssertEqual(byOffer.records.map(\.id), [tradeIds[0]])

        let secondsPerDay = 86400
        let aggregations = try await sdk.tradeAggregations.getTradeAggregations(resolution: Int64(secondsPerDay * 1000),
                                                                                baseAssetType: AssetTypeAsString.CREDIT_ALPHANUM4,
                                                                                baseAssetCode: "IOM",
                                                                                baseAssetIssuer: issuerId,
                                                                                counterAssetType: AssetTypeAsString.NATIVE).get()
        XCTAssertEqual(aggregations.records.count, 1)
        let day = try XCTUnwrap(aggregations.records.first)
        let closeTime = Int(transaction.createdAt.timeIntervalSince1970)
        XCTAssertEqual(day.timestamp, String((closeTime - closeTime % secondsPerDay) * 1000))
        XCTAssertEqual(day.tradeCount, "2")
        XCTAssertEqual(day.baseVolume, "150.0000000")
        XCTAssertEqual(day.counterVolume, "45.0000000")
        // The average is weighted by volume: 45 XLM for 150 IOM.
        XCTAssertEqual(day.averagePrice, "0.3000000")
        for (price, fraction) in [(day.lowPrice, day.lowPriceR), (day.openPrice, day.openPriceR)] {
            XCTAssertEqual(price, "0.2500000")
            XCTAssertEqual("\(fraction.n)/\(fraction.d)", "1/4")
        }
        for (price, fraction) in [(day.highPrice, day.highPriceR), (day.closePrice, day.closePriceR)] {
            XCTAssertEqual(price, "0.4000000")
            XCTAssertEqual("\(fraction.n)/\(fraction.d)", "2/5")
        }
    }

    /// The start of the minute a date falls in, in milliseconds since 1970.
    private func minuteStart(of date: Date) -> Int64 {
        let seconds = Int64(date.timeIntervalSince1970)
        return (seconds - seconds % 60) * 1000
    }

    /// Waits until the newest ledger closed in a later minute than `date`. What is submitted then
    /// closes in a later minute too.
    private func awaitLedger(inLaterMinuteThan date: Date) async throws {
        let deadline = Date().addingTimeInterval(90)
        while true {
            let newest = try await sdk.ledgers.getLedgers(order: .descending, limit: 1).get()
            let closedAt = try XCTUnwrap(newest.records.first).closedAt
            if minuteStart(of: closedAt) > minuteStart(of: date) {
                return
            }
            guard Date() < deadline else {
                throw HorizonTestError.timeout(message: "No ledger closed in a later minute than \(date) in time, the newest one closed at \(closedAt)")
            }
            try await Task.sleep(nanoseconds: 2_000_000_000)
        }
    }

    func testPagesOfTradeAggregations() async throws {
        let market = try await makeMarket()
        let firstPurchase = try await sdk.submit([
            market.sellOffer(at: Price(numerator: 1, denominator: 4)),
            market.sellOffer(at: Price(numerator: 2, denominator: 5)),
            market.buyOffer(amount: 150)
        ], source: market.sellerAccount, signers: [market.seller, market.buyer])
        try await awaitLedger(inLaterMinuteThan: firstPurchase.createdAt)
        let secondPurchase = try await sdk.submit([market.buyOffer(amount: 50)], source: market.sellerAccount, signers: [market.seller, market.buyer])
        _ = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: secondPurchase.transactionHash).get()
        }

        let secondMinute = minuteStart(of: secondPurchase.createdAt)
        let millisecondsPerMinute: Int64 = 60_000
        // Without an end time, Horizon's link to the next page starts at the first record again.
        let first = try await sdk.tradeAggregations.getTradeAggregations(endTime: secondMinute + 60 * millisecondsPerMinute,
                                                                         resolution: millisecondsPerMinute,
                                                                         baseAssetType: AssetTypeAsString.CREDIT_ALPHANUM4,
                                                                         baseAssetCode: "IOM",
                                                                         baseAssetIssuer: market.issuer.accountId,
                                                                         counterAssetType: AssetTypeAsString.NATIVE,
                                                                         order: .ascending,
                                                                         limit: 1).get()
        // 100 IOM at 1/4 and 50 IOM at 2/5, then the remaining 50 IOM at 2/5.
        XCTAssertEqual(first.records.map { AggregationFacts($0) }, [
            AggregationFacts(timestamp: String(minuteStart(of: firstPurchase.createdAt)), tradeCount: "2", baseVolume: "150.0000000", counterVolume: "45.0000000")
        ])
        let second = try await first.getNextPage().get()
        XCTAssertEqual(second.records.map { AggregationFacts($0) }, [
            AggregationFacts(timestamp: String(secondMinute), tradeCount: "1", baseVolume: "50.0000000", counterVolume: "20.0000000")
        ])
        let third = try await second.getNextPage().get()
        XCTAssertTrue(third.records.isEmpty)
    }

    func testPathPayments() async throws {
        let iomIssuer = try KeyPair.generateRandomKeyPair()
        let eurIssuer = try KeyPair.generateRandomKeyPair()
        let maker = try KeyPair.generateRandomKeyPair()
        async let iomIssuerFunding: Void = fundTestAccountAndAwaitVisibility(accountId: iomIssuer.accountId, horizon: sdk)
        async let eurIssuerFunding: Void = fundTestAccountAndAwaitVisibility(accountId: eurIssuer.accountId, horizon: sdk)
        async let makerFunding: Void = fundTestAccountAndAwaitVisibility(accountId: maker.accountId, horizon: sdk)
        _ = try await (iomIssuerFunding, eurIssuerFunding, makerFunding)

        let native = try XCTUnwrap(Asset(type: AssetType.ASSET_TYPE_NATIVE))
        let iom = try XCTUnwrap(ChangeTrustAsset(canonicalForm: "IOM:" + iomIssuer.accountId))
        let eur = try XCTUnwrap(ChangeTrustAsset(canonicalForm: "EUR:" + eurIssuer.accountId))
        let makerAccount = try await sdk.accounts.getAccountDetails(accountId: maker.accountId).get()
        _ = try await sdk.submit([
            ChangeTrustOperation(sourceAccountId: maker.accountId, asset: iom),
            ChangeTrustOperation(sourceAccountId: maker.accountId, asset: eur),
            try PaymentOperation(sourceAccountId: eurIssuer.accountId, destinationAccountId: maker.accountId, asset: eur, amount: 1000),
            ManageSellOfferOperation(sourceAccountId: maker.accountId, selling: native, buying: iom, amount: 100, price: Price(numerator: 1, denominator: 1), offerId: 0),
            ManageSellOfferOperation(sourceAccountId: maker.accountId, selling: eur, buying: native, amount: 1000, price: Price(numerator: 1, denominator: 2), offerId: 0)
        ], source: makerAccount, signers: [maker, eurIssuer])

        let sender = try KeyPair.generateRandomKeyPair()
        let receiver = try KeyPair.generateRandomKeyPair()
        async let senderFunding: Void = fundTestAccountAndAwaitVisibility(accountId: sender.accountId, horizon: sdk)
        async let receiverFunding: Void = fundTestAccountAndAwaitVisibility(accountId: receiver.accountId, horizon: sdk)
        _ = try await (senderFunding, receiverFunding)
        let senderAccount = try await sdk.accounts.getAccountDetails(accountId: sender.accountId).get()
        let preparation = try await sdk.submit([
            ChangeTrustOperation(sourceAccountId: sender.accountId, asset: iom),
            ChangeTrustOperation(sourceAccountId: receiver.accountId, asset: eur),
            try PaymentOperation(sourceAccountId: iomIssuer.accountId, destinationAccountId: sender.accountId, asset: iom, amount: 100)
        ], source: senderAccount, signers: [sender, receiver, iomIssuer])
        _ = try await readIngested(marker: (\.lastModifiedLedger, atLeast: preparation.ledger)) {
            try await sdk.accounts.getAccountDetails(accountId: sender.accountId).get()
        }

        // 10 IOM buy 10 XLM at 1/1, and 10 XLM buy 20 EUR at 1/2.
        let throughXlm = PathFacts(source: creditKey(iom), sourceAmount: "10.0000000", destination: creditKey(eur), destinationAmount: "20.0000000", path: [AssetTypeAsString.NATIVE])
        let fromXlm = PathFacts(source: AssetTypeAsString.NATIVE, sourceAmount: "10.0000000", destination: creditKey(eur), destinationAmount: "20.0000000", path: [])

        let strictSend = try await awaitPaths {
            await sdk.paymentPaths.strictSend(sourceAmount: "10",
                                              sourceAssetType: AssetTypeAsString.CREDIT_ALPHANUM4,
                                              sourceAssetCode: "IOM",
                                              sourceAssetIssuer: iomIssuer.accountId,
                                              destinationAssets: eur.toCanonicalForm())
        }
        XCTAssertEqual(strictSend.map { PathFacts($0) }, [throughXlm])
        let strictReceive = try await awaitPaths {
            await sdk.paymentPaths.strictReceive(sourceAssets: iom.toCanonicalForm(),
                                                 destinationAssetType: AssetTypeAsString.CREDIT_ALPHANUM4,
                                                 destinationAssetCode: "EUR",
                                                 destinationAssetIssuer: eurIssuer.accountId,
                                                 destinationAmount: "20")
        }
        XCTAssertEqual(strictReceive.map { PathFacts($0) }, [throughXlm])
        let ofSender = try await awaitPaths {
            await sdk.paymentPaths.findPaymentPaths(destinationAccount: receiver.accountId,
                                                    destinationAssetType: AssetTypeAsString.CREDIT_ALPHANUM4,
                                                    destinationAssetCode: "EUR",
                                                    destinationAssetIssuer: eurIssuer.accountId,
                                                    destinationAmount: "20",
                                                    sourceAccount: sender.accountId)
        }
        XCTAssertEqual(ofSender.count, 2)
        XCTAssertEqual(Set(ofSender.map { PathFacts($0) }), [throughXlm, fromXlm])

        let muxedId: UInt64 = 1234567890
        let muxedReceiver = try MuxedAccount(accountId: receiver.accountId, id: muxedId).accountId
        let payments = try await sdk.submit([
            try PathPaymentStrictSendOperation(sourceAccountId: sender.accountId, sendAsset: iom, sendMax: 10, destinationAccountId: muxedReceiver, destAsset: eur, destAmount: 19, path: [native]),
            try PathPaymentStrictReceiveOperation(sourceAccountId: sender.accountId, sendAsset: iom, sendMax: 11, destinationAccountId: receiver.accountId, destAsset: eur, destAmount: 20, path: [native])
        ], source: senderAccount, signers: [sender])
        // The sender pays the fee, which changes the account itself. The receiver only gets a new
        // balance of a trustline, and the account keeps the ledger of its last change.
        let senderAfter = try await readIngested(marker: (\.lastModifiedLedger, atLeast: payments.ledger)) {
            try await sdk.accounts.getAccountDetails(accountId: sender.accountId).get()
        }
        XCTAssertEqual(senderAfter.balances.first { $0.assetCode == "IOM" }?.balance, "80.0000000")
        let receiverAfter = try await sdk.accounts.getAccountDetails(accountId: receiver.accountId).get()
        XCTAssertEqual(receiverAfter.balances.first { $0.assetCode == "EUR" }?.balance, "40.0000000")

        let operations = try await sdk.operations.getOperations(forTransaction: payments.transactionHash, order: .ascending).get().records
        XCTAssertEqual(operations.count, 2)
        let sent = try XCTUnwrap(operations.first as? PathPaymentStrictSendOperationResponse)
        XCTAssertEqual(sent.destinationMin, "19.0000000")
        XCTAssertEqual(sent.toMuxed, muxedReceiver)
        XCTAssertEqual(sent.toMuxedId, String(muxedId))
        let received = try XCTUnwrap(operations.last as? PathPaymentStrictReceiveOperationResponse)
        XCTAssertEqual(received.sourceMax, "11.0000000")
        for payment in [sent, received] as [PathPaymentOperationResponse] {
            XCTAssertEqual(payment.from, sender.accountId)
            XCTAssertEqual(payment.to, receiver.accountId)
            XCTAssertEqual(PathFacts(payment), throughXlm)
        }
    }
}
