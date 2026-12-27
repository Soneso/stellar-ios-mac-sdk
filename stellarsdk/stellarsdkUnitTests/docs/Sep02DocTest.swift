//
//  Sep02DocTest.swift
//  stellarsdkUnitTests
//
//  Runs the examples of docs/sep/sep-02.md against mocked endpoints.
//

import XCTest
import stellarsdk

class Sep02DocTest: XCTestCase {

    private let domain = "example.com"
    private let federationHost = "federation.example.com"
    private let federationServer = "https://federation.example.com/federation/"
    private let bobAccountId = "GBVPKXWMAB3FIUJB6T7LF66DABKKA2ZHRHDOQZ25GBAEFZVHTBPJNOJI"

    private var tomlMock: EndpointMock!
    private var federationMock: EndpointMock!
    private var accountMock: EndpointMock!
    private var submitMock: EndpointMock!

    override func setUp() {
        URLProtocol.registerClass(ServerMock.self)
    }

    override func tearDown() {
        ServerMock.removeAll()
    }

    /// docs/sep/sep-02.md, "Quick example" and "Resolving Stellar addresses"
    func testResolveStellarAddress() async throws {
        mockStellarToml()
        mockFederationServer(memoType: "text", memo: "hello memo text")

        let result = await Federation.resolve(stellarAddress: "bob*example.com")

        guard case .success(let response) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(response.accountId, bobAccountId)
        XCTAssertEqual(response.memo, "hello memo text")
        XCTAssertEqual(response.memoType, "text")
        XCTAssertEqual(response.stellarAddress, "bob*example.com")
        XCTAssertEqual(tomlMock.requests.count, 1)
        XCTAssertEqual(try federationMock.singleRequest().queryFields(), ["q": "bob*example.com", "type": "name"])
    }

    /// docs/sep/sep-02.md, "Reverse lookup (account ID to address)"
    func testLookUpAddressOfAccount() async throws {
        mockFederationServer()

        let federation = Federation(federationAddress: federationServer)
        let result = await federation.resolve(account_id: bobAccountId)

        guard case .success(let response) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(response.stellarAddress, "bob*example.com")
        XCTAssertEqual(try federationMock.singleRequest().queryFields(), ["q": bobAccountId, "type": "id"])
    }

    /// docs/sep/sep-02.md, "Transaction lookup"
    func testLookUpSenderOfTransaction() async throws {
        mockFederationServer()
        let txId = "c1b368c00e9852351361e07cc58c54277e7a6366580044ab152b8db9cd8ec52a"

        let federation = Federation(federationAddress: federationServer)
        let result = await federation.resolve(transaction_id: txId)

        guard case .success(let response) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(response.stellarAddress, "bob*example.com")
        XCTAssertEqual(try federationMock.singleRequest().queryFields(), ["q": txId, "type": "txid"])
    }

    /// docs/sep/sep-02.md, "Forward federation"
    func testForwardToBankAccount() async throws {
        mockFederationServer(memoType: "id", memo: "12345678")
        var params = Dictionary<String, String>()
        params["forward_type"] = "bank_account"
        params["swift"] = "BOPBPHMM"
        params["acct"] = "2382376"

        let federation = Federation(federationAddress: federationServer)
        let result = await federation.resolve(forwardParams: params)

        guard case .success(let response) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(response.accountId, bobAccountId)
        XCTAssertEqual(response.memoType, "id")
        XCTAssertEqual(response.memo, "12345678")
        XCTAssertEqual(try federationMock.singleRequest().queryFields(), [
            "type": "forward", "forward_type": "bank_account", "swift": "BOPBPHMM", "acct": "2382376",
        ])
    }

    /// docs/sep/sep-02.md, "Building a payment with federation"
    func testPayToStellarAddress() async throws {
        let sdk = StellarSDK.testNet()
        let senderKeyPair = try KeyPair.generateRandomKeyPair()
        let hash = Data(repeating: 0xAB, count: 32)
        let federationMemos: [(type: String, value: String, memo: Memo)] = [
            ("text", "invoice 7", .text("invoice 7")),
            ("id", "12345678", .id(12_345_678)),
            ("hash", hash.base64EncodedString(), .hash(hash)),
        ]
        mockStellarToml()
        accountMock = .horizonAccount(senderKeyPair.accountId, sequenceNumber: 41)

        for federationMemo in federationMemos {
            mockFederationServer(memoType: federationMemo.type, memo: federationMemo.value)
            submitMock = .horizonSubmission()

            let fedResult = await Federation.resolve(stellarAddress: "bob*example.com")
            guard case .success(let fedResponse) = fedResult else { return XCTFail("\(fedResult)") }
            let accResult = await sdk.accounts.getAccountDetails(accountId: senderKeyPair.accountId)
            guard case .success(let accountResponse) = accResult else { return XCTFail("\(accResult)") }

            let paymentOp = try PaymentOperation(
                sourceAccountId: nil,
                destinationAccountId: try XCTUnwrap(fedResponse.accountId),
                asset: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
                amount: 10
            )
            let sourceAccount = try Account(
                accountId: accountResponse.accountId,
                sequenceNumber: accountResponse.sequenceNumber
            )
            var memo: Memo = Memo.none
            if let memoType = fedResponse.memoType, let memoValue = fedResponse.memo {
                switch memoType {
                case "text":
                    memo = Memo.text(memoValue)
                case "id":
                    if let memoId = UInt64(memoValue) {
                        memo = Memo.id(memoId)
                    }
                case "hash":
                    if let memoData = Data(base64Encoded: memoValue) {
                        memo = Memo.hash(memoData)
                    }
                default:
                    break
                }
            }
            let transaction = try Transaction(
                sourceAccount: sourceAccount,
                operations: [paymentOp],
                memo: memo,
                maxOperationFee: 100
            )
            try transaction.sign(keyPair: senderKeyPair, network: Network.testnet)
            let submitResult = await sdk.transactions.submitTransaction(transaction: transaction)

            guard case .success = submitResult else { return XCTFail("\(submitResult)") }
            XCTAssertEqual(try federationMock.singleRequest().queryFields(), ["type": "name", "q": "bob*example.com"])
            let submitted = try submitMock.submittedTransaction(signedBy: [senderKeyPair])
            XCTAssertEqual(submitted.sourceAccount.keyPair.accountId, senderKeyPair.accountId)
            XCTAssertEqual(submitted.transactionXDR.seqNum, 42)
            XCTAssertEqual(submitted.fee, 100)
            XCTAssertEqual(submitted.memo, federationMemo.memo)
            XCTAssertEqual(submitted.operations.count, 1)
            let payment = try XCTUnwrap(submitted.operations.first as? PaymentOperation)
            XCTAssertEqual(payment.destinationAccountId, bobAccountId)
            XCTAssertEqual(payment.asset.toCanonicalForm(), "native")
            XCTAssertEqual(payment.amount, 10)
        }
        XCTAssertEqual(tomlMock.requests.count, federationMemos.count)
        XCTAssertEqual(accountMock.requests.count, federationMemos.count)
    }

    /// docs/sep/sep-02.md, "Error handling"
    func testHandleErrors() async {
        tomlMock = EndpointMock(host: domain, path: "/.well-known/stellar.toml", body: "VERSION=\"2.0.0\"")
        federationMock = EndpointMock(host: federationHost, path: "/federation/", statusCode: 404, body: "")

        let invalidResult = await Federation.resolve(stellarAddress: "invalid-no-asterisk")
        guard case .failure(.invalidAddress) = invalidResult else { return XCTFail("\(invalidResult)") }
        XCTAssertEqual(tomlMock.requests.count, 0)

        let noFedResult = await Federation.resolve(stellarAddress: "user*example.com")
        guard case .failure(.noFederationSet) = noFedResult else { return XCTFail("\(noFedResult)") }
        XCTAssertEqual(tomlMock.requests.count, 1)
        XCTAssertEqual(federationMock.requests.count, 0)

        mockStellarToml()
        let notFoundResult = await Federation.resolve(stellarAddress: "nonexistent*example.com")
        guard case .failure(.horizonError(.notFound)) = notFoundResult else { return XCTFail("\(notFoundResult)") }
        XCTAssertEqual(federationMock.requests.count, 1)
    }

    /// docs/sep/sep-02.md, "Finding the federation server"
    func testFindFederationServer() async {
        mockStellarToml()

        let domainResult = await Federation.forDomain(domain: domain)

        guard case .success(let federation) = domainResult else { return XCTFail("\(domainResult)") }
        XCTAssertEqual(federation.federationAddress, federationServer)
        XCTAssertEqual(tomlMock.requests.count, 1)
    }

    // MARK: - Helpers

    private func mockStellarToml() {
        tomlMock = EndpointMock(host: domain, path: "/.well-known/stellar.toml",
                                body: "FEDERATION_SERVER=\"\(federationServer)\"")
    }

    /// Answers every query with the record of bob, with a memo when one is given.
    private func mockFederationServer(memoType: String? = nil, memo: String = "") {
        let memoFields = memoType.map { #", "memo_type": "\#($0)", "memo": "\#(memo)""# } ?? ""
        federationMock = EndpointMock(host: federationHost, path: "/federation/", body: """
        {"stellar_address": "bob*example.com", "account_id": "\(bobAccountId)"\(memoFields)}
        """)
    }
}
