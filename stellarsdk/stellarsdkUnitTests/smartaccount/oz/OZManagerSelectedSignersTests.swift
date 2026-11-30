//
//  OZManagerSelectedSignersTests.swift
//  stellarsdkUnitTests
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import XCTest
@testable import stellarsdk

/// Unit tests verifying that selectedSigners and forceMethod parameters on
/// OZSignerManager, OZPolicyManager, and OZContextRuleManager are accepted
/// and routed correctly.
///
/// These tests cover input-validation paths that do not require a live
/// Soroban server. Each manager method is exercised in two scenarios:
/// - Not connected: throws ``SmartAccountWalletException/NotConnected`` regardless of
///   whether `selectedSigners` is supplied or empty.
/// - Connected with invalid input: throws the appropriate validation error,
///   confirming the method accepted the `selectedSigners` parameter and
///   reached the next validation stage.
///
/// Multi-signer fanout coverage is at the bottom (3-signer mix routing through multiSignerManager).
/// Network-dependent multi-signer signing is covered by integration tests.
final class OZManagerSelectedSignersTests: XCTestCase {

    // ========================================================================
    // MARK: - Fixtures
    // ========================================================================

    private let validContractId =
        "CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD2KM"
    private let validAccountAddress =
        "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ"
    private let validVerifierAddress =
        "CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD2KM"

    /// Builds a kit-config suitable for unit tests. The RPC URL points at a
    /// non-routable loopback port so any accidental reach to the network
    /// fails immediately with connection-refused rather than hitting the
    /// public Testnet endpoint.
    private func buildConfig() throws -> OZSmartAccountConfig {
        return try OZSmartAccountConfig(
            rpcUrl: "http://127.0.0.1:1",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: validVerifierAddress
        )
    }

    /// Builds a disconnected mock kit. Every method invocation under test
    /// should throw ``SmartAccountWalletException/NotConnected`` against this kit.
    private func disconnectedKit(
        contextRuleParser: OZContextRuleParser? = nil
    ) throws -> MockOZSmartAccountKit {
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        kit.signerManagerOverride = OZSignerManager(
            kit: kit,
            contextRuleParser: contextRuleParser
        )
        kit.policyManagerOverride = OZPolicyManager(kit: kit)
        return kit
    }

    /// Builds a connected mock kit bound to the deterministic test contract id
    /// and credential id pair. Used to verify validation reaches the field
    /// checks after `requireConnected()` succeeds.
    private func connectedKit(
        contextRuleParser: OZContextRuleParser? = nil
    ) throws -> MockOZSmartAccountKit {
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        kit.setConnectedState(
            credentialId: "test-credential-id",
            contractId: validContractId
        )
        kit.signerManagerOverride = OZSignerManager(
            kit: kit,
            contextRuleParser: contextRuleParser
        )
        kit.policyManagerOverride = OZPolicyManager(kit: kit)
        return kit
    }

    /// Builds a context-rule manager bound to the supplied kit. The manager
    /// isn't installed on the kit by default so tests that exercise
    /// context-rule routing instantiate it here.
    private func contextRuleManager(
        for kit: MockOZSmartAccountKit
    ) -> OZContextRuleManager {
        return OZContextRuleManager(kit: kit)
    }

    /// An `OZSelectedSigner.passkey` stub with empty bytes. Sufficient to drive
    /// the selectedSigners parameter without triggering keyData validation
    /// because every test in this file fails at an earlier validation stage.
    private func passkeySignerStub() -> OZSelectedSigner {
        return .passkey(
            credentialId: "test",
            credentialIdBytes: Data([0x01]),
            keyData: nil
        )
    }

    /// An `OZSelectedSigner.wallet` stub for the canonical test G-address.
    private func walletSignerStub() -> OZSelectedSigner {
        return .wallet(accountId: validAccountAddress)
    }

    /// Two-signer mix used across most cases: a passkey plus a wallet signer.
    private var multiSigners: [OZSelectedSigner] {
        return [passkeySignerStub(), walletSignerStub()]
    }

    /// Asserts the supplied closure throws ``SmartAccountWalletException/NotConnected``.
    private func assertNotConnected(
        _ block: () async throws -> Any,
        line: UInt = #line
    ) async {
        do {
            _ = try await block()
            XCTFail("expected SmartAccountWalletException.NotConnected", line: line)
        } catch is SmartAccountWalletException.NotConnected {
            // pass
        } catch {
            XCTFail(
                "expected SmartAccountWalletException.NotConnected, got: \(error)",
                line: line
            )
        }
    }

    /// Asserts the supplied closure throws ``SmartAccountValidationException/InvalidInput``.
    private func assertInvalidInput(
        _ block: () async throws -> Any,
        line: UInt = #line
    ) async {
        do {
            _ = try await block()
            XCTFail("expected SmartAccountValidationException.InvalidInput", line: line)
        } catch is SmartAccountValidationException.InvalidInput {
            // pass
        } catch {
            XCTFail(
                "expected SmartAccountValidationException.InvalidInput, got: \(error)",
                line: line
            )
        }
    }

    /// Asserts the supplied closure throws ``SmartAccountValidationException/InvalidAddress``.
    private func assertInvalidAddress(
        _ block: () async throws -> Any,
        line: UInt = #line
    ) async {
        do {
            _ = try await block()
            XCTFail("expected SmartAccountValidationException.InvalidAddress", line: line)
        } catch is SmartAccountValidationException.InvalidAddress {
            // pass
        } catch {
            XCTFail(
                "expected SmartAccountValidationException.InvalidAddress, got: \(error)",
                line: line
            )
        }
    }

    // ========================================================================
    // MARK: - OZSignerManager.addDelegated — selectedSigners
    // ========================================================================

    /// Disconnected kit must surface ``SmartAccountWalletException/NotConnected`` even
    /// when `selectedSigners` is populated.
    func test_addDelegated_notConnected_withSelectedSigners_throwsNotConnected() async throws {
        let kit = try disconnectedKit()
        await assertNotConnected {
            try await kit.signerManager.addDelegated(
                contextRuleId: 0,
                address: self.validAccountAddress,
                selectedSigners: self.multiSigners
            )
        }
    }

    /// Connected kit with a malformed address must reach the address
    /// validation stage and surface ``SmartAccountValidationException/InvalidAddress``.
    func test_addDelegated_connected_withSelectedSigners_reachesAddressValidation() async throws {
        let kit = try connectedKit()
        await assertInvalidAddress {
            try await kit.signerManager.addDelegated(
                contextRuleId: 0,
                address: "INVALID",
                selectedSigners: self.multiSigners
            )
        }
    }

    // ========================================================================
    // MARK: - OZSignerManager.addEd25519 — selectedSigners
    // ========================================================================

    /// Disconnected kit must surface ``SmartAccountWalletException/NotConnected``.
    func test_addEd25519_notConnected_withSelectedSigners_throwsNotConnected() async throws {
        let kit = try disconnectedKit()
        await assertNotConnected {
            try await kit.signerManager.addEd25519(
                contextRuleId: 0,
                verifierAddress: self.validVerifierAddress,
                publicKey: Data(count: 32),
                selectedSigners: self.multiSigners
            )
        }
    }

    /// Connected kit with a wrong-sized public key must reach the key-size
    /// validation stage.
    func test_addEd25519_connected_withSelectedSigners_reachesKeyValidation() async throws {
        let kit = try connectedKit()
        await assertInvalidInput {
            try await kit.signerManager.addEd25519(
                contextRuleId: 0,
                verifierAddress: self.validVerifierAddress,
                publicKey: Data(count: 10),
                selectedSigners: self.multiSigners
            )
        }
    }

    // ========================================================================
    // MARK: - OZSignerManager.addPasskey — selectedSigners
    // ========================================================================

    /// Disconnected kit must surface ``SmartAccountWalletException/NotConnected`` from
    /// `addPasskey` regardless of the public-key shape.
    func test_addPasskey_notConnected_withSelectedSigners_throwsNotConnected() async throws {
        let kit = try disconnectedKit()
        await assertNotConnected {
            try await kit.signerManager.addPasskey(
                contextRuleId: 0,
                publicKey: Data(count: 65),
                credentialId: Data(count: 16),
                selectedSigners: self.multiSigners
            )
        }
    }

    /// Connected kit with a wrong-sized public key must reach the key-size
    /// validation stage.
    func test_addPasskey_connected_withSelectedSigners_reachesKeyValidation() async throws {
        let kit = try connectedKit()
        await assertInvalidInput {
            try await kit.signerManager.addPasskey(
                contextRuleId: 0,
                publicKey: Data(count: 10),
                credentialId: Data(count: 16),
                selectedSigners: self.multiSigners
            )
        }
    }

    // ========================================================================
    // MARK: - OZSignerManager.removeSigner — selectedSigners
    // ========================================================================

    /// Disconnected kit must surface ``SmartAccountWalletException/NotConnected``.
    func test_removeSigner_byId_notConnected_withSelectedSigners_throwsNotConnected() async throws {
        let kit = try disconnectedKit()
        await assertNotConnected {
            try await kit.signerManager.removeSigner(
                contextRuleId: 0,
                signerId: 1,
                selectedSigners: self.multiSigners
            )
        }
    }

    /// Disconnected kit must surface ``SmartAccountWalletException/NotConnected`` from
    /// the value-based remove overload.
    func test_removeSignerBySigner_notConnected_throwsNotConnected() async throws {
        let kit = try disconnectedKit()
        let signer = try OZDelegatedSigner(address: validAccountAddress)
        await assertNotConnected {
            try await kit.signerManager.removeSignerBySigner(
                contextRuleId: 0,
                signer: signer,
                selectedSigners: self.multiSigners
            )
        }
    }

    // ========================================================================
    // MARK: - OZPolicyManager.addPolicy — selectedSigners
    // ========================================================================

    /// Disconnected kit must surface ``SmartAccountWalletException/NotConnected``.
    func test_addPolicy_notConnected_withSelectedSigners_throwsNotConnected() async throws {
        let kit = try disconnectedKit()
        await assertNotConnected {
            try await kit.policyManager.addPolicy(
                contextRuleId: 0,
                policyAddress: self.validContractId,
                installParams: .void,
                selectedSigners: self.multiSigners
            )
        }
    }

    /// Connected kit with a malformed policy address must reach the address
    /// validation stage.
    func test_addPolicy_connected_withSelectedSigners_reachesAddressValidation() async throws {
        let kit = try connectedKit()
        await assertInvalidAddress {
            try await kit.policyManager.addPolicy(
                contextRuleId: 0,
                policyAddress: "INVALID",
                installParams: .void,
                selectedSigners: self.multiSigners
            )
        }
    }

    // ========================================================================
    // MARK: - OZPolicyManager.removePolicy — selectedSigners
    // ========================================================================

    /// Disconnected kit must surface ``SmartAccountWalletException/NotConnected``.
    func test_removePolicy_byId_notConnected_withSelectedSigners_throwsNotConnected() async throws {
        let kit = try disconnectedKit()
        await assertNotConnected {
            try await kit.policyManager.removePolicy(
                contextRuleId: 0,
                policyId: 1,
                selectedSigners: self.multiSigners
            )
        }
    }

    /// Address-based remove overload accepts the `selectedSigners` parameter
    /// and surfaces a ``SmartAccountValidationException/InvalidInput`` from the address
    /// resolution stage when the rule cannot be located against the disconnected
    /// kit's empty stub context-rule manager. The iOS pipeline performs the
    /// rule-id resolution before the connected-state check, so the surfaced
    /// error names the missing rule rather than the missing wallet.
    func test_removePolicyByAddress_notConnected_reachesContextRuleResolution() async throws {
        let kit = try disconnectedKit()
        await assertInvalidInput {
            try await kit.policyManager.removePolicyByAddress(
                contextRuleId: 0,
                policyAddress: self.validContractId,
                selectedSigners: self.multiSigners
            )
        }
    }

    // ========================================================================
    // MARK: - OZContextRuleManager.updateName — selectedSigners
    // ========================================================================

    /// Disconnected kit must surface ``SmartAccountWalletException/NotConnected``.
    func test_updateName_notConnected_withSelectedSigners_throwsNotConnected() async throws {
        let kit = try disconnectedKit()
        let manager = contextRuleManager(for: kit)
        await assertNotConnected {
            try await manager.updateName(
                id: 0,
                name: "New Name",
                selectedSigners: self.multiSigners
            )
        }
    }

    /// Connected kit with an empty name must reach the input validation stage.
    func test_updateName_connected_withSelectedSigners_reachesInputValidation() async throws {
        let kit = try connectedKit()
        let manager = contextRuleManager(for: kit)
        await assertInvalidInput {
            try await manager.updateName(
                id: 0,
                name: "",
                selectedSigners: self.multiSigners
            )
        }
    }

    // ========================================================================
    // MARK: - OZContextRuleManager.updateValidUntil — selectedSigners
    // ========================================================================

    /// Disconnected kit must surface ``SmartAccountWalletException/NotConnected``.
    func test_updateValidUntil_notConnected_withSelectedSigners_throwsNotConnected() async throws {
        let kit = try disconnectedKit()
        let manager = contextRuleManager(for: kit)
        await assertNotConnected {
            try await manager.updateValidUntil(
                id: 0,
                validUntil: 100,
                selectedSigners: self.multiSigners
            )
        }
    }

    // ========================================================================
    // MARK: - OZSignerManager.addNewPasskeySigner — selectedSigners
    // ========================================================================

    /// Disconnected kit must surface ``SmartAccountWalletException/NotConnected`` from the
    /// composite `addNewPasskeySigner` flow before any WebAuthn ceremony runs.
    func test_addNewPasskeySigner_notConnected_withSelectedSigners_throwsNotConnected() async throws {
        let kit = try disconnectedKit()
        await assertNotConnected {
            try await kit.signerManager.addNewPasskeySigner(
                contextRuleId: 0,
                userName: "test",
                selectedSigners: self.multiSigners
            )
        }
    }

    // ========================================================================
    // MARK: - Default `selectedSigners` parameter (empty list)
    // ========================================================================

    /// Calling `addDelegated` without `selectedSigners` must compile and use
    /// the empty-list default.
    func test_addDelegated_defaultSelectedSigners_isEmptyList() async throws {
        let kit = try disconnectedKit()
        await assertNotConnected {
            try await kit.signerManager.addDelegated(
                contextRuleId: 0,
                address: self.validAccountAddress
            )
        }
    }

    /// Calling `removeSigner` without `selectedSigners` must compile and use
    /// the empty-list default.
    func test_removeSigner_defaultSelectedSigners_isEmptyList() async throws {
        let kit = try disconnectedKit()
        await assertNotConnected {
            try await kit.signerManager.removeSigner(
                contextRuleId: 0,
                signerId: 1
            )
        }
    }

    /// Calling `addPolicy` without `selectedSigners` must compile and use the
    /// empty-list default.
    func test_addPolicy_defaultSelectedSigners_isEmptyList() async throws {
        let kit = try disconnectedKit()
        await assertNotConnected {
            try await kit.policyManager.addPolicy(
                contextRuleId: 0,
                policyAddress: self.validContractId,
                installParams: .void
            )
        }
    }

    /// Calling `removePolicy(id:)` without `selectedSigners` must compile and
    /// use the empty-list default.
    func test_removePolicy_defaultSelectedSigners_isEmptyList() async throws {
        let kit = try disconnectedKit()
        await assertNotConnected {
            try await kit.policyManager.removePolicy(
                contextRuleId: 0,
                policyId: 1
            )
        }
    }

    /// Calling `updateName` without `selectedSigners` must compile and use the
    /// empty-list default.
    func test_updateName_defaultSelectedSigners_isEmptyList() async throws {
        let kit = try disconnectedKit()
        let manager = contextRuleManager(for: kit)
        await assertNotConnected {
            try await manager.updateName(id: 0, name: "Test")
        }
    }

    /// Calling `updateValidUntil` without `selectedSigners` must compile and
    /// use the empty-list default.
    func test_updateValidUntil_defaultSelectedSigners_isEmptyList() async throws {
        let kit = try disconnectedKit()
        let manager = contextRuleManager(for: kit)
        await assertNotConnected {
            try await manager.updateValidUntil(id: 0, validUntil: 100)
        }
    }

    // ========================================================================
    // MARK: - OZContextRuleManager.addContextRule — selectedSigners
    // ========================================================================

    /// Disconnected kit must surface ``SmartAccountWalletException/NotConnected`` from
    /// `addContextRule` regardless of `selectedSigners`.
    func test_addContextRule_withSelectedSigners_notConnected() async throws {
        let kit = try disconnectedKit()
        let manager = contextRuleManager(for: kit)
        await assertNotConnected {
            try await manager.addContextRule(
                contextType: .defaultRule,
                name: "TestRule",
                signers: [],
                selectedSigners: self.multiSigners
            )
        }
    }

    /// Calling `addContextRule` without `selectedSigners` must compile and
    /// use the empty-list default.
    func test_addContextRule_defaultSelectedSigners() async throws {
        let kit = try disconnectedKit()
        let manager = contextRuleManager(for: kit)
        await assertNotConnected {
            try await manager.addContextRule(
                contextType: .defaultRule,
                name: "TestRule",
                signers: []
            )
        }
    }

    // ========================================================================
    // MARK: - OZContextRuleManager.removeContextRule — selectedSigners
    // ========================================================================

    /// Disconnected kit must surface ``SmartAccountWalletException/NotConnected`` from
    /// `removeContextRule` regardless of `selectedSigners`.
    func test_removeContextRule_withSelectedSigners_notConnected() async throws {
        let kit = try disconnectedKit()
        let manager = contextRuleManager(for: kit)
        await assertNotConnected {
            try await manager.removeContextRule(
                id: 0,
                selectedSigners: self.multiSigners
            )
        }
    }

    /// Calling `removeContextRule` without `selectedSigners` must compile and
    /// use the empty-list default.
    func test_removeContextRule_defaultSelectedSigners() async throws {
        let kit = try disconnectedKit()
        let manager = contextRuleManager(for: kit)
        await assertNotConnected {
            try await manager.removeContextRule(id: 0)
        }
    }

    // ========================================================================
    // MARK: - forceMethod parameter — accepted by manager methods
    // ========================================================================

    /// `addDelegated` accepts `forceMethod` and routes correctly while still
    /// surfacing ``SmartAccountWalletException/NotConnected`` from the disconnected kit.
    func test_addDelegated_withForceMethod_notConnected() async throws {
        let kit = try disconnectedKit()
        await assertNotConnected {
            try await kit.signerManager.addDelegated(
                contextRuleId: 0,
                address: self.validAccountAddress,
                forceMethod: .rpc
            )
        }
    }

    /// `removePolicy(id:)` accepts `forceMethod`.
    func test_removePolicy_withForceMethod_notConnected() async throws {
        let kit = try disconnectedKit()
        await assertNotConnected {
            try await kit.policyManager.removePolicy(
                contextRuleId: 0,
                policyId: 1,
                forceMethod: .rpc
            )
        }
    }

    /// `updateName` accepts the default `forceMethod` (`nil`).
    func test_updateName_defaultForceMethod() async throws {
        let kit = try disconnectedKit()
        let manager = contextRuleManager(for: kit)
        await assertNotConnected {
            try await manager.updateName(id: 0, name: "Test")
        }
    }

    /// `addContextRule` accepts `forceMethod`.
    func test_addContextRule_withForceMethod_notConnected() async throws {
        let kit = try disconnectedKit()
        let manager = contextRuleManager(for: kit)
        await assertNotConnected {
            try await manager.addContextRule(
                contextType: .defaultRule,
                name: "TestRule",
                signers: [],
                forceMethod: .relayer
            )
        }
    }

    /// `removeContextRule` accepts `forceMethod`.
    func test_removeContextRule_withForceMethod_notConnected() async throws {
        let kit = try disconnectedKit()
        let manager = contextRuleManager(for: kit)
        await assertNotConnected {
            try await manager.removeContextRule(id: 0, forceMethod: .rpc)
        }
    }

    /// `removeSigner(id:)` accepts `forceMethod`.
    func test_removeSigner_withForceMethod_notConnected() async throws {
        let kit = try disconnectedKit()
        await assertNotConnected {
            try await kit.signerManager.removeSigner(
                contextRuleId: 0,
                signerId: 1,
                forceMethod: .rpc
            )
        }
    }

    /// `updateValidUntil` accepts `forceMethod`.
    func test_updateValidUntil_withForceMethod_notConnected() async throws {
        let kit = try disconnectedKit()
        let manager = contextRuleManager(for: kit)
        await assertNotConnected {
            try await manager.updateValidUntil(
                id: 0,
                validUntil: 100,
                forceMethod: .relayer
            )
        }
    }

    /// `addSpendingLimit` accepts `forceMethod`.
    func test_addSpendingLimit_withForceMethod_notConnected() async throws {
        let kit = try disconnectedKit()
        await assertNotConnected {
            try await kit.policyManager.addSpendingLimit(
                contextRuleId: 0,
                policyAddress: self.validContractId,
                spendingLimit: "100",
                periodLedgers: 17_280,
                forceMethod: .rpc
            )
        }
    }

    // ========================================================================
    // MARK: - Multi-signer fanout (3-signer mix)
    // ========================================================================

    /// Three-signer mix routes through the multi-signer submitter when the
    /// caller passes a non-empty `selectedSigners` list.
    ///
    /// Verifies that ``OZSignerManager`` forwards the host function and the
    /// full three-entry signer list to
    /// ``OZSmartAccountKitProtocol/multiSignerManager`` rather than going
    /// through the kit's transaction operations directly.
    func test_submitWithMultipleSigners_threeSigners_passkey_delegated_ed25519_collectsAllSignatures() async throws {
        let kit = try connectedKit()
        let recordingSubmitter = MockOZMultiSignerManager(kit: kit)
        kit.multiSignerManagerOverride = recordingSubmitter

        let firstPasskey = OZSelectedSigner.passkey(
            credentialId: "cred-A",
            credentialIdBytes: Data([0x0A, 0x0A]),
            keyData: Data(repeating: 0xAA, count: 65)
        )
        let walletEntry = OZSelectedSigner.wallet(accountId: validAccountAddress)
        let secondPasskey = OZSelectedSigner.passkey(
            credentialId: "cred-B",
            credentialIdBytes: Data([0x0B, 0x0B]),
            keyData: Data(repeating: 0xBB, count: 65)
        )
        let signers: [OZSelectedSigner] = [firstPasskey, walletEntry, secondPasskey]

        let result = try await kit.signerManager.addDelegated(
            contextRuleId: 0,
            address: validAccountAddress,
            selectedSigners: signers
        )

        XCTAssertTrue(result.success)
        XCTAssertEqual(recordingSubmitter.invocations.count, 1)
        let recorded = recordingSubmitter.invocations[0]
        XCTAssertEqual(recorded.mutationIntent, .admin)
        XCTAssertEqual(recorded.selectedSigners.count, 3)
        XCTAssertEqual(recorded.selectedSigners, signers)
    }

    /// Mixed passkey + wallet selectedSigners both reach the multi-signer
    /// submitter; the passkey-key-data and wallet-address shapes are
    /// preserved end-to-end.
    func test_submitWithMultipleSigners_passkey_plus_wallet_resolvesContextRulesForBothSignerKinds() async throws {
        let kit = try connectedKit()
        let recordingSubmitter = MockOZMultiSignerManager(kit: kit)
        kit.multiSignerManagerOverride = recordingSubmitter

        let signers: [OZSelectedSigner] = [
            .passkey(
                credentialId: "cred-A",
                credentialIdBytes: Data([0x01]),
                keyData: Data(repeating: 0x11, count: 65)
            ),
            .wallet(accountId: validAccountAddress)
        ]

        _ = try await kit.policyManager.addSimpleThreshold(
            contextRuleId: 0,
            policyAddress: validContractId,
            threshold: 2,
            selectedSigners: signers
        )

        XCTAssertEqual(recordingSubmitter.invocations.count, 1)
        let recorded = recordingSubmitter.invocations[0]
        XCTAssertEqual(recorded.mutationIntent, .admin)
        XCTAssertEqual(recorded.selectedSigners.count, 2)
        guard case .passkey(let cid, let cidBytes, let keyData, _) = recorded.selectedSigners[0] else {
            return XCTFail("first signer must remain a passkey entry")
        }
        XCTAssertEqual(cid, "cred-A")
        XCTAssertEqual(cidBytes, Data([0x01]))
        XCTAssertEqual(keyData, Data(repeating: 0x11, count: 65))
        guard case .wallet(let accountId) = recorded.selectedSigners[1] else {
            return XCTFail("second signer must remain a wallet entry")
        }
        XCTAssertEqual(accountId, validAccountAddress)
    }

    /// When the multi-signer submitter throws partway through a three-signer
    /// ceremony, the manager surfaces the error without further routing.
    /// Models the behavior expected when a single signer cancels the ceremony
    /// (the submitter detects it and throws).
    func test_submitWithMultipleSigners_threeSigners_oneCancelled_failsFastNoFurtherPrompts() async throws {
        let kit = try connectedKit()
        let recordingSubmitter = MockOZMultiSignerManager(kit: kit)
        recordingSubmitter.throwOnSubmit = WebAuthnException.Cancelled(
            message: "User cancelled"
        )
        kit.multiSignerManagerOverride = recordingSubmitter

        let signers: [OZSelectedSigner] = [
            passkeySignerStub(),
            walletSignerStub(),
            passkeySignerStub()
        ]

        do {
            _ = try await kit.signerManager.addDelegated(
                contextRuleId: 0,
                address: validAccountAddress,
                selectedSigners: signers
            )
            XCTFail("expected WebAuthnException.Cancelled")
        } catch is WebAuthnException.Cancelled {
            // pass
        } catch {
            XCTFail("expected WebAuthnException.Cancelled, got: \(error)")
        }
        XCTAssertEqual(recordingSubmitter.invocations.count, 1)
    }

    // ========================================================================
    // OZSelectedSigner.passkey transport propagation
    // ========================================================================

    // ========================================================================
    // MARK: - Ed25519 routing through sibling managers
    // ========================================================================

    /// `addContextRule` routes an Ed25519 signer through the multi-signer
    /// submitter unchanged. The recording submitter captures the full signer
    /// list so the test can confirm the Ed25519 arm is preserved end-to-end.
    func test_addContextRule_withEd25519SelectedSigner_routesThroughMultiSignerManager() async throws {
        let kit = try connectedKit()
        let recordingSubmitter = MockOZMultiSignerManager(kit: kit)
        kit.multiSignerManagerOverride = recordingSubmitter

        let ed25519Signer = OZSelectedSigner.ed25519(
            verifierAddress: validVerifierAddress,
            publicKey: Data(repeating: 0x11, count: 32)
        )
        let signers: [OZSelectedSigner] = [passkeySignerStub(), ed25519Signer]

        // addContextRule validates that at least one context-rule signer (OZSmartAccountSigner) is
        // present. Supply a delegated signer so the validation passes before the routing hop.
        let contextRuleSigner = try OZDelegatedSigner(address: validAccountAddress)
        _ = try await contextRuleManager(for: kit).addContextRule(
            contextType: .defaultRule,
            name: "TestRule",
            signers: [contextRuleSigner],
            selectedSigners: signers
        )

        XCTAssertEqual(recordingSubmitter.invocations.count, 1)
        let recorded = recordingSubmitter.invocations[0]
        XCTAssertEqual(recorded.mutationIntent, .admin)
        XCTAssertEqual(recorded.selectedSigners.count, 2)
        guard case .ed25519(let verifier, let key) = recorded.selectedSigners[1] else {
            return XCTFail("second signer must remain an Ed25519 entry")
        }
        XCTAssertEqual(verifier, validVerifierAddress)
        XCTAssertEqual(key, Data(repeating: 0x11, count: 32))
    }

    /// `addPasskey` (signer manager) routes an Ed25519 signer through the
    /// multi-signer submitter; the Ed25519 arm is preserved verbatim.
    func test_addPasskey_withEd25519SelectedSigner_routesThroughMultiSignerManager() async throws {
        let kit = try connectedKit()
        let recordingSubmitter = MockOZMultiSignerManager(kit: kit)
        kit.multiSignerManagerOverride = recordingSubmitter

        let ed25519Signer = OZSelectedSigner.ed25519(
            verifierAddress: validVerifierAddress,
            publicKey: Data(repeating: 0x22, count: 32)
        )
        let signers: [OZSelectedSigner] = [ed25519Signer]

        // addPasskey validates that publicKey starts with 0x04 (uncompressed secp256r1).
        var rawKey = Data(count: 65)
        rawKey[0] = 0x04
        _ = try await kit.signerManager.addPasskey(
            contextRuleId: 0,
            publicKey: rawKey,
            credentialId: Data(count: 16),
            selectedSigners: signers
        )

        XCTAssertEqual(recordingSubmitter.invocations.count, 1)
        let recorded = recordingSubmitter.invocations[0]
        XCTAssertEqual(recorded.mutationIntent, .admin)
        XCTAssertEqual(recorded.selectedSigners.count, 1)
        guard case .ed25519(let verifier, let key) = recorded.selectedSigners[0] else {
            return XCTFail("signer must remain an Ed25519 entry after routing")
        }
        XCTAssertEqual(verifier, validVerifierAddress)
        XCTAssertEqual(key, Data(repeating: 0x22, count: 32))
    }

    /// `addSimpleThreshold` (policy manager) routes a three-entry signer list
    /// that includes a passkey, a wallet, and an Ed25519 signer. All three must
    /// reach the recording submitter in declaration order.
    func test_addSimpleThreshold_withEd25519InThreeSignerMix_preservesAllSigners() async throws {
        let kit = try connectedKit()
        let recordingSubmitter = MockOZMultiSignerManager(kit: kit)
        kit.multiSignerManagerOverride = recordingSubmitter

        let ed25519Signer = OZSelectedSigner.ed25519(
            verifierAddress: validVerifierAddress,
            publicKey: Data(repeating: 0x33, count: 32)
        )
        let signers: [OZSelectedSigner] = [
            .passkey(
                credentialId: "cred-A",
                credentialIdBytes: Data([0x0A]),
                keyData: Data(repeating: 0xAA, count: 65)
            ),
            .wallet(accountId: validAccountAddress),
            ed25519Signer
        ]

        _ = try await kit.policyManager.addSimpleThreshold(
            contextRuleId: 0,
            policyAddress: validContractId,
            threshold: 2,
            selectedSigners: signers
        )

        XCTAssertEqual(recordingSubmitter.invocations.count, 1)
        let recorded = recordingSubmitter.invocations[0]
        XCTAssertEqual(recorded.mutationIntent, .admin)
        XCTAssertEqual(recorded.selectedSigners.count, 3)

        guard case .passkey(let cid, _, _, _) = recorded.selectedSigners[0] else {
            return XCTFail("first signer must remain a passkey entry")
        }
        XCTAssertEqual(cid, "cred-A")

        guard case .wallet(let accountId) = recorded.selectedSigners[1] else {
            return XCTFail("second signer must remain a wallet entry")
        }
        XCTAssertEqual(accountId, validAccountAddress)

        guard case .ed25519(let verifier, let key) = recorded.selectedSigners[2] else {
            return XCTFail("third signer must remain an Ed25519 entry")
        }
        XCTAssertEqual(verifier, validVerifierAddress)
        XCTAssertEqual(key, Data(repeating: 0x33, count: 32))
    }

    /// `OZSelectedSigner.passkey` carries optional `transports` hints that must
    /// flow through the multi-signer pipeline unchanged. The recording
    /// submitter captures the signer set received by the manager so we can
    /// confirm that the transport list is preserved across the routing hop.
    /// The downstream `WebAuthnAllowCredential` propagation is verified at the
    /// signing-pipeline integration layer; here we lock down the routing
    /// fidelity that the public `OZSelectedSigner` shape promises.
    func test_selectedSigner_passkey_transports_propagatesThroughRouting() async throws {
        let kit = try connectedKit()
        let recordingSubmitter = MockOZMultiSignerManager(kit: kit)
        kit.multiSignerManagerOverride = recordingSubmitter

        let transports: [String] = ["internal", "hybrid"]
        let signers: [OZSelectedSigner] = [
            .passkey(
                credentialId: "cred-with-transports",
                credentialIdBytes: Data([0x01, 0x02]),
                keyData: Data(repeating: 0xAA, count: 65),
                transports: transports
            )
        ]

        _ = try await kit.policyManager.addSimpleThreshold(
            contextRuleId: 0,
            policyAddress: validContractId,
            threshold: 1,
            selectedSigners: signers
        )

        XCTAssertEqual(recordingSubmitter.invocations.count, 1)
        let recorded = recordingSubmitter.invocations[0]
        XCTAssertEqual(recorded.mutationIntent, .admin)
        XCTAssertEqual(recorded.selectedSigners.count, 1)

        guard case .passkey(_, _, _, let recordedTransports) = recorded.selectedSigners[0] else {
            return XCTFail("first signer must remain a passkey entry")
        }
        XCTAssertEqual(
            recordedTransports,
            transports,
            "transports list must propagate verbatim through the routing hop"
        )
    }

    /// Every submitting manager method hands `resolveContextRuleIds` to the multi-signer submitter.
    func test_submittingMethods_selectedSignersAndResolver_handTheCallbackToTheMultiSignerSubmitter() async throws {
        let signer = try OZDelegatedSigner(address: validAccountAddress)
        let rule = OZParsedContextRule(
            id: 0,
            contextType: .defaultRule,
            name: "rule-0",
            signers: [signer],
            signerIds: [7],
            policies: [validVerifierAddress],
            policyIds: [9],
            validUntil: nil
        )
        let parser = FixedRuleParser(rule: rule)
        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(contractAddress: validContractId)
        let selected = multiSigners
        var passkeyPublicKey = Data(count: 65)
        passkeyPublicKey[0] = 0x04
        let publicKey = passkeyPublicKey

        typealias Call = (MockOZSmartAccountKit, @escaping OZResolveContextRuleIds) async throws -> Void
        let cases: [(name: String, call: Call)] = [
            ("addPasskey", { kit, r in _ = try await kit.signerManager.addPasskey(contextRuleId: 0, publicKey: publicKey, credentialId: Data(count: 16), selectedSigners: selected, resolveContextRuleIds: r) }),
            ("addDelegated", { kit, r in _ = try await kit.signerManager.addDelegated(contextRuleId: 0, address: self.validAccountAddress, selectedSigners: selected, resolveContextRuleIds: r) }),
            ("addEd25519", { kit, r in _ = try await kit.signerManager.addEd25519(contextRuleId: 0, verifierAddress: self.validVerifierAddress, publicKey: Data(repeating: 0x22, count: 32), selectedSigners: selected, resolveContextRuleIds: r) }),
            ("removeSigner", { kit, r in _ = try await kit.signerManager.removeSigner(contextRuleId: 0, signerId: 1, selectedSigners: selected, resolveContextRuleIds: r) }),
            ("removeSignerBySigner", { kit, r in _ = try await kit.signerManager.removeSignerBySigner(contextRuleId: 0, signer: signer, selectedSigners: selected, resolveContextRuleIds: r) }),
            ("addSimpleThreshold", { kit, r in _ = try await kit.policyManager.addSimpleThreshold(contextRuleId: 0, policyAddress: self.validVerifierAddress, threshold: 1, selectedSigners: selected, resolveContextRuleIds: r) }),
            ("addWeightedThreshold", { kit, r in _ = try await kit.policyManager.addWeightedThreshold(contextRuleId: 0, policyAddress: self.validVerifierAddress, signerWeights: [OZSignerWeightEntry(signer: signer, weight: 1)], threshold: 1, selectedSigners: selected, resolveContextRuleIds: r) }),
            ("addSpendingLimit", { kit, r in _ = try await kit.policyManager.addSpendingLimit(contextRuleId: 0, policyAddress: self.validVerifierAddress, spendingLimit: "10", periodLedgers: 100, selectedSigners: selected, resolveContextRuleIds: r) }),
            ("removePolicy", { kit, r in _ = try await kit.policyManager.removePolicy(contextRuleId: 0, policyId: 1, selectedSigners: selected, resolveContextRuleIds: r) }),
            ("removePolicyByAddress", { kit, r in _ = try await kit.policyManager.removePolicyByAddress(contextRuleId: 0, policyAddress: self.validVerifierAddress, selectedSigners: selected, resolveContextRuleIds: r) }),
            ("addPolicy", { kit, r in _ = try await kit.policyManager.addPolicy(contextRuleId: 0, policyAddress: self.validVerifierAddress, installParams: .void, selectedSigners: selected, resolveContextRuleIds: r) }),
            ("addContextRule", { kit, r in _ = try await self.contextRuleManager(for: kit).addContextRule(contextType: .defaultRule, name: "rule", signers: [signer], selectedSigners: selected, resolveContextRuleIds: r) }),
            ("updateName", { kit, r in _ = try await self.contextRuleManager(for: kit).updateName(id: 1, name: "rule", selectedSigners: selected, resolveContextRuleIds: r) }),
            ("updateValidUntil", { kit, r in _ = try await self.contextRuleManager(for: kit).updateValidUntil(id: 1, validUntil: 2000, selectedSigners: selected, resolveContextRuleIds: r) }),
            ("removeContextRule", { kit, r in _ = try await self.contextRuleManager(for: kit).removeContextRule(id: 1, selectedSigners: selected, resolveContextRuleIds: r) })
        ]

        for testCase in cases {
            let kit = try connectedKit(contextRuleParser: parser)
            kit.policyManagerOverride = OZPolicyManager(kit: kit, contextRuleParser: parser)
            let recordingSubmitter = MockOZMultiSignerManager(kit: kit)
            kit.multiSignerManagerOverride = recordingSubmitter

            do {
                try await testCase.call(kit) { _, _ in [42] }
            } catch {
                XCTFail("\(testCase.name): \(error)")
                continue
            }
            guard recordingSubmitter.invocations.count == 1,
                  let resolver = recordingSubmitter.invocations[0].resolveContextRuleIds else {
                XCTFail("\(testCase.name): the multi-signer submitter received no callback")
                continue
            }
            XCTAssertEqual(
                recordingSubmitter.invocations[0].mutationIntent,
                .admin,
                "\(testCase.name): manager submission must pass admin intent"
            )
            let ids = try await resolver(entry, 0)
            XCTAssertEqual(ids, [UInt32(42)], "\(testCase.name): the multi-signer submitter must receive the callback")
        }
    }

    // ========================================================================
    // MARK: - Admin mutation intent across all manager submission paths
    // ========================================================================

    /// Converts an `invokeContract` host function into a matching smart-account
    /// authorization entry whose root invocation equals that host function.
    private func matchingRootEntry(for hostFunction: HostFunctionXDR) throws -> SorobanAuthorizationEntryXDR {
        guard case .invokeContract(let invokeArgs) = hostFunction else {
            throw SmartAccountValidationException.InvalidInput(message: "expected invokeContract host function")
        }
        let credentials = SorobanAddressCredentialsXDR(
            address: try SCAddressXDR(contractId: validContractId),
            nonce: 1,
            signatureExpirationLedger: 0,
            signature: .void
        )
        return SorobanAuthorizationEntryXDR(
            credentials: .address(credentials),
            rootInvocation: SorobanAuthorizedInvocationXDR(
                function: .contractFn(invokeArgs),
                subInvocations: []
            )
        )
    }

    /// Every submitting method of `OZSignerManager`, `OZPolicyManager` and
    /// `OZContextRuleManager` passes `.admin` through both submission routes
    /// (single-signer real pipeline and multi-signer real pipeline) so a
    /// simulated root matching the built host function signs and submits.
    func test_allSubmittingManagerMethods_passAdminIntent_onSingleAndMultiSignerPipelines() async throws {
        let signer = try OZDelegatedSigner(address: validAccountAddress)
        let rule = OZParsedContextRule(
            id: 0,
            contextType: .defaultRule,
            name: "rule-0",
            signers: [signer],
            signerIds: [7],
            policies: [validVerifierAddress],
            policyIds: [9],
            validUntil: nil
        )
        let parser = FixedRuleParser(rule: rule)
        var passkeyPublicKey = Data(count: 65)
        passkeyPublicKey[0] = 0x04
        let publicKey = passkeyPublicKey
        let passkeyCredId = Data(count: 16)
        let ed25519Key = Data(repeating: 0x22, count: 32)
        let registration = MockWebAuthnProvider.defaultRegistrationResult()
        let walletAddr = try SCAddressXDR(contractId: validContractId)

        let simpleParams = try OZPolicyInstallParams.simpleThreshold(threshold: 1).toScVal()
        let weightedParams = try OZPolicyInstallParams.weightedThreshold(
            signerWeights: [OZSignerWeightEntry(signer: signer, weight: 1)],
            threshold: 1
        ).toScVal()
        let spendingParams = try OZPolicyInstallParams.spendingLimit(
            spendingLimit: try OZTransactionOperations.amountToBaseUnits("10", decimals: 7),
            periodLedgers: 100
        ).toScVal()

        typealias SingleCall = (MockOZSmartAccountKit) async throws -> OZTransactionResult
        typealias MultiCall = (MockOZSmartAccountKit, [OZSelectedSigner]) async throws -> OZTransactionResult

        let cases: [(name: String, expectedHostFn: HostFunctionXDR, single: SingleCall, multi: MultiCall)] = [
            (
                "addPasskey",
                try OZSignerManager.buildAddSignerFunction(
                    contractId: validContractId,
                    contextRuleId: 0,
                    signer: try OZExternalSigner.webAuthn(verifierAddress: validVerifierAddress, publicKey: publicKey, credentialId: passkeyCredId)
                ),
                { kit in try await kit.signerManager.addPasskey(contextRuleId: 0, publicKey: publicKey, credentialId: passkeyCredId, resolveContextRuleIds: { _, _ in [0] }) },
                { kit, s in try await kit.signerManager.addPasskey(contextRuleId: 0, publicKey: publicKey, credentialId: passkeyCredId, selectedSigners: s, resolveContextRuleIds: { _, _ in [0] }) }
            ),
            (
                "addDelegated",
                try OZSignerManager.buildAddSignerFunction(
                    contractId: validContractId,
                    contextRuleId: 0,
                    signer: signer
                ),
                { kit in try await kit.signerManager.addDelegated(contextRuleId: 0, address: self.validAccountAddress, resolveContextRuleIds: { _, _ in [0] }) },
                { kit, s in try await kit.signerManager.addDelegated(contextRuleId: 0, address: self.validAccountAddress, selectedSigners: s, resolveContextRuleIds: { _, _ in [0] }) }
            ),
            (
                "addEd25519",
                try OZSignerManager.buildAddSignerFunction(
                    contractId: validContractId,
                    contextRuleId: 0,
                    signer: try OZExternalSigner.ed25519(verifierAddress: validVerifierAddress, publicKey: ed25519Key)
                ),
                { kit in try await kit.signerManager.addEd25519(contextRuleId: 0, verifierAddress: self.validVerifierAddress, publicKey: ed25519Key, resolveContextRuleIds: { _, _ in [0] }) },
                { kit, s in try await kit.signerManager.addEd25519(contextRuleId: 0, verifierAddress: self.validVerifierAddress, publicKey: ed25519Key, selectedSigners: s, resolveContextRuleIds: { _, _ in [0] }) }
            ),
            (
                "addNewPasskeySigner",
                try OZSignerManager.buildAddSignerFunction(
                    contractId: validContractId,
                    contextRuleId: 0,
                    signer: try OZExternalSigner.webAuthn(verifierAddress: validVerifierAddress, publicKey: registration.publicKey, credentialId: registration.credentialId)
                ),
                { kit in try await kit.signerManager.addNewPasskeySigner(contextRuleId: 0, userName: "alice", resolveContextRuleIds: { _, _ in [0] }).transactionResult },
                { kit, s in try await kit.signerManager.addNewPasskeySigner(contextRuleId: 0, userName: "alice", selectedSigners: s, resolveContextRuleIds: { _, _ in [0] }).transactionResult }
            ),
            (
                "removeSigner",
                try OZSignerManager.buildRemoveSignerFunction(contractId: validContractId, contextRuleId: 0, signerId: 1),
                { kit in try await kit.signerManager.removeSigner(contextRuleId: 0, signerId: 1, resolveContextRuleIds: { _, _ in [0] }) },
                { kit, s in try await kit.signerManager.removeSigner(contextRuleId: 0, signerId: 1, selectedSigners: s, resolveContextRuleIds: { _, _ in [0] }) }
            ),
            (
                "removeSignerBySigner",
                try OZSignerManager.buildRemoveSignerFunction(contractId: validContractId, contextRuleId: 0, signerId: 7),
                { kit in try await kit.signerManager.removeSignerBySigner(contextRuleId: 0, signer: signer, resolveContextRuleIds: { _, _ in [0] }) },
                { kit, s in try await kit.signerManager.removeSignerBySigner(contextRuleId: 0, signer: signer, selectedSigners: s, resolveContextRuleIds: { _, _ in [0] }) }
            ),
            (
                "addPolicy",
                try OZPolicyManager.buildAddPolicyFunction(contractId: validContractId, contextRuleId: 0, policyAddress: validVerifierAddress, installParams: .void),
                { kit in try await kit.policyManager.addPolicy(contextRuleId: 0, policyAddress: self.validVerifierAddress, installParams: .void, resolveContextRuleIds: { _, _ in [0] }) },
                { kit, s in try await kit.policyManager.addPolicy(contextRuleId: 0, policyAddress: self.validVerifierAddress, installParams: .void, selectedSigners: s, resolveContextRuleIds: { _, _ in [0] }) }
            ),
            (
                "addSimpleThreshold",
                try OZPolicyManager.buildAddPolicyFunction(contractId: validContractId, contextRuleId: 0, policyAddress: validVerifierAddress, installParams: simpleParams),
                { kit in try await kit.policyManager.addSimpleThreshold(contextRuleId: 0, policyAddress: self.validVerifierAddress, threshold: 1, resolveContextRuleIds: { _, _ in [0] }) },
                { kit, s in try await kit.policyManager.addSimpleThreshold(contextRuleId: 0, policyAddress: self.validVerifierAddress, threshold: 1, selectedSigners: s, resolveContextRuleIds: { _, _ in [0] }) }
            ),
            (
                "addWeightedThreshold",
                try OZPolicyManager.buildAddPolicyFunction(contractId: validContractId, contextRuleId: 0, policyAddress: validVerifierAddress, installParams: weightedParams),
                { kit in try await kit.policyManager.addWeightedThreshold(contextRuleId: 0, policyAddress: self.validVerifierAddress, signerWeights: [OZSignerWeightEntry(signer: signer, weight: 1)], threshold: 1, resolveContextRuleIds: { _, _ in [0] }) },
                { kit, s in try await kit.policyManager.addWeightedThreshold(contextRuleId: 0, policyAddress: self.validVerifierAddress, signerWeights: [OZSignerWeightEntry(signer: signer, weight: 1)], threshold: 1, selectedSigners: s, resolveContextRuleIds: { _, _ in [0] }) }
            ),
            (
                "addSpendingLimit",
                try OZPolicyManager.buildAddPolicyFunction(contractId: validContractId, contextRuleId: 0, policyAddress: validVerifierAddress, installParams: spendingParams),
                { kit in try await kit.policyManager.addSpendingLimit(contextRuleId: 0, policyAddress: self.validVerifierAddress, spendingLimit: "10", periodLedgers: 100, resolveContextRuleIds: { _, _ in [0] }) },
                { kit, s in try await kit.policyManager.addSpendingLimit(contextRuleId: 0, policyAddress: self.validVerifierAddress, spendingLimit: "10", periodLedgers: 100, selectedSigners: s, resolveContextRuleIds: { _, _ in [0] }) }
            ),
            (
                "removePolicy",
                try OZPolicyManager.buildRemovePolicyFunction(contractId: validContractId, contextRuleId: 0, policyId: 1),
                { kit in try await kit.policyManager.removePolicy(contextRuleId: 0, policyId: 1, resolveContextRuleIds: { _, _ in [0] }) },
                { kit, s in try await kit.policyManager.removePolicy(contextRuleId: 0, policyId: 1, selectedSigners: s, resolveContextRuleIds: { _, _ in [0] }) }
            ),
            (
                "removePolicyByAddress",
                try OZPolicyManager.buildRemovePolicyFunction(contractId: validContractId, contextRuleId: 0, policyId: 9),
                { kit in try await kit.policyManager.removePolicyByAddress(contextRuleId: 0, policyAddress: self.validVerifierAddress, resolveContextRuleIds: { _, _ in [0] }) },
                { kit, s in try await kit.policyManager.removePolicyByAddress(contextRuleId: 0, policyAddress: self.validVerifierAddress, selectedSigners: s, resolveContextRuleIds: { _, _ in [0] }) }
            ),
            (
                "addContextRule",
                .invokeContract(InvokeContractArgsXDR(
                    contractAddress: walletAddr,
                    functionName: "add_context_rule",
                    args: [
                        try OZContextRuleType.defaultRule.toScVal(),
                        .string("rule"),
                        .void,
                        .vec([try signer.toScVal()]),
                        try OZPolicyManager.policiesToScVal([:])
                    ]
                )),
                { kit in try await self.contextRuleManager(for: kit).addContextRule(contextType: .defaultRule, name: "rule", signers: [signer], resolveContextRuleIds: { _, _ in [0] }) },
                { kit, s in try await self.contextRuleManager(for: kit).addContextRule(contextType: .defaultRule, name: "rule", signers: [signer], selectedSigners: s, resolveContextRuleIds: { _, _ in [0] }) }
            ),
            (
                "updateName",
                .invokeContract(InvokeContractArgsXDR(
                    contractAddress: walletAddr,
                    functionName: "update_context_rule_name",
                    args: [.u32(1), .string("rule")]
                )),
                { kit in try await self.contextRuleManager(for: kit).updateName(id: 1, name: "rule", resolveContextRuleIds: { _, _ in [0] }) },
                { kit, s in try await self.contextRuleManager(for: kit).updateName(id: 1, name: "rule", selectedSigners: s, resolveContextRuleIds: { _, _ in [0] }) }
            ),
            (
                "updateValidUntil",
                .invokeContract(InvokeContractArgsXDR(
                    contractAddress: walletAddr,
                    functionName: "update_context_rule_valid_until",
                    args: [.u32(1), .u32(2000)]
                )),
                { kit in try await self.contextRuleManager(for: kit).updateValidUntil(id: 1, validUntil: 2000, resolveContextRuleIds: { _, _ in [0] }) },
                { kit, s in try await self.contextRuleManager(for: kit).updateValidUntil(id: 1, validUntil: 2000, selectedSigners: s, resolveContextRuleIds: { _, _ in [0] }) }
            ),
            (
                "removeContextRule",
                .invokeContract(InvokeContractArgsXDR(
                    contractAddress: walletAddr,
                    functionName: "remove_context_rule",
                    args: [.u32(1)]
                )),
                { kit in try await self.contextRuleManager(for: kit).removeContextRule(id: 1, resolveContextRuleIds: { _, _ in [0] }) },
                { kit, s in try await self.contextRuleManager(for: kit).removeContextRule(id: 1, selectedSigners: s, resolveContextRuleIds: { _, _ in [0] }) }
            )
        ]

        let connectedCredId = "aGVsbG8tc21hcnQtYWNjb3VudA"
        let connectedCredBytes = try Data(base64URLEncoded: connectedCredId)

        for testCase in cases {
            let rootEntry = try matchingRootEntry(for: testCase.expectedHostFn)

            // Route 1: single-signer real pipeline (no selectedSigners).
            do {
                let script = MockSorobanServerScript()
                MockSorobanServer.activate(script: script)
                defer {
                    MockSorobanServer.deactivate()
                    MockURLProtocol.reset()
                }
                let deployer = try KeyPair.generateRandomKeyPair()
                let provider = RecordingWebAuthnProvider()
                let storage = OZInMemoryStorageAdapter()
                try await storage.save(credential: OZStoredCredential(credentialId: connectedCredId, publicKey: publicKey, contractId: validContractId))
                let config = try OZSmartAccountConfig(
                    rpcUrl: "https://mock-rpc.invalid/rpc",
                    networkPassphrase: Network.testnet.passphrase,
                    accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
                    webauthnVerifierAddress: validVerifierAddress,
                    deployerKeypair: deployer,
                    webauthnProvider: provider,
                    storage: storage
                )
                let kit = MockOZSmartAccountKit(config: config, sorobanServer: MockSorobanServer.makeMockedSorobanServer())
                kit.configuredDeployer = deployer
                kit.setConnectedState(credentialId: connectedCredId, contractId: validContractId)
                kit.signerManagerOverride = OZSignerManager(kit: kit, contextRuleParser: parser)
                kit.policyManagerOverride = OZPolicyManager(kit: kit, contextRuleParser: parser)

                if testCase.name == "addNewPasskeySigner" {
                    provider.enqueueRegister(registration)
                }
                provider.enqueueAuthenticate(RecordingWebAuthnFixtures.authenticationResult(credentialId: connectedCredBytes))
                script.setGetAccountResponse(accountId: deployer.accountId, sequence: 1)
                script.enqueueSimulate(authEntries: [rootEntry])
                try script.setWalletInstanceResponse(contractId: validContractId, latestLedger: 1000)
                script.enqueueSimulate(authEntries: [], minResourceFee: 200)
                script.setSendSuccess(status: SendTransactionResponse.STATUS_PENDING, hash: "single-\(testCase.name)")
                script.enqueueGetTransactionResponse(status: GetTransactionResponse.STATUS_SUCCESS, ledger: 1001)

                let result = try await testCase.single(kit)
                XCTAssertTrue(result.success, "\(testCase.name) single-signer must succeed, got: \(result.error ?? "nil")")
                XCTAssertEqual(provider.authenticateCalls.count, 1, "\(testCase.name) single-signer must sign once")
                XCTAssertEqual(script.sendCallCount, 1, "\(testCase.name) single-signer must submit once")
            }

            // Route 2: multi-signer real pipeline (with selectedSigners).
            do {
                let script = MockSorobanServerScript()
                MockSorobanServer.activate(script: script)
                defer {
                    MockSorobanServer.deactivate()
                    MockURLProtocol.reset()
                }
                let deployer = try KeyPair.generateRandomKeyPair()
                let provider = RecordingWebAuthnProvider()
                let ed25519Adapter = try OZRecordingEd25519Adapter()
                let storage = OZInMemoryStorageAdapter()
                let config = try OZSmartAccountConfig(
                    rpcUrl: "https://mock-rpc.invalid/rpc",
                    networkPassphrase: Network.testnet.passphrase,
                    accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
                    webauthnVerifierAddress: validVerifierAddress,
                    deployerKeypair: deployer,
                    webauthnProvider: provider,
                    storage: storage
                )
                let kit = MockOZSmartAccountKit(config: config, sorobanServer: MockSorobanServer.makeMockedSorobanServer())
                kit.configuredDeployer = deployer
                kit.setConnectedState(credentialId: connectedCredId, contractId: validContractId)
                kit.externalSignersOverride = OZExternalSignerManager(
                    networkPassphrase: Network.testnet.passphrase,
                    ed25519Adapter: ed25519Adapter
                )
                kit.signerManagerOverride = OZSignerManager(kit: kit, contextRuleParser: parser)
                kit.policyManagerOverride = OZPolicyManager(kit: kit, contextRuleParser: parser)

                if testCase.name == "addNewPasskeySigner" {
                    provider.enqueueRegister(registration)
                }
                script.setGetAccountResponse(accountId: deployer.accountId, sequence: 1)
                script.enqueueSimulate(authEntries: [rootEntry])
                try script.setWalletInstanceResponse(contractId: validContractId, latestLedger: 1000)
                script.enqueueSimulate(authEntries: [], minResourceFee: 200)
                script.setSendSuccess(status: SendTransactionResponse.STATUS_PENDING, hash: "multi-\(testCase.name)")
                script.enqueueGetTransactionResponse(status: GetTransactionResponse.STATUS_SUCCESS, ledger: 1001)

                let selected: [OZSelectedSigner] = [
                    .ed25519(verifierAddress: validVerifierAddress, publicKey: ed25519Adapter.publicKey)
                ]
                let result = try await testCase.multi(kit, selected)
                XCTAssertTrue(result.success, "\(testCase.name) multi-signer must succeed, got: \(result.error ?? "nil")")
                XCTAssertEqual(ed25519Adapter.digests.count, 1, "\(testCase.name) multi-signer must sign once")
                XCTAssertEqual(script.sendCallCount, 1, "\(testCase.name) multi-signer must submit once")
            }
        }
    }
}

/// Parser stub that returns one fixed rule for every lookup.
private final class FixedRuleParser: OZContextRuleParser {
    private let rule: OZParsedContextRule

    init(rule: OZParsedContextRule) {
        self.rule = rule
    }

    func getContextRule(contextRuleId: UInt32) async throws -> SCValXDR {
        SCValXDR.void
    }

    func parseContextRule(_ scVal: SCValXDR) throws -> OZParsedContextRule {
        rule
    }
}
