//
//  WebAuthForContractsUnitTests.swift
//  stellarsdk
//
//  Created by Soneso on 04/02/2026.
//  Copyright © 2026 Soneso. All rights reserved.
//

import XCTest
@testable import stellarsdk

final class WebAuthForContractsUnitTests: XCTestCase {

    // MARK: - Test Constants

    let serverDomain = "auth.stellar.org"
    let authEndpoint = "http://auth.stellar.org/auth"
    let failureDomain = "fail.stellar.org"

    // Server keys
    let serverPublicKey = "GBWMCCC3NHSKLAOJDBKKYW7SSH2PFTTNVFKWSGLWGDLEBKLOVP5JLBBP"
    let serverPrivateKey = "SAWDHXQG6ROJSU4QGCW7NSTYFHPTPIVC2NC7QKVTO7PZCSO2WEBGM54W"

    // Valid web auth contract ID (must start with C)
    let webAuthContractId = "CDZJIDQW5WTPAZ64PGIJGVEIDNK72LL3LKUZWG3G6GWXYQKI2JNIVFNV"

    // Client contract ID
    let validClientContractId = "CDZJIDQW5WTPAZ64PGIJGVEIDNK72LL3LKUZWG3G6GWXYQKI2JNIVFNV"

    // Client domain keys
    let clientDomainPublicKey = "GAIWNNJMDNZTSKEIWBZIERE3WCRIW2LCA3PK3GRX2K7DGWDA7Z5MVUZN"
    let clientDomainPrivateKey = "SBXFU2EMT2Y3IRGN2MSXIBIAXEPT77PYKN5HHQSDBLNCT7OCYYBA3G4L"
    let clientDomain = "wallet.stellar.org"

    // Mock instances
    var tomlServerMock: WebAuthForContractsTomlUnitMock!
    var tomlFailServerMock: WebAuthForContractsTomlFailUnitMock!
    var clientDomainTomlMock: WebAuthForContractsTomlUnitMock!
    var challengeServerMock: WebAuthForContractsChallengUnitMock!
    var sendChallengeServerMock: WebAuthForContractsSendChallengeUnitMock!
    /// The website of the Soroban documentation, which is no RPC server.
    var websiteMock: WebAuthForContractsLatestLedgerUnitMock!
    var rpcMock: WebAuthForContractsLatestLedgerUnitMock!

    // MARK: - Setup and Teardown

    override func setUp() {
        super.setUp()

        URLProtocol.registerClass(ServerMock.self)

        let serverKeyPair = try! KeyPair(secretSeed: serverPrivateKey)

        tomlServerMock = WebAuthForContractsTomlUnitMock(
            address: serverDomain,
            serverSigningKey: serverPublicKey,
            authServer: authEndpoint,
            webAuthContractId: webAuthContractId
        )

        tomlFailServerMock = WebAuthForContractsTomlFailUnitMock(address: failureDomain)

        clientDomainTomlMock = WebAuthForContractsTomlUnitMock(
            address: clientDomain,
            serverSigningKey: clientDomainPublicKey,
            authServer: authEndpoint,
            webAuthContractId: webAuthContractId
        )

        challengeServerMock = WebAuthForContractsChallengUnitMock(
            address: serverDomain,
            serverKeyPair: serverKeyPair,
            webAuthContractId: webAuthContractId,
            domain: serverDomain
        )

        sendChallengeServerMock = WebAuthForContractsSendChallengeUnitMock(address: serverDomain)
        websiteMock = WebAuthForContractsLatestLedgerUnitMock(address: "soroban.stellar.org", sequence: 5000)
        rpcMock = WebAuthForContractsLatestLedgerUnitMock(address: "sep45-rpc.mock", sequence: 6000)
    }

    override func tearDown() {
        ServerMock.removeAll()
        super.tearDown()
    }

    // MARK: - Initialization Tests

    func testInitWithValidParameters() throws {
        let webAuth = try WebAuthForContracts(
            authEndpoint: authEndpoint,
            webAuthContractId: webAuthContractId,
            serverSigningKey: serverPublicKey,
            serverHomeDomain: serverDomain,
            network: .testnet
        )

        XCTAssertEqual(webAuth.authEndpoint, authEndpoint)
        XCTAssertEqual(webAuth.webAuthContractId, webAuthContractId)
        XCTAssertEqual(webAuth.serverSigningKey, serverPublicKey)
        XCTAssertEqual(webAuth.serverHomeDomain, serverDomain)
    }

    func testInitWithInvalidContractId() {
        XCTAssertThrowsError(try WebAuthForContracts(
            authEndpoint: authEndpoint,
            webAuthContractId: "GABC...", // Invalid - not a contract ID
            serverSigningKey: serverPublicKey,
            serverHomeDomain: serverDomain,
            network: .testnet
        )) { error in
            guard case WebAuthForContractsError.invalidWebAuthContractId = error else {
                XCTFail("Expected invalidWebAuthContractId error")
                return
            }
        }
    }

    func testInitWithInvalidServerSigningKey() {
        XCTAssertThrowsError(try WebAuthForContracts(
            authEndpoint: authEndpoint,
            webAuthContractId: webAuthContractId,
            serverSigningKey: "CABC...", // Invalid - not a G address
            serverHomeDomain: serverDomain,
            network: .testnet
        )) { error in
            guard case WebAuthForContractsError.invalidServerSigningKey = error else {
                XCTFail("Expected invalidServerSigningKey error")
                return
            }
        }
    }

    func testInitWithInvalidAuthEndpoint() {
        XCTAssertThrowsError(try WebAuthForContracts(
            authEndpoint: "not-a-valid-url",
            webAuthContractId: webAuthContractId,
            serverSigningKey: serverPublicKey,
            serverHomeDomain: serverDomain,
            network: .testnet
        )) { error in
            guard case WebAuthForContractsError.invalidAuthEndpoint = error else {
                XCTFail("Expected invalidAuthEndpoint error")
                return
            }
        }
    }

    func testInitWithEmptyServerHomeDomain() {
        XCTAssertThrowsError(try WebAuthForContracts(
            authEndpoint: authEndpoint,
            webAuthContractId: webAuthContractId,
            serverSigningKey: serverPublicKey,
            serverHomeDomain: "   ",
            network: .testnet
        )) { error in
            guard case WebAuthForContractsError.emptyServerHomeDomain = error else {
                XCTFail("Expected emptyServerHomeDomain error")
                return
            }
        }
    }

    func testInitWithCustomSorobanRpcUrl() throws {
        let customRpcUrl = "https://custom-rpc.stellar.org"
        let webAuth = try WebAuthForContracts(
            authEndpoint: authEndpoint,
            webAuthContractId: webAuthContractId,
            serverSigningKey: serverPublicKey,
            serverHomeDomain: serverDomain,
            network: .testnet,
            sorobanRpcUrl: customRpcUrl
        )

        XCTAssertEqual(webAuth.sorobanRpcUrl, customRpcUrl)
    }

    // MARK: - From Domain Tests

    func testFromDomainSuccess() async {
        let result = await WebAuthForContracts.from(
            domain: serverDomain,
            network: .testnet
        )

        switch result {
        case .success(let webAuth):
            XCTAssertEqual(webAuth.serverHomeDomain, serverDomain)
            XCTAssertEqual(webAuth.serverSigningKey, serverPublicKey)
            XCTAssertEqual(webAuth.webAuthContractId, webAuthContractId)
        case .failure(let error):
            XCTFail("Expected success, got error: \(error)")
        }
    }

    func testFromDomainFailureInvalidToml() async {
        let result = await WebAuthForContracts.from(
            domain: failureDomain,
            network: .testnet
        )

        switch result {
        case .success:
            XCTFail("Expected failure")
        case .failure(let error):
            // Could be invalidToml or noAuthEndpoint depending on mock
            switch error {
            case .invalidToml, .noAuthEndpoint, .noWebAuthContractId, .noSigningKey:
                return // Expected
            default:
                XCTFail("Unexpected error type: \(error)")
            }
        }
    }

    // MARK: - JWT Token Request Tests with Invalid Client Account

    func testJwtTokenWithInvalidClientAccountId() async throws {
        let webAuth = try WebAuthForContracts(
            authEndpoint: authEndpoint,
            webAuthContractId: webAuthContractId,
            serverSigningKey: serverPublicKey,
            serverHomeDomain: serverDomain,
            network: .testnet
        )

        // Using a G address instead of C address
        let result = await webAuth.jwtToken(
            forContractAccount: "GBWMCCC3NHSKLAOJDBKKYW7SSH2PFTTNVFKWSGLWGDLEBKLOVP5JLBBP",
            signers: []
        )

        switch result {
        case .success:
            XCTFail("Expected failure for invalid client account ID")
        case .failure(let error):
            if case .parsingError(let message) = error {
                XCTAssertTrue(message.contains("contract address"))
            } else {
                XCTFail("Expected parsingError for invalid client account ID")
            }
        }
    }

    // MARK: - Response Parsing Tests

    func testContractChallengeResponseDecodingSnakeCase() throws {
        let json = """
        {
            "authorization_entries": "AAAAB...",
            "network_passphrase": "Test SDF Network ; September 2015"
        }
        """.data(using: .utf8)!

        let response = try JSONDecoder().decode(ContractChallengeResponse.self, from: json)

        XCTAssertEqual(response.authorizationEntries, "AAAAB...")
        XCTAssertEqual(response.networkPassphrase, "Test SDF Network ; September 2015")
    }

    func testContractChallengeResponseDecodingCamelCase() throws {
        let json = """
        {
            "authorizationEntries": "AAAAB...",
            "networkPassphrase": "Test SDF Network ; September 2015"
        }
        """.data(using: .utf8)!

        let response = try JSONDecoder().decode(ContractChallengeResponse.self, from: json)

        XCTAssertEqual(response.authorizationEntries, "AAAAB...")
        XCTAssertEqual(response.networkPassphrase, "Test SDF Network ; September 2015")
    }

    func testContractChallengeResponseDecodingWithoutNetworkPassphrase() throws {
        let json = """
        {
            "authorization_entries": "AAAAB..."
        }
        """.data(using: .utf8)!

        let response = try JSONDecoder().decode(ContractChallengeResponse.self, from: json)

        XCTAssertEqual(response.authorizationEntries, "AAAAB...")
        XCTAssertNil(response.networkPassphrase)
    }

    func testContractChallengeResponseDecodingMissingEntries() {
        let json = """
        {
            "network_passphrase": "Test SDF Network ; September 2015"
        }
        """.data(using: .utf8)!

        XCTAssertThrowsError(try JSONDecoder().decode(ContractChallengeResponse.self, from: json))
    }

    // MARK: - Error Enum Tests

    func testContractChallengeValidationErrorDescription() {
        let errors: [ContractChallengeValidationError] = [
            .invalidContractAddress(expected: "C123", received: "C456"),
            .invalidFunctionName(expected: "web_auth_verify", received: "other"),
            .subInvocationsFound,
            .invalidHomeDomain(expected: "example.com", received: "other.com"),
            .invalidWebAuthDomain(expected: "auth.example.com", received: "other.auth.com"),
            .invalidAccount(expected: "C123", received: "C456"),
            .invalidNonce(message: "Nonce mismatch"),
            .invalidServerSignature,
            .missingServerEntry,
            .missingClientEntry,
            .invalidArgs(message: "Invalid arguments"),
            .invalidNetworkPassphrase(expected: "Test", received: "Public"),
            .invalidClientDomainAccount(expected: "G123", received: "G456")
        ]

        // Verify all error cases exist and can be created
        XCTAssertEqual(errors.count, 13)
    }

    func testWebAuthForContractsErrorDescription() {
        let errors: [WebAuthForContractsError] = [
            .invalidDomain,
            .invalidToml,
            .noAuthEndpoint,
            .noWebAuthContractId,
            .noSigningKey,
            .invalidWebAuthContractId(message: "Invalid"),
            .invalidServerSigningKey(message: "Invalid"),
            .invalidAuthEndpoint(message: "Invalid"),
            .emptyServerHomeDomain,
            .invalidClientAccountId(message: "Invalid"),
            .missingClientDomainSigningCallback
        ]

        // Verify all error cases exist and can be created
        XCTAssertEqual(errors.count, 11)
    }

    func testGetContractJWTTokenErrorDescription() {
        let mockError = NSError(domain: "test", code: 0)
        let errors: [GetContractJWTTokenError] = [
            .requestError(error: mockError),
            .challengeRequestError(message: "Failed"),
            .submitChallengeError(message: "Failed"),
            .submitChallengeTimeout,
            .submitChallengeUnknownResponse(statusCode: 500),
            .parsingError(message: "Parse failed"),
            .validationError(error: .invalidServerSignature),
            .signingError(message: "Sign failed")
        ]

        // Verify all error cases exist and can be created
        XCTAssertEqual(errors.count, 8)
    }

    // MARK: - Properties Tests

    func testUseFormUrlEncodedDefault() throws {
        let webAuth = try WebAuthForContracts(
            authEndpoint: authEndpoint,
            webAuthContractId: webAuthContractId,
            serverSigningKey: serverPublicKey,
            serverHomeDomain: serverDomain,
            network: .testnet
        )

        XCTAssertTrue(webAuth.useFormUrlEncoded, "useFormUrlEncoded should default to true")
    }

    func testUseFormUrlEncodedCanBeChanged() throws {
        let webAuth = try WebAuthForContracts(
            authEndpoint: authEndpoint,
            webAuthContractId: webAuthContractId,
            serverSigningKey: serverPublicKey,
            serverHomeDomain: serverDomain,
            network: .testnet
        )

        webAuth.useFormUrlEncoded = false
        XCTAssertFalse(webAuth.useFormUrlEncoded)
    }

    func testSorobanRpcUrlDefaultsBasedOnNetwork() throws {
        let testnetWebAuth = try WebAuthForContracts(
            authEndpoint: authEndpoint,
            webAuthContractId: webAuthContractId,
            serverSigningKey: serverPublicKey,
            serverHomeDomain: serverDomain,
            network: .testnet
        )

        XCTAssertEqual(testnetWebAuth.sorobanRpcUrl, "https://soroban-testnet.stellar.org")

        for network in [Network.public, .futurenet] {
            XCTAssertNil(try makeWebAuth(network: network).sorobanRpcUrl, network.passphrase)
        }
    }

    // MARK: - Signature Expiration Ledger Tests

    /// A client for `network` without a Soroban RPC URL of its own, which submits challenges as JSON.
    private func makeWebAuth(network: Network) throws -> WebAuthForContracts {
        let webAuth = try WebAuthForContracts(
            authEndpoint: authEndpoint,
            webAuthContractId: webAuthContractId,
            serverSigningKey: serverPublicKey,
            serverHomeDomain: serverDomain,
            network: network
        )
        webAuth.useFormUrlEncoded = false
        return webAuth
    }

    /// The entry of `address` in the one signed challenge the auth server received.
    private func submittedEntry(of address: String, _ webAuth: WebAuthForContracts) throws -> SorobanAuthorizationEntryXDR {
        XCTAssertEqual(sendChallengeServerMock.requestBodies.count, 1)
        let body = try XCTUnwrap(sendChallengeServerMock.requestBodies.first)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: String])
        let entries = try webAuth.decodeAuthorizationEntries(base64Xdr: try XCTUnwrap(json["authorization_entries"]))
        return try XCTUnwrap(entries.first { (try? $0.credentials.addressCredentials?.address.toStrKey()) == address })
    }

    /// The credentials of `address` in the one signed challenge the auth server received.
    private func submittedCredentials(of address: String, _ webAuth: WebAuthForContracts) throws -> SorobanAddressCredentialsXDR {
        return try XCTUnwrap(submittedEntry(of: address, webAuth).credentials.addressCredentials)
    }

    /// A client for the public network without a Soroban RPC URL, whose auth server sets the
    /// expiration ledger 8888 in the client's entry.
    private func makePublicWebAuthWithClientExpirationLedger() throws -> WebAuthForContracts {
        challengeServerMock.network = .public
        challengeServerMock.clientExpirationLedger = 8888
        return try makeWebAuth(network: .public)
    }

    /// Asserts that the login failed for want of a Soroban RPC URL and submitted nothing.
    private func assertRefusedWithoutSorobanRpcUrl(_ result: GetContractJWTTokenResponseEnum, file: StaticString = #filePath, line: UInt = #line) {
        guard case .failure(.parsingError(let message)) = result else {
            return XCTFail("expected parsingError, got \(result)", file: file, line: line)
        }
        XCTAssertEqual(message, "No Soroban RPC URL to read the latest ledger from. Set sorobanRpcUrl, or pass signatureExpirationLedger.", file: file, line: line)
        XCTAssertEqual(sendChallengeServerMock.requestBodies.count, 0, file: file, line: line)
    }

    private func assertSuccess(_ result: GetContractJWTTokenResponseEnum, file: StaticString = #filePath, line: UInt = #line) {
        guard case .success(let jwtToken) = result else {
            return XCTFail("expected a token, got \(result)", file: file, line: line)
        }
        XCTAssertFalse(jwtToken.isEmpty, file: file, line: line)
    }

    func testJwtTokenWithoutSorobanRpcUrlNamesBothWaysOut() async throws {
        let signer = try KeyPair.generateRandomKeyPair()

        for network in [Network.public, .futurenet] {
            challengeServerMock.network = network

            let webAuth = try makeWebAuth(network: network)
            XCTAssertNil(webAuth.sorobanRpcUrl, network.passphrase)

            for signers in [[signer], []] {
                let result = await webAuth.jwtToken(forContractAccount: validClientContractId, signers: signers)

                guard case .failure(.parsingError(let message)) = result else {
                    XCTFail("expected parsingError on \(network.passphrase) with \(signers.count) signers, got \(result)")
                    continue
                }
                XCTAssertEqual(message, "No Soroban RPC URL to read the latest ledger from. Set sorobanRpcUrl, or pass signatureExpirationLedger.")
            }
        }
        XCTAssertEqual(websiteMock.requestedMethods, [])
        XCTAssertEqual(sendChallengeServerMock.requestBodies.count, 0)
    }

    func testJwtTokenWithExplicitExpirationLedgerNeedsNoSorobanRpcUrl() async throws {
        challengeServerMock.network = .public
        let webAuth = try makeWebAuth(network: .public)

        assertSuccess(await webAuth.jwtToken(forContractAccount: validClientContractId,
                                             signers: [try KeyPair.generateRandomKeyPair()],
                                             signatureExpirationLedger: 7777))

        let entry = try submittedCredentials(of: validClientContractId, webAuth)
        XCTAssertEqual(entry.signatureExpirationLedger, 7777)
        XCTAssertTrue(SorobanAuthorizationEntryXDR.carriesSignature(entry.signature))
        XCTAssertEqual(websiteMock.requestedMethods, [])
    }

    func testJwtTokenWithoutSignersAndWithExplicitExpirationLedgerNeedsNoSorobanRpcUrl() async throws {
        challengeServerMock.network = .public
        let webAuth = try makeWebAuth(network: .public)

        assertSuccess(await webAuth.jwtToken(forContractAccount: validClientContractId,
                                             signers: [],
                                             signatureExpirationLedger: 7777))

        let entry = try submittedCredentials(of: validClientContractId, webAuth)
        XCTAssertEqual(entry.signatureExpirationLedger, 7777)
        XCTAssertFalse(SorobanAuthorizationEntryXDR.carriesSignature(entry.signature))
        XCTAssertEqual(websiteMock.requestedMethods, [])
    }

    func testJwtTokenWithoutSignersAndSorobanRpcUrlKeepsTheExpirationLedgerOfTheServer() async throws {
        let webAuth = try makePublicWebAuthWithClientExpirationLedger()

        assertSuccess(await webAuth.jwtToken(forContractAccount: validClientContractId, signers: []))

        let entry = try submittedCredentials(of: validClientContractId, webAuth)
        XCTAssertEqual(entry.signatureExpirationLedger, 8888)
        XCTAssertFalse(SorobanAuthorizationEntryXDR.carriesSignature(entry.signature))
        XCTAssertEqual(rpcMock.requestedMethods, [])
        XCTAssertEqual(websiteMock.requestedMethods, [])
    }

    func testJwtTokenWithoutSignersAndSorobanRpcUrlSignsTheClientDomainEntryForTheExpirationLedgerOfTheServer() async throws {
        challengeServerMock.clientDomainAccount = clientDomainPublicKey
        challengeServerMock.clientDomainExpirationLedger = 9999
        let webAuth = try makePublicWebAuthWithClientExpirationLedger()
        let clientDomainSigner = try KeyPair(secretSeed: clientDomainPrivateKey)

        assertSuccess(await webAuth.jwtToken(forContractAccount: validClientContractId,
                                             signers: [],
                                             clientDomain: clientDomain,
                                             clientDomainAccountKeyPair: clientDomainSigner))

        XCTAssertEqual(try submittedCredentials(of: validClientContractId, webAuth).signatureExpirationLedger, 8888)
        let clientDomainEntry = try submittedEntry(of: clientDomainPublicKey, webAuth)
        var unsignedCredentials = try XCTUnwrap(clientDomainEntry.credentials.addressCredentials)
        XCTAssertEqual(unsignedCredentials.signatureExpirationLedger, 9999)
        // Ed25519 signatures are deterministic: signing the submitted entry anew gives its signature.
        unsignedCredentials.signature = .vec([])
        var expectedEntry = clientDomainEntry
        expectedEntry.credentials = try clientDomainEntry.credentials.withAddressCredentials(unsignedCredentials)
        try expectedEntry.sign(signer: clientDomainSigner, network: .public)
        XCTAssertEqual(try XCTUnwrap(clientDomainEntry.xdrEncoded), try XCTUnwrap(expectedEntry.xdrEncoded))
        XCTAssertEqual(rpcMock.requestedMethods, [])
        XCTAssertEqual(websiteMock.requestedMethods, [])
    }

    func testJwtTokenWithoutSignersAndSorobanRpcUrlFailsWhenTheClientDomainEntryHasNoExpirationLedger() async throws {
        challengeServerMock.clientDomainAccount = clientDomainPublicKey
        let webAuth = try makePublicWebAuthWithClientExpirationLedger()

        let result = await webAuth.jwtToken(forContractAccount: validClientContractId,
                                            signers: [],
                                            clientDomain: clientDomain,
                                            clientDomainAccountKeyPair: try KeyPair(secretSeed: clientDomainPrivateKey))

        assertRefusedWithoutSorobanRpcUrl(result)
    }

    func testJwtTokenWithSignersNeedsASorobanRpcUrlAlsoWithAnExpirationLedgerOfTheServer() async throws {
        let webAuth = try makePublicWebAuthWithClientExpirationLedger()

        assertRefusedWithoutSorobanRpcUrl(await webAuth.jwtToken(forContractAccount: validClientContractId,
                                                                 signers: [try KeyPair.generateRandomKeyPair()]))
    }

    func testJwtTokenWithoutSignersExpiresAfterTheLatestLedger() async throws {
        try await assertLoginWithoutSignersExpiresAfterTheLatestLedger()
    }

    func testJwtTokenWithoutSignersReplacesTheExpirationLedgerOfTheServer() async throws {
        challengeServerMock.clientExpirationLedger = 8888
        try await assertLoginWithoutSignersExpiresAfterTheLatestLedger()
    }

    private func assertLoginWithoutSignersExpiresAfterTheLatestLedger() async throws {
        let webAuth = try makeWebAuth(network: .testnet)
        webAuth.sorobanRpcUrl = "https://sep45-rpc.mock"

        assertSuccess(await webAuth.jwtToken(forContractAccount: validClientContractId, signers: []))

        let entry = try submittedCredentials(of: validClientContractId, webAuth)
        XCTAssertEqual(entry.signatureExpirationLedger, 6010)
        XCTAssertFalse(SorobanAuthorizationEntryXDR.carriesSignature(entry.signature))
        XCTAssertEqual(rpcMock.requestedMethods, ["getLatestLedger"])
    }

    func testJwtTokenWithoutSignersStampsTheEntryOfARemotelySignedClientDomain() async throws {
        challengeServerMock.clientDomainAccount = clientDomainPublicKey
        let webAuth = try makeWebAuth(network: .testnet)
        webAuth.sorobanRpcUrl = "https://sep45-rpc.mock"
        let clientDomainSigner = try KeyPair(secretSeed: clientDomainPrivateKey)

        assertSuccess(await webAuth.jwtToken(
            forContractAccount: validClientContractId,
            signers: [],
            clientDomain: clientDomain,
            clientDomainSigningCallback: { entry in
                XCTAssertEqual(entry.credentials.addressCredentials?.signatureExpirationLedger, 6010, "the signature covers the ledger")
                var signedEntry = entry
                try signedEntry.sign(signer: clientDomainSigner, network: .testnet)
                return signedEntry
            }
        ))

        let clientEntry = try submittedCredentials(of: validClientContractId, webAuth)
        XCTAssertEqual(clientEntry.signatureExpirationLedger, 6010)
        XCTAssertFalse(SorobanAuthorizationEntryXDR.carriesSignature(clientEntry.signature))
        let clientDomainEntry = try submittedCredentials(of: clientDomainPublicKey, webAuth)
        XCTAssertEqual(clientDomainEntry.signatureExpirationLedger, 6010)
        XCTAssertTrue(SorobanAuthorizationEntryXDR.carriesSignature(clientDomainEntry.signature))
        XCTAssertEqual(rpcMock.requestedMethods, ["getLatestLedger"])
    }

    func testJwtTokenReadsTheLatestLedgerFromASorobanRpcUrlSetAfterFromDomain() async throws {
        challengeServerMock.network = .public
        guard case .success(let webAuth) = await WebAuthForContracts.from(domain: serverDomain, network: .public) else {
            return XCTFail("expected an instance from the stellar.toml")
        }
        XCTAssertNil(webAuth.sorobanRpcUrl)
        webAuth.useFormUrlEncoded = false
        webAuth.sorobanRpcUrl = "https://sep45-rpc.mock"

        assertSuccess(await webAuth.jwtToken(forContractAccount: validClientContractId,
                                             signers: [try KeyPair.generateRandomKeyPair()]))

        let entry = try submittedCredentials(of: validClientContractId, webAuth)
        XCTAssertEqual(entry.signatureExpirationLedger, 6010)
        XCTAssertTrue(SorobanAuthorizationEntryXDR.carriesSignature(entry.signature))
        XCTAssertEqual(rpcMock.requestedMethods, ["getLatestLedger"])
        XCTAssertEqual(websiteMock.requestedMethods, [])
    }

    // MARK: - Refused Request Tests

    func testSendSignedChallengeReportsTheTextOfARefusal() async throws {
        let webAuth = try makeWebAuth(network: .testnet)

        for (body, text) in [(#"{"error": "signer not registered"}"#, "signer not registered"),
                             ("signer not registered", "signer not registered"),
                             (#"{"reason": "unknown"}"#, #"{"reason": "unknown"}"#)] {
            sendChallengeServerMock.refusal = (statusCode: 400, body: body)

            let result = await webAuth.sendSignedChallenge(signedEntries: [])

            guard case .failure(.submitChallengeError(let message)) = result else {
                XCTFail("expected submitChallengeError for \(body), got \(result)")
                continue
            }
            XCTAssertEqual(message, text)
        }
    }

    func testSendSignedChallengeReportsAForbiddenRequestAsRequestError() async throws {
        let body = #"{"error": "signer not registered"}"#
        sendChallengeServerMock.refusal = (statusCode: 403, body: body)

        let result = try await makeWebAuth(network: .testnet).sendSignedChallenge(signedEntries: [])

        guard case .failure(.requestError(HorizonRequestError.forbidden(let message, _))) = result else {
            return XCTFail("expected requestError with forbidden, got \(result)")
        }
        XCTAssertEqual(message, body)
    }

    func testSendSignedChallengeReportsAGatewayTimeout() async throws {
        sendChallengeServerMock.refusal = (statusCode: 504, body: #"{"error": "too slow"}"#)

        let result = try await makeWebAuth(network: .testnet).sendSignedChallenge(signedEntries: [])

        guard case .failure(.submitChallengeTimeout) = result else {
            return XCTFail("expected submitChallengeTimeout, got \(result)")
        }
    }

    func testGetChallengeReportsTheTextOfARefusal() async throws {
        let webAuth = try makeWebAuth(network: .testnet)

        for (body, text) in [(#"{"error": "unknown account"}"#, "unknown account"), ("unknown account", "unknown account")] {
            challengeServerMock.refusal = (statusCode: 400, body: body)

            let result = await webAuth.getChallenge(forContractAccount: validClientContractId)

            guard case .failure(.challengeRequestError(let message)) = result else {
                XCTFail("expected challengeRequestError for \(body), got \(result)")
                continue
            }
            XCTAssertEqual(message, text)
        }
    }

    func testGetChallengeReportsAMissingEndpointAsRequestError() async throws {
        let body = #"{"error": "no such endpoint"}"#
        challengeServerMock.refusal = (statusCode: 404, body: body)

        let result = try await makeWebAuth(network: .testnet).getChallenge(forContractAccount: validClientContractId)

        guard case .failure(.requestError(HorizonRequestError.notFound(let message, _))) = result else {
            return XCTFail("expected requestError with notFound, got \(result)")
        }
        XCTAssertEqual(message, body)
    }

    func testJwtTokenReportsTheTextOfARefusedChallengeRequest() async throws {
        challengeServerMock.refusal = (statusCode: 400, body: #"{"error": "unknown account"}"#)

        let result = try await makeWebAuth(network: .testnet).jwtToken(forContractAccount: validClientContractId,
                                                                       signers: [try KeyPair.generateRandomKeyPair()],
                                                                       signatureExpirationLedger: 7777)

        guard case .failure(.challengeRequestError(let message)) = result else {
            return XCTFail("expected challengeRequestError, got \(result)")
        }
        XCTAssertEqual(message, "unknown account")
        XCTAssertEqual(sendChallengeServerMock.requestBodies.count, 0)
    }

    func testJwtTokenReportsTheTextOfARefusedSignedChallenge() async throws {
        sendChallengeServerMock.refusal = (statusCode: 400, body: #"{"error": "signer not registered"}"#)

        let result = try await makeWebAuth(network: .testnet).jwtToken(forContractAccount: validClientContractId,
                                                                       signers: [try KeyPair.generateRandomKeyPair()],
                                                                       signatureExpirationLedger: 7777)

        guard case .failure(.submitChallengeError(let message)) = result else {
            return XCTFail("expected submitChallengeError, got \(result)")
        }
        XCTAssertEqual(message, "signer not registered")
        XCTAssertEqual(sendChallengeServerMock.requestBodies.count, 1)
    }

    // MARK: - Authorization Entry Decoding Tests

    func testDecodeAuthorizationEntriesInvalidBase64() throws {
        let webAuth = try WebAuthForContracts(
            authEndpoint: authEndpoint,
            webAuthContractId: webAuthContractId,
            serverSigningKey: serverPublicKey,
            serverHomeDomain: serverDomain,
            network: .testnet
        )

        XCTAssertThrowsError(try webAuth.decodeAuthorizationEntries(base64Xdr: "not-valid-base64!@#$"))
    }

    func testDecodeAuthorizationEntriesEmptyArray() throws {
        let webAuth = try WebAuthForContracts(
            authEndpoint: authEndpoint,
            webAuthContractId: webAuthContractId,
            serverSigningKey: serverPublicKey,
            serverHomeDomain: serverDomain,
            network: .testnet
        )

        // XDR encoded empty array: count = 0
        let emptyArrayXdr = "AAAAAA==" // 4 bytes of zeros (Int32 = 0)
        let entries = try webAuth.decodeAuthorizationEntries(base64Xdr: emptyArrayXdr)

        XCTAssertTrue(entries.isEmpty)
    }

    // MARK: - Challenge Validation Tests

    func testValidateChallengeWithEmptyEntries() throws {
        let webAuth = try WebAuthForContracts(
            authEndpoint: authEndpoint,
            webAuthContractId: webAuthContractId,
            serverSigningKey: serverPublicKey,
            serverHomeDomain: serverDomain,
            network: .testnet
        )

        XCTAssertThrowsError(try webAuth.validateChallenge(
            authEntries: [],
            clientAccountId: validClientContractId,
            homeDomain: serverDomain
        )) { error in
            guard case ContractChallengeValidationError.invalidArgs(let message) = error else {
                XCTFail("Expected invalidArgs error")
                return
            }
            XCTAssertTrue(message.contains("No authorization entries"))
        }
    }

    // MARK: - Response Enum Tests

    func testWebAuthForContractsForDomainEnumSuccess() {
        // This tests that the enum can hold a WebAuthForContracts instance
        let webAuth = try! WebAuthForContracts(
            authEndpoint: authEndpoint,
            webAuthContractId: webAuthContractId,
            serverSigningKey: serverPublicKey,
            serverHomeDomain: serverDomain,
            network: .testnet
        )

        let result: WebAuthForContractsForDomainEnum = .success(response: webAuth)

        switch result {
        case .success(let response):
            XCTAssertEqual(response.serverHomeDomain, serverDomain)
        case .failure:
            XCTFail("Expected success")
        }
    }

    func testWebAuthForContractsForDomainEnumFailure() {
        let result: WebAuthForContractsForDomainEnum = .failure(error: .noAuthEndpoint)

        switch result {
        case .success:
            XCTFail("Expected failure")
        case .failure(let error):
            guard case .noAuthEndpoint = error else {
                XCTFail("Expected noAuthEndpoint error")
                return
            }
        }
    }

    func testGetContractJWTTokenResponseEnumSuccess() {
        let result: GetContractJWTTokenResponseEnum = .success(jwtToken: "test-token")

        switch result {
        case .success(let token):
            XCTAssertEqual(token, "test-token")
        case .failure:
            XCTFail("Expected success")
        }
    }

    func testGetContractJWTTokenResponseEnumFailure() {
        let result: GetContractJWTTokenResponseEnum = .failure(error: .submitChallengeTimeout)

        switch result {
        case .success:
            XCTFail("Expected failure")
        case .failure(let error):
            guard case .submitChallengeTimeout = error else {
                XCTFail("Expected submitChallengeTimeout error")
                return
            }
        }
    }

    func testGetContractChallengeResponseEnumSuccess() {
        let mockResponse = """
        {
            "authorization_entries": "AAAA",
            "network_passphrase": "Test"
        }
        """.data(using: .utf8)!

        let challengeResponse = try! JSONDecoder().decode(ContractChallengeResponse.self, from: mockResponse)
        let result: GetContractChallengeResponseEnum = .success(response: challengeResponse)

        switch result {
        case .success(let response):
            XCTAssertEqual(response.authorizationEntries, "AAAA")
        case .failure:
            XCTFail("Expected success")
        }
    }

    func testSubmitContractChallengeResponseEnumSuccess() {
        let result: SubmitContractChallengeResponseEnum = .success(jwtToken: "jwt-token")

        switch result {
        case .success(let token):
            XCTAssertEqual(token, "jwt-token")
        case .failure:
            XCTFail("Expected success")
        }
    }

    func testSubmitContractChallengeResponseEnumFailure() {
        let result: SubmitContractChallengeResponseEnum = .failure(error: .submitChallengeError(message: "Invalid"))

        switch result {
        case .success:
            XCTFail("Expected failure")
        case .failure(let error):
            if case .submitChallengeError(let message) = error {
                XCTAssertEqual(message, "Invalid")
            } else {
                XCTFail("Expected submitChallengeError")
            }
        }
    }
}

// MARK: - Mock Classes

class WebAuthForContractsTomlUnitMock: ResponsesMock {
    var address: String
    var serverSigningKey: String
    var authServer: String
    var webAuthContractId: String

    init(address: String, serverSigningKey: String, authServer: String, webAuthContractId: String) {
        self.address = address
        self.serverSigningKey = serverSigningKey
        self.authServer = authServer
        self.webAuthContractId = webAuthContractId

        super.init()
    }

    override func requestMock() -> RequestMock {
        let handler: MockHandler = { [weak self] mock, request in
            return self?.stellarToml
        }

        return RequestMock(
            host: address,
            path: "/.well-known/stellar.toml",
            httpMethod: "GET",
            mockHandler: handler
        )
    }

    var stellarToml: String {
        return """
        # Sample stellar.toml for SEP-45

        WEB_AUTH_FOR_CONTRACTS_ENDPOINT="\(authServer)"
        WEB_AUTH_CONTRACT_ID="\(webAuthContractId)"
        SIGNING_KEY="\(serverSigningKey)"
        """
    }
}

class WebAuthForContractsTomlFailUnitMock: ResponsesMock {
    var address: String

    init(address: String) {
        self.address = address
        super.init()
    }

    override func requestMock() -> RequestMock {
        let handler: MockHandler = { mock, request in
            mock.statusCode = 404
            return "Not Found"
        }

        return RequestMock(
            host: address,
            path: "/.well-known/stellar.toml",
            httpMethod: "GET",
            mockHandler: handler
        )
    }
}

class WebAuthForContractsChallengUnitMock: ResponsesMock {
    var address: String
    var serverKeyPair: KeyPair
    var webAuthContractId: String
    var domain: String
    /// The network the challenge names and its server entry is signed for.
    var network: Network = .testnet
    /// The account of the client domain, which gets an entry of its own in the challenge.
    var clientDomainAccount: String?
    /// The expiration ledger of the client's entry; 0 leaves it to the client.
    var clientExpirationLedger: UInt32 = 0
    /// The expiration ledger of the client domain's entry; 0 leaves it to the client.
    var clientDomainExpirationLedger: UInt32 = 0
    /// The answer to every request, in place of a challenge.
    var refusal: (statusCode: Int, body: String)?

    var testContractIdCache: [String: Data] = [:]

    init(address: String, serverKeyPair: KeyPair, webAuthContractId: String, domain: String) {
        self.address = address
        self.serverKeyPair = serverKeyPair
        self.webAuthContractId = webAuthContractId
        self.domain = domain

        super.init()
    }

    override func requestMock() -> RequestMock {
        let handler: MockHandler = { [weak self] mock, request in
            guard let self = self else { return "error" }

            if let refusal = self.refusal {
                mock.statusCode = refusal.statusCode
                return refusal.body
            }

            if let account = mock.variables["account"] {
                // Success case
                if account == "CDZJIDQW5WTPAZ64PGIJGVEIDNK72LL3LKUZWG3G6GWXYQKI2JNIVFNV" {
                    mock.statusCode = 200
                    return self.buildValidChallenge(
                        clientAccountId: account,
                        homeDomain: self.domain,
                        webAuthDomain: self.address,
                        clientDomain: mock.variables["client_domain"],
                        signServerEntry: true
                    )
                }
                // Challenge error case
                else if account == "CLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLAPGFE" {
                    mock.statusCode = 400
                    return self.errorResponse
                }
            }

            mock.statusCode = 400
            return self.errorResponse
        }

        return RequestMock(
            host: address,
            path: "*",
            httpMethod: "GET",
            mockHandler: handler
        )
    }

    func buildArgsMap(
        account: String,
        homeDomain: String,
        webAuthDomain: String,
        webAuthDomainAccount: String,
        nonce: String,
        clientDomain: String? = nil,
        clientDomainAccount: String? = nil
    ) -> SCValXDR {
        var mapEntries: [SCMapEntryXDR] = []

        mapEntries.append(SCMapEntryXDR(
            key: SCValXDR.symbol("account"),
            val: SCValXDR.string(account)
        ))
        mapEntries.append(SCMapEntryXDR(
            key: SCValXDR.symbol("home_domain"),
            val: SCValXDR.string(homeDomain)
        ))
        mapEntries.append(SCMapEntryXDR(
            key: SCValXDR.symbol("web_auth_domain"),
            val: SCValXDR.string(webAuthDomain)
        ))
        mapEntries.append(SCMapEntryXDR(
            key: SCValXDR.symbol("web_auth_domain_account"),
            val: SCValXDR.string(webAuthDomainAccount)
        ))
        mapEntries.append(SCMapEntryXDR(
            key: SCValXDR.symbol("nonce"),
            val: SCValXDR.string(nonce)
        ))

        if let cd = clientDomain {
            mapEntries.append(SCMapEntryXDR(
                key: SCValXDR.symbol("client_domain"),
                val: SCValXDR.string(cd)
            ))
        }

        if let cda = clientDomainAccount {
            mapEntries.append(SCMapEntryXDR(
                key: SCValXDR.symbol("client_domain_account"),
                val: SCValXDR.string(cda)
            ))
        }

        return SCValXDR.map(mapEntries)
    }

    func buildAuthEntry(
        credentialsAddress: String,
        contractId: String,
        functionName: String,
        argsMap: SCValXDR,
        nonce: Int64,
        expirationLedger: UInt32,
        signWith: KeyPair? = nil,
        network: Network = .testnet,
        subInvocations: [SorobanAuthorizedInvocationXDR] = []
    ) throws -> SorobanAuthorizationEntryXDR {
        let address: SCAddressXDR
        if credentialsAddress.starts(with: "C") {
            let contractIdData: Data
            if let cachedData = testContractIdCache[credentialsAddress] {
                contractIdData = cachedData
            } else {
                do {
                    contractIdData = try credentialsAddress.decodeContractId()
                    testContractIdCache[credentialsAddress] = contractIdData
                } catch {
                    var hasher = Hasher()
                    hasher.combine(credentialsAddress)
                    let hashValue = hasher.finalize()
                    var data = Data(count: 32)
                    withUnsafeBytes(of: hashValue) { bytes in
                        data.replaceSubrange(0..<min(bytes.count, 32), with: bytes)
                    }
                    testContractIdCache[credentialsAddress] = data
                    contractIdData = data
                }
            }
            address = SCAddressXDR.contract(WrappedData32(contractIdData))
        } else if credentialsAddress.starts(with: "G") {
            let publicKey = try PublicKey(accountId: credentialsAddress)
            address = SCAddressXDR.account(publicKey)
        } else {
            throw NSError(domain: "Invalid address", code: 0)
        }

        let credentials = SorobanCredentialsXDR.address(
            SorobanAddressCredentialsXDR(
                address: address,
                nonce: nonce,
                signatureExpirationLedger: expirationLedger,
                signature: SCValXDR.vec([])
            )
        )

        let contractAddress: SCAddressXDR
        let contractIdData: Data
        if let cachedData = testContractIdCache[contractId] {
            contractIdData = cachedData
        } else {
            do {
                contractIdData = try contractId.decodeContractId()
                testContractIdCache[contractId] = contractIdData
            } catch {
                var hasher = Hasher()
                hasher.combine(contractId)
                let hashValue = hasher.finalize()
                var data = Data(count: 32)
                withUnsafeBytes(of: hashValue) { bytes in
                    data.replaceSubrange(0..<min(bytes.count, 32), with: bytes)
                }
                testContractIdCache[contractId] = data
                contractIdData = data
            }
        }
        contractAddress = SCAddressXDR.contract(WrappedData32(contractIdData))

        let contractFn = InvokeContractArgsXDR(
            contractAddress: contractAddress,
            functionName: functionName,
            args: [argsMap]
        )

        let function = SorobanAuthorizedFunctionXDR.contractFn(contractFn)
        let invocation = SorobanAuthorizedInvocationXDR(
            function: function,
            subInvocations: subInvocations
        )

        var entry = SorobanAuthorizationEntryXDR(
            credentials: credentials,
            rootInvocation: invocation
        )

        if let signer = signWith {
            try entry.sign(signer: signer, network: network)
        }

        return entry
    }

    func encodeAuthEntries(_ entries: [SorobanAuthorizationEntryXDR]) throws -> String {
        struct AuthEntriesArray: XDREncodable {
            let entries: [SorobanAuthorizationEntryXDR]

            func xdrEncode(to encoder: XDREncoder) throws {
                try encoder.encode(Int32(entries.count))
                for entry in entries {
                    try encoder.encode(entry)
                }
            }
        }

        let wrapper = AuthEntriesArray(entries: entries)
        let encodedBytes = try XDREncoder.encode(wrapper)
        return Data(encodedBytes).base64EncodedString()
    }

    func buildValidChallenge(
        clientAccountId: String,
        homeDomain: String,
        webAuthDomain: String,
        clientDomain: String?,
        signServerEntry: Bool
    ) -> String {
        do {
            let nonce = "test_nonce_\(Int64.random(in: 1000...9999))"
            let argsMap = buildArgsMap(
                account: clientAccountId,
                homeDomain: homeDomain,
                webAuthDomain: webAuthDomain,
                webAuthDomainAccount: serverKeyPair.accountId,
                nonce: nonce,
                clientDomain: clientDomain,
                clientDomainAccount: clientDomainAccount
            )

            var entries: [SorobanAuthorizationEntryXDR] = []

            let serverEntry = try buildAuthEntry(
                credentialsAddress: serverKeyPair.accountId,
                contractId: webAuthContractId,
                functionName: "web_auth_verify",
                argsMap: argsMap,
                nonce: 12345,
                expirationLedger: 1000000,
                signWith: signServerEntry ? serverKeyPair : nil,
                network: network
            )
            entries.append(serverEntry)

            var unsignedEntries = [(address: clientAccountId, expirationLedger: clientExpirationLedger)]
            if let clientDomainAccount {
                unsignedEntries.append((address: clientDomainAccount, expirationLedger: clientDomainExpirationLedger))
            }
            for (index, unsignedEntry) in unsignedEntries.enumerated() {
                entries.append(try buildAuthEntry(
                    credentialsAddress: unsignedEntry.address,
                    contractId: webAuthContractId,
                    functionName: "web_auth_verify",
                    argsMap: argsMap,
                    nonce: 12346 + Int64(index),
                    expirationLedger: unsignedEntry.expirationLedger
                ))
            }

            let challengeXdr = try encodeAuthEntries(entries)

            return """
            {
                "authorization_entries": "\(challengeXdr)",
                "network_passphrase": "\(network.passphrase)"
            }
            """
        } catch {
            return errorResponse
        }
    }

    var errorResponse: String {
        return """
        {
            "error": "Invalid account or request"
        }
        """
    }
}

/// The bodies of the requests a mock received, in order. The handler of a `RequestMock` runs on
/// a URL loading thread, so a lock guards them.
private final class RequestBodyRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var bodies: [Data] = []

    func record(_ request: URLRequest) {
        let body = request.httpBody ?? request.httpBodyStream?.readfully() ?? Data()
        lock.lock()
        defer { lock.unlock() }
        bodies.append(body)
    }

    var all: [Data] {
        lock.lock()
        defer { lock.unlock() }
        return bodies
    }
}

/// Answers `getLatestLedger` of the RPC server at `address` with `sequence`.
class WebAuthForContractsLatestLedgerUnitMock: ResponsesMock {
    let address: String
    let sequence: UInt32
    private let recorder = RequestBodyRecorder()

    /// The JSON-RPC methods of the requests received, in order; a request without one counts as "".
    var requestedMethods: [String] {
        return recorder.all.map { body in
            let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
            return json?["method"] as? String ?? ""
        }
    }

    init(address: String, sequence: UInt32) {
        self.address = address
        self.sequence = sequence
        super.init()
    }

    override func requestMock() -> RequestMock {
        return RequestMock(host: address, path: "*", httpMethod: "POST") { [weak self] _, request in
            guard let self = self else { return nil }
            self.recorder.record(request)
            return """
            {"jsonrpc": "2.0", "id": 1, "result": {"id": "abc123", "protocolVersion": 27, "sequence": \(self.sequence)}}
            """
        }
    }
}

class WebAuthForContractsSendChallengeUnitMock: ResponsesMock {
    var address: String
    private let recorder = RequestBodyRecorder()
    /// The bodies of the submitted challenges, in order.
    var requestBodies: [Data] {
        return recorder.all
    }
    /// The answer to every request, in place of a token.
    var refusal: (statusCode: Int, body: String)?

    init(address: String) {
        self.address = address
        super.init()
    }

    override func requestMock() -> RequestMock {
        let handler: MockHandler = { [weak self] mock, request in
            guard let self = self else { return "error" }
            self.recorder.record(request)

            if let refusal = self.refusal {
                mock.statusCode = refusal.statusCode
                return refusal.body
            }

            mock.statusCode = 200
            return self.successResponse
        }

        return RequestMock(
            host: address,
            path: "*",
            httpMethod: "POST",
            mockHandler: handler
        )
    }

    var successResponse: String {
        return """
        {
            "token": "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiJDRFpKSURRVzVXVFBBWjY0UEdJSkdWRUlETks3MkxMM0xLVVpXRzNHNkdXWFlRS0kySkFJVkZOViIsImlzcyI6ImV4YW1wbGUuc3RlbGxhci5vcmciLCJpYXQiOjE3Mzc3NjAwMDAsImV4cCI6MTczNzc2MzYwMH0.test"
        }
        """
    }
}
