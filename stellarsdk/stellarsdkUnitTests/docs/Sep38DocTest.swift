//
//  Sep38DocTest.swift
//  stellarsdkUnitTests
//
//  Runs the examples of docs/sep/sep-38.md against mocked endpoints.
//

import XCTest
import stellarsdk

class Sep38DocTest: XCTestCase {

    private let host = "anchor.example.com"
    private let serviceAddress = "https://anchor.example.com/sep38"
    private let usdc = "stellar:USDC:GA5ZSEJYB37JRC5AVCIA5MOP4RHTM335X2KGX3IHOJAPP5RE34K4KZVN"
    private let jwtToken = "sep10-token"
    private let quoteId = "de762cda-a193-4961-861e-57b31fed6eb3"
    /// 2030-01-01T00:00:00Z
    private let expiration = Date(timeIntervalSince1970: 1_893_456_000)

    private var tomlMock: EndpointMock!
    private var infoMock: EndpointMock!
    private var pricesMock: EndpointMock!
    private var priceMock: EndpointMock!
    private var postQuoteMock: EndpointMock!
    private var getQuoteMock: EndpointMock!

    override func setUp() {
        URLProtocol.registerClass(ServerMock.self)
    }

    override func tearDown() {
        ServerMock.removeAll()
    }

    /// docs/sep/sep-38.md, "Quick example"
    func testGetAssetsAndPricesWithoutToken() async throws {
        infoMock = EndpointMock(host: host, path: "/sep38/info", body: infoJson)
        pricesMock = EndpointMock(host: host, path: "/sep38/prices", body: pricesJson)

        let quoteService = QuoteService(serviceAddress: serviceAddress)
        let infoResult = await quoteService.info()
        let pricesResult = await quoteService.prices(sellAsset: "iso4217:USD", sellAmount: "100")

        guard case .success(let info) = infoResult else { return XCTFail("\(infoResult)") }
        XCTAssertEqual(info.assets.map(\.asset), [usdc, "iso4217:BRL"])
        guard case .success(let prices) = pricesResult else { return XCTFail("\(pricesResult)") }
        XCTAssertEqual(prices.buyAssets.map(\.asset), [usdc, "iso4217:BRL"])
        XCTAssertEqual(prices.buyAssets.map(\.price), ["1.02", "0.18"])

        let infoRequest = try infoMock.singleRequest()
        XCTAssertNil(infoRequest.authorization)
        let pricesRequest = try pricesMock.singleRequest()
        XCTAssertEqual(try pricesRequest.queryFields(), ["sell_asset": "iso4217:USD", "sell_amount": "100"])
        XCTAssertNil(pricesRequest.authorization)
    }

    /// docs/sep/sep-38.md, "Creating the service"
    func testCreateServiceFromStellarToml() async throws {
        tomlMock = EndpointMock(host: host, path: "/.well-known/stellar.toml",
                                body: "ANCHOR_QUOTE_SERVER=\"\(serviceAddress)\"")
        infoMock = EndpointMock(host: host, path: "/sep38/info", body: infoJson)

        let tomlResult = await StellarToml.from(domain: host)
        guard case .success(let toml) = tomlResult else { return XCTFail("\(tomlResult)") }
        let quoteServerUrl = try XCTUnwrap(toml.accountInformation.anchorQuoteServer)
        let quoteService = QuoteService(serviceAddress: quoteServerUrl)
        let infoResult = await quoteService.info()

        guard case .success = infoResult else { return XCTFail("\(infoResult)") }
        XCTAssertEqual(quoteService.serviceAddress, serviceAddress)
        XCTAssertEqual(tomlMock.requests.count, 1)
        XCTAssertEqual(infoMock.requests.count, 1)
    }

    /// docs/sep/sep-38.md, "Getting available assets (GET /info)"
    func testGetDeliveryMethodsAndCountries() async throws {
        infoMock = EndpointMock(host: host, path: "/sep38/info", body: infoJson)

        let quoteService = QuoteService(serviceAddress: serviceAddress)
        let infoResult = await quoteService.info(jwt: jwtToken)

        guard case .success(let info) = infoResult else { return XCTFail("\(infoResult)") }
        XCTAssertEqual(info.assets.map(\.countryCodes), [nil, ["BRA"]])
        XCTAssertEqual(info.assets.map { $0.sellDeliveryMethods?.map(\.name) }, [nil, ["PIX", "ACH"]])
        XCTAssertEqual(info.assets.map { $0.sellDeliveryMethods?.map(\.description) },
                       [nil, ["Pay with PIX.", "Pay by bank transfer."]])
        XCTAssertEqual(info.assets.map { $0.buyDeliveryMethods?.map(\.name) }, [nil, ["PIX"]])
        XCTAssertEqual(info.assets.map { $0.buyDeliveryMethods?.map(\.description) }, [nil, ["Receive with PIX."]])

        XCTAssertEqual(try infoMock.singleRequest().authorization, "Bearer \(jwtToken)")
    }

    /// docs/sep/sep-38.md, "Getting indicative prices (GET /prices)"
    func testGetPricesWithAndWithoutDeliveryMethod() async throws {
        pricesMock = EndpointMock(host: host, path: "/sep38/prices", body: pricesJson)

        let quoteService = QuoteService(serviceAddress: serviceAddress)
        let pricesResult = await quoteService.prices(sellAsset: "iso4217:USD", sellAmount: "100", jwt: jwtToken)
        let pixPricesResult = await quoteService.prices(
            sellAsset: "iso4217:BRL",
            sellAmount: "500",
            sellDeliveryMethod: "PIX",
            countryCode: "BRA",
            jwt: jwtToken
        )

        guard case .success(let prices) = pricesResult else { return XCTFail("\(pricesResult)") }
        XCTAssertEqual(prices.buyAssets.map(\.asset), [usdc, "iso4217:BRL"])
        XCTAssertEqual(prices.buyAssets.map(\.price), ["1.02", "0.18"])
        XCTAssertEqual(prices.buyAssets.map(\.decimals), [7, 2])
        guard case .success = pixPricesResult else { return XCTFail("\(pixPricesResult)") }

        XCTAssertEqual(try pricesMock.requests.map { try $0.queryFields() }, [
            ["sell_asset": "iso4217:USD", "sell_amount": "100"],
            ["sell_asset": "iso4217:BRL", "sell_amount": "500", "sell_delivery_method": "PIX", "country_code": "BRA"],
        ])
        XCTAssertEqual(pricesMock.requests.map(\.authorization), ["Bearer \(jwtToken)", "Bearer \(jwtToken)"])
    }

    /// docs/sep/sep-38.md, "Getting a price for a specific pair (GET /price)"
    func testGetPriceWithFeeDetails() async throws {
        priceMock = EndpointMock(host: host, path: "/sep38/price", body: priceJson)

        let quoteService = QuoteService(serviceAddress: serviceAddress)
        let priceResult = await quoteService.price(
            context: "sep6",
            sellAsset: "iso4217:USD",
            buyAsset: usdc,
            sellAmount: "100",
            jwt: jwtToken
        )

        guard case .success(let price) = priceResult else { return XCTFail("\(priceResult)") }
        XCTAssertEqual(price.totalPrice, "1.0204")
        XCTAssertEqual(price.price, "1.00")
        XCTAssertEqual(price.sellAmount, "100")
        XCTAssertEqual(price.buyAmount, "98")
        XCTAssertEqual(price.fee.total, "2.00")
        XCTAssertEqual(price.fee.asset, "iso4217:USD")
        XCTAssertEqual(price.fee.details?.map(\.name), ["Service fee", "Network fee"])
        XCTAssertEqual(price.fee.details?.map(\.amount), ["1.50", "0.50"])
        XCTAssertEqual(price.fee.details?.map(\.description), ["Anchor processing", nil])

        let request = try priceMock.singleRequest()
        XCTAssertEqual(try request.queryFields(), [
            "context": "sep6", "sell_asset": "iso4217:USD", "buy_asset": usdc, "sell_amount": "100",
        ])
        XCTAssertEqual(request.authorization, "Bearer \(jwtToken)")
    }

    /// docs/sep/sep-38.md, "Getting a price for a specific pair (GET /price)"
    func testGetPriceByBuyAmountAndWithDeliveryMethod() async throws {
        priceMock = EndpointMock(host: host, path: "/sep38/price", body: priceJson)

        let quoteService = QuoteService(serviceAddress: serviceAddress)
        let buyAmountResult = await quoteService.price(
            context: "sep6",
            sellAsset: "iso4217:USD",
            buyAsset: usdc,
            buyAmount: "98",
            jwt: jwtToken
        )
        let pixResult = await quoteService.price(
            context: "sep31",
            sellAsset: "iso4217:BRL",
            buyAsset: usdc,
            sellAmount: "500",
            sellDeliveryMethod: "PIX",
            countryCode: "BRA",
            jwt: jwtToken
        )

        guard case .success(let price) = buyAmountResult else { return XCTFail("\(buyAmountResult)") }
        XCTAssertEqual(price.sellAmount, "100")
        XCTAssertEqual(price.buyAmount, "98")
        guard case .success = pixResult else { return XCTFail("\(pixResult)") }

        XCTAssertEqual(try priceMock.requests.map { try $0.queryFields() }, [
            ["context": "sep6", "sell_asset": "iso4217:USD", "buy_asset": usdc, "buy_amount": "98"],
            ["context": "sep31", "sell_asset": "iso4217:BRL", "buy_asset": usdc, "sell_amount": "500",
             "sell_delivery_method": "PIX", "country_code": "BRA"],
        ])
        XCTAssertEqual(priceMock.requests.map(\.authorization), ["Bearer \(jwtToken)", "Bearer \(jwtToken)"])
    }

    /// docs/sep/sep-38.md, "Requesting a firm quote (POST /quote)"
    func testPostQuote() async throws {
        postQuoteMock = EndpointMock(method: "POST", host: host, path: "/sep38/quote", body: quoteJson)

        let quoteService = QuoteService(serviceAddress: serviceAddress)
        var request = Sep38PostQuoteRequest(context: "sep6", sellAsset: "iso4217:USD", buyAsset: usdc)
        request.sellAmount = "100"
        let quoteResult = await quoteService.postQuote(request: request, jwt: jwtToken)

        guard case .success(let quote) = quoteResult else { return XCTFail("\(quoteResult)") }
        assertIsMockedQuote(quote)

        let sentRequest = try postQuoteMock.singleRequest()
        XCTAssertEqual(try sentRequest.jsonFields(), [
            "context": "sep6", "sell_asset": "iso4217:USD", "buy_asset": usdc, "sell_amount": "100",
        ])
        XCTAssertEqual(sentRequest.authorization, "Bearer \(jwtToken)")
    }

    /// docs/sep/sep-38.md, "Requesting a firm quote (POST /quote)"
    func testPostQuoteWithExpirationAndWithDeliveryMethod() async throws {
        postQuoteMock = EndpointMock(method: "POST", host: host, path: "/sep38/quote", body: quoteJson)

        let quoteService = QuoteService(serviceAddress: serviceAddress)
        var expiringRequest = Sep38PostQuoteRequest(context: "sep6", sellAsset: "iso4217:USD", buyAsset: usdc)
        expiringRequest.sellAmount = "100"
        expiringRequest.expireAfter = expiration
        let expiringResult = await quoteService.postQuote(request: expiringRequest, jwt: jwtToken)

        var bankTransferRequest = Sep38PostQuoteRequest(context: "sep6", sellAsset: "iso4217:BRL", buyAsset: usdc)
        bankTransferRequest.sellAmount = "1000"
        bankTransferRequest.sellDeliveryMethod = "ACH"
        bankTransferRequest.countryCode = "BRA"
        let bankTransferResult = await quoteService.postQuote(request: bankTransferRequest, jwt: jwtToken)

        guard case .success(let quote) = expiringResult else { return XCTFail("\(expiringResult)") }
        XCTAssertEqual(quote.expiresAt, expiration)
        guard case .success = bankTransferResult else { return XCTFail("\(bankTransferResult)") }

        XCTAssertEqual(try postQuoteMock.requests.map { try $0.jsonFields() }, [
            ["context": "sep6", "sell_asset": "iso4217:USD", "buy_asset": usdc, "sell_amount": "100",
             "expire_after": "2030-01-01T00:00:00Z"],
            ["context": "sep6", "sell_asset": "iso4217:BRL", "buy_asset": usdc, "sell_amount": "1000",
             "sell_delivery_method": "ACH", "country_code": "BRA"],
        ])
        XCTAssertEqual(postQuoteMock.requests.map(\.authorization), ["Bearer \(jwtToken)", "Bearer \(jwtToken)"])
    }

    /// docs/sep/sep-38.md, "Retrieving a previous quote (GET /quote/:id)"
    func testGetQuote() async throws {
        getQuoteMock = EndpointMock(host: host, path: "/sep38/quote/\(quoteId)", body: quoteJson)

        let quoteService = QuoteService(serviceAddress: serviceAddress)
        let quoteResult = await quoteService.getQuote(id: quoteId, jwt: jwtToken)

        guard case .success(let quote) = quoteResult else { return XCTFail("\(quoteResult)") }
        assertIsMockedQuote(quote)
        XCTAssertEqual(try getQuoteMock.singleRequest().authorization, "Bearer \(jwtToken)")
    }

    /// docs/sep/sep-38.md, "Error handling"
    func testHandleServerErrors() async throws {
        let quoteService = QuoteService(serviceAddress: serviceAddress)
        var request = Sep38PostQuoteRequest(context: "sep6", sellAsset: "iso4217:USD", buyAsset: usdc)
        request.sellAmount = "100"

        let answers = [
            (400, #"{"error": "unsupported asset pair"}"#, "Bad request: unsupported asset pair"),
            (403, #"{"error": "token expired"}"#, "Permission denied: token expired"),
            (404, #"{"error": "unknown quote"}"#, "Quote not found: unknown quote"),
            (200, "no JSON", "Parsing failed"),
            (500, "", "Unexpected error: internal server error"),
        ]
        for (statusCode, body, expectedText) in answers {
            postQuoteMock = EndpointMock(method: "POST", host: host, path: "/sep38/quote",
                                         statusCode: statusCode, body: body)
            let quoteResult = await quoteService.postQuote(request: request, jwt: jwtToken)
            XCTAssertEqual(errorText(quoteResult), expectedText)
            XCTAssertEqual(postQuoteMock.requests.count, 1)
        }
    }

    /// docs/sep/sep-38.md, "Error handling"
    func testRefuseQuoteWithoutExactlyOneAmount() async {
        postQuoteMock = EndpointMock(method: "POST", host: host, path: "/sep38/quote", body: quoteJson)

        let quoteService = QuoteService(serviceAddress: serviceAddress)
        var request = Sep38PostQuoteRequest(context: "sep6", sellAsset: "iso4217:USD", buyAsset: usdc)
        let noAmountResult = await quoteService.postQuote(request: request, jwt: jwtToken)
        request.sellAmount = "100"
        request.buyAmount = "98"
        let bothAmountsResult = await quoteService.postQuote(request: request, jwt: jwtToken)

        let expectedText = "Invalid request: The caller must provide either sellAmount or buyAmount, but not both"
        XCTAssertEqual(errorText(noAmountResult), expectedText)
        XCTAssertEqual(errorText(bothAmountsResult), expectedText)
        XCTAssertEqual(postQuoteMock.requests.count, 0)
    }

    // MARK: - Helpers

    /// The text the page's `switch` prints for a failure; nil for a success.
    private func errorText(_ result: Sep38QuoteResponseEnum) -> String? {
        guard case .failure(let error) = result else { return nil }
        switch error {
        case .invalidArgument(let message):
            return "Invalid request: \(message)"
        case .badRequest(let message):
            return "Bad request: \(message)"
        case .permissionDenied(let message):
            return "Permission denied: \(message)"
        case .notFound(let message):
            return "Quote not found: \(message)"
        case .parsingResponseFailed:
            return "Parsing failed"
        case .horizonError(.internalServerError):
            return "Unexpected error: internal server error"
        case .horizonError(let horizonError):
            return "Unexpected error: \(horizonError)"
        }
    }

    /// Compares `quote` with `quoteJson`.
    private func assertIsMockedQuote(_ quote: Sep38QuoteResponse, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(quote.id, quoteId, file: file, line: line)
        XCTAssertEqual(quote.expiresAt, expiration, file: file, line: line)
        XCTAssertEqual(quote.totalPrice, "1.0204", file: file, line: line)
        XCTAssertEqual(quote.price, "1.00", file: file, line: line)
        XCTAssertEqual(quote.sellAsset, "iso4217:USD", file: file, line: line)
        XCTAssertEqual(quote.sellAmount, "100", file: file, line: line)
        XCTAssertEqual(quote.buyAsset, usdc, file: file, line: line)
        XCTAssertEqual(quote.buyAmount, "98", file: file, line: line)
    }

    // MARK: - Answers of the anchor

    private var infoJson: String {
        """
        {
            "assets": [
                {"asset": "\(usdc)"},
                {
                    "asset": "iso4217:BRL",
                    "country_codes": ["BRA"],
                    "sell_delivery_methods": [
                        {"name": "PIX", "description": "Pay with PIX."},
                        {"name": "ACH", "description": "Pay by bank transfer."}
                    ],
                    "buy_delivery_methods": [{"name": "PIX", "description": "Receive with PIX."}]
                }
            ]
        }
        """
    }

    private var pricesJson: String {
        """
        {
            "buy_assets": [
                {"asset": "\(usdc)", "price": "1.02", "decimals": 7},
                {"asset": "iso4217:BRL", "price": "0.18", "decimals": 2}
            ]
        }
        """
    }

    private var priceJson: String {
        """
        {
            "total_price": "1.0204",
            "price": "1.00",
            "sell_amount": "100",
            "buy_amount": "98",
            "fee": {
                "total": "2.00",
                "asset": "iso4217:USD",
                "details": [
                    {"name": "Service fee", "amount": "1.50", "description": "Anchor processing"},
                    {"name": "Network fee", "amount": "0.50"}
                ]
            }
        }
        """
    }

    private var quoteJson: String {
        """
        {
            "id": "\(quoteId)",
            "expires_at": "2030-01-01T00:00:00Z",
            "total_price": "1.0204",
            "price": "1.00",
            "sell_asset": "iso4217:USD",
            "sell_amount": "100",
            "buy_asset": "\(usdc)",
            "buy_amount": "98",
            "fee": {"total": "2.00", "asset": "iso4217:USD"}
        }
        """
    }
}
