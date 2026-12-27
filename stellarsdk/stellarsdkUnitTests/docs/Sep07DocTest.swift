//
//  Sep07DocTest.swift
//  stellarsdkUnitTests
//
//  Runs the examples of docs/sep/sep-07.md against mocked endpoints.
//

import XCTest
import stellarsdk

class Sep07DocTest: XCTestCase {

    private let destination = "GDGUF4SCNINRDCRUIVOMDYGIMXOWVP3ZLMTL2OGQIWMFDDSECZSFQMQV"
    private let usdcIssuer = "GA5ZSEJYB37JRC5AVCIA5MOP4RHTM335X2KGX3IHOJAPP5RE34K4KZVN"
    private let uriScheme = URIScheme()

    private var signerKeyPair: KeyPair!
    private var tomlMock: EndpointMock!
    private var accountMock: EndpointMock!
    private var submitMock: EndpointMock!

    override func setUpWithError() throws {
        URLProtocol.registerClass(ServerMock.self)
        signerKeyPair = try KeyPair.generateRandomKeyPair()
    }

    override func tearDown() {
        ServerMock.removeAll()
    }

    /// docs/sep/sep-07.md, "Quick example", "Payment request (pay operation)", "Payment with asset and memo",
    /// "Payment with hash or return memo", "Donation request (no amount)" and "QR codes"
    func testCreatePaymentUris() {
        let payUri = "web+stellar:pay?destination=\(destination)"

        XCTAssertEqual(
            uriScheme.getPayOperationURI(destination: destination, amount: Decimal(100), assetCode: "USDC",
                                         assetIssuer: usdcIssuer),
            "\(payUri)&amount=100&asset_code=USDC&asset_issuer=\(usdcIssuer)"
        )
        XCTAssertEqual(
            uriScheme.getPayOperationURI(destination: destination, amount: Decimal(50.5)),
            "\(payUri)&amount=50.5"
        )
        XCTAssertEqual(
            uriScheme.getPayOperationURI(destination: destination, amount: Decimal(100), assetCode: "USDC",
                                         assetIssuer: usdcIssuer, memo: "order-12345", memoType: MemoTypeAsString.TEXT),
            "\(payUri)&amount=100&asset_code=USDC&asset_issuer=\(usdcIssuer)&memo=order-12345&memo_type=MEMO_TEXT"
        )
        XCTAssertEqual(
            uriScheme.getPayOperationURI(destination: destination, amount: Decimal(100),
                                         memo: "a-unique-identifier-of-32-bytes!", memoType: MemoTypeAsString.HASH),
            "\(payUri)&amount=100&memo=YS11bmlxdWUtaWRlbnRpZmllci1vZi0zMi1ieXRlcyE%3D&memo_type=MEMO_HASH"
        )
        XCTAssertEqual(
            uriScheme.getPayOperationURI(destination: destination, message: "Support our open source project!"),
            "\(payUri)&msg=Support%20our%20open%20source%20project!"
        )
        XCTAssertEqual(
            uriScheme.getPayOperationURI(destination: destination, amount: Decimal(25), memo: "coffee",
                                         memoType: MemoTypeAsString.TEXT),
            "\(payUri)&amount=25&memo=coffee&memo_type=MEMO_TEXT"
        )
    }

    /// docs/sep/sep-07.md, "Transaction signing (tx operation)"
    func testCreateUriOfTransaction() async throws {
        let accountId = signerKeyPair.accountId
        accountMock = .horizonAccount(accountId, sequenceNumber: 41)

        let accountResult = await StellarSDK.testNet().accounts.getAccountDetails(accountId: accountId)
        guard case .success(let accountDetails) = accountResult else { return XCTFail("\(accountResult)") }
        let setOp = try SetOptionsOperation(sourceAccountId: accountId, homeDomain: "www.example.com")
        let transaction = TransactionXDR(
            sourceAccount: signerKeyPair.publicKey,
            seqNum: accountDetails.sequenceNumber + 1,
            cond: PreconditionsXDR.none,
            memo: .none,
            operations: [try setOp.toXDR()]
        )
        let uri = uriScheme.getSignTransactionURI(transactionXDR: transaction)

        let prefix = "web+stellar:tx?xdr="
        XCTAssertTrue(uri.hasPrefix(prefix))
        let envelope = try XCTUnwrap(uri.dropFirst(prefix.count).removingPercentEncoding)
        let carried = try decodeTransaction(envelope, signedBy: [])
        XCTAssertEqual(carried.sourceAccount.keyPair.accountId, accountId)
        XCTAssertEqual(carried.transactionXDR.seqNum, 42)
        XCTAssertEqual(carried.operations.count, 1)
        XCTAssertEqual((carried.operations.first as? SetOptionsOperation)?.homeDomain, "www.example.com")
    }

    /// docs/sep/sep-07.md, "Transaction URI with all options", "Field replacement with Txrep (replace parameter)",
    /// "Transaction chaining (chain parameter)" and "Multisig coordination"
    func testCreateTransactionUrisWithOptions() throws {
        let transaction = try homeDomainTransaction()
        let transactionUri = try unsignedUri(of: transaction)

        XCTAssertEqual(
            uriScheme.getSignTransactionURI(
                transactionXDR: transaction,
                replace: nil,
                callBack: "url:https://example.com/callback",
                publicKey: destination,
                chain: nil,
                message: "Please sign to update your account settings",
                networkPassphrase: Network.testnet.passphrase,
                originDomain: "example.com"
            ),
            transactionUri + "&callback=url%3Ahttps%3A%2F%2Fexample.com%2Fcallback&pubkey=\(destination)"
                + "&msg=Please%20sign%20to%20update%20your%20account%20settings"
                + "&network_passphrase=Test%20SDF%20Network%20%3B%20September%202015&origin_domain=example.com"
        )
        XCTAssertEqual(
            uriScheme.getSignTransactionURI(transactionXDR: transaction,
                                            replace: "sourceAccount:X,operations[0].destination:Y"),
            transactionUri + "&replace=sourceAccount%3AX%2Coperations%5B0%5D.destination%3AY"
        )
        XCTAssertEqual(
            uriScheme.getSignTransactionURI(
                transactionXDR: transaction,
                callBack: "url:https://multisig-coordinator.com/collect",
                chain: "web+stellar:tx?xdr=AAAA&origin_domain=original.com&signature=abc%3D",
                originDomain: "multisig-coordinator.com"
            ),
            transactionUri + "&callback=url%3Ahttps%3A%2F%2Fmultisig-coordinator.com%2Fcollect"
                + "&chain=web%2Bstellar%3Atx%3Fxdr%3DAAAA%26origin_domain%3Doriginal.com%26signature%3Dabc%253D"
                + "&origin_domain=multisig-coordinator.com"
        )
        XCTAssertEqual(
            uriScheme.getSignTransactionURI(
                transactionXDR: transaction,
                callBack: "url:https://multisig-service.example.com/collect",
                message: "Sign to approve the 2-of-3 multisig transaction",
                originDomain: "multisig-service.example.com"
            ),
            transactionUri + "&callback=url%3Ahttps%3A%2F%2Fmultisig-service.example.com%2Fcollect"
                + "&msg=Sign%20to%20approve%20the%202-of-3%20multisig%20transaction"
                + "&origin_domain=multisig-service.example.com"
        )
    }

    /// docs/sep/sep-07.md, "Signing URIs for origin verification", "Signature verification with known public key",
    /// "Full validation including signature (network request)" and "Error handling"
    func testSignUriAndValidateIt() async throws {
        let validator = URISchemeValidator()
        let uri = uriScheme.getSignTransactionURI(transactionXDR: try homeDomainTransaction(),
                                                  originDomain: "example.com")
        tomlMock = EndpointMock(host: "example.com", path: "/.well-known/stellar.toml",
                                body: "URI_REQUEST_SIGNING_KEY=\"\(signerKeyPair.accountId)\"")

        let signResult = validator.signURI(url: uri, signerKeyPair: signerKeyPair)
        guard case .success(let signedUri) = signResult else { return XCTFail("\(signResult)") }
        let validationResult = await validator.checkURISchemeIsValid(url: signedUri)
        guard case .success = validationResult else { return XCTFail("\(validationResult)") }

        let signaturePrefix = uri + "&signature="
        XCTAssertTrue(signedUri.hasPrefix(signaturePrefix))
        let encodedSignature = try XCTUnwrap(signedUri.dropFirst(signaturePrefix.count).removingPercentEncoding)
        let signature = try XCTUnwrap(Data(base64Encoded: encodedSignature))
        // The payload that SEP-7 defines: 35 zero bytes, the byte 4, a fixed prefix and the URI.
        let payload = Data(repeating: 0, count: 35) + Data([4]) + Data("stellar.sep.7 - URI Scheme\(uri)".utf8)
        XCTAssertTrue(try signerKeyPair.verify(signature: [UInt8](signature), message: [UInt8](payload)))
        XCTAssertEqual(uriScheme.getValue(forParam: .origin_domain, fromURL: signedUri), "example.com")
        XCTAssertEqual(tomlMock.requests.count, 1)
    }

    /// docs/sep/sep-07.md, "Signing and submitting transactions"
    func testSignAndSubmitTransaction() async throws {
        let transaction = try homeDomainTransaction()
        submitMock = .horizonSubmission()

        let result = await uriScheme.signAndSubmitTransaction(
            forURL: try unsignedUri(of: transaction),
            signerKeyPair: signerKeyPair,
            network: Network.testnet
        )

        guard case .success = result else { return XCTFail("\(result)") }
        let submitted = try submitMock.submittedTransaction(signedBy: [signerKeyPair])
        let unsigned = try Transaction(envelopeXdr: transaction.encodedEnvelope())
        XCTAssertEqual(try submitted.getTransactionHash(network: .testnet),
                       try unsigned.getTransactionHash(network: .testnet))
    }

    /// docs/sep/sep-07.md, "Signing and submitting transactions" and "Error handling"
    func testHandleSubmissionErrors() async throws {
        accountMock = .horizonAccount(destination, requiresMemo: true)
        submitMock = EndpointMock(method: "POST", host: "horizon-testnet.stellar.org", path: "/transactions",
                                  statusCode: 400, body: "")
        let payment = try PaymentOperation(sourceAccountId: nil, destinationAccountId: destination,
                                           asset: XCTUnwrap(Asset(type: AssetType.ASSET_TYPE_NATIVE)), amount: 10)

        let withoutMemo = await uriScheme.signAndSubmitTransaction(
            forURL: try unsignedUri(of: transaction(with: payment)),
            signerKeyPair: signerKeyPair,
            network: Network.testnet
        )
        guard case .destinationRequiresMemo(destination) = withoutMemo else { return XCTFail("\(withoutMemo)") }
        XCTAssertEqual(submitMock.requests.count, 0)

        let rejected = await uriScheme.signAndSubmitTransaction(
            forURL: try unsignedUri(of: homeDomainTransaction()),
            signerKeyPair: signerKeyPair,
            network: Network.testnet
        )
        guard case .failure(.badRequest) = rejected else { return XCTFail("\(rejected)") }
        XCTAssertEqual(submitMock.requests.count, 1)
    }

    /// docs/sep/sep-07.md, "Extracting URI parameters"
    func testExtractParameters() {
        let uri = "web+stellar:pay?destination=\(destination)&amount=100&msg=Payment%20for%20order"

        XCTAssertEqual(uriScheme.getValue(forParam: .msg, fromURL: uri), "Payment%20for%20order")
        let missingParameters: [SignTransactionParams] = [
            .pubkey, .xdr, .callback, .origin_domain, .signature, .network_passphrase, .replace, .chain,
        ]
        for parameter in missingParameters {
            XCTAssertNil(uriScheme.getValue(forParam: parameter, fromURL: uri), "\(parameter)")
        }
    }

    // MARK: - Helpers

    private func homeDomainTransaction() throws -> TransactionXDR {
        try transaction(with: SetOptionsOperation(sourceAccountId: signerKeyPair.accountId,
                                                  homeDomain: "www.example.com"))
    }

    private func transaction(with operation: stellarsdk.Operation) throws -> TransactionXDR {
        TransactionXDR(sourceAccount: signerKeyPair.publicKey, seqNum: 42, cond: PreconditionsXDR.none, memo: .none,
                       operations: [try operation.toXDR()])
    }

    /// The URI that carries only `transaction`.
    private func unsignedUri(of transaction: TransactionXDR) throws -> String {
        let envelope = try transaction.encodedEnvelope()
        let encodedEnvelope = try XCTUnwrap(envelope.addingPercentEncoding(withAllowedCharacters: .alphanumerics))
        return "web+stellar:tx?xdr=\(encodedEnvelope)"
    }
}
