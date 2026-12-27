//
//  OZConstructorPoliciesIntegrationTests.swift
//  stellarsdkIntegrationTests
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

private let server = SorobanServer(endpoint: testnetRpcUrl)

/// Testnet integration tests for constructor-time policy installation: a wallet deployed with
/// `policies` installs them on the Default context rule via the contract constructor.
///
/// The deployer signs the deployment, so none of the tests asks the passkey for a signature.
final class OZConstructorPoliciesIntegrationTests: XCTestCase {

    /// A wallet deployed with a satisfiable threshold-one policy must carry that policy on
    /// its Default context rule when the rules are read back from the chain.
    func testDeployWithThresholdOnePolicyInstallsOnDefaultRule() async throws {
        let policies = [OZTestnet.thresholdPolicy: try OZPolicyInstallParams.simpleThreshold(threshold: 1).toScVal()]
        try await withDeployingKit(acceptedPolicySets: [policies]) { kit in
            let result = try await kit.walletOperations.createWallet(
                userName: "Constructor Policy Test",
                autoSubmit: true,
                policies: policies
            )
            XCTAssertFalse(result.contractId.isEmpty, "deploy must yield a contract address")
            _ = try await server.successfulTransaction(try XCTUnwrap(result.transactionHash))

            // Read back the Default rule and verify the policy was installed at construction.
            let rules = try await kit.contextRuleManager.listContextRules()
            let defaultRule = try XCTUnwrap(
                rules.first { $0.id == 0 },
                "the deployed wallet must expose its Default context rule"
            )
            XCTAssertTrue(
                defaultRule.policies.contains(OZTestnet.thresholdPolicy),
                "Default rule must carry the constructor-installed threshold policy, got: \(defaultRule.policies)"
            )
        }
    }

    /// A threshold of 2 exceeds the Default rule's single initial signer; the policy contract
    /// rejects the install during deploy simulation with `InvalidThreshold` (3201).
    func testDeployWithTwoOfOneThresholdFailsAtSimulationWithInvalidThreshold() async throws {
        // The app accepts the set, so the policy contract decides at simulation.
        let policies = [OZTestnet.thresholdPolicy: try OZPolicyInstallParams.simpleThreshold(threshold: 2).toScVal()]
        try await withDeployingKit(acceptedPolicySets: [policies]) { kit in
            var thrown: Error?
            do {
                _ = try await kit.walletOperations.createWallet(
                    userName: "Constructor Policy Negative Test",
                    autoSubmit: false,
                    policies: policies
                )
            } catch {
                thrown = error
            }
            let exception = try XCTUnwrap(
                thrown as? SmartAccountTransactionException,
                "createWallet must fail when the threshold exceeds the signer count, got: \(String(describing: thrown))"
            )
            let decoded = try XCTUnwrap(
                OZContractErrorCodes.decodeFromMessage(exception.message),
                "simulation error must carry a decodable contract error, got: \(exception.message)"
            )
            XCTAssertEqual(3201, decoded.code)
            XCTAssertEqual("InvalidThreshold", decoded.name)
            XCTAssertEqual("SimpleThresholdError", decoded.contract)
        }
    }

    /// `createWallet(autoSubmit: false)` leaves the kit disconnected; a later
    /// `deployPendingCredential(credentialId:)` confirms the deployment on-chain
    /// and connects to the same contract address.
    func testDeployPendingCredentialConnectsAfterConfirmedDeployment() async throws {
        try await withDeployingKit { kit in
            let created = try await kit.walletOperations.createWallet(
                userName: "Deferred Deploy Test",
                autoSubmit: false
            )
            XCTAssertFalse(kit.isConnected, "createWallet(autoSubmit: false) must not connect")
            XCTAssertNil(kit.contractId, "createWallet(autoSubmit: false) must leave contractId nil")

            let deployed = try await kit.walletOperations.deployPendingCredential(
                credentialId: created.credentialId
            )
            XCTAssertEqual(deployed.contractId, created.contractId)
            XCTAssertTrue(kit.isConnected, "kit must be connected after confirmed deployment")
            XCTAssertEqual(kit.contractId, deployed.contractId)
            XCTAssertEqual(kit.credentialId, created.credentialId)
            let record = try await kit.credentialManager.getCredential(credentialId: created.credentialId)
            XCTAssertEqual(record?.deploymentStatus, .deployed)
            XCTAssertEqual(record?.birthWasmHash, OZTestnet.v070.wasmHash)
        }
    }

    /// Runs `body` with a kit whose deployer is a new account, and checks that `body` asked for no
    /// passkey signature.
    private func withDeployingKit(
        acceptedPolicySets: [[String: SCValXDR]] = [],
        _ body: (OZSmartAccountKit) async throws -> Void
    ) async throws {
        let deployer = try await server.fundedKeyPair()
        let provider = SoftwareP256WebAuthnProvider()
        try await withKit(OZTestnet.v070, deployer: deployer, webauthnProvider: provider,
                          acceptedPolicySets: acceptedPolicySets, body)
        XCTAssertEqual(provider.authentications, 0)
    }
}
