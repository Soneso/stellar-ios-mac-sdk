//
//  OZCheckAuthPolicyIntegrationTests.swift
//  stellarsdkIntegrationTests
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import XCTest
@testable import stellarsdk

private let server = SorobanServer(endpoint: testnetRpcUrl)

/// Testnet integration test for a policy that rejects inside `__check_auth`: the signature
/// stage passes and the policy fails the enforcing re-simulation.
///
/// The account has two delegated signers, G1 (funded on testnet) and G2 (random), and a
/// SimpleThreshold policy of 2 on its Default context rule. A context-rule update signed by
/// G1 alone passes the recording simulation; in the enforcing re-simulation the account
/// authenticates G1 and the policy counts one signer against the threshold of 2, so it fails
/// with `SimpleThresholdError::NotAllowed` (3202). The host error then reads
/// `Error(Auth, InvalidAction)` and the code appears only in the diagnostic events.
///
/// The kit runs on a session whose pass-through `URLProtocol` records the RPC request and
/// response bodies, so the test compares the thrown failure with the raw response.
final class OZCheckAuthPolicyIntegrationTests: XCTestCase {

    override func setUp() {
        super.setUp()
        RpcRecordingURLProtocol.recording.removeAll()
    }

    func testThresholdPolicyRejectionInCheckAuthReportsThePolicyError() async throws {
        let deployer = try await server.fundedKeyPair()
        let signer1 = try await server.fundedKeyPair()
        let signer2 = try KeyPair.generateRandomKeyPair()
        let contractId = try await server.deployWallet(
            OZTestnet.v070,
            source: deployer,
            signers: [signer1, signer2].map { try OZDelegatedSigner(address: $0.accountId) },
            policies: [OZTestnet.thresholdPolicy: try OZPolicyInstallParams.simpleThreshold(threshold: 2).toScVal()]
        )

        let kit = try recordingKit(deployer: deployer)
        var thrown: Error?
        do {
            _ = try await kit.walletOperations.connectToContract(contractId: contractId)
            _ = try await kit.externalSigners.addFromSecret(secretKey: try XCTUnwrap(signer1.secretSeed))
            _ = try await kit.contextRuleManager.updateName(
                id: 0,
                name: "check-auth-threshold",
                selectedSigners: [.wallet(accountId: signer1.accountId)]
            )
        } catch {
            thrown = error
        }
        await kit.close()

        let failure = try XCTUnwrap(
            thrown as? SmartAccountTransactionException.SimulationFailed,
            "the enforcing re-simulation must fail, got: \(String(describing: thrown))"
        )
        let suffix = " (contract error in diagnostic events: Error(Contract, #3202), contract \(OZTestnet.thresholdPolicy))"
        XCTAssertTrue(
            failure.message.hasPrefix("Transaction simulation failed: Re-simulation error: HostError: Error(Auth, InvalidAction)"),
            failure.message
        )
        XCTAssertTrue(failure.message.hasSuffix(suffix), failure.message)
        XCTAssertEqual(failure.reportedContractError,
                       ReportedContractError(code: 3202, provenance: .diagnosticEvents, contractId: OZTestnet.thresholdPolicy))
        let decoded = try XCTUnwrap(OZContractErrorCodes.decodeFromSimulationFailure(failure))
        XCTAssertEqual(decoded.contract, "SimpleThresholdError")
        XCTAssertEqual(decoded.name, "NotAllowed")
        XCTAssertFalse(failure.diagnosticEventsXdr.isEmpty)
        XCTAssertEqual(OZContractErrorCodes.decodeFromMessage(failure.message)?.code, 3202)

        let exchanges = RpcRecordingURLProtocol.recording.exchanges
        let failedSimulations = exchanges.filter {
            rpcMethod(of: $0.requestBody) == "simulateTransaction" && rpcResult(of: $0.responseBody)?["error"] != nil
        }
        XCTAssertEqual(failedSimulations.count, 1)
        let captured = try XCTUnwrap(failedSimulations.first)
        let result = try XCTUnwrap(rpcResult(of: captured.responseBody))
        let errorText = try XCTUnwrap(result["error"] as? String)
        XCTAssertTrue(errorText.hasPrefix("HostError: Error(Auth, InvalidAction)"), errorText)
        let response = try JSONDecoder().decode(
            SimulateTransactionResponse.self,
            from: try JSONSerialization.data(withJSONObject: result)
        )
        XCTAssertEqual(response.reportedContractError(), failure.reportedContractError)
        XCTAssertEqual(response.events ?? [], failure.diagnosticEventsXdr)
        XCTAssertEqual(exchanges.filter { rpcMethod(of: $0.requestBody) == "sendTransaction" }.count, 0)
    }

    // MARK: - Helpers

    /// A kit on a session that records its RPC traffic. `OZSmartAccountKit.create(config:)` takes no
    /// session.
    private func recordingKit(deployer: KeyPair) throws -> OZSmartAccountKit {
        let config = try OZSmartAccountConfig(
            rpcUrl: testnetRpcUrl,
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: OZTestnet.v070.wasmHash,
            webauthnVerifierAddress: OZTestnet.webauthnVerifier,
            deployerKeypair: deployer,
            authDigestSchemes: OZTestnet.authDigestSchemes
        )
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RpcRecordingURLProtocol.self]
        let session = URLSession(configuration: configuration)
        return OZSmartAccountKit(
            config: config,
            storage: config.storage,
            sorobanServer: SorobanServer(endpoint: config.rpcUrl, urlSession: session),
            relayerClient: nil,
            indexerClient: nil,
            ownedUrlSession: session
        )
    }

    private func rpcMethod(of body: Data) -> String? {
        let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
        return object?["method"] as? String
    }

    private func rpcResult(of body: Data) -> [String: Any]? {
        let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
        return object?["result"] as? [String: Any]
    }
}

/// A request to the RPC and the body of its response.
private struct RpcExchange: Sendable {
    let requestBody: Data
    let responseBody: Data
}

/// The recorded exchanges in the order of their completion.
private final class RpcRecording: @unchecked Sendable {

    private let lock = NSLock()
    private var recorded: [RpcExchange] = []

    var exchanges: [RpcExchange] {
        lock.lock(); defer { lock.unlock() }
        return recorded
    }

    func append(_ exchange: RpcExchange) {
        lock.lock(); defer { lock.unlock() }
        recorded.append(exchange)
    }

    func removeAll() {
        lock.lock(); defer { lock.unlock() }
        recorded.removeAll()
    }
}

/// Pass-through `URLProtocol` that forwards each request unchanged through its own session,
/// hands the response back unchanged, and records the request and response bodies.
private final class RpcRecordingURLProtocol: URLProtocol, @unchecked Sendable {

    /// `URLSession` creates the protocol instances itself, so the recording belongs to the type.
    static let recording = RpcRecording()

    private static let forwardingSession = URLSession(configuration: .ephemeral)

    private let taskLock = NSLock()
    private var forwardingTask: URLSessionDataTask?

    override class func canInit(with request: URLRequest) -> Bool {
        return true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        return request
    }

    override func startLoading() {
        let body = request.httpBody ?? request.httpBodyStream.map(RpcRecordingURLProtocol.readAll) ?? Data()
        var forwarded = request
        forwarded.httpBody = body
        let dataTask = RpcRecordingURLProtocol.forwardingSession.dataTask(with: forwarded) { [weak self] data, response, error in
            guard let self = self else { return }
            if let error = error {
                self.client?.urlProtocol(self, didFailWithError: error)
                return
            }
            let responseBody = data ?? Data()
            RpcRecordingURLProtocol.recording.append(RpcExchange(requestBody: body, responseBody: responseBody))
            if let response = response {
                self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            }
            self.client?.urlProtocol(self, didLoad: responseBody)
            self.client?.urlProtocolDidFinishLoading(self)
        }
        taskLock.lock()
        forwardingTask = dataTask
        taskLock.unlock()
        dataTask.resume()
    }

    override func stopLoading() {
        taskLock.lock()
        let dataTask = forwardingTask
        taskLock.unlock()
        dataTask?.cancel()
    }

    private static func readAll(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        return data
    }
}
