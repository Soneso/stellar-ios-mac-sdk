//
//  Sep24DocTest.swift
//  stellarsdkUnitTests
//
//  Runs the examples of docs/sep/sep-24.md against mocked endpoints.
//

import XCTest
import stellarsdk

class Sep24DocTest: XCTestCase {

    private let host = "api.anchor.com"
    private let service = InteractiveService(serviceAddress: "https://api.anchor.com/sep24")
    private let jwtToken = "sep10-token"
    private let transactionId = "82fhs729f63dh0v4"
    private let accountId = "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ"
    private let issuerAccountId = "GDUKMGUGDZQK6YHYA5Z6AY2G4XDSZPSZ3SW5UN3ARVMO6QSRDWP5YLEX"

    private var tomlMock: EndpointMock!
    private var infoMock: EndpointMock!
    private var depositMock: EndpointMock!
    private var withdrawMock: EndpointMock!
    private var transactionMock: EndpointMock!
    private var historyMock: EndpointMock!
    private var feeMock: EndpointMock!
    private var accountMock: EndpointMock!
    private var submissionMock: EndpointMock!

    override func setUp() {
        URLProtocol.registerClass(ServerMock.self)
        depositMock = interactiveMock(path: "/sep24/transactions/deposit/interactive")
        withdrawMock = interactiveMock(path: "/sep24/transactions/withdraw/interactive")
    }

    override func tearDown() {
        ServerMock.removeAll()
    }

    /// docs/sep/sep-24.md, "Quick example", "Creating the interactive service", and "Basic deposit"
    func testStartDepositWithAnchorOfDomain() async throws {
        tomlMock = EndpointMock(host: "testanchor.stellar.org", path: "/.well-known/stellar.toml",
                                body: #"TRANSFER_SERVER_SEP0024="https://api.anchor.com/sep24""#)

        let serviceResult = await InteractiveService.forDomain(domain: "https://testanchor.stellar.org")
        guard case .success(let service) = serviceResult else { return XCTFail("\(serviceResult)") }
        let result = await service.deposit(request: Sep24DepositRequest(jwt: jwtToken, assetCode: "USD"))

        guard case .success(let response) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(service.serviceAddress, "https://api.anchor.com/sep24")
        XCTAssertEqual(response.url, "https://api.anchor.com/kyc?id=1")
        XCTAssertEqual(response.id, transactionId)
        XCTAssertEqual(tomlMock.requests.count, 1)
        try assertSent(to: depositMock, ["asset_code": "USD"])
    }

    /// docs/sep/sep-24.md, "Getting anchor information"
    func testGetAnchorInformation() async throws {
        infoMock = EndpointMock(host: host, path: "/sep24/info", body: infoJson)

        let infoResult = await service.info(language: "en")

        guard case .success(let info) = infoResult else { return XCTFail("\(infoResult)") }
        XCTAssertEqual(info.depositAssets.map { Array($0.keys) }, ["USD"])
        let deposit = try XCTUnwrap(info.depositAssets?["USD"])
        XCTAssertTrue(deposit.enabled)
        XCTAssertEqual(deposit.minAmount, 0.1)
        XCTAssertEqual(deposit.maxAmount, 1000)
        XCTAssertEqual(deposit.feeFixed, 5)
        XCTAssertEqual(deposit.feePercent, 1)
        XCTAssertEqual(deposit.feeMinimum, 2)
        XCTAssertEqual(info.withdrawAssets?.mapValues(\.enabled), ["USD": true, "ETH": false])
        XCTAssertEqual(info.featureFlags?.accountCreation, true)
        XCTAssertEqual(info.featureFlags?.claimableBalances, false)
        XCTAssertEqual(info.feeEndpointInfo?.enabled, true)
        XCTAssertEqual(info.feeEndpointInfo?.authenticationRequired, true)
        let request = try infoMock.singleRequest()
        XCTAssertEqual(try request.queryFields(), ["lang": "en"])
        XCTAssertNil(request.authorization)
    }

    /// docs/sep/sep-24.md, "Deposit with amount and account options"
    func testStartDepositToOtherAccount() async throws {
        var request = Sep24DepositRequest(jwt: jwtToken, assetCode: "USD")
        request.amount = "100.0"
        request.account = accountId
        request.memo = "12345"
        request.memoType = "id"
        request.lang = "en-US"
        try await assertDeposit(request, sends: [
            "asset_code": "USD",
            "amount": "100.0",
            "account": accountId,
            "memo": "12345",
            "memo_type": "id",
            "lang": "en-US",
        ])
    }

    /// docs/sep/sep-24.md, "Deposit with asset issuer"
    func testStartDepositOfAssetOfIssuer() async throws {
        var request = Sep24DepositRequest(jwt: jwtToken, assetCode: "USD")
        request.assetIssuer = issuerAccountId
        try await assertDeposit(request, sends: ["asset_code": "USD", "asset_issuer": issuerAccountId])
    }

    /// docs/sep/sep-24.md, "Deposit with SEP-38 quote"
    func testStartDepositWithQuote() async throws {
        var request = Sep24DepositRequest(jwt: jwtToken, assetCode: "USDC")
        request.quoteId = "quote-abc-123"
        request.sourceAsset = "iso4217:EUR"
        request.amount = "100.0"
        try await assertDeposit(request, sends: [
            "asset_code": "USDC",
            "quote_id": "quote-abc-123",
            "source_asset": "iso4217:EUR",
            "amount": "100.0",
        ])
    }

    /// docs/sep/sep-24.md, "Pre-filling KYC data"
    func testStartDepositWithPersonalInformation() async throws {
        var request = Sep24DepositRequest(jwt: jwtToken, assetCode: "USD")
        request.kycFields = [
            KYCNaturalPersonFieldsEnum.firstName("Jane"),
            KYCNaturalPersonFieldsEnum.lastName("Doe"),
            KYCNaturalPersonFieldsEnum.emailAddress("jane@example.com"),
            KYCNaturalPersonFieldsEnum.mobileNumber("+1234567890"),
        ]
        try await assertDeposit(request, sends: [
            "asset_code": "USD",
            "first_name": "Jane",
            "last_name": "Doe",
            "email_address": "jane@example.com",
            "mobile_number": "+1234567890",
        ])
    }

    /// docs/sep/sep-24.md, "Pre-filling organization KYC data"
    func testStartDepositWithOrganizationInformation() async throws {
        var request = Sep24DepositRequest(jwt: jwtToken, assetCode: "USD")
        request.kycOrganizationFields = [
            KYCOrganizationFieldsEnum.name("Acme Corporation"),
            KYCOrganizationFieldsEnum.registeredAddress("123 Business St, Suite 100"),
            KYCOrganizationFieldsEnum.email("contact@acme.com"),
        ]
        try await assertDeposit(request, sends: [
            "asset_code": "USD",
            "organization.name": "Acme Corporation",
            "organization.registered_address": "123 Business St, Suite 100",
            "organization.email": "contact@acme.com",
        ])
    }

    /// docs/sep/sep-24.md, "Custom fields and files"
    func testStartDepositWithCustomFieldsAndFiles() async throws {
        var request = Sep24DepositRequest(jwt: jwtToken, assetCode: "USD")
        request.customFields = [
            "employer_name": "Tech Corp",
            "occupation": "Software Engineer",
        ]
        request.customFiles = ["proof_of_income": Data("statement".utf8)]
        try await assertDeposit(request, sends: [
            "asset_code": "USD",
            "employer_name": "Tech Corp",
            "occupation": "Software Engineer",
            "proof_of_income": "statement",
        ])
    }

    /// docs/sep/sep-24.md, "Deposit with claimable balance support"
    func testStartDepositWithClaimableBalanceSupport() async throws {
        var request = Sep24DepositRequest(jwt: jwtToken, assetCode: "USD")
        request.claimableBalanceSupported = "true"
        try await assertDeposit(request, sends: ["asset_code": "USD", "claimable_balance_supported": "true"])
    }

    /// docs/sep/sep-24.md, "Deposit native XLM"
    func testStartDepositOfNativeAsset() async throws {
        try await assertDeposit(Sep24DepositRequest(jwt: jwtToken, assetCode: "native"),
                                sends: ["asset_code": "native"])
    }

    /// docs/sep/sep-24.md, "Basic withdrawal" and "Withdrawal with options"
    func testStartWithdrawalFromAccount() async throws {
        var request = Sep24WithdrawRequest(jwt: jwtToken, assetCode: "USD")
        request.amount = "500.0"
        request.account = accountId
        request.lang = "de"
        try await assertWithdrawal(request, sends: [
            "asset_code": "USD",
            "amount": "500.0",
            "account": accountId,
            "lang": "de",
        ])
    }

    /// docs/sep/sep-24.md, "Withdrawal with refund memo"
    func testStartWithdrawalWithRefundMemo() async throws {
        var request = Sep24WithdrawRequest(jwt: jwtToken, assetCode: "USD")
        request.amount = "500.0"
        request.refundMemo = "refund-123"
        request.refundMemoType = "text"
        try await assertWithdrawal(request, sends: [
            "asset_code": "USD",
            "amount": "500.0",
            "refund_memo": "refund-123",
            "refund_memo_type": "text",
        ])
    }

    /// docs/sep/sep-24.md, "Withdrawal with SEP-38 quote (asset exchange)"
    func testStartWithdrawalWithQuote() async throws {
        var request = Sep24WithdrawRequest(jwt: jwtToken, assetCode: "USDC")
        request.quoteId = "quote-xyz-789"
        request.destinationAsset = "iso4217:EUR"
        request.amount = "500.0"
        try await assertWithdrawal(request, sends: [
            "asset_code": "USDC",
            "quote_id": "quote-xyz-789",
            "destination_asset": "iso4217:EUR",
            "amount": "500.0",
        ])
    }

    /// docs/sep/sep-24.md, "Withdrawal with KYC data"
    func testStartWithdrawalWithPersonAndBankAccount() async throws {
        var request = Sep24WithdrawRequest(jwt: jwtToken, assetCode: "USD")
        request.kycFields = [
            KYCNaturalPersonFieldsEnum.firstName("John"),
            KYCNaturalPersonFieldsEnum.lastName("Smith"),
            KYCNaturalPersonFieldsEnum.emailAddress("john@example.com"),
        ]
        request.kycFinancialAccountFields = [
            KYCFinancialAccountFieldsEnum.bankAccountNumber("123456789"),
            KYCFinancialAccountFieldsEnum.bankNumber("987654321"),
        ]
        try await assertWithdrawal(request, sends: [
            "asset_code": "USD",
            "first_name": "John",
            "last_name": "Smith",
            "email_address": "john@example.com",
            "bank_account_number": "123456789",
            "bank_number": "987654321",
        ])
    }

    /// docs/sep/sep-24.md, "Completing a withdrawal payment"
    func testPayWithdrawalToAnchor() async throws {
        let sourceKeyPair = try KeyPair.generateRandomKeyPair()
        let hash = Data(repeating: 7, count: 32)
        let memos = [
            ("text", "order 7", Memo.text("order 7")),
            ("id", "186384", Memo.id(186384)),
            ("hash", hash.base64EncodedString(), Memo.hash(hash)),
        ]
        for (memoType, memoValue, expectedMemo) in memos {
            answerTransaction("""
                "kind": "withdrawal", "status": "pending_user_transfer_start", "amount_in": "510.25",
                "withdraw_anchor_account": "\(accountId)",
                "withdraw_memo": "\(memoValue)", "withdraw_memo_type": "\(memoType)"
                """)
            accountMock = .horizonAccount(sourceKeyPair.accountId, sequenceNumber: 41)
            submissionMock = .horizonSubmission()

            var txRequest = Sep24TransactionRequest(jwt: jwtToken)
            txRequest.id = transactionId
            let tx = try await transaction(txRequest, query: ["id": transactionId])
            XCTAssertEqual(tx.status, "pending_user_transfer_start")
            try await payWithdrawal(tx, from: sourceKeyPair)

            XCTAssertEqual(accountMock.requests.count, 1)
            let submitted = try submissionMock.submittedTransaction(signedBy: [sourceKeyPair])
            XCTAssertEqual(submitted.memo, expectedMemo)
            XCTAssertEqual(submitted.operations.count, 1)
            let payment = try XCTUnwrap(submitted.operations.first as? PaymentOperation)
            XCTAssertEqual(payment.destinationAccountId, accountId)
            XCTAssertEqual(payment.asset.toCanonicalForm(), "USD:\(issuerAccountId)")
            XCTAssertEqual(payment.amount, Decimal(string: "510.25"))
        }
    }

    /// docs/sep/sep-24.md, "Get a single transaction by ID"
    func testGetTransactionById() async throws {
        answerTransaction("""
            "kind": "withdrawal", "status": "completed", "amount_in": "510", "amount_out": "490",
            "amount_fee": "5", "message": "Paid out", "more_info_url": "https://api.anchor.com/tx/1"
            """)

        var request = Sep24TransactionRequest(jwt: jwtToken)
        request.id = transactionId
        let tx = try await transaction(request, query: ["id": transactionId])

        XCTAssertEqual(tx.id, transactionId)
        XCTAssertEqual(tx.kind, "withdrawal")
        XCTAssertEqual(tx.status, "completed")
        XCTAssertEqual(tx.startedAt, Date(timeIntervalSince1970: 1_704_067_200))
        XCTAssertEqual(tx.amountIn, "510")
        XCTAssertEqual(tx.amountOut, "490")
        XCTAssertEqual(tx.amountFee, "5")
        XCTAssertEqual(tx.message, "Paid out")
        XCTAssertEqual(tx.moreInfoUrl, "https://api.anchor.com/tx/1")
    }

    /// docs/sep/sep-24.md, "Get transaction by Stellar transaction ID" and "Get transaction by external transaction ID"
    func testGetTransactionByOtherIds() async throws {
        var stellarRequest = Sep24TransactionRequest(jwt: jwtToken)
        stellarRequest.stellarTransactionId = "abc123def456"
        var externalRequest = Sep24TransactionRequest(jwt: jwtToken)
        externalRequest.externalTransactionId = "BANK-REF-123456"
        let requests = [
            (stellarRequest, ["stellar_transaction_id": "abc123def456"]),
            (externalRequest, ["external_transaction_id": "BANK-REF-123456"]),
        ]
        for (request, query) in requests {
            answerTransaction(#""kind": "deposit", "status": "completed""#)
            let tx = try await transaction(request, query: query)
            XCTAssertEqual(tx.id, transactionId)
        }
    }

    /// docs/sep/sep-24.md, "Get transaction history"
    func testGetTransactionHistory() async throws {
        historyMock = EndpointMock(host: host, path: "/sep24/transactions", body: historyJson)

        var request = Sep24TransactionsRequest(jwt: jwtToken, assetCode: "USD")
        request.limit = 10
        request.kind = "deposit"
        request.noOlderThan = Date(timeIntervalSince1970: 1704067200)
        request.lang = "en"
        let result = await service.getTransactions(request: request)

        guard case .success(let response) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(response.transactions.map(\.id), ["tx-1", "tx-2"])
        XCTAssertEqual(response.transactions.map(\.kind), ["deposit", "deposit"])
        XCTAssertEqual(response.transactions.map(\.status), ["pending_external", "incomplete"])
        XCTAssertEqual(response.transactions.map(\.amountIn), ["18.34", nil])
        try assertQueries(of: historyMock, [[
            "asset_code": "USD",
            "limit": "10",
            "kind": "deposit",
            "no_older_than": "2024-01-01T00:00:00Z",
            "lang": "en",
        ]])
    }

    /// docs/sep/sep-24.md, "Pagination with paging ID"
    func testGetNextPageOfHistory() async throws {
        historyMock = EndpointMock(host: host, path: "/sep24/transactions", body: historyJson)

        var request = Sep24TransactionsRequest(jwt: jwtToken, assetCode: "USD")
        request.limit = 10
        let result = await service.getTransactions(request: request)
        guard case .success(let response) = result else { return XCTFail("\(result)") }
        var nextRequest = Sep24TransactionsRequest(jwt: jwtToken, assetCode: "USD")
        nextRequest.pagingId = response.transactions.last?.id
        let nextResult = await service.getTransactions(request: nextRequest)

        guard case .success = nextResult else { return XCTFail("\(nextResult)") }
        try assertQueries(of: historyMock, [
            ["asset_code": "USD", "limit": "10"],
            ["asset_code": "USD", "paging_id": "tx-2"],
        ])
    }

    /// docs/sep/sep-24.md, "Reading transaction fields"
    func testReadTransactionFields() async throws {
        var request = Sep24TransactionRequest(jwt: jwtToken)
        request.id = transactionId

        answerTransaction("""
            "kind": "deposit", "status": "completed", "status_eta": 3600, "kyc_verified": true,
            "user_action_required_by": "2024-01-01T00:00:00Z", "claimable_balance_id": "balance-1"
            """)
        let deposit = try await transaction(request, query: ["id": transactionId])
        XCTAssertEqual(deposit.statusEta, 3600)
        XCTAssertEqual(deposit.kycVerified, true)
        XCTAssertEqual(deposit.userActionRequiredBy, Date(timeIntervalSince1970: 1_704_067_200))
        XCTAssertEqual(deposit.claimableBalanceId, "balance-1")

        answerTransaction("""
            "kind": "withdrawal", "status": "pending_user_transfer_start", "amount_in": "510",
            "withdraw_anchor_account": "\(accountId)", "withdraw_memo": "186384", "withdraw_memo_type": "id"
            """)
        let withdrawal = try await transaction(request, query: ["id": transactionId])
        XCTAssertEqual(withdrawal.amountIn, "510")
        XCTAssertEqual(withdrawal.withdrawAnchorAccount, accountId)
        XCTAssertEqual(withdrawal.withdrawMemo, "186384")
        XCTAssertEqual(withdrawal.withdrawMemoType, "id")
        XCTAssertNil(withdrawal.kycVerified)
    }

    /// docs/sep/sep-24.md, "Handling refunds"
    func testReadRefunds() async throws {
        answerTransaction("""
            "kind": "withdrawal", "status": "refunded",
            "refunds": {
                "amount_refunded": "10",
                "amount_fee": "5",
                "payments": [
                    {"id": "abc123", "id_type": "stellar", "amount": "6", "fee": "3"},
                    {"id": "BANK-REF-1", "id_type": "external", "amount": "4", "fee": "2"}
                ]
            }
            """)

        var request = Sep24TransactionRequest(jwt: jwtToken)
        request.id = transactionId
        let tx = try await transaction(request, query: ["id": transactionId])

        XCTAssertEqual(tx.status, "refunded")
        XCTAssertEqual(tx.refunds?.amountRefunded, "10")
        XCTAssertEqual(tx.refunds?.amountFee, "5")
        let payments = try XCTUnwrap(tx.refunds?.payments)
        XCTAssertEqual(payments.map(\.id), ["abc123", "BANK-REF-1"])
        XCTAssertEqual(payments.map(\.idType), ["stellar", "external"])
        XCTAssertEqual(payments.map(\.amount), ["6", "4"])
        XCTAssertEqual(payments.map(\.fee), ["3", "2"])
    }

    /// docs/sep/sep-24.md, "Error handling"
    func testReportErrorsOfDeposit() async throws {
        let answers = [
            (403, #"{"type": "authentication_required"}"#, "Authentication required"),
            (400, #"{"error": "unsupported asset"}"#, "Anchor error: unsupported asset"),
            (404, "no such endpoint", "Not found: no such endpoint"),
            (200, "no JSON", "Parse error"),
            (503, "", "Network error"),
        ]
        for (statusCode, body, expectedText) in answers {
            depositMock = EndpointMock(method: "POST", host: host, path: "/sep24/transactions/deposit/interactive",
                                       statusCode: statusCode, body: body)

            let result = await service.deposit(request: Sep24DepositRequest(jwt: jwtToken, assetCode: "USD"))

            XCTAssertEqual(errorText(result), expectedText)
            try assertSent(to: depositMock, ["asset_code": "USD"])
        }
    }

    /// docs/sep/sep-24.md, "Error handling"
    func testReportUnknownTransaction() async throws {
        transactionMock = EndpointMock(host: host, path: "/sep24/transaction", statusCode: 404,
                                       body: "transaction not found")

        var txRequest = Sep24TransactionRequest(jwt: jwtToken)
        txRequest.id = "invalid-or-unknown-id"
        let txResult = await service.getTransaction(request: txRequest)

        guard case .failure(.notFound(let message)) = txResult else { return XCTFail("\(txResult)") }
        XCTAssertEqual(message, "transaction not found")
        try assertQueries(of: transactionMock, [["id": "invalid-or-unknown-id"]])
    }

    /// docs/sep/sep-24.md, "Fee information (deprecated)"
    func testGetFeeWithRequiredToken() async throws {
        infoMock = EndpointMock(host: host, path: "/sep24/info", body: infoJson)
        feeMock = EndpointMock(host: host, path: "/sep24/fee", body: #"{"fee": 0.013}"#)

        let infoResult = await service.info()
        guard case .success(let info) = infoResult else { return XCTFail("\(infoResult)") }
        let feeInfo = try XCTUnwrap(info.feeEndpointInfo)
        let feeRequest = Sep24FeeRequest(
            operation: "deposit",
            type: "bank_account",
            assetCode: "USD",
            amount: 1000.0,
            jwt: feeInfo.authenticationRequired ? jwtToken : nil
        )
        let feeResult = await service.fee(request: feeRequest)

        guard case .success(let feeResponse) = feeResult else { return XCTFail("\(feeResult)") }
        XCTAssertTrue(feeInfo.enabled)
        XCTAssertEqual(feeResponse.fee, 0.013)
        XCTAssertEqual(infoMock.requests.count, 1)
        try assertQueries(of: feeMock, [
            ["operation": "deposit", "type": "bank_account", "asset_code": "USD", "amount": "1000"],
        ])
    }

    /// docs/sep/sep-24.md, "Polling strategy"
    func testPollTransactionUntilItIsCompleted() async throws {
        let ongoing = transactionJson(#""kind": "deposit", "status": "pending_external""#)
        let completed = transactionJson(#""kind": "deposit", "status": "completed""#)
        transactionMock = EndpointMock(host: host, path: "/sep24/transaction") { [weak self] _, _ in
            self?.transactionMock.requests.count == 1 ? ongoing : completed
        }

        let completedTx = await pollTransaction(service: service, jwt: jwtToken, transactionId: transactionId)

        XCTAssertEqual(completedTx?.status, "completed")
        try assertQueries(of: transactionMock, [["id": transactionId], ["id": transactionId]])
    }

    // MARK: - Helpers

    /// The page's function without the wait between two requests.
    private func pollTransaction(
        service: InteractiveService,
        jwt: String,
        transactionId: String,
        terminalStatuses: Set<String> = ["completed", "refunded", "expired", "error"]
    ) async -> Sep24Transaction? {
        var request = Sep24TransactionRequest(jwt: jwt)
        request.id = transactionId

        var attempts = 0
        let maxAttempts = 60
        while attempts < maxAttempts {
            let result = await service.getTransaction(request: request)
            guard case .success(let response) = result else { break }
            if terminalStatuses.contains(response.transaction.status) {
                return response.transaction
            }
            attempts += 1
        }
        return nil
    }

    /// The page's payment of a withdrawal that waits for the transfer of the user.
    private func payWithdrawal(_ tx: Sep24Transaction, from sourceKeyPair: KeyPair) async throws {
        let sdk = StellarSDK.testNet()
        let accountResult = await sdk.accounts.getAccountDetails(accountId: sourceKeyPair.accountId)
        guard case .success(let accountResponse) = accountResult else { return XCTFail("\(accountResult)") }

        let issuerKeyPair = try KeyPair(accountId: issuerAccountId)
        let paymentOp = try PaymentOperation(
            sourceAccountId: nil,
            destinationAccountId: XCTUnwrap(tx.withdrawAnchorAccount),
            asset: Asset(type: AssetType.ASSET_TYPE_CREDIT_ALPHANUM4, code: "USD", issuer: issuerKeyPair)!,
            amount: XCTUnwrap(Decimal(string: XCTUnwrap(tx.amountIn)))
        )

        let withdrawMemo = try XCTUnwrap(tx.withdrawMemo)
        let memo: Memo
        switch tx.withdrawMemoType ?? "text" {
        case "id": memo = Memo.id(try XCTUnwrap(UInt64(withdrawMemo)))
        case "hash": memo = Memo.hash(try XCTUnwrap(Data(base64Encoded: withdrawMemo)))
        default: memo = Memo.text(withdrawMemo)
        }

        let transaction = try Transaction(
            sourceAccount: Account(
                accountId: accountResponse.accountId,
                sequenceNumber: accountResponse.sequenceNumber
            ),
            operations: [paymentOp],
            memo: memo,
            maxOperationFee: 100
        )
        try transaction.sign(keyPair: sourceKeyPair, network: Network.testnet)
        let submitResult = await sdk.transactions.submitTransaction(transaction: transaction)
        guard case .success = submitResult else { return XCTFail("\(submitResult)") }
    }

    /// The transaction the anchor returns for `request`, which has to arrive once and with `query`.
    private func transaction(_ request: Sep24TransactionRequest, query: [String: String],
                             file: StaticString = #filePath, line: UInt = #line) async throws -> Sep24Transaction {
        let result = await service.getTransaction(request: request)
        try assertQueries(of: transactionMock, [query], file: file, line: line)
        guard case .success(let response) = result else {
            throw StellarSDKError.invalidArgument(message: "\(result)")
        }
        return response.transaction
    }

    private func assertDeposit(_ request: Sep24DepositRequest, sends fields: [String: String],
                               file: StaticString = #filePath, line: UInt = #line) async throws {
        let result = await service.deposit(request: request)
        guard case .success = result else { return XCTFail("\(result)", file: file, line: line) }
        try assertSent(to: depositMock, fields, file: file, line: line)
    }

    private func assertWithdrawal(_ request: Sep24WithdrawRequest, sends fields: [String: String],
                                  file: StaticString = #filePath, line: UInt = #line) async throws {
        let result = await service.withdraw(request: request)
        guard case .success(let response) = result else { return XCTFail("\(result)", file: file, line: line) }
        XCTAssertEqual(response.url, "https://api.anchor.com/kyc?id=1", file: file, line: line)
        XCTAssertEqual(response.id, transactionId, file: file, line: line)
        try assertSent(to: withdrawMock, fields, file: file, line: line)
    }

    /// Checks that `mock` answered one authorized request with exactly these fields and files.
    private func assertSent(to mock: EndpointMock, _ fields: [String: String],
                            file: StaticString = #filePath, line: UInt = #line) throws {
        let request = try mock.singleRequest(file: file, line: line)
        XCTAssertEqual(try request.multipartFields(file: file, line: line), fields, file: file, line: line)
        XCTAssertEqual(request.authorization, "Bearer \(jwtToken)", file: file, line: line)
    }

    /// Checks that `mock` answered exactly these queries, each authorized.
    private func assertQueries(of mock: EndpointMock, _ queries: [[String: String]],
                               file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(try mock.requests.map { try $0.queryFields(file: file, line: line) }, queries,
                       file: file, line: line)
        XCTAssertEqual(mock.requests.map(\.authorization), queries.map { _ in "Bearer \(jwtToken)" },
                       file: file, line: line)
    }

    /// The text the page's `switch` prints for a failure.
    private func errorText(_ result: Sep24InteractiveResponseEnum) -> String {
        switch result {
        case .failure(.authenticationRequired):
            return "Authentication required"
        case .failure(.anchorError(let message)):
            return "Anchor error: \(message)"
        case .failure(.notFound(let message)):
            return "Not found: \(message ?? "unknown")"
        case .failure(.parsingResponseFailed):
            return "Parse error"
        case .failure(.horizonError(.staleHistory)):
            return "Network error"
        default:
            return "\(result)"
        }
    }

    // MARK: - Answers of the anchor

    private func interactiveMock(path: String) -> EndpointMock {
        EndpointMock(method: "POST", host: host, path: path, body: """
            {
                "type": "interactive_customer_info_needed",
                "url": "https://api.anchor.com/kyc?id=1",
                "id": "\(transactionId)"
            }
            """)
    }

    private func answerTransaction(_ fields: String) {
        transactionMock = EndpointMock(host: host, path: "/sep24/transaction", body: transactionJson(fields))
    }

    private func transactionJson(_ fields: String) -> String {
        #"{"transaction": {"id": "\#(transactionId)", "started_at": "2024-01-01T00:00:00Z", \#(fields)}}"#
    }

    private var infoJson: String {
        """
        {
            "deposit": {
                "USD": {
                    "enabled": true,
                    "min_amount": 0.1,
                    "max_amount": 1000,
                    "fee_fixed": 5,
                    "fee_percent": 1,
                    "fee_minimum": 2
                }
            },
            "withdraw": {"USD": {"enabled": true}, "ETH": {"enabled": false}},
            "fee": {"enabled": true, "authentication_required": true},
            "features": {"account_creation": true, "claimable_balances": false}
        }
        """
    }

    private var historyJson: String {
        """
        {
            "transactions": [
                {
                    "id": "tx-1",
                    "kind": "deposit",
                    "status": "pending_external",
                    "started_at": "2024-01-02T00:00:00Z",
                    "amount_in": "18.34"
                },
                {
                    "id": "tx-2",
                    "kind": "deposit",
                    "status": "incomplete",
                    "started_at": "2024-01-01T00:00:00Z"
                }
            ]
        }
        """
    }
}
