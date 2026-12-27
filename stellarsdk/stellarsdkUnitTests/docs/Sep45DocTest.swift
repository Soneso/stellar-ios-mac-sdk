//
//  Sep45DocTest.swift
//  stellarsdkUnitTests
//
//  Runs the examples of docs/sep/sep-45.md against mocked endpoints.
//

import XCTest
import stellarsdk

class Sep45DocTest: XCTestCase, ContractChallengeBuilding {

    private let anchorHost = "anchor.example.com"
    private let walletHost = "wallet.example.com"
    private let authEndpoint = "https://anchor.example.com/auth/sep45"
    private let webAuthContractId = "CA7A3N2BB35XMTFPAYWVZEF4TEYXW7DAEWDXJNQGUPR5SWSM2UVZCJM2"
    private let serverSigningKey = "GBWMCCC3NHSKLAOJDBKKYW7SSH2PFTTNVFKWSGLWGDLEBKLOVP5JLBBP"
    private let serverSecretSeed = "SAWDHXQG6ROJSU4QGCW7NSTYFHPTPIVC2NC7QKVTO7PZCSO2WEBGM54W"
    private let contractId = "CDZJIDQW5WTPAZ64PGIJGVEIDNK72LL3LKUZWG3G6GWXYQKI2JNIVFNV"
    private let signerSecretSeed = "SDJHRQF4GCMIIKAAAQ6IHY42X73FQFLHUULAPSKKD4DFDM7UXWWCRHBE"
    private let clientDomainSecretSeed = "SBXFU2EMT2Y3IRGN2MSXIBIAXEPT77PYKN5HHQSDBLNCT7OCYYBA3G4L"
    private let mockedToken = "sep45-token"
    private let latestLedger: UInt32 = 1_000_000

    private var tomlMock: EndpointMock!
    private var challengeMock: EndpointMock!
    private var rpcMock: EndpointMock!
    private var customRpcMock: EndpointMock!
    private var tokenMock: EndpointMock!
    private var walletTomlMock: EndpointMock!
    private var signingServerMock: EndpointMock!

    override func setUp() {
        URLProtocol.registerClass(ServerMock.self)
        tomlMock = EndpointMock(host: anchorHost, path: "/.well-known/stellar.toml", body: """
        WEB_AUTH_FOR_CONTRACTS_ENDPOINT="\(authEndpoint)"
        WEB_AUTH_CONTRACT_ID="\(webAuthContractId)"
        SIGNING_KEY="\(serverSigningKey)"
        """)
        rpcMock = rpcMock(host: "soroban-testnet.stellar.org")
        tokenMock = EndpointMock(method: "POST", host: anchorHost, path: "/auth/sep45",
                                 body: #"{"token": "\#(mockedToken)"}"#)
    }

    override func tearDown() {
        ServerMock.removeAll()
    }

    /// docs/sep/sep-45.md, "Quick example", "From stellar.toml", "Basic authentication" and
    /// "Automatic expiration (default)"
    func testAuthenticateWithStellarToml() async throws {
        let challenge = try challengeEntries()
        challengeMock = try challengeMock(challenge)

        let signer = try KeyPair(secretSeed: signerSecretSeed)
        let webAuth = try await webAuthFromToml()
        let jwtResult = await webAuth.jwtToken(forContractAccount: contractId, signers: [signer])

        XCTAssertEqual(webAuth.authEndpoint, authEndpoint)
        XCTAssertEqual(webAuth.webAuthContractId, webAuthContractId)
        XCTAssertEqual(webAuth.serverSigningKey, serverSigningKey)
        XCTAssertEqual(webAuth.serverHomeDomain, anchorHost)
        assertIsMockedToken(jwtResult)

        try assertSubmitted([challenge[0], signed(challenge[1], by: signer, expirationLedger: latestLedger + 10)])
    }

    /// docs/sep/sep-45.md, "Manual configuration" and "Custom Soroban RPC URL"
    func testConfigureManuallyWithDefaultAndCustomRpcUrl() async throws {
        let challenge = try challengeEntries()
        challengeMock = try challengeMock(challenge)
        customRpcMock = rpcMock(host: "your-custom-rpc.example.com")

        let webAuth = try WebAuthForContracts(
            authEndpoint: authEndpoint,
            webAuthContractId: webAuthContractId,
            serverSigningKey: serverSigningKey,
            serverHomeDomain: anchorHost,
            network: Network.testnet
        )
        let customRpcWebAuth = try WebAuthForContracts(
            authEndpoint: authEndpoint,
            webAuthContractId: webAuthContractId,
            serverSigningKey: serverSigningKey,
            serverHomeDomain: anchorHost,
            network: Network.testnet,
            sorobanRpcUrl: "https://your-custom-rpc.example.com"
        )
        let signer = try KeyPair(secretSeed: signerSecretSeed)

        assertIsMockedToken(await webAuth.jwtToken(forContractAccount: contractId, signers: [signer]))
        XCTAssertEqual(rpcMock.requests.count, 1)
        XCTAssertEqual(customRpcMock.requests.count, 0)

        assertIsMockedToken(await customRpcWebAuth.jwtToken(forContractAccount: contractId, signers: [signer]))
        XCTAssertEqual(try customRpcMock.singleRequest().jsonFields()["method"] as? String, "getLatestLedger")
        XCTAssertEqual(tomlMock.requests.count, 0)
        try assertSubmitted([challenge[0], signed(challenge[1], by: signer, expirationLedger: latestLedger + 10)],
                            times: 2)
    }

    /// docs/sep/sep-45.md, "Custom expiration"
    func testSetExpirationLedger() async throws {
        let challenge = try challengeEntries()
        challengeMock = try challengeMock(challenge)

        let signer = try KeyPair(secretSeed: signerSecretSeed)
        let webAuth = try await webAuthFromToml()
        let jwtResult = await webAuth.jwtToken(
            forContractAccount: contractId,
            signers: [signer],
            signatureExpirationLedger: 1500000
        )

        assertIsMockedToken(jwtResult)
        try assertSubmitted([challenge[0], signed(challenge[1], by: signer, expirationLedger: 1_500_000)],
                            latestLedgerRequests: 0)
    }

    /// docs/sep/sep-45.md, "Contracts without signature requirements"
    func testAuthenticateWithoutSigners() async throws {
        let challenge = try challengeEntries()
        challengeMock = try challengeMock(challenge)

        let webAuth = try await webAuthFromToml()
        let jwtResult = await webAuth.jwtToken(forContractAccount: contractId, signers: [])

        assertIsMockedToken(jwtResult)
        try assertSubmitted([challenge[0], unsigned(challenge[1], expirationLedger: latestLedger + 10)])
    }

    /// docs/sep/sep-45.md, "Local signing"
    func testSignForClientDomainWithKeyPair() async throws {
        let clientDomainKeyPair = try KeyPair(secretSeed: clientDomainSecretSeed)
        let challenge = try challengeEntries(clientDomainAccountId: clientDomainKeyPair.accountId)
        challengeMock = try challengeMock(challenge)

        let signer = try KeyPair(secretSeed: signerSecretSeed)
        let webAuth = try await webAuthFromToml()
        let jwtResult = await webAuth.jwtToken(
            forContractAccount: contractId,
            signers: [signer],
            homeDomain: anchorHost,
            clientDomain: walletHost,
            clientDomainAccountKeyPair: clientDomainKeyPair
        )

        assertIsMockedToken(jwtResult)
        try assertSubmitted([
            challenge[0],
            signed(challenge[1], by: signer, expirationLedger: latestLedger + 10),
            signed(challenge[2], by: clientDomainKeyPair, expirationLedger: latestLedger + 10),
        ], clientDomain: walletHost)
    }

    /// docs/sep/sep-45.md, "Remote signing via callback"
    func testSignForClientDomainOnRemoteServer() async throws {
        let clientDomainKeyPair = try KeyPair(secretSeed: clientDomainSecretSeed)
        let challenge = try challengeEntries(clientDomainAccountId: clientDomainKeyPair.accountId)
        challengeMock = try challengeMock(challenge)
        walletTomlMock = EndpointMock(host: walletHost, path: "/.well-known/stellar.toml",
                                      body: "SIGNING_KEY=\"\(clientDomainKeyPair.accountId)\"")
        let signedDomainEntry = try signed(challenge[2], by: clientDomainKeyPair, expirationLedger: latestLedger + 10)
        signingServerMock = EndpointMock(
            method: "POST", host: "your-signing-server.com", path: "/sign-sep-45",
            body: #"{"authorization_entry": "\#(try XCTUnwrap(signedDomainEntry.xdrEncoded))"}"#)

        let signer = try KeyPair(secretSeed: signerSecretSeed)
        let signingCallback: (SorobanAuthorizationEntryXDR) async throws -> SorobanAuthorizationEntryXDR = { entry in
            let encodedBytes = try XDREncoder.encode(entry)
            let entryXdr = Data(encodedBytes).base64EncodedString()

            var request = URLRequest(url: try XCTUnwrap(URL(string: "https://your-signing-server.com/sign-sep-45")))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer YOUR_TOKEN", forHTTPHeaderField: "Authorization")
            request.httpBody = try JSONSerialization.data(withJSONObject: [
                "authorization_entry": entryXdr,
                "network_passphrase": Network.testnet.passphrase,
            ])

            let (data, _) = try await URLSession.shared.data(for: request)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let signedXdr = try XCTUnwrap(json["authorization_entry"] as? String)
            let decoder = XDRDecoder(data: try XCTUnwrap(Data(base64Encoded: signedXdr)))
            return try SorobanAuthorizationEntryXDR(from: decoder)
        }
        let webAuth = try await webAuthFromToml()
        let jwtResult = await webAuth.jwtToken(
            forContractAccount: contractId,
            signers: [signer],
            clientDomain: walletHost,
            clientDomainSigningCallback: signingCallback
        )

        assertIsMockedToken(jwtResult)
        XCTAssertEqual(walletTomlMock.requests.count, 1)
        let unsignedDomainEntry = try unsigned(challenge[2], expirationLedger: latestLedger + 10)
        let signingRequest = try signingServerMock.singleRequest()
        XCTAssertEqual(try signingRequest.jsonFields(), [
            "authorization_entry": try XCTUnwrap(unsignedDomainEntry.xdrEncoded),
            "network_passphrase": Network.testnet.passphrase,
        ])
        XCTAssertEqual(signingRequest.authorization, "Bearer YOUR_TOKEN")
        try assertSubmitted([
            challenge[0],
            signed(challenge[1], by: signer, expirationLedger: latestLedger + 10),
            signedDomainEntry,
        ], clientDomain: walletHost)
    }

    /// docs/sep/sep-45.md, "Step-by-step authentication"
    func testAuthenticateStepByStep() async throws {
        let challenge = try challengeEntries()
        challengeMock = try challengeMock(challenge)

        let signerKeyPair = try KeyPair(secretSeed: signerSecretSeed)
        let webAuth = try await webAuthFromToml()

        let challengeResponse = await webAuth.getChallenge(forContractAccount: contractId, homeDomain: anchorHost)
        guard case .success(let response) = challengeResponse else { return XCTFail("\(challengeResponse)") }
        let authEntries = try webAuth.decodeAuthorizationEntries(base64Xdr: response.authorizationEntries)
        try webAuth.validateChallenge(authEntries: authEntries, clientAccountId: contractId, homeDomain: anchorHost)

        let sorobanServer = SorobanServer(endpoint: "https://soroban-testnet.stellar.org")
        let latestLedgerResponse = await sorobanServer.getLatestLedger()
        guard case .success(let latestLedger) = latestLedgerResponse else { return XCTFail("\(latestLedgerResponse)") }
        let expirationLedger = latestLedger.sequence + 10

        let signedEntries = try await webAuth.signAuthorizationEntries(
            authEntries: authEntries,
            clientAccountId: contractId,
            signers: [signerKeyPair],
            signatureExpirationLedger: expirationLedger,
            clientDomainKeyPair: nil,
            clientDomainAccountId: nil,
            clientDomainSigningCallback: nil
        )
        let submitResult = await webAuth.sendSignedChallenge(signedEntries: signedEntries)

        guard case .success(let jwtToken) = submitResult else { return XCTFail("\(submitResult)") }
        XCTAssertEqual(jwtToken, mockedToken)
        try assertSubmitted([
            challenge[0], signed(challenge[1], by: signerKeyPair, expirationLedger: self.latestLedger + 10),
        ])
    }

    /// docs/sep/sep-45.md, "Request format configuration"
    func testSubmitAsJson() async throws {
        let challenge = try challengeEntries()
        challengeMock = try challengeMock(challenge)

        let signer = try KeyPair(secretSeed: signerSecretSeed)
        let webAuth = try await webAuthFromToml()
        webAuth.useFormUrlEncoded = false
        let jwtResult = await webAuth.jwtToken(forContractAccount: contractId, signers: [signer])

        assertIsMockedToken(jwtResult)
        try assertRequestedChallenge()
        let request = try tokenMock.singleRequest()
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(try request.jsonFields(), ["authorization_entries": try encodeAuthEntries([
            challenge[0], signed(challenge[1], by: signer, expirationLedger: latestLedger + 10),
        ])])
    }

    /// docs/sep/sep-45.md, "Error handling"
    func testRefuseInvalidChallenges() async throws {
        let otherContractId = "CA3D5KRYM6CB7OWQ6TWYRR3Z4T7GNZLKERYNZGGA5SOAOPIFY6YQGAXE"
        let subInvocation = try buildInvocation(contractId: otherContractId, functionName: "transfer", argsMap: .void)
        let valid = try challengeEntries()
        let testnet = Network.testnet.passphrase
        let challenges = [
            (try challengeEntries(webAuthContractId: otherContractId), testnet,
             "Security error: contract address mismatch. Expected \(webAuthContractId), got \(otherContractId)"),
            (try challengeEntries(subInvocations: [subInvocation]), testnet,
             "Security error: sub-invocations detected. Report to anchor."),
            (try challengeEntries(serverSigner: KeyPair(secretSeed: signerSecretSeed)), testnet,
             "Security error: invalid server signature"),
            (valid, Network.public.passphrase,
             "Configuration error: network passphrase mismatch. "
                + "Expected \(testnet), got \(Network.public.passphrase)"),
            (try challengeEntries(functionName: "transfer"), testnet,
             "Invalid challenge: wrong function name: transfer"),
            ([valid[1]], testnet, "Invalid challenge: missing server entry"),
            ([valid[0]], testnet, "Invalid challenge: missing client entry"),
        ]

        let signer = try KeyPair(secretSeed: signerSecretSeed)
        let webAuth = try await webAuthFromToml()
        for (entries, networkPassphrase, expectedText) in challenges {
            challengeMock = try challengeMock(entries, networkPassphrase: networkPassphrase)
            let jwtResult = await webAuth.jwtToken(forContractAccount: contractId, signers: [signer])
            XCTAssertEqual(errorText(jwtResult), expectedText)
            try assertRequestedChallenge(latestLedgerRequests: 0)
        }
        XCTAssertEqual(tokenMock.requests.count, 0)
    }

    /// docs/sep/sep-45.md, "Error handling"
    func testHandleServerTimeout() async throws {
        let challenge = try challengeEntries()
        challengeMock = try challengeMock(challenge)
        tokenMock = EndpointMock(method: "POST", host: anchorHost, path: "/auth/sep45", statusCode: 504, body: "")

        let signer = try KeyPair(secretSeed: signerSecretSeed)
        let webAuth = try await webAuthFromToml()
        let jwtResult = await webAuth.jwtToken(forContractAccount: contractId, signers: [signer])

        XCTAssertEqual(errorText(jwtResult), "Server timeout - please try again")
        try assertSubmitted([challenge[0], signed(challenge[1], by: signer, expirationLedger: latestLedger + 10)])
    }

    // MARK: - Helpers

    private func webAuthFromToml() async throws -> WebAuthForContracts {
        let authResult = await WebAuthForContracts.from(domain: anchorHost, network: Network.testnet)
        guard case .success(let webAuth) = authResult else {
            throw StellarSDKError.invalidArgument(message: "Could not initialize contract authentication: \(authResult)")
        }
        XCTAssertEqual(tomlMock.requests.count, 1)
        return webAuth
    }

    private func assertIsMockedToken(_ result: GetContractJWTTokenResponseEnum,
                                     file: StaticString = #filePath, line: UInt = #line) {
        guard case .success(let jwtToken) = result else { return XCTFail("\(result)", file: file, line: line) }
        XCTAssertEqual(jwtToken, mockedToken, file: file, line: line)
    }

    /// Checks that the anchor received `entries` for each of the `times` challenges it was asked for.
    private func assertSubmitted(_ entries: [SorobanAuthorizationEntryXDR], clientDomain: String? = nil,
                                 times: Int = 1, latestLedgerRequests: Int = 1,
                                 file: StaticString = #filePath, line: UInt = #line) throws {
        try assertRequestedChallenge(clientDomain: clientDomain, times: times,
                                     latestLedgerRequests: latestLedgerRequests, file: file, line: line)
        let fields = ["authorization_entries": try encodeAuthEntries(entries)]
        XCTAssertEqual(try tokenMock.requests.map { try $0.formFields(file: file, line: line) },
                       Array(repeating: fields, count: times), file: file, line: line)
    }

    /// Checks that the anchor was asked `times` times for a challenge of the contract account, and the
    /// default RPC server `latestLedgerRequests` times for the latest ledger.
    private func assertRequestedChallenge(clientDomain: String? = nil, times: Int = 1, latestLedgerRequests: Int = 1,
                                          file: StaticString = #filePath, line: UInt = #line) throws {
        var query = ["account": contractId, "home_domain": anchorHost]
        query["client_domain"] = clientDomain
        XCTAssertEqual(try challengeMock.requests.map { try $0.queryFields(file: file, line: line) },
                       Array(repeating: query, count: times), file: file, line: line)
        XCTAssertEqual(try rpcMock.requests.map { try $0.jsonFields()["method"] as? String },
                       Array(repeating: "getLatestLedger", count: latestLedgerRequests), file: file, line: line)
    }

    /// The text the page's `switch` prints for a failure; nil for a success.
    private func errorText(_ result: GetContractJWTTokenResponseEnum) -> String? {
        guard case .failure(let error) = result else { return nil }
        switch error {
        case .validationError(.invalidContractAddress(let expected, let received)):
            return "Security error: contract address mismatch. Expected \(expected), got \(received)"
        case .validationError(.subInvocationsFound):
            return "Security error: sub-invocations detected. Report to anchor."
        case .validationError(.invalidServerSignature):
            return "Security error: invalid server signature"
        case .validationError(.invalidNetworkPassphrase(let expected, let received)):
            return "Configuration error: network passphrase mismatch. Expected \(expected), got \(received)"
        case .validationError(.invalidFunctionName(_, let received)):
            return "Invalid challenge: wrong function name: \(received)"
        case .validationError(.missingServerEntry):
            return "Invalid challenge: missing server entry"
        case .validationError(.missingClientEntry):
            return "Invalid challenge: missing client entry"
        case .submitChallengeTimeout:
            return "Server timeout - please try again"
        default:
            return "\(error)"
        }
    }

    /// `entry` with the expiration ledger and the signature that the wallet has to submit.
    private func signed(_ entry: SorobanAuthorizationEntryXDR, by signer: KeyPair,
                        expirationLedger: UInt32) throws -> SorobanAuthorizationEntryXDR {
        var entry = entry
        try entry.sign(signer: signer, network: .testnet, signatureExpirationLedger: expirationLedger)
        return entry
    }

    /// `entry` with the expiration ledger and without a signature.
    private func unsigned(_ entry: SorobanAuthorizationEntryXDR,
                          expirationLedger: UInt32) throws -> SorobanAuthorizationEntryXDR {
        var entry = entry
        var credentials = try XCTUnwrap(entry.credentials.addressCredentials)
        credentials.signatureExpirationLedger = expirationLedger
        entry.credentials = .address(credentials)
        return entry
    }

    // MARK: - Answers of the servers

    /// The entries of a challenge: the server's, signed, the contract account's and, with a client
    /// domain, the entry of its account.
    private func challengeEntries(
        webAuthContractId: String? = nil,
        functionName: String = "web_auth_verify",
        subInvocations: [SorobanAuthorizedInvocationXDR] = [],
        serverSigner: KeyPair? = nil,
        clientDomainAccountId: String? = nil
    ) throws -> [SorobanAuthorizationEntryXDR] {
        let argsMap = buildArgsMap(
            account: contractId, homeDomain: anchorHost, webAuthDomain: anchorHost,
            webAuthDomainAccount: serverSigningKey, nonce: "challenge-nonce",
            clientDomain: clientDomainAccountId == nil ? nil : walletHost, clientDomainAccount: clientDomainAccountId)
        let serverSigner = try serverSigner ?? KeyPair(secretSeed: serverSecretSeed)
        let addresses = [serverSigningKey, contractId] + [clientDomainAccountId].compactMap { $0 }
        return try addresses.enumerated().map { index, address in
            try buildAuthEntry(
                credentialsAddress: address, contractId: webAuthContractId ?? self.webAuthContractId,
                functionName: functionName, argsMap: argsMap, nonce: Int64(index), expirationLedger: 0,
                signWith: address == serverSigningKey ? serverSigner : nil, subInvocations: subInvocations)
        }
    }

    private func challengeMock(_ entries: [SorobanAuthorizationEntryXDR],
                               networkPassphrase: String = Network.testnet.passphrase) throws -> EndpointMock {
        EndpointMock(host: anchorHost, path: "/auth/sep45", body: """
        {"authorization_entries": "\(try encodeAuthEntries(entries))", "network_passphrase": "\(networkPassphrase)"}
        """)
    }

    private func rpcMock(host: String) -> EndpointMock {
        EndpointMock(method: "POST", host: host, path: "", body: """
        {"jsonrpc": "2.0", "id": 1, "result": {"id": "ledger-hash", "protocolVersion": 27, "sequence": \(latestLedger)}}
        """)
    }
}
