//
//  Sep30DocTest.swift
//  stellarsdkUnitTests
//
//  Runs the examples of docs/sep/sep-30.md against mocked endpoints.
//

import XCTest
import stellarsdk

class Sep30DocTest: XCTestCase {

    private let sdk = StellarSDK.testNet()
    private let host = "recovery.example.com"
    private let service = RecoveryService(serviceAddress: "https://recovery.example.com")
    private let jwtToken = "sep10-token"

    private var accountKeyPair: KeyPair!
    private var recoveryKeyPair: KeyPair!
    private var accountId: String { accountKeyPair.accountId }

    private var registerMock: EndpointMock!
    private var secondRegisterMock: EndpointMock!
    private var updateMock: EndpointMock!
    private var detailsMock: EndpointMock!
    private var listMock: EndpointMock!
    private var signMock: EndpointMock!
    private var deleteMock: EndpointMock!
    private var horizonAccountMock: EndpointMock!
    private var submissionMock: EndpointMock!

    override func setUpWithError() throws {
        URLProtocol.registerClass(ServerMock.self)
        accountKeyPair = try KeyPair.generateRandomKeyPair()
        recoveryKeyPair = try KeyPair.generateRandomKeyPair()
        horizonAccountMock = .horizonAccount(accountId, sequenceNumber: 41)
        submissionMock = .horizonSubmission()
    }

    override func tearDown() {
        ServerMock.removeAll()
    }

    /// docs/sep/sep-30.md, "Quick Example" and "Registering an Account"
    func testRegisterAccount() async throws {
        registerMock = accountMock(method: "POST", body: accountJson(roles: ["owner"]))

        let authMethods = [
            Sep30AuthMethod(type: "stellar_address", value: "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ"),
            Sep30AuthMethod(type: "email", value: "user@example.com"),
            Sep30AuthMethod(type: "phone_number", value: "+14155551234"),
        ]
        let identity = Sep30RequestIdentity(role: "owner", authMethods: authMethods)
        let responseEnum = await service.registerAccount(
            address: accountId,
            request: Sep30Request(identities: [identity]),
            jwt: jwtToken
        )

        guard case .success(let response) = responseEnum else { return XCTFail("\(responseEnum)") }
        XCTAssertEqual(response.address, accountId)
        XCTAssertEqual(response.signers.map(\.key), [recoveryKeyPair.accountId])
        XCTAssertEqual(response.identities.map(\.role), ["owner"])
        try assertSent(to: registerMock, jwt: jwtToken, identities: [identityJson("owner", [
            ["type": "stellar_address", "value": "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ"],
            ["type": "email", "value": "user@example.com"],
            ["type": "phone_number", "value": "+14155551234"],
        ])])
    }

    /// docs/sep/sep-30.md, "Adding the Recovery Signer to Your Account"
    func testAddRecoverySigner() async throws {
        let addSignerOp = try SetOptionsOperation(
            sourceAccountId: nil,
            signer: Signer.ed25519PublicKey(keyPair: KeyPair(accountId: recoveryKeyPair.accountId)),
            signerWeight: 1
        )
        try await submit([addSignerOp, thresholdsOperation()])

        let operations = try submittedSetOptions(signedBy: accountKeyPair)
        XCTAssertEqual(operations.map(\.signer), [Signer.ed25519PublicKey(keyPair: recoveryKeyPair), nil])
        XCTAssertEqual(operations.map(\.signerWeight), [1, nil])
        assertThresholds(operations, [nil, 2])
    }

    /// docs/sep/sep-30.md, "Multi-Server Recovery"
    func testAddSignersOfTwoRecoveryServers() async throws {
        let secondRecoveryKeyPair = try KeyPair.generateRandomKeyPair()
        registerMock = accountMock(method: "POST", host: "recovery1.example.com",
                                   body: accountJson(roles: ["owner"]))
        secondRegisterMock = accountMock(method: "POST", host: "recovery2.example.com",
                                         body: accountJson(roles: ["owner"], signer: secondRecoveryKeyPair))

        let authMethods = [Sep30AuthMethod(type: "email", value: "user@example.com")]
        let identity = Sep30RequestIdentity(role: "owner", authMethods: authMethods)
        let request = Sep30Request(identities: [identity])
        let service1 = RecoveryService(serviceAddress: "https://recovery1.example.com")
        let responseEnum1 = await service1.registerAccount(address: accountId, request: request, jwt: "token-1")
        guard case .success(let response1) = responseEnum1 else { return XCTFail("\(responseEnum1)") }
        let service2 = RecoveryService(serviceAddress: "https://recovery2.example.com")
        let responseEnum2 = await service2.registerAccount(address: accountId, request: request, jwt: "token-2")
        guard case .success(let response2) = responseEnum2 else { return XCTFail("\(responseEnum2)") }

        let addSignerOps = try [response1, response2].map { response in
            try SetOptionsOperation(
                sourceAccountId: nil,
                signer: Signer.ed25519PublicKey(keyPair: KeyPair(accountId: response.signers[0].key)),
                signerWeight: 1
            )
        }
        try await submit(addSignerOps + [thresholdsOperation()])

        let identities = [identityJson("owner", [["type": "email", "value": "user@example.com"]])]
        try assertSent(to: registerMock, jwt: "token-1", identities: identities)
        try assertSent(to: secondRegisterMock, jwt: "token-2", identities: identities)
        let operations = try submittedSetOptions(signedBy: accountKeyPair)
        XCTAssertEqual(operations.map(\.signer), [
            Signer.ed25519PublicKey(keyPair: recoveryKeyPair),
            Signer.ed25519PublicKey(keyPair: secondRecoveryKeyPair),
            nil,
        ])
        XCTAssertEqual(operations.map(\.signerWeight), [1, 1, nil])
        assertThresholds(operations, [nil, nil, 2])
    }

    /// docs/sep/sep-30.md, "Recovering an Account"
    func testRecoverAccount() async throws {
        detailsMock = accountMock(method: "GET", body: accountJson(roles: ["owner"]))
        signMock = EndpointMock(method: "POST", host: host,
                                path: "/accounts/\(accountId)/sign/\(recoveryKeyPair.accountId)") { [recoveryKeyPair] _, request in
            guard let recoveryKeyPair, let transaction = try? request.jsonFields()["transaction"] as? String,
                  let hash = try? TransactionEnvelopeXDR(xdr: transaction).txHash(network: .testnet) else { return nil }
            let signature = Data(recoveryKeyPair.sign([UInt8](hash))).base64EncodedString()
            return #"{"signature": "\#(signature)", "network_passphrase": "Test SDF Network ; September 2015"}"#
        }

        let accountDetailsEnum = await service.accountDetails(address: accountId, jwt: jwtToken)
        guard case .success(let accountDetails) = accountDetailsEnum else { return XCTFail("\(accountDetailsEnum)") }
        let signingAddress = accountDetails.signers[0].key
        let newKeyPair = try KeyPair.generateRandomKeyPair()
        let operation = try SetOptionsOperation(
            sourceAccountId: nil,
            signer: Signer.ed25519PublicKey(keyPair: newKeyPair),
            signerWeight: 10
        )
        let transaction = try await transaction([operation])
        let txBase64 = try transaction.encodedEnvelope()
        let signatureEnum = await service.signTransaction(
            address: accountId,
            signingAddress: signingAddress,
            transaction: txBase64,
            jwt: jwtToken
        )
        guard case .success(let signatureResponse) = signatureEnum else { return XCTFail("\(signatureEnum)") }
        let signerKeyPair = try KeyPair(accountId: signingAddress)
        transaction.addSignature(signature: DecoratedSignatureXDR(
            hint: WrappedData4(Data(signerKeyPair.publicKey.bytes.suffix(4))),
            signature: Data(base64Encoded: signatureResponse.signature)!
        ))
        let submitResult = await sdk.transactions.submitTransaction(transaction: transaction)

        guard case .success = submitResult else { return XCTFail("\(submitResult)") }
        XCTAssertEqual(signatureResponse.networkPassphrase, Network.testnet.passphrase)
        _ = try authorizedRequest(to: detailsMock, jwt: jwtToken)
        XCTAssertEqual(try authorizedRequest(to: signMock, jwt: jwtToken).jsonFields(), ["transaction": txBase64])
        let operations = try submittedSetOptions(signedBy: recoveryKeyPair)
        XCTAssertEqual(operations.map(\.signer), [Signer.ed25519PublicKey(keyPair: newKeyPair)])
        XCTAssertEqual(operations.map(\.signerWeight), [10])
    }

    /// docs/sep/sep-30.md, "Updating Identity Information"
    func testUpdateIdentities() async throws {
        updateMock = accountMock(method: "PUT", body: accountJson(roles: ["owner"]))

        let newAuthMethods = [
            Sep30AuthMethod(type: "email", value: "newemail@example.com"),
            Sep30AuthMethod(type: "phone_number", value: "+14155559999"),
        ]
        let identity = Sep30RequestIdentity(role: "owner", authMethods: newAuthMethods)
        let responseEnum = await service.updateIdentitiesForAccount(
            address: accountId,
            request: Sep30Request(identities: [identity]),
            jwt: jwtToken
        )

        guard case .success(let response) = responseEnum else { return XCTFail("\(responseEnum)") }
        XCTAssertEqual(response.identities.map(\.role), ["owner"])
        try assertSent(to: updateMock, jwt: jwtToken, identities: [identityJson("owner", [
            ["type": "email", "value": "newemail@example.com"],
            ["type": "phone_number", "value": "+14155559999"],
        ])])
    }

    /// docs/sep/sep-30.md, "Shared Account Access"
    func testRegisterSharedAccount() async throws {
        registerMock = accountMock(method: "POST", body: accountJson(roles: ["sender", "receiver"]))

        let ownerIdentity = Sep30RequestIdentity(role: "sender", authMethods: [
            Sep30AuthMethod(type: "email", value: "owner@example.com"),
        ])
        let receiverIdentity = Sep30RequestIdentity(role: "receiver", authMethods: [
            Sep30AuthMethod(type: "email", value: "partner@example.com"),
        ])
        let responseEnum = await service.registerAccount(
            address: accountId,
            request: Sep30Request(identities: [ownerIdentity, receiverIdentity]),
            jwt: jwtToken
        )

        guard case .success(let response) = responseEnum else { return XCTFail("\(responseEnum)") }
        XCTAssertEqual(response.identities.map(\.role), ["sender", "receiver"])
        try assertSent(to: registerMock, jwt: jwtToken, identities: [
            identityJson("sender", [["type": "email", "value": "owner@example.com"]]),
            identityJson("receiver", [["type": "email", "value": "partner@example.com"]]),
        ])
    }

    /// docs/sep/sep-30.md, "Getting Account Details"
    func testGetAccountDetails() async throws {
        let olderSigner = try KeyPair.generateRandomKeyPair().accountId
        detailsMock = accountMock(method: "GET", body: """
            {
                "address": "\(accountId)",
                "identities": [{"role": "sender", "authenticated": true}, {"role": "receiver"}],
                "signers": [{"key": "\(recoveryKeyPair.accountId)"}, {"key": "\(olderSigner)"}]
            }
            """)

        let responseEnum = await service.accountDetails(address: accountId, jwt: jwtToken)

        guard case .success(let response) = responseEnum else { return XCTFail("\(responseEnum)") }
        XCTAssertEqual(response.address, accountId)
        XCTAssertEqual(response.identities.map(\.role), ["sender", "receiver"])
        XCTAssertEqual(response.identities.map(\.authenticated), [true, nil])
        XCTAssertEqual(response.signers.map(\.key), [recoveryKeyPair.accountId, olderSigner])
        _ = try authorizedRequest(to: detailsMock, jwt: jwtToken)
    }

    /// docs/sep/sep-30.md, "Listing Registered Accounts"
    func testListAccountsPageByPage() async throws {
        let page = #"{"accounts": [\#(accountJson(roles: ["owner"]))]}"#
        listMock = EndpointMock(host: host, path: "/accounts") { [weak self] _, _ in
            self?.listMock.requests.count == 1 ? page : #"{"accounts": []}"#
        }

        let responseEnum = await service.accounts(jwt: jwtToken)
        guard case .success(let response) = responseEnum else { return XCTFail("\(responseEnum)") }
        XCTAssertEqual(response.accounts.map(\.address), [accountId])
        let lastAddress = try XCTUnwrap(response.accounts.last?.address)
        let nextPageEnum = await service.accounts(jwt: jwtToken, after: lastAddress)

        guard case .success(let nextPage) = nextPageEnum else { return XCTFail("\(nextPageEnum)") }
        XCTAssertTrue(nextPage.accounts.isEmpty)
        XCTAssertEqual(try listMock.requests.map { try $0.queryFields() }, [[:], ["after": accountId]])
        XCTAssertEqual(listMock.requests.map(\.authorization), ["Bearer \(jwtToken)", "Bearer \(jwtToken)"])
    }

    /// docs/sep/sep-30.md, "Deleting Registration"
    func testDeleteRegistrationAndRemoveSigner() async throws {
        detailsMock = accountMock(method: "GET", body: accountJson(roles: ["owner"]))
        deleteMock = accountMock(method: "DELETE", body: accountJson(roles: ["owner"]))

        let detailsEnum = await service.accountDetails(address: accountId, jwt: jwtToken)
        guard case .success(let details) = detailsEnum else { return XCTFail("\(detailsEnum)") }
        let signerToRemove = details.signers[0].key
        let responseEnum = await service.deleteAccount(address: accountId, jwt: jwtToken)
        guard case .success = responseEnum else { return XCTFail("\(responseEnum)") }
        let removeSignerOp = try SetOptionsOperation(
            sourceAccountId: nil,
            signer: Signer.ed25519PublicKey(keyPair: KeyPair(accountId: signerToRemove)),
            signerWeight: 0
        )
        try await submit([removeSignerOp])

        _ = try authorizedRequest(to: detailsMock, jwt: jwtToken)
        _ = try authorizedRequest(to: deleteMock, jwt: jwtToken)
        let operations = try submittedSetOptions(signedBy: accountKeyPair)
        XCTAssertEqual(operations.map(\.signer), [Signer.ed25519PublicKey(keyPair: recoveryKeyPair)])
        XCTAssertEqual(operations.map(\.signerWeight), [0])
    }

    /// docs/sep/sep-30.md, "Error Handling"
    func testReportErrorsOfRecoveryServer() async throws {
        let answers = [
            (400, #"{"error": "invalid email"}"#, "Bad request: invalid email"),
            (401, #"{"error": "expired token"}"#, "Unauthorized: expired token"),
            (404, #"{"error": "unknown account"}"#, "Not found: unknown account"),
            (409, #"{"error": "already registered"}"#, "Conflict: already registered"),
            (200, "no JSON", "Parse error"),
            (500, "", "Network error"),
        ]
        for (statusCode, body, expectedText) in answers {
            registerMock = accountMock(method: "POST", statusCode: statusCode, body: body)

            let authMethods = [Sep30AuthMethod(type: "email", value: "user@example.com")]
            let identity = Sep30RequestIdentity(role: "owner", authMethods: authMethods)
            let responseEnum = await service.registerAccount(
                address: accountId,
                request: Sep30Request(identities: [identity]),
                jwt: jwtToken
            )

            XCTAssertEqual(errorText(responseEnum), expectedText)
            try assertSent(to: registerMock, jwt: jwtToken, identities: [
                identityJson("owner", [["type": "email", "value": "user@example.com"]]),
            ])
        }
    }

    // MARK: - Helpers

    private func accountMock(method: String, host: String? = nil,
                             statusCode: Int = 200, body: String) -> EndpointMock {
        EndpointMock(method: method, host: host ?? self.host, path: "/accounts/\(accountId)",
                     statusCode: statusCode, body: body)
    }

    private func thresholdsOperation() throws -> SetOptionsOperation {
        try SetOptionsOperation(
            sourceAccountId: nil,
            lowThreshold: 2,
            mediumThreshold: 2,
            highThreshold: 2
        )
    }

    /// The unsigned transaction for the protected account, which is loaded from Horizon.
    private func transaction(_ operations: [stellarsdk.Operation]) async throws -> Transaction {
        let accountEnum = await sdk.accounts.getAccountDetails(accountId: accountId)
        guard case .success(let accountDetails) = accountEnum else {
            throw StellarSDKError.invalidArgument(message: "\(accountEnum)")
        }
        return try Transaction(
            sourceAccount: Account(accountId: accountDetails.accountId, sequenceNumber: accountDetails.sequenceNumber),
            operations: operations,
            memo: Memo.none,
            maxOperationFee: 100
        )
    }

    /// Submits the operations in a transaction that the protected account signs.
    private func submit(_ operations: [stellarsdk.Operation]) async throws {
        let transaction = try await transaction(operations)
        try transaction.sign(keyPair: accountKeyPair, network: .testnet)
        let submitResult = await sdk.transactions.submitTransaction(transaction: transaction)
        guard case .success = submitResult else { return XCTFail("\(submitResult)") }
    }

    /// The operations of the submitted transaction, which has to be the next one of the protected account.
    private func submittedSetOptions(signedBy signer: KeyPair, file: StaticString = #filePath,
                                     line: UInt = #line) throws -> [SetOptionsOperation] {
        let transaction = try submissionMock.submittedTransaction(signedBy: [signer], file: file, line: line)
        XCTAssertEqual(transaction.sourceAccount.keyPair.accountId, accountId, file: file, line: line)
        XCTAssertEqual(transaction.transactionXDR.seqNum, 42, file: file, line: line)
        XCTAssertEqual(horizonAccountMock.requests.count, 1, file: file, line: line)
        return try transaction.operations.map { try XCTUnwrap($0 as? SetOptionsOperation, file: file, line: line) }
    }

    /// Checks the thresholds of each operation, which are the same for all three levels.
    private func assertThresholds(_ operations: [SetOptionsOperation], _ thresholds: [UInt32?],
                                  file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(operations.map(\.lowThreshold), thresholds, file: file, line: line)
        XCTAssertEqual(operations.map(\.mediumThreshold), thresholds, file: file, line: line)
        XCTAssertEqual(operations.map(\.highThreshold), thresholds, file: file, line: line)
    }

    private func identityJson(_ role: String, _ authMethods: [[String: String]]) -> [String: Any] {
        ["role": role, "auth_methods": authMethods]
    }

    /// Checks that `mock` answered one authorized request with exactly these identities.
    private func assertSent(to mock: EndpointMock, jwt: String, identities: [[String: Any]],
                            file: StaticString = #filePath, line: UInt = #line) throws {
        let request = try authorizedRequest(to: mock, jwt: jwt, file: file, line: line)
        XCTAssertEqual(try request.jsonFields(), ["identities": identities], file: file, line: line)
    }

    /// The only request to `mock`, which has to carry the token.
    private func authorizedRequest(to mock: EndpointMock, jwt: String,
                                   file: StaticString = #filePath, line: UInt = #line) throws -> URLRequest {
        let request = try mock.singleRequest(file: file, line: line)
        XCTAssertEqual(request.authorization, "Bearer \(jwt)", file: file, line: line)
        return request
    }

    /// The text the page's `switch` prints for a failure.
    private func errorText(_ result: Sep30AccountResponseEnum) -> String {
        switch result {
        case .failure(.badRequest(let message)):
            return "Bad request: \(message)"
        case .failure(.unauthorized(let message)):
            return "Unauthorized: \(message)"
        case .failure(.notFound(let message)):
            return "Not found: \(message)"
        case .failure(.conflict(let message)):
            return "Conflict: \(message)"
        case .failure(.parsingResponseFailed):
            return "Parse error"
        case .failure(.horizonError(.internalServerError)):
            return "Network error"
        default:
            return "\(result)"
        }
    }

    // MARK: - Answers of the recovery server

    private func accountJson(roles: [String], signer: KeyPair? = nil) -> String {
        let identities = roles.map { #"{"role": "\#($0)"}"# }.joined(separator: ", ")
        return """
            {
                "address": "\(accountId)",
                "identities": [\(identities)],
                "signers": [{"key": "\((signer ?? recoveryKeyPair).accountId)"}]
            }
            """
    }
}
