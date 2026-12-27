//
//  Sep10DocTest.swift
//  stellarsdkUnitTests
//
//  Runs the examples of docs/sep/sep-10.md against mocked endpoints.
//

import XCTest
import stellarsdk

class Sep10DocTest: XCTestCase {

    private let homeDomain = "anchor.example.com"
    private let authHost = "auth.example.com"
    private let authEndpoint = "https://auth.example.com/auth"
    private let clientDomain = "mywallet.com"
    private let expectedToken = "sep10-token"

    private var server: ChallengeServer!
    private var serverKeyPair: KeyPair!
    private var userKeyPair: KeyPair!
    private var webAuth: WebAuthenticator!

    private var tomlMock: EndpointMock!
    private var challengeMock: EndpointMock!
    private var tokenMock: EndpointMock!
    private var signingServerMock: EndpointMock!

    override func setUpWithError() throws {
        URLProtocol.registerClass(ServerMock.self)
        serverKeyPair = try KeyPair.generateRandomKeyPair()
        server = ChallengeServer(keyPair: serverKeyPair, homeDomain: homeDomain, webAuthDomain: authHost)
        userKeyPair = try KeyPair.generateRandomKeyPair()
        webAuth = WebAuthenticator(
            authEndpoint: authEndpoint,
            network: Network.testnet,
            serverSigningKey: serverKeyPair.accountId,
            serverHomeDomain: homeDomain
        )
        tokenMock = EndpointMock(method: "POST", host: authHost, path: "/auth",
                                 body: #"{"token": "\#(expectedToken)"}"#)
    }

    override func tearDown() {
        ServerMock.removeAll()
    }

    /// docs/sep/sep-10.md, "Quick Example", "From domain (recommended)", and "Standard authentication"
    func testAuthenticateWithTheAnchorOfADomain() async throws {
        let challenge = try server.challenge(for: userKeyPair.accountId)
        tomlMock = EndpointMock(host: homeDomain, path: "/.well-known/stellar.toml", body: """
            WEB_AUTH_ENDPOINT="\(authEndpoint)"
            SIGNING_KEY="\(serverKeyPair.accountId)"
            """)
        answerChallengeRequest(with: challenge)

        let authResult = await WebAuthenticator.from(domain: homeDomain, network: Network.testnet)
        guard case .success(let webAuth) = authResult else { return XCTFail("\(authResult)") }
        let jwtResult = await webAuth.jwtToken(forUserAccount: userKeyPair.accountId, signers: [userKeyPair])

        XCTAssertEqual(tomlMock.requests.count, 1)
        XCTAssertEqual(try challengeMock.singleRequest().queryFields(), challengeQuery())
        try assertAuthenticated(jwtResult, by: challenge, signedBy: [serverKeyPair, userKeyPair])
    }

    /// docs/sep/sep-10.md, "Multi-signature accounts"
    func testAuthenticateWithTwoSigners() async throws {
        let signer2 = try KeyPair.generateRandomKeyPair()
        let challenge = try server.challenge(for: userKeyPair.accountId)
        answerChallengeRequest(with: challenge)

        let jwtResult = await webAuth.jwtToken(
            forUserAccount: userKeyPair.accountId,
            signers: [userKeyPair, signer2]
        )

        XCTAssertEqual(try challengeMock.singleRequest().queryFields(), challengeQuery())
        try assertAuthenticated(jwtResult, by: challenge, signedBy: [serverKeyPair, userKeyPair, signer2])
    }

    /// docs/sep/sep-10.md, "Muxed accounts"
    func testAuthenticateMuxedAccount() async throws {
        let muxedAccount = try MuxedAccount(accountId: userKeyPair.accountId, id: 1234567890)
        let challenge = try server.challenge(for: muxedAccount.accountId)
        answerChallengeRequest(with: challenge)

        let jwtResult = await webAuth.jwtToken(
            forUserAccount: muxedAccount.accountId,
            signers: [userKeyPair]
        )

        XCTAssertTrue(muxedAccount.accountId.hasPrefix("M"))
        XCTAssertEqual(try challengeMock.singleRequest().queryFields(), challengeQuery(account: muxedAccount.accountId))
        try assertAuthenticated(jwtResult, by: challenge, signedBy: [serverKeyPair, userKeyPair])
    }

    /// docs/sep/sep-10.md, "Memo-based user separation"
    func testAuthenticateWithMemo() async throws {
        let challenge = try server.challenge(for: userKeyPair.accountId, memo: Memo.id(1234567890))
        answerChallengeRequest(with: challenge)

        let jwtResult = await webAuth.jwtToken(
            forUserAccount: userKeyPair.accountId,
            memo: 1234567890,
            signers: [userKeyPair]
        )

        XCTAssertEqual(try challengeMock.singleRequest().queryFields(), challengeQuery(["memo": "1234567890"]))
        try assertAuthenticated(jwtResult, by: challenge, signedBy: [serverKeyPair, userKeyPair])
    }

    /// docs/sep/sep-10.md, "Local signing"
    func testSignForClientDomainLocally() async throws {
        let clientDomainKeyPair = try KeyPair.generateRandomKeyPair()
        let challenge = try server.challenge(for: userKeyPair.accountId,
                                             clientDomain: (clientDomain, clientDomainKeyPair.accountId))
        answerChallengeRequest(with: challenge)

        let jwtResult = await webAuth.jwtToken(
            forUserAccount: userKeyPair.accountId,
            signers: [userKeyPair],
            clientDomain: clientDomain,
            clientDomainAccountKeyPair: clientDomainKeyPair
        )

        XCTAssertEqual(try challengeMock.singleRequest().queryFields(), challengeQuery(["client_domain": clientDomain]))
        try assertAuthenticated(jwtResult, by: challenge, signedBy: [serverKeyPair, userKeyPair, clientDomainKeyPair])
    }

    /// docs/sep/sep-10.md, "Remote signing callback"
    func testSignForClientDomainOnSigningServer() async throws {
        let signingServerKeyPair = try KeyPair.generateRandomKeyPair()
        let challenge = try server.challenge(for: userKeyPair.accountId,
                                             clientDomain: (clientDomain, signingServerKeyPair.accountId))
        answerChallengeRequest(with: challenge)
        signingServerMock = EndpointMock(method: "POST", host: "signing-server.mywallet.com", path: "/sign") { _, request in
            guard let transaction = try? request.jsonFields()["transaction"] as? String,
                  let envelope = try? TransactionEnvelopeXDR(xdr: transaction),
                  let hash = try? envelope.txHash(network: .testnet) else { return nil }
            envelope.appendSignature(signature: signingServerKeyPair.signDecorated([UInt8](hash)))
            return envelope.xdrEncoded.map { #"{"transaction": "\#($0)"}"# }
        }

        let clientDomainAccountKeyPair = try KeyPair(accountId: signingServerKeyPair.accountId)
        let signingFunction: (String) async throws -> String = { transactionXdr in
            var request = URLRequest(url: try XCTUnwrap(URL(string: "https://signing-server.mywallet.com/sign")))
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: ["transaction": transactionXdr])
            let (data, _) = try await URLSession.shared.data(for: request)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            return try XCTUnwrap(json?["transaction"] as? String)
        }
        let jwtResult = await webAuth.jwtToken(
            forUserAccount: userKeyPair.accountId,
            signers: [userKeyPair],
            clientDomain: clientDomain,
            clientDomainAccountKeyPair: clientDomainAccountKeyPair,
            clientDomainSigningFunction: signingFunction
        )

        XCTAssertEqual(try challengeMock.singleRequest().queryFields(), challengeQuery(["client_domain": clientDomain]))
        XCTAssertEqual(signingServerMock.requests.count, 1)
        try assertAuthenticated(jwtResult, by: challenge, signedBy: [serverKeyPair, userKeyPair, signingServerKeyPair])
    }

    /// docs/sep/sep-10.md, "Error handling"
    func testReportStellarTomlWithoutAuthEndpoint() async {
        tomlMock = EndpointMock(host: homeDomain, path: "/.well-known/stellar.toml",
                                body: "SIGNING_KEY=\"\(serverKeyPair.accountId)\"")

        let authResult = await WebAuthenticator.from(domain: homeDomain, network: Network.testnet)

        guard case .failure(.noAuthEndpoint) = authResult else { return XCTFail("\(authResult)") }
        XCTAssertEqual(tomlMock.requests.count, 1)
    }

    /// docs/sep/sep-10.md, "Error handling"
    func testReportFailedAuthentication() async throws {
        let nonZeroSequenceNumber = try server.challenge(for: userKeyPair.accountId, sequenceNumber: 1)
        let answers = [
            (400, "unknown account", "Request failed: unknown account"),
            (200, #"{"transaction": "no XDR"}"#, "Parsing failed"),
            (200, challengeJson(nonZeroSequenceNumber), "Security error: Invalid sequence number"),
        ]
        for (statusCode, body, expectedText) in answers {
            challengeMock = EndpointMock(host: authHost, path: "/auth", statusCode: statusCode, body: body)

            let jwtResult = await webAuth.jwtToken(forUserAccount: userKeyPair.accountId, signers: [userKeyPair])

            XCTAssertEqual(errorText(jwtResult), expectedText)
            XCTAssertEqual(try challengeMock.singleRequest().queryFields(), challengeQuery())
        }
        XCTAssertEqual(tokenMock.requests.count, 0)
    }

    /// docs/sep/sep-10.md, "Retry logic example"
    func testRetryWithFreshChallengeAfterExpiredOne() async throws {
        let expiredChallenge = try server.challenge(for: userKeyPair.accountId,
                                                    validFrom: Date(timeIntervalSinceNow: -3600))
        let validChallenge = try server.challenge(for: userKeyPair.accountId)
        challengeMock = EndpointMock(host: authHost, path: "/auth") { [weak self] _, _ in
            guard let self else { return nil }
            return challengeJson(challengeMock.requests.count == 1 ? expiredChallenge : validChallenge)
        }

        let jwtResult = await authenticateWithRetry(
            webAuth: webAuth,
            accountId: userKeyPair.accountId,
            signers: [userKeyPair]
        )

        XCTAssertEqual(try challengeMock.requests.map { try $0.queryFields() }, [challengeQuery(), challengeQuery()])
        try assertAuthenticated(jwtResult, by: validChallenge, signedBy: [serverKeyPair, userKeyPair])
    }

    // MARK: - Helpers

    /// The page's retry with a fresh challenge after an expired one.
    private func authenticateWithRetry(
        webAuth: WebAuthenticator,
        accountId: String,
        signers: [KeyPair],
        maxRetries: Int = 3
    ) async -> GetJWTTokenResponseEnum {
        var result = await webAuth.jwtToken(forUserAccount: accountId, signers: signers)
        for _ in 1..<maxRetries {
            guard case .failure(.validationErrorError(.invalidTimeBounds)) = result else { break }
            result = await webAuth.jwtToken(forUserAccount: accountId, signers: signers)
        }
        return result
    }

    /// The text the page's `switch` prints for a failure.
    private func errorText(_ result: GetJWTTokenResponseEnum) -> String {
        switch result {
        case .failure(.requestError(.badRequest(let message, _))):
            return "Request failed: \(message)"
        case .failure(.parsingError):
            return "Parsing failed"
        case .failure(.validationErrorError(.sequenceNumberNot0)):
            return "Security error: Invalid sequence number"
        default:
            return "\(result)"
        }
    }

    /// The query of a challenge request for `account`, by default the user's, with the `options` besides.
    private func challengeQuery(account: String? = nil, _ options: [String: String] = [:]) -> [String: String] {
        ["account": account ?? userKeyPair.accountId, "home_domain": homeDomain].merging(options) { $1 }
    }

    private func answerChallengeRequest(with challenge: String) {
        challengeMock = EndpointMock(host: authHost, path: "/auth", body: challengeJson(challenge))
    }

    private func challengeJson(_ challenge: String) -> String {
        #"{"transaction": "\#(challenge)"}"#
    }

    /// Checks that `result` is the server's token and that `challenge` was submitted for it once, with exactly
    /// the signatures of `signers`, in this order.
    private func assertAuthenticated(_ result: GetJWTTokenResponseEnum, by challenge: String,
                                     signedBy signers: [KeyPair],
                                     file: StaticString = #filePath, line: UInt = #line) throws {
        guard case .success(let jwtToken) = result else { return XCTFail("\(result)", file: file, line: line) }
        XCTAssertEqual(jwtToken, expectedToken, file: file, line: line)
        let fields = try tokenMock.singleRequest(file: file, line: line).jsonFields()
        XCTAssertEqual(fields.count, 1, file: file, line: line)
        let envelope = try XCTUnwrap(fields["transaction"] as? String, file: file, line: line)
        let submitted = try decodeTransaction(envelope, signedBy: signers, file: file, line: line)
        XCTAssertEqual(try submitted.getTransactionHash(network: .testnet),
                       try Transaction(envelopeXdr: challenge).getTransactionHash(network: .testnet),
                       file: file, line: line)
    }
}
