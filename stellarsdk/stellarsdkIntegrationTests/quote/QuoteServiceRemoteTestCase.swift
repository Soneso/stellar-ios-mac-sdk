//
//  QuoteServiceRemoteTestCase.swift
//  stellarsdkIntegrationTests
//
//  Created by Soneso on 26.12.26.
//  Copyright © 2026 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

/// The members that an indicative price and a firm quote share.
private protocol PricedExchange {
    var totalPrice: String { get }
    var price: String { get }
    var sellAmount: String { get }
    var buyAmount: String { get }
    var fee: Sep38Fee { get }
}

extension Sep38PriceResponse: PricedExchange {}
extension Sep38QuoteResponse: PricedExchange {}

/// Asks the test anchor of the SDF for prices and a quote with SEP-38.
final class QuoteServiceRemoteTestCase: XCTestCase {

    /// The anchor names no limits for the amount.
    private let sellAmount = "5"

    func testPricesAndQuote() async throws {
        let toml = try await StellarToml.from(domain: anchorDomain).get()
        let service = QuoteService(serviceAddress: try XCTUnwrap(toml.accountInformation.anchorQuoteServer))

        let assets = try await service.info().get().assets.map(\.asset)
        let sellAsset = try XCTUnwrap(assets.first)
        let prices = try await service.prices(sellAsset: sellAsset, sellAmount: sellAmount).get()
        let buyAsset = try XCTUnwrap(prices.buyAssets.first)
        XCTAssertTrue(assets.contains(buyAsset.asset))
        XCTAssertGreaterThanOrEqual(buyAsset.decimals, 0)
        XCTAssertGreaterThan(try decimal(buyAsset.price), 0)

        let context = "sep6"
        let price = try await service.price(context: context, sellAsset: sellAsset, buyAsset: buyAsset.asset, sellAmount: sellAmount).get()
        try assertPriceFormulas(price, sellAsset: sellAsset, buyDecimals: buyAsset.decimals)

        let token = try await logInAtAnchor().token
        var request = Sep38PostQuoteRequest(context: context, sellAsset: sellAsset, buyAsset: buyAsset.asset)
        request.sellAmount = sellAmount
        let quote = try await service.postQuote(request: request, jwt: token).get()
        XCTAssertEqual(quote.sellAsset, sellAsset)
        XCTAssertEqual(quote.buyAsset, buyAsset.asset)
        XCTAssertGreaterThan(quote.expiresAt, Date())
        try assertPriceFormulas(quote, sellAsset: sellAsset, buyDecimals: buyAsset.decimals)

        let sameQuote = try await service.getQuote(id: quote.id, jwt: token).get()
        XCTAssertEqual(sameQuote.id, quote.id)
        XCTAssertEqual(sameQuote.expiresAt, quote.expiresAt)
        XCTAssertEqual(sameQuote.totalPrice, quote.totalPrice)
        XCTAssertEqual(sameQuote.price, quote.price)
        XCTAssertEqual(sameQuote.sellAsset, quote.sellAsset)
        XCTAssertEqual(sameQuote.sellAmount, quote.sellAmount)
        XCTAssertEqual(sameQuote.buyAsset, quote.buyAsset)
        XCTAssertEqual(sameQuote.buyAmount, quote.buyAmount)
        XCTAssertEqual(sameQuote.fee.total, quote.fee.total)
        XCTAssertEqual(sameQuote.fee.asset, quote.fee.asset)
        XCTAssertEqual(feeDetails(sameQuote), feeDetails(quote))
    }

    private func decimal(_ text: String) throws -> Decimal {
        return try XCTUnwrap(Decimal(string: text))
    }

    private func feeDetails(_ quote: Sep38QuoteResponse) -> [[String?]]? {
        return quote.fee.details?.map { [$0.name, $0.amount, $0.description] }
    }

    /// Checks the price formulas of SEP-38 for a fee in the sell asset. The anchor rounds the buy
    /// amount to the decimals of the buy asset, so the formulas are solved for that amount and hold
    /// up to one unit of its last decimal.
    private func assertPriceFormulas(_ exchange: any PricedExchange, sellAsset: String, buyDecimals: Int) throws {
        let sold = try decimal(exchange.sellAmount)
        let bought = try decimal(exchange.buyAmount)
        let unit = Decimal(sign: .plus, exponent: -buyDecimals, significand: 1)
        XCTAssertEqual(sold, try decimal(sellAmount))
        XCTAssertEqual(exchange.fee.asset, sellAsset)
        XCTAssertEqual(sold / (try decimal(exchange.totalPrice)), bought, accuracy: unit)
        XCTAssertEqual((sold - (try decimal(exchange.fee.total))) / (try decimal(exchange.price)), bought, accuracy: unit)
    }
}

extension TomlForDomainEnum: AnchorResult {
    func value() throws -> StellarToml {
        switch self {
        case .success(let toml): return toml
        case .failure(let error): throw error
        }
    }
}

extension Sep38InfoResponseEnum: AnchorResult {
    func value() throws -> Sep38InfoResponse {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw error
        }
    }
}

extension Sep38PricesResponseEnum: AnchorResult {
    func value() throws -> Sep38PricesResponse {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw error
        }
    }
}

extension Sep38PriceResponseEnum: AnchorResult {
    func value() throws -> Sep38PriceResponse {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw error
        }
    }
}

extension Sep38QuoteResponseEnum: AnchorResult {
    func value() throws -> Sep38QuoteResponse {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw error
        }
    }
}
