//
//  OZTestnetSupport.swift
//  stellarsdkIntegrationTests
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import CryptoKit
import XCTest
@testable import stellarsdk

/// Account code installed on testnet and the spending-limit policy its rules use.
struct OZAccountBuild: Sendable {
    let wasmHash: String
    let spendingLimitPolicy: String
}

/// The code and the contracts of OpenZeppelin stellar-accounts on testnet, and the relayer. A reset
/// of testnet removes the code and the contracts.
enum OZTestnet {

    static let v080 = OZAccountBuild(
        wasmHash: "c514d35ea67eaea9bfc1fb3327854c0c06111bc1ddebd4fe217c504c1004b9e1",
        spendingLimitPolicy: "CC3CEYQAP6NPNFIYSWL5MVZRCPJZGWX4XO7WDEJOUVGO2FZX5OONYPA5"
    )
    static let v070 = OZAccountBuild(
        wasmHash: "86b49fe03f7df0ad1c2a28bd8361b923ab57096e09f397f92f0c00ae3bd06d28",
        spendingLimitPolicy: "CBQE7L3UNP5IR4I7IBKLS7NV256WHR5TTH26HTMUIK7WXJC6J64RSE2L"
    )

    static let webauthnVerifier = "CB26VN37RCVNTHJZDEPK6IRO2MMTS3Z2IEO5JD5BINY2OOJ5KKJG7NKY"
    static let ed25519Verifier = "CAW2Z46INPO5VIJEILMYSSEOLBVJIIII5GOE3TN5EUURSRM2FJCF7AJ6"

    /// SimpleThreshold policy of the 0.7.0 build.
    static let thresholdPolicy = "CAZJ3UVRY3R3S5C5BH32GMYBRSN23N75ZEEXEOLXOUUAHDFIMVP4AXUC"

    static let relayerUrl = "https://smart-account-relayer-proxy-next.soneso.workers.dev"

    /// The digest of the build that is missing in the SDK's own table.
    static let authDigestSchemes: [String: OZAuthDigestScheme] = [v070.wasmHash: .legacyConcat]
}

/// The reason a wallet test cannot continue. The test fails with `description`.
struct OZTestnetError: Error, CustomStringConvertible {
    let description: String
}

// MARK: - Kit and wallet

/// Runs `body` with a kit for `build` on testnet and closes the kit afterwards.
func withKit<T>(
    _ build: OZAccountBuild,
    deployer: KeyPair? = nil,
    deployerSigner: OZDeployerSigner? = nil,
    webauthnProvider: WebAuthnProvider? = nil,
    relayerUrl: String? = nil,
    storage: OZStorageAdapter = OZInMemoryStorageAdapter(),
    acceptedWasmHashes: [String]? = nil,
    acceptedPolicySets: [[String: SCValXDR]] = [],
    _ body: (OZSmartAccountKit) async throws -> T
) async throws -> T {
    let kit = OZSmartAccountKit.create(config: try OZSmartAccountConfig(
        rpcUrl: testnetRpcUrl,
        networkPassphrase: Network.testnet.passphrase,
        accountWasmHash: build.wasmHash,
        webauthnVerifierAddress: OZTestnet.webauthnVerifier,
        deployerKeypair: deployer,
        deployerSigner: deployerSigner,
        relayerUrl: relayerUrl,
        webauthnProvider: webauthnProvider,
        storage: storage,
        authDigestSchemes: OZTestnet.authDigestSchemes,
        acceptedWasmHashes: acceptedWasmHashes,
        acceptedPolicySets: acceptedPolicySets
    ))
    do {
        let value = try await body(kit)
        await kit.close()
        return value
    } catch {
        await kit.close()
        throw error
    }
}

extension SorobanServer {

    /// Deploys a wallet of `build` whose Default rule holds `signers` and `policies`, and returns
    /// its address. The next transaction of `source` can follow at once.
    func deployWallet(
        _ build: OZAccountBuild,
        source: KeyPair,
        signers: [any OZSmartAccountSigner],
        policies: [String: SCValXDR] = [:]
    ) async throws -> String {
        let constructorArgs: [SCValXDR] = [
            .vec(try signers.map { try $0.toScVal() }),
            try OZPolicyManager.policiesToScVal(policies)
        ]
        return try await deployContract(wasmHash: build.wasmHash, source: source, constructorArgs: constructorArgs).contractId
    }
}

// MARK: - Passkeys

/// A WebAuthn authenticator in software: a P-256 key per registration, and assertions with the
/// flags for a present and verified user. A prompt without allowed credentials is answered by the
/// first registered passkey.
final class SoftwareP256WebAuthnProvider: WebAuthnProvider, @unchecked Sendable {

    private let lock = NSLock()
    private var passkeys: [(credentialId: Data, privateKey: P256.Signing.PrivateKey)] = []
    private var authenticateCount = 0

    /// How often the authenticator was asked for an assertion.
    var authentications: Int {
        lock.lock(); defer { lock.unlock() }
        return authenticateCount
    }

    func register(challenge: Data, userId: Data, userName: String) async throws -> WebAuthnRegistrationResult {
        let credentialId = randomBytes32()
        let privateKey = P256.Signing.PrivateKey()
        store(credentialId: credentialId, privateKey: privateKey)
        // The SDK takes the public key from `publicKey` and does not read the attestation.
        return WebAuthnRegistrationResult(
            credentialId: credentialId,
            publicKey: privateKey.publicKey.x963Representation,
            attestationObject: Data(),
            transports: ["internal"],
            deviceType: "singleDevice",
            backedUp: false
        )
    }

    func authenticate(challenge: Data, allowCredentials: [WebAuthnAllowCredential]?) async throws -> WebAuthnAuthenticationResult {
        countAuthentication()
        guard let (credentialId, privateKey) = registered(allowing: allowCredentials) else {
            throw WebAuthnException.AuthenticationFailed(message: "no registered passkey is allowed")
        }
        let clientDataJSON = Data(
            ("{\"type\":\"webauthn.get\",\"challenge\":\"\(challenge.base64URLEncodedString())\"," +
                "\"origin\":\"https://localhost\",\"crossOrigin\":false}").utf8
        )
        // rpIdHash, flags user present and user verified, sign count 1.
        let authenticatorData = Data("localhost".utf8).sha256Hash + Data([0x05, 0, 0, 0, 1])
        let signature = try privateKey.signature(for: authenticatorData + clientDataJSON.sha256Hash)
        return WebAuthnAuthenticationResult(
            credentialId: credentialId,
            authenticatorData: authenticatorData,
            clientDataJSON: clientDataJSON,
            signature: signature.derRepresentation
        )
    }

    private func countAuthentication() {
        lock.lock(); defer { lock.unlock() }
        authenticateCount += 1
    }

    private func store(credentialId: Data, privateKey: P256.Signing.PrivateKey) {
        lock.lock(); defer { lock.unlock() }
        passkeys.append((credentialId, privateKey))
    }

    private func registered(allowing allowed: [WebAuthnAllowCredential]?) -> (Data, P256.Signing.PrivateKey)? {
        lock.lock(); defer { lock.unlock() }
        guard let allowed else { return passkeys.first }
        return passkeys.first { passkey in allowed.contains { $0.id == passkey.credentialId } }
    }
}

// MARK: - Indexer

/// A client of the default testnet indexer.
func testnetIndexer() throws -> OZIndexerClient {
    return try XCTUnwrap(OZIndexerClient.forNetwork(networkPassphrase: Network.testnet.passphrase))
}

/// Waits until the indexer lists the wallet for its passkey as complete, in an answer that covers
/// the `ledger` of the wallet's creation.
func awaitIndexed(wallet: String, credentialId: String, createdIn ledger: Int) async throws {
    _ = try await pollIndexer(for: wallet) { indexer in
        try await indexer.lookupByCredentialId(credentialId: credentialId)
    } isIndexed: { answer in
        let candidate = answer.contracts.first { $0.contractId == wallet }
        return candidate?.incomplete == false && answer.indexedThroughLedger >= ledger
    } summary: { answer in
        let candidate = answer.contracts.first { $0.contractId == wallet }
        let state = candidate.map {
            "listed, incomplete \($0.incomplete.map(String.init) ?? "not stated"), reasons \($0.incompleteReasons ?? [])"
        } ?? "not listed"
        return "indexed through ledger \(answer.indexedThroughLedger), wallet of ledger \(ledger) \(state)"
    }
}

/// Waits until the indexer lists the wallet for the address of one of its signers, and returns this
/// answer. It states neither a ledger nor whether the wallet is complete.
func awaitIndexed(wallet: String, signerAddress: String) async throws -> OZAddressLookupResponse {
    return try await pollIndexer(for: wallet) { indexer in
        try await indexer.lookupByAddress(address: signerAddress)
    } isIndexed: { answer in
        answer.signerAddress == signerAddress && answer.contracts.contains { $0.contractId == wallet }
    } summary: { answer in
        "\(answer.contracts.count) wallets for the address \(answer.signerAddress)"
    }
}

/// Repeats a lookup once a minute until its answer holds what `isIndexed` asks for. A failed lookup
/// does not end the wait, three in a row do.
private func pollIndexer<Answer>(
    for wallet: String,
    lookup: (OZIndexerClient) async throws -> Answer,
    isIndexed: (Answer) -> Bool,
    summary: (Answer) -> String
) async throws -> Answer {
    let url = try XCTUnwrap(OZIndexerClient.getDefaultUrl(networkPassphrase: Network.testnet.passphrase))
    let indexer = try testnetIndexer()
    defer { indexer.close() }
    // The testnet indexer completes the creation data of new wallets about once an hour.
    let limit: TimeInterval = 70 * 60
    let deadline = Date().addingTimeInterval(limit)
    var failedLookups = 0
    while true {
        let lastAnswer: String
        do {
            let answer = try await lookup(indexer)
            if isIndexed(answer) {
                return answer
            }
            failedLookups = 0
            lastAnswer = summary(answer)
        } catch {
            failedLookups += 1
            guard failedLookups < 3 else {
                throw OZTestnetError(description: "The indexer \(url) failed \(failedLookups) lookups of the wallet \(wallet) in a row, last error: \(error)")
            }
            lastAnswer = "\(error)"
        }
        guard Date() < deadline else {
            throw OZTestnetError(description: "The indexer \(url) did not list the wallet \(wallet) within \(Int(limit)) seconds, last answer: \(lastAnswer)")
        }
        try await Task.sleep(nanoseconds: 60_000_000_000)
    }
}
