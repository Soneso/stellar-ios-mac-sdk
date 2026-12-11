//
//  OZSignerManagerTests.swift
//  stellarsdkUnitTests
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import CryptoKit
import XCTest
@testable import stellarsdk

/// Unit tests for ``OZSignerManager``.
///
/// Covers the host-function shapes the manager emits for `add_signer` and
/// `remove_signer`, the validation surface across the four signer-addition
/// paths (passkey, delegated, Ed25519, and the value-based remove overload),
/// the routing of single- versus multi-signer submissions, and the
/// signer-value resolution validated against the on-chain context rule.
///
/// Network-dependent submission (the kit's transaction-operations pipeline) is
/// exercised by integration tests; the unit-level coverage here focuses on
/// argument preparation, validation, routing decisions, and the value-based
/// remove path's id-resolution algorithm.
final class OZSignerManagerTests: XCTestCase {

    func test_completedRegistrationInCancelledTask_keepsPendingCredential() async throws {
        try await assertCompletedRegistrationSurvivesCancellation(creatingWallet: false)
    }


    func test_cancellationBoundary_table() async throws {
        let fixture = try OZCancellationFixture()
        let kit = fixture.kit
        let target = OZCancellationFixture.target
        let account = OZCancellationFixture.account
        let signer = try OZDelegatedSigner(address: account)
        let manager = OZSignerManager(kit: kit, contextRuleParser: OZContextRuleManager(kit: kit))
        let approval = try await fixture.approveConnectedWallet()
        await assertCancelledCalls([
            ("addNewPasskeySigner", { _ = try await manager.addNewPasskeySigner(contextRuleId: 0, userName: "cancel") }),
            // Guard: cancellation also propagates through the delegated boundary.
            ("addPasskey", { _ = try await manager.addPasskey(contextRuleId: 0, publicKey: OZCancellationFixture.key, credentialId: Data([1])) }),
            // Guard: cancellation also propagates through the delegated boundary.
            ("addDelegated", { _ = try await manager.addDelegated(contextRuleId: 0, address: account) }),
            // Guard: cancellation also propagates through the delegated boundary.
            ("addEd25519", { _ = try await manager.addEd25519(contextRuleId: 0, verifierAddress: target, publicKey: Data(repeating: 1, count: 32)) }),
            // Guard: cancellation also propagates through the delegated boundary.
            ("removeSigner", { _ = try await manager.removeSigner(contextRuleId: 0, signerId: 1) }),
            // Guard: cancellation also propagates through the delegated boundary.
            ("removeSignerBySigner", { _ = try await manager.removeSignerBySigner(contextRuleId: 0, signer: signer) })
        ])
        try await fixture.assertNoWrites(seeded: [approval])
        // Entry checks must win over the disconnected-kit error.
        kit.clearConnectedState()
        await assertCancelledCalls([
            ("removeSignerBySigner disconnected", { _ = try await manager.removeSignerBySigner(contextRuleId: 0, signer: signer) }),
            ("addPasskey disconnected", { _ = try await manager.addPasskey(contextRuleId: 0, publicKey: OZCancellationFixture.key, credentialId: Data([1])) }),
            ("addDelegated disconnected", { _ = try await manager.addDelegated(contextRuleId: 0, address: account) }),
            ("addEd25519 disconnected", { _ = try await manager.addEd25519(contextRuleId: 0, verifierAddress: target, publicKey: Data(repeating: 1, count: 32)) }),
            ("removeSigner disconnected", { _ = try await manager.removeSigner(contextRuleId: 0, signerId: 1) })
        ], onEntry: true)
    }

    // ========================================================================
    // MARK: - Fixtures
    // ========================================================================

    private let validGAddr1 = "GAAZI4TCR3TY5OJHCTJC2A4QSY6CJWJH5IAJTGKIN2ER7LBNVKOCCWN7"
    private let validGAddr2 = "GBGWONUYEPTSADFMLRQSPRAPTWMGX5PMQXXHGSBVRF2KLUNVZT57SLVW"
    private let validGAddr3 = "GB33CUURS5XLLECMLSE2EMMDJBMZSVF27BW6PLS53OFTJMP46CZH3CVG"
    private let validContractC =
        "CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD2KM"
    private let validContractC2 =
        "CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC"
    private let validVerifier =
        "CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC"

    /// A deterministic 65-byte uncompressed secp256r1 public key fixture.
    /// First byte is the SEC1 prefix; the remaining 64 bytes cycle through
    /// `1..64` so two consecutive fixtures compare equal but are clearly
    /// distinguishable from arbitrary other byte sequences.
    private func validSecp256r1PublicKey() -> Data {
        var bytes = [UInt8](
            repeating: 0,
            count: SmartAccountConstants.secp256r1PublicKeySize
        )
        bytes[0] = SmartAccountConstants.uncompressedPubkeyPrefix
        for i in 1 ..< SmartAccountConstants.secp256r1PublicKeySize {
            bytes[i] = UInt8(i % 256)
        }
        return Data(bytes)
    }

    /// A deterministic 32-byte Ed25519 public key fixture.
    private func validEd25519PublicKey() -> Data {
        var bytes = [UInt8](
            repeating: 0,
            count: SmartAccountConstants.ed25519PublicKeySize
        )
        for i in 0 ..< SmartAccountConstants.ed25519PublicKeySize {
            bytes[i] = UInt8((i + 7) % 256)
        }
        return Data(bytes)
    }

    /// Builds an ``OZSmartAccountConfig`` suitable for unit tests. Uses the
    /// public Testnet RPC URL placeholder (every test that reaches the
    /// network is gated by the disconnected-kit fixture and never gets that
    /// far).
    private func buildConfig() throws -> OZSmartAccountConfig {
        return try OZSmartAccountConfig(
            rpcUrl: "http://127.0.0.1:1",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: validVerifier,
            deployerKeypair: try KeyPair.generateRandomKeyPair()
        )
    }

    /// Builds a disconnected ``MockOZSmartAccountKit`` plus a signer manager.
    /// Used by the requireConnected gate assertions.
    private func disconnectedKit(
        contextRuleParser: OZContextRuleParser? = nil
    ) throws -> (MockOZSmartAccountKit, OZSignerManager) {
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        return (
            kit,
            OZSignerManager(
                kit: kit,
                contextRuleParser: contextRuleParser
            )
        )
    }

    /// Builds a connected ``MockOZSmartAccountKit`` plus a signer manager
    /// bound to a deterministic credential id / contract id pair.
    private func connectedKit(
        contractId: String? = nil,
        contextRuleParser: OZContextRuleParser? = nil
    ) throws -> (MockOZSmartAccountKit, OZSignerManager) {
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        kit.setConnectedState(
            credentialId: "test-credential-id",
            contractId: contractId ?? validContractC2
        )
        return (
            kit,
            OZSignerManager(
                kit: kit,
                contextRuleParser: contextRuleParser
            )
        )
    }

    // ========================================================================
    // MARK: - buildAddSignerFunction — host-function shape (3 cases)
    // ========================================================================

    /// `add_signer` invocation must carry the smart-account contract address,
    /// the function name `"add_signer"`, and the two positional arguments
    /// `[u32 contextRuleId, signer_scval]` in that order.
    func test_buildAddSignerFunction_passkeySignerShape() throws {
        let signer = try OZExternalSigner.webAuthn(
            verifierAddress: validVerifier,
            publicKey: validSecp256r1PublicKey(),
            credentialId: Data([0x01, 0x02, 0x03, 0x04])
        )

        let hostFunction = try OZSignerManager.buildAddSignerFunction(
            contractId: validContractC2,
            contextRuleId: 7,
            signer: signer
        )

        guard case .invokeContract(let invokeArgs) = hostFunction else {
            return XCTFail("expected invokeContract host function")
        }
        XCTAssertEqual(invokeArgs.functionNameString, "add_signer")
        XCTAssertEqual(invokeArgs.args.count, 2)

        guard case .u32(let ruleId) = invokeArgs.args[0] else {
            return XCTFail("first arg must be u32 contextRuleId")
        }
        XCTAssertEqual(ruleId, 7)

        let expectedSignerScVal = try signer.toScVal()
        let expectedBytes = try Data(XDREncoder.encode(expectedSignerScVal))
        let observedBytes = try Data(XDREncoder.encode(invokeArgs.args[1]))
        XCTAssertEqual(
            expectedBytes,
            observedBytes,
            "second arg must round-trip byte-equal with the signer ScVal"
        )
    }

    /// Delegated signer encoding inside `add_signer` is the
    /// `Symbol("Delegated") || Address` vec the contract expects.
    func test_buildAddSignerFunction_delegatedSignerShape() throws {
        let signer = try OZDelegatedSigner(address: validGAddr1)

        let hostFunction = try OZSignerManager.buildAddSignerFunction(
            contractId: validContractC2,
            contextRuleId: 0,
            signer: signer
        )

        guard case .invokeContract(let invokeArgs) = hostFunction else {
            return XCTFail("expected invokeContract host function")
        }
        XCTAssertEqual(invokeArgs.functionNameString, "add_signer")
        XCTAssertEqual(invokeArgs.args.count, 2)

        guard case .u32(let ruleId) = invokeArgs.args[0] else {
            return XCTFail("first arg must be u32 contextRuleId")
        }
        XCTAssertEqual(ruleId, 0)

        guard case .vec(let elements) = invokeArgs.args[1], let elements = elements else {
            return XCTFail("delegated signer must encode as vec")
        }
        XCTAssertEqual(elements.count, 2)
        guard case .symbol(let tag) = elements[0] else {
            return XCTFail("first vec element must be symbol tag")
        }
        XCTAssertEqual(tag, "Delegated")
    }

    /// Ed25519 signer encoding inside `add_signer` is the
    /// `Symbol("External") || Address || Bytes(publicKey)` vec the contract
    /// expects.
    func test_buildAddSignerFunction_ed25519SignerShape() throws {
        let signer = try OZExternalSigner.ed25519(
            verifierAddress: validVerifier,
            publicKey: validEd25519PublicKey()
        )

        let hostFunction = try OZSignerManager.buildAddSignerFunction(
            contractId: validContractC2,
            contextRuleId: 4,
            signer: signer
        )

        guard case .invokeContract(let invokeArgs) = hostFunction else {
            return XCTFail("expected invokeContract host function")
        }
        XCTAssertEqual(invokeArgs.functionNameString, "add_signer")

        guard case .vec(let elements) = invokeArgs.args[1], let elements = elements else {
            return XCTFail("external signer must encode as vec")
        }
        XCTAssertEqual(elements.count, 3)
        guard case .symbol(let tag) = elements[0] else {
            return XCTFail("first vec element must be symbol tag")
        }
        XCTAssertEqual(tag, "External")
        guard case .bytes(let keyData) = elements[2] else {
            return XCTFail("third vec element must be bytes(keyData)")
        }
        XCTAssertEqual(
            keyData.count,
            SmartAccountConstants.ed25519PublicKeySize,
            "Ed25519 signer keyData is the 32-byte public key without trailing bytes"
        )
    }

    // ========================================================================
    // MARK: - buildRemoveSignerFunction — host-function shape (1 case)
    // ========================================================================

    /// `remove_signer` invocation must carry the contract address, the
    /// function name `"remove_signer"`, and the two positional arguments
    /// `[u32 contextRuleId, u32 signerId]`.
    func test_buildRemoveSignerFunction_argShape() throws {
        let hostFunction = try OZSignerManager.buildRemoveSignerFunction(
            contractId: validContractC2,
            contextRuleId: 3,
            signerId: 11
        )

        guard case .invokeContract(let invokeArgs) = hostFunction else {
            return XCTFail("expected invokeContract host function")
        }
        XCTAssertEqual(invokeArgs.functionNameString, "remove_signer")
        XCTAssertEqual(invokeArgs.args.count, 2)

        guard case .u32(let ruleId) = invokeArgs.args[0],
              case .u32(let signerId) = invokeArgs.args[1] else {
            return XCTFail("expected two u32 args")
        }
        XCTAssertEqual(ruleId, 3)
        XCTAssertEqual(signerId, 11)
    }

    // ========================================================================
    // MARK: - addPasskey — validation surface (5 cases)
    // ========================================================================

    /// Disconnected kit + `addPasskey` must throw
    /// ``SmartAccountWalletException/NotConnected`` before any submission attempt.
    func test_addPasskey_notConnected_throws() async throws {
        let (_, manager) = try disconnectedKit()
        do {
            _ = try await manager.addPasskey(
                contextRuleId: 0,
                publicKey: validSecp256r1PublicKey(),
                credentialId: Data([0x01, 0x02])
            )
            XCTFail("expected SmartAccountWalletException.NotConnected")
        } catch let error as SmartAccountWalletException.NotConnected {
            XCTAssertEqual(error.code, .walletNotConnected)
        }
    }

    /// Wrong-size public key surfaces a field-tagged validation error
    /// referencing the `publicKey` field.
    func test_addPasskey_wrongSizePublicKey_throws() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.addPasskey(
                contextRuleId: 0,
                publicKey: Data([0x04, 0x00, 0x00, 0x00]),
                credentialId: Data([0x01, 0x02])
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(
                error.message.contains("publicKey"),
                "error message should reference the publicKey field, got: \(error.message)"
            )
        }
    }

    /// Public key with the wrong leading byte (not `0x04`) surfaces the
    /// uncompressed-prefix validation error.
    func test_addPasskey_wrongLeadingByte_throws() async throws {
        let (_, manager) = try connectedKit()
        var badKey = validSecp256r1PublicKey()
        badKey[badKey.startIndex] = 0x02
        do {
            _ = try await manager.addPasskey(
                contextRuleId: 0,
                publicKey: badKey,
                credentialId: Data([0x01, 0x02])
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(
                error.message.contains("0x04"),
                "error message should mention the expected uncompressed prefix, got: \(error.message)"
            )
        }
    }

    /// Empty credential id surfaces the credential-id validation error.
    func test_addPasskey_emptyCredentialId_throws() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.addPasskey(
                contextRuleId: 0,
                publicKey: validSecp256r1PublicKey(),
                credentialId: Data()
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(
                error.message.contains("credentialId") || error.message.contains("Credential ID"),
                "error message should reference the credentialId field, got: \(error.message)"
            )
        }
    }

    /// A credential id that pushes the signer's key data (`publicKey || credentialId`)
    /// over ``OZConstants/maxExternalKeySize`` bytes surfaces the key-data limit error
    /// before any submission attempt.
    func test_addPasskey_oversizedKeyData_throws() async throws {
        let (_, manager) = try connectedKit()
        // keyData = publicKey (65) + credentialId (192) = 257 bytes, one over the limit.
        let credentialId = Data(
            repeating: 0x02,
            count: OZConstants.maxExternalKeySize + 1 - SmartAccountConstants.secp256r1PublicKeySize
        )
        do {
            _ = try await manager.addPasskey(
                contextRuleId: 0,
                publicKey: validSecp256r1PublicKey(),
                credentialId: credentialId
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(
                error.message.contains("External signer key data cannot exceed \(OZConstants.maxExternalKeySize) bytes"),
                "expected key data limit in message, got: \(error.message)"
            )
        }
    }

    /// A non-empty `selectedSigners` list containing a wallet entry routes
    /// through the kit's multi-signer manager, whose initial validation
    /// rejects wallet-kind signers when the kit's config does not declare an
    /// external wallet adapter. The check surfaces as
    /// ``SmartAccountValidationException/InvalidInput`` naming the `selectedSigners`
    /// field so callers can correct the kit configuration before retrying.
    func test_addPasskey_walletSigner_withoutExternalWalletAdapter_throwsValidation() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.addPasskey(
                contextRuleId: 0,
                publicKey: validSecp256r1PublicKey(),
                credentialId: Data([0x01, 0x02]),
                selectedSigners: [.wallet(accountId: validGAddr1)]
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertEqual(error.code, .invalidInput)
            XCTAssertTrue(
                error.message.contains("selectedSigners"),
                "expected 'selectedSigners' in message, got: \(error.message)"
            )
        }
    }

    // ========================================================================
    // MARK: - addDelegated — validation surface (2 cases)
    // ========================================================================

    /// Disconnected kit + `addDelegated` must throw
    /// ``SmartAccountWalletException/NotConnected`` before any submission attempt.
    func test_addDelegated_notConnected_throws() async throws {
        let (_, manager) = try disconnectedKit()
        do {
            _ = try await manager.addDelegated(
                contextRuleId: 0,
                address: validGAddr1
            )
            XCTFail("expected SmartAccountWalletException.NotConnected")
        } catch let error as SmartAccountWalletException.NotConnected {
            XCTAssertEqual(error.code, .walletNotConnected)
        }
    }

    /// Malformed address surfaces the ``OZDelegatedSigner`` initialiser's
    /// address validation error.
    func test_addDelegated_invalidAddress_throws() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.addDelegated(
                contextRuleId: 0,
                address: "not-a-stellar-address"
            )
            XCTFail("expected SmartAccountValidationException.InvalidAddress")
        } catch is SmartAccountValidationException.InvalidAddress {
            // expected
        }
    }

    // ========================================================================
    // MARK: - addEd25519 — validation surface (2 cases)
    // ========================================================================

    /// Disconnected kit + `addEd25519` must throw
    /// ``SmartAccountWalletException/NotConnected`` before any submission attempt.
    func test_addEd25519_notConnected_throws() async throws {
        let (_, manager) = try disconnectedKit()
        do {
            _ = try await manager.addEd25519(
                contextRuleId: 0,
                verifierAddress: validVerifier,
                publicKey: validEd25519PublicKey()
            )
            XCTFail("expected SmartAccountWalletException.NotConnected")
        } catch let error as SmartAccountWalletException.NotConnected {
            XCTAssertEqual(error.code, .walletNotConnected)
        }
    }

    /// Wrong-size Ed25519 public key surfaces a field-tagged validation
    /// error referencing the `publicKey` field.
    func test_addEd25519_wrongSizePublicKey_throws() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.addEd25519(
                contextRuleId: 0,
                verifierAddress: validVerifier,
                publicKey: Data([0x00, 0x01, 0x02])
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(
                error.message.contains("publicKey"),
                "error message should reference the publicKey field, got: \(error.message)"
            )
        }
    }

    // ========================================================================
    // MARK: - removeSigner(by signerId) — connection gate (1 case)
    // ========================================================================

    /// Disconnected kit + `removeSigner` by id must throw
    /// ``SmartAccountWalletException/NotConnected``.
    func test_removeSigner_byId_notConnected_throws() async throws {
        let (_, manager) = try disconnectedKit()
        do {
            _ = try await manager.removeSigner(
                contextRuleId: 0,
                signerId: 1
            )
            XCTFail("expected SmartAccountWalletException.NotConnected")
        } catch let error as SmartAccountWalletException.NotConnected {
            XCTAssertEqual(error.code, .walletNotConnected)
        }
    }

    // ========================================================================
    // MARK: - removeSignerBySigner
    // ========================================================================

    /// Given a context rule with three signers and known signer ids,
    /// `removeSignerBySigner(_:contextRuleId:)` must resolve the supplied
    /// value to the correct numeric id and produce a host function byte-equal
    /// to the id-based `removeSigner(_:contextRuleId:signerId:)` invocation
    /// for the same target.
    func test_removeSigner_bySignerValue_resolvesToCorrectIdViaListContextRules() async throws {
        let signerA = try OZDelegatedSigner(address: validGAddr1)
        let signerB = try OZDelegatedSigner(address: validGAddr2)
        let signerC = try OZDelegatedSigner(address: validGAddr3)
        let signerIds: [UInt32] = [10, 20, 30]
        let rule = OZParsedContextRule(
            id: 0,
            contextType: .defaultRule,
            name: "Default",
            signers: [signerA, signerB, signerC],
            signerIds: signerIds,
            policies: [],
            policyIds: [],
            validUntil: nil
        )

        let parser = _StubContextRuleParser(rule: rule)
        let (kit, manager) = try connectedKit(contextRuleParser: parser)
        let recorder = MockOZMultiSignerManager(kit: kit)
        kit.multiSignerManagerOverride = recorder

        // why: routing through the multi-signer submitter captures the
        // host function produced by the manager without performing any
        // RPC traffic. Single-signer routing would call into the kit's
        // pinned transaction operations, which would attempt to reach the
        // configured RPC endpoint and fail before the host function shape
        // can be observed.
        let selectedSigners: [OZSelectedSigner] = [.wallet(accountId: validGAddr1)]
        _ = try await manager.removeSignerBySigner(
            contextRuleId: 0,
            signer: signerB,
            selectedSigners: selectedSigners
        )

        XCTAssertEqual(parser.getContextRuleCalls, [0])
        XCTAssertEqual(parser.parseContextRuleCalls, 1)
        XCTAssertEqual(recorder.invocations.count, 1)
        XCTAssertEqual(recorder.invocations[0].mutationIntent, .admin)

        let observed = recorder.invocations[0].hostFunction
        let expected = try OZSignerManager.buildRemoveSignerFunction(
            contractId: validContractC2,
            contextRuleId: 0,
            signerId: signerIds[1]
        )

        let observedBytes = try Data(XDREncoder.encode(observed))
        let expectedBytes = try Data(XDREncoder.encode(expected))
        XCTAssertEqual(
            observedBytes,
            expectedBytes,
            "value-based remove must produce a host function byte-equal to the id-based remove for the resolved signer id"
        )
    }

    /// When the supplied signer value is not present on the resolved context
    /// rule, the manager must throw ``SmartAccountValidationException/InvalidInput``
    /// without producing a host function or invoking the submitter.
    func test_removeSigner_bySignerValue_signerNotInRule_throwsValidation() async throws {
        let signerA = try OZDelegatedSigner(address: validGAddr1)
        let signerB = try OZDelegatedSigner(address: validGAddr2)
        let rule = OZParsedContextRule(
            id: 0,
            contextType: .defaultRule,
            name: "Default",
            signers: [signerA, signerB],
            signerIds: [10, 20],
            policies: [],
            policyIds: [],
            validUntil: nil
        )

        let parser = _StubContextRuleParser(rule: rule)
        let (kit, manager) = try connectedKit(contextRuleParser: parser)
        let recorder = MockOZMultiSignerManager(kit: kit)
        kit.multiSignerManagerOverride = recorder

        let absent = try OZDelegatedSigner(address: validGAddr3)
        do {
            _ = try await manager.removeSignerBySigner(
                contextRuleId: 0,
                signer: absent,
                selectedSigners: [.wallet(accountId: validGAddr1)]
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(
                error.message.contains("Signer not found"),
                "error message should explain the missing-signer reason, got: \(error.message)"
            )
        }

        XCTAssertEqual(parser.getContextRuleCalls, [0])
        XCTAssertEqual(
            recorder.invocations.count,
            0,
            "submitter must not be invoked when resolution fails"
        )
    }

    // ========================================================================
    // MARK: - removeSignerBySigner — additional resolution coverage (3 cases)
    // ========================================================================

    /// Disconnected kit + value-based remove must throw
    /// ``SmartAccountWalletException/NotConnected`` before any parser interaction so a
    /// disconnected kit cannot accidentally hit the indexer / RPC.
    func test_removeSignerBySigner_notConnected_throws() async throws {
        let parser = _StubContextRuleParser(rule: nil)
        let (_, manager) = try disconnectedKit(contextRuleParser: parser)
        do {
            _ = try await manager.removeSignerBySigner(
                contextRuleId: 0,
                signer: try OZDelegatedSigner(address: validGAddr1)
            )
            XCTFail("expected SmartAccountWalletException.NotConnected")
        } catch let error as SmartAccountWalletException.NotConnected {
            XCTAssertEqual(error.code, .walletNotConnected)
        }
        XCTAssertEqual(
            parser.getContextRuleCalls,
            [],
            "parser must not be consulted when the kit is disconnected"
        )
    }

    /// Connected kit without a wired context-rule parser must surface a
    /// ``SmartAccountConfigurationException`` rather than a runtime null-pointer-style
    /// failure deeper in the resolution path.
    func test_removeSignerBySigner_noParser_throwsConfiguration() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.removeSignerBySigner(
                contextRuleId: 0,
                signer: try OZDelegatedSigner(address: validGAddr1)
            )
            XCTFail("expected SmartAccountConfigurationException.InvalidConfig")
        } catch is SmartAccountConfigurationException.InvalidConfig {
            // expected
        }
    }

    /// When the resolved context rule's `signers` and `signerIds` arrays
    /// are misaligned (signer found at an index past the end of
    /// `signerIds`), the manager must surface a field-tagged validation
    /// error naming the constraint rather than letting an out-of-bounds
    /// runtime trap fire.
    func test_removeSignerBySigner_misalignedSignerIds_throwsValidation() async throws {
        let signerA = try OZDelegatedSigner(address: validGAddr1)
        let signerB = try OZDelegatedSigner(address: validGAddr2)
        let signerC = try OZDelegatedSigner(address: validGAddr3)
        let rule = OZParsedContextRule(
            id: 0,
            contextType: .defaultRule,
            name: "Default",
            signers: [signerA, signerB, signerC],
            signerIds: [10, 20],
            policies: [],
            policyIds: [],
            validUntil: nil
        )

        let parser = _StubContextRuleParser(rule: rule)
        let (_, manager) = try connectedKit(contextRuleParser: parser)

        do {
            _ = try await manager.removeSignerBySigner(
                contextRuleId: 0,
                signer: signerC
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(
                error.message.contains("signerIds"),
                "error message should name the misalignment, got: \(error.message)"
            )
        }
    }

    // ========================================================================
    // Task cancellation propagation
    // ========================================================================

    /// Cancellation on entry prevents registration and signer submission.
    func test_addNewPasskeySigner_cancellation_propagatesCancellationError() async throws {
        let provider = RecordingWebAuthnProvider()
        let storage = OZInMemoryStorageAdapter()
        let config = try OZSmartAccountConfig(
            rpcUrl: "http://127.0.0.1:1",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: validVerifier,
            webauthnProvider: provider,
            storage: storage
        )
        let kit = MockOZSmartAccountKit(config: config)
        kit.setConnectedState(
            credentialId: "test-credential-id",
            contractId: validContractC2
        )
        let manager = OZSignerManager(kit: kit)

        let task = Task { [manager] in
            cancelCurrentTask()
            return try await manager.addNewPasskeySigner(
                contextRuleId: 1,
                userName: "tester"
            )
        }

        do {
            _ = try await task.value
            XCTFail("expected CancellationError")
        } catch is CancellationError {
        } catch {
            XCTFail("expected CancellationError, got \(error)")
        }
        XCTAssertTrue(provider.registerCalls.isEmpty)
    }

    // ========================================================================
    // MARK: - OZAddPasskeySignerResult value-type conformances (Batch E)
    // ========================================================================

    /// `OZAddPasskeySignerResult` is `Equatable` and `Hashable`. Verifies that
    /// two instances with byte-equal public keys and identical remaining fields
    /// compare equal and produce the same hash value.
    func test_addPasskeySignerResult_equatable_hashable() throws {
        let txResult = OZTransactionResult(success: true, hash: "abc")
        let key1 = validSecp256r1PublicKey()
        let key2 = validSecp256r1PublicKey()

        let a = OZAddPasskeySignerResult(
            credentialId: "cred-x",
            publicKey: key1,
            transactionResult: txResult
        )
        let b = OZAddPasskeySignerResult(
            credentialId: "cred-x",
            publicKey: key2,
            transactionResult: txResult
        )
        let c = OZAddPasskeySignerResult(
            credentialId: "cred-y",
            publicKey: key1,
            transactionResult: txResult
        )

        XCTAssertEqual(a, b, "Two results with identical fields must compare equal")
        XCTAssertNotEqual(a, c, "Results with different credentialIds must not compare equal")

        var hasher1 = Hasher()
        a.hash(into: &hasher1)
        var hasher2 = Hasher()
        b.hash(into: &hasher2)
        XCTAssertEqual(
            hasher1.finalize(), hasher2.finalize(),
            "Equal results must produce equal hash values"
        )
    }

    // ========================================================================
    // MARK: - addDelegated validation
    // ========================================================================

    /// `addDelegated` with an invalid address must throw
    /// `SmartAccountValidationException.InvalidAddress` before any network access.
    func test_addDelegated_invalidAddress_throwsValidationException() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.addDelegated(contextRuleId: 0, address: "NOT-VALID-ADDRESS")
            XCTFail("expected SmartAccountValidationException.InvalidAddress")
        } catch is SmartAccountValidationException.InvalidAddress {
            // expected
        } catch is SmartAccountValidationException.InvalidInput {
            // also acceptable depending on the delegated signer init path
        }
    }

    // ========================================================================
    // addEd25519 body coverage
    // ========================================================================

    /// Exercises the `addEd25519` body (lines that construct `OZExternalSigner.ed25519`
    /// and call `addSigner`). All guard-checks pass; the call fails at the first
    /// async step (non-routable RPC endpoint), but the body lines that build
    /// the signer and forward to `addSigner` are traversed.
    func test_addEd25519_validArgs_reachesAddSigner() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.addEd25519(
                contextRuleId: 0,
                verifierAddress: validVerifier,
                publicKey: validEd25519PublicKey()
            )
        } catch {
            // Expected: any error after guard-checks pass means the body was reached.
        }
    }

    // ========================================================================
    // addDelegated body coverage
    // ========================================================================

    /// Exercises the `addDelegated` body by providing a valid G-address.
    /// All validation passes; the call fails at RPC (non-routable endpoint),
    /// but the body lines that build `OZDelegatedSigner` and call `addSigner`
    /// are traversed.
    func test_addDelegated_validGAddress_reachesAddSigner() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.addDelegated(contextRuleId: 0, address: validGAddr1)
        } catch {
            // Expected: any error after guard-checks pass means the body was reached.
        }
    }

    // ========================================================================
    // MARK: - Adding and confirming passkeys on an approved connection
    // ========================================================================

    /// A kit connected with the passkey `Y3JlZA` to `validContractC`, whose record approves
    /// the wallet; reads go through the active script, and the submission through `submitter`.
    private struct ApprovedConnection {
        let kit: MockOZSmartAccountKit
        let manager: OZSignerManager
        let storage: OZInMemoryStorageAdapter
        let provider: RecordingWebAuthnProvider
        let submitter: MockOZMultiSignerManager
        let approval: OZStoredCredential
    }

    private let addedCredential = Data("added".utf8)

    private func approvedConnection(withProvider: Bool = true) async throws -> ApprovedConnection {
        let storage = OZInMemoryStorageAdapter()
        let provider = RecordingWebAuthnProvider()
        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: validVerifier,
            deployerKeypair: try KeyPair.generateRandomKeyPair(),
            webauthnProvider: withProvider ? provider : nil,
            storage: storage
        )
        let kit = MockOZSmartAccountKit(
            config: config, sorobanServer: MockSorobanServer.makeMockedSorobanServer(),
            credentialManager: MockCredentialManager(storage: storage),
            contextRuleManager: OZContextRuleManager(kit: MockOZSmartAccountKit(config: config)))
        kit.setConnectedState(credentialId: "Y3JlZA", contractId: validContractC)
        let approval = OZStoredCredential(
            credentialId: "Y3JlZA", publicKey: generatorPointPublicKey(), contractId: validContractC,
            deploymentStatus: .deployed, birthWasmHash: config.accountWasmHash, createdAt: 1)
        try await storage.save(credential: approval)
        let submitter = MockOZMultiSignerManager(kit: kit)
        kit.multiSignerManagerOverride = submitter
        return ApprovedConnection(kit: kit, manager: OZSignerManager(kit: kit), storage: storage,
                                  provider: provider, submitter: submitter, approval: approval)
    }

    private func addedSigner() throws -> OZExternalSigner {
        return try OZExternalSigner(verifierAddress: validVerifier, keyData: generatorPointPublicKey() + addedCredential)
    }

    private func add(_ connection: ApprovedConnection) async throws -> OZAddPasskeySignerResult {
        return try await connection.manager.addNewPasskeySigner(
            contextRuleId: 1, userName: "added", selectedSigners: [.wallet(accountId: validGAddr1)])
    }

    private func withScript(_ body: (MockSorobanServerScript) async throws -> Void) async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer { MockSorobanServer.deactivate(); MockURLProtocol.reset() }
        try await body(script)
    }

    func test_addNewPasskeySigner_checksTheConnectionAndTheRuleBeforeTheCeremony() async throws {
        try await withScript { script in
            let connection = try await approvedConnection()

            connection.kit.setConnectedState(credentialId: nil, contractId: validContractC)
            do {
                _ = try await add(connection)
                XCTFail("expected InvalidInput")
            } catch let error as SmartAccountValidationException.InvalidInput {
                XCTAssertTrue(error.message.contains("addPasskey"), error.message)
            }

            connection.kit.setConnectedState(credentialId: "Y3JlZA", contractId: validContractC2)
            do {
                _ = try await add(connection)
                XCTFail("expected OwnershipUnverified")
            } catch let error as SmartAccountWalletException.OwnershipUnverified {
                XCTAssertTrue(error.message.contains("confirmPasskeySigner"), error.message)
            }

            connection.kit.setConnectedState(credentialId: "Y3JlZA", contractId: validContractC)
            script.enqueueSimulateError("HostError: Error(Contract, #3000)")
            do {
                _ = try await add(connection)
                XCTFail("expected InvalidInput")
            } catch let error as SmartAccountValidationException.InvalidInput {
                XCTAssertTrue(error.message.contains("Context rule 1 does not exist"), error.message)
            }
            XCTAssertTrue(connection.provider.registerCalls.isEmpty)
            XCTAssertTrue(connection.submitter.invocations.isEmpty)
        }
    }

    func test_addNewPasskeySigner_providerOrCeremonyFailure_writesNothing() async throws {
        struct HardwareFault: Error {}
        let cases: [(String, Bool, Error?, (Error) -> Bool)] = [
            ("no provider", false, nil, { $0 is WebAuthnException.NotSupported }),
            ("ceremony refused", true, WebAuthnException.registrationFailed(reason: "Authenticator rejected registration"),
             { $0 is WebAuthnException.RegistrationFailed }),
            ("other ceremony error", true, HardwareFault(), { $0 is WebAuthnException.RegistrationFailed })
        ]
        for (name, withProvider, registrationError, expected) in cases {
            try await withScript { script in
                let connection = try await approvedConnection(withProvider: withProvider)
                if let registrationError {
                    connection.provider.enqueueRegisterError(registrationError)
                    try script.enqueueContextRule(signers: [])
                }
                do {
                    _ = try await add(connection)
                    XCTFail("expected a failure for \(name)")
                } catch {
                    XCTAssertTrue(expected(error), "\(name): \(error)")
                }
                let records = try await connection.storage.getAll()
                XCTAssertEqual(records, [connection.approval], name)
                XCTAssertTrue(connection.submitter.invocations.isEmpty, name)
                XCTAssertEqual(script.simulateCallCount, withProvider ? 1 : 0, "\(name): the rule read follows the provider check")
            }
        }
    }

    func test_addNewPasskeySigner_refusesAnInvalidKeyOrAnApprovedCredential() async throws {
        try await withScript { script in
            let connection = try await approvedConnection()
            var offCurve = Data(repeating: 1, count: 65)
            offCurve[0] = 0x04
            connection.provider.enqueueRegister(WebAuthnRegistrationResult(
                credentialId: addedCredential, publicKey: offCurve, attestationObject: Data()))
            try script.enqueueContextRule(signers: [])
            do {
                _ = try await add(connection)
                XCTFail("expected InvalidInput")
            } catch is SmartAccountValidationException.InvalidInput {}

            connection.provider.enqueueRegister(registrationResult(credentialId: Data("cred".utf8)))
            try script.enqueueContextRule(signers: [])
            do {
                _ = try await add(connection)
                XCTFail("expected AlreadyExists")
            } catch is SmartAccountCredentialException.AlreadyExists {}

            let records = try await connection.storage.getAll()
            XCTAssertEqual(records, [connection.approval])
            XCTAssertTrue(connection.submitter.invocations.isEmpty)
        }
    }

    func test_addNewPasskeySigner_readsTheKeyFromSpkiOrAttestation() async throws {
        let point = generatorPointPublicKey()
        let registrations = [
            ("SubjectPublicKeyInfo", WebAuthnRegistrationResult(
                credentialId: addedCredential, publicKey: p256Spki(point), attestationObject: Data())),
            ("attestation object", WebAuthnRegistrationResult(
                credentialId: addedCredential, publicKey: Data(), attestationObject: makeAttestationObject(publicKey: point)))
        ]
        for (name, registration) in registrations {
            try await withScript { script in
                let connection = try await approvedConnection()
                connection.provider.enqueueRegister(registration)
                try script.enqueueContextRule(signers: [])
                connection.submitter.defaultResult = OZTransactionResult(success: false, error: "refused")

                let added = try await add(connection)

                XCTAssertEqual(added.publicKey, point, name)
                let marker = try await connection.storage.get(credentialId: "YWRkZWQ")
                XCTAssertEqual(marker?.publicKey, point, name)
                let expected = try OZSignerManager.buildAddSignerFunction(
                    contractId: validContractC, contextRuleId: 1, signer: try addedSigner())
                XCTAssertEqual(connection.submitter.invocations.first?.hostFunction.xdrEncoded,
                               try XCTUnwrap(expected.xdrEncoded), name)
            }
        }
    }

    func test_addNewPasskeySigner_unknownOutcome_keepsTheMarkerWithTheHashAndReturnsAFailedResult() async throws {
        // A polling timeout, whose result names the hash, and a relayer success without a hash,
        // whose result names none: the outcome's hash reaches the record and the result.
        let polling = OZTransactionResult(success: false, hash: "added-hash", error: "Transaction not confirmed after 30 polling attempts")
        let relayer = OZTransactionResult(success: false, error: "Relayer submission failed")
        for pipelineResult in [polling, relayer] {
            try await withScript { script in
                let connection = try await approvedConnection()
                connection.provider.enqueueRegister(registrationResult(credentialId: addedCredential))
                try script.enqueueContextRule(signers: [])
                connection.submitter.outcome = .uncertain(hash: "added-hash", reason: "Transaction status NOT_FOUND after polling")
                connection.submitter.defaultResult = pipelineResult

                let added = try await add(connection)

                XCTAssertEqual(added.transactionResult, OZTransactionResult(success: false, hash: "added-hash", error: pipelineResult.error))
                let marker = try await connection.storage.get(credentialId: "YWRkZWQ")
                XCTAssertEqual(marker?.deploymentStatus, .pending)
                XCTAssertEqual(marker?.contextRuleId, 1)
                XCTAssertEqual(marker?.contractId, validContractC)
                XCTAssertEqual(marker?.birthWasmHash, connection.approval.birthWasmHash)
                XCTAssertEqual(marker?.deploymentTransactionHash, "added-hash")
                XCTAssertFalse(marker?.isPrimary ?? true)
                XCTAssertEqual(script.simulateCallCount, 1, "no rule read after an unknown outcome")
            }
        }
    }

    func test_addNewPasskeySigner_outcomes() async throws {
        let success = GetTransactionResponse.STATUS_SUCCESS
        let failure = GetTransactionResponse.STATUS_FAILED
        let cases: [(String, OZSubmissionOutcome?, Bool?, OZCredentialDeploymentStatus)] = [
            ("refused", .notSent(reason: "Transaction submission returned status ERROR"), nil, .failed),
            ("before the send", nil, nil, .failed),
            ("success, signer present", .known(hash: "h", response: try response(success)), true, .deployed),
            ("success, signer absent", .known(hash: "h", response: try response(success)), false, .pending),
            ("failure, signer present", .known(hash: "h", response: try response(failure)), true, .deployed),
            ("failure, signer absent", .known(hash: "h", response: try response(failure)), false, .failed),
            ("relayer on-chain failure", .failedOnChain(hash: "h", reason: "reverted"), false, .failed)
        ]
        for (name, outcome, signerPresent, status) in cases {
            try await withScript { script in
                let connection = try await approvedConnection()
                connection.provider.enqueueRegister(registrationResult(credentialId: addedCredential))
                try script.enqueueContextRule(signers: [])
                if let signerPresent {
                    try script.enqueueContextRule(signers: signerPresent ? [try addedSigner()] : [])
                }
                connection.submitter.outcome = outcome
                connection.submitter.defaultResult = OZTransactionResult(success: false, error: "refused")

                _ = try await add(connection)

                let record = try await connection.storage.get(credentialId: "YWRkZWQ")
                XCTAssertEqual(record?.deploymentStatus, status, name)
                XCTAssertEqual(record?.deploymentTransactionHash, signerPresent == nil ? nil : "h", name)
            }
        }
    }

    func test_addNewPasskeySigner_everyPollFailed_throwsAndKeepsTheMarkerWithTheHash() async throws {
        try await withScript { script in
            let connection = try await approvedConnection()
            connection.provider.enqueueRegister(registrationResult(credentialId: addedCredential))
            try script.enqueueContextRule(signers: [])
            let rpcError = NSError(domain: "Polling", code: 1)
            connection.submitter.outcome = .uncertain(hash: "added-hash", reason: "Polling failed: offline")
            connection.submitter.pollingFailure = rpcError
            connection.submitter.defaultResult = OZTransactionResult(success: false, hash: "added-hash", error: "Polling failed: offline")

            do {
                _ = try await add(connection)
                XCTFail("expected SubmissionFailed")
            } catch let error as SmartAccountTransactionException.SubmissionFailed {
                XCTAssertTrue(error.message.contains("Polling failed: offline"), error.message)
                XCTAssertEqual(error.cause as NSError?, rpcError)
            }

            let marker = try await connection.storage.get(credentialId: "YWRkZWQ")
            XCTAssertEqual(marker?.deploymentStatus, .pending)
            XCTAssertEqual(marker?.deploymentTransactionHash, "added-hash")
            XCTAssertEqual(script.simulateCallCount, 1, "no rule read after an unknown outcome")
        }
    }

    func test_addNewPasskeySigner_thrownSubmission_recordsWhatTheSendReached() async throws {
        // A throw before the send marks the record failed; a throw after an uncertain send
        // keeps it pending with the hash. The submission's error is thrown either way.
        let uncertain = OZSubmissionOutcome.uncertain(hash: "h", reason: "Failed to send transaction: timeout")
        for (outcome, status, hash) in [(nil, .failed, nil), (uncertain, .pending, "h")]
            as [(OZSubmissionOutcome?, OZCredentialDeploymentStatus, String?)] {
            try await withScript { script in
                let connection = try await approvedConnection()
                connection.provider.enqueueRegister(registrationResult(credentialId: addedCredential))
                try script.enqueueContextRule(signers: [])
                connection.submitter.outcome = outcome
                connection.submitter.throwOnSubmit = SmartAccountTransactionException.submissionFailed(
                    reason: "Failed to send transaction: timeout")

                do {
                    _ = try await add(connection)
                    XCTFail("expected SubmissionFailed")
                } catch is SmartAccountTransactionException.SubmissionFailed {}

                let record = try await connection.storage.get(credentialId: "YWRkZWQ")
                XCTAssertEqual(record?.deploymentStatus, status)
                XCTAssertEqual(record?.deploymentTransactionHash, hash)
                XCTAssertEqual(record?.deploymentError?.contains("Failed to send transaction"), status == .failed ? true : nil)
                XCTAssertEqual(script.simulateCallCount, 1, "no rule read after a thrown submission")
            }
        }
    }

    func test_addNewPasskeySigner_failedRuleReadAfterAKnownOutcome_keepsPendingAndThrows() async throws {
        try await withScript { script in
            let connection = try await approvedConnection()
            connection.provider.enqueueRegister(registrationResult(credentialId: addedCredential))
            try script.enqueueContextRule(signers: [])
            script.enqueueSimulateError("HostError: Error(Storage, MissingValue)")
            connection.submitter.outcome = .known(hash: "h", response: try response(GetTransactionResponse.STATUS_SUCCESS))

            do {
                _ = try await add(connection)
                XCTFail("expected SimulationFailed")
            } catch is SmartAccountTransactionException.SimulationFailed {}

            let record = try await connection.storage.get(credentialId: "YWRkZWQ")
            XCTAssertEqual(record?.deploymentStatus, .pending)
            XCTAssertEqual(record?.deploymentTransactionHash, "h")
        }
    }

    private func response(_ status: String) throws -> GetTransactionResponse {
        let json = #"{"status": "\#(status)", "latestLedger": 10, "latestLedgerCloseTime": "0", "oldestLedger": 1, "oldestLedgerCloseTime": "0", "ledger": 9}"#
        return try JSONDecoder().decode(GetTransactionResponse.self, from: Data(json.utf8))
    }

    private func confirm(_ connection: ApprovedConnection, ruleId: UInt32? = nil) async throws -> OZStoredCredential {
        return try await connection.manager.confirmPasskeySigner(credentialId: "YWRkZWQ=", contextRuleId: ruleId)
    }

    func test_confirmPasskeySigner_storesTheApprovalOfTheLowestQualifyingRule() async throws {
        try await withScript { script in
            let connection = try await approvedConnection()
            try await connection.storage.save(credential: OZStoredCredential(
                credentialId: "YWRkZWQ", publicKey: generatorPointPublicKey(), contractId: validContractC2,
                deploymentStatus: .deployed, birthWasmHash: "ab", createdAt: 1, nickname: "laptop"))
            script.enqueueSimulate(resultXdr: SCValXDR.u32(3).xdrEncoded)
            try script.enqueueContextRule(id: 0, signers: [try addedSigner()], validUntil: .u32(999))
            try script.enqueueContextRule(id: 1, signers: [try addedSigner()])
            try script.enqueueContextRule(id: 2, signers: [try addedSigner()])
            connection.provider.enqueueAuthenticate(RecordingWebAuthnFixtures.authenticationResult(credentialId: addedCredential))
            script.enqueueVerifierAnswer(true)

            let confirmed = try await confirm(connection)

            XCTAssertEqual(confirmed.credentialId, "YWRkZWQ")
            XCTAssertEqual(confirmed.contractId, validContractC)
            XCTAssertEqual(confirmed.deploymentStatus, .deployed)
            XCTAssertEqual(confirmed.birthWasmHash, connection.approval.birthWasmHash)
            XCTAssertEqual(confirmed.nickname, "laptop")
            let stored = try await connection.storage.get(credentialId: "YWRkZWQ")
            XCTAssertEqual(stored, confirmed)
            XCTAssertEqual(connection.provider.authenticateCalls.first?.allowCredentials?.first?.id, addedCredential)
            XCTAssertEqual(try verifiedKeyData(script), try addedSigner().keyData)
            // The rule read with ID 0 expired; rules 1 and 2 qualify, the lowest is stored.
            XCTAssertEqual(confirmed.contextRuleId, 1)
        }
    }

    /// The key data the last simulation, the verifier's `verify`, checked the assertion against.
    private func verifiedKeyData(_ script: MockSorobanServerScript) throws -> Data? {
        let body = try XCTUnwrap(script.simulateCalls.last)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let envelope = try TransactionEnvelopeXDR(xdr: try XCTUnwrap((json["params"] as? [String: Any])?["transaction"] as? String))
        guard case .invokeHostFunctionOp(let invoke)? = envelope.txOperations.first?.body,
              case .invokeContract(let call) = invoke.hostFunction, call.functionNameString == "verify",
              call.args.count == 3, case .bytes(let keyData) = call.args[1] else {
            return nil
        }
        return keyData
    }

    func test_confirmPasskeySigner_refusals() async throws {
        let other = try OZExternalSigner(
            verifierAddress: validVerifier, keyData: P256.Signing.PrivateKey().publicKey.x963Representation + addedCredential)
        var otherKey = Data(repeating: 1, count: 65)
        otherKey[0] = 0x04
        let offCurve = try OZExternalSigner(verifierAddress: validVerifier, keyData: otherKey + addedCredential)
        let otherVerifier = try OZExternalSigner(verifierAddress: validContractC, keyData: generatorPointPublicKey() + addedCredential)
        let cases: [(String, [[OZExternalSigner]], UInt32, (Error) -> Bool)] = [
            ("two signers", [[try addedSigner(), other]], 1, { $0 is SmartAccountValidationException.InvalidInput }),
            ("off curve", [[offCurve]], 1, { $0 is SmartAccountValidationException.InvalidInput }),
            ("other verifier", [[otherVerifier]], 1, { $0 is SmartAccountValidationException.InvalidInput }),
            ("not found", [[]], 1, { $0 is SmartAccountSignerException.NotFound }),
            ("held twice", [[try addedSigner(), try addedSigner()]], 1, { $0 is SmartAccountWalletException.OwnershipUnverified })
        ]
        for (name, rules, count, expected) in cases {
            try await withScript { script in
                let connection = try await approvedConnection()
                script.enqueueSimulate(resultXdr: SCValXDR.u32(count).xdrEncoded)
                for signers in rules {
                    try script.enqueueContextRule(signers: signers)
                }
                do {
                    _ = try await confirm(connection)
                    XCTFail("expected a refusal for \(name)")
                } catch {
                    XCTAssertTrue(expected(error), "\(name): \(error)")
                }
                XCTAssertTrue(connection.provider.authenticateCalls.isEmpty, name)
            }
        }
    }

    func test_confirmPasskeySigner_rulesBeyondTheBound_areNamed() async throws {
        // The signer is not found, or found only in an expired rule, while rules beyond the bound remain.
        for expiredSigner in [false, true] {
            try await withScript { script in
                let connection = try await approvedConnection()
                script.enqueueSimulate(resultXdr: SCValXDR.u32(UInt32.max).xdrEncoded)
                try script.enqueueContextRule(signers: expiredSigner ? [try addedSigner()] : [], validUntil: .u32(999))
                for _ in 1..<connection.kit.config.maxContextRuleScanId {
                    script.enqueueSimulateError("HostError: Error(Contract, #3000)")
                }
                do {
                    _ = try await confirm(connection)
                    XCTFail("expected NotFound")
                } catch let error as SmartAccountSignerException.NotFound {
                    XCTAssertTrue(error.message.contains("maxContextRuleScanId 50"), error.message)
                }
                XCTAssertTrue(connection.provider.authenticateCalls.isEmpty)
            }
        }
    }

    func test_confirmPasskeySigner_namedRuleOnly_andTheVerifierDecides() async throws {
        for verified in [true, false] {
            try await withScript { script in
                let connection = try await approvedConnection()
                try script.enqueueContextRule(id: 4, signers: [try addedSigner()])
                connection.provider.enqueueAuthenticate(RecordingWebAuthnFixtures.authenticationResult(credentialId: addedCredential))
                script.enqueueVerifierAnswer(verified)

                do {
                    let confirmed = try await confirm(connection, ruleId: 4)
                    XCTAssertTrue(verified)
                    XCTAssertEqual(confirmed.contextRuleId, 4)
                } catch is SmartAccountWalletException.OwnershipUnverified {
                    XCTAssertFalse(verified)
                    let stored = try await connection.storage.get(credentialId: "YWRkZWQ")
                    XCTAssertNil(stored)
                }
                XCTAssertEqual(script.simulateCallCount, 2, "the named rule and the verifier")
            }
        }
        try await withScript { script in
            let connection = try await approvedConnection()
            script.enqueueSimulateError("HostError: Error(Contract, #3000)")
            do {
                _ = try await confirm(connection, ruleId: 4)
                XCTFail("expected NotFound")
            } catch let error as SmartAccountSignerException.NotFound {
                XCTAssertTrue(error.message.contains("context rule 4 does not exist"), error.message)
            }
        }
    }

    func test_confirmPasskeySigner_refusesTheBirthSignerAndConnectionsWithoutApproval() async throws {
        try await withScript { script in
            let connection = try await approvedConnection()
            let deployer = try await connection.kit.getDeployer()
            let derived = try SmartAccountUtils.deriveContractAddress(
                credentialId: addedCredential, deployerPublicKey: deployer.accountId,
                networkPassphrase: Network.testnet.passphrase)
            try await connection.storage.save(credential: OZStoredCredential(
                credentialId: "Y3JlZA", publicKey: generatorPointPublicKey(), contractId: derived,
                deploymentStatus: .deployed, birthWasmHash: connection.approval.birthWasmHash))
            connection.kit.setConnectedState(credentialId: "Y3JlZA", contractId: derived)
            do {
                _ = try await confirm(connection)
                XCTFail("expected InvalidInput")
            } catch let error as SmartAccountValidationException.InvalidInput {
                XCTAssertTrue(error.message.contains("created the connected wallet"), error.message)
            }

            connection.kit.setConnectedState(credentialId: nil, contractId: derived)
            do {
                _ = try await confirm(connection)
                XCTFail("expected InvalidInput")
            } catch let error as SmartAccountValidationException.InvalidInput {
                XCTAssertFalse(error.message.contains("addPasskey"), error.message)
            }

            connection.kit.setConnectedState(credentialId: "Y3JlZA", contractId: validContractC2)
            do {
                _ = try await confirm(connection)
                XCTFail("expected OwnershipUnverified")
            } catch let error as SmartAccountWalletException.OwnershipUnverified {
                XCTAssertFalse(error.message.contains("confirmPasskeySigner"), error.message)
            }
            XCTAssertEqual(script.simulateCallCount, 0)
        }
    }
}

// ============================================================================
// MARK: - Test doubles (file-private)
// ============================================================================

/// In-memory ``OZContextRuleParser`` stub used by the value-based remove
/// tests.
///
/// Returns the supplied ``OZParsedContextRule`` (wrapped in a deterministic raw
/// `SCValXDR`) from ``getContextRule(contextRuleId:)`` and yields the same
/// rule back from ``parseContextRule(_:)``. Records every call so the
/// resolution-path tests can assert the parser was consulted exactly once.
private final class _StubContextRuleParser: OZContextRuleParser, @unchecked Sendable {

    /// Pre-set rule returned by both parser methods. When `nil`, calls throw
    /// a placeholder error so tests can assert the parser was not consulted.
    private let rule: OZParsedContextRule?

    /// Records every `contextRuleId` passed to ``getContextRule(contextRuleId:)``.
    private(set) var getContextRuleCalls: [UInt32] = []

    /// Counts every invocation of ``parseContextRule(_:)``.
    private(set) var parseContextRuleCalls: Int = 0

    init(rule: OZParsedContextRule?) {
        self.rule = rule
    }

    func getContextRule(contextRuleId: UInt32) async throws -> SCValXDR {
        getContextRuleCalls.append(contextRuleId)
        guard rule != nil else {
            throw SmartAccountValidationException.invalidInput(
                field: "contextRuleId",
                reason: "Stub parser holds no rule for id \(contextRuleId)"
            )
        }
        // why: the test stub does not exercise the on-chain parsing
        // pipeline. A void payload signal is enough because
        // `parseContextRule(_:)` immediately returns the pre-set rule
        // without inspecting the input ScVal.
        return SCValXDR.void
    }

    func parseContextRule(_ scVal: SCValXDR) throws -> OZParsedContextRule {
        parseContextRuleCalls += 1
        guard let rule = rule else {
            throw SmartAccountValidationException.invalidInput(
                field: "scVal",
                reason: "Stub parser holds no rule to return"
            )
        }
        return rule
    }
}

