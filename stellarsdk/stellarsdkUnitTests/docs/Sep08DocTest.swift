//
//  Sep08DocTest.swift
//  stellarsdkUnitTests
//
//  Runs the examples of docs/sep/sep-08.md against mocked endpoints.
//

import XCTest
import stellarsdk

class Sep08DocTest: XCTestCase {

    private let host = "regulated-asset-issuer.com"
    private let domain = "https://regulated-asset-issuer.com"
    private let approvalServer = "https://regulated-asset-issuer.com/tx-approve"
    private let actionUrl = "https://regulated-asset-issuer.com/action"
    private let recipientId = "GCZHXL5HXQX5ABDM26LHYRCQZ5OJFHLOPLZX47WEBP3V2PF5AVFK2A5D"
    /// Stands for a signed transaction where the example only passes it on.
    private let txXdr = "AAAAAgAAAAA="

    private var issuerKeyPair: KeyPair!
    private var senderKeyPair: KeyPair!
    private var tomlMock: EndpointMock!
    private var issuerAccountMock: EndpointMock!
    private var senderAccountMock: EndpointMock!
    private var recipientAccountMock: EndpointMock!
    private var approvalMock: EndpointMock!
    private var actionMock: EndpointMock!
    private var submitMock: EndpointMock!

    override func setUpWithError() throws {
        URLProtocol.registerClass(ServerMock.self)
        issuerKeyPair = try KeyPair.generateRandomKeyPair()
        senderKeyPair = try KeyPair.generateRandomKeyPair()
        tomlMock = EndpointMock(host: host, path: "/.well-known/stellar.toml", body: stellarToml)
    }

    override func tearDown() {
        ServerMock.removeAll()
    }

    /// docs/sep/sep-08.md, "From domain", "With custom Horizon URL", "Service properties" and
    /// "Discovering regulated assets"
    func testCreateServiceFromDomain() async throws {
        let service = try await serviceForDomain()
        let customResult = await RegulatedAssetsService.forDomain(
            domain: domain,
            horizonUrl: "https://custom-horizon.example.com",
            network: Network.testnet
        )

        XCTAssertEqual(service.regulatedAssets.map(\.assetCode), ["GOAT"])
        XCTAssertEqual(service.regulatedAssets.map(\.issuerId), [issuerKeyPair.accountId])
        XCTAssertEqual(service.regulatedAssets.map(\.approvalServer), [approvalServer])
        XCTAssertEqual(service.regulatedAssets.map(\.approvalCriteria), ["Goats only"])
        XCTAssertEqual(service.tomlData.currenciesDocumentation.map(\.code), ["GOAT", "FREE"])
        XCTAssertEqual(service.sdk.horizonURL, "https://horizon-testnet.stellar.org")
        XCTAssertEqual(service.network.passphrase, Network.testnet.passphrase)
        guard case .success(let customService) = customResult else { return XCTFail("\(customResult)") }
        XCTAssertEqual(customService.sdk.horizonURL, "https://custom-horizon.example.com")
        XCTAssertEqual(tomlMock.requests.count, 2)
    }

    /// docs/sep/sep-08.md, "From StellarToml data"
    func testCreateServiceFromStellarTomlData() throws {
        let toml = try StellarToml(fromString: stellarToml)
        let service = try RegulatedAssetsService(tomlData: toml)

        XCTAssertEqual(service.regulatedAssets.map(\.assetCode), ["GOAT"])
        XCTAssertEqual(service.network.passphrase, Network.testnet.passphrase)
        XCTAssertEqual(tomlMock.requests.count, 0)
    }

    /// docs/sep/sep-08.md, "Checking authorization requirements"
    func testCheckAuthorizationFlagsOfIssuer() async throws {
        let service = try await serviceForDomain()
        let asset = try XCTUnwrap(service.regulatedAssets.first)

        for flagsAreSet in [true, false] {
            issuerAccountMock = .horizonAccount(issuerKeyPair.accountId, controlsAuthorization: flagsAreSet)
            let authResult = await service.authorizationRequired(asset: asset)
            guard case .success(let required) = authResult else { return XCTFail("\(authResult)") }
            XCTAssertEqual(required, flagsAreSet)
            XCTAssertEqual(issuerAccountMock.requests.count, 1)
        }
    }

    /// docs/sep/sep-08.md, "Quick example" and "Building a transaction for approval"
    func testSubmitPaymentForApproval() async throws {
        senderAccountMock = .horizonAccount(senderKeyPair.accountId, sequenceNumber: 41)
        mockApprovalServer(answer: #"{"status": "success", "tx": "\#(txXdr)"}"#)

        let sdk = StellarSDK.testNet()
        let service = try await serviceForDomain()
        let regulatedAsset = try XCTUnwrap(service.regulatedAssets.first)
        let transaction = try await signedPayment(of: regulatedAsset, sdk: sdk, network: Network.testnet)
        let response = await service.postTransaction(
            txB64Xdr: try transaction.encodedEnvelope(),
            apporvalServer: regulatedAsset.approvalServer
        )

        guard case .success(let successResponse) = response else { return XCTFail("\(response)") }
        XCTAssertEqual(successResponse.tx, txXdr)
        let request = try approvalMock.singleRequest().jsonFields()
        XCTAssertEqual(request.allKeys as? [String], ["tx"])
        let posted = try decodeTransaction(try XCTUnwrap(request["tx"] as? String), signedBy: [senderKeyPair])
        assertIsPayment(posted)
    }

    /// docs/sep/sep-08.md, "Handling approval responses"
    func testHandleApprovalResponses() async throws {
        let service = try await serviceForDomain()

        let approved = try await postResult(
            service, answer: #"{"status": "success", "tx": "\#(txXdr)", "message": "Welcome"}"#)
        guard case .success(let successResponse) = approved else { return XCTFail("\(approved)") }
        XCTAssertEqual(successResponse.tx, txXdr)
        XCTAssertEqual(successResponse.message, "Welcome")

        let revised = try await postResult(
            service, answer: #"{"status": "revised", "tx": "\#(txXdr)", "message": "Added operations"}"#)
        guard case .revised(let revisedResponse) = revised else { return XCTFail("\(revised)") }
        XCTAssertEqual(revisedResponse.tx, txXdr)
        XCTAssertEqual(revisedResponse.message, "Added operations")

        let pending = try await postResult(
            service, answer: #"{"status": "pending", "timeout": 5000, "message": "In review"}"#)
        guard case .pending(let pendingResponse) = pending else { return XCTFail("\(pending)") }
        XCTAssertEqual(pendingResponse.timeout, 5000)
        XCTAssertEqual(pendingResponse.message, "In review")

        let actionRequired = try await postResult(service, answer: actionRequiredJson)
        guard case .actionRequired(let actionResponse) = actionRequired else { return XCTFail("\(actionRequired)") }
        XCTAssertEqual(actionResponse.message, "Contact data needed")
        XCTAssertEqual(actionResponse.actionUrl, actionUrl)

        let rejected = try await postResult(
            service, statusCode: 400, answer: #"{"status": "rejected", "error": "Limit exceeded"}"#)
        guard case .rejected(let rejectedResponse) = rejected else { return XCTFail("\(rejected)") }
        XCTAssertEqual(rejectedResponse.error, "Limit exceeded")
    }

    /// docs/sep/sep-08.md, "Handling action required"
    func testCompleteRequiredAction() async throws {
        actionMock = EndpointMock(method: "POST", host: host, path: "/action",
                                  body: #"{"result": "no_further_action_required"}"#)

        let service = try await serviceForDomain()
        let response = try await postResult(service, answer: actionRequiredJson)
        guard case .actionRequired(let actionResponse) = response else { return XCTFail("\(response)") }
        XCTAssertEqual(actionResponse.actionFields, ["email_address", "mobile_number"])
        XCTAssertEqual(actionResponse.actionMethod, "POST")

        let actionFields = ["email_address": "user@example.com", "mobile_number": "+1234567890"]
        let actionResult = await service.postAction(url: actionResponse.actionUrl, actionFields: actionFields)
        guard case .done = actionResult else { return XCTFail("\(actionResult)") }
        XCTAssertEqual(try actionMock.singleRequest().jsonFields(), actionFields as NSDictionary)

        actionMock = EndpointMock(method: "POST", host: host, path: "/action", body: """
        {"result": "follow_next_url", "next_url": "\(actionUrl)/id", "message": "Upload your ID"}
        """)
        let unfinishedResult = await service.postAction(url: actionResponse.actionUrl, actionFields: actionFields)
        guard case .nextUrl(let nextUrlResponse) = unfinishedResult else { return XCTFail("\(unfinishedResult)") }
        XCTAssertEqual(nextUrlResponse.nextUrl, "\(actionUrl)/id")
        XCTAssertEqual(nextUrlResponse.message, "Upload your ID")
        XCTAssertEqual(try actionMock.singleRequest().jsonFields(), actionFields as NSDictionary)
    }

    /// docs/sep/sep-08.md, "Complete workflow example"
    func testTransferWithApproval() async throws {
        issuerAccountMock = .horizonAccount(issuerKeyPair.accountId, controlsAuthorization: true)
        senderAccountMock = .horizonAccount(senderKeyPair.accountId, sequenceNumber: 41)
        recipientAccountMock = .horizonAccount(recipientId)
        let service = try await serviceForDomain()
        let sdk = service.sdk
        let regulatedAsset = try XCTUnwrap(service.regulatedAssets.first)

        for status in ["success", "revised"] {
            mockIssuerSignature(status: status)
            submitMock = .horizonSubmission()

            let authResult = await service.authorizationRequired(asset: regulatedAsset)
            guard case .success(true) = authResult else { return XCTFail("\(authResult)") }
            let transaction = try await signedPayment(of: regulatedAsset, sdk: sdk, network: service.network)
            let response = await service.postTransaction(
                txB64Xdr: try transaction.encodedEnvelope(),
                apporvalServer: regulatedAsset.approvalServer
            )
            let approvedTx: String
            switch response {
            case .success(let successResponse):
                XCTAssertEqual(status, "success")
                approvedTx = successResponse.tx
            case .revised(let revisedResponse):
                XCTAssertEqual(status, "revised")
                approvedTx = revisedResponse.tx
            default:
                return XCTFail("\(response)")
            }
            let approvedTransaction = try Transaction(envelopeXdr: approvedTx)
            let submitResult = await sdk.transactions.submitTransaction(transaction: approvedTransaction)

            guard case .success(let details) = submitResult else { return XCTFail("\(submitResult)") }
            XCTAssertEqual(details.transactionHash, "abc123")
            XCTAssertEqual(approvalMock.requests.count, 1)
            assertIsPayment(try submitMock.submittedTransaction(signedBy: [senderKeyPair, issuerKeyPair]))
        }
        for accountMock in [issuerAccountMock, senderAccountMock, recipientAccountMock] {
            XCTAssertEqual(accountMock?.requests.count, 2)
        }
    }

    /// docs/sep/sep-08.md, "Error handling"
    func testHandleErrors() async throws {
        let service = try await serviceForDomain()

        let unknown = try await postResult(service, answer: #"{"status": "unknown"}"#)
        guard case .failure(.parsingResponseFailed) = unknown else { return XCTFail("\(unknown)") }

        let unreachable = try await postResult(service, statusCode: 502, answer: "Bad gateway")
        guard case .failure(.requestFailed(let message, _)) = unreachable else { return XCTFail("\(unreachable)") }
        XCTAssertEqual(message, "The server answered with HTTP status 502: Bad gateway")

        tomlMock = EndpointMock(host: host, path: "/.well-known/stellar.toml", statusCode: 404, body: "")
        let malformedDomain = await RegulatedAssetsService.forDomain(domain: "\(domain):port", network: Network.testnet)
        guard case .failure(.invalidDomain) = malformedDomain else { return XCTFail("\(malformedDomain)") }
        XCTAssertEqual(tomlMock.requests.count, 0)
        let withoutToml = await RegulatedAssetsService.forDomain(domain: domain, network: Network.testnet)
        guard case .failure(.invalidToml) = withoutToml else { return XCTFail("\(withoutToml)") }
        XCTAssertEqual(tomlMock.requests.count, 1)
    }

    // MARK: - Helpers

    private func serviceForDomain() async throws -> RegulatedAssetsService {
        let result = await RegulatedAssetsService.forDomain(domain: domain, network: Network.testnet)
        XCTAssertEqual(tomlMock.requests.count, 1)
        switch result {
        case .success(let service): return service
        case .failure(let error): throw error
        }
    }

    /// The payment of 100 units of `asset` that the examples build from the sender account on Horizon.
    private func signedPayment(of asset: RegulatedAsset, sdk: StellarSDK,
                               network: Network) async throws -> Transaction {
        let accountResult = await sdk.accounts.getAccountDetails(accountId: senderKeyPair.accountId)
        guard case .success(let senderAccount) = accountResult else {
            throw StellarSDKError.invalidArgument(message: "Could not load the sender account: \(accountResult)")
        }
        let paymentOp = try PaymentOperation(
            sourceAccountId: nil,
            destinationAccountId: recipientId,
            asset: asset,
            amount: Decimal(100)
        )
        let transaction = try Transaction(
            sourceAccount: senderAccount,
            operations: [paymentOp],
            memo: Memo.none,
            maxOperationFee: 100
        )
        try transaction.sign(keyPair: senderKeyPair, network: network)
        return transaction
    }

    private func assertIsPayment(_ transaction: Transaction, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(transaction.sourceAccount.keyPair.accountId, senderKeyPair.accountId, file: file, line: line)
        XCTAssertEqual(transaction.transactionXDR.seqNum, 42, file: file, line: line)
        XCTAssertEqual(transaction.operations.count, 1, file: file, line: line)
        let payment = transaction.operations.first as? PaymentOperation
        XCTAssertEqual(payment?.destinationAccountId, recipientId, file: file, line: line)
        XCTAssertEqual(payment?.asset.toCanonicalForm(), "GOAT:\(issuerKeyPair.accountId)", file: file, line: line)
        XCTAssertEqual(payment?.amount, 100, file: file, line: line)
    }

    private func mockApprovalServer(statusCode: Int = 200, answer: String) {
        approvalMock = EndpointMock(method: "POST", host: host, path: "/tx-approve", statusCode: statusCode,
                                    body: answer)
    }

    /// The result of posting `txXdr` to an approval server that returns `answer`.
    private func postResult(_ service: RegulatedAssetsService, statusCode: Int = 200, answer: String,
                            file: StaticString = #filePath,
                            line: UInt = #line) async throws -> PostSep08TransactionEnum {
        mockApprovalServer(statusCode: statusCode, answer: answer)
        let result = await service.postTransaction(txB64Xdr: txXdr, apporvalServer: approvalServer)
        XCTAssertEqual(try approvalMock.singleRequest(file: file, line: line).jsonFields(), ["tx": txXdr],
                       file: file, line: line)
        return result
    }

    /// Answers with the posted transaction and the signature of the issuer.
    private func mockIssuerSignature(status: String) {
        approvalMock = EndpointMock(method: "POST", host: host, path: "/tx-approve") { [issuerKeyPair] mock, request in
            guard let envelope = try? request.jsonFields()["tx"] as? String,
                  let transaction = try? Transaction(envelopeXdr: envelope), let issuerKeyPair,
                  (try? transaction.sign(keyPair: issuerKeyPair, network: .testnet)) != nil,
                  let signedEnvelope = try? transaction.encodedEnvelope() else {
                mock.statusCode = 400
                return "The request has no transaction"
            }
            return #"{"status": "\#(status)", "tx": "\#(signedEnvelope)", "message": "Signed"}"#
        }
    }

    // MARK: - Issuer answers

    private lazy var stellarToml = """
    NETWORK_PASSPHRASE="Test SDF Network ; September 2015"

    [[CURRENCIES]]
    code="GOAT"
    issuer="\(issuerKeyPair.accountId)"
    regulated=true
    approval_server="\(approvalServer)"
    approval_criteria="Goats only"

    [[CURRENCIES]]
    code="FREE"
    issuer="\(issuerKeyPair.accountId)"
    """

    private lazy var actionRequiredJson = """
    {
        "status": "action_required",
        "message": "Contact data needed",
        "action_url": "\(actionUrl)",
        "action_method": "POST",
        "action_fields": ["email_address", "mobile_number"]
    }
    """
}
