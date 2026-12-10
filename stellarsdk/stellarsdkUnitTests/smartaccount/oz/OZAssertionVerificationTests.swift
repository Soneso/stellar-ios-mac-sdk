//
//  OZAssertionVerificationTests.swift
//  stellarsdkUnitTests
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import XCTest
@testable import stellarsdk

/// The fresh passkey assertion of a connect and its verification through the WebAuthn
/// verifier's `verify` simulation.
final class OZAssertionVerificationTests: XCTestCase {

    private let verifier = "CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC"
    private let wallet = "CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD2KM"
    private let credentialId = Data("cred".utf8)
    private var script: MockSorobanServerScript!
    private let provider = RecordingWebAuthnProvider()

    override func setUp() {
        super.setUp()
        script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
    }

    override func tearDown() {
        MockSorobanServer.deactivate()
        MockURLProtocol.reset()
        super.tearDown()
    }

    private func makeVerification(provider: WebAuthnProvider?) throws -> OZAssertionVerification {
        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: verifier,
            webauthnProvider: provider
        )
        return OZAssertionVerification(kit: MockOZSmartAccountKit(
            config: config, sorobanServer: MockSorobanServer.makeMockedSorobanServer()))
    }

    private func assertion() -> OZFreshAssertion {
        return OZFreshAssertion(challenge: Data(repeating: 9, count: 32),
                                result: RecordingWebAuthnFixtures.authenticationResult(credentialId: credentialId))
    }

    private var keyData: Data {
        return generatorPointPublicKey() + credentialId
    }

    // MARK: - Obtaining the assertion

    func test_obtain_withoutProvider_throwsNotSupported() async throws {
        do {
            _ = try await makeVerification(provider: nil).obtain(credentialId: credentialId, transports: nil)
            XCTFail("expected WebAuthnException.NotSupported")
        } catch is WebAuthnException.NotSupported {}
    }

    func test_obtain_signsAFreshChallengeForTheNamedCredential() async throws {
        provider.enqueueAuthenticate(RecordingWebAuthnFixtures.authenticationResult(credentialId: credentialId))
        provider.enqueueAuthenticate(RecordingWebAuthnFixtures.authenticationResult(credentialId: credentialId))
        let verification = try makeVerification(provider: provider)

        let first = try await verification.obtain(credentialId: credentialId, transports: ["internal"])
        let second = try await verification.obtain(credentialId: nil, transports: nil)

        XCTAssertEqual(first.challenge.count, 32)
        XCTAssertNotEqual(first.challenge, second.challenge)
        XCTAssertEqual(provider.authenticateCalls.map(\.challenge), [first.challenge, second.challenge])
        XCTAssertEqual(provider.authenticateCalls.first?.allowCredentials,
                       [WebAuthnAllowCredential(id: credentialId, transports: ["internal"])])
        XCTAssertNil(provider.authenticateCalls.last?.allowCredentials)
        XCTAssertEqual(first.credentialId, "Y3JlZA")
    }

    func test_obtain_ceremonyNamingAnotherCredential_throwsInvalidInput() async throws {
        provider.enqueueAuthenticate(RecordingWebAuthnFixtures.authenticationResult(credentialId: Data("other".utf8)))
        do {
            _ = try await makeVerification(provider: provider).obtain(credentialId: credentialId, transports: nil)
            XCTFail("expected InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(error.message.contains("instead of the requested Y3JlZA"), error.message)
        }
    }

    func test_obtain_providerErrors_surfaceAsWebAuthnErrors() async throws {
        provider.enqueueAuthenticateError(WebAuthnException.cancelled())
        provider.enqueueAuthenticateError(NSError(domain: "Authenticator", code: 7))
        let verification = try makeVerification(provider: provider)
        do {
            _ = try await verification.obtain(credentialId: credentialId, transports: nil)
            XCTFail("expected WebAuthnException.Cancelled")
        } catch is WebAuthnException.Cancelled {}
        do {
            _ = try await verification.obtain(credentialId: credentialId, transports: nil)
            XCTFail("expected WebAuthnException.AuthenticationFailed")
        } catch let error as WebAuthnException.AuthenticationFailed {
            XCTAssertEqual((error.cause as NSError?)?.domain, "Authenticator")
        }
    }

    // MARK: - Verifying through the verifier

    func test_verify_simulatesVerifyOfTheVerifierWithChallengeKeyAndSignature() async throws {
        script.enqueueVerifierAnswer(true)
        let fresh = assertion()

        try await makeVerification(provider: provider).verify(fresh, keyData: keyData, contractId: wallet)

        let body = try XCTUnwrap(script.simulateCalls.first)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let envelope = try TransactionEnvelopeXDR(xdr: try XCTUnwrap((json["params"] as? [String: Any])?["transaction"] as? String))
        guard case .invokeHostFunctionOp(let invoke)? = envelope.txOperations.first?.body,
              case .invokeContract(let call) = invoke.hostFunction else {
            return XCTFail("expected a contract call")
        }
        XCTAssertEqual(call.contractAddress.contractId, try verifier.decodeContractIdToHex())
        XCTAssertEqual(call.functionNameString, "verify")
        let signature = try OZWebAuthnSignature(
            authenticatorData: fresh.result.authenticatorData, clientData: fresh.result.clientDataJSON,
            signature: try SmartAccountUtils.normalizeSignature(fresh.result.signature))
        XCTAssertEqual(SCValXDR.vec(call.args).xdrEncoded,
                       SCValXDR.vec([.bytes(fresh.challenge), .bytes(keyData), .bytes(try signature.toAuthPayloadBytes())]).xdrEncoded)
    }

    func test_verify_classifiesTheSimulation() async throws {
        let ownership: (Error) -> String? = { ($0 as? SmartAccountWalletException.OwnershipUnverified)?.message }
        let simulationFailure: (Error) -> String? = { ($0 as? SmartAccountTransactionException.SimulationFailed)?.message }
        let cases: [(String, () -> Void, (Error) -> String?, String)] = [
            ("false", { self.script.enqueueVerifierAnswer(false) }, ownership, "verify returned false"),
            ("contract error", { self.script.enqueueSimulateError("HostError: Error(Contract, #3110)\nEvent log") },
             ownership, "Error(Contract, #3110)"),
            ("crypto", { self.script.enqueueSimulateError("HostError: Error(Crypto, InvalidInput)") },
             ownership, "Error(Crypto, InvalidInput)"),
            ("other host error", { self.script.enqueueSimulateError("HostError: Error(WasmVm, InvalidAction)") },
             simulationFailure, "Error(WasmVm, InvalidAction)"),
            ("no boolean", { self.script.enqueueSimulate(resultXdr: SCValXDR.void.xdrEncoded) },
             simulationFailure, "returned no boolean"),
            ("restore preamble", {
                var payload = OZPipelineFixtures.validSimulateTransactionResponse(resultXdr: SCValXDR.bool(true).xdrEncoded)
                payload["restorePreamble"] = ["transactionData": OZPipelineFixtures.transactionDataBase64(),
                                              "minResourceFee": "5000"]
                self.script.ingestSimulateResponse(payload: payload)
            }, simulationFailure, "restore of archived entries"),
            ("transport", { MockURLProtocol.requestHandler = { _ in .failure(MockURLProtocol.timeoutError) } },
             simulationFailure, "simulation request failed")
        ]
        for (name, answer, classification, detail) in cases {
            answer()
            do {
                try await makeVerification(provider: provider).verify(assertion(), keyData: keyData, contractId: wallet)
                XCTFail("expected a refusal for \(name)")
            } catch {
                guard let message = classification(error) else {
                    XCTFail("\(name): \(error)")
                    continue
                }
                XCTAssertTrue(message.contains(detail), "\(name): \(message)")
            }
        }
    }

    func test_verify_signatureThatIsNotStrictDer_throwsInvalidInput() async throws {
        let fresh = OZFreshAssertion(challenge: Data(repeating: 9, count: 32), result: WebAuthnAuthenticationResult(
            credentialId: credentialId, authenticatorData: Data(repeating: 1, count: 37),
            clientDataJSON: Data("{}".utf8), signature: Data([0x30, 0x81, 0x00])))
        do {
            try await makeVerification(provider: provider).verify(fresh, keyData: keyData, contractId: wallet)
            XCTFail("expected InvalidInput")
        } catch is SmartAccountValidationException.InvalidInput {}
        XCTAssertEqual(script.simulateCallCount, 0)
    }
}
