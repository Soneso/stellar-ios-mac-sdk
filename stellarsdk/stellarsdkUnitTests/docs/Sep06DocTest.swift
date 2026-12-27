//
//  Sep06DocTest.swift
//  stellarsdkUnitTests
//
//  Runs the examples of docs/sep/sep-06.md against mocked endpoints.
//

import XCTest
import stellarsdk

class Sep06DocTest: XCTestCase {

    private let host = "anchor.example.com"
    private let domain = "https://anchor.example.com"
    private let serviceAddress = "https://anchor.example.com/sep6"
    private let accountId = "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ"
    private let anchorAccountId = "GBANAGOAXH5ONSBI2I6I5LHP2TCRHWMZIAMGUQH2TNKQNCOGJ7GC3ZOL"
    private let jwtToken = "sep10-token"
    private let transactionId = "82fhs729f63dh0v4"
    /// 2030-01-01T00:00:00Z
    private let newYear2030 = Date(timeIntervalSince1970: 1_893_456_000)

    private var tomlMock: EndpointMock!
    private var challengeMock: EndpointMock!
    private var tokenMock: EndpointMock!
    private var infoMock: EndpointMock!
    /// The endpoint under test: `/deposit`, `/withdraw`, their exchange variants, `/fee` or `/transactions`.
    private var transferMock: EndpointMock!
    private var transactionMock: EndpointMock!

    override func setUp() {
        URLProtocol.registerClass(ServerMock.self)
    }

    override func tearDown() {
        ServerMock.removeAll()
    }

    /// docs/sep/sep-06.md, "Quick example" and "Complete deposit flow"
    func testAuthenticateAndDepositUntilCompleted() async throws {
        let userKeyPair = try KeyPair.generateRandomKeyPair()
        let serverKeyPair = try KeyPair.generateRandomKeyPair()
        let challenge = try ChallengeServer(keyPair: serverKeyPair, homeDomain: host, webAuthDomain: host)
            .challenge(for: userKeyPair.accountId)
        tomlMock = EndpointMock(host: host, path: "/.well-known/stellar.toml", body: """
        TRANSFER_SERVER="\(serviceAddress)"
        WEB_AUTH_ENDPOINT="\(domain)/auth"
        SIGNING_KEY="\(serverKeyPair.accountId)"
        """)
        challengeMock = EndpointMock(host: host, path: "/auth", body: #"{"transaction": "\#(challenge)"}"#)
        tokenMock = EndpointMock(method: "POST", host: host, path: "/auth", body: #"{"token": "\#(jwtToken)"}"#)
        infoMock = EndpointMock(host: host, path: "/sep6/info", body: infoJson)
        transferMock = EndpointMock(host: host, path: "/sep6/deposit", body: depositJson)
        var statuses = ["pending_user_transfer_start", "completed"]
        transactionMock = EndpointMock(host: host, path: "/sep6/transaction") { [transactionId] _, _ in
            """
            {"transaction": {"id": "\(transactionId)", "kind": "deposit", "status": "\(statuses.removeFirst())",
                             "amount_out": "95.00", "started_at": "2030-01-01T00:00:00Z"}}
            """
        }

        let webAuthResult = await WebAuthenticator.from(domain: host, network: .testnet)
        guard case .success(let webAuth) = webAuthResult else { return XCTFail("\(webAuthResult)") }
        let jwtResult = await webAuth.jwtToken(forUserAccount: userKeyPair.accountId, signers: [userKeyPair])
        guard case .success(let token) = jwtResult else { return XCTFail("\(jwtResult)") }

        let transferService = try await transferServiceForDomain()
        let infoResult = await transferService.info()
        guard case .success(let info) = infoResult else { return XCTFail("\(infoResult)") }
        XCTAssertEqual(info.deposit?["USD"]?.enabled, true)

        var depositRequest = DepositRequest(assetCode: "USD", account: userKeyPair.accountId, jwt: token)
        depositRequest.type = "bank_account"
        depositRequest.amount = "100.00"
        depositRequest.claimableBalanceSupported = "true"
        let depositResult = await transferService.deposit(request: depositRequest)
        guard case .success(let deposit) = depositResult else { return XCTFail("\(depositResult)") }

        let txRequest = AnchorTransactionRequest(id: try XCTUnwrap(deposit.id), jwt: token)
        var polledStatuses: [AnchorTransactionStatus] = []
        while polledStatuses.last != .completed {
            let txResult = await transferService.getTransaction(request: txRequest)
            guard case .success(let txResponse) = txResult else { return XCTFail("\(txResult)") }
            polledStatuses.append(txResponse.transaction.status)
            XCTAssertEqual(txResponse.transaction.amountOut, "95.00")
        }
        XCTAssertEqual(polledStatuses, [.pendingUserTransferStart, .completed])

        XCTAssertEqual(try challengeMock.singleRequest().queryFields(),
                       ["account": userKeyPair.accountId, "home_domain": host])
        let tokenRequest = try tokenMock.singleRequest().jsonFields()
        XCTAssertEqual(tokenRequest.allKeys as? [String], ["transaction"])
        _ = try decodeTransaction(try XCTUnwrap(tokenRequest["transaction"] as? String),
                                  signedBy: [serverKeyPair, userKeyPair])
        XCTAssertEqual(tomlMock.requests.count, 2)
        XCTAssertEqual(infoMock.requests.count, 1)
        try assertRequests(to: transferMock, [
            "asset_code": "USD", "account": userKeyPair.accountId, "type": "bank_account", "amount": "100.00",
            "claimable_balance_supported": "true",
        ])
        try assertRequests(to: transactionMock, ["id": transactionId], ["id": transactionId])
    }

    /// docs/sep/sep-06.md, "Creating the service"
    func testCreateServiceFromDomainAndFromUrl() async throws {
        mockStellarToml()

        let discoveredService = try await transferServiceForDomain()
        let transferService = TransferServerService(serviceAddress: serviceAddress)

        XCTAssertEqual(discoveredService.transferServiceAddress, serviceAddress)
        XCTAssertEqual(transferService.transferServiceAddress, serviceAddress)
        XCTAssertEqual(tomlMock.requests.count, 1)
    }

    /// docs/sep/sep-06.md, "Querying anchor info"
    func testQueryAnchorInfo() async throws {
        mockStellarToml()
        infoMock = EndpointMock(host: host, path: "/sep6/info", body: infoJson)

        let transferService = try await transferServiceForDomain()
        let infoResult = await transferService.info()

        guard case .success(let info) = infoResult else { return XCTFail("\(infoResult)") }
        XCTAssertEqual(info.deposit?.mapValues(\.enabled), ["USD": true, "BTC": false])
        let usd = try XCTUnwrap(info.deposit?["USD"])
        XCTAssertEqual(usd.authenticationRequired, true)
        XCTAssertEqual(usd.minAmount, 10)
        XCTAssertEqual(usd.maxAmount, 10_000)
        XCTAssertEqual(usd.feeFixed, 5)
        XCTAssertEqual(usd.feePercent, 1)
        XCTAssertEqual(info.withdraw?.mapValues(\.enabled), ["USDC": true])
        XCTAssertEqual(info.depositExchange?.mapValues(\.enabled), ["USDC": true])
        XCTAssertEqual(info.withdrawExchange?.mapValues(\.enabled), ["USDC": false])
        XCTAssertEqual(info.features?.accountCreation, true)
        XCTAssertEqual(info.features?.claimableBalances, false)
        XCTAssertEqual(info.fee?.enabled, true)
        XCTAssertEqual(info.transactions?.enabled, true)
        XCTAssertEqual(info.transaction?.enabled, false)

        let request = try infoMock.singleRequest()
        XCTAssertEqual(try request.queryFields(), [:])
        XCTAssertNil(request.authorization)
    }

    /// docs/sep/sep-06.md, "Basic deposit request"
    func testRequestDeposit() async throws {
        mockStellarToml()
        transferMock = EndpointMock(host: host, path: "/sep6/deposit", body: depositJson)

        let transferService = try await transferServiceForDomain()
        var request = DepositRequest(assetCode: "USD", account: accountId, jwt: jwtToken)
        request.type = "bank_account"
        request.amount = "100.00"
        let depositResult = await transferService.deposit(request: request)

        guard case .success(let response) = depositResult else { return XCTFail("\(depositResult)") }
        XCTAssertEqual(response.how, "Pay to the bank account")
        XCTAssertEqual(response.instructions?.mapValues(\.value),
                       ["bank_number": "121122676", "bank_account_number": "13719713158835300"])
        XCTAssertEqual(response.instructions?.mapValues(\.description),
                       ["bank_number": "US bank routing number", "bank_account_number": "US bank account number"])
        XCTAssertEqual(response.id, transactionId)
        XCTAssertEqual(response.feeFixed, 5)
        XCTAssertEqual(response.feePercent, 1)
        XCTAssertEqual(response.minAmount, 10)
        XCTAssertEqual(response.maxAmount, 10_000)
        XCTAssertEqual(response.eta, 3600)
        XCTAssertEqual(response.extraInfo?.message, "Bank transfers take a day")

        try assertRequests(to: transferMock, [
            "asset_code": "USD", "account": accountId, "type": "bank_account", "amount": "100.00",
        ])
    }

    /// docs/sep/sep-06.md, "Deposit with all options"
    func testRequestDepositWithAllOptions() async throws {
        transferMock = EndpointMock(host: host, path: "/sep6/deposit", body: depositJson)

        var request = DepositRequest(assetCode: "USD", account: accountId, jwt: jwtToken)
        request.memoType = "id"
        request.memo = "12345"
        request.emailAddress = "user@example.com"
        request.type = "SEPA"
        request.lang = "en"
        request.onChangeCallback = "https://wallet.example.com/callback"
        request.amount = "500.00"
        request.countryCode = "USA"
        request.claimableBalanceSupported = "true"
        request.customerId = "cust-123"
        request.locationId = "loc-456"
        request.extraFields = ["custom_field": "value"]
        let transferService = TransferServerService(serviceAddress: serviceAddress)
        let depositResult = await transferService.deposit(request: request)

        guard case .success = depositResult else { return XCTFail("\(depositResult)") }
        try assertRequests(to: transferMock, [
            "asset_code": "USD", "account": accountId, "memo_type": "id", "memo": "12345",
            "email_address": "user@example.com", "type": "SEPA", "lang": "en",
            "on_change_callback": "https://wallet.example.com/callback", "amount": "500.00", "country_code": "USA",
            "claimable_balance_supported": "true", "customer_id": "cust-123", "location_id": "loc-456",
            "custom_field": "value",
        ])
    }

    /// docs/sep/sep-06.md, "Basic withdrawal request"
    func testRequestWithdrawal() async throws {
        mockStellarToml()
        transferMock = EndpointMock(host: host, path: "/sep6/withdraw", body: withdrawJson)

        let transferService = try await transferServiceForDomain()
        var request = WithdrawRequest(type: "bank_account", assetCode: "USDC", jwt: jwtToken)
        request.account = accountId
        request.amount = "500.00"
        let withdrawResult = await transferService.withdraw(request: request)

        guard case .success(let response) = withdrawResult else { return XCTFail("\(withdrawResult)") }
        XCTAssertEqual(response.accountId, anchorAccountId)
        XCTAssertEqual(response.memoType, "id")
        XCTAssertEqual(response.memo, "186384")
        XCTAssertEqual(response.id, transactionId)
        XCTAssertEqual(response.feeFixed, 5)
        XCTAssertEqual(response.feePercent, 0.5)
        XCTAssertEqual(response.minAmount, 10)
        XCTAssertEqual(response.maxAmount, 50_000)
        XCTAssertEqual(response.eta, 1800)

        try assertRequests(to: transferMock, [
            "type": "bank_account", "asset_code": "USDC", "account": accountId, "amount": "500.00",
        ])
    }

    /// docs/sep/sep-06.md, "Withdrawal with all options"
    func testRequestWithdrawalWithAllOptions() async throws {
        transferMock = EndpointMock(host: host, path: "/sep6/withdraw", body: withdrawJson)

        var request = WithdrawRequest(type: "bank_account", assetCode: "USDC", jwt: jwtToken)
        request.account = accountId
        request.lang = "en"
        request.onChangeCallback = "https://wallet.example.com/callback"
        request.amount = "1000.00"
        request.countryCode = "DEU"
        request.refundMemo = "refund-123"
        request.refundMemoType = "text"
        request.customerId = "cust-123"
        request.locationId = "loc-456"
        request.extraFields = ["bank_name": "Example Bank"]
        let transferService = TransferServerService(serviceAddress: serviceAddress)
        let withdrawResult = await transferService.withdraw(request: request)

        guard case .success = withdrawResult else { return XCTFail("\(withdrawResult)") }
        try assertRequests(to: transferMock, [
            "type": "bank_account", "asset_code": "USDC", "account": accountId, "lang": "en",
            "on_change_callback": "https://wallet.example.com/callback", "amount": "1000.00", "country_code": "DEU",
            "refund_memo": "refund-123", "refund_memo_type": "text", "customer_id": "cust-123",
            "location_id": "loc-456", "bank_name": "Example Bank",
        ])
    }

    /// docs/sep/sep-06.md, "Deposit exchange"
    func testRequestDepositExchange() async throws {
        mockStellarToml()
        transferMock = EndpointMock(host: host, path: "/sep6/deposit-exchange", body: depositJson)

        let transferService = try await transferServiceForDomain()
        var depositExchange = DepositExchangeRequest(
            destinationAsset: "USDC",
            sourceAsset: "iso4217:BRL",
            amount: "480.00",
            account: accountId,
            jwt: jwtToken
        )
        depositExchange.quoteId = "282837"
        depositExchange.type = "bank_account"
        let depositResult = await transferService.depositExchange(request: depositExchange)

        guard case .success(let response) = depositResult else { return XCTFail("\(depositResult)") }
        XCTAssertEqual(response.id, transactionId)
        XCTAssertEqual(response.instructions?["bank_number"]?.value, "121122676")

        try assertRequests(to: transferMock, [
            "destination_asset": "USDC", "source_asset": "iso4217:BRL", "amount": "480.00", "account": accountId,
            "quote_id": "282837", "type": "bank_account",
        ])
    }

    /// docs/sep/sep-06.md, "Withdraw exchange"
    func testRequestWithdrawExchange() async throws {
        mockStellarToml()
        transferMock = EndpointMock(host: host, path: "/sep6/withdraw-exchange", body: withdrawJson)

        let transferService = try await transferServiceForDomain()
        var withdrawExchange = WithdrawExchangeRequest(
            sourceAsset: "USDC",
            destinationAsset: "iso4217:NGN",
            amount: "100.00",
            type: "bank_account",
            jwt: jwtToken
        )
        withdrawExchange.quoteId = "282838"
        withdrawExchange.account = accountId
        let withdrawResult = await transferService.withdrawExchange(request: withdrawExchange)

        guard case .success(let response) = withdrawResult else { return XCTFail("\(withdrawResult)") }
        XCTAssertEqual(response.id, transactionId)
        XCTAssertEqual(response.accountId, anchorAccountId)
        XCTAssertEqual(response.memo, "186384")

        try assertRequests(to: transferMock, [
            "source_asset": "USDC", "destination_asset": "iso4217:NGN", "amount": "100.00", "type": "bank_account",
            "quote_id": "282838", "account": accountId,
        ])
    }

    /// docs/sep/sep-06.md, "Checking fees"
    func testCheckFee() async throws {
        mockStellarToml()
        infoMock = EndpointMock(host: host, path: "/sep6/info", body: infoJson)
        transferMock = EndpointMock(host: host, path: "/sep6/fee", body: #"{"fee": 0.013}"#)

        let transferService = try await transferServiceForDomain()
        let infoResult = await transferService.info()
        guard case .success(let info) = infoResult else { return XCTFail("\(infoResult)") }
        XCTAssertEqual(info.fee?.enabled, true)
        var feeRequest = FeeRequest(operation: "deposit", assetCode: "USD", amount: 100.00, jwt: jwtToken)
        feeRequest.type = "bank_account"
        let feeResult = await transferService.fee(request: feeRequest)

        guard case .success(let feeResponse) = feeResult else { return XCTFail("\(feeResult)") }
        XCTAssertEqual(feeResponse.fee, 0.013)
        XCTAssertEqual(infoMock.requests.count, 1)
        try assertRequests(to: transferMock, [
            "operation": "deposit", "asset_code": "USD", "amount": "100", "type": "bank_account",
        ])
    }

    /// docs/sep/sep-06.md, "Transaction history"
    func testListTransactions() async throws {
        mockStellarToml()
        transferMock = EndpointMock(host: host, path: "/sep6/transactions", body: transactionsJson)

        let transferService = try await transferServiceForDomain()
        var request = AnchorTransactionsRequest(assetCode: "USD", account: accountId, jwt: jwtToken)
        request.noOlderThan = newYear2030
        request.limit = 10
        request.kind = "deposit"
        request.pagingId = nil
        request.lang = "en"
        let transactionsResult = await transferService.getTransactions(request: request)

        guard case .success(let response) = transactionsResult else { return XCTFail("\(transactionsResult)") }
        let transactions = response.transactions
        XCTAssertEqual(transactions.map(\.id), ["exchange", "refunded"])
        XCTAssertEqual(transactions.map(\.kind), [.depositExchange, .deposit])
        XCTAssertEqual(transactions.map(\.status), [.completed, .refunded])
        XCTAssertEqual(transactions.map(\.amountIn), ["500", "10"])
        XCTAssertEqual(transactions.map(\.amountOut), ["95", nil])
        XCTAssertEqual(transactions.map(\.startedAt), [newYear2030, newYear2030.addingTimeInterval(24 * 3600)])
        XCTAssertEqual(transactions.map(\.amountInAsset), ["iso4217:BRL", nil])
        XCTAssertEqual(transactions.map(\.amountOutAsset), ["stellar:USDC:\(anchorAccountId)", nil])
        XCTAssertEqual(transactions.map { $0.feeDetails?.total }, ["25", nil])
        XCTAssertEqual(transactions.map(\.amountFee), [nil, "1"])
        XCTAssertEqual(transactions.map { $0.refunds?.amountRefunded }, [nil, "9"])

        try assertRequests(to: transferMock, [
            "asset_code": "USD", "account": accountId, "no_older_than": "2030-01-01T00:00:00Z", "limit": "10",
            "kind": "deposit", "lang": "en",
        ])
    }

    /// docs/sep/sep-06.md, "Single transaction status"
    func testGetTransactionByEachIdentifier() async throws {
        mockStellarToml()
        transactionMock = EndpointMock(host: host, path: "/sep6/transaction", body: """
        {"transaction": {
            "id": "\(transactionId)", "kind": "withdrawal", "status": "pending_user_transfer_start",
            "started_at": "2030-01-01T00:00:00Z",
            "user_action_required_by": "2030-01-01T00:00:00Z",
            "withdraw_anchor_account": "\(anchorAccountId)", "withdraw_memo": "186384", "withdraw_memo_type": "id",
            "instructions": {"bank_number": {"value": "121122676", "description": "US bank routing number"}},
            "claimable_balance_id": "000000000102030405"
        }}
        """)
        let stellarTransactionId = "17a670bc424ff5ce3b386dbfaae9990b66a2a37b4fbe51547e8794962a3f9e6a"

        let transferService = try await transferServiceForDomain()
        let requests = [
            AnchorTransactionRequest(id: transactionId, jwt: jwtToken),
            AnchorTransactionRequest(stellarTransactionId: stellarTransactionId, jwt: jwtToken),
            AnchorTransactionRequest(externalTransactionId: "1238234", jwt: jwtToken),
        ]
        for request in requests {
            let transactionResult = await transferService.getTransaction(request: request)
            guard case .success(let response) = transactionResult else { return XCTFail("\(transactionResult)") }
            let transaction = response.transaction
            XCTAssertEqual(transaction.status, .pendingUserTransferStart)
            XCTAssertEqual(transaction.kind, .withdrawal)
            XCTAssertEqual(transaction.userActionRequiredBy, newYear2030)
            XCTAssertEqual(transaction.withdrawAnchorAccount, anchorAccountId)
            XCTAssertEqual(transaction.withdrawMemo, "186384")
            XCTAssertEqual(transaction.withdrawMemoType, "id")
            XCTAssertEqual(transaction.instructions?.mapValues(\.value), ["bank_number": "121122676"])
            XCTAssertEqual(transaction.claimableBalanceId, "000000000102030405")
        }

        try assertRequests(to: transactionMock, ["id": transactionId],
                           ["stellar_transaction_id": stellarTransactionId], ["external_transaction_id": "1238234"])
    }

    /// docs/sep/sep-06.md, "Updating pending transactions"
    func testReadRequiredInfoUpdates() async throws {
        mockStellarToml()
        transactionMock = EndpointMock(host: host, path: "/sep6/transaction", body: """
        {"transaction": {
            "id": "\(transactionId)", "kind": "withdrawal", "status": "pending_transaction_info_update",
            "started_at": "2030-01-01T00:00:00Z",
            "required_info_message": "The bank account does not exist",
            "required_info_updates": {"transaction": {
                "dest": {"description": "your bank account number"},
                "dest_extra": {"description": "your routing number"}
            }}
        }}
        """)

        let transferService = try await transferServiceForDomain()
        let txRequest = AnchorTransactionRequest(id: transactionId, jwt: jwtToken)
        let txResult = await transferService.getTransaction(request: txRequest)

        guard case .success(let txResponse) = txResult else { return XCTFail("\(txResult)") }
        XCTAssertEqual(txResponse.transaction.status, .pendingTransactionInfoUpdate)
        XCTAssertEqual(txResponse.transaction.requiredInfoUpdates?.fields?.mapValues(\.description),
                       ["dest": "your bank account number", "dest_extra": "your routing number"])
        XCTAssertEqual(txResponse.transaction.requiredInfoMessage, "The bank account does not exist")
        try assertRequests(to: transactionMock, ["id": transactionId])
    }

    /// docs/sep/sep-06.md, "Basic deposit request" and "Error handling"
    func testHandleDepositErrors() async throws {
        let authentication = try await depositError(statusCode: 403, body: #"{"type": "authentication_required"}"#)
        guard case .authenticationRequired = authentication else { return XCTFail("\(authentication)") }

        let missingFields = try await depositError(statusCode: 403, body: """
        {"type": "non_interactive_customer_info_needed", "fields": ["family_name", "given_name"]}
        """)
        guard case .informationNeeded(.nonInteractive(let needed)) = missingFields else {
            return XCTFail("\(missingFields)")
        }
        XCTAssertEqual(needed.fields, ["family_name", "given_name"])

        let denied = try await depositError(statusCode: 403, body: """
        {"type": "customer_info_status", "status": "denied", "more_info_url": "https://anchor.example.com/kyc"}
        """)
        guard case .informationNeeded(.status(let deniedInfo)) = denied else { return XCTFail("\(denied)") }
        XCTAssertEqual(deniedInfo.status, "denied")
        XCTAssertEqual(deniedInfo.moreInfoUrl, "https://anchor.example.com/kyc")

        let pending = try await depositError(statusCode: 403, body: """
        {"type": "customer_info_status", "status": "pending", "eta": 3600}
        """)
        guard case .informationNeeded(.status(let pendingInfo)) = pending else { return XCTFail("\(pending)") }
        XCTAssertEqual(pendingInfo.status, "pending")
        XCTAssertEqual(pendingInfo.eta, 3600)

        let anchorError = try await depositError(statusCode: 400, body: #"{"error": "Unsupported asset"}"#)
        guard case .anchorError(message: "Unsupported asset") = anchorError else { return XCTFail("\(anchorError)") }

        let unreadable = try await depositError(statusCode: 200, body: "no JSON")
        guard case .parsingResponseFailed = unreadable else { return XCTFail("\(unreadable)") }

        let serverError = try await depositError(statusCode: 500, body: "")
        guard case .horizonError(.internalServerError) = serverError else { return XCTFail("\(serverError)") }
    }

    /// docs/sep/sep-06.md, "Error handling"
    func testHandleDomainErrors() async {
        tomlMock = EndpointMock(host: host, path: "/.well-known/stellar.toml", body: "VERSION=\"2.0.0\"")
        let malformedDomain = await TransferServerService.forDomain(domain: "\(domain):port")
        guard case .failure(.invalidDomain) = malformedDomain else { return XCTFail("\(malformedDomain)") }
        XCTAssertEqual(tomlMock.requests.count, 0)
        let withoutServer = await TransferServerService.forDomain(domain: domain)
        guard case .failure(.noTransferServerSet) = withoutServer else { return XCTFail("\(withoutServer)") }
        XCTAssertEqual(tomlMock.requests.count, 1)

        tomlMock = EndpointMock(host: host, path: "/.well-known/stellar.toml", statusCode: 404, body: "")
        let withoutToml = await TransferServerService.forDomain(domain: domain)
        guard case .failure(.invalidToml) = withoutToml else { return XCTFail("\(withoutToml)") }
        XCTAssertEqual(tomlMock.requests.count, 1)
    }

    // MARK: - Helpers

    private func mockStellarToml() {
        tomlMock = EndpointMock(host: host, path: "/.well-known/stellar.toml",
                                body: "TRANSFER_SERVER=\"\(serviceAddress)\"")
    }

    private func transferServiceForDomain() async throws -> TransferServerService {
        let earlierRequests = tomlMock.requests.count
        let result = await TransferServerService.forDomain(domain: domain)
        XCTAssertEqual(tomlMock.requests.count, earlierRequests + 1)
        switch result {
        case .success(let service): return service
        case .failure(let error): throw error
        }
    }

    /// Checks that `mock` answered one request with the token for each of `queries`, in this order.
    private func assertRequests(to mock: EndpointMock, _ queries: [String: String]...,
                                file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(try mock.requests.map { try $0.queryFields(file: file, line: line) }, queries,
                       file: file, line: line)
        XCTAssertEqual(mock.requests.map(\.authorization), queries.map { _ in "Bearer \(jwtToken)" },
                       file: file, line: line)
    }

    /// The error of a deposit that the anchor answers with `statusCode` and `body`.
    private func depositError(statusCode: Int, body: String) async throws -> TransferServerError {
        transferMock = EndpointMock(host: host, path: "/sep6/deposit", statusCode: statusCode, body: body)
        let transferService = TransferServerService(serviceAddress: serviceAddress)
        let request = DepositRequest(assetCode: "USD", account: accountId, jwt: jwtToken)
        let result = await transferService.deposit(request: request)
        try assertRequests(to: transferMock, ["asset_code": "USD", "account": accountId])
        guard case .failure(let error) = result else {
            throw StellarSDKError.invalidArgument(message: "The deposit succeeded: \(result)")
        }
        return error
    }

    // MARK: - Anchor answers

    private let infoJson = """
    {
        "deposit": {
            "USD": {"enabled": true, "authentication_required": true, "fee_fixed": 5, "fee_percent": 1,
                    "min_amount": 10, "max_amount": 10000},
            "BTC": {"enabled": false}
        },
        "deposit-exchange": {"USDC": {"enabled": true}},
        "withdraw": {"USDC": {"enabled": true}},
        "withdraw-exchange": {"USDC": {"enabled": false}},
        "fee": {"enabled": true},
        "transactions": {"enabled": true},
        "transaction": {"enabled": false},
        "features": {"account_creation": true, "claimable_balances": false}
    }
    """

    private lazy var depositJson = """
    {
        "how": "Pay to the bank account",
        "instructions": {
            "bank_number": {"value": "121122676", "description": "US bank routing number"},
            "bank_account_number": {"value": "13719713158835300", "description": "US bank account number"}
        },
        "id": "\(transactionId)",
        "eta": 3600,
        "min_amount": 10,
        "max_amount": 10000,
        "fee_fixed": 5,
        "fee_percent": 1,
        "extra_info": {"message": "Bank transfers take a day"}
    }
    """

    private lazy var withdrawJson = """
    {
        "account_id": "\(anchorAccountId)",
        "memo_type": "id",
        "memo": "186384",
        "id": "\(transactionId)",
        "eta": 1800,
        "min_amount": 10,
        "max_amount": 50000,
        "fee_fixed": 5,
        "fee_percent": 0.5
    }
    """

    private lazy var transactionsJson = """
    {"transactions": [
        {
            "id": "exchange", "kind": "deposit-exchange", "status": "completed",
            "started_at": "2030-01-01T00:00:00Z",
            "amount_in": "500", "amount_in_asset": "iso4217:BRL",
            "amount_out": "95", "amount_out_asset": "stellar:USDC:\(anchorAccountId)",
            "fee_details": {"total": "25", "asset": "iso4217:BRL"}
        },
        {
            "id": "refunded", "kind": "deposit", "status": "refunded",
            "started_at": "2030-01-02T00:00:00Z",
            "amount_in": "10", "amount_fee": "1",
            "refunds": {"amount_refunded": "9", "amount_fee": "1", "payments": []}
        }
    ]}
    """
}
