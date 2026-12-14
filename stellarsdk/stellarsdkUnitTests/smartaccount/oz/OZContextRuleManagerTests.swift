//
//  OZContextRuleManagerTests.swift
//  stellarsdkUnitTests
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import XCTest
@testable import stellarsdk

/// Manager-level coverage for ``OZContextRuleManager``.
///
/// These tests focus on the validation surface of
/// ``OZContextRuleManager/addContextRule(contextType:name:validUntil:signers:policies:selectedSigners:forceMethod:resolveContextRuleIds:)``
/// — empty-name, zero signers and policies, signers-over-limit, and
/// policies-over-limit — together with the validation surfaces of the
/// remaining state-changing methods
/// (``OZContextRuleManager/updateName(id:name:selectedSigners:forceMethod:resolveContextRuleIds:)``,
/// ``OZContextRuleManager/updateValidUntil(id:validUntil:selectedSigners:forceMethod:resolveContextRuleIds:)``,
/// ``OZContextRuleManager/removeContextRule(id:selectedSigners:forceMethod:resolveContextRuleIds:)``)
/// to lock down their pre-submission contracts.
///
/// Network-dependent paths (the actual host-function submission performed by
/// the kit's transaction operations after validation succeeds) are exercised
/// by the dedicated transaction-pipeline tests and the integration test
/// suite; the coverage here focuses on validation, routing decisions, and
/// the configuration-error surfacing for the multi-signer path.
final class OZContextRuleManagerTests: XCTestCase {

    func test_cancellationBoundary_table() async throws {
        let fixture = try OZCancellationFixture()
        let kit = fixture.kit
        let account = OZCancellationFixture.account
        let signer = try OZDelegatedSigner(address: account)
        let manager = OZContextRuleManager(kit: kit)
        await assertCancelledCalls([
            ("addContextRule", { _ = try await manager.addContextRule(contextType: .defaultRule, name: "cancel", signers: [signer]) }),
            ("getContextRule", { _ = try await manager.getContextRule(id: 0) }),
            ("getContextRulesCount", { _ = try await manager.getContextRulesCount() }),
            // Guard: cancellation also propagates through the delegated boundary.
            ("getAllContextRules", { _ = try await manager.getAllContextRules(maxScanId: 1) }),
            // Guard: cancellation also propagates through the delegated boundary.
            ("listContextRules", { _ = try await manager.listContextRules(maxScanId: 1) }),
            // Guard: cancellation also propagates through the delegated boundary.
            ("updateName", { _ = try await manager.updateName(id: 0, name: "cancel") }),
            // Guard: cancellation also propagates through the delegated boundary.
            ("updateValidUntil", { _ = try await manager.updateValidUntil(id: 0, validUntil: nil) }),
            // Guard: cancellation also propagates through the delegated boundary.
            ("removeContextRule", { _ = try await manager.removeContextRule(id: 0) })
        ])
        try await fixture.assertNoWrites()
        // Entry checks must win over the disconnected-kit error.
        kit.clearConnectedState()
        await assertCancelledCalls([
            ("updateName disconnected", { _ = try await manager.updateName(id: 0, name: "cancel") }),
            ("updateValidUntil disconnected", { _ = try await manager.updateValidUntil(id: 0, validUntil: nil) }),
            ("removeContextRule disconnected", { _ = try await manager.removeContextRule(id: 0) })
        ], onEntry: true)
    }

    // MARK: - Fixtures

    private let validContractAddress =
        "CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD2KM"
    private let validAccountAddress =
        "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ"

    private func buildConfig() throws -> OZSmartAccountConfig {
        return try OZSmartAccountConfig(
            rpcUrl: "http://127.0.0.1:1",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: validContractAddress
        )
    }

    private func disconnectedKit() throws -> (MockOZSmartAccountKit, OZContextRuleManager) {
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        return (kit, OZContextRuleManager(kit: kit))
    }

    private func connectedKit(
        contractId: String? = nil
    ) throws -> (MockOZSmartAccountKit, OZContextRuleManager) {
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        kit.setConnectedState(
            credentialId: "test-credential-id",
            contractId: contractId ?? validContractAddress
        )
        return (kit, OZContextRuleManager(kit: kit))
    }

    /// Generates a deterministic but unique C-address by encoding a 32-byte
    /// buffer derived from the supplied seed.
    private func generateContractAddress(seed: Int) throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        for i in 0..<32 {
            bytes[i] = UInt8((i + seed) % 256)
        }
        return try Data(bytes).encodeContractId()
    }

    // ========================================================================
    // J.3 — addContextRule validation (4 mandatory cases)
    // ========================================================================

    /// J.3-1: empty `name` is rejected with ``SmartAccountValidationException/InvalidInput``
    /// before any submission attempt is made.
    func test_addContextRule_emptyName_throws() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.addContextRule(
                contextType: .defaultRule,
                name: "",
                signers: [try OZDelegatedSigner(address: validAccountAddress)]
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertEqual(error.code, .invalidInput)
            XCTAssertTrue(error.message.contains("name"),
                          "expected 'name' in message, got: \(error.message)")
        }
    }

    /// J.3-2: a rule with no signers and no policies fails validation —
    /// the contract requires at least one of either.
    func test_addContextRule_zeroSignersAndPolicies_throws() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.addContextRule(
                contextType: .defaultRule,
                name: "EmptyRule",
                signers: [],
                policies: [:]
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertEqual(error.code, .invalidInput)
            let msg = error.message
            XCTAssertTrue(msg.contains("signer") || msg.contains("policy") || msg.contains("policies"),
                          "expected mention of signers or policies, got: \(msg)")
        }
    }

    /// J.3-3: 16 signers exceeds the `maxSigners` (15) contract limit and
    /// fails validation pre-submission.
    func test_addContextRule_sixteenSigners_throwsMaxSigners() async throws {
        let (_, manager) = try connectedKit()
        let signers = try (0..<16).map { _ in
            try OZDelegatedSigner(address: validAccountAddress)
        }
        XCTAssertEqual(signers.count, 16, "Precondition: 16 signers must construct successfully")

        do {
            _ = try await manager.addContextRule(
                contextType: .defaultRule,
                name: "TooManySigners",
                signers: signers
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertEqual(error.code, .invalidInput)
            let msg = error.message
            XCTAssertTrue(msg.contains("\(OZConstants.maxSigners)") || msg.contains("signers"),
                          "expected mention of signer limit, got: \(msg)")
        }
    }

    /// J.3-4: 6 policies exceeds the `maxPolicies` (5) contract limit and
    /// fails validation pre-submission.
    func test_addContextRule_sixPolicies_throwsMaxPolicies() async throws {
        let (_, manager) = try connectedKit()
        var policies: [String: SCValXDR] = [:]
        for i in 0..<6 {
            let address = try generateContractAddress(seed: i * 10)
            policies[address] = .void
        }
        XCTAssertEqual(policies.count, 6, "Precondition: 6 unique policy addresses required")

        do {
            _ = try await manager.addContextRule(
                contextType: .defaultRule,
                name: "TooManyPolicies",
                signers: [try OZDelegatedSigner(address: validAccountAddress)],
                policies: policies
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertEqual(error.code, .invalidInput)
            let msg = error.message
            XCTAssertTrue(msg.contains("\(OZConstants.maxPolicies)") || msg.contains("policies"),
                          "expected mention of policy limit, got: \(msg)")
        }
    }

    /// A name over ``OZConstants/maxNameSize`` UTF-8 bytes is rejected with
    /// ``SmartAccountValidationException/InvalidInput`` before any submission attempt.
    func test_addContextRule_nameOverByteLimit_throws() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.addContextRule(
                contextType: .defaultRule,
                name: String(repeating: "a", count: OZConstants.maxNameSize + 1),
                signers: [try OZDelegatedSigner(address: validAccountAddress)]
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(
                error.message.contains("Context rule name cannot exceed \(OZConstants.maxNameSize) bytes"),
                "expected name byte limit in message, got: \(error.message)"
            )
        }
    }

    /// An external signer whose key data exceeds ``OZConstants/maxExternalKeySize``
    /// bytes is rejected with ``SmartAccountValidationException/InvalidInput`` before
    /// any submission attempt.
    func test_addContextRule_oversizedExternalSigner_throws() async throws {
        let (_, manager) = try connectedKit()
        let oversized = try OZExternalSigner(
            verifierAddress: validContractAddress,
            keyData: Data(repeating: 0x01, count: OZConstants.maxExternalKeySize + 1)
        )
        do {
            _ = try await manager.addContextRule(
                contextType: .defaultRule,
                name: "rule",
                signers: [oversized]
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(
                error.message.contains("External signer key data cannot exceed \(OZConstants.maxExternalKeySize) bytes"),
                "expected key data limit in message, got: \(error.message)"
            )
        }
    }

    // ========================================================================
    // addContextRule — additional pre-submission contract checks
    // ========================================================================

    /// Disconnected kit + addContextRule must throw `SmartAccountWalletException.NotConnected`
    /// before any submission attempt.
    func test_addContextRule_notConnected_throws() async throws {
        let (_, manager) = try disconnectedKit()
        do {
            _ = try await manager.addContextRule(
                contextType: .defaultRule,
                name: "Rule",
                signers: [try OZDelegatedSigner(address: validAccountAddress)]
            )
            XCTFail("expected SmartAccountWalletException.NotConnected")
        } catch let error as SmartAccountWalletException.NotConnected {
            XCTAssertEqual(error.code, .walletNotConnected)
        }
    }

    /// Connected kit + addContextRule with a malformed policy address (non-C)
    /// must throw `SmartAccountValidationException.InvalidAddress` before submission.
    func test_addContextRule_invalidPolicyAddress_throws() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.addContextRule(
                contextType: .defaultRule,
                name: "BadPolicy",
                signers: [try OZDelegatedSigner(address: validAccountAddress)],
                policies: ["NOT-A-VALID-ADDRESS": .void]
            )
            XCTFail("expected SmartAccountValidationException.InvalidAddress")
        } catch is SmartAccountValidationException.InvalidAddress {
            // expected
        } catch let error {
            XCTFail("expected SmartAccountValidationException.InvalidAddress, got: \(error)")
        }
    }

    // ========================================================================
    // updateName — validation
    // ========================================================================

    /// Disconnected kit + updateName must throw `SmartAccountWalletException.NotConnected`
    /// before any submission attempt.
    func test_updateName_notConnected_throws() async throws {
        let (_, manager) = try disconnectedKit()
        do {
            _ = try await manager.updateName(id: 1, name: "x")
            XCTFail("expected SmartAccountWalletException.NotConnected")
        } catch is SmartAccountWalletException.NotConnected {
            // expected
        }
    }

    /// Connected kit + updateName with empty name must throw
    /// `SmartAccountValidationException.InvalidInput` before any submission attempt.
    func test_updateName_emptyName_throws() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.updateName(id: 1, name: "")
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(error.message.contains("name"))
        }
    }

    /// Connected kit + updateName with a name over the UTF-8 byte limit must throw
    /// `SmartAccountValidationException.InvalidInput` before any submission attempt.
    /// Uses a multi-byte character so the byte count (22) exceeds the limit while the
    /// character count (11) stays below it.
    func test_updateName_nameOverByteLimit_throws() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.updateName(id: 1, name: String(repeating: "ä", count: 11))
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(
                error.message.contains("Context rule name cannot exceed \(OZConstants.maxNameSize) bytes, got: 22"),
                "expected name byte limit in message, got: \(error.message)"
            )
        }
    }

    // ========================================================================
    // updateValidUntil — validation
    // ========================================================================

    /// Disconnected kit + updateValidUntil must throw
    /// `SmartAccountWalletException.NotConnected` before any submission attempt.
    func test_updateValidUntil_notConnected_throws() async throws {
        let (_, manager) = try disconnectedKit()
        do {
            _ = try await manager.updateValidUntil(id: 1, validUntil: nil)
            XCTFail("expected SmartAccountWalletException.NotConnected")
        } catch is SmartAccountWalletException.NotConnected {
            // expected
        }
    }

    // ========================================================================
    // removeContextRule — validation
    // ========================================================================

    /// Disconnected kit + removeContextRule must throw
    /// `SmartAccountWalletException.NotConnected` before any submission attempt.
    func test_removeContextRule_notConnected_throws() async throws {
        let (_, manager) = try disconnectedKit()
        do {
            _ = try await manager.removeContextRule(id: 1)
            XCTFail("expected SmartAccountWalletException.NotConnected")
        } catch is SmartAccountWalletException.NotConnected {
            // expected
        }
    }

    // ========================================================================
    // Multi-signer routing — wallet signer without external-wallet adapter
    // ========================================================================

    /// A non-empty `selectedSigners` list containing a wallet entry routes
    /// through the kit's multi-signer manager, whose initial validation
    /// rejects wallet-kind signers when the kit's config does not declare an
    /// external wallet adapter. The check surfaces as
    /// ``SmartAccountValidationException/InvalidInput`` naming the `selectedSigners`
    /// field so callers can correct the kit configuration before retrying.
    func test_addContextRule_walletSigner_withoutExternalWalletAdapter_throwsValidation() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.addContextRule(
                contextType: .defaultRule,
                name: "Rule",
                signers: [try OZDelegatedSigner(address: validAccountAddress)],
                selectedSigners: [.wallet(accountId: validAccountAddress)]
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
    // getAllContextRules / listContextRules — per-call maxScanId override
    // ========================================================================

    /// `getAllContextRules(maxScanId:)` with a non-nil override must honour the
    /// caller-supplied bound instead of the kit config default. The test
    /// scripts a count of 1 at the configured default (100) but supplies a
    /// scan bound of 2, which means the scan terminates after the count is
    /// satisfied rather than scanning up to 100.
    ///
    /// Verification: the mock RPC scripts exactly two responses — one for the
    /// count query and one for the single rule at id=0. If the override were
    /// ignored and the full config default (100) were used the pipeline would
    /// issue additional simulate calls, causing the scripted FIFO to
    /// return errors and the test to behave incorrectly.
    func test_getAllContextRules_perCallMaxScanId_override_isHonoured() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let (kit, manager) = try connectedKitWithScriptedServer()
        let deployer = try await kit.getDeployer()

        // count query: 1 stored rule.
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 1)
        script.enqueueSimulate(resultXdr: SCValXDR.u32(1).xdrEncoded ?? "")

        // getContextRule(id: 0) — one rule payload.
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 2)
        let ruleScVal = SCValXDR.u32(0xABCD)
        script.enqueueSimulate(resultXdr: ruleScVal.xdrEncoded ?? "")

        // Use a per-call override of 2 (distinct from the kit default of 100).
        let result = try await manager.getAllContextRules(maxScanId: 2)
        XCTAssertEqual(result.count, 1, "Expected exactly 1 rule")
        if case .u32(let v) = result.first {
            XCTAssertEqual(v, 0xABCD)
        } else {
            XCTFail("Expected u32 rule scVal, got: \(String(describing: result.first))")
        }
    }

    /// `listContextRules(maxScanId:)` with a non-nil override must forward the
    /// bound to the underlying `getAllContextRules(maxScanId:)` scan. The test
    /// scripts a count of 0 so no per-rule simulate calls are issued, and the
    /// return value is an empty list regardless of the override value.
    ///
    /// The key assertion is that passing `maxScanId: 5` (distinct from any
    /// config default) completes without error, confirming the parameter is
    /// accepted and routed correctly through the parsed layer.
    func test_listContextRules_perCallMaxScanId_override_isHonoured() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let (kit, manager) = try connectedKitWithScriptedServer()
        let deployer = try await kit.getDeployer()

        // count = 0 — no rules, no per-rule walk regardless of maxScanId.
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 1)
        script.enqueueSimulate(resultXdr: SCValXDR.u32(0).xdrEncoded ?? "")

        // Use a per-call override of 5 (distinct from the kit config default).
        let rules = try await manager.listContextRules(maxScanId: 5)
        XCTAssertEqual(rules.count, 0, "Expected empty list when count is zero")
    }

    // ========================================================================
    // Task cancellation propagation
    // ========================================================================

    /// Cancellation on entry stops the rule scan before the first RPC.
    func test_getAllContextRules_cancellation_propagatesCancellationError() async throws {
        let (_, manager) = try connectedKit()

        let task = Task { [manager] in
            cancelCurrentTask()
            return try await manager.getAllContextRules()
        }

        do {
            _ = try await task.value
            XCTFail("expected CancellationError")
        } catch is CancellationError {
        } catch {
            XCTFail("expected CancellationError, got \(error)")
        }
    }

    // ========================================================================
    // Read-side manager surface — coverage against MockSorobanServer
    // ========================================================================

    /// `getContextRule(id:)` returns the raw `SCValXDR` payload reported by the
    /// contract via simulation. The script returns a `void` ScVal here so the
    /// production code's "extract first result" path is exercised end-to-end
    /// without producing a fully-formed context-rule map (parsing is covered
    /// by ``OZContextRuleParsingTests``).
    func test_getContextRule_happyPath_returnsScValPayload() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let (kit, manager) = try connectedKitWithScriptedServer()
        let deployer = try await kit.getDeployer()

        // Account fetch precedes simulate — script the deployer entry first.
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 1)
        let returnedScVal = SCValXDR.u32(0xDEADBEEF)
        script.enqueueSimulate(resultXdr: returnedScVal.xdrEncoded ?? "")

        let result = try await manager.getContextRule(id: 7)
        guard case .u32(let value) = result else {
            return XCTFail("expected u32 result, got \(result)")
        }
        XCTAssertEqual(value, 0xDEADBEEF)
    }

    /// `getContextRule(id:)` must surface `SmartAccountWalletException.NotConnected` when
    /// the kit holds no connected smart account, before any RPC traffic is
    /// issued.
    func test_getContextRule_notConnected_throws() async throws {
        let (_, manager) = try disconnectedKit()
        do {
            _ = try await manager.getContextRule(id: 1)
            XCTFail("expected SmartAccountWalletException.NotConnected")
        } catch is SmartAccountWalletException.NotConnected {
            // expected
        }
    }

    /// `getContextRulesCount()` returns the parsed `UInt32` count emitted by
    /// the contract's `get_context_rules_count` method.
    func test_getContextRulesCount_happyPath_returnsExpectedU32() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let (kit, manager) = try connectedKitWithScriptedServer()
        let deployer = try await kit.getDeployer()
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 1)
        script.enqueueSimulate(resultXdr: SCValXDR.u32(42).xdrEncoded ?? "")

        let count = try await manager.getContextRulesCount()
        XCTAssertEqual(count, 42)
    }

    /// A `getContextRulesCount()` result that is a string, not a `U32`, is refused with a
    /// message that shows the string.
    func test_getContextRulesCount_stringResult_messageShowsTheString() async throws {
        let cases: [(SCValXDR, String)] = [
            (.string("say \"42\"\né"), #"string("say \"42\"\né")"#),
            (.string(Data([0xFF, 0xFE]) + Data(" abc".utf8)), #"string("\xff\xfe abc")"#),
        ]
        for (result, shown) in cases {
            let script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            defer {
                MockSorobanServer.deactivate()
                MockURLProtocol.reset()
            }
            let (kit, manager) = try connectedKitWithScriptedServer()
            let deployer = try await kit.getDeployer()
            script.setGetAccountResponse(accountId: deployer.accountId, sequence: 1)
            script.enqueueSimulate(resultXdr: result.xdrEncoded ?? "")
            do {
                _ = try await manager.getContextRulesCount()
                XCTFail("expected SmartAccountValidationException.InvalidInput for \(shown)")
            } catch let error as SmartAccountValidationException.InvalidInput {
                XCTAssertEqual(
                    error.message,
                    "Invalid input for result: Expected U32 result from get_context_rules_count, got: \(shown)"
                )
            }
        }
    }

    /// `getContextRulesCount()` must surface `SmartAccountWalletException.NotConnected`
    /// before any RPC traffic when the kit is disconnected.
    func test_getContextRulesCount_notConnected_throws() async throws {
        let (_, manager) = try disconnectedKit()
        do {
            _ = try await manager.getContextRulesCount()
            XCTFail("expected SmartAccountWalletException.NotConnected")
        } catch is SmartAccountWalletException.NotConnected {
            // expected
        }
    }

    /// `listContextRules()` is the parsed equivalent of `getAllContextRules`.
    /// When the count is zero, the manager must return an empty list without
    /// issuing any per-rule simulation.
    func test_listContextRules_zeroCount_returnsEmptyList() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let (kit, manager) = try connectedKitWithScriptedServer()
        let deployer = try await kit.getDeployer()
        // Single getAccount + count=0 simulate; no further per-rule walk.
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 1)
        script.enqueueSimulate(resultXdr: SCValXDR.u32(0).xdrEncoded ?? "")

        let rules = try await manager.listContextRules()
        XCTAssertEqual(rules.count, 0)
    }

    /// `listContextRules()` must surface `SmartAccountWalletException.NotConnected` before
    /// any RPC traffic when the kit is disconnected.
    func test_listContextRules_notConnected_throws() async throws {
        let (_, manager) = try disconnectedKit()
        do {
            _ = try await manager.listContextRules()
            XCTFail("expected SmartAccountWalletException.NotConnected")
        } catch is SmartAccountWalletException.NotConnected {
            // expected
        }
    }

    // ========================================================================
    // Helpers
    // ========================================================================

    /// Connected kit variant whose ``SorobanServer`` points at a URL the
    /// `MockURLProtocol`-driven script can intercept. Required for the
    /// read-side tests above; the default ``connectedKit()`` helper points
    /// at `127.0.0.1:1` for connection-refused fast-fail behaviour.
    private func connectedKitWithScriptedServer(
        contractId: String? = nil
    ) throws -> (MockOZSmartAccountKit, OZContextRuleManager) {
        let kit = MockOZSmartAccountKit(
            config: try buildConfig(),
            sorobanServer: MockSorobanServer.makeMockedSorobanServer()
        )
        kit.setConnectedState(
            credentialId: "test-credential-id",
            contractId: contractId ?? validContractAddress
        )
        return (kit, OZContextRuleManager(kit: kit))
    }

    // ========================================================================
    // Batch C — updateName / updateValidUntil / removeContextRule submission
    // ========================================================================

    // ========================================================================
    // addContextRule — validUntil and policy encoding paths
    // ========================================================================

    /// `addContextRule` with a non-nil `validUntil` must build a U32 ScVal
    /// for the `valid_until` field and reach the submission layer (line 176).
    func test_addContextRule_withValidUntil_initiatesSubmission() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.addContextRule(
                contextType: .defaultRule,
                name: "ExpiringRule",
                validUntil: 900_000,
                signers: [try OZDelegatedSigner(address: validAccountAddress)]
            )
            XCTFail("expected network error from non-routable RPC")
        } catch is SmartAccountWalletException {
            XCTFail("unexpected SmartAccountWalletException — kit is connected")
        } catch is SmartAccountValidationException {
            XCTFail("unexpected SmartAccountValidationException — input is valid")
        } catch {
            // Any non-validation error means the host function was built
            // (including the valid_until U32 ScVal) and submission was attempted.
        }
    }

    /// `addContextRule` with a non-empty policy map must encode the policy
    /// `SCMapEntryXDR` entries (lines 191-195) and reach the submission layer.
    func test_addContextRule_withPolicy_initiatesSubmission() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.addContextRule(
                contextType: .defaultRule,
                name: "RuleWithPolicy",
                signers: [try OZDelegatedSigner(address: validAccountAddress)],
                policies: [validContractAddress: .void]
            )
            XCTFail("expected network error from non-routable RPC")
        } catch is SmartAccountWalletException {
            XCTFail("unexpected SmartAccountWalletException — kit is connected")
        } catch is SmartAccountValidationException {
            XCTFail("unexpected SmartAccountValidationException — policy address is valid")
        } catch {
            // Policy encoding executed; RPC error confirms submission was attempted.
        }
    }

    /// `updateName` with a valid non-empty name on a connected kit must reach
    /// the submission layer and fail with a network error (not a validation or
    /// configuration error).
    func test_updateContextRuleName_connected_callsSubmit() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.updateName(id: 0, name: "NewName")
            XCTFail("expected network or transaction error from non-routable RPC")
        } catch is SmartAccountWalletException {
            XCTFail("unexpected SmartAccountWalletException — kit is connected")
        } catch is SmartAccountValidationException {
            XCTFail("unexpected SmartAccountValidationException — name is valid")
        } catch {
            // Any non-validation error means validation passed and the
            // manager attempted to reach the RPC endpoint.
        }
    }

    /// `updateName` with an empty string must throw
    /// `SmartAccountValidationException.InvalidInput` before any network access.
    func test_updateContextRuleName_emptyName_throwsValidationException() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.updateName(id: 0, name: "")
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(
                error.message.contains("name"),
                "error must mention the name field, got: \(error.message)"
            )
        }
    }

    /// `updateValidUntil` with a non-nil `validUntil` on a connected kit must
    /// build a U32-valued `valid_until` argument and reach the submission layer.
    func test_updateValidUntil_withValue_encodesU32() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.updateValidUntil(id: 1, validUntil: 500_000)
            XCTFail("expected network or transaction error from non-routable RPC")
        } catch is SmartAccountWalletException {
            XCTFail("unexpected SmartAccountWalletException — kit is connected")
        } catch {
            // Any non-wallet error means validation passed and the build succeeded.
        }
    }

    /// `updateValidUntil` with `nil` must build a Void-valued `valid_until`
    /// argument and reach the submission layer.
    func test_updateValidUntil_nil_encodesVoid() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.updateValidUntil(id: 2, validUntil: nil)
            XCTFail("expected network or transaction error from non-routable RPC")
        } catch is SmartAccountWalletException {
            XCTFail("unexpected SmartAccountWalletException — kit is connected")
        } catch {
            // Any non-wallet error means build succeeded and submission was attempted.
        }
    }

    /// `removeContextRule` on a connected kit must build the host function
    /// and reach the submission layer.
    func test_removeContextRule_connected_callsSubmit() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.removeContextRule(id: 3)
            XCTFail("expected network or transaction error from non-routable RPC")
        } catch is SmartAccountWalletException {
            XCTFail("unexpected SmartAccountWalletException — kit is connected")
        } catch {
            // Any non-wallet error means the host function was built and
            // submission was attempted.
        }
    }

    // ========================================================================
    // Batch C — resolveContextRuleIdsForEntry (multi-candidate resolution)
    // ========================================================================

    /// When the rule set has two candidates for the same context type and the
    /// supplied signers match exactly one of them, the resolver must return
    /// that rule's identifier.
    func test_resolveContextRuleIds_multipleCandidates_exactMatch_returnsMatchingRule() async throws {
        let signerA = try OZDelegatedSigner(address: validAccountAddress)
        let signerB = try OZDelegatedSigner(address: "GBGWONUYEPTSADFMLRQSPRAPTWMGX5PMQXXHGSBVRF2KLUNVZT57SLVW")

        let ruleExact = OZParsedContextRule(
            id: 10,
            contextType: .defaultRule,
            name: "RuleExact",
            signers: [signerA],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: nil
        )
        let ruleOther = OZParsedContextRule(
            id: 20,
            contextType: .defaultRule,
            name: "RuleOther",
            signers: [signerA, signerB],
            signerIds: [0, 1],
            policies: [],
            policyIds: [],
            validUntil: nil
        )

        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: validContractAddress,
            targetContract: validContractAddress,
            targetFn: "noop"
        )
        let (_, manager) = try connectedKit()
        let ids = try await manager.resolveContextRuleIdsForEntry(
            entry: entry,
            signers: [signerA],
            contextRules: [ruleExact, ruleOther],
            latestLedger: nil
        )

        XCTAssertEqual([UInt32(10)], ids, "Exact-signer match must return rule id 10")
    }

    /// When no candidate rule's signer set contains all selected signers,
    /// the resolver must throw `SmartAccountValidationException.InvalidInput`.
    func test_resolveContextRuleIds_multipleCandidates_noMatch_throws() async throws {
        let signerA = try OZDelegatedSigner(address: validAccountAddress)
        let signerB = try OZDelegatedSigner(address: "GBGWONUYEPTSADFMLRQSPRAPTWMGX5PMQXXHGSBVRF2KLUNVZT57SLVW")
        let signerC = try OZDelegatedSigner(address: "GB33CUURS5XLLECMLSE2EMMDJBMZSVF27BW6PLS53OFTJMP46CZH3CVG")

        let ruleOne = OZParsedContextRule(
            id: 1,
            contextType: .defaultRule,
            name: "RuleOne",
            signers: [signerA],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: nil
        )
        let ruleTwo = OZParsedContextRule(
            id: 2,
            contextType: .defaultRule,
            name: "RuleTwo",
            signers: [signerB],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: nil
        )

        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: validContractAddress,
            targetContract: validContractAddress,
            targetFn: "noop"
        )
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.resolveContextRuleIdsForEntry(
                entry: entry,
                signers: [signerC],
                contextRules: [ruleOne, ruleTwo],
                latestLedger: nil
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch is SmartAccountValidationException.InvalidInput {
            // expected
        }
    }

    /// When multiple candidate rules all contain the selected signers,
    /// the resolver must throw `SmartAccountValidationException.InvalidInput` naming the
    /// ambiguous rule ids.
    func test_resolveContextRuleIds_multipleCandidates_multipleMatching_throws() async throws {
        let signerA = try OZDelegatedSigner(address: validAccountAddress)

        let ruleOne = OZParsedContextRule(
            id: 1,
            contextType: .defaultRule,
            name: "RuleOne",
            signers: [signerA],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: nil
        )
        let ruleTwo = OZParsedContextRule(
            id: 2,
            contextType: .defaultRule,
            name: "RuleTwo",
            signers: [signerA],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: nil
        )

        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: validContractAddress,
            targetContract: validContractAddress,
            targetFn: "noop"
        )
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.resolveContextRuleIdsForEntry(
                entry: entry,
                signers: [signerA],
                contextRules: [ruleOne, ruleTwo],
                latestLedger: nil
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput for ambiguous match")
        } catch let error as SmartAccountValidationException.InvalidInput {
            let expected = "Invalid input for contextRuleIds: Unable to resolve a unique context rule for "
                + "\(OZContextRuleType.callContract(contractAddress: validContractAddress)). "
                + "Pass the rule IDs through resolveContextRuleIds. Matched 2 rules: 1, 2."
            XCTAssertEqual(error.message, expected)
        }
    }

    // ========================================================================
    // Batch C — collectInvocationContextTypes (createContractV2 + SAC token)
    // ========================================================================

    /// `createContractV2HostFn` root invocation produces a
    /// `OZContextRuleType.createContract(wasmHash:)` with the WASM hash from
    /// the executable.
    func test_collectInvocationContextTypes_createContractV2_returnsCreateContract() async throws {
        let wasmHashBytes = Data(repeating: 0xAB, count: 32)
        let wasmHash = HashXDR(wasmHashBytes)
        let executable = ContractExecutableXDR.wasm(wasmHash)

        let preimage = ContractIDPreimageXDR.fromAddress(
            ContractIDPreimageFromAddressXDR(
                address: try SCAddressXDR(contractId: validContractAddress),
                salt: WrappedData32(Data(repeating: 0, count: 32))
            )
        )
        let createArgs = CreateContractV2ArgsXDR(
            contractIDPreimage: preimage,
            executable: executable,
            constructorArgs: []
        )
        let function = SorobanAuthorizedFunctionXDR.createContractV2HostFn(createArgs)
        let invocation = SorobanAuthorizedInvocationXDR(function: function, subInvocations: [])
        let credentials = SorobanAddressCredentialsXDR(
            address: try SCAddressXDR(contractId: validContractAddress),
            nonce: 0,
            signatureExpirationLedger: 0,
            signature: .void
        )
        let entry = SorobanAuthorizationEntryXDR(
            credentials: .address(credentials),
            rootInvocation: invocation
        )

        let (_, manager) = try connectedKit()
        let ids = try await manager.resolveContextRuleIdsForEntry(
            entry: entry,
            signers: [],
            contextRules: [
                OZParsedContextRule(
                    id: 99,
                    contextType: .createContract(wasmHash: wasmHashBytes),
                    name: "CreateRule",
                    signers: [],
                    signerIds: [],
                    policies: [],
                    policyIds: [],
                    validUntil: nil
                )
            ],
            latestLedger: nil
        )
        XCTAssertEqual([UInt32(99)], ids, "createContractV2 invocation must resolve to the CreateContract rule")
    }

    /// A `createContractHostFn` / `createContractV2HostFn` whose executable
    /// is `.token` (Stellar Asset Contract) must throw
    /// `SmartAccountValidationException.InvalidInput` when the rule-resolution pipeline
    /// tries to extract the WASM hash.
    func test_extractWasmHash_sacToken_throwsValidationException() async throws {
        let executable = ContractExecutableXDR.token
        let preimage = ContractIDPreimageXDR.fromAddress(
            ContractIDPreimageFromAddressXDR(
                address: try SCAddressXDR(contractId: validContractAddress),
                salt: WrappedData32(Data(repeating: 0, count: 32))
            )
        )
        let createArgs = CreateContractV2ArgsXDR(
            contractIDPreimage: preimage,
            executable: executable,
            constructorArgs: []
        )
        let function = SorobanAuthorizedFunctionXDR.createContractV2HostFn(createArgs)
        let invocation = SorobanAuthorizedInvocationXDR(function: function, subInvocations: [])
        let credentials = SorobanAddressCredentialsXDR(
            address: try SCAddressXDR(contractId: validContractAddress),
            nonce: 0,
            signatureExpirationLedger: 0,
            signature: .void
        )
        let entry = SorobanAuthorizationEntryXDR(
            credentials: .address(credentials),
            rootInvocation: invocation
        )

        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.resolveContextRuleIdsForEntry(
                entry: entry,
                signers: [],
                contextRules: [],
                latestLedger: nil
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput for SAC token executable")
        } catch is SmartAccountValidationException.InvalidInput {
            // expected
        }
    }

    /// A `createContractV2HostFn` whose executable is `.externalRef` resolves to the
    /// `CreateContractExternalRef` rule with the same owner and tag.
    func test_resolveContextRuleIds_externalRefExecutable_matchesTheExternalRefRule() async throws {
        let owner = try SCAddressXDR(contractId: validContractAddress)
        let executable = ContractExecutableXDR.externalRef(
            ContractExecutableExternalRefXDR(executableOwner: owner, tag: "my-tag")
        )
        let preimage = ContractIDPreimageXDR.fromAddress(
            ContractIDPreimageFromAddressXDR(
                address: try SCAddressXDR(contractId: validContractAddress),
                salt: WrappedData32(Data(repeating: 0, count: 32))
            )
        )
        let createArgs = CreateContractV2ArgsXDR(
            contractIDPreimage: preimage,
            executable: executable,
            constructorArgs: []
        )
        let function = SorobanAuthorizedFunctionXDR.createContractV2HostFn(createArgs)
        let invocation = SorobanAuthorizedInvocationXDR(function: function, subInvocations: [])
        let credentials = SorobanAddressCredentialsXDR(
            address: try SCAddressXDR(contractId: validContractAddress),
            nonce: 0,
            signatureExpirationLedger: 0,
            signature: .void
        )
        let entry = SorobanAuthorizationEntryXDR(
            credentials: .address(credentials),
            rootInvocation: invocation
        )

        let (_, manager) = try connectedKit()
        let ids = try await manager.resolveContextRuleIdsForEntry(
            entry: entry,
            signers: [],
            contextRules: [
                OZParsedContextRule(
                    id: 41,
                    contextType: .createContractExternalRef(owner: validContractAddress, tag: "other-tag"),
                    name: "OtherTag",
                    signers: [],
                    signerIds: [],
                    policies: [],
                    policyIds: [],
                    validUntil: nil
                ),
                OZParsedContextRule(
                    id: 42,
                    contextType: .createContractExternalRef(owner: validContractAddress, tag: "my-tag"),
                    name: "ExternalRefRule",
                    signers: [],
                    signerIds: [],
                    policies: [],
                    policyIds: [],
                    validUntil: nil
                )
            ],
            latestLedger: nil
        )
        XCTAssertEqual([UInt32(42)], ids, "an external reference create must resolve to the rule with its owner and tag")
    }

    // ========================================================================
    // Batch C — OZSmartAccountKit+Wiring protocol forwarding
    // ========================================================================

    /// Exercises the `OZContextRuleParser` protocol extension in
    /// `OZSmartAccountKit+Wiring.swift` by calling `parseContextRule(_:)`
    /// through the protocol interface directly on a real `OZContextRuleManager`.
    ///
    /// The wiring extension simply forwards the label-renamed call; this test
    /// verifies both forwarding lines are reachable and produce the same result
    /// as calling the underlying `parseContextRule(scVal:)` method directly.
    func test_wiringExtension_parseContextRule_forwardsCorrectly() throws {
        let (_, manager) = try disconnectedKit()
        let parser: OZContextRuleParser = manager

        // A minimal valid context-rule Map ScVal.
        let ruleMap: SCValXDR = .map([
            SCMapEntryXDR(key: .symbol("id"), val: .u32(7)),
            SCMapEntryXDR(key: .symbol("name"), val: .string("WiringTest")),
            SCMapEntryXDR(key: .symbol("context_type"), val: .vec([.symbol("Default")])),
            SCMapEntryXDR(key: .symbol("signers"), val: .vec([])),
            SCMapEntryXDR(key: .symbol("signer_ids"), val: .vec([])),
            SCMapEntryXDR(key: .symbol("policies"), val: .vec([])),
            SCMapEntryXDR(key: .symbol("policy_ids"), val: .vec([])),
            SCMapEntryXDR(key: .symbol("valid_until"), val: .void)
        ])

        let parsed = try parser.parseContextRule(ruleMap)
        XCTAssertEqual(7, parsed.id, "parseContextRule forwarding must preserve the id field")
        XCTAssertEqual("WiringTest", parsed.name, "parseContextRule forwarding must preserve the name field")
        XCTAssertEqual(.defaultRule, parsed.contextType)
    }

    /// Exercises the `getContextRule(contextRuleId:)` forwarding method in
    /// `OZSmartAccountKit+Wiring.swift` by calling it through the
    /// `OZContextRuleParser` protocol interface. The kit is connected and
    /// points at a non-routable RPC host, so the call fails at the network
    /// level after the wiring lines execute.
    func test_wiringExtension_getContextRule_forwardsToManager() async throws {
        let (_, manager) = try connectedKit()
        let parser: OZContextRuleParser = manager

        do {
            _ = try await parser.getContextRule(contextRuleId: 0)
            XCTFail("expected network error from non-routable RPC")
        } catch is SmartAccountWalletException {
            XCTFail("unexpected SmartAccountWalletException — kit is connected")
        } catch {
            // Any non-wallet error means the wiring forwarding lines executed
            // and the call reached the underlying network stack.
        }
    }

    // ========================================================================
    // getContextRulesCount — non-U32 result path
    // ========================================================================

    /// `getContextRulesCount` must throw `SmartAccountValidationException.InvalidInput`
    /// when simulation returns a non-U32 ScVal.
    func test_getContextRulesCount_nonU32Result_throwsValidationException() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let (kit, manager) = try connectedKitWithScriptedServer()
        let deployer = try await kit.getDeployer()
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 1)
        // Return a String instead of U32 — simulates a malformed contract response.
        script.enqueueSimulate(resultXdr: SCValXDR.string("not-a-u32").xdrEncoded ?? "")

        do {
            _ = try await manager.getContextRulesCount()
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch is SmartAccountValidationException.InvalidInput {
            // expected
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    // ========================================================================
    // getAllContextRules — zero-count shortcut path
    // ========================================================================

    // ========================================================================
    // resolveContextRuleIds: rule-subset tier and single candidate
    // ========================================================================

    /// Tier 2: when the rule's signer set is a strict subset of the selected
    /// signers and the rule has no policies, the resolver picks that rule.
    func test_resolveContextRuleIds_tier2_ruleSignersSubsetOfSelected_returnsRule() async throws {
        let signerA = try OZDelegatedSigner(address: validAccountAddress)
        let signerB = try OZDelegatedSigner(address: "GBGWONUYEPTSADFMLRQSPRAPTWMGX5PMQXXHGSBVRF2KLUNVZT57SLVW")
        let signerC = try OZDelegatedSigner(address: "GB33CUURS5XLLECMLSE2EMMDJBMZSVF27BW6PLS53OFTJMP46CZH3CVG")

        // rule1 has only A (strict subset of [A,B,C]) and no policies — Tier 2 candidate.
        let rule1 = OZParsedContextRule(
            id: 5,
            contextType: .defaultRule,
            name: "RuleA",
            signers: [signerA],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: nil
        )
        // rule2 has [B, C] but with a policy — excluded from Tier 2.
        let rule2 = OZParsedContextRule(
            id: 6,
            contextType: .defaultRule,
            name: "RuleBC",
            signers: [signerB, signerC],
            signerIds: [0, 1],
            policies: [validContractAddress],
            policyIds: [0],
            validUntil: nil
        )

        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: validContractAddress,
            targetContract: validContractAddress,
            targetFn: "noop"
        )
        let (_, manager) = try connectedKit()
        // Select [A, B, C]; no Tier 1 exact match (neither rule has exactly [A,B,C]).
        // Only rule1 satisfies Tier 2 (subset + no policies).
        let ids = try await manager.resolveContextRuleIdsForEntry(
            entry: entry,
            signers: [signerA, signerB, signerC],
            contextRules: [rule1, rule2],
            latestLedger: nil
        )
        XCTAssertEqual([UInt32(5)], ids, "Tier 2: rule with signer-subset and no policies must be selected")
    }

    /// A single candidate for the context is used whatever its signers; here the selected
    /// signers are a subset of the rule's signers.
    func test_resolveContextRuleIds_singleCandidate_selectedSubsetOfRuleSigners_returnsRule() async throws {
        let signerA = try OZDelegatedSigner(address: validAccountAddress)
        let signerB = try OZDelegatedSigner(address: "GBGWONUYEPTSADFMLRQSPRAPTWMGX5PMQXXHGSBVRF2KLUNVZT57SLVW")
        let signerC = try OZDelegatedSigner(address: "GB33CUURS5XLLECMLSE2EMMDJBMZSVF27BW6PLS53OFTJMP46CZH3CVG")

        let rule = OZParsedContextRule(
            id: 7,
            contextType: .defaultRule,
            name: "BigRule",
            signers: [signerA, signerB, signerC],
            signerIds: [0, 1, 2],
            policies: [],
            policyIds: [],
            validUntil: nil
        )

        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: validContractAddress,
            targetContract: validContractAddress,
            targetFn: "noop"
        )
        let (_, manager) = try connectedKit()
        // Select only A and B; the rule is the only candidate.
        let ids = try await manager.resolveContextRuleIdsForEntry(
            entry: entry,
            signers: [signerA, signerB],
            contextRules: [rule],
            latestLedger: nil
        )
        XCTAssertEqual([UInt32(7)], ids, "The only candidate for the context must be used")
    }

    /// When no context rule matches the required context type, the resolver
    /// must throw `SmartAccountValidationException.InvalidInput` advising the caller to
    /// add a Default rule.
    func test_resolveContextRuleIds_noCandidates_throwsValidationException() async throws {
        let signerA = try OZDelegatedSigner(address: validAccountAddress)
        let callContractRule = OZParsedContextRule(
            id: 1,
            contextType: .callContract(contractAddress: validContractAddress),
            name: "CallContractRule",
            signers: [signerA],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: nil
        )

        // Build an entry with a DIFFERENT target contract so no rule matches.
        let differentTarget = try Data(repeating: 0xCD, count: 32).encodeContractId()
        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: validContractAddress,
            targetContract: differentTarget,
            targetFn: "noop"
        )
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.resolveContextRuleIdsForEntry(
                entry: entry,
                signers: [signerA],
                contextRules: [callContractRule],
                latestLedger: nil
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput when no candidates match")
        } catch let error as SmartAccountValidationException.InvalidInput {
            let expected = "Invalid input for contextRuleIds: No context rule matches "
                + "\(OZContextRuleType.callContract(contractAddress: differentTarget)). "
                + "Add a rule for this context type or a Default rule."
            XCTAssertEqual(error.message, expected)
        }
    }

    // ========================================================================
    // collectInvocationContextTypes — createContractHostFn + G-address
    // ========================================================================

    /// `createContractHostFn` (non-V2) root invocation produces a
    /// `OZContextRuleType.createContract(wasmHash:)`.
    func test_collectInvocationContextTypes_createContractHostFn_returnsCreateContract() async throws {
        let wasmHashBytes = Data(repeating: 0xAA, count: 32)
        let wasmHash = HashXDR(wasmHashBytes)
        let executable = ContractExecutableXDR.wasm(wasmHash)

        let preimage = ContractIDPreimageXDR.fromAddress(
            ContractIDPreimageFromAddressXDR(
                address: try SCAddressXDR(contractId: validContractAddress),
                salt: WrappedData32(Data(repeating: 0, count: 32))
            )
        )
        let createArgs = CreateContractArgsXDR(
            contractIDPreimage: preimage,
            executable: executable
        )
        let function = SorobanAuthorizedFunctionXDR.createContractHostFn(createArgs)
        let invocation = SorobanAuthorizedInvocationXDR(function: function, subInvocations: [])
        let credentials = SorobanAddressCredentialsXDR(
            address: try SCAddressXDR(contractId: validContractAddress),
            nonce: 0,
            signatureExpirationLedger: 0,
            signature: .void
        )
        let entry = SorobanAuthorizationEntryXDR(
            credentials: .address(credentials),
            rootInvocation: invocation
        )

        let (_, manager) = try connectedKit()
        let ids = try await manager.resolveContextRuleIdsForEntry(
            entry: entry,
            signers: [],
            contextRules: [
                OZParsedContextRule(
                    id: 88,
                    contextType: .createContract(wasmHash: wasmHashBytes),
                    name: "CreateV1Rule",
                    signers: [],
                    signerIds: [],
                    policies: [],
                    policyIds: [],
                    validUntil: nil
                )
            ],
            latestLedger: nil
        )
        XCTAssertEqual([UInt32(88)], ids)
    }

    /// A `callContract` invocation targeting a G-address exercises the
    /// `addressString(from:)` `return accountId` branch (line 625).
    func test_collectInvocationContextTypes_callContractGAddress_producesCallContractRule() async throws {
        let invokeArgs = InvokeContractArgsXDR(
            contractAddress: try SCAddressXDR(accountId: validAccountAddress),
            functionName: "noop",
            args: []
        )
        let function = SorobanAuthorizedFunctionXDR.contractFn(invokeArgs)
        let invocation = SorobanAuthorizedInvocationXDR(function: function, subInvocations: [])
        let credentials = SorobanAddressCredentialsXDR(
            address: try SCAddressXDR(contractId: validContractAddress),
            nonce: 0,
            signatureExpirationLedger: 0,
            signature: .void
        )
        let entry = SorobanAuthorizationEntryXDR(
            credentials: .address(credentials),
            rootInvocation: invocation
        )

        let (_, manager) = try connectedKit()
        // G-addresses produce a `.callContract` context type — the rule that
        // matches is a Default rule (falls through all CallContract-specific rules).
        let ids = try await manager.resolveContextRuleIdsForEntry(
            entry: entry,
            signers: [],
            contextRules: [
                OZParsedContextRule(
                    id: 77,
                    contextType: .defaultRule,
                    name: "DefaultForGAddr",
                    signers: [],
                    signerIds: [],
                    policies: [],
                    policyIds: [],
                    validUntil: nil
                )
            ],
            latestLedger: nil
        )
        XCTAssertEqual([UInt32(77)], ids)
    }

    /// An invocation with sub-invocations exercises `collectSubInvocationContextTypes`.
    func test_collectInvocationContextTypes_withSubInvocations_collectsSubContextTypes() async throws {
        let mainInvokeArgs = InvokeContractArgsXDR(
            contractAddress: try SCAddressXDR(contractId: validContractAddress),
            functionName: "main_fn",
            args: []
        )
        let subInvokeArgs = InvokeContractArgsXDR(
            contractAddress: try SCAddressXDR(contractId: validContractAddress),
            functionName: "sub_fn",
            args: []
        )
        let subFunction = SorobanAuthorizedFunctionXDR.contractFn(subInvokeArgs)
        let subInvocation = SorobanAuthorizedInvocationXDR(function: subFunction, subInvocations: [])

        let mainFunction = SorobanAuthorizedFunctionXDR.contractFn(mainInvokeArgs)
        let rootInvocation = SorobanAuthorizedInvocationXDR(
            function: mainFunction,
            subInvocations: [subInvocation]
        )
        let credentials = SorobanAddressCredentialsXDR(
            address: try SCAddressXDR(contractId: validContractAddress),
            nonce: 0,
            signatureExpirationLedger: 0,
            signature: .void
        )
        let entry = SorobanAuthorizationEntryXDR(
            credentials: .address(credentials),
            rootInvocation: rootInvocation
        )

        let (_, manager) = try connectedKit()
        // Both root and sub invocation target the same contract — they both
        // produce `.callContract` context types. A single `defaultRule`
        // matches both.
        let ids = try await manager.resolveContextRuleIdsForEntry(
            entry: entry,
            signers: [],
            contextRules: [
                OZParsedContextRule(
                    id: 66,
                    contextType: .defaultRule,
                    name: "DefaultForSubInvoc",
                    signers: [],
                    signerIds: [],
                    policies: [],
                    policyIds: [],
                    validUntil: nil
                )
            ],
            latestLedger: nil
        )
        XCTAssertEqual([UInt32(66), UInt32(66)], ids, "Both root and sub invocation must resolve to the same default rule")
    }

    // ========================================================================
    // listContextRules — parseContextRule call path (line 395)
    // ========================================================================

    /// `listContextRules` must parse each raw ScVal returned by `getAllContextRules`
    /// through `parseContextRule`. This test scripts the server to return one
    /// rule and verifies the parsed result is returned.
    func test_listContextRules_oneRule_parsesAndReturns() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let (kit, manager) = try connectedKitWithScriptedServer()
        let deployer = try await kit.getDeployer()

        // Script: count = 1
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 1)
        script.enqueueSimulate(resultXdr: SCValXDR.u32(1).xdrEncoded ?? "")

        // Script: rule at id=0 — a minimal valid rule map.
        let ruleMap: SCValXDR = .map([
            SCMapEntryXDR(key: .symbol("id"), val: .u32(0)),
            SCMapEntryXDR(key: .symbol("name"), val: .string("ScriptedRule")),
            SCMapEntryXDR(key: .symbol("context_type"), val: .vec([.symbol("Default")])),
            SCMapEntryXDR(key: .symbol("signers"), val: .vec([])),
            SCMapEntryXDR(key: .symbol("signer_ids"), val: .vec([])),
            SCMapEntryXDR(key: .symbol("policies"), val: .vec([])),
            SCMapEntryXDR(key: .symbol("policy_ids"), val: .vec([])),
            SCMapEntryXDR(key: .symbol("valid_until"), val: .void)
        ])
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 2)
        script.enqueueSimulate(resultXdr: ruleMap.xdrEncoded ?? "")

        let rules = try await manager.listContextRules()
        XCTAssertEqual(1, rules.count, "listContextRules must return 1 parsed rule")
        XCTAssertEqual("ScriptedRule", rules.first?.name)
    }

    /// `getAllContextRules()` (the no-arg overload) must delegate to the
    /// per-call-maxScanId overload. With a count of zero the result must be
    /// an empty array.
    func test_getAllContextRules_noArgOverload_zeroCount_returnsEmpty() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let (kit, manager) = try connectedKitWithScriptedServer()
        let deployer = try await kit.getDeployer()
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 1)
        script.enqueueSimulate(resultXdr: SCValXDR.u32(0).xdrEncoded ?? "")

        let rules = try await manager.getAllContextRules()
        XCTAssertEqual(0, rules.count, "getAllContextRules() with zero count must return empty array")
    }

    // ========================================================================
    // getAllContextRules: a removed rule's gap is skipped
    // ========================================================================

    /// `getAllContextRules` skips an identifier whose rule read fails with contract error
    /// #3000, a removed rule's gap, and continues scanning. The script reports a count of 1,
    /// answers id=0 with #3000 and id=1 with a rule, so the scan collects the rule at id=1.
    func test_getAllContextRules_removedRuleGap_isSkippedAndScanContinues() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let (kit, manager) = try connectedKitWithScriptedServer()
        let deployer = try await kit.getDeployer()

        // count query: 1 stored rule.
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 1)
        script.enqueueSimulate(resultXdr: SCValXDR.u32(1).xdrEncoded ?? "")

        // getContextRule(id: 0): the contract reports a removed rule as #3000.
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 2)
        script.enqueueSimulateError("HostError: Error(Contract, #3000)")

        // getContextRule(id: 1) — the single surviving rule payload.
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 3)
        let ruleScVal = SCValXDR.u32(0x1234)
        script.enqueueSimulate(resultXdr: ruleScVal.xdrEncoded ?? "")

        let result = try await manager.getAllContextRules(maxScanId: 10)
        XCTAssertEqual(result.count, 1, "Gap at id=0 must be skipped and id=1 collected")
        if case .u32(let v) = result.first {
            XCTAssertEqual(v, 0x1234)
        } else {
            XCTFail("Expected u32 rule scVal, got: \(String(describing: result.first))")
        }
    }

    /// The stored rule count comes from the RPC simulation. A count of
    /// `UInt32.max` with a scan bound of 3 must visit ids 0 to 2 only and
    /// collect the rules found there.
    func test_getAllContextRules_hugeActiveCount_isBoundedByScanId() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let (kit, manager) = try connectedKitWithScriptedServer()
        let deployer = try await kit.getDeployer()

        // count query: the largest U32 the contract could report.
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 1)
        script.enqueueSimulate(resultXdr: SCValXDR.u32(UInt32.max).xdrEncoded ?? "")

        // getContextRule(id: 0): a rule payload.
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 2)
        script.enqueueSimulate(resultXdr: SCValXDR.u32(0xA0).xdrEncoded ?? "")

        // getContextRule(id: 1): a removed-rule gap.
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 3)
        script.enqueueSimulateError("HostError: Error(Contract, #3000)")

        // getContextRule(id: 2): a rule payload.
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 4)
        script.enqueueSimulate(resultXdr: SCValXDR.u32(0xA2).xdrEncoded ?? "")

        let result = try await manager.getAllContextRules(maxScanId: 3)

        XCTAssertEqual(result.count, 2, "Only ids 0 and 2 hold rules below the scan bound")
        guard result.count == 2,
              case .u32(let first) = result[0],
              case .u32(let second) = result[1] else {
            return XCTFail("Expected two u32 rule payloads, got: \(result)")
        }
        XCTAssertEqual(first, 0xA0)
        XCTAssertEqual(second, 0xA2)
    }

    func test_getAllContextRules_simulationFailureOtherThanAGap_isThrown() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        let (_, manager) = try connectedKitWithScriptedServer()
        script.enqueueSimulate(resultXdr: SCValXDR.u32(1).xdrEncoded ?? "")
        script.enqueueSimulateError("HostError: Error(Storage, MissingValue)")

        do {
            _ = try await manager.getAllContextRules(maxScanId: 10)
            XCTFail("expected SimulationFailed")
        } catch let error as SmartAccountTransactionException.SimulationFailed {
            XCTAssertTrue(error.message.contains("Error(Storage, MissingValue)"), error.message)
        }
    }

    // ========================================================================
    // resolveContextRuleIdsForEntry: no tier decides
    // ========================================================================

    /// No tier decides for a rule without policies whose signers include every
    /// selected signer and more: tier 3 matches only rules with policies.
    ///
    /// Setup: two Default candidates, selected [A, B].
    /// - ruleBig: signers [A, B, C], no policies. It is no exact match, signer C
    ///   is not selected, so the rule-subset tier does not match it, and tier 3
    ///   skips it for its missing policies.
    /// - ruleOther: signers [A] plus a policy, which keeps it out of the
    ///   rule-subset tier; it lacks signer B, so tier 3 does not match it.
    func test_resolveContextRuleIds_selectedSubsetOfRuleWithoutPolicies_throwsAndAsksForRuleIds() async throws {
        let signerA = try OZDelegatedSigner(address: validAccountAddress)
        let signerB = try OZDelegatedSigner(address: "GBGWONUYEPTSADFMLRQSPRAPTWMGX5PMQXXHGSBVRF2KLUNVZT57SLVW")
        let signerC = try OZDelegatedSigner(address: "GB33CUURS5XLLECMLSE2EMMDJBMZSVF27BW6PLS53OFTJMP46CZH3CVG")

        let ruleBig = OZParsedContextRule(
            id: 31,
            contextType: .defaultRule,
            name: "RuleBig",
            signers: [signerA, signerB, signerC],
            signerIds: [0, 1, 2],
            policies: [],
            policyIds: [],
            validUntil: nil
        )
        let ruleOther = OZParsedContextRule(
            id: 32,
            contextType: .defaultRule,
            name: "RuleOther",
            signers: [signerA],
            signerIds: [0],
            policies: [validContractAddress],
            policyIds: [0],
            validUntil: nil
        )

        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: validContractAddress,
            targetContract: validContractAddress,
            targetFn: "noop"
        )
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.resolveContextRuleIdsForEntry(
                entry: entry,
                signers: [signerA, signerB],
                contextRules: [ruleBig, ruleOther],
                latestLedger: nil
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            let expected = "Invalid input for contextRuleIds: Unable to resolve a unique context rule for "
                + "\(OZContextRuleType.callContract(contractAddress: validContractAddress)). "
                + "Pass the rule IDs through resolveContextRuleIds. Matched 2 rules: 31, 32."
            XCTAssertEqual(error.message, expected)
        }
    }

    // ========================================================================
    // OZContextRuleType: printed form
    // ========================================================================

    /// A Default context prints as `Default`.
    func test_contextRuleTypeDescription_defaultRule() {
        XCTAssertEqual("Default", "\(OZContextRuleType.defaultRule)")
    }

    /// A call context prints its contract address.
    func test_contextRuleTypeDescription_callContract() {
        XCTAssertEqual(
            "CallContract:\(validContractAddress)",
            "\(OZContextRuleType.callContract(contractAddress: validContractAddress))"
        )
    }

    /// A deployment context prints its WASM hash in lowercase hex.
    func test_contextRuleTypeDescription_createContract() {
        let wasmHash = Data((0..<32).map { UInt8($0) })
        XCTAssertEqual(
            "CreateContract:000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f",
            "\(OZContextRuleType.createContract(wasmHash: wasmHash))"
        )
    }

    /// An executable reference context prints its owner and tag.
    func test_contextRuleTypeDescription_createContractExternalRef() {
        XCTAssertEqual(
            "CreateContractExternalRef:\(validContractAddress):account-v1",
            "\(OZContextRuleType.createContractExternalRef(owner: validContractAddress, tag: "account-v1"))"
        )
    }

    // ========================================================================
    // resolveContextRuleIdsForEntry: specific rule preference over Default
    // ========================================================================

    /// Tier 1: when both a Default rule and a contract-specific rule match the
    /// selected signers exactly, resolution must pick the specific rule so its
    /// policies are checked.
    func test_resolveContextRuleIds_exactMatchOnDefaultAndSpecificRule_picksSpecificRule() async throws {
        let signerA = try OZDelegatedSigner(address: validAccountAddress)

        let defaultRule = OZParsedContextRule(
            id: 1,
            contextType: .defaultRule,
            name: "DefaultRule",
            signers: [signerA],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: nil
        )
        let specificRule = OZParsedContextRule(
            id: 2,
            contextType: .callContract(contractAddress: validContractAddress),
            name: "SpecificRule",
            signers: [signerA],
            signerIds: [0],
            policies: [validContractAddress],
            policyIds: [0],
            validUntil: nil
        )

        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: validContractAddress,
            targetContract: validContractAddress,
            targetFn: "noop"
        )
        let (_, manager) = try connectedKit()
        let ids = try await manager.resolveContextRuleIdsForEntry(
            entry: entry,
            signers: [signerA],
            contextRules: [defaultRule, specificRule],
            latestLedger: nil
        )
        XCTAssertEqual([UInt32(2)], ids)
    }

    /// Tier 2: when both a Default rule and a contract-specific rule have
    /// signer sets that are subsets of the selected signers and carry no
    /// policies, resolution must pick the specific rule.
    func test_resolveContextRuleIds_ruleSubsetOnDefaultAndSpecificRule_picksSpecificRule() async throws {
        let signerA = try OZDelegatedSigner(address: validAccountAddress)
        let signerB = try OZDelegatedSigner(address: "GBGWONUYEPTSADFMLRQSPRAPTWMGX5PMQXXHGSBVRF2KLUNVZT57SLVW")

        let defaultRule = OZParsedContextRule(
            id: 1,
            contextType: .defaultRule,
            name: "DefaultRule",
            signers: [signerA],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: nil
        )
        let specificRule = OZParsedContextRule(
            id: 2,
            contextType: .callContract(contractAddress: validContractAddress),
            name: "SpecificRule",
            signers: [signerB],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: nil
        )

        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: validContractAddress,
            targetContract: validContractAddress,
            targetFn: "noop"
        )
        let (_, manager) = try connectedKit()
        let ids = try await manager.resolveContextRuleIdsForEntry(
            entry: entry,
            signers: [signerA, signerB],
            contextRules: [defaultRule, specificRule],
            latestLedger: nil
        )
        XCTAssertEqual([UInt32(2)], ids)
    }

    /// Two contract-specific rules hold the selected signers and no tier decides:
    /// resolution throws and lists both rule IDs.
    func test_resolveContextRuleIds_twoSpecificRulesMatching_throwsListingBothIds() async throws {
        let signerA = try OZDelegatedSigner(address: validAccountAddress)
        let signerB = try OZDelegatedSigner(address: "GBGWONUYEPTSADFMLRQSPRAPTWMGX5PMQXXHGSBVRF2KLUNVZT57SLVW")
        let signerC = try OZDelegatedSigner(address: "GB33CUURS5XLLECMLSE2EMMDJBMZSVF27BW6PLS53OFTJMP46CZH3CVG")

        let specificRuleOne = OZParsedContextRule(
            id: 21,
            contextType: .callContract(contractAddress: validContractAddress),
            name: "SpecificRuleOne",
            signers: [signerA, signerB, signerC],
            signerIds: [0, 1, 2],
            policies: [validContractAddress],
            policyIds: [0],
            validUntil: nil
        )
        let specificRuleTwo = OZParsedContextRule(
            id: 22,
            contextType: .callContract(contractAddress: validContractAddress),
            name: "SpecificRuleTwo",
            signers: [signerA, signerB, signerC],
            signerIds: [0, 1, 2],
            policies: [validContractAddress],
            policyIds: [0],
            validUntil: nil
        )

        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: validContractAddress,
            targetContract: validContractAddress,
            targetFn: "noop"
        )
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.resolveContextRuleIdsForEntry(
                entry: entry,
                signers: [signerA, signerB],
                contextRules: [specificRuleOne, specificRuleTwo],
                latestLedger: nil
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            let expected = "Invalid input for contextRuleIds: Unable to resolve a unique context rule for "
                + "\(OZContextRuleType.callContract(contractAddress: validContractAddress)). "
                + "Pass the rule IDs through resolveContextRuleIds. Matched 2 rules: 21, 22."
            XCTAssertEqual(error.message, expected)
        }
    }

    /// Tier 1 has no match and tier 2 ties between two contract-specific rules:
    /// resolution throws and lists every candidate, the Default rule included.
    /// The Default rule would qualify for tier 3, which does not run after a tier 2 tie.
    func test_resolveContextRuleIds_ruleSubsetTie_throwsAndAsksForRuleIds() async throws {
        let signerA = try OZDelegatedSigner(address: validAccountAddress)
        let signerB = try OZDelegatedSigner(address: "GBGWONUYEPTSADFMLRQSPRAPTWMGX5PMQXXHGSBVRF2KLUNVZT57SLVW")
        let signerC = try OZDelegatedSigner(address: "GB33CUURS5XLLECMLSE2EMMDJBMZSVF27BW6PLS53OFTJMP46CZH3CVG")

        let ruleOne = OZParsedContextRule(
            id: 1,
            contextType: .callContract(contractAddress: validContractAddress),
            name: "RuleOne",
            signers: [signerA],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: nil
        )
        let ruleTwo = OZParsedContextRule(
            id: 2,
            contextType: .callContract(contractAddress: validContractAddress),
            name: "RuleTwo",
            signers: [signerB],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: nil
        )
        let defaultRule = OZParsedContextRule(
            id: 3,
            contextType: .defaultRule,
            name: "DefaultRule",
            signers: [signerA, signerB, signerC],
            signerIds: [0, 1, 2],
            policies: [validContractAddress],
            policyIds: [0],
            validUntil: nil
        )

        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: validContractAddress,
            targetContract: validContractAddress,
            targetFn: "noop"
        )
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.resolveContextRuleIdsForEntry(
                entry: entry,
                signers: [signerA, signerB],
                contextRules: [ruleOne, ruleTwo, defaultRule],
                latestLedger: nil
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            let expected = "Invalid input for contextRuleIds: Unable to resolve a unique context rule for "
                + "\(OZContextRuleType.callContract(contractAddress: validContractAddress)). "
                + "Pass the rule IDs through resolveContextRuleIds. Matched 3 rules: 1, 2, 3."
            XCTAssertEqual(error.message, expected)
        }
    }

    /// When the specific rules tie in tier 1, tier 2 can still pick a Default rule without policies.
    func test_resolveContextRuleIds_specificRulesTieOnExactMatch_ruleSubsetTierPicksDefaultWithoutPolicies() async throws {
        let signerA = try OZDelegatedSigner(address: validAccountAddress)

        let defaultRule = OZParsedContextRule(
            id: 1,
            contextType: .defaultRule,
            name: "DefaultRule",
            signers: [signerA],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: nil
        )
        let specificRuleOne = OZParsedContextRule(
            id: 2,
            contextType: .callContract(contractAddress: validContractAddress),
            name: "SpecificRuleOne",
            signers: [signerA],
            signerIds: [0],
            policies: [validContractAddress],
            policyIds: [0],
            validUntil: nil
        )
        let specificRuleTwo = OZParsedContextRule(
            id: 3,
            contextType: .callContract(contractAddress: validContractAddress),
            name: "SpecificRuleTwo",
            signers: [signerA],
            signerIds: [0],
            policies: [try generateContractAddress(seed: 7)],
            policyIds: [0],
            validUntil: nil
        )

        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: validContractAddress,
            targetContract: validContractAddress,
            targetFn: "noop"
        )
        let (_, manager) = try connectedKit()
        let ids = try await manager.resolveContextRuleIdsForEntry(
            entry: entry,
            signers: [signerA],
            contextRules: [defaultRule, specificRuleOne, specificRuleTwo],
            latestLedger: nil
        )
        XCTAssertEqual([UInt32(1)], ids, "After the exact-match tie the rule-subset tier must pick the only rule without policies")
    }

    /// When the specific rules tie in tier 1, a specific rule that alone matches tier 2 is picked.
    func test_resolveContextRuleIds_specificRulesTieAndOneSpecificRuleMatchesLaterTier_picksThatRule() async throws {
        let signerA = try OZDelegatedSigner(address: validAccountAddress)
        let signerB = try OZDelegatedSigner(address: "GBGWONUYEPTSADFMLRQSPRAPTWMGX5PMQXXHGSBVRF2KLUNVZT57SLVW")

        let defaultRule = OZParsedContextRule(
            id: 1,
            contextType: .defaultRule,
            name: "DefaultRule",
            signers: [signerA, signerB],
            signerIds: [0, 1],
            policies: [],
            policyIds: [],
            validUntil: nil
        )
        let specificRuleOne = OZParsedContextRule(
            id: 2,
            contextType: .callContract(contractAddress: validContractAddress),
            name: "SpecificRuleOne",
            signers: [signerA, signerB],
            signerIds: [0, 1],
            policies: [validContractAddress],
            policyIds: [0],
            validUntil: nil
        )
        let specificRuleTwo = OZParsedContextRule(
            id: 3,
            contextType: .callContract(contractAddress: validContractAddress),
            name: "SpecificRuleTwo",
            signers: [signerA, signerB],
            signerIds: [0, 1],
            policies: [try generateContractAddress(seed: 7)],
            policyIds: [0],
            validUntil: nil
        )
        let specificRuleThree = OZParsedContextRule(
            id: 4,
            contextType: .callContract(contractAddress: validContractAddress),
            name: "SpecificRuleThree",
            signers: [signerA],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: nil
        )

        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: validContractAddress,
            targetContract: validContractAddress,
            targetFn: "noop"
        )
        let (_, manager) = try connectedKit()
        let ids = try await manager.resolveContextRuleIdsForEntry(
            entry: entry,
            signers: [signerA, signerB],
            contextRules: [defaultRule, specificRuleOne, specificRuleTwo, specificRuleThree],
            latestLedger: nil
        )
        XCTAssertEqual([UInt32(4)], ids)
    }

    /// A Default rule that alone matches tier 1 is picked before a specific rule that matches only tier 2.
    func test_resolveContextRuleIds_defaultMatchesEarlierTierThanSpecificRule_picksDefault() async throws {
        let signerA = try OZDelegatedSigner(address: validAccountAddress)
        let signerB = try OZDelegatedSigner(address: "GBGWONUYEPTSADFMLRQSPRAPTWMGX5PMQXXHGSBVRF2KLUNVZT57SLVW")

        let defaultRule = OZParsedContextRule(
            id: 1,
            contextType: .defaultRule,
            name: "DefaultRule",
            signers: [signerA, signerB],
            signerIds: [0, 1],
            policies: [],
            policyIds: [],
            validUntil: nil
        )
        let specificRule = OZParsedContextRule(
            id: 2,
            contextType: .callContract(contractAddress: validContractAddress),
            name: "SpecificRule",
            signers: [signerA],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: nil
        )

        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: validContractAddress,
            targetContract: validContractAddress,
            targetFn: "noop"
        )
        let (_, manager) = try connectedKit()
        let ids = try await manager.resolveContextRuleIdsForEntry(
            entry: entry,
            signers: [signerA, signerB],
            contextRules: [defaultRule, specificRule],
            latestLedger: nil
        )
        XCTAssertEqual([UInt32(1)], ids)
    }

    // ========================================================================
    // resolveContextRuleIdsForEntry: tier 3
    // ========================================================================

    /// Tier 3 picks the only rule with policies whose signers include every selected signer, for a selection of one signer and for a selection of two.
    func test_resolveContextRuleIds_selectedSignersSubsetOfPolicyRule_picksThatRule() async throws {
        let signerA = try OZDelegatedSigner(address: validAccountAddress)
        let signerB = try OZDelegatedSigner(address: "GBGWONUYEPTSADFMLRQSPRAPTWMGX5PMQXXHGSBVRF2KLUNVZT57SLVW")
        let signerC = try OZDelegatedSigner(address: "GB33CUURS5XLLECMLSE2EMMDJBMZSVF27BW6PLS53OFTJMP46CZH3CVG")
        let signerD = try OZDelegatedSigner(address: try Data(repeating: 0x0D, count: 32).encodeEd25519PublicKey())

        let defaultRule = OZParsedContextRule(
            id: 0,
            contextType: .defaultRule,
            name: "DefaultRule",
            signers: [signerD],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: nil
        )
        let policyRule = OZParsedContextRule(
            id: 1,
            contextType: .callContract(contractAddress: validContractAddress),
            name: "PolicyRule",
            signers: [signerA, signerB, signerC],
            signerIds: [0, 1, 2],
            policies: [validContractAddress],
            policyIds: [0],
            validUntil: nil
        )

        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: validContractAddress,
            targetContract: validContractAddress,
            targetFn: "noop"
        )
        let (_, manager) = try connectedKit()
        let twoSignerIds = try await manager.resolveContextRuleIdsForEntry(
            entry: entry,
            signers: [signerB, signerC],
            contextRules: [defaultRule, policyRule],
            latestLedger: nil
        )
        XCTAssertEqual([UInt32(1)], twoSignerIds)

        let oneSignerIds = try await manager.resolveContextRuleIdsForEntry(
            entry: entry,
            signers: [signerB],
            contextRules: [defaultRule, policyRule],
            latestLedger: nil
        )
        XCTAssertEqual([UInt32(1)], oneSignerIds)
    }

    /// Tier 3 does not run without selected signers: resolution throws and lists every candidate.
    func test_resolveContextRuleIds_noSelectedSigners_skipsTier3AndThrows() async throws {
        let signerA = try OZDelegatedSigner(address: validAccountAddress)
        let signerB = try OZDelegatedSigner(address: "GBGWONUYEPTSADFMLRQSPRAPTWMGX5PMQXXHGSBVRF2KLUNVZT57SLVW")
        let signerC = try OZDelegatedSigner(address: "GB33CUURS5XLLECMLSE2EMMDJBMZSVF27BW6PLS53OFTJMP46CZH3CVG")
        let signerD = try OZDelegatedSigner(address: try Data(repeating: 0x0D, count: 32).encodeEd25519PublicKey())

        let defaultRule = OZParsedContextRule(
            id: 0,
            contextType: .defaultRule,
            name: "DefaultRule",
            signers: [signerD],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: nil
        )
        let policyRule = OZParsedContextRule(
            id: 1,
            contextType: .callContract(contractAddress: validContractAddress),
            name: "PolicyRule",
            signers: [signerA, signerB, signerC],
            signerIds: [0, 1, 2],
            policies: [validContractAddress],
            policyIds: [0],
            validUntil: nil
        )

        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: validContractAddress,
            targetContract: validContractAddress,
            targetFn: "noop"
        )
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.resolveContextRuleIdsForEntry(
                entry: entry,
                signers: [],
                contextRules: [defaultRule, policyRule],
                latestLedger: nil
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            let expected = "Invalid input for contextRuleIds: Unable to resolve a unique context rule for "
                + "\(OZContextRuleType.callContract(contractAddress: validContractAddress)). "
                + "Pass the rule IDs through resolveContextRuleIds. Matched 2 rules: 0, 1."
            XCTAssertEqual(error.message, expected)
        }
    }

    /// Each context of a nested entry resolves on its own: the root call by tier 2, the sub-invocation by tier 3, which picks the Default rule as its only match.
    func test_resolveContextRuleIds_nestedEntry_resolvesEachContextInItsOwnTier() async throws {
        let signerA = try OZDelegatedSigner(address: validAccountAddress)
        let signerB = try OZDelegatedSigner(address: "GBGWONUYEPTSADFMLRQSPRAPTWMGX5PMQXXHGSBVRF2KLUNVZT57SLVW")
        let signerC = try OZDelegatedSigner(address: "GB33CUURS5XLLECMLSE2EMMDJBMZSVF27BW6PLS53OFTJMP46CZH3CVG")
        let contractY = try generateContractAddress(seed: 9)
        let contractZ = try generateContractAddress(seed: 10)

        let mainInvokeArgs = InvokeContractArgsXDR(
            contractAddress: try SCAddressXDR(contractId: contractY),
            functionName: "main_fn",
            args: []
        )
        let subInvokeArgs = InvokeContractArgsXDR(
            contractAddress: try SCAddressXDR(contractId: validContractAddress),
            functionName: "sub_fn",
            args: []
        )
        let subInvocation = SorobanAuthorizedInvocationXDR(
            function: .contractFn(subInvokeArgs),
            subInvocations: []
        )
        let rootInvocation = SorobanAuthorizedInvocationXDR(
            function: .contractFn(mainInvokeArgs),
            subInvocations: [subInvocation]
        )
        let credentials = SorobanAddressCredentialsXDR(
            address: try SCAddressXDR(contractId: validContractAddress),
            nonce: 0,
            signatureExpirationLedger: 0,
            signature: .void
        )
        let entry = SorobanAuthorizationEntryXDR(
            credentials: .address(credentials),
            rootInvocation: rootInvocation
        )

        let defaultRule = OZParsedContextRule(
            id: 0,
            contextType: .defaultRule,
            name: "DefaultRule",
            signers: [signerA, signerB, signerC],
            signerIds: [0, 1, 2],
            policies: [validContractAddress],
            policyIds: [0],
            validUntil: nil
        )
        let subPolicyRule = OZParsedContextRule(
            id: 1,
            contextType: .callContract(contractAddress: validContractAddress),
            name: "SubPolicyRule",
            signers: [signerA],
            signerIds: [0],
            policies: [validContractAddress],
            policyIds: [0],
            validUntil: nil
        )
        let rootRule = OZParsedContextRule(
            id: 2,
            contextType: .callContract(contractAddress: contractY),
            name: "RootRule",
            signers: [signerB],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: nil
        )
        let unrelatedRule = OZParsedContextRule(
            id: 3,
            contextType: .callContract(contractAddress: contractZ),
            name: "UnrelatedRule",
            signers: [signerA, signerB],
            signerIds: [0, 1],
            policies: [validContractAddress],
            policyIds: [0],
            validUntil: nil
        )

        let (_, manager) = try connectedKit()
        let ids = try await manager.resolveContextRuleIdsForEntry(
            entry: entry,
            signers: [signerA, signerB],
            contextRules: [defaultRule, subPolicyRule, rootRule, unrelatedRule],
            latestLedger: nil
        )
        XCTAssertEqual([UInt32(2), UInt32(0)], ids)
    }

    /// Tier 3 sees only the rules the expiry filter keeps: a rule whose validUntil lies before the latest ledger is no candidate, a rule valid until the latest ledger is, and without a latest ledger no rule is dropped.
    func test_resolveContextRuleIds_tier3_seesOnlyRulesTheExpiryFilterKeeps() async throws {
        let signerA = try OZDelegatedSigner(address: validAccountAddress)
        let signerB = try OZDelegatedSigner(address: "GBGWONUYEPTSADFMLRQSPRAPTWMGX5PMQXXHGSBVRF2KLUNVZT57SLVW")
        let signerC = try OZDelegatedSigner(address: "GB33CUURS5XLLECMLSE2EMMDJBMZSVF27BW6PLS53OFTJMP46CZH3CVG")
        let signerD = try OZDelegatedSigner(address: try Data(repeating: 0x0D, count: 32).encodeEd25519PublicKey())
        let policyQ = try generateContractAddress(seed: 7)

        let expiringRule = OZParsedContextRule(
            id: 1,
            contextType: .callContract(contractAddress: validContractAddress),
            name: "ExpiringRule",
            signers: [signerA, signerB, signerC],
            signerIds: [0, 1, 2],
            policies: [validContractAddress],
            policyIds: [0],
            validUntil: 100
        )
        let permanentRule = OZParsedContextRule(
            id: 2,
            contextType: .callContract(contractAddress: validContractAddress),
            name: "PermanentRule",
            signers: [signerA, signerB, signerC],
            signerIds: [0, 1, 2],
            policies: [policyQ],
            policyIds: [0],
            validUntil: nil
        )
        let unrelatedSignerRule = OZParsedContextRule(
            id: 3,
            contextType: .callContract(contractAddress: validContractAddress),
            name: "UnrelatedSignerRule",
            signers: [signerD],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: nil
        )
        let rules = [expiringRule, permanentRule, unrelatedSignerRule]

        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: validContractAddress,
            targetContract: validContractAddress,
            targetFn: "noop"
        )
        let (_, manager) = try connectedKit()
        let idsAfterExpiry = try await manager.resolveContextRuleIdsForEntry(
            entry: entry,
            signers: [signerA, signerB],
            contextRules: rules,
            latestLedger: 101
        )
        XCTAssertEqual([UInt32(2)], idsAfterExpiry)

        for latestLedger: UInt32? in [100, nil] {
            do {
                _ = try await manager.resolveContextRuleIdsForEntry(
                    entry: entry,
                    signers: [signerA, signerB],
                    contextRules: rules,
                    latestLedger: latestLedger
                )
                XCTFail("expected SmartAccountValidationException.InvalidInput")
            } catch let error as SmartAccountValidationException.InvalidInput {
                let expected = "Invalid input for contextRuleIds: Unable to resolve a unique context rule for "
                    + "\(OZContextRuleType.callContract(contractAddress: validContractAddress)). "
                    + "Pass the rule IDs through resolveContextRuleIds. Matched 3 rules: 1, 2, 3."
                XCTAssertEqual(error.message, expected)
            }
        }
    }

    /// A Default and a specific rule that both match tier 3 throw: tier 3 does not prefer the specific rule.
    func test_resolveContextRuleIds_defaultAndSpecificRuleMatchTier3_throwsListingBothIds() async throws {
        let signerA = try OZDelegatedSigner(address: validAccountAddress)
        let signerB = try OZDelegatedSigner(address: "GBGWONUYEPTSADFMLRQSPRAPTWMGX5PMQXXHGSBVRF2KLUNVZT57SLVW")
        let signerC = try OZDelegatedSigner(address: "GB33CUURS5XLLECMLSE2EMMDJBMZSVF27BW6PLS53OFTJMP46CZH3CVG")

        let defaultRule = OZParsedContextRule(
            id: 11,
            contextType: .defaultRule,
            name: "DefaultRule",
            signers: [signerA, signerB, signerC],
            signerIds: [0, 1, 2],
            policies: [validContractAddress],
            policyIds: [0],
            validUntil: nil
        )
        let specificRule = OZParsedContextRule(
            id: 12,
            contextType: .callContract(contractAddress: validContractAddress),
            name: "SpecificRule",
            signers: [signerA, signerB, signerC],
            signerIds: [0, 1, 2],
            policies: [validContractAddress],
            policyIds: [0],
            validUntil: nil
        )

        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: validContractAddress,
            targetContract: validContractAddress,
            targetFn: "noop"
        )
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.resolveContextRuleIdsForEntry(
                entry: entry,
                signers: [signerA, signerB],
                contextRules: [defaultRule, specificRule],
                latestLedger: nil
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            let expected = "Invalid input for contextRuleIds: Unable to resolve a unique context rule for "
                + "\(OZContextRuleType.callContract(contractAddress: validContractAddress)). "
                + "Pass the rule IDs through resolveContextRuleIds. Matched 2 rules: 11, 12."
            XCTAssertEqual(error.message, expected)
        }
    }

    // ========================================================================
    // resolveContextRuleIdsForEntry: expired rules
    // ========================================================================

    /// A rule whose `validUntil` equals the latest ledger is still valid.
    func test_resolveContextRuleIds_validUntilEqualToLatestLedger_keepsTheRule() async throws {
        let signerA = try OZDelegatedSigner(address: validAccountAddress)
        let specificRule = OZParsedContextRule(
            id: 1,
            contextType: .callContract(contractAddress: validContractAddress),
            name: "SpecificRule",
            signers: [signerA],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: 100
        )
        let defaultRule = OZParsedContextRule(
            id: 2,
            contextType: .defaultRule,
            name: "DefaultRule",
            signers: [signerA],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: nil
        )

        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: validContractAddress,
            targetContract: validContractAddress,
            targetFn: "noop"
        )
        let (_, manager) = try connectedKit()
        let ids = try await manager.resolveContextRuleIdsForEntry(
            entry: entry,
            signers: [signerA],
            contextRules: [specificRule, defaultRule],
            latestLedger: 100
        )
        XCTAssertEqual([UInt32(1)], ids, "A rule whose validUntil equals the latest ledger is still valid")
    }

    /// A rule whose `validUntil` lies before the latest ledger is dropped before the choice.
    func test_resolveContextRuleIds_validUntilBelowLatestLedger_dropsTheRuleBeforeTheChoice() async throws {
        let signerA = try OZDelegatedSigner(address: validAccountAddress)
        let specificRule = OZParsedContextRule(
            id: 1,
            contextType: .callContract(contractAddress: validContractAddress),
            name: "SpecificRule",
            signers: [signerA],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: 100
        )
        let defaultRule = OZParsedContextRule(
            id: 2,
            contextType: .defaultRule,
            name: "DefaultRule",
            signers: [signerA],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: nil
        )

        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: validContractAddress,
            targetContract: validContractAddress,
            targetFn: "noop"
        )
        let (_, manager) = try connectedKit()
        let ids = try await manager.resolveContextRuleIdsForEntry(
            entry: entry,
            signers: [signerA],
            contextRules: [specificRule, defaultRule],
            latestLedger: 101
        )
        XCTAssertEqual([UInt32(2)], ids, "An expired rule must not be chosen")
    }

    /// Without a latest ledger no rule is dropped.
    func test_resolveContextRuleIds_withoutLatestLedger_keepsExpiredRules() async throws {
        let signerA = try OZDelegatedSigner(address: validAccountAddress)
        let specificRule = OZParsedContextRule(
            id: 1,
            contextType: .callContract(contractAddress: validContractAddress),
            name: "SpecificRule",
            signers: [signerA],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: 1
        )
        let defaultRule = OZParsedContextRule(
            id: 2,
            contextType: .defaultRule,
            name: "DefaultRule",
            signers: [signerA],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: nil
        )

        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: validContractAddress,
            targetContract: validContractAddress,
            targetFn: "noop"
        )
        let (_, manager) = try connectedKit()
        let ids = try await manager.resolveContextRuleIdsForEntry(
            entry: entry,
            signers: [signerA],
            contextRules: [specificRule, defaultRule],
            latestLedger: nil
        )
        XCTAssertEqual([UInt32(1)], ids, "Without a latest ledger no rule is dropped")
    }

    /// When every rule for a context has expired, the error names the expired rule IDs.
    func test_resolveContextRuleIds_onlyExpiredRuleForContext_throwsNoMatchingRule() async throws {
        let signerA = try OZDelegatedSigner(address: validAccountAddress)
        let expiredRule = OZParsedContextRule(
            id: 1,
            contextType: .defaultRule,
            name: "DefaultRule",
            signers: [signerA],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: 99
        )

        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: validContractAddress,
            targetContract: validContractAddress,
            targetFn: "noop"
        )
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.resolveContextRuleIdsForEntry(
                entry: entry,
                signers: [signerA],
                contextRules: [expiredRule],
                latestLedger: 100
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            let expected = "Invalid input for contextRuleIds: No context rule matches "
                + "\(OZContextRuleType.callContract(contractAddress: validContractAddress)). "
                + "Add a rule for this context type or a Default rule. "
                + "Automatic resolution left out the rules that expired before ledger 100: 1."
            XCTAssertEqual(error.message, expected)
        }
    }

    /// An expired rule for another context is not named in the error.
    func test_resolveContextRuleIds_expiredRuleForAnotherContext_isNotNamed() async throws {
        let signerA = try OZDelegatedSigner(address: validAccountAddress)
        let otherContract = try Data(repeating: 0xCD, count: 32).encodeContractId()
        let expiredRule = OZParsedContextRule(
            id: 1,
            contextType: .callContract(contractAddress: otherContract),
            name: "OtherContractRule",
            signers: [signerA],
            signerIds: [0],
            policies: [],
            policyIds: [],
            validUntil: 99
        )

        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: validContractAddress,
            targetContract: validContractAddress,
            targetFn: "noop"
        )
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.resolveContextRuleIdsForEntry(
                entry: entry,
                signers: [signerA],
                contextRules: [expiredRule],
                latestLedger: 100
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            let expected = "Invalid input for contextRuleIds: No context rule matches "
                + "\(OZContextRuleType.callContract(contractAddress: validContractAddress)). "
                + "Add a rule for this context type or a Default rule."
            XCTAssertEqual(error.message, expected)
        }
    }

    // ========================================================================
    // collectInvocationContextTypes — contractFn unsupported address (lines 535-539, 586-589)
    // ========================================================================

    /// A `contractFn` invocation whose contract address is an unsupported
    /// `SCAddressXDR` variant (a liquidity-pool id, neither account nor
    /// contract) must surface a ``SmartAccountValidationException/InvalidInput``
    /// from the `addressString(from:)` helper, wrapped by the contractFn arm of
    /// `collectInvocationContextTypes`.
    func test_collectInvocationContextTypes_contractFnUnsupportedAddress_throwsValidation() async throws {
        let invokeArgs = InvokeContractArgsXDR(
            contractAddress: .liquidityPoolId(WrappedData32(Data(repeating: 0x09, count: 32))),
            functionName: "noop",
            args: []
        )
        let function = SorobanAuthorizedFunctionXDR.contractFn(invokeArgs)
        let invocation = SorobanAuthorizedInvocationXDR(function: function, subInvocations: [])
        let credentials = SorobanAddressCredentialsXDR(
            address: try SCAddressXDR(contractId: validContractAddress),
            nonce: 0,
            signatureExpirationLedger: 0,
            signature: .void
        )
        let entry = SorobanAuthorizationEntryXDR(
            credentials: .address(credentials),
            rootInvocation: invocation
        )

        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.resolveContextRuleIdsForEntry(
                entry: entry,
                signers: [],
                contextRules: [],
                latestLedger: nil
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput for unsupported contractFn address")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(
                error.message.contains("contractAddress") || error.message.contains("Unsupported"),
                "expected the address-parse failure reason, got: \(error.message)"
            )
        }
    }
}
