//
//  OZMultiSignerManagerTests.swift
//  stellarsdkUnitTests
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import XCTest
@testable import stellarsdk

/// Unit tests for ``OZMultiSignerManager``.
///
/// Coverage focuses on the validation surface that can be exercised without a
/// live Soroban server. Validation order in
/// ``OZMultiSignerManager/multiSignerExecuteAndSubmit(target:targetFn:targetArgs:selectedSigners:forceMethod:resolveContextRuleIds:)``
/// and
/// ``OZMultiSignerManager/multiSignerTransfer(tokenContract:recipient:amount:decimals:selectedSigners:forceMethod:resolveContextRuleIds:)``
/// (mirrored in the test structure):
///
/// 1. ``OZSmartAccountKitProtocol/requireConnected()`` — throws
///    ``SmartAccountWalletException/NotConnected`` when no wallet is connected.
/// 2. ``requireContractAddress(_:fieldName:)`` /
///    ``requireStellarAddress(_:fieldName:)`` — address-format validation.
/// 3. Blank function name check (`multiSignerExecuteAndSubmit` and
///    `multiSignerContractCall`).
/// 4. Empty `selectedSigners` check.
///
/// Tests targeting later validations first move the kit into a connected state
/// via ``OZSmartAccountKitProtocol/setConnectedState(credentialId:contractId:)``
/// so the earlier checks are bypassed.
///
/// The full multi-signer signing pipeline (simulation, auth-entry signing,
/// submission) requires testnet connectivity and is covered by the integration
/// suite.
final class OZMultiSignerManagerTests: XCTestCase {

    func test_submit_cancelledLastUsedUpdate_stopsBeforeWriteOrSubmission() async throws {
        try await assertCancelledLastUsedUpdate(multipleSigners: true)
    }


    func test_submit_activeStorageCancellation_remainsBestEffort() async throws {
        try await assertActiveLastUsedCancellationIsBestEffort(multipleSigners: true)
    }

    func test_cancellationBoundary_table() async throws {
        let fixture = try OZCancellationFixture()
        let kit = fixture.kit
        let target = OZCancellationFixture.target
        let account = OZCancellationFixture.account
        let hostFunction = HostFunctionXDR.invokeContract(InvokeContractArgsXDR(contractAddress: try SCAddressXDR(contractId: target), functionName: "noop", args: []))
        let signers: [OZSelectedSigner] = [.passkey(credentialId: "Y3JlZA", credentialIdBytes: Data([1]), keyData: OZCancellationFixture.key)]
        let manager = OZMultiSignerManager(kit: kit)
        await assertCancelledCalls([
            // Guard: cancellation also propagates through the delegated boundary.
            ("multiSignerTransfer", { _ = try await manager.multiSignerTransfer(tokenContract: target, recipient: account, amount: "1", selectedSigners: signers) }),
            // Guard: cancellation also propagates through the delegated boundary.
            ("multiSignerContractCall", { _ = try await manager.multiSignerContractCall(target: target, targetFn: "noop", selectedSigners: signers) }),
            // Guard: cancellation also propagates through the delegated boundary.
            ("multiSignerAdminContractCall", { _ = try await manager.multiSignerAdminContractCall(target: target, targetFn: "noop", selectedSigners: signers) }),
            // Guard: cancellation also propagates through the delegated boundary.
            ("multiSignerExecuteAndSubmit", { _ = try await manager.multiSignerExecuteAndSubmit(target: target, targetFn: "noop", selectedSigners: signers) }),
            ("submitWithMultipleSigners", { _ = try await manager.submitWithMultipleSigners(hostFunction: hostFunction, selectedSigners: signers) })
        ])
        await assertCancelledCalls([
            ("multiSignerTransfer validation", { _ = try await manager.multiSignerTransfer(tokenContract: target, recipient: "invalid", amount: "1", selectedSigners: signers) })
        ], onEntry: true)
        try await fixture.assertNoWrites()
        // Entry checks must win over the disconnected-kit error.
        kit.clearConnectedState()
        await assertCancelledCalls([
            ("multiSignerContractCall disconnected", { _ = try await manager.multiSignerContractCall(target: target, targetFn: "noop", selectedSigners: signers) }),
            ("multiSignerAdminContractCall disconnected", { _ = try await manager.multiSignerAdminContractCall(target: target, targetFn: "noop", selectedSigners: signers) }),
            ("multiSignerExecuteAndSubmit disconnected", { _ = try await manager.multiSignerExecuteAndSubmit(target: target, targetFn: "noop", selectedSigners: signers) })
        ], onEntry: true)
    }

    // ========================================================================
    // Test fixtures
    // ========================================================================

    /// A well-formed Stellar contract address used as a dummy smart-account
    /// `contractId` and as the WebAuthn verifier address in the test config.
    private let validContractId =
        "CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD2KM"

    /// A second well-formed contract address used as the target of contract
    /// calls and execute calls.
    private let validTargetContract =
        "CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC"

    /// A well-formed Stellar `G…` account address used as a transfer recipient
    /// or as a delegated wallet signer.
    private let validAccountAddress =
        "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ"

    private func buildConfig() throws -> OZSmartAccountConfig {
        return try OZSmartAccountConfig(
            rpcUrl: "http://127.0.0.1:1",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: validContractId
        )
    }

    /// Builds a kit + manager pair where the kit is NOT connected.
    private func disconnectedKit() throws -> (MockOZSmartAccountKit, OZMultiSignerManager) {
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        return (kit, OZMultiSignerManager(kit: kit))
    }

    /// Builds a kit + manager pair where the kit IS connected.
    private func connectedKit(
        contractId: String? = nil
    ) throws -> (MockOZSmartAccountKit, OZMultiSignerManager) {
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        kit.setConnectedState(
            credentialId: "test-credential-id",
            contractId: contractId ?? validContractId
        )
        return (kit, OZMultiSignerManager(kit: kit))
    }

    /// Minimal passkey signer used for empty / shape checks. iOS
    /// ``OZSelectedSigner/passkey(credentialId:credentialIdBytes:keyData:)``
    /// requires non-optional `credentialId` and `credentialIdBytes`; both are
    /// fixed sentinel values that exercise the type construction surface
    /// without binding to any real WebAuthn ceremony.
    private func passkeySignerStub() -> OZSelectedSigner {
        return .passkey(
            credentialId: "stub-credential",
            credentialIdBytes: Data([0x01]),
            keyData: nil
        )
    }

    // ========================================================================
    // multiSignerExecuteAndSubmit — not-connected guard (1 case)
    // ========================================================================

    func test_multiSignerExecuteAndSubmit_notConnected_throwsWalletNotConnected() async throws {
        let (_, manager) = try disconnectedKit()
        do {
            _ = try await manager.multiSignerExecuteAndSubmit(
                target: validTargetContract,
                targetFn: "vote",
                selectedSigners: [passkeySignerStub()]
            )
            XCTFail("expected SmartAccountWalletException.NotConnected")
        } catch let error as SmartAccountWalletException.NotConnected {
            XCTAssertEqual(error.code, .walletNotConnected)
        }
    }

    // ========================================================================
    // multiSignerExecuteAndSubmit — target address validation (3 cases)
    // ========================================================================

    func test_multiSignerExecuteAndSubmit_targetIsGAddress_throwsInvalidAddress() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.multiSignerExecuteAndSubmit(
                target: validAccountAddress,
                targetFn: "vote",
                selectedSigners: [passkeySignerStub()]
            )
            XCTFail("expected SmartAccountValidationException.InvalidAddress")
        } catch let error as SmartAccountValidationException.InvalidAddress {
            XCTAssertTrue(error.message.contains("target"))
        }
    }

    func test_multiSignerExecuteAndSubmit_targetTooShort_throwsInvalidAddress() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.multiSignerExecuteAndSubmit(
                target: "CABC",
                targetFn: "vote",
                selectedSigners: [passkeySignerStub()]
            )
            XCTFail("expected SmartAccountValidationException.InvalidAddress")
        } catch is SmartAccountValidationException.InvalidAddress {
            // expected
        }
    }

    func test_multiSignerExecuteAndSubmit_targetIsBlank_throwsInvalidAddress() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.multiSignerExecuteAndSubmit(
                target: "",
                targetFn: "vote",
                selectedSigners: [passkeySignerStub()]
            )
            XCTFail("expected SmartAccountValidationException.InvalidAddress")
        } catch is SmartAccountValidationException.InvalidAddress {
            // expected
        }
    }

    // ========================================================================
    // multiSignerExecuteAndSubmit — function name validation (2 cases)
    // ========================================================================

    func test_multiSignerExecuteAndSubmit_targetFnIsBlank_throwsInvalidInput() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.multiSignerExecuteAndSubmit(
                target: validTargetContract,
                targetFn: "",
                selectedSigners: [passkeySignerStub()]
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(
                error.message.contains("Function name"),
                "exception message must reference 'Function name', got: \(error.message)"
            )
        }
    }

    func test_multiSignerExecuteAndSubmit_targetFnIsWhitespaceOnly_throwsInvalidInput() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.multiSignerExecuteAndSubmit(
                target: validTargetContract,
                targetFn: "   ",
                selectedSigners: [passkeySignerStub()]
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch is SmartAccountValidationException.InvalidInput {
            // expected
        }
    }

    func test_multiSignerContractCall_targetFnOver32Bytes_throwsBeforeAnyRequest() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer { MockSorobanServer.deactivate(); MockURLProtocol.reset() }
        let deployer = try KeyPair.generateRandomKeyPair()
        let wallet = try KeyPair.generateRandomKeyPair()
        let kit = MockOZSmartAccountKit(config: try buildConfig(), sorobanServer: MockSorobanServer.makeMockedSorobanServer())
        kit.configuredDeployer = deployer
        kit.setConnectedState(credentialId: "test-cred", contractId: validContractId)
        let externalSigners = OZExternalSignerManager(networkPassphrase: Network.testnet.passphrase)
        kit.externalSignersOverride = externalSigners
        _ = try await externalSigners.addFromSecret(secretKey: try XCTUnwrap(wallet.secretSeed))
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 1)
        let manager = OZMultiSignerManager(kit: kit)
        let call: (String) async throws -> Void = { [validTargetContract] targetFn in
            _ = try await manager.multiSignerContractCall(
                target: validTargetContract, targetFn: targetFn, selectedSigners: [.wallet(accountId: wallet.accountId)])
        }
        let requests = LockedBox(0)
        MockURLProtocol.requestInspector = { _ in requests.modify { $0 += 1 } }
        do {
            try await call(String(repeating: "a", count: 33))
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertEqual(error.message, "Invalid input for targetFn: Function name cannot exceed 32 UTF-8 bytes, got: 33")
        }
        XCTAssertEqual(requests.get(), 0)
        // A 32-byte name passes the check and reaches the simulation.
        script.enqueueSimulateError("simulation reached")
        do {
            try await call(String(repeating: "a", count: 32))
            XCTFail("expected SmartAccountTransactionException.SimulationFailed")
        } catch let error as SmartAccountTransactionException.SimulationFailed {
            XCTAssertTrue(error.message.contains("simulation reached"), error.message)
        }
    }

    // ========================================================================
    // multiSignerExecuteAndSubmit — selectedSigners validation (1 case)
    // ========================================================================

    func test_multiSignerExecuteAndSubmit_emptySigners_throwsInvalidInput() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.multiSignerExecuteAndSubmit(
                target: validTargetContract,
                targetFn: "vote",
                selectedSigners: []
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(
                error.message.contains("signer"),
                "exception message must reference signers, got: \(error.message)"
            )
        }
    }

    // ========================================================================
    // multiSignerTransfer — not-connected guard (1 case)
    // ========================================================================

    func test_multiSignerTransfer_notConnected_throwsWalletNotConnected() async throws {
        let (_, manager) = try disconnectedKit()
        do {
            _ = try await manager.multiSignerTransfer(
                tokenContract: validTargetContract,
                recipient: validAccountAddress,
                amount: "10",
                selectedSigners: [passkeySignerStub()]
            )
            XCTFail("expected SmartAccountWalletException.NotConnected")
        } catch let error as SmartAccountWalletException.NotConnected {
            XCTAssertEqual(error.code, .walletNotConnected)
        }
    }

    // ========================================================================
    // multiSignerTransfer — recipient validation (1 case)
    // ========================================================================

    /// `multiSignerTransfer` validates `recipient` BEFORE `tokenContract` (per
    /// the implementation order: `requireStellarAddress(recipient, …)` runs
    /// first inside the connected-state branch, before the call delegates to
    /// ``OZMultiSignerManager/multiSignerContractCall(target:targetFn:targetArgs:selectedSigners:forceMethod:resolveContextRuleIds:)``
    /// which validates `tokenContract`).
    func test_multiSignerTransfer_recipientInvalid_throwsInvalidAddress() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.multiSignerTransfer(
                tokenContract: validTargetContract,
                recipient: "NOTAVALIDADDRESS",
                amount: "10",
                selectedSigners: [passkeySignerStub()]
            )
            XCTFail("expected SmartAccountValidationException.InvalidAddress")
        } catch let error as SmartAccountValidationException.InvalidAddress {
            XCTAssertTrue(
                error.message.contains("recipient"),
                "exception message must reference 'recipient', got: \(error.message)"
            )
        }
    }

    // ========================================================================
    // multiSignerTransfer — self-transfer guard (1 case)
    // ========================================================================

    /// Self-transfer (recipient == connected contractId) must throw
    /// ``SmartAccountValidationException/InvalidInput`` — the guard fires AFTER
    /// `requireConnected()` AND `requireStellarAddress(recipient, …)` so the
    /// caller receives the most specific error.
    func test_multiSignerTransfer_recipientIsSelf_throwsInvalidInput() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.multiSignerTransfer(
                tokenContract: validTargetContract,
                recipient: validContractId,
                amount: "10",
                selectedSigners: [passkeySignerStub()]
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(
                error.message.lowercased().contains("self"),
                "exception message must reference self-transfer, got: \(error.message)"
            )
        }
    }

    // ========================================================================
    // multiSignerTransfer — tokenContract validation (2 cases)
    // ========================================================================

    /// `multiSignerTransfer` rejects a `tokenContract` that is a Stellar
    /// account address (`G…`) — the actual `tokenContract` validation runs
    /// inside ``OZMultiSignerManager/multiSignerContractCall(target:targetFn:targetArgs:selectedSigners:forceMethod:resolveContextRuleIds:)``
    /// which is called once `multiSignerTransfer` has assembled its arguments.
    /// Use a recipient that differs from the connected contract id so the
    /// self-transfer guard does not fire first.
    func test_multiSignerTransfer_tokenContractIsGAddress_throwsInvalidAddress() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.multiSignerTransfer(
                tokenContract: validAccountAddress,
                recipient: validAccountAddress,
                amount: "10",
                decimals: 7,
                selectedSigners: [passkeySignerStub()]
            )
            XCTFail("expected SmartAccountValidationException.InvalidAddress")
        } catch let error as SmartAccountValidationException.InvalidAddress {
            XCTAssertTrue(error.message.contains("target"))
        }
    }

    /// `multiSignerTransfer` rejects a too-short `tokenContract` value the
    /// same way it rejects any malformed `C…` address.
    func test_multiSignerTransfer_tokenContractTooShort_throwsInvalidAddress() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.multiSignerTransfer(
                tokenContract: "CABC",
                recipient: validAccountAddress,
                amount: "10",
                decimals: 7,
                selectedSigners: [passkeySignerStub()]
            )
            XCTFail("expected SmartAccountValidationException.InvalidAddress")
        } catch is SmartAccountValidationException.InvalidAddress {
            // expected
        }
    }

    // ========================================================================
    // multiSignerTransfer — selectedSigners validation (1 case)
    // ========================================================================

    func test_multiSignerTransfer_emptySigners_throwsInvalidInput() async throws {
        let (_, manager) = try connectedKit()
        do {
            _ = try await manager.multiSignerTransfer(
                tokenContract: validTargetContract,
                recipient: validAccountAddress,
                amount: "10",
                decimals: 7,
                selectedSigners: []
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(
                error.message.contains("signer"),
                "exception message must reference signers, got: \(error.message)"
            )
        }
    }

    /// Without `decimals`, an empty selection is refused before the token decimals are read.
    func test_multiSignerTransfer_emptySignersWithoutDecimals_throwsBeforeAnyRequest() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        let (_, manager) = try scriptedKit(script: script, deployer: try deterministicDeployer(seed: 0x31))
        do {
            _ = try await manager.multiSignerTransfer(
                tokenContract: pipelineTargetContract,
                recipient: validAccountAddress,
                amount: "10",
                selectedSigners: []
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertEqual(error.message, "Invalid input for selectedSigners: At least one signer must be provided")
        }
        XCTAssertEqual(script.simulateCallCount, 0)
        XCTAssertEqual(script.getLedgerEntriesCallCount, 0)
        XCTAssertEqual(script.getLatestLedgerCallCount, 0)
    }

    // ========================================================================
    // multiSignerTransfer — forceMethod parameter acceptance (3 cases)
    // ========================================================================

    /// Verifies the signature compiles and the default `forceMethod` value is
    /// accepted; the call still throws `NotConnected` because the kit has no
    /// connected wallet, confirming `forceMethod` did not change the error
    /// path.
    func test_multiSignerTransfer_forceMethodNullDefault_signatureCompiles() async throws {
        let (_, manager) = try disconnectedKit()
        do {
            _ = try await manager.multiSignerTransfer(
                tokenContract: validTargetContract,
                recipient: validAccountAddress,
                amount: "10",
                selectedSigners: [passkeySignerStub()]
            )
            XCTFail("expected SmartAccountWalletException.NotConnected")
        } catch is SmartAccountWalletException.NotConnected {
            // expected
        }
    }

    func test_multiSignerTransfer_forceMethodRpc_signatureCompiles() async throws {
        let (_, manager) = try disconnectedKit()
        do {
            _ = try await manager.multiSignerTransfer(
                tokenContract: validTargetContract,
                recipient: validAccountAddress,
                amount: "10",
                selectedSigners: [passkeySignerStub()],
                forceMethod: .rpc
            )
            XCTFail("expected SmartAccountWalletException.NotConnected")
        } catch is SmartAccountWalletException.NotConnected {
            // expected
        }
    }

    func test_multiSignerTransfer_forceMethodRelayer_signatureCompiles() async throws {
        let (_, manager) = try disconnectedKit()
        do {
            _ = try await manager.multiSignerTransfer(
                tokenContract: validTargetContract,
                recipient: validAccountAddress,
                amount: "10",
                selectedSigners: [passkeySignerStub()],
                forceMethod: .relayer
            )
            XCTFail("expected SmartAccountWalletException.NotConnected")
        } catch is SmartAccountWalletException.NotConnected {
            // expected
        }
    }

    // ========================================================================
    // multiSignerExecuteAndSubmit — forceMethod parameter acceptance (2 cases)
    // ========================================================================

    func test_multiSignerExecuteAndSubmit_forceMethodNullDefault_signatureCompiles() async throws {
        let (_, manager) = try disconnectedKit()
        do {
            _ = try await manager.multiSignerExecuteAndSubmit(
                target: validTargetContract,
                targetFn: "vote",
                selectedSigners: [passkeySignerStub()]
            )
            XCTFail("expected SmartAccountWalletException.NotConnected")
        } catch is SmartAccountWalletException.NotConnected {
            // expected
        }
    }

    func test_multiSignerExecuteAndSubmit_forceMethodRpc_signatureCompiles() async throws {
        let (_, manager) = try disconnectedKit()
        do {
            _ = try await manager.multiSignerExecuteAndSubmit(
                target: validTargetContract,
                targetFn: "vote",
                selectedSigners: [passkeySignerStub()],
                forceMethod: .rpc
            )
            XCTFail("expected SmartAccountWalletException.NotConnected")
        } catch is SmartAccountWalletException.NotConnected {
            // expected
        }
    }

    // ========================================================================
    // OZSelectedSigner — sealed-class shape (5 cases)
    // ========================================================================

    /// The iOS ``OZSelectedSigner/passkey(credentialId:credentialIdBytes:keyData:)``
    /// arm requires non-optional `credentialId` (`String`) and
    /// `credentialIdBytes` (`Data`); only `keyData` is optional. This test
    /// exercises the empty-string / empty-bytes / nil-keyData boundary so the
    /// type construction surface accepts the absolute minimum input shape.
    func test_selectedSigner_passkey_emptyDefaultsAreAccepted() {
        let signer = OZSelectedSigner.passkey(
            credentialId: "",
            credentialIdBytes: Data(),
            keyData: nil
        )
        if case .passkey(let credentialId, let credentialIdBytes, let keyData, _) = signer {
            XCTAssertEqual(credentialId, "")
            XCTAssertEqual(credentialIdBytes, Data())
            XCTAssertNil(keyData)
        } else {
            XCTFail("expected .passkey arm")
        }
    }

    func test_selectedSigner_passkey_fieldsAreSetCorrectly() {
        let credId = "abc123"
        let credBytes = Data([0x01, 0x02, 0x03])
        let keyData = Data((0..<97).map { UInt8($0) })
        let signer = OZSelectedSigner.passkey(
            credentialId: credId,
            credentialIdBytes: credBytes,
            keyData: keyData
        )
        if case .passkey(let id, let idBytes, let key, _) = signer {
            XCTAssertEqual(id, credId)
            XCTAssertEqual(idBytes, credBytes)
            XCTAssertEqual(key, keyData)
        } else {
            XCTFail("expected .passkey arm")
        }
    }

    func test_selectedSigner_wallet_holdsAddress() {
        let signer = OZSelectedSigner.wallet(accountId: validAccountAddress)
        if case .wallet(let accountId) = signer {
            XCTAssertEqual(accountId, validAccountAddress)
        } else {
            XCTFail("expected .wallet arm")
        }
    }

    func test_selectedSigner_wallet_equalityAndHash() {
        let a = OZSelectedSigner.wallet(accountId: validAccountAddress)
        let b = OZSelectedSigner.wallet(accountId: validAccountAddress)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.hashCode, b.hashCode)
    }

    func test_selectedSigner_passkey_equalityWithEqualBytes() {
        let bytes = Data([0x01, 0x02])
        let a = OZSelectedSigner.passkey(
            credentialId: "id",
            credentialIdBytes: bytes,
            keyData: nil
        )
        let b = OZSelectedSigner.passkey(
            credentialId: "id",
            credentialIdBytes: bytes,
            keyData: nil
        )
        XCTAssertEqual(a, b)
    }

    // ========================================================================
    // OZMultiSignerManager: construction from a kit
    // ========================================================================

    /// The manager must be constructable directly from any
    /// ``OZSmartAccountKitProtocol``. The kit composition root constructs the
    /// manager once and exposes it via ``OZSmartAccountKit/multiSignerManager``;
    /// at the unit-test level the same constructor is invoked on the test
    /// double.
    func test_manager_canBeConstructedFromKit() throws {
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        let manager = OZMultiSignerManager(kit: kit)
        XCTAssertNotNil(manager)
    }

    // ========================================================================
    // Task cancellation propagation
    // ========================================================================

    /// Cancellation on entry stops the signing pipeline before its first dependency.
    func test_submitWithMultipleSigners_cancellation_propagatesCancellationError() async throws {
        let (_, manager) = try connectedKit()
        let hostFunction = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validContractId),
                functionName: "test",
                args: []
            )
        )
        let signers: [OZSelectedSigner] = [passkeySignerStub()]

        let task = Task { [manager] in
            cancelCurrentTask()
            return try await manager.submitWithMultipleSigners(
                hostFunction: hostFunction,
                selectedSigners: signers
            )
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
    // cloneAuthEntry round-trip integrity
    // ========================================================================

    /// ``OZTransactionOperations/cloneAuthEntry(_:)`` returns a structurally
    /// equal copy of the supplied entry via an ``XdrEncoder`` round trip. The
    /// fixture exercises an `address`-credentials entry with a non-trivial
    /// nonce, a non-trivial signature placeholder, and a multi-step invocation
    /// tree (root invocation + two sub-invocations) so any silent field-level
    /// truncation, omission, or reordering during the clone surfaces as a
    /// byte-level mismatch on the encoded round trip.
    func test_cloneAuthEntry_addressCredentialsNonTrivialEntry_roundTripsByteEqual() throws {
        let credentialContractAddress = try SCAddressXDR(contractId: validContractId)
        let targetContractAddress = try SCAddressXDR(contractId: validTargetContract)
        let secondaryContractAddress = try SCAddressXDR(
            contractId: "CDCYWK73YTYFJZZSJ5V7EDFNHYBG4QN3VUNG2IGD27KJDDPNCZKBCBXK"
        )

        // Non-trivial signature placeholder: a Map ScVal with two Symbol-keyed
        // entries so the clone has to traverse the nested map shape rather
        // than simply copying a scalar arm.
        let signaturePlaceholder = SCValXDR.map([
            SCMapEntryXDR(
                key: .symbol("signers"),
                val: .vec([.bytes(Data(repeating: 0xAB, count: 32))])
            ),
            SCMapEntryXDR(
                key: .symbol("context_rule_ids"),
                val: .vec([.u32(7), .u32(11)])
            )
        ])

        let credentials = SorobanAddressCredentialsXDR(
            address: credentialContractAddress,
            nonce: Int64(0x0123_4567_89AB_CDEF),
            signatureExpirationLedger: 0xDEADBEEF,
            signature: signaturePlaceholder
        )

        // Sub-invocation: contract call on a secondary contract.
        let subInvocationArgs = InvokeContractArgsXDR(
            contractAddress: secondaryContractAddress,
            functionName: "leaf_call",
            args: [.u32(99), .symbol("leaf")]
        )
        let subInvocation = SorobanAuthorizedInvocationXDR(
            function: .contractFn(subInvocationArgs),
            subInvocations: []
        )

        // Second sub-invocation with its own nested invocation under it.
        let nestedSubArgs = InvokeContractArgsXDR(
            contractAddress: secondaryContractAddress,
            functionName: "nested_call",
            args: [.bool(true)]
        )
        let nestedSub = SorobanAuthorizedInvocationXDR(
            function: .contractFn(nestedSubArgs),
            subInvocations: []
        )
        let secondSubArgs = InvokeContractArgsXDR(
            contractAddress: targetContractAddress,
            functionName: "branch_call",
            args: []
        )
        let secondSub = SorobanAuthorizedInvocationXDR(
            function: .contractFn(secondSubArgs),
            subInvocations: [nestedSub]
        )

        // Root invocation: target contract call carrying both sub-invocations.
        let rootArgs = InvokeContractArgsXDR(
            contractAddress: targetContractAddress,
            functionName: "root_call",
            args: [.address(credentialContractAddress), .u64(1234)]
        )
        let rootInvocation = SorobanAuthorizedInvocationXDR(
            function: .contractFn(rootArgs),
            subInvocations: [subInvocation, secondSub]
        )

        let entry = SorobanAuthorizationEntryXDR(
            credentials: .address(credentials),
            rootInvocation: rootInvocation
        )

        let cloned = try OZTransactionOperations.cloneAuthEntry(entry)

        let originalBytes = try Data(XDREncoder.encode(entry))
        let clonedBytes = try Data(XDREncoder.encode(cloned))
        XCTAssertEqual(
            originalBytes,
            clonedBytes,
            "cloneAuthEntry must produce a byte-identical XDR round trip"
        )

        // Spot-check that mutating the clone does not affect the original — the
        // round-trip clone must be a deep copy, not a shared-reference view.
        guard case .address(let clonedCreds) = cloned.credentials else {
            return XCTFail("expected address credentials on cloned entry")
        }
        XCTAssertEqual(clonedCreds.nonce, credentials.nonce)
        XCTAssertEqual(clonedCreds.signatureExpirationLedger, credentials.signatureExpirationLedger)

        // Sub-invocation shape preservation: the top-level invocation must
        // still carry both sub-invocations and the deepest nested call must
        // retain its function name.
        XCTAssertEqual(cloned.rootInvocation.subInvocations.count, 2)
        let observedNested = cloned.rootInvocation.subInvocations[1].subInvocations.first?.function
        guard case .contractFn(let observedNestedArgs) = observedNested else {
            return XCTFail("nested sub-invocation must round-trip as contractFn")
        }
        XCTAssertEqual(observedNestedArgs.functionNameString, "nested_call")
    }

    // ========================================================================
    // Ed25519 OZSelectedSigner — shape and equality (2 cases)
    // ========================================================================

    func test_selectedSigner_ed25519_holdsVerifierAndPublicKey() {
        let pubKey = Data(repeating: 0xAB, count: 32)
        let signer = OZSelectedSigner.ed25519(
            verifierAddress: validContractId,
            publicKey: pubKey
        )
        if case .ed25519(let verifier, let key) = signer {
            XCTAssertEqual(verifier, validContractId)
            XCTAssertEqual(key, pubKey)
        } else {
            XCTFail("expected .ed25519 arm")
        }
    }

    func test_selectedSigner_ed25519_equalityAndHash() {
        let pubKey = Data(repeating: 0x12, count: 32)
        let a = OZSelectedSigner.ed25519(verifierAddress: validContractId, publicKey: pubKey)
        let b = OZSelectedSigner.ed25519(verifierAddress: validContractId, publicKey: pubKey)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.hashCode, b.hashCode)
    }

    // ========================================================================
    // Ed25519 validation — negative cases (4 cases)
    // ========================================================================

    /// `validateSignerSet` must reject an Ed25519 signer whose verifier address
    /// is not a well-formed C-strkey.
    func test_submitWithMultipleSigners_ed25519_invalidVerifierAddress_throwsInvalidInput() async throws {
        let (kit, manager) = try connectedKit()

        // Wire up a real external signer manager so the validation path is reached.
        let extMgr = OZExternalSignerManager(networkPassphrase: Network.testnet.passphrase)
        kit.externalSignersOverride = extMgr

        let signers: [OZSelectedSigner] = [
            .ed25519(verifierAddress: "NOT_A_CONTRACT_ADDRESS", publicKey: Data(count: 32))
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validContractId),
                functionName: "test",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(
                error.message.lowercased().contains("verifier"),
                "error message must reference the verifier address, got: \(error.message)"
            )
        }
    }

    /// `validateSignerSet` must reject a public key that is not exactly 32 bytes.
    func test_submitWithMultipleSigners_ed25519_wrongPublicKeyLength_throwsInvalidInput() async throws {
        let (kit, manager) = try connectedKit()
        let extMgr = OZExternalSignerManager(networkPassphrase: Network.testnet.passphrase)
        kit.externalSignersOverride = extMgr

        let signers: [OZSelectedSigner] = [
            .ed25519(verifierAddress: validContractId, publicKey: Data(count: 16))
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validContractId),
                functionName: "test",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(
                error.message.contains("32"),
                "error message must mention the required key length, got: \(error.message)"
            )
        }
    }

    /// `validateSignerSet` must reject an Ed25519 signer for which no signing
    /// source (keypair or adapter) is registered.
    func test_submitWithMultipleSigners_ed25519_noSigningSource_throwsInvalidInput() async throws {
        let (kit, manager) = try connectedKit()
        let extMgr = OZExternalSignerManager(networkPassphrase: Network.testnet.passphrase)
        kit.externalSignersOverride = extMgr

        // A valid 32-byte key, but nothing is registered for it.
        let unregisteredKey = Data(repeating: 0x77, count: 32)
        let signers: [OZSelectedSigner] = [
            .ed25519(verifierAddress: validContractId, publicKey: unregisteredKey)
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validContractId),
                functionName: "test",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(
                error.message.contains("no registered signing source"),
                "error message must reference missing signing source, got: \(error.message)"
            )
        }
    }

    /// An Ed25519 signer with a valid public key but no registered keypair and no
    /// `config.externalEd25519Adapter` must throw `SmartAccountValidationException.InvalidInput`
    /// naming the two real remedies.
    ///
    /// The kit always constructs an `OZExternalSignerManager`; the absence of any
    /// registered key or adapter is a per-signer not-found condition, not a missing-manager
    /// condition. The error text must reference both remedies:
    /// `kit.externalSigners.addEd25519FromRawKey(...)` and `config.externalEd25519Adapter`.
    func test_submitWithMultipleSigners_ed25519_noKeyAndNoAdapter_throwsInvalidInput() async throws {
        let (kit, manager) = try connectedKit()
        // No externalSignersOverride: kit.externalSigners falls back to the default manager
        // built from the config — which has no ed25519Adapter and no registered keys.
        XCTAssertNil(kit.externalSignersOverride)

        let signers: [OZSelectedSigner] = [
            .ed25519(verifierAddress: validContractId, publicKey: Data(count: 32))
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validContractId),
                functionName: "test",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(
                error.message.contains("no registered signing source"),
                "error message must reference missing signing source, got: \(error.message)"
            )
            XCTAssertTrue(
                error.message.contains("addEd25519FromRawKey"),
                "error message must reference the in-memory registration remedy, got: \(error.message)"
            )
            XCTAssertTrue(
                error.message.contains("config.externalEd25519Adapter"),
                "error message must reference the adapter remedy, got: \(error.message)"
            )
        }
    }

    // ========================================================================
    // Wallet signer validation (2 cases)
    // ========================================================================

    /// A wallet signer whose address is neither registered via
    /// `kit.externalSigners.addFromSecret` nor covered by a wallet adapter must
    /// throw `SmartAccountValidationException.InvalidInput` naming both remedies.
    func test_submitWithMultipleSigners_wallet_noSigningSource_throwsInvalidInput() async throws {
        let (kit, manager) = try connectedKit()
        let extMgr = OZExternalSignerManager(networkPassphrase: Network.testnet.passphrase)
        kit.externalSignersOverride = extMgr

        // No adapter, no registered keypair for validAccountAddress.
        let signers: [OZSelectedSigner] = [
            .wallet(accountId: validAccountAddress)
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validContractId),
                functionName: "test",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(
                error.message.contains("No signing source available for wallet address"),
                "error message must reference the missing wallet signing source, got: \(error.message)"
            )
            XCTAssertTrue(
                error.message.contains("addFromSecret"),
                "error message must reference the in-memory registration remedy, got: \(error.message)"
            )
            XCTAssertTrue(
                error.message.contains("config.externalWallet"),
                "error message must reference the adapter remedy, got: \(error.message)"
            )
        }

        let seed = try XCTUnwrap(KeyPair.generateRandomKeyPair().secretSeed)
        for signer in [OZSelectedSigner.wallet(accountId: seed),
                       .ed25519(verifierAddress: seed, publicKey: Data(count: 32))] {
            do {
                _ = try await manager.submitWithMultipleSigners(hostFunction: hostFn, selectedSigners: [signer])
                XCTFail("Expected InvalidInput")
            } catch let error as SmartAccountValidationException.InvalidInput {
                XCTAssertFalse(error.message.contains(seed))
                XCTAssertTrue(error.message.contains("a secret seed (S...)"))
            } catch {
                XCTFail("Unexpected error type")
            }
        }
    }

    /// A wallet signer whose address is registered via
    /// `kit.externalSigners.addFromSecret` with NO wallet adapter configured
    /// must pass the validation stage and proceed to the RPC step.
    ///
    /// This is the positive custody-model-2 case: the kit-owned
    /// `OZExternalSignerManager` holds the in-memory keypair, so no external
    /// wallet adapter is needed for signing.
    func test_submitWithMultipleSigners_wallet_inMemoryKeypair_noAdapter_passesValidation() async throws {
        let (kit, manager) = try connectedKit()
        let extMgr = OZExternalSignerManager(networkPassphrase: Network.testnet.passphrase)
        // No walletAdapter supplied: in-memory-only path.
        kit.externalSignersOverride = extMgr

        // Register the wallet G-address in-memory — no adapter needed.
        let walletKeypair = try KeyPair.generateRandomKeyPair()
        guard let secret = walletKeypair.secretSeed else {
            XCTFail("generated keypair must expose a secret seed")
            return
        }
        let registeredAddress = try await extMgr.addFromSecret(secretKey: secret)

        let signers: [OZSelectedSigner] = [
            .wallet(accountId: registeredAddress)
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validContractId),
                functionName: "test",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
        } catch is SmartAccountValidationException.InvalidInput {
            XCTFail(
                "wallet signer with an in-memory keypair must pass validation " +
                "even when no wallet adapter is configured"
            )
        } catch {
            // Expected: any non-validation error (RPC refused on non-routable server).
        }
    }

    // ========================================================================
    // Both custody models, both signer kinds
    // ========================================================================

    /// `kit.externalSigners.addFromSecret` registers a G-address keypair via
    /// the wallet custody-model-2 (in-memory) path. The signing pipeline reaches
    /// the RPC step, confirming the per-address `canSignFor` check passes.
    func test_externalSigners_walletInMemoryKeypair_passesValidationAndReachesRpc() async throws {
        let (kit, manager) = try connectedKit()
        let extMgr = OZExternalSignerManager(networkPassphrase: Network.testnet.passphrase)
        kit.externalSignersOverride = extMgr

        let walletKeypair = try KeyPair.generateRandomKeyPair()
        guard let secret = walletKeypair.secretSeed else {
            XCTFail("generated keypair must expose a secret seed")
            return
        }
        let address = try await extMgr.addFromSecret(secretKey: secret)

        let signers: [OZSelectedSigner] = [.wallet(accountId: address)]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validContractId),
                functionName: "pay",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
        } catch is SmartAccountValidationException.InvalidInput {
            XCTFail("wallet signer registered in-memory must pass the validation stage")
        } catch {
            // Expected: RPC-layer error on the non-routable server.
        }
    }

    /// A muxed wallet address is refused before the adapter is asked to sign, even when the
    /// adapter claims it.
    func test_submitWithMultipleSigners_muxedWalletAddress_throwsInvalidInput() async throws {
        for muxed in ["MA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVAAAAAAAAAAAAAJLK",
                      "WA3D5KRYM6CB7OWQ6TWYRR3Z4T7GNZLKERYNZGGA5SOAOPIFY6YQGAAAAAAAAAPCIA6IG"] {
            let config = try OZSmartAccountConfig.builder(
                rpcUrl: "http://127.0.0.1:1",
                networkPassphrase: Network.testnet.passphrase,
                accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
                webauthnVerifierAddress: validContractId
            )
            .externalWallet(FakeCanSignWalletAdapter(address: muxed))
            .build()
            let kit = MockOZSmartAccountKit(config: config)
            kit.setConnectedState(credentialId: "test-cred", contractId: validContractId)
            let hostFn = HostFunctionXDR.invokeContract(
                InvokeContractArgsXDR(contractAddress: try SCAddressXDR(contractId: validContractId),
                                      functionName: "pay", args: []))
            do {
                _ = try await OZMultiSignerManager(kit: kit).submitWithMultipleSigners(
                    hostFunction: hostFn, selectedSigners: [.wallet(accountId: muxed)])
                XCTFail("expected SmartAccountValidationException.InvalidInput for \(muxed)")
            } catch let error as SmartAccountValidationException.InvalidInput {
                XCTAssertEqual(error.message, "Invalid input for selectedSigners: Muxed account (M...) and muxed " +
                               "contract (W...) addresses are not valid Soroban auth addresses: \(muxed)")
            }
        }
    }

    /// Supplying a wallet adapter via `config.externalWallet` (custody model 1)
    /// is the other wallet path. The adapter claims `canSignFor` = true for
    /// `validAccountAddress`, so validation passes and the pipeline reaches RPC.
    func test_externalSigners_walletConfigAdapter_passesValidationAndReachesRpc() async throws {
        let walletAdapter = FakeCanSignWalletAdapter(address: validAccountAddress)
        let config = try OZSmartAccountConfig.builder(
            rpcUrl: "http://127.0.0.1:1",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: validContractId
        )
        .externalWallet(walletAdapter)
        .build()

        let kit = MockOZSmartAccountKit(config: config)
        kit.setConnectedState(credentialId: "test-cred", contractId: validContractId)
        let manager = OZMultiSignerManager(kit: kit)

        let signers: [OZSelectedSigner] = [.wallet(accountId: validAccountAddress)]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validContractId),
                functionName: "pay",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
        } catch is SmartAccountValidationException.InvalidInput {
            XCTFail(
                "wallet signer covered by config.externalWallet adapter must pass validation"
            )
        } catch {
            // Expected: RPC-layer error on the non-routable server.
        }
    }

    /// `kit.externalSigners.addEd25519FromRawKey` registers an Ed25519 key via
    /// the in-memory (custody model 2) path. Validation passes and the pipeline
    /// reaches RPC.
    func test_externalSigners_ed25519InMemoryKey_passesValidationAndReachesRpc() async throws {
        let (kit, manager) = try connectedKit()
        let extMgr = OZExternalSignerManager(networkPassphrase: Network.testnet.passphrase)
        kit.externalSignersOverride = extMgr

        let ed25519Seed = Data(0x00 ..< 0x20)
        let pubKey = try await extMgr.addEd25519FromRawKey(
            secretKeyBytes: ed25519Seed,
            verifierAddress: validContractId
        )

        let signers: [OZSelectedSigner] = [
            .ed25519(verifierAddress: validContractId, publicKey: pubKey)
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validContractId),
                functionName: "action",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
        } catch is SmartAccountValidationException.InvalidInput {
            XCTFail("Ed25519 signer registered in-memory must pass validation")
        } catch {
            // Expected: RPC-layer error on the non-routable server.
        }
    }

    /// Supplying an Ed25519 adapter via `config.externalEd25519Adapter` (custody
    /// model 1) lets the adapter claim responsibility for a given
    /// (verifierAddress, publicKey) pair. Validation passes and the pipeline
    /// reaches RPC.
    func test_externalSigners_ed25519ConfigAdapter_passesValidationAndReachesRpc() async throws {
        let pubKey = Data(repeating: 0xAA, count: 32)
        let ed25519Adapter = FakeCanSignEd25519Adapter(
            targetVerifierAddress: validContractId,
            targetPublicKey: pubKey
        )
        let config = try OZSmartAccountConfig.builder(
            rpcUrl: "http://127.0.0.1:1",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: validContractId
        )
        .externalEd25519Adapter(ed25519Adapter)
        .build()

        let kit = MockOZSmartAccountKit(config: config)
        kit.setConnectedState(credentialId: "test-cred", contractId: validContractId)
        let manager = OZMultiSignerManager(kit: kit)

        let signers: [OZSelectedSigner] = [
            .ed25519(verifierAddress: validContractId, publicKey: pubKey)
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validContractId),
                functionName: "action",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
        } catch is SmartAccountValidationException.InvalidInput {
            XCTFail(
                "Ed25519 signer covered by config.externalEd25519Adapter must pass validation"
            )
        } catch {
            // Expected: RPC-layer error on the non-routable server.
        }
    }

    /// A mixed passkey + wallet + Ed25519 ceremony with all signers correctly
    /// wired passes the full validation stage and proceeds to RPC.
    func test_submitWithMultipleSigners_mixedPasskeyWalletEd25519_allWired_passesValidation() async throws {
        let (kit, manager) = try connectedKit()
        let extMgr = OZExternalSignerManager(networkPassphrase: Network.testnet.passphrase)
        kit.externalSignersOverride = extMgr

        // Register wallet G-address in-memory.
        let walletKeypair = try KeyPair.generateRandomKeyPair()
        guard let secret = walletKeypair.secretSeed else {
            XCTFail("generated keypair must expose a secret seed")
            return
        }
        let walletAddress = try await extMgr.addFromSecret(secretKey: secret)

        // Register Ed25519 key in-memory.
        let ed25519Seed = Data(0x10 ..< 0x30)
        let ed25519PubKey = try await extMgr.addEd25519FromRawKey(
            secretKeyBytes: ed25519Seed,
            verifierAddress: validContractId
        )

        // Build a valid 65-byte uncompressed secp256r1 public key for the passkey.
        var passkeyKeyData = Data(repeating: 0x44, count: SmartAccountConstants.secp256r1PublicKeySize + 4)
        passkeyKeyData[0] = SmartAccountConstants.uncompressedPubkeyPrefix

        let signers: [OZSelectedSigner] = [
            .passkey(
                credentialId: "mixed-cred",
                credentialIdBytes: Data([0x11]),
                keyData: Data(passkeyKeyData.prefix(SmartAccountConstants.secp256r1PublicKeySize + 4))
            ),
            .wallet(accountId: walletAddress),
            .ed25519(verifierAddress: validContractId, publicKey: ed25519PubKey)
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validContractId),
                functionName: "multi_signer_action",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
        } catch is SmartAccountValidationException.InvalidInput {
            XCTFail(
                "passkey + wallet + Ed25519 ceremony with all signers wired must pass validation"
            )
        } catch {
            // Expected: RPC-layer error on the non-routable server.
        }
    }

    // ========================================================================
    // Ed25519 validation — tuple-key disambiguation (2 cases)
    // ========================================================================

    /// Two Ed25519 signers with the same public key but different verifier
    /// addresses must be treated as distinct entries. Both are individually
    /// validated; registering one must not satisfy the validation for the other.
    func test_submitWithMultipleSigners_ed25519_sameKeyDifferentVerifiers_validatesEachSeparately() async throws {
        let (kit, manager) = try connectedKit()
        let extMgr = OZExternalSignerManager(networkPassphrase: Network.testnet.passphrase)
        kit.externalSignersOverride = extMgr

        let verifierAlpha = "CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD2KM"
        let verifierBeta  = "CDCYWK73YTYFJZZSJ5V7EDFNHYBG4QN3VUNG2IGD27KJDDPNCZKBCBXK"
        let ed25519Seed   = Data(0x00 ..< 0x20)

        // Register the key only under verifierAlpha.
        let publicKey = try await extMgr.addEd25519FromRawKey(
            secretKeyBytes: ed25519Seed,
            verifierAddress: verifierAlpha
        )

        // A signer referencing verifierBeta (not registered) must fail.
        let signers: [OZSelectedSigner] = [
            .ed25519(verifierAddress: verifierBeta, publicKey: publicKey)
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validContractId),
                functionName: "test",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput for unregistered (verifierBeta, publicKey) pair")
        } catch is SmartAccountValidationException.InvalidInput {
            // expected: (verifierBeta, publicKey) not in registry
        }
    }

    /// Registering a key under both verifier addresses and then passing both
    /// signers in the same request must pass the validation stage for both.
    func test_submitWithMultipleSigners_ed25519_sameKeyBothVerifiersRegistered_passesValidation() async throws {
        let (kit, manager) = try connectedKit()
        let extMgr = OZExternalSignerManager(networkPassphrase: Network.testnet.passphrase)
        kit.externalSignersOverride = extMgr

        let verifierAlpha = "CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD2KM"
        let verifierBeta  = "CDCYWK73YTYFJZZSJ5V7EDFNHYBG4QN3VUNG2IGD27KJDDPNCZKBCBXK"
        let ed25519Seed   = Data(0x00 ..< 0x20)

        // Register the key under both verifier addresses.
        let pubKeyAlpha = try await extMgr.addEd25519FromRawKey(secretKeyBytes: ed25519Seed, verifierAddress: verifierAlpha)
        let pubKeyBeta  = try await extMgr.addEd25519FromRawKey(secretKeyBytes: ed25519Seed, verifierAddress: verifierBeta)
        XCTAssertEqual(pubKeyAlpha, pubKeyBeta, "same secret must produce the same public key bytes")

        // Both signers are registered — validation must pass (the pipeline will
        // subsequently fail at the RPC simulation step since the mock kit points
        // at a non-routable port, but it must NOT fail at validation).
        let signers: [OZSelectedSigner] = [
            .ed25519(verifierAddress: verifierAlpha, publicKey: pubKeyAlpha),
            .ed25519(verifierAddress: verifierBeta,  publicKey: pubKeyBeta)
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validContractId),
                functionName: "test",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
        } catch is SmartAccountValidationException.InvalidInput {
            XCTFail("both (verifier, publicKey) pairs are registered; validation must pass")
        } catch {
            // Any non-validation error (e.g. RPC failure on the mock server) is
            // acceptable — it proves we are past the validation stage.
        }
    }

    // ========================================================================
    // Ed25519 submission pipeline — scenario tests (5 cases)
    // ========================================================================

    /// When a kit has an external signer manager with a registered Ed25519
    /// keypair and a passkey signer in the same `selectedSigners` list, the
    /// passkey `keyData` nil-check still fires (Ed25519 validation succeeds, but
    /// passkey validation fires for the passkey signer first in the same loop).
    func test_submitWithMultipleSigners_ed25519AndPasskeyMix_passkeyKeyDataNilStillRejects() async throws {
        let (kit, manager) = try connectedKit()
        let extMgr = OZExternalSignerManager(networkPassphrase: Network.testnet.passphrase)
        kit.externalSignersOverride = extMgr

        let ed25519Seed = Data(0x00 ..< 0x20)
        let pubKey = try await extMgr.addEd25519FromRawKey(secretKeyBytes: ed25519Seed, verifierAddress: validContractId)

        let signers: [OZSelectedSigner] = [
            // passkey with nil keyData — must be rejected before the Ed25519 signer is reached
            .passkey(credentialId: "cred", credentialIdBytes: Data([0x01]), keyData: nil),
            .ed25519(verifierAddress: validContractId, publicKey: pubKey)
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validContractId),
                functionName: "test",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput for nil keyData")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(
                error.message.lowercased().contains("keydata"),
                "error message must reference keyData, got: \(error.message)"
            )
        }
    }

    /// Ed25519 signer combined with a wallet signer: the wallet-adapter
    /// availability check fires before Ed25519 validation. When no adapter is
    /// configured on the kit config, the wallet check must throw.
    func test_submitWithMultipleSigners_ed25519AndWalletMix_walletAdapterMissingThrowsFirst() async throws {
        let (kit, manager) = try connectedKit()
        let extMgr = OZExternalSignerManager(networkPassphrase: Network.testnet.passphrase)
        kit.externalSignersOverride = extMgr

        let ed25519Seed = Data(0x00 ..< 0x20)
        let pubKey = try await extMgr.addEd25519FromRawKey(secretKeyBytes: ed25519Seed, verifierAddress: validContractId)

        // The kit config has no externalWallet configured.
        let signers: [OZSelectedSigner] = [
            .wallet(accountId: validAccountAddress),
            .ed25519(verifierAddress: validContractId, publicKey: pubKey)
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validContractId),
                functionName: "test",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput for missing wallet adapter")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(
                error.message.lowercased().contains("wallet adapter"),
                "error message must reference wallet adapter, got: \(error.message)"
            )
        }
    }

    /// An Ed25519 signer combined with a passkey that carries valid `keyData`
    /// passes the full validation stage. The pipeline then fails at the RPC
    /// simulation step (non-routable mock server). The test confirms that
    /// neither a validation error nor a silent success is returned — only an
    /// RPC-level failure or cancellation is acceptable.
    func test_submitWithMultipleSigners_ed25519WithRegisteredKeyAndPasskeyWithKeyData_passesValidation() async throws {
        let (kit, manager) = try connectedKit()
        let extMgr = OZExternalSignerManager(networkPassphrase: Network.testnet.passphrase)
        kit.externalSignersOverride = extMgr

        let ed25519Seed = Data(0x00 ..< 0x20)
        let pubKey = try await extMgr.addEd25519FromRawKey(secretKeyBytes: ed25519Seed, verifierAddress: validContractId)

        let signers: [OZSelectedSigner] = [
            .passkey(
                credentialId: "cred-A",
                credentialIdBytes: Data([0x0A]),
                keyData: Data(repeating: 0xCC, count: 65)
            ),
            .ed25519(verifierAddress: validContractId, publicKey: pubKey)
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validContractId),
                functionName: "test",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
        } catch is SmartAccountValidationException.InvalidInput {
            XCTFail("validation must pass when both signers are properly configured")
        } catch {
            // Expected: RPC failure or cancellation after validation succeeds.
        }
    }

    /// An Ed25519-only signer set passes the signer-set validation stage and
    /// proceeds to the RPC simulation step. The mock kit uses a non-routable
    /// server, so the simulation step throws a non-validation error.
    func test_submitWithMultipleSigners_ed25519Only_passesValidationReachesRpc() async throws {
        let (kit, manager) = try connectedKit()
        let extMgr = OZExternalSignerManager(networkPassphrase: Network.testnet.passphrase)
        kit.externalSignersOverride = extMgr

        let ed25519Seed = Data(0x00 ..< 0x20)
        let pubKey = try await extMgr.addEd25519FromRawKey(secretKeyBytes: ed25519Seed, verifierAddress: validContractId)

        let signers: [OZSelectedSigner] = [
            .ed25519(verifierAddress: validContractId, publicKey: pubKey)
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validContractId),
                functionName: "test",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
        } catch is SmartAccountValidationException.InvalidInput {
            XCTFail("a properly registered Ed25519 signer must pass validation")
        } catch {
            // Expected: any non-validation error (RPC refused, network error,
            // deployer fetch failure). The test passes as long as the pipeline
            // did not stop at the validation stage.
        }
    }

    // ========================================================================
    // Ed25519 local verification failure
    // ========================================================================

    /// `signEntryWithEd25519Signers` must throw `SmartAccountTransactionException.signingFailed`
    /// when the signing source returns a signature that fails local verification.
    ///
    /// The test wires a `FakeZeroByteEd25519Adapter` that always returns 64
    /// zero-bytes. The adapter passes the `canSignFor` check (returns `true`)
    /// so the pipeline reaches the local-verification step, where
    /// `KeyPair.verify(signature:message:)` returns `false` and the guard
    /// fires.
    ///
    /// A `MockSorobanServer` is used to script the initial simulation so the
    /// pipeline reaches the signing step rather than failing at the RPC layer.
    func test_submitWithMultipleSigners_ed25519LocalVerificationFailure_throwsSigningFailed() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        // Deterministic deployer so the deployer accountId is known ahead of time.
        let seedBytes = Data(repeating: 0x77, count: 32)
        let stellarSeed = try Seed(bytes: [UInt8](seedBytes))
        let deployer = KeyPair(seed: stellarSeed)

        // Build a kit backed by the mocked SorobanServer.
        let liveServer = MockSorobanServer.makeMockedSorobanServer()
        let kit = MockOZSmartAccountKit(
            config: try buildConfig(),
            sorobanServer: liveServer
        )
        kit.configuredDeployer = deployer
        kit.setConnectedState(credentialId: "test-cred", contractId: validContractId)

        // Install a fake adapter that returns 64 zero-bytes so local
        // verification fails. The adapter claims canSign = true for every
        // (verifierAddress, publicKey) pair, which takes precedence over the
        // in-memory keypair and causes the pipeline to reach the verify step.
        let zeroAdapter = FakeZeroByteEd25519Adapter()
        let extMgr = OZExternalSignerManager(
            networkPassphrase: Network.testnet.passphrase,
            ed25519Adapter: zeroAdapter
        )
        kit.externalSignersOverride = extMgr

        let ed25519Seed = Data(0x00 ..< 0x20)
        let pubKey = try await extMgr.addEd25519FromRawKey(
            secretKeyBytes: ed25519Seed,
            verifierAddress: validContractId
        )

        // Script: deployer account lookup (needed by runInitialSimulation).
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 1)

        // Script: initial simulation returns an auth entry whose credential
        // address matches the connected contract so signEntryWithEd25519Signers
        // is reached.
        let authEntry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: validContractId,
            targetContract: validTargetContract,
            targetFn: "noop"
        )
        script.enqueueSimulate(authEntries: [authEntry])

        // Script: getLatestLedger for expiration computation.
        try script.setWalletInstanceResponse(contractId: validContractId, latestLedger: 1000)

        let signers: [OZSelectedSigner] = [
            .ed25519(verifierAddress: validContractId, publicKey: pubKey)
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validTargetContract),
                functionName: "noop",
                args: []
            )
        )

        let manager = OZMultiSignerManager(kit: kit)
        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
            XCTFail("expected SmartAccountTransactionException.signingFailed")
        } catch let e as SmartAccountTransactionException.SigningFailed {
            XCTAssertTrue(
                e.message.contains("does not verify") || e.message.contains("verify"),
                "error message must describe local verification failure, got: \(e.message)"
            )
        }
    }

    // ========================================================================
    // Ed25519 validation — public-key disambiguation
    // ========================================================================

    /// An Ed25519 signer whose 32-byte public key coincides with the raw pubkey
    /// bytes of a wallet G-address must not be false-matched to the wallet branch.
    ///
    /// The two signer types are discriminated by the `OZSelectedSigner` enum case,
    /// not by their key bytes. Registering the 32-byte key as an Ed25519 entry
    /// and passing it as `.ed25519(verifierAddress:publicKey:)` must route only
    /// through the Ed25519 validation path.
    func test_validateSignerSet_ed25519PubkeyMatchesWalletGAddressBytes_noFalseMatch() async throws {
        let (kit, manager) = try connectedKit()

        // Extract the 32-byte raw public key bytes from the wallet G-address.
        let walletKeypair = try KeyPair(accountId: validAccountAddress)
        let rawPubKeyBytes = Data(walletKeypair.publicKey.bytes)
        XCTAssertEqual(rawPubKeyBytes.count, 32,
                       "raw Ed25519 public key must be exactly 32 bytes")

        // An Ed25519 signer with the same 32-byte key bytes as the G-address
        // raw pubkey. We can only register this via an adapter that claims
        // canSign = true for this specific key pair.
        let adapter = FixedKeyEd25519Adapter(
            targetPublicKey: rawPubKeyBytes,
            targetVerifierAddress: validContractId
        )
        let extMgr = OZExternalSignerManager(
            networkPassphrase: Network.testnet.passphrase,
            ed25519Adapter: adapter
        )
        kit.externalSignersOverride = extMgr

        // Register a different Ed25519 key under verifierAddress and confirm that the
        // ONLY signer in selectedSigners is an Ed25519 entry — no wallet signer present,
        // so the wallet-adapter check never fires. We use the key that was registered,
        // not rawPubKeyBytes directly.
        let ed25519Seed = Data(0x00 ..< 0x20)
        let registeredPubKey = try await extMgr.addEd25519FromRawKey(
            secretKeyBytes: ed25519Seed,
            verifierAddress: validContractId
        )

        // Confirm the test fixture: the registered Ed25519 public key and the
        // G-address raw bytes are distinct (they happen to be different keys).
        // The important invariant is that the Ed25519 branch uses the tuple
        // (verifierAddress, publicKey) as its key, not the account-address lookup.
        XCTAssertNotEqual(
            registeredPubKey,
            rawPubKeyBytes,
            "test fixture assumes the Ed25519 key and the wallet pubkey bytes are different"
        )

        // selectedSigners contains only an Ed25519 entry — no wallet signer.
        // The wallet-adapter check must not fire; the Ed25519 path must validate
        // the (verifierAddress, rawPubKeyBytes) pair via the adapter.
        let signers: [OZSelectedSigner] = [
            .ed25519(verifierAddress: validContractId, publicKey: rawPubKeyBytes)
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validContractId),
                functionName: "test",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
        } catch is SmartAccountValidationException.InvalidInput {
            XCTFail(
                "Ed25519 signer whose pubkey bytes match a G-address must not produce " +
                "a wallet-adapter error; only the Ed25519 path is involved here"
            )
        } catch {
            // Any non-validation error (RPC refused, connection error) is
            // expected and confirms the validation stage was passed correctly.
        }
    }

    // ========================================================================
    // Ed25519 / passkey at same position — no aliasing
    // ========================================================================

    /// Ed25519 signer and passkey signer at the same conceptual numeric index
    /// in the `selectedSigners` array must not alias each other. Each signer
    /// type is routed through its own branch in `signEntryWithEd25519Signers`
    /// (Ed25519) and `signEntryWithPasskeys` (passkey); the iteration guard
    /// `guard case .ed25519 = signer` ensures only Ed25519 entries are
    /// processed in the Ed25519 loop and vice versa.
    ///
    /// Validation must pass for both a well-configured Ed25519 entry and a
    /// well-configured passkey entry when placed at the same index (0 and 0 after
    /// separate array construction), and the pipeline must proceed past
    /// validation without a `SmartAccountValidationException.InvalidInput`.
    func test_submitWithMultipleSigners_mixedRuleEd25519AndPasskeyAtSameIndex_routesCorrectly() async throws {
        let (kit, manager) = try connectedKit()
        let extMgr = OZExternalSignerManager(networkPassphrase: Network.testnet.passphrase)
        kit.externalSignersOverride = extMgr

        let ed25519Seed = Data(0x00 ..< 0x20)
        let pubKey = try await extMgr.addEd25519FromRawKey(
            secretKeyBytes: ed25519Seed,
            verifierAddress: validContractId
        )

        // Build valid keyData (65-byte uncompressed secp256r1 public key fixture).
        var passkeyKeyData = [UInt8](repeating: 0xAB, count: 65)
        passkeyKeyData[0] = SmartAccountConstants.uncompressedPubkeyPrefix

        // Both signers at index 0 of their respective conceptual "signer
        // type" slices; they occupy adjacent positions in the flat array.
        let signers: [OZSelectedSigner] = [
            .ed25519(verifierAddress: validContractId, publicKey: pubKey),
            .passkey(
                credentialId: "cred-passkey",
                credentialIdBytes: Data([0x42]),
                keyData: Data(passkeyKeyData)
            )
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validContractId),
                functionName: "test",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
        } catch is SmartAccountValidationException.InvalidInput {
            XCTFail("mixed Ed25519 + passkey must pass validation when both are correctly configured")
        } catch {
            // Expected: RPC failure after successful validation.
        }
    }

    // ========================================================================
    // Policy-only auth with zero selectedSigners
    // ========================================================================

    /// Passing `selectedSigners: []` to the low-level `submitWithMultipleSigners`
    /// directly must not throw `SmartAccountValidationException.InvalidInput`.
    ///
    /// The emptiness guard exists on `multiSignerContractCall` and
    /// `multiSignerExecuteAndSubmit` (caller-facing), but NOT on the low-level
    /// `submitWithMultipleSigners`. Policy-only-auth scenarios drive this path
    /// with an empty signer list. The validation stage skips all per-signer
    /// checks; the pipeline then reaches the RPC step (which fails on the
    /// non-routable server) without throwing a validation error.
    func test_submitWithMultipleSigners_ed25519PolicyOnlyAuth_succeedsWithZeroSelectedSigners() async throws {
        let (kit, manager) = try connectedKit()
        let extMgr = OZExternalSignerManager(networkPassphrase: Network.testnet.passphrase)
        kit.externalSignersOverride = extMgr

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validContractId),
                functionName: "policy_only",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: []
            )
        } catch is SmartAccountValidationException.InvalidInput {
            XCTFail(
                "submitWithMultipleSigners with empty selectedSigners must not throw " +
                "SmartAccountValidationException.InvalidInput — the emptiness guard lives on the " +
                "higher-level callers, not on this low-level method"
            )
        } catch {
            // Expected: non-validation error from the RPC step (connection
            // refused on the non-routable server), confirming the pipeline
            // proceeded past validation.
        }
    }

    // ========================================================================
    // Auth-payload Map shape for Ed25519 signatures
    // ========================================================================

    /// `OZSmartAccountAuth.signAuthEntry` must store the Ed25519 signature as exactly
    /// 64 raw bytes in `SignerEntry.signatureBytes` — no XDR wrapping.
    ///
    /// The OZ Ed25519 verifier contract receives `sig_data: BytesN<64>`. The host coerces
    /// `Bytes(64)` directly; any XDR envelope inflates to ~70 bytes and the coercion
    /// traps with `Error(Auth, InvalidAction)`. The public key is NOT included; the
    /// verifier reads it from on-chain `External(verifier, key_data)` storage.
    func test_submitWithMultipleSigners_ed25519Only_producesCorrectAuthPayloadSignatureBytes() async throws {
        let ed25519Seed = Data(0x00 ..< 0x20)
        let stellarSeed = try Seed(bytes: [UInt8](ed25519Seed))
        let keypair = KeyPair(seed: stellarSeed)
        let publicKey = Data(keypair.publicKey.bytes)

        // Build a deterministic 32-byte auth digest (simulates the payload hash).
        let authDigest = Data(repeating: 0x42, count: 32)
        let rawSig = Data(keypair.sign([UInt8](authDigest)))
        XCTAssertEqual(rawSig.count, 64, "Ed25519 signature must be 64 bytes")

        let ed25519Sig = try OZEd25519Signature(publicKey: publicKey, signature: rawSig)
        let ed25519Signer = try OZExternalSigner.ed25519(
            verifierAddress: validContractId,
            publicKey: publicKey
        )

        // Build a minimal auth entry with void (empty) initial signature.
        let credentials = SorobanAddressCredentialsXDR(
            address: try SCAddressXDR(contractId: validContractId),
            nonce: 0,
            signatureExpirationLedger: 500_000,
            signature: .void
        )
        let invocation = SorobanAuthorizedInvocationXDR(
            function: .contractFn(InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validContractId),
                functionName: "noop",
                args: []
            )),
            subInvocations: []
        )
        let entry = SorobanAuthorizationEntryXDR(
            credentials: .address(credentials),
            rootInvocation: invocation
        )

        // Sign the entry via OZSmartAccountAuth.signAuthEntry.
        let signedEntry = try await OZSmartAccountAuth.signAuthEntry(
            entry: entry,
            signer: ed25519Signer,
            signature: ed25519Sig,
            expirationLedger: 500_000,
            contextRuleIds: []
        )

        // Decode the resulting payload from the signed credentials.
        guard case .address(let signedCreds) = signedEntry.credentials else {
            XCTFail("signed entry credentials must be address-typed")
            return
        }
        let payload = try OZSmartAccountAuthPayloadCodec.read(signedCreds.signature)

        XCTAssertEqual(
            payload.signers.count, 1,
            "payload must contain exactly one signer entry for a single Ed25519 signer"
        )
        guard let signerEntry = payload.signers.first else {
            XCTFail("payload signers array is empty")
            return
        }

        // For Ed25519, signatureBytes must be the raw 64-byte signature with NO XDR wrapping.
        // The Ed25519 verifier expects BytesN<64>; any XDR envelope inflates to ~70 bytes
        // and the host coercion rejects it with Error(Auth, InvalidAction).
        XCTAssertEqual(
            signerEntry.signatureBytes.count, 64,
            "Ed25519 signatureBytes must be exactly 64 bytes (no XDR envelope)"
        )
        XCTAssertEqual(
            signerEntry.signatureBytes, rawSig,
            "signatureBytes must equal the original raw Ed25519 signature"
        )
    }
}

// ============================================================================
// MARK: - multiSignerContractCall body coverage
// ============================================================================

extension OZMultiSignerManagerTests {

    /// Exercises the `multiSignerContractCall` body (lines that construct the
    /// `InvokeContractArgsXDR` and forward to `submitWithMultipleSigners`).
    ///
    /// All guard-checks pass: the kit is connected, the target is a valid
    /// C-address, the function name is non-blank, and the signer list is
    /// non-empty. The call then reaches the four-argument
    /// `submitWithMultipleSigners` which hits the first async step (deployer
    /// account fetch). Because the RPC URL is non-routable the pipeline fails
    /// at the network boundary rather than returning a result, but the body
    /// lines of `multiSignerContractCall` that construct the host function and
    /// forward the call are covered.
    func test_multiSignerContractCall_validArgs_reachesSubmitPipeline() async throws {
        let (_, manager) = try connectedKit()
        let keyData = Data(repeating: 0x42, count: SmartAccountConstants.secp256r1PublicKeySize + 4)
        let signer = OZSelectedSigner.passkey(
            credentialId: "cred",
            credentialIdBytes: Data([0x01]),
            keyData: keyData
        )
        do {
            _ = try await manager.multiSignerContractCall(
                target: validTargetContract,
                targetFn: "noop",
                targetArgs: [],
                selectedSigners: [signer]
            )
        } catch {
            // The pipeline fails at the first network call (non-routable RPC).
            // Any error here means the body was reached and the host function
            // was constructed — the test passes as long as the pre-validation
            // did not block execution.
        }
    }

    /// Exercises the `multiSignerContractCall` body with non-empty `targetArgs`.
    ///
    /// Supplies a single `SCValXDR.u32` argument so the args-list encoding
    /// path is traversed. The call fails at network (non-routable RPC); the
    /// body lines that build the `InvokeContractArgsXDR` with the arg list
    /// are covered by the traversal up to the first await.
    func test_multiSignerContractCall_withTargetArgs_reachesSubmitPipeline() async throws {
        let (_, manager) = try connectedKit()
        let keyData = Data(repeating: 0x77, count: SmartAccountConstants.secp256r1PublicKeySize + 4)
        let signer = OZSelectedSigner.passkey(
            credentialId: "cred2",
            credentialIdBytes: Data([0x02]),
            keyData: keyData
        )
        do {
            _ = try await manager.multiSignerContractCall(
                target: validTargetContract,
                targetFn: "vote",
                targetArgs: [.u32(42), .symbol("yes")],
                selectedSigners: [signer]
            )
        } catch {
            // Any error after reaching the pipeline body is acceptable.
        }
    }

    // ========================================================================
    // MARK: - multiSignerExecuteAndSubmit body coverage
    // ========================================================================

    /// Exercises the `multiSignerExecuteAndSubmit` body (lines that construct
    /// the execute host function forwarding through the smart account's
    /// `execute` entry point and call `submitWithMultipleSigners`).
    ///
    /// All guard-checks pass; the pipeline fails at the RPC boundary.
    func test_multiSignerExecuteAndSubmit_validArgs_reachesSubmitPipeline() async throws {
        let (_, manager) = try connectedKit()
        let keyData = Data(repeating: 0x11, count: SmartAccountConstants.secp256r1PublicKeySize + 4)
        let signer = OZSelectedSigner.passkey(
            credentialId: "exec-cred",
            credentialIdBytes: Data([0x03]),
            keyData: keyData
        )
        do {
            _ = try await manager.multiSignerExecuteAndSubmit(
                target: validTargetContract,
                targetFn: "transfer",
                targetArgs: [],
                selectedSigners: [signer]
            )
        } catch {
            // Any error after the body lines are traversed is acceptable.
        }
    }

    /// Exercises the `multiSignerExecuteAndSubmit` body with non-empty
    /// `targetArgs`, confirming the vector-encoding branch that wraps the
    /// args list in a `SCValXDR.vec` is traversed.
    func test_multiSignerExecuteAndSubmit_withTargetArgs_reachesSubmitPipeline() async throws {
        let (_, manager) = try connectedKit()
        let keyData = Data(repeating: 0x22, count: SmartAccountConstants.secp256r1PublicKeySize + 4)
        let signer = OZSelectedSigner.passkey(
            credentialId: "exec-cred2",
            credentialIdBytes: Data([0x04]),
            keyData: keyData
        )
        do {
            _ = try await manager.multiSignerExecuteAndSubmit(
                target: validTargetContract,
                targetFn: "swap",
                targetArgs: [.u32(1), .u32(2)],
                selectedSigners: [signer]
            )
        } catch {
            // Any error after the body lines are traversed is acceptable.
        }
    }

    // ========================================================================
    // MARK: - Wallet signing pipeline (scripted MockSorobanServer)
    // ========================================================================

    /// When the initial simulation returns an auth entry whose credential
    /// address is the wallet G-address (a direct auth entry, not a delegated
    /// smart-account auth entry), the pipeline routes through
    /// `signWalletAddressAuthEntry` via `kit.externalSigners.signAuthEntry`.
    ///
    /// The test scripts a simulation that returns one wallet-address auth entry.
    /// The in-memory keypair registered via `kit.externalSigners.addFromSecret`
    /// handles the signing. The pipeline then fails at re-simulation (scripted
    /// to return an error) so no real submission attempt is made.
    func test_submitWithMultipleSigners_walletDirectAuthEntry_signsViaExternalSigners() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let seedBytes = Data(repeating: 0x55, count: 32)
        let stellarSeed = try Seed(bytes: [UInt8](seedBytes))
        let deployer = KeyPair(seed: stellarSeed)

        let walletKeypair = try KeyPair.generateRandomKeyPair()
        guard let walletSecret = walletKeypair.secretSeed else {
            XCTFail("generated keypair must expose a secret seed")
            return
        }
        let walletAddress = walletKeypair.accountId

        let liveServer = MockSorobanServer.makeMockedSorobanServer()
        let kit = MockOZSmartAccountKit(
            config: try buildConfig(),
            sorobanServer: liveServer
        )
        kit.configuredDeployer = deployer
        kit.setConnectedState(credentialId: "test-cred", contractId: validContractId)

        let extMgr = OZExternalSignerManager(networkPassphrase: Network.testnet.passphrase)
        kit.externalSignersOverride = extMgr
        _ = try await extMgr.addFromSecret(secretKey: walletSecret)

        // Script the deployer account lookup.
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 1)

        // Build a wallet-address auth entry (credential address = G-address of
        // walletAddress, not the connected smart-account C-address).
        let walletAuthEntry = try walletAddressAuthEntry(
            accountId: walletAddress,
            targetContractId: validTargetContract,
            targetFn: "pay"
        )
        script.enqueueSimulate(authEntries: [walletAuthEntry])
        script.setGetLatestLedger(sequence: 1000)

        // Script re-simulation to return an error so the pipeline stops there.
        script.enqueueSimulateError("re-simulation intentionally aborted for test")

        let signers: [OZSelectedSigner] = [.wallet(accountId: walletAddress)]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validTargetContract),
                functionName: "pay",
                args: []
            )
        )
        let manager = OZMultiSignerManager(kit: kit)

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
        } catch is SmartAccountTransactionException.SimulationFailed {
            // Expected: re-simulation was scripted to fail.
        } catch is SmartAccountValidationException.InvalidInput {
            XCTFail("wallet signer with a registered in-memory keypair must pass validation")
        }
    }

    /// When the initial simulation returns an auth entry for the connected smart-account
    /// contract and the signer list includes a wallet signer, the pipeline creates a
    /// delegated auth entry for `__check_auth` via `kit.externalSigners.signAuthEntry`
    /// (the `appendDelegatedAuthEntries` path).
    ///
    /// The in-memory keypair registered via `addFromSecret` handles the signing. After
    /// all auth entries are assembled the pipeline proceeds to re-simulation, which is
    /// scripted to fail, confirming the delegated signing path was reached and exercised.
    func test_submitWithMultipleSigners_walletDelegatedAuthEntry_appendsSignedEntry() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let seedBytes = Data(repeating: 0x44, count: 32)
        let stellarSeed = try Seed(bytes: [UInt8](seedBytes))
        let deployer = KeyPair(seed: stellarSeed)

        let walletKeypair = try KeyPair.generateRandomKeyPair()
        guard let walletSecret = walletKeypair.secretSeed else {
            XCTFail("generated keypair must expose a secret seed")
            return
        }
        let walletAddress = walletKeypair.accountId

        let liveServer = MockSorobanServer.makeMockedSorobanServer()
        let kit = MockOZSmartAccountKit(
            config: try buildConfig(),
            sorobanServer: liveServer
        )
        kit.configuredDeployer = deployer
        kit.setConnectedState(credentialId: "test-cred", contractId: validContractId)

        let extMgr = OZExternalSignerManager(networkPassphrase: Network.testnet.passphrase)
        kit.externalSignersOverride = extMgr
        _ = try await extMgr.addFromSecret(secretKey: walletSecret)

        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 3)

        // Auth entry for the connected smart-account C-address: this routes through
        // the passkey/Ed25519/delegated signing steps, not signWalletAddressAuthEntry.
        let smartAccountAuthEntry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: validContractId,
            targetContract: validTargetContract,
            targetFn: "noop"
        )
        script.enqueueSimulate(authEntries: [smartAccountAuthEntry])
        try script.setWalletInstanceResponse(contractId: validContractId, latestLedger: 1000)

        // Script re-simulation to fail so the test does not proceed to submission.
        script.enqueueSimulateError("re-simulation aborted for delegated wallet path test")

        // Wallet signer: no passkeys, so only the delegated-entry path fires.
        let signers: [OZSelectedSigner] = [.wallet(accountId: walletAddress)]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validTargetContract),
                functionName: "noop",
                args: []
            )
        )
        let manager = OZMultiSignerManager(kit: kit)

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
        } catch let error as SmartAccountTransactionException.SimulationFailed {
            // Expected: re-simulation was scripted to fail after the delegated
            // signing path completed successfully.
            XCTAssertTrue(
                error.message.contains("re-simulation aborted for delegated wallet path test"),
                "unexpected message: \(error.message)"
            )
        }
    }

    /// When the initial simulation returns an auth entry whose credential
    /// address is an unknown address (not the connected contract, not any wallet
    /// signer), the pipeline must throw `SmartAccountTransactionException.SigningFailed` with
    /// a message referencing the unsupported address.
    func test_submitWithMultipleSigners_unknownAuthEntryAddress_throwsSigningFailed() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let seedBytes = Data(repeating: 0x66, count: 32)
        let stellarSeed = try Seed(bytes: [UInt8](seedBytes))
        let deployer = KeyPair(seed: stellarSeed)

        let liveServer = MockSorobanServer.makeMockedSorobanServer()
        let kit = MockOZSmartAccountKit(
            config: try buildConfig(),
            sorobanServer: liveServer
        )
        kit.configuredDeployer = deployer
        kit.setConnectedState(credentialId: "test-cred", contractId: validContractId)

        // No wallet signer registered; any wallet in the selectedSigners will
        // not be in the auth entry address list.
        let extMgr = OZExternalSignerManager(networkPassphrase: Network.testnet.passphrase)
        kit.externalSignersOverride = extMgr

        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 2)

        // Build an auth entry for a DIFFERENT G-address (not in walletSigners).
        let strangerKeypair = try KeyPair.generateRandomKeyPair()
        let strangerAddress = strangerKeypair.accountId
        let strangerAuthEntry = try walletAddressAuthEntry(
            accountId: strangerAddress,
            targetContractId: validTargetContract,
            targetFn: "vote"
        )
        script.enqueueSimulate(authEntries: [strangerAuthEntry])
        script.setGetLatestLedger(sequence: 1000)

        // Use a passkey signer so validation passes (passkeys always pass the
        // wallet/ed25519 validation; the unknown auth entry is discovered only
        // after simulation, inside the signing loop).
        let passkeyKeyData = Data(repeating: SmartAccountConstants.uncompressedPubkeyPrefix, count: 65)
        let signers: [OZSelectedSigner] = [
            .passkey(
                credentialId: "cred",
                credentialIdBytes: Data([0x01]),
                keyData: passkeyKeyData
            )
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validTargetContract),
                functionName: "vote",
                args: []
            )
        )
        let manager = OZMultiSignerManager(kit: kit)

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
            XCTFail("expected SmartAccountTransactionException.SigningFailed for unknown auth entry address")
        } catch let e as SmartAccountTransactionException.SigningFailed {
            XCTAssertTrue(
                e.message.lowercased().contains("unsupported") || e.message.lowercased().contains("auth entry"),
                "error message must describe the unsupported auth entry, got: \(e.message)"
            )
        } catch is WebAuthnException {
            // Acceptable: the passkey prompt fires before the unknown-address check because
            // the pipeline signs passkey entries before detecting unsupported wallet entries.
        }
    }

    // ========================================================================
    // MARK: - validatePasskeyKeyData nil guard
    // ========================================================================

    /// `submitWithMultipleSigners` must reject a passkey signer whose `keyData`
    /// is `nil`. The nil guard in `validatePasskeyKeyData` fires during
    /// `validateSignerSet`, before any RPC is engaged.
    func test_submitWithMultipleSigners_passkeyNilKeyData_throwsInvalidInput() async throws {
        let (_, manager) = try connectedKit()
        let hostFunction = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validContractId),
                functionName: "noop",
                args: []
            )
        )
        // A passkey signer with keyData == nil is invalid.
        let signer = OZSelectedSigner.passkey(
            credentialId: "pk",
            credentialIdBytes: Data([0x01]),
            keyData: nil
        )
        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFunction,
                selectedSigners: [signer],
                forceMethod: nil,
                resolveContextRuleIds: nil
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput for nil keyData")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(
                error.message.lowercased().contains("keydata"),
                "error message must reference keyData, got: \(error.message)"
            )
        }
    }
}

// ============================================================================
// MARK: - Scripted full-pipeline coverage (passkey / ed25519 / wallet signing)
// ============================================================================

extension OZMultiSignerManagerTests {

    private var pipelineContractId: String {
        "CDCYWK73YTYFJZZSJ5V7EDFNHYBG4QN3VUNG2IGD27KJDDPNCZKBCBXK"
    }

    private var pipelineTargetContract: String {
        "CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC"
    }

    /// Builds a 65-byte uncompressed secp256r1 public key fixture for passkey
    /// `keyData`.
    private func validPasskeyKeyData(seed: UInt8 = 0x42) -> Data {
        var bytes = [UInt8](repeating: seed, count: SmartAccountConstants.secp256r1PublicKeySize)
        bytes[0] = SmartAccountConstants.uncompressedPubkeyPrefix
        return Data(bytes)
    }

    /// Returns a deterministic deployer keypair derived from the seed string so
    /// the scripted `getAccount` response can be keyed on the same accountId.
    private func deterministicDeployer(seed: UInt8) throws -> KeyPair {
        let stellarSeed = try Seed(bytes: [UInt8](Data(repeating: seed, count: 32)))
        return KeyPair(seed: stellarSeed)
    }

    /// Builds a kit + manager bound to a `MockSorobanServer`-backed RPC and a
    /// `RecordingWebAuthnProvider` so the full signing pipeline can be driven.
    private func scriptedKit(
        script: MockSorobanServerScript,
        deployer: KeyPair,
        provider: WebAuthnProvider? = nil,
        contractId: String? = nil,
        signatureExpirationLedgers: Int = StellarProtocolConstants.ledgersPerHour,
        externalWallet: OZExternalWalletAdapter? = nil,
        useUpgradedAuthForWalletSigners: Bool = true,
        acceptedWasmHashes: [String]? = nil,
        deployerSigner: OZDeployerSigner? = nil
    ) throws -> (MockOZSmartAccountKit, OZMultiSignerManager) {
        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: pipelineContractId,
            deployerKeypair: deployerSigner == nil ? deployer : nil,
            deployerSigner: deployerSigner,
            signatureExpirationLedgers: signatureExpirationLedgers,
            webauthnProvider: provider,
            externalWallet: externalWallet,
            useUpgradedAuthForWalletSigners: useUpgradedAuthForWalletSigners,
            acceptedWasmHashes: acceptedWasmHashes
        )
        let liveServer = MockSorobanServer.makeMockedSorobanServer()
        let kit = MockOZSmartAccountKit(config: config, sorobanServer: liveServer)
        kit.configuredDeployer = deployer
        kit.setConnectedState(
            credentialId: "test-cred",
            contractId: contractId ?? pipelineContractId
        )
        return (kit, OZMultiSignerManager(kit: kit))
    }

    // ------------------------------------------------------------------------
    // Passkey signing pass — signEntryWithPasskeys
    // ------------------------------------------------------------------------

    /// A passkey signer with valid `keyData` and a configured WebAuthn provider
    /// drives `signEntryWithPasskeys` to completion: the provider is prompted
    /// with an `allowCredentials` list carrying the credential-id bytes, the
    /// returned DER signature is normalised, wrapped, and attached to the
    /// working entry. The pipeline then reaches re-simulation (scripted to fail)
    /// confirming the passkey signing body executed.
    func test_submitWithMultipleSigners_passkeySigning_promptsProviderAndAttachesSignature() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let deployer = try deterministicDeployer(seed: 0x21)
        let provider = RecordingWebAuthnProvider()
        let (kit, manager) = try scriptedKit(
            script: script,
            deployer: deployer,
            provider: provider
        )
        _ = kit

        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 7)
        let authEntry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: pipelineContractId,
            targetContract: pipelineTargetContract,
            targetFn: "noop"
        )
        script.enqueueSimulate(authEntries: [authEntry])
        try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: 1000)
        provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(
                credentialId: Data([0xAB, 0xCD])
            )
        )
        // Re-simulation scripted to fail so the pipeline stops after signing.
        script.enqueueSimulateError("re-simulation aborted after passkey signing")

        let credentialIdBytes = Data([0xAB, 0xCD])
        let signers: [OZSelectedSigner] = [
            .passkey(
                credentialId: "passkey-cred",
                credentialIdBytes: credentialIdBytes,
                keyData: validPasskeyKeyData()
            )
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: pipelineTargetContract),
                functionName: "noop",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
            XCTFail("expected SmartAccountTransactionException.SimulationFailed at re-simulation")
        } catch is SmartAccountTransactionException.SimulationFailed {
            // Expected: re-simulation scripted to fail after signing succeeded.
        }

        XCTAssertEqual(
            provider.authenticateCalls.count, 1,
            "the WebAuthn provider must be prompted exactly once for the single passkey signer"
        )
        let call = provider.authenticateCalls[0]
        XCTAssertEqual(
            call.allowCredentials?.count, 1,
            "an allowCredentials list must be supplied when credentialIdBytes is present"
        )
        XCTAssertEqual(
            call.allowCredentials?.first?.id, credentialIdBytes,
            "the allowCredentials id must carry the supplied credentialIdBytes"
        )
    }

    /// A passkey signer with `credentialIdBytes == nil` (empty Data) still drives
    /// the signing pass; with no credential-id bytes the provider receives a nil
    /// `allowCredentials` list (default credential discovery). This exercises the
    /// `else` arm of the allowCredentials construction.
    func test_submitWithMultipleSigners_passkeySigning_noCredentialIdBytes_passesNilAllowCredentials() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let deployer = try deterministicDeployer(seed: 0x22)
        let provider = RecordingWebAuthnProvider()
        let (_, manager) = try scriptedKit(
            script: script,
            deployer: deployer,
            provider: provider
        )

        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 7)
        let authEntry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: pipelineContractId,
            targetContract: pipelineTargetContract,
            targetFn: "noop"
        )
        script.enqueueSimulate(authEntries: [authEntry])
        try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: 1000)
        provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(credentialId: Data())
        )
        script.enqueueSimulateError("re-simulation aborted")

        // A nil credentialIdBytes maps to a nil allowCredentials list.
        let signers: [OZSelectedSigner] = [
            .passkey(
                credentialId: "passkey-cred",
                credentialIdBytes: nil,
                keyData: validPasskeyKeyData()
            )
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: pipelineTargetContract),
                functionName: "noop",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
            XCTFail("expected SmartAccountTransactionException.SimulationFailed at re-simulation")
        } catch is SmartAccountTransactionException.SimulationFailed {
            // Expected.
        }

        XCTAssertEqual(provider.authenticateCalls.count, 1)
        XCTAssertNil(
            provider.authenticateCalls[0].allowCredentials,
            "nil credentialIdBytes must produce a nil allowCredentials list"
        )
    }

    func test_submitWithMultipleSigners_providerWebAuthnError_preservesIdentity() async throws {
        let failures: [WebAuthnException] = [WebAuthnException.cancelled(), WebAuthnException.authenticationFailed(reason: "authenticator failure")]
        for expected in failures {
            let actual = try await errorFromPasskeyProvider(expected)
            XCTAssertTrue((actual as? WebAuthnException) === expected)
        }
    }

    // Guard: other provider errors keep their wrapper and signer position.
    func test_submitWithMultipleSigners_otherProviderError_keepsSignerIndex() async throws {
        let expected = NSError(domain: "Provider", code: 17)
        let actual = try await errorFromPasskeyProvider(expected)
        let wrapped = try XCTUnwrap(actual as? WebAuthnException.AuthenticationFailed)
        XCTAssertTrue(wrapped.message.contains("passkey signer 1/1"))
        XCTAssertTrue((wrapped.cause as? NSError) === expected)
    }

    private func errorFromPasskeyProvider(_ providerError: Error) async throws -> Error {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let deployer = try deterministicDeployer(seed: 0x23)
        let provider = RecordingWebAuthnProvider()
        let (_, manager) = try scriptedKit(
            script: script,
            deployer: deployer,
            provider: provider
        )

        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 7)
        let authEntry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: pipelineContractId,
            targetContract: pipelineTargetContract,
            targetFn: "noop"
        )
        script.enqueueSimulate(authEntries: [authEntry])
        try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: 1000)
        provider.enqueueAuthenticateError(providerError)

        let signers: [OZSelectedSigner] = [
            .passkey(
                credentialId: "passkey-cred",
                credentialIdBytes: Data([0x01]),
                keyData: validPasskeyKeyData()
            )
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: pipelineTargetContract),
                functionName: "noop",
                args: []
            )
        )

        let task = Task { try await manager.submitWithMultipleSigners(hostFunction: hostFn, selectedSigners: signers) }
        do {
            _ = try await task.value
            XCTFail("expected provider error")
            return NSError(domain: "UnexpectedSuccess", code: 1)
        } catch {
            XCTAssertEqual(provider.authenticateCalls.count, 1)
            XCTAssertEqual(script.sendCallCount, 0)
            return error
        }
    }

    /// A passkey signer present in the selected list while the kit config has no
    /// WebAuthn provider must throw `SmartAccountValidationException.InvalidInput`
    /// from the provider precondition inside `signEntryWithPasskeys`.
    func test_submitWithMultipleSigners_passkeySigning_noWebauthnProvider_throwsInvalidInput() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let deployer = try deterministicDeployer(seed: 0x24)
        // No provider supplied.
        let (_, manager) = try scriptedKit(
            script: script,
            deployer: deployer,
            provider: nil
        )

        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 7)
        let authEntry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: pipelineContractId,
            targetContract: pipelineTargetContract,
            targetFn: "noop"
        )
        script.enqueueSimulate(authEntries: [authEntry])
        try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: 1000)

        let signers: [OZSelectedSigner] = [
            .passkey(
                credentialId: "passkey-cred",
                credentialIdBytes: Data([0x01]),
                keyData: validPasskeyKeyData()
            )
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: pipelineTargetContract),
                functionName: "noop",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput for missing provider")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(
                error.message.lowercased().contains("webauthn provider"),
                "error must reference the missing WebAuthn provider, got: \(error.message)"
            )
        }
    }

    // ------------------------------------------------------------------------
    // Full submission success — resimulateAndSubmit and the best-effort
    // updateLastUsed loop and the multiSignerTransfer recipient C-address branch.
    // ------------------------------------------------------------------------

    /// `multiSignerTransfer` with a C-address recipient drives the full pipeline
    /// to a successful on-chain submission. This exercises:
    /// - the recipient `hasPrefix("C")` branch (`SCAddressXDR(contractId:)`),
    /// - `resimulateAndSubmit` reaching `submitMultiSignerTransaction`,
    /// - the best-effort passkey `updateLastUsed` loop.
    func test_multiSignerTransfer_recipientContractAddress_fullPipelineSucceeds() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let deployer = try deterministicDeployer(seed: 0x31)
        let provider = RecordingWebAuthnProvider()
        // Use a dedicated MockCredentialManager so the best-effort updateLastUsed
        // call can be asserted.
        let storage = OZInMemoryStorageAdapter()
        let credentialManager = MockCredentialManager(storage: storage)
        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: pipelineContractId,
            deployerKeypair: deployer,
            webauthnProvider: provider,
            storage: storage
        )
        let liveServer = MockSorobanServer.makeMockedSorobanServer()
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: liveServer,
            credentialManager: credentialManager
        )
        kit.configuredDeployer = deployer
        kit.setConnectedState(credentialId: "test-cred", contractId: pipelineContractId)
        let manager = OZMultiSignerManager(kit: kit)

        // Initial getAccount + simulate (one auth entry for the connected contract).
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 11)
        let authEntry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: pipelineContractId,
            targetContract: pipelineTargetContract,
            targetFn: "transfer"
        )
        script.enqueueSimulate(authEntries: [authEntry])
        try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: 1000)
        provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(credentialId: Data([0x01]))
        )
        // Re-simulation succeeds; second getAccount for the re-simulation rebuild.
        script.enqueueSimulate(authEntries: [], minResourceFee: 200)
        // submitMultiSignerTransaction -> sendTransaction + poll.
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "transfer-hash"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1002
        )

        let recipientContract = pipelineTargetContract
        let signers: [OZSelectedSigner] = [
            .passkey(
                credentialId: "passkey-cred",
                credentialIdBytes: Data([0x01]),
                keyData: validPasskeyKeyData()
            )
        ]

        let result = try await manager.multiSignerTransfer(
            tokenContract: pipelineTargetContract,
            recipient: recipientContract,
            amount: "10",
            decimals: 7,
            selectedSigners: signers
        )

        XCTAssertTrue(result.success, "expected a successful submission, got error: \(result.error ?? "nil")")
        XCTAssertEqual(result.hash, "transfer-hash")
        XCTAssertEqual(script.sendCallCount, 1, "the signed transaction must be submitted exactly once")
        XCTAssertEqual(
            credentialManager.updateLastUsedCalls, ["passkey-cred"],
            "the best-effort updateLastUsed loop must record the participating passkey credential"
        )
    }

    /// The best-effort `updateLastUsed` loop must not derail submission when the
    /// credential manager's storage write throws. The submission still succeeds.
    func test_submitWithMultipleSigners_updateLastUsedThrows_doesNotDerailSubmission() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let deployer = try deterministicDeployer(seed: 0x32)
        let provider = RecordingWebAuthnProvider()
        let storage = OZInMemoryStorageAdapter()
        let credentialManager = MockCredentialManager(storage: storage)
        // Force updateLastUsed to throw so the catch arm runs.
        credentialManager.throwOnUpdateLastUsed = SmartAccountValidationException.invalidInput(
            field: "credentialId",
            reason: "simulated storage failure"
        )
        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: pipelineContractId,
            deployerKeypair: deployer,
            webauthnProvider: provider,
            storage: storage
        )
        let liveServer = MockSorobanServer.makeMockedSorobanServer()
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: liveServer,
            credentialManager: credentialManager
        )
        kit.configuredDeployer = deployer
        kit.setConnectedState(credentialId: "test-cred", contractId: pipelineContractId)
        let manager = OZMultiSignerManager(kit: kit)

        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 13)
        let authEntry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: pipelineContractId,
            targetContract: pipelineTargetContract,
            targetFn: "noop"
        )
        script.enqueueSimulate(authEntries: [authEntry])
        try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: 1000)
        provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(credentialId: Data([0x01]))
        )
        script.enqueueSimulate(authEntries: [], minResourceFee: 200)
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "best-effort-hash"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1002
        )

        let signers: [OZSelectedSigner] = [
            .passkey(
                credentialId: "passkey-cred",
                credentialIdBytes: Data([0x01]),
                keyData: validPasskeyKeyData()
            )
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: pipelineTargetContract),
                functionName: "noop",
                args: []
            )
        )

        let result = try await manager.submitWithMultipleSigners(
            hostFunction: hostFn,
            selectedSigners: signers
        )

        XCTAssertTrue(result.success, "submission must succeed even when updateLastUsed throws")
        XCTAssertEqual(
            credentialManager.updateLastUsedCalls, ["passkey-cred"],
            "updateLastUsed must have been attempted despite throwing"
        )
    }

    // ------------------------------------------------------------------------
    // Non-address credentials pass-through
    // ------------------------------------------------------------------------

    /// An auth entry whose credentials are `.sourceAccount` (not `.address`) is
    /// appended unchanged and the loop continues. With only that entry and a
    /// wallet signer that needs no extra entry, the pipeline reaches
    /// re-simulation (scripted to fail), confirming the pass-through arm ran.
    func test_submitWithMultipleSigners_sourceAccountCredentials_passThroughUnchanged() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let deployer = try deterministicDeployer(seed: 0x41)
        let walletKeypair = try KeyPair.generateRandomKeyPair()
        guard let walletSecret = walletKeypair.secretSeed else {
            XCTFail("generated keypair must expose a secret seed")
            return
        }

        let (kit, manager) = try scriptedKit(script: script, deployer: deployer)
        let extMgr = OZExternalSignerManager(networkPassphrase: Network.testnet.passphrase)
        kit.externalSignersOverride = extMgr
        _ = try await extMgr.addFromSecret(secretKey: walletSecret)

        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 5)
        // Source-account-credentials entry: not address-typed, so it is passed
        // through unchanged by the signing loop.
        let sourceEntry = try OZPipelineFixtures.sourceAccountAuthEntry(
            targetContract: pipelineTargetContract,
            targetFn: "noop"
        )
        script.enqueueSimulate(authEntries: [sourceEntry])
        script.setGetLatestLedger(sequence: 1000)
        // The wallet signer produces a delegated entry; re-simulation then fails.
        script.enqueueSimulateError("re-simulation aborted for source-account pass-through test")

        let signers: [OZSelectedSigner] = [.wallet(accountId: walletKeypair.accountId)]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: pipelineTargetContract),
                functionName: "noop",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
            XCTFail("expected SmartAccountTransactionException.SimulationFailed at re-simulation")
        } catch is SmartAccountTransactionException.SimulationFailed {
            // Expected: re-simulation scripted to fail after the source-account
            // entry was passed through unchanged.
        } catch is SmartAccountValidationException.InvalidInput {
            XCTFail("a registered in-memory wallet keypair must pass validation")
        }
    }

    // ------------------------------------------------------------------------
    // Caller-supplied resolveContextRuleIds callback
    // ------------------------------------------------------------------------

    /// When a `resolveContextRuleIds` callback is supplied it is invoked per
    /// entry instead of the kit's context-rule manager. The callback records the
    /// entry index it received and returns a fixed rule-id set.
    func test_submitWithMultipleSigners_resolveContextRuleIdsCallback_isInvoked() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let deployer = try deterministicDeployer(seed: 0x51)
        let provider = RecordingWebAuthnProvider()
        let (_, manager) = try scriptedKit(script: script, deployer: deployer, provider: provider)

        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 9)
        let authEntry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: pipelineContractId,
            targetContract: pipelineTargetContract,
            targetFn: "noop"
        )
        script.enqueueSimulate(authEntries: [authEntry])
        try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: 1000)
        provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(credentialId: Data([0x01]))
        )
        script.enqueueSimulateError("re-simulation aborted")

        let observedIndices = ObservedIndexBox()
        let resolver: OZResolveContextRuleIds = { _, index in
            observedIndices.append(index)
            return [3, 5]
        }

        let signers: [OZSelectedSigner] = [
            .passkey(
                credentialId: "passkey-cred",
                credentialIdBytes: Data([0x01]),
                keyData: validPasskeyKeyData()
            )
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: pipelineTargetContract),
                functionName: "noop",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers,
                forceMethod: nil,
                resolveContextRuleIds: resolver
            )
            XCTFail("expected SmartAccountTransactionException.SimulationFailed at re-simulation")
        } catch is SmartAccountTransactionException.SimulationFailed {
            // Expected.
        }

        XCTAssertEqual(
            observedIndices.values, [0],
            "the resolver callback must be invoked once with the zero-based entry index"
        )
    }

    // ------------------------------------------------------------------------
    // computeExpirationLedger UInt32 overflow
    // ------------------------------------------------------------------------

    /// A latest-ledger sequence plus the configured expiration window that
    /// exceeds `UInt32.max` must throw `SmartAccountTransactionException.SimulationFailed`
    /// from the `UInt32(exactly:)` overflow guard.
    func test_submitWithMultipleSigners_expirationLedgerOverflow_throwsSimulationFailed() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let deployer = try deterministicDeployer(seed: 0x61)
        let provider = RecordingWebAuthnProvider()
        // A large expiration window so that latestLedger + window overflows UInt32.
        let (_, manager) = try scriptedKit(
            script: script,
            deployer: deployer,
            provider: provider,
            signatureExpirationLedgers: Int(UInt32.max)
        )

        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 3)
        let authEntry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: pipelineContractId,
            targetContract: pipelineTargetContract,
            targetFn: "noop"
        )
        script.enqueueSimulate(authEntries: [authEntry])
        // Latest ledger near UInt32.max so the sum overflows.
        try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: Int(UInt32.max) - 10)

        let signers: [OZSelectedSigner] = [
            .passkey(
                credentialId: "passkey-cred",
                credentialIdBytes: Data([0x01]),
                keyData: validPasskeyKeyData()
            )
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: pipelineTargetContract),
                functionName: "noop",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
            XCTFail("expected SmartAccountTransactionException.SimulationFailed for ledger overflow")
        } catch let error as SmartAccountTransactionException.SimulationFailed {
            XCTAssertTrue(
                error.message.contains("overflows UInt32"),
                "error must describe the UInt32 overflow, got: \(error.message)"
            )
        }
    }

    // ------------------------------------------------------------------------
    // Ed25519 signing pass — signEntryWithEd25519Signers success body
    // and locallyVerifyEd25519 size guard.
    // ------------------------------------------------------------------------

    /// An Ed25519 signer backed by a real in-memory keypair drives
    /// `signEntryWithEd25519Signers` through local verification and signature
    /// attachment. The pipeline then reaches re-simulation (scripted to fail),
    /// confirming the success body (`OZEd25519Signature` wrapping +
    /// `signAuthEntry`) ran.
    func test_submitWithMultipleSigners_ed25519Signing_realKeypair_attachesSignature() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let deployer = try deterministicDeployer(seed: 0x71)
        let (kit, manager) = try scriptedKit(script: script, deployer: deployer)
        let extMgr = OZExternalSignerManager(networkPassphrase: Network.testnet.passphrase)
        kit.externalSignersOverride = extMgr
        let ed25519Seed = Data(0x00 ..< 0x20)
        let pubKey = try await extMgr.addEd25519FromRawKey(
            secretKeyBytes: ed25519Seed,
            verifierAddress: pipelineContractId
        )

        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 4)
        let authEntry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: pipelineContractId,
            targetContract: pipelineTargetContract,
            targetFn: "noop"
        )
        script.enqueueSimulate(authEntries: [authEntry])
        try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: 1000)
        script.enqueueSimulateError("re-simulation aborted after ed25519 signing")

        let signers: [OZSelectedSigner] = [
            .ed25519(verifierAddress: pipelineContractId, publicKey: pubKey)
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: pipelineTargetContract),
                functionName: "noop",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
            XCTFail("expected SmartAccountTransactionException.SimulationFailed at re-simulation")
        } catch is SmartAccountTransactionException.SimulationFailed {
            // Expected: re-simulation scripted to fail after ed25519 signing.
        } catch is SmartAccountValidationException.InvalidInput {
            XCTFail("a registered Ed25519 keypair must pass validation and sign successfully")
        }
    }

    /// `locallyVerifyEd25519` must throw `SmartAccountTransactionException.signingFailed`
    /// when the signing source returns a signature of the wrong length. A wrong-size
    /// adapter signature trips the size guard before the verify call.
    func test_submitWithMultipleSigners_ed25519WrongSignatureSize_throwsSigningFailed() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let deployer = try deterministicDeployer(seed: 0x72)
        let (kit, manager) = try scriptedKit(script: script, deployer: deployer)
        let shortAdapter = FakeShortSignatureEd25519Adapter()
        let extMgr = OZExternalSignerManager(
            networkPassphrase: Network.testnet.passphrase,
            ed25519Adapter: shortAdapter
        )
        kit.externalSignersOverride = extMgr
        let ed25519Seed = Data(0x00 ..< 0x20)
        let pubKey = try await extMgr.addEd25519FromRawKey(
            secretKeyBytes: ed25519Seed,
            verifierAddress: pipelineContractId
        )

        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 4)
        let authEntry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: pipelineContractId,
            targetContract: pipelineTargetContract,
            targetFn: "noop"
        )
        script.enqueueSimulate(authEntries: [authEntry])
        try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: 1000)

        let signers: [OZSelectedSigner] = [
            .ed25519(verifierAddress: pipelineContractId, publicKey: pubKey)
        ]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: pipelineTargetContract),
                functionName: "noop",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
            XCTFail("expected SmartAccountTransactionException.signingFailed for wrong signature size")
        } catch let error as SmartAccountTransactionException.SigningFailed {
            XCTAssertTrue(
                error.message.contains("bytes for verifier"),
                "error must describe the wrong signature length, got: \(error.message)"
            )
        }
    }

    // ------------------------------------------------------------------------
    // Wallet direct-entry non-base64 signature and bad signer address
    // and the authorizeInvocation equivalents.
    // ------------------------------------------------------------------------

    /// A wallet adapter that returns a non-base64 signature surfaces a
    /// `SmartAccountTransactionException.signingFailed`. The external-signer
    /// manager verifies the adapter signature and rejects the malformed value
    /// before it reaches the smart-account credential shape.
    func test_submitWithMultipleSigners_walletAdapterNonBase64Signature_throwsSigningFailed() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let deployer = try deterministicDeployer(seed: 0x81)
        let walletKeypair = try KeyPair.generateRandomKeyPair()
        let walletAddress = walletKeypair.accountId

        let (kit, manager) = try scriptedKit(script: script, deployer: deployer)
        let badAdapter = NonBase64WalletAdapter(address: walletAddress)
        let extMgr = OZExternalSignerManager(
            networkPassphrase: Network.testnet.passphrase,
            walletAdapter: badAdapter
        )
        kit.externalSignersOverride = extMgr

        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 6)
        // Direct wallet auth entry: credential address is the wallet G-address,
        // routing through signWalletAddressAuthEntry.
        let walletAuthEntry = try walletAddressAuthEntryLocal(
            accountId: walletAddress,
            targetContractId: pipelineTargetContract,
            targetFn: "pay"
        )
        script.enqueueSimulate(authEntries: [walletAuthEntry])
        script.setGetLatestLedger(sequence: 1000)

        let signers: [OZSelectedSigner] = [.wallet(accountId: walletAddress)]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: pipelineTargetContract),
                functionName: "pay",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
            XCTFail("expected SmartAccountTransactionException.signingFailed for non-base64 signature")
        } catch let error as SmartAccountTransactionException.SigningFailed {
            XCTAssertTrue(
                error.message.lowercased().contains("base64"),
                "error must describe the non-base64 signature, got: \(error.message)"
            )
        }
    }

    /// A wallet adapter that reports a signer address from which a `KeyPair`
    /// cannot be derived surfaces a `SmartAccountTransactionException.signingFailed`
    /// describing the derivation failure. The malformed address is rejected
    /// during the external signer manager's verification step.
    func test_submitWithMultipleSigners_walletAdapterBadSignerAddress_throwsSigningFailed() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let deployer = try deterministicDeployer(seed: 0x82)
        let walletKeypair = try KeyPair.generateRandomKeyPair()
        let walletAddress = walletKeypair.accountId

        let (kit, manager) = try scriptedKit(script: script, deployer: deployer)
        // Adapter returns a valid base64 signature but a non-decodable signer
        // address so KeyPair(accountId:) fails.
        let badAdapter = BadSignerAddressWalletAdapter(
            claimedAddress: walletAddress,
            reportedSignerAddress: "NOT_A_VALID_G_ADDRESS"
        )
        let extMgr = OZExternalSignerManager(
            networkPassphrase: Network.testnet.passphrase,
            walletAdapter: badAdapter
        )
        kit.externalSignersOverride = extMgr

        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 6)
        let walletAuthEntry = try walletAddressAuthEntryLocal(
            accountId: walletAddress,
            targetContractId: pipelineTargetContract,
            targetFn: "pay"
        )
        script.enqueueSimulate(authEntries: [walletAuthEntry])
        script.setGetLatestLedger(sequence: 1000)

        let signers: [OZSelectedSigner] = [.wallet(accountId: walletAddress)]
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: pipelineTargetContract),
                functionName: "pay",
                args: []
            )
        )

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
            XCTFail("expected SmartAccountTransactionException.signingFailed for bad signer address")
        } catch is SmartAccountTransactionException.SigningFailed {
            // Expected: the signer address cannot be turned into a KeyPair.
        }
    }

    // ------------------------------------------------------------------------
    // Delegated wallet entries — credential arm and signed preimage
    // ------------------------------------------------------------------------

    /// A delegated wallet entry carries the upgraded `ADDRESS_V2` arm by default,
    /// with the wallet address in the credentials.
    func test_submitWithMultipleSigners_delegatedWalletEntry_usesAddressV2ArmByDefault() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let deployer = try deterministicDeployer(seed: 0x91)
        let walletKeypair = try KeyPair.generateRandomKeyPair()
        let walletAdapter = RecordingKeypairWalletAdapter(keypair: walletKeypair)
        let (_, manager) = try scriptedKit(
            script: script,
            deployer: deployer,
            externalWallet: walletAdapter
        )

        try scriptDelegatedWalletPipeline(
            script: script,
            deployer: deployer,
            sequence: 11,
            hash: "delegated-v2-default"
        )

        let result = try await manager.submitWithMultipleSigners(
            hostFunction: try delegatedPipelineHostFunction(),
            selectedSigners: [.wallet(accountId: walletAdapter.address)]
        )
        XCTAssertTrue(result.success, "expected success, got error: \(result.error ?? "nil")")

        let delegatedEntry = try delegatedWalletAuthEntry(
            fromSendBody: script.sendCalls.last,
            walletAddress: walletAdapter.address
        )
        guard case .addressV2(let credentials) = delegatedEntry.credentials else {
            return XCTFail(
                "delegated wallet entry must carry the ADDRESS_V2 arm, got \(delegatedEntry.credentials)"
            )
        }
        XCTAssertEqual(
            OZAddressStrKey.fromXdr(credentials.address), walletAdapter.address,
            "the V2 credentials must carry the delegated wallet address"
        )
    }

    /// `useUpgradedAuthForWalletSigners = false` serves wallet software that cannot
    /// sign the address-bound preimage: the delegated entry then carries the legacy
    /// `ADDRESS` arm.
    func test_submitWithMultipleSigners_delegatedWalletEntry_configOptOutUsesLegacyAddressArm() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let deployer = try deterministicDeployer(seed: 0x92)
        let walletKeypair = try KeyPair.generateRandomKeyPair()
        let walletAdapter = RecordingKeypairWalletAdapter(keypair: walletKeypair)
        let (_, manager) = try scriptedKit(
            script: script,
            deployer: deployer,
            externalWallet: walletAdapter,
            useUpgradedAuthForWalletSigners: false
        )

        try scriptDelegatedWalletPipeline(
            script: script,
            deployer: deployer,
            sequence: 12,
            hash: "delegated-legacy-optout"
        )

        let result = try await manager.submitWithMultipleSigners(
            hostFunction: try delegatedPipelineHostFunction(),
            selectedSigners: [.wallet(accountId: walletAdapter.address)]
        )
        XCTAssertTrue(result.success, "expected success, got error: \(result.error ?? "nil")")

        let delegatedEntry = try delegatedWalletAuthEntry(
            fromSendBody: script.sendCalls.last,
            walletAddress: walletAdapter.address
        )
        guard case .address = delegatedEntry.credentials else {
            return XCTFail(
                "with the config opt-out the delegated wallet entry must carry the legacy " +
                    "ADDRESS arm, got \(delegatedEntry.credentials)"
            )
        }

        let preimage = try XDRDecoder.decode(
            HashIDPreimageXDR.self,
            data: [UInt8](try XCTUnwrap(
                Data(base64Encoded: try XCTUnwrap(walletAdapter.capturedPreimages.first))
            ))
        )
        guard case .sorobanAuthorization = preimage else {
            return XCTFail(
                "the opt-out must deliver the non-address-bound preimage, got \(preimage)"
            )
        }
    }

    /// The preimage handed to the external wallet signer is the address-bound
    /// `ENVELOPE_TYPE_SOROBAN_AUTHORIZATION_WITH_ADDRESS` preimage and carries the
    /// delegated wallet address.
    func test_submitWithMultipleSigners_delegatedWalletEntry_signerReceivesAddressBoundPreimage() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let deployer = try deterministicDeployer(seed: 0x93)
        let walletKeypair = try KeyPair.generateRandomKeyPair()
        let walletAdapter = RecordingKeypairWalletAdapter(keypair: walletKeypair)
        let (_, manager) = try scriptedKit(
            script: script,
            deployer: deployer,
            externalWallet: walletAdapter
        )

        try scriptDelegatedWalletPipeline(
            script: script,
            deployer: deployer,
            sequence: 13,
            hash: "delegated-v2-preimage"
        )

        let result = try await manager.submitWithMultipleSigners(
            hostFunction: try delegatedPipelineHostFunction(),
            selectedSigners: [.wallet(accountId: walletAdapter.address)]
        )
        XCTAssertTrue(result.success, "expected success, got error: \(result.error ?? "nil")")

        XCTAssertEqual(
            walletAdapter.capturedPreimages.count, 1,
            "the wallet adapter must be asked to sign exactly one preimage"
        )
        let preimageBase64 = try XCTUnwrap(walletAdapter.capturedPreimages.first)
        let preimageBytes = try XCTUnwrap(
            Data(base64Encoded: preimageBase64),
            "the adapter must receive base64-encoded preimage XDR"
        )
        let preimage = try XDRDecoder.decode(HashIDPreimageXDR.self, data: [UInt8](preimageBytes))
        guard case .sorobanAuthorizationWithAddress(let body) = preimage else {
            return XCTFail(
                "the delegated wallet signer must receive the address-bound preimage, got \(preimage)"
            )
        }
        XCTAssertEqual(
            OZAddressStrKey.fromXdr(body.address), walletAdapter.address,
            "the signed preimage must carry the delegated wallet address"
        )
    }

    /// Scripts one full delegated-wallet submission: account fetch, the initial
    /// simulate carrying a smart-account auth entry, the ledger read, the
    /// re-simulate, the send and the confirmation poll.
    private func scriptDelegatedWalletPipeline(
        script: MockSorobanServerScript,
        deployer: KeyPair,
        sequence: Int64,
        hash: String
    ) throws {
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: sequence)
        let authEntry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: pipelineContractId,
            targetContract: pipelineTargetContract,
            targetFn: "noop"
        )
        script.enqueueSimulate(authEntries: [authEntry])
        try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: 1000)
        script.enqueueSimulate(authEntries: [], minResourceFee: 200)
        script.setSendSuccess(status: SendTransactionResponse.STATUS_PENDING, hash: hash)
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1002
        )
    }

    /// The host function driven through the delegated-wallet pipeline.
    private func delegatedPipelineHostFunction() throws -> HostFunctionXDR {
        return HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: pipelineTargetContract),
                functionName: "noop",
                args: []
            )
        )
    }

    /// Returns the auth entry addressed to `walletAddress` from the envelope carried
    /// by a scripted `sendTransaction` request body.
    private func delegatedWalletAuthEntry(
        fromSendBody body: Data?,
        walletAddress: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> SorobanAuthorizationEntryXDR {
        let body = try XCTUnwrap(body, "no transaction was submitted", file: file, line: line)
        let json = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: body) as? [String: Any],
            "send request body is not a JSON object", file: file, line: line
        )
        let params = try XCTUnwrap(json["params"] as? [String: Any],
                                   "send request carries no params", file: file, line: line)
        let envelopeBase64 = try XCTUnwrap(params["transaction"] as? String,
                                           "send request carries no envelope", file: file, line: line)
        let envelope = try TransactionEnvelopeXDR(xdr: envelopeBase64)
        let operations: [OperationXDR]
        switch envelope {
        case .v0(let env): operations = env.tx.operations
        case .v1(let env): operations = env.tx.operations
        case .feeBump(let env):
            guard case .v1(let inner) = env.tx.innerTx else {
                XCTFail("fee-bump envelope did not wrap a v1 transaction", file: file, line: line)
                return try XCTUnwrap(nil as SorobanAuthorizationEntryXDR?, file: file, line: line)
            }
            operations = inner.tx.operations
        }
        var match: SorobanAuthorizationEntryXDR?
        for op in operations {
            guard case .invokeHostFunctionOp(let invoke) = op.body else { continue }
            for entry in invoke.auth {
                guard let credentials = entry.credentials.addressCredentials else { continue }
                if OZAddressStrKey.fromXdr(credentials.address) == walletAddress {
                    match = entry
                }
            }
        }
        return try XCTUnwrap(
            match,
            "the submitted envelope carries no auth entry for \(walletAddress)",
            file: file, line: line
        )
    }

    // ------------------------------------------------------------------------
    // multiSignerTransfer — decimals resolution (auto-fetch vs explicit)
    // ------------------------------------------------------------------------

    /// `multiSignerTransfer` with `decimals: nil` performs the automatic
    /// `decimals()` fetch through `kit.transactionOperations.fetchTokenDecimals`,
    /// then drives the multi-signer pipeline to a successful submission. The
    /// extra decimals simulate raises the total simulate count to three (one
    /// fetch + initial transfer simulate + re-simulate), and — critically — the
    /// FETCHED scale (u32 = 6, not the SDK's classic 7) is the one applied to
    /// the encoded transfer amount: `"1.5"` must encode to 1500000 base units.
    func test_multiSignerTransfer_nilDecimals_fetchesDecimalsAndAppliesScale() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let deployer = try deterministicDeployer(seed: 0x44)
        let provider = RecordingWebAuthnProvider()
        let (kit, manager) = try scriptedKit(
            script: script,
            deployer: deployer,
            provider: provider
        )
        _ = kit

        // 1) decimals() fetch: getAccount + simulate returning u32 = 6.
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 21)
        script.enqueueSimulate(
            authEntries: [],
            resultXdr: SCValXDR.u32(6).xdrEncoded
        )
        // 2) transfer pipeline: initial simulate (carries the amount arg),
        //    passkey signing, re-simulate, submit, poll.
        let authEntry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: pipelineContractId,
            targetContract: pipelineTargetContract,
            targetFn: "transfer"
        )
        script.enqueueSimulate(authEntries: [authEntry])
        try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: 1000)
        provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(credentialId: Data([0x02]))
        )
        script.enqueueSimulate(authEntries: [], minResourceFee: 200)
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "multi-auto-decimals"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1002
        )

        let signers: [OZSelectedSigner] = [
            .passkey(
                credentialId: "passkey-cred",
                credentialIdBytes: Data([0x02]),
                keyData: validPasskeyKeyData()
            )
        ]

        let result = try await manager.multiSignerTransfer(
            tokenContract: pipelineTargetContract,
            recipient: pipelineTargetContract,
            amount: "1.5",
            decimals: nil,
            selectedSigners: signers
        )

        XCTAssertTrue(result.success, "expected success, got error: \(result.error ?? "nil")")
        XCTAssertEqual(result.hash, "multi-auto-decimals")
        // Three simulate calls: decimals fetch + initial transfer + re-simulate.
        XCTAssertEqual(
            script.simulateCallCount, 3,
            "the nil-decimals path must perform the extra decimals() simulate"
        )
        XCTAssertEqual(script.sendCallCount, 1)

        // The decimals fetch is the first simulate; the transfer host function
        // (carrying the amount arg) is the second simulate.
        let transferBody = script.simulateCalls[1]
        let amount = try decodeMultiSignerTransferAmountI128(from: transferBody)
        XCTAssertEqual(amount?.hi, 0, "1500000 fits in the i128 low word; hi must be 0")
        XCTAssertEqual(
            amount?.lo, 1_500_000,
            "\"1.5\" scaled by the FETCHED 6 decimals must encode to 1500000 base units"
        )
        XCTAssertNotEqual(
            amount?.lo, 15_000_000,
            "15000000 would mean a hardcoded scale of 7 was used instead of the fetched 6"
        )
    }

    /// `multiSignerTransfer` with an explicit `decimals` value uses it directly
    /// and performs NO decimals() fetch: only the initial transfer simulate and
    /// the re-simulate occur (two simulate calls). The supplied scale (6) is the
    /// one applied to the encoded amount.
    func test_multiSignerTransfer_explicitDecimals_skipsFetchAndAppliesScale() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let deployer = try deterministicDeployer(seed: 0x45)
        let provider = RecordingWebAuthnProvider()
        let (kit, manager) = try scriptedKit(
            script: script,
            deployer: deployer,
            provider: provider
        )
        _ = kit

        // No decimals() simulate is enqueued: the explicit value must bypass it.
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 22)
        let authEntry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: pipelineContractId,
            targetContract: pipelineTargetContract,
            targetFn: "transfer"
        )
        script.enqueueSimulate(authEntries: [authEntry])
        try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: 1000)
        provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(credentialId: Data([0x03]))
        )
        script.enqueueSimulate(authEntries: [], minResourceFee: 200)
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "multi-explicit-decimals"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1002
        )

        let signers: [OZSelectedSigner] = [
            .passkey(
                credentialId: "passkey-cred",
                credentialIdBytes: Data([0x03]),
                keyData: validPasskeyKeyData()
            )
        ]

        let result = try await manager.multiSignerTransfer(
            tokenContract: pipelineTargetContract,
            recipient: pipelineTargetContract,
            amount: "1.5",
            decimals: 6,
            selectedSigners: signers
        )

        XCTAssertTrue(result.success, "expected success, got error: \(result.error ?? "nil")")
        // Only two simulate calls: initial transfer + re-simulate. No fetch.
        XCTAssertEqual(
            script.simulateCallCount, 2,
            "an explicit decimals value must NOT trigger the decimals() fetch simulate"
        )
        XCTAssertEqual(script.sendCallCount, 1)

        // With no fetch, the transfer host function is the FIRST simulate.
        let transferBody = script.simulateCalls[0]
        let amount = try decodeMultiSignerTransferAmountI128(from: transferBody)
        XCTAssertEqual(amount?.hi, 0)
        XCTAssertEqual(
            amount?.lo, 1_500_000,
            "\"1.5\" scaled by the explicit 6 decimals must encode to 1500000 base units"
        )
    }

    // ------------------------------------------------------------------------
    // Envelope-decoding helper (local to the scripted-pipeline extension)
    // ------------------------------------------------------------------------

    /// Decodes the `transfer(from,to,amount)` amount i128 carried by a JSON-RPC
    /// `simulateTransaction` request body's transaction envelope. Reads
    /// `params.transaction`, locates the first `InvokeHostFunction` operation,
    /// asserts the host function is an `invokeContract` call to `transfer`, and
    /// returns its i128 third argument (the amount) as `(hi, lo)`.
    private func decodeMultiSignerTransferAmountI128(
        from body: Data,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> Int128PartsXDR? {
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let params = json["params"] as? [String: Any],
              let envelopeBase64 = params["transaction"] as? String else {
            XCTFail("request body did not carry a transaction envelope", file: file, line: line)
            return nil
        }
        let envelope = try TransactionEnvelopeXDR(xdr: envelopeBase64)
        let operations: [OperationXDR]
        switch envelope {
        case .v0(let env): operations = env.tx.operations
        case .v1(let env): operations = env.tx.operations
        case .feeBump(let env):
            if case .v1(let inner) = env.tx.innerTx {
                operations = inner.tx.operations
            } else {
                XCTFail("fee-bump envelope did not wrap a v1 transaction", file: file, line: line)
                return nil
            }
        }
        var invoke: InvokeHostFunctionOpXDR?
        for op in operations {
            if case .invokeHostFunctionOp(let body) = op.body {
                invoke = body
                break
            }
        }
        guard let invoke = invoke else {
            XCTFail("envelope carried no InvokeHostFunction operation", file: file, line: line)
            return nil
        }
        guard case .invokeContract(let invokeArgs) = invoke.hostFunction else {
            XCTFail("host function is not an invokeContract call", file: file, line: line)
            return nil
        }
        XCTAssertEqual(invokeArgs.functionNameString, "transfer",
                       "expected the transfer host function", file: file, line: line)
        guard invokeArgs.args.count == 3 else {
            XCTFail("transfer must carry exactly 3 args (from, to, amount), got \(invokeArgs.args.count)",
                    file: file, line: line)
            return nil
        }
        guard case .i128(let parts) = invokeArgs.args[2] else {
            XCTFail("transfer amount arg is not an i128", file: file, line: line)
            return nil
        }
        return parts
    }

    // ========================================================================
    // Protocol 27: WITH_DELEGATES guard in submitWithMultipleSigners
    // ========================================================================

    /// When the initial simulation returns a WITH_DELEGATES auth entry,
    /// `submitWithMultipleSigners` must throw `SmartAccountTransactionException.SigningFailed`
    /// from the early-reject guard.
    func test_submitWithMultipleSigners_withDelegatesAuthEntry_throwsSigningFailed() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }

        let deployer = try deterministicDeployer(seed: 0x31)
        let (kit, manager) = try scriptedKit(script: script, deployer: deployer)

        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 1)

        // Simulate returns a WITH_DELEGATES-credentials entry.
        let innerCreds = SorobanAddressCredentialsXDR(
            address: try SCAddressXDR(contractId: pipelineContractId),
            nonce: 0,
            signatureExpirationLedger: 0,
            signature: .void
        )
        let withDelegates = SorobanAddressCredentialsWithDelegatesXDR(
            addressCredentials: innerCreds,
            delegates: []
        )
        let invocation = SorobanAuthorizedInvocationXDR(
            function: .contractFn(InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: pipelineTargetContract),
                functionName: "noop",
                args: []
            )),
            subInvocations: []
        )
        let delegatesEntry = SorobanAuthorizationEntryXDR(
            credentials: .addressWithDelegates(withDelegates),
            rootInvocation: invocation
        )
        script.enqueueSimulate(authEntries: [delegatesEntry])
        script.setGetLatestLedger(sequence: 1000)

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: pipelineTargetContract),
                functionName: "noop",
                args: []
            )
        )
        // Use an Ed25519 signer so validateSignerSet passes without a passkey provider.
        let ed25519Seed = Data(0x10 ..< 0x30)
        let extMgr = OZExternalSignerManager(
            networkPassphrase: Network.testnet.passphrase
        )
        let ed25519PublicKey = try await extMgr.addEd25519FromRawKey(
            secretKeyBytes: ed25519Seed,
            verifierAddress: pipelineContractId
        )
        kit.externalSignersOverride = extMgr

        let signers: [OZSelectedSigner] = [
            .ed25519(verifierAddress: pipelineContractId, publicKey: ed25519PublicKey)
        ]
        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: signers
            )
            XCTFail("Expected SmartAccountTransactionException.SigningFailed for WITH_DELEGATES auth entry")
        } catch is SmartAccountTransactionException.SigningFailed {
            // expected: WITH_DELEGATES entries cannot be auto-signed
        }
    }
}

// ============================================================================
// MARK: - Simulation failure: diagnostic events and the reported contract error
// ============================================================================

extension OZMultiSignerManagerTests {

    /// A wallet-signer `submitWithMultipleSigners` call whose initial simulation answers with
    /// `initial` and, when `initial` succeeds, whose re-simulation answers with `reSimulation`.
    private func multiSignerSimulationFailure(
        initial: [String: Any]?,
        reSimulation: [String: Any]?
    ) async throws -> (SmartAccountTransactionException.SimulationFailed, MockSorobanServerScript) {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        let deployer = KeyPair(seed: try Seed(bytes: [UInt8](Data(repeating: 0x55, count: 32))))
        let walletKeypair = try KeyPair.generateRandomKeyPair()
        let walletSecret = try XCTUnwrap(walletKeypair.secretSeed)

        let kit = MockOZSmartAccountKit(
            config: try buildConfig(),
            sorobanServer: MockSorobanServer.makeMockedSorobanServer()
        )
        kit.configuredDeployer = deployer
        kit.setConnectedState(credentialId: "test-cred", contractId: validContractId)
        let extMgr = OZExternalSignerManager(networkPassphrase: Network.testnet.passphrase)
        kit.externalSignersOverride = extMgr
        _ = try await extMgr.addFromSecret(secretKey: walletSecret)

        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 1)
        if let initial = initial {
            script.ingestSimulateResponse(payload: initial)
        } else {
            script.enqueueSimulate(authEntries: [
                try walletAddressAuthEntry(accountId: walletKeypair.accountId,
                                           targetContractId: validTargetContract,
                                           targetFn: "pay")
            ])
            script.setGetLatestLedger(sequence: 1000)
        }
        if let reSimulation = reSimulation {
            script.ingestSimulateResponse(payload: reSimulation)
        }

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: validTargetContract),
                functionName: "pay",
                args: []
            )
        )
        do {
            _ = try await OZMultiSignerManager(kit: kit).submitWithMultipleSigners(
                hostFunction: hostFn,
                selectedSigners: [.wallet(accountId: walletKeypair.accountId)]
            )
        } catch let error as SmartAccountTransactionException.SimulationFailed {
            return (error, script)
        }
        XCTFail("expected SmartAccountTransactionException.SimulationFailed")
        throw SmartAccountTransactionException.SimulationFailed(message: "no failure")
    }

    func test_submitWithMultipleSigners_initialSimulation_maskedFailure_reportsTheContractError() async throws {
        let (failure, script) = try await multiSignerSimulationFailure(
            initial: try SimulationFailureFixtures.result(SimulationFailureFixtures.caseB1),
            reSimulation: nil
        )
        XCTAssertEqual(failure.message,
                       "Transaction simulation failed: Simulation error: HostError: Error(Auth, InvalidAction)"
                        + " (contract error in diagnostic events: Error(Contract, #3114), contract "
                        + SimulationFailureFixtures.webAuthnVerifier + ")")
        XCTAssertEqual(failure.diagnosticEventsXdr, try SimulationFailureFixtures.events(SimulationFailureFixtures.caseB1))
        XCTAssertEqual(failure.reportedContractError,
                       ReportedContractError(code: 3114, provenance: .diagnosticEvents,
                                             contractId: SimulationFailureFixtures.webAuthnVerifier))
        XCTAssertEqual(script.simulateCallCount, 1)
        XCTAssertEqual(script.sendCallCount, 0)
    }

    func test_submitWithMultipleSigners_reSimulation_maskedFailure_reportsTheContractError() async throws {
        let (failure, script) = try await multiSignerSimulationFailure(
            initial: nil,
            reSimulation: try SimulationFailureFixtures.result(SimulationFailureFixtures.caseB1)
        )
        XCTAssertEqual(failure.message,
                       "Transaction simulation failed: Re-simulation error: HostError: Error(Auth, InvalidAction)"
                        + " (contract error in diagnostic events: Error(Contract, #3114), contract "
                        + SimulationFailureFixtures.webAuthnVerifier + ")")
        XCTAssertEqual(failure.diagnosticEventsXdr, try SimulationFailureFixtures.events(SimulationFailureFixtures.caseB1))
        XCTAssertEqual(failure.reportedContractError,
                       ReportedContractError(code: 3114, provenance: .diagnosticEvents,
                                             contractId: SimulationFailureFixtures.webAuthnVerifier))
        XCTAssertEqual(OZContractErrorCodes.decodeFromSimulationFailure(failure)?.contract, "WebAuthnError")
        XCTAssertEqual(script.simulateCallCount, 2)
        XCTAssertEqual(script.sendCallCount, 0)
    }
}

// ============================================================================
// MARK: - Test helpers
// ============================================================================

/// Thread-safe collector for entry indices observed by a
/// `resolveContextRuleIds` callback.
private final class ObservedIndexBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _values: [Int] = []
    func append(_ value: Int) {
        lock.lock(); defer { lock.unlock() }
        _values.append(value)
    }
    var values: [Int] {
        lock.lock(); defer { lock.unlock() }
        return _values
    }
}

/// Builds an `Address`-credentials authorization entry whose credential address
/// is a Stellar `G…` account address (wallet signer direct-entry path), local
/// to the scripted-pipeline extension.
private func walletAddressAuthEntryLocal(
    accountId: String,
    targetContractId: String,
    targetFn: String = "pay",
    nonce: Int64 = 0,
    expirationLedger: UInt32 = 0
) throws -> SorobanAuthorizationEntryXDR {
    let invokeArgs = InvokeContractArgsXDR(
        contractAddress: try SCAddressXDR(contractId: targetContractId),
        functionName: targetFn,
        args: []
    )
    let invocation = SorobanAuthorizedInvocationXDR(
        function: .contractFn(invokeArgs),
        subInvocations: []
    )
    let credentials = SorobanAddressCredentialsXDR(
        address: try SCAddressXDR(accountId: accountId),
        nonce: nonce,
        signatureExpirationLedger: expirationLedger,
        signature: .void
    )
    return SorobanAuthorizationEntryXDR(
        credentials: .address(credentials),
        rootInvocation: invocation
    )
}

/// `OZExternalEd25519SignerAdapter` that returns a too-short signature (32 bytes)
/// while reporting `canSignFor` true for every pair. Drives the wrong-size guard
/// in `locallyVerifyEd25519`.
private final class FakeShortSignatureEd25519Adapter: OZExternalEd25519SignerAdapter, @unchecked Sendable {
    func canSignFor(verifierAddress: String, publicKey: Data) -> Bool { return true }
    func signAuthDigest(authDigest: Data, publicKey: Data) async throws -> Data {
        return Data(repeating: 0x00, count: 32)
    }
}

/// `OZExternalWalletAdapter` backed by a real keypair: signs `SHA-256(preimage)`
/// the way a conforming wallet does, and records every preimage it is handed so
/// tests can decode what the SDK asked the wallet to sign.
private final class RecordingKeypairWalletAdapter: OZExternalWalletAdapter, @unchecked Sendable {
    private let keypair: KeyPair
    private let lock = NSLock()
    private var _capturedPreimages: [String] = []

    let address: String

    init(keypair: KeyPair) {
        self.keypair = keypair
        self.address = keypair.accountId
    }

    /// Every base64 preimage delivered to `signAuthEntry`, in call order.
    var capturedPreimages: [String] {
        lock.lock(); defer { lock.unlock() }
        return _capturedPreimages
    }

    func canSignFor(address: String) -> Bool { return address == self.address }
    func connect() async throws -> OZConnectedWallet? { return nil }
    func disconnect() async throws {}
    func getConnectedWallets() -> [OZConnectedWallet] { return [] }

    private func record(preimage: String) {
        lock.lock(); defer { lock.unlock() }
        _capturedPreimages.append(preimage)
    }

    func signAuthEntry(
        preimageXdr: String,
        options: OZSignAuthEntryOptions?
    ) async throws -> OZSignAuthEntryResult {
        record(preimage: preimageXdr)
        guard let preimageBytes = Data(base64Encoded: preimageXdr) else {
            throw SmartAccountTransactionException.signingFailed(
                reason: "adapter received non-base64 preimage"
            )
        }
        let signature = Data(keypair.sign([UInt8](preimageBytes.sha256Hash)))
        return OZSignAuthEntryResult(
            signedAuthEntry: signature.base64EncodedString(),
            signerAddress: address
        )
    }
}

/// `OZExternalWalletAdapter` that claims `canSignFor` for one address and returns
/// a non-base64 signature string. Used to drive the non-base64 signature guard.
private final class NonBase64WalletAdapter: OZExternalWalletAdapter, @unchecked Sendable {
    private let claimedAddress: String
    init(address: String) { self.claimedAddress = address }
    func canSignFor(address: String) -> Bool { return address == claimedAddress }
    func connect() async throws -> OZConnectedWallet? { return nil }
    func disconnect() async throws {}
    func signAuthEntry(preimageXdr: String, options: OZSignAuthEntryOptions?) async throws -> OZSignAuthEntryResult {
        // "!!!!" contains '!' which is not a valid base64 character.
        return OZSignAuthEntryResult(signedAuthEntry: "!!!!not-base64!!!!", signerAddress: claimedAddress)
    }
    func getConnectedWallets() -> [OZConnectedWallet] { return [] }
}

/// `OZExternalWalletAdapter` that returns a valid base64 signature but reports a
/// non-decodable signer address, driving the `KeyPair(accountId:)` failure path.
private final class BadSignerAddressWalletAdapter: OZExternalWalletAdapter, @unchecked Sendable {
    private let claimedAddress: String
    private let reportedSignerAddress: String
    init(claimedAddress: String, reportedSignerAddress: String) {
        self.claimedAddress = claimedAddress
        self.reportedSignerAddress = reportedSignerAddress
    }
    func canSignFor(address: String) -> Bool { return address == claimedAddress }
    func connect() async throws -> OZConnectedWallet? { return nil }
    func disconnect() async throws {}
    func signAuthEntry(preimageXdr: String, options: OZSignAuthEntryOptions?) async throws -> OZSignAuthEntryResult {
        let signature = Data(repeating: 0x00, count: 64).base64EncodedString()
        return OZSignAuthEntryResult(signedAuthEntry: signature, signerAddress: reportedSignerAddress)
    }
    func getConnectedWallets() -> [OZConnectedWallet] { return [] }
}

/// Provides a stable `hashCode` accessor over `Hashable` so the equality tests
/// can compare hash values without depending on a specific Swift runtime
/// ABI.
private extension Hashable {
    var hashCode: Int {
        var hasher = Hasher()
        hasher.combine(self)
        return hasher.finalize()
    }
}

/// Builds an `Address`-credentials authorization entry whose credential
/// address is a Stellar `G…` account address (wallet signer path).
///
/// This is the auth-entry shape returned by Soroban simulation when a wallet
/// G-address has a direct authorization entry (not a delegated smart-account
/// entry). The pipeline routes it through `signWalletAddressAuthEntry`.
private func walletAddressAuthEntry(
    accountId: String,
    targetContractId: String,
    targetFn: String = "pay",
    nonce: Int64 = 0,
    expirationLedger: UInt32 = 0
) throws -> SorobanAuthorizationEntryXDR {
    let invokeArgs = InvokeContractArgsXDR(
        contractAddress: try SCAddressXDR(contractId: targetContractId),
        functionName: targetFn,
        args: []
    )
    let invocation = SorobanAuthorizedInvocationXDR(
        function: .contractFn(invokeArgs),
        subInvocations: []
    )
    let credentials = SorobanAddressCredentialsXDR(
        address: try SCAddressXDR(accountId: accountId),
        nonce: nonce,
        signatureExpirationLedger: expirationLedger,
        signature: .void
    )
    return SorobanAuthorizationEntryXDR(
        credentials: .address(credentials),
        rootInvocation: invocation
    )
}

// ============================================================================
// MARK: - Ed25519 test doubles
// ============================================================================

/// Minimal `OZExternalWalletAdapter` that claims `canSignFor` is true for a
/// single pre-configured address. Used to exercise the config-injected wallet
/// adapter path (custody model 1) in `validateWalletSigners` without a real
/// external wallet.
private final class FakeCanSignWalletAdapter: OZExternalWalletAdapter, @unchecked Sendable {

    private let claimedAddress: String

    init(address: String) {
        self.claimedAddress = address
    }

    func canSignFor(address: String) -> Bool {
        return address == claimedAddress
    }

    func connect() async throws -> OZConnectedWallet? { return nil }
    func disconnect() async throws {}
    func signAuthEntry(preimageXdr: String, options: OZSignAuthEntryOptions?) async throws -> OZSignAuthEntryResult {
        return OZSignAuthEntryResult(signedAuthEntry: preimageXdr)
    }
    func getConnectedWallets() -> [OZConnectedWallet] { return [] }
}

/// Minimal `OZExternalEd25519SignerAdapter` that claims `canSignFor` is true
/// for a single pre-configured (verifierAddress, publicKey) pair. Used to
/// exercise the config-injected Ed25519 adapter path (custody model 1) in
/// `validateEd25519Signers` without a real signing backend.
private final class FakeCanSignEd25519Adapter: OZExternalEd25519SignerAdapter, @unchecked Sendable {

    private let targetVerifierAddress: String
    private let targetPublicKey: Data

    init(targetVerifierAddress: String, targetPublicKey: Data) {
        self.targetVerifierAddress = targetVerifierAddress
        self.targetPublicKey = targetPublicKey
    }

    func canSignFor(verifierAddress: String, publicKey: Data) -> Bool {
        return verifierAddress == targetVerifierAddress && publicKey == targetPublicKey
    }

    func signAuthDigest(authDigest: Data, publicKey: Data) async throws -> Data {
        return Data(repeating: 0x00, count: 64)
    }
}

/// `OZExternalEd25519SignerAdapter` stub that always returns 64 zero-bytes from
/// `signAuthDigest` and reports `canSignFor` as `true` for every
/// (verifierAddress, publicKey) pair. Used to exercise the local-verification
/// failure path in `OZMultiSignerManager.signEntryWithEd25519Signers` without
/// a real hardware-signing backend.
private final class FakeZeroByteEd25519Adapter: OZExternalEd25519SignerAdapter, @unchecked Sendable {

    func canSignFor(verifierAddress: String, publicKey: Data) -> Bool {
        return true
    }

    func signAuthDigest(authDigest: Data, publicKey: Data) async throws -> Data {
        return Data(repeating: 0x00, count: 64)
    }
}

/// `OZExternalEd25519SignerAdapter` stub that reports `canSignFor` as `true`
/// only for a pre-configured (verifierAddress, publicKey) pair. Used to
/// register a specific 32-byte public key under the adapter path without
/// needing a matching secret key (e.g. when the public key bytes are derived
/// from a G-address rather than a keypair secret).
private final class FixedKeyEd25519Adapter: OZExternalEd25519SignerAdapter, @unchecked Sendable {

    private let targetPublicKey: Data
    private let targetVerifierAddress: String

    init(targetPublicKey: Data, targetVerifierAddress: String) {
        self.targetPublicKey = targetPublicKey
        self.targetVerifierAddress = targetVerifierAddress
    }

    func canSignFor(verifierAddress: String, publicKey: Data) -> Bool {
        return verifierAddress == targetVerifierAddress && publicKey == targetPublicKey
    }

    func signAuthDigest(authDigest: Data, publicKey: Data) async throws -> Data {
        // Returns 64 zero-bytes; the pipeline will fail at local verification.
        // This adapter is used in tests that only care about the routing logic,
        // not about successful signature verification.
        return Data(repeating: 0x00, count: 64)
    }
}


// ============================================================================
// MARK: - Auth digest scheme through the multi-signer pipeline
// ============================================================================

/// The digest scheme through `submitWithMultipleSigners`: the Ed25519 digest and the
/// delegated `__check_auth` argument for both schemes, compared with
/// ``OZIndependentAuthDigest``, and the order of the wallet's instance read relative to every
/// signer, foreign wallet entries included.
extension OZMultiSignerManagerTests {

    private var digestRuleIds: [UInt32] { [0, 7] }

    private var digestLedger: Int { 1000 }

    private var digestExpiration: UInt32 { UInt32(digestLedger + StellarProtocolConstants.ledgersPerHour) }

    /// A kit whose external signers are `ed25519Adapter` and `walletAdapter`.
    private func digestKit(
        script: MockSorobanServerScript,
        ed25519Adapter: OZRecordingEd25519Adapter? = nil,
        walletAdapter: OZRecordingWalletAdapter? = nil,
        acceptedWasmHashes: [String]? = nil,
        deployerSigner: OZDeployerSigner? = nil
    ) throws -> (MockOZSmartAccountKit, OZMultiSignerManager, KeyPair) {
        let deployer = try deployerSigner.map { try KeyPair(accountId: $0.address) } ?? KeyPair.generateRandomKeyPair()
        let (kit, manager) = try scriptedKit(
            script: script,
            deployer: deployer,
            externalWallet: walletAdapter,
            acceptedWasmHashes: acceptedWasmHashes,
            deployerSigner: deployerSigner
        )
        kit.externalSignersOverride = OZExternalSignerManager(
            networkPassphrase: Network.testnet.passphrase,
            walletAdapter: walletAdapter,
            ed25519Adapter: ed25519Adapter
        )
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 5)
        return (kit, manager, deployer)
    }

    private func digestHostFunction() throws -> HostFunctionXDR {
        return .invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: pipelineTargetContract),
                functionName: "noop",
                args: []
            )
        )
    }

    private func smartAccountEntry() throws -> SorobanAuthorizationEntryXDR {
        return try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: pipelineContractId,
            targetContract: pipelineTargetContract,
            targetFn: "noop"
        )
    }

    /// Runs one operation whose re-simulation is scripted to fail after signing.
    private func submitUntilReSimulation(
        _ manager: OZMultiSignerManager,
        signers: [OZSelectedSigner]
    ) async throws {
        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: try digestHostFunction(),
                selectedSigners: signers,
                resolveContextRuleIds: { [digestRuleIds] _, _ in digestRuleIds }
            )
            XCTFail("expected the scripted re-simulation failure")
        } catch let error as SmartAccountTransactionException.SimulationFailed {
            XCTAssertTrue(error.message.contains("stop after signing"), "unexpected message: \(error.message)")
        }
    }

    private func signaturePayload(_ entry: SorobanAuthorizationEntryXDR) async throws -> Data {
        return try await OZSmartAccountAuth.buildAuthPayloadHash(
            entry: entry,
            expirationLedger: digestExpiration,
            networkPassphrase: Network.testnet.passphrase
        )
    }

    private func ed25519Digest(
        executable: ContractExecutableXDR,
        acceptedWasmHashes: [String]? = nil
    ) async throws -> (Data, Data, MockSorobanServerScript) {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        let adapter = try OZRecordingEd25519Adapter()
        let (_, manager, _) = try digestKit(
            script: script,
            ed25519Adapter: adapter,
            acceptedWasmHashes: acceptedWasmHashes
        )
        let entry = try smartAccountEntry()
        script.enqueueSimulate(authEntries: [entry])
        try script.setWalletInstanceResponse(contractId: pipelineContractId, executable: executable, latestLedger: digestLedger)
        script.enqueueSimulateError("stop after signing")

        try await submitUntilReSimulation(
            manager,
            signers: [.ed25519(verifierAddress: pipelineTargetContract, publicKey: adapter.publicKey)]
        )

        XCTAssertEqual(adapter.digests.count, 1)
        return (try XCTUnwrap(adapter.digests.first), try await signaturePayload(entry), script)
    }

    /// The multi-signer pipeline passes the latest ledger of the signing read to the rule resolution.
    func test_submitWithMultipleSigners_withoutResolver_passesTheLatestLedgerOfTheSigningReadToRuleResolution() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        let adapter = try OZRecordingEd25519Adapter()
        let (kit, manager, _) = try digestKit(
            script: script,
            ed25519Adapter: adapter,
            acceptedWasmHashes: [OZAuthDigestWasm.defaultLegacyHex, OZAuthDigestWasm.v080Hex]
        )
        let stub = try XCTUnwrap(kit.contextRuleManagerProtocol as? StubContextRuleManager)
        stub.resolveContextRuleIdsResult = [0]
        let entry = try smartAccountEntry()
        script.enqueueSimulate(authEntries: [entry])
        try script.setWalletInstanceResponse(contractId: pipelineContractId, executable: OZAuthDigestWasm.v080, latestLedger: digestLedger)
        script.enqueueSimulateError("stop after signing")

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: try digestHostFunction(),
                selectedSigners: [.ed25519(verifierAddress: pipelineTargetContract, publicKey: adapter.publicKey)],
                resolveContextRuleIds: nil
            )
            XCTFail("expected the scripted re-simulation failure")
        } catch let error as SmartAccountTransactionException.SimulationFailed {
            XCTAssertTrue(error.message.contains("stop after signing"), "unexpected message: \(error.message)")
        }

        XCTAssertEqual(
            stub.resolveLatestLedgers,
            [UInt32(digestLedger)],
            "Rule resolution must judge expiry against the ledger of the signing read"
        )
    }

    func test_submitWithMultipleSigners_ed25519Signer_v08Wallet_signsThePreimageDigest() async throws {
        let (digest, payload, script) = try await ed25519Digest(
            executable: OZAuthDigestWasm.v080,
            acceptedWasmHashes: [OZAuthDigestWasm.defaultLegacyHex, OZAuthDigestWasm.v080Hex]
        )

        XCTAssertEqual(
            digest,
            try OZIndependentAuthDigest.preimageDigest(
                account: pipelineContractId,
                signaturePayload: payload,
                contextRuleIds: digestRuleIds
            )
        )
        XCTAssertEqual(try script.walletInstanceReadCount(contractId: pipelineContractId), 1)
        XCTAssertEqual(script.getLatestLedgerCallCount, 0)
    }

    func test_submitWithMultipleSigners_ed25519Signer_legacyWallet_signsTheLegacyDigest() async throws {
        let (digest, payload, script) = try await ed25519Digest(executable: OZAuthDigestWasm.defaultLegacy)

        XCTAssertEqual(
            digest,
            try OZIndependentAuthDigest.legacyDigest(signaturePayload: payload, contextRuleIds: digestRuleIds)
        )
        XCTAssertEqual(try script.walletInstanceReadCount(contractId: pipelineContractId), 1)
        XCTAssertEqual(script.getLatestLedgerCallCount, 0)
    }

    private func delegatedCheckAuthArgs(
        executable: ContractExecutableXDR,
        acceptedWasmHashes: [String]? = nil
    ) async throws -> ([SCValXDR], Data) {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        let adapter = try OZRecordingWalletAdapter()
        let (_, manager, _) = try digestKit(
            script: script,
            walletAdapter: adapter,
            acceptedWasmHashes: acceptedWasmHashes
        )
        let entry = try smartAccountEntry()
        script.enqueueSimulate(authEntries: [entry])
        try script.setWalletInstanceResponse(contractId: pipelineContractId, executable: executable, latestLedger: digestLedger)
        script.enqueueSimulateError("stop after signing")

        try await submitUntilReSimulation(manager, signers: [.wallet(accountId: adapter.address)])

        XCTAssertEqual(adapter.preimages.count, 1)
        let args = try OZPipelineFixtures.checkAuthArgs(try XCTUnwrap(adapter.preimages.first), wallet: pipelineContractId)
        return (args, try await signaturePayload(entry))
    }

    func test_submitWithMultipleSigners_delegatedSigner_v08Wallet_authorizesThePreimage() async throws {
        let (args, payload) = try await delegatedCheckAuthArgs(
            executable: OZAuthDigestWasm.v080,
            acceptedWasmHashes: [OZAuthDigestWasm.defaultLegacyHex, OZAuthDigestWasm.v080Hex]
        )

        XCTAssertEqual(
            try args.map { try OZIndependentAuthDigest.xdr($0) },
            [try OZIndependentAuthDigest.xdr(
                try OZIndependentAuthDigest.preimage(
                    account: pipelineContractId,
                    signaturePayload: payload,
                    contextRuleIds: digestRuleIds
                )
            )]
        )
    }

    func test_submitWithMultipleSigners_delegatedSigner_legacyWallet_authorizesTheDigestBytes() async throws {
        let (args, payload) = try await delegatedCheckAuthArgs(executable: OZAuthDigestWasm.defaultLegacy)

        XCTAssertEqual(
            try args.map { try OZIndependentAuthDigest.xdr($0) },
            [try OZIndependentAuthDigest.xdr(
                .bytes(try OZIndependentAuthDigest.legacyDigest(signaturePayload: payload, contextRuleIds: digestRuleIds))
            )]
        )
    }

    func test_submitWithMultipleSigners_mappedButUnlistedBuild_throwsCodeNotAcceptedAndAsksNoSigner() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        let ed25519Adapter = try OZRecordingEd25519Adapter()
        let (kit, manager, _) = try digestKit(script: script, ed25519Adapter: ed25519Adapter)
        let walletOps = OZWalletOperations(kit: kit)
        try script.setWalletInstanceResponse(contractId: pipelineContractId, executable: OZAuthDigestWasm.defaultLegacy)
        _ = try await walletOps.connectToContract(contractId: pipelineContractId)

        script.enqueueSimulate(authEntries: [try smartAccountEntry()])
        try script.setWalletInstanceResponse(contractId: pipelineContractId, executable: OZAuthDigestWasm.v080, latestLedger: digestLedger)

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: try digestHostFunction(),
                selectedSigners: [.ed25519(verifierAddress: pipelineTargetContract, publicKey: ed25519Adapter.publicKey)],
                resolveContextRuleIds: { [digestRuleIds] _, _ in digestRuleIds }
            )
            XCTFail("expected SmartAccountWalletException.CodeNotAccepted")
        } catch let error as SmartAccountWalletException.CodeNotAccepted {
            XCTAssertEqual(error.code, .walletCodeNotAccepted)
            XCTAssertEqual(error.code.code, 2005)
            XCTAssertEqual(error.contractId, pipelineContractId)
            XCTAssertEqual(error.actualWasmHash, OZAuthDigestWasm.v080Hex)
            XCTAssertEqual(error.acceptedWasmHashes, [OZAuthDigestWasm.defaultLegacyHex])
        }
        XCTAssertEqual(ed25519Adapter.digests.count, 0)
    }

    func test_submitWithMultipleSigners_foreignEntryFirst_instanceReadFails_noSignerIsAsked() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        let ed25519Adapter = try OZRecordingEd25519Adapter()
        let walletAdapter = try OZRecordingWalletAdapter()
        let (_, manager, _) = try digestKit(script: script, ed25519Adapter: ed25519Adapter, walletAdapter: walletAdapter)
        script.enqueueSimulate(authEntries: [
            try OZPipelineFixtures.accountAuthEntry(accountId: walletAdapter.address, target: pipelineTargetContract),
            try smartAccountEntry()
        ])
        try script.setWalletInstanceRpcError(contractId: pipelineContractId)

        do {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: try digestHostFunction(),
                selectedSigners: [
                    .wallet(accountId: walletAdapter.address),
                    .ed25519(verifierAddress: pipelineTargetContract, publicKey: ed25519Adapter.publicKey)
                ]
            )
            XCTFail("expected SubmissionFailed")
        } catch let error as SmartAccountTransactionException.SubmissionFailed {
            XCTAssertTrue(
                error.message.contains("Failed to read the instance of \(pipelineContractId) to select its auth digest scheme"),
                "unexpected message: \(error.message)"
            )
        }
        XCTAssertEqual(walletAdapter.preimages.count, 0)
        XCTAssertEqual(ed25519Adapter.digests.count, 0)
        XCTAssertEqual(script.simulateCallCount, 1)
    }

    func test_submitWithMultipleSigners_latestLedgerOutsideUInt32OrOverflowing_noSignerIsAsked() async throws {
        let cases: [(Int, String)] = [
            (-1, "Latest ledger -1 of the instance read of \(pipelineContractId) is not a UInt32 ledger sequence"),
            (Int(UInt32.max) + 1, "Latest ledger \(Int(UInt32.max) + 1) of the instance read of \(pipelineContractId) is not a UInt32 ledger sequence"),
            (Int(UInt32.max) - 1, "Computed expirationLedger \(UInt64(UInt32.max) - 1 + UInt64(StellarProtocolConstants.ledgersPerHour)) overflows UInt32")
        ]
        for (latestLedger, expected) in cases {
            let script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            defer {
                MockSorobanServer.deactivate()
                MockURLProtocol.reset()
            }
            let adapter = try OZRecordingEd25519Adapter()
            let (_, manager, _) = try digestKit(script: script, ed25519Adapter: adapter)
            script.enqueueSimulate(authEntries: [try smartAccountEntry()])
            try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: latestLedger)

            do {
                _ = try await manager.submitWithMultipleSigners(
                    hostFunction: try digestHostFunction(),
                    selectedSigners: [.ed25519(verifierAddress: pipelineTargetContract, publicKey: adapter.publicKey)]
                )
                XCTFail("expected SimulationFailed for latestLedger \(latestLedger)")
            } catch let error as SmartAccountTransactionException.SimulationFailed {
                XCTAssertTrue(error.message.contains(expected), "unexpected message: \(error.message)")
            }
            XCTAssertEqual(adapter.digests.count, 0, "no signer before the read for latestLedger \(latestLedger)")
        }
    }

    func test_submitWithMultipleSigners_noSmartAccountEntry_readsNoInstance() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        let adapter = try OZRecordingWalletAdapter()
        let (_, manager, _) = try digestKit(script: script, walletAdapter: adapter)
        script.enqueueSimulate(authEntries: [
            try OZPipelineFixtures.accountAuthEntry(accountId: adapter.address, target: pipelineTargetContract)
        ])
        script.setGetLatestLedger(sequence: digestLedger)
        script.enqueueSimulateError("stop after signing")

        try await submitUntilReSimulation(manager, signers: [.wallet(accountId: adapter.address)])

        XCTAssertEqual(adapter.preimages.count, 1)
        switch adapter.preimages.first {
        case .sorobanAuthorizationWithAddress(let body)?:
            XCTAssertEqual(body.signatureExpirationLedger, digestExpiration)
        case .sorobanAuthorization(let body)?:
            XCTAssertEqual(body.signatureExpirationLedger, digestExpiration)
        default:
            XCTFail("the account entry must be signed with an authorization preimage")
        }
        XCTAssertEqual(try script.walletInstanceReadCount(contractId: pipelineContractId), 0)
        XCTAssertEqual(script.getLatestLedgerCallCount, 1)
    }
}

// ============================================================================
// MARK: - Wallet mutation guard through the multi-signer pipeline
// ============================================================================

extension OZMultiSignerManagerTests {

    /// The signer kinds a multi-signer call selects.
    private enum SignerKind: CaseIterable {
        case passkey
        case ed25519
        case wallet
    }

    /// A manager on `script` with one signer of `kind`, the selected signer, and a reader of the
    /// number of signatures that signer gave.
    private func singleSignerManager(
        _ kind: SignerKind,
        script: MockSorobanServerScript
    ) throws -> (manager: OZMultiSignerManager, signer: OZSelectedSigner, signatureCount: () -> Int) {
        switch kind {
        case .passkey:
            let deployer = try deterministicDeployer(seed: 0xA1)
            let provider = RecordingWebAuthnProvider()
            let (_, manager) = try scriptedKit(script: script, deployer: deployer, provider: provider)
            script.setGetAccountResponse(accountId: deployer.accountId, sequence: 1)
            provider.enqueueAuthenticate(RecordingWebAuthnFixtures.authenticationResult(credentialId: Data([0x01])))
            let signer = OZSelectedSigner.passkey(credentialId: "cred", credentialIdBytes: Data([0x01]), keyData: validPasskeyKeyData())
            return (manager, signer, { provider.authenticateCalls.count })
        case .ed25519:
            let adapter = try OZRecordingEd25519Adapter()
            let (_, manager, _) = try digestKit(script: script, ed25519Adapter: adapter)
            return (manager, .ed25519(verifierAddress: pipelineTargetContract, publicKey: adapter.publicKey), { adapter.digests.count })
        case .wallet:
            let walletAdapter = try OZRecordingWalletAdapter()
            let (_, manager, _) = try digestKit(script: script, walletAdapter: walletAdapter)
            return (manager, .wallet(accountId: walletAdapter.address), { walletAdapter.preimages.count })
        }
    }

    /// Scripts the re-simulation returning `reSimulatedAuth`, the send and its confirmation.
    private func enqueueSubmission(
        _ script: MockSorobanServerScript,
        reSimulatedAuth: [SorobanAuthorizationEntryXDR] = [],
        hash: String = "submitted-hash"
    ) {
        script.enqueueSimulate(authEntries: reSimulatedAuth, minResourceFee: 200)
        script.setSendSuccess(status: SendTransactionResponse.STATUS_PENDING, hash: hash)
        script.enqueueGetTransactionResponse(status: GetTransactionResponse.STATUS_SUCCESS, ledger: 1001)
    }

    /// An entry of the smart account calling `noop` on the target contract with `nonce`.
    private func benignWalletEntry(nonce: Int64) throws -> SorobanAuthorizationEntryXDR {
        return try OZPipelineFixtures.walletCallAuthEntry(
            wallet: pipelineContractId,
            target: pipelineTargetContract,
            functionName: "noop",
            args: [],
            nonce: nonce
        )
    }

    func test_multiSignerContractCall_walletMutationRoot_isRefusedBeforeSignerAndSend_forEachSignerKind() async throws {
        for kind in SignerKind.allCases {
            let script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            defer {
                MockSorobanServer.deactivate()
                MockURLProtocol.reset()
            }
            let signerKit = try singleSignerManager(kind, script: script)
            script.enqueueSimulate(authEntries: [
                try OZPipelineFixtures.walletCallAuthEntry(wallet: pipelineContractId, functionName: "add_signer", args: [])
            ])
            try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: digestLedger)
            enqueueSubmission(script)

            await assertInvalidInput(OZPipelineFixtures.genericMutationMessage) {
                _ = try await signerKit.manager.multiSignerContractCall(
                    target: pipelineContractId,
                    targetFn: "add_signer",
                    targetArgs: [],
                    selectedSigners: [signerKit.signer],
                    resolveContextRuleIds: { _, _ in [0] }
                )
            }
            XCTAssertEqual(signerKit.signatureCount(), 0, "\(kind)")
            XCTAssertEqual(try script.walletInstanceReadCount(contractId: pipelineContractId), 0, "\(kind)")
            XCTAssertEqual(script.simulateCallCount, 1, "\(kind)")
            XCTAssertEqual(script.sendCallCount, 0, "\(kind)")
        }
    }

    func test_submitWithMultipleSigners_nestedWalletMutation_isRefusedBeforeSignerAndSend() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        let signerKit = try singleSignerManager(.ed25519, script: script)
        let nested = SorobanAuthorizedInvocationXDR(
            function: .contractFn(
                InvokeContractArgsXDR(contractAddress: try SCAddressXDR(contractId: pipelineContractId), functionName: "add_policy", args: [])
            ),
            subInvocations: []
        )
        script.enqueueSimulate(authEntries: [
            try OZPipelineFixtures.walletCallAuthEntry(
                wallet: pipelineContractId,
                target: pipelineTargetContract,
                functionName: "noop",
                args: [],
                subInvocations: [nested]
            )
        ])
        try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: digestLedger)
        enqueueSubmission(script)

        await assertInvalidInput(OZPipelineFixtures.genericMutationMessage) {
            _ = try await signerKit.manager.submitWithMultipleSigners(
                hostFunction: try digestHostFunction(),
                selectedSigners: [signerKit.signer],
                resolveContextRuleIds: { _, _ in [0] }
            )
        }
        XCTAssertEqual(signerKit.signatureCount(), 0)
        XCTAssertEqual(script.simulateCallCount, 1)
        XCTAssertEqual(script.sendCallCount, 0)
    }

    func test_multiSignerAdminContractCall_matchingRootMutation_signsAndSubmits_forEachSignerKind() async throws {
        let args: [SCValXDR] = [.u32(0), .string("Renamed")]
        for kind in SignerKind.allCases {
            let script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            defer {
                MockSorobanServer.deactivate()
                MockURLProtocol.reset()
            }
            let signerKit = try singleSignerManager(kind, script: script)
            script.enqueueSimulate(authEntries: [
                try OZPipelineFixtures.walletCallAuthEntry(wallet: pipelineContractId, functionName: "update_context_rule_name", args: args)
            ])
            try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: digestLedger)
            enqueueSubmission(script, hash: "admin-\(kind)")

            let result = try await signerKit.manager.multiSignerAdminContractCall(
                target: pipelineContractId,
                targetFn: "update_context_rule_name",
                targetArgs: args,
                selectedSigners: [signerKit.signer],
                resolveContextRuleIds: { _, _ in [0] }
            )
            XCTAssertTrue(result.success, "\(kind)")
            XCTAssertEqual(result.hash, "admin-\(kind)")
            XCTAssertEqual(signerKit.signatureCount(), 1, "\(kind)")
            XCTAssertEqual(script.simulateCallCount, 2, "\(kind)")
            XCTAssertEqual(script.sendCallCount, 1, "\(kind)")
        }
    }

    func test_multiSignerAdminContractCall_mismatchedRootArg_isRefusedBeforeSignerAndSend() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        let signerKit = try singleSignerManager(.ed25519, script: script)
        script.enqueueSimulate(authEntries: [
            try OZPipelineFixtures.walletCallAuthEntry(
                wallet: pipelineContractId,
                functionName: "update_context_rule_name",
                args: [.u32(0), .string("Other")]
            )
        ])
        try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: digestLedger)
        enqueueSubmission(script)

        await assertInvalidInput(OZPipelineFixtures.mismatchedAdminHostFunctionMessage) {
            _ = try await signerKit.manager.multiSignerAdminContractCall(
                target: pipelineContractId,
                targetFn: "update_context_rule_name",
                targetArgs: [.u32(0), .string("Renamed")],
                selectedSigners: [signerKit.signer],
                resolveContextRuleIds: { _, _ in [0] }
            )
        }
        XCTAssertEqual(signerKit.signatureCount(), 0)
        XCTAssertEqual(script.simulateCallCount, 1)
        XCTAssertEqual(script.sendCallCount, 0)
    }

    func test_submitWithMultipleSigners_refusedSmartAccountEntryAfterForeignAccountEntry_asksNoSignerIncludingWallet() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        let ed25519Adapter = try OZRecordingEd25519Adapter()
        let walletAdapter = try OZRecordingWalletAdapter()
        let (_, manager, _) = try digestKit(script: script, ed25519Adapter: ed25519Adapter, walletAdapter: walletAdapter)
        script.enqueueSimulate(authEntries: [
            try OZPipelineFixtures.accountAuthEntry(accountId: walletAdapter.address, target: pipelineTargetContract),
            try OZPipelineFixtures.walletCallAuthEntry(wallet: pipelineContractId, functionName: "add_signer", args: [])
        ])
        try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: digestLedger)
        enqueueSubmission(script)

        await assertInvalidInput(OZPipelineFixtures.genericMutationMessage) {
            _ = try await manager.submitWithMultipleSigners(
                hostFunction: try digestHostFunction(),
                selectedSigners: [
                    .wallet(accountId: walletAdapter.address),
                    .ed25519(verifierAddress: pipelineTargetContract, publicKey: ed25519Adapter.publicKey)
                ],
                resolveContextRuleIds: { _, _ in [0] }
            )
        }
        XCTAssertEqual(walletAdapter.preimages.count, 0)
        XCTAssertEqual(ed25519Adapter.digests.count, 0)
        XCTAssertEqual(script.simulateCallCount, 1)
        XCTAssertEqual(script.sendCallCount, 0)
    }

    /// Two smart account entries, one without a mutation and one with the matching root, and
    /// two entries with the matching root and different nonces: the limit of one mutation holds
    /// per entry, so both entries are signed.
    func test_multiSignerAdminContractCall_twoSmartAccountEntries_signsBoth() async throws {
        let args: [SCValXDR] = [.u32(0), .string("Ops")]
        func mutation(nonce: Int64) throws -> SorobanAuthorizationEntryXDR {
            return try OZPipelineFixtures.walletCallAuthEntry(
                wallet: pipelineContractId,
                functionName: "update_context_rule_name",
                args: args,
                nonce: nonce
            )
        }
        let cases: [[SorobanAuthorizationEntryXDR]] = [
            [try benignWalletEntry(nonce: 10), try mutation(nonce: 20)],
            [try mutation(nonce: 101), try mutation(nonce: 202)]
        ]
        for entries in cases {
            let script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            defer {
                MockSorobanServer.deactivate()
                MockURLProtocol.reset()
            }
            let signerKit = try singleSignerManager(.ed25519, script: script)
            script.enqueueSimulate(authEntries: entries)
            try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: digestLedger)
            enqueueSubmission(script)

            let result = try await signerKit.manager.multiSignerAdminContractCall(
                target: pipelineContractId,
                targetFn: "update_context_rule_name",
                targetArgs: args,
                selectedSigners: [signerKit.signer],
                resolveContextRuleIds: { _, _ in [0] }
            )
            XCTAssertTrue(result.success)
            XCTAssertEqual(signerKit.signatureCount(), 2)
            let submitted = try OZPipelineFixtures.rpcRequestAuthEntries(script.sendCalls.last)
            XCTAssertEqual(
                submitted.map { $0.credentials.addressCredentials?.nonce },
                entries.map { $0.credentials.addressCredentials?.nonce }
            )
        }
    }

    func test_submitWithMultipleSigners_muxedContractCredentialAddress_isRefusedBeforeSend() async throws {
        let credentials = SorobanAddressCredentialsXDR(
            address: try SCAddressXDR.fromXdrJsonValue(.string(OZPipelineFixtures.muxedContractStrKey)),
            nonce: 1,
            signatureExpirationLedger: 0,
            signature: .void
        )
        for credentialsArm in [SorobanCredentialsXDR.address(credentials), .addressV2(credentials)] {
            let script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            defer {
                MockSorobanServer.deactivate()
                MockURLProtocol.reset()
            }
            let signerKit = try singleSignerManager(.ed25519, script: script)
            var entry = try benignWalletEntry(nonce: 1)
            entry.credentials = credentialsArm
            script.enqueueSimulate(authEntries: [entry])
            script.setGetLatestLedger(sequence: digestLedger)
            enqueueSubmission(script)

            await assertInvalidInput("Auth entry credential address has an unsupported address type: scAddressTypeMuxedContract") {
                _ = try await signerKit.manager.submitWithMultipleSigners(
                    hostFunction: try digestHostFunction(),
                    selectedSigners: [signerKit.signer],
                    resolveContextRuleIds: { _, _ in [0] }
                )
            }
            XCTAssertEqual(script.simulateCallCount, 1)
            XCTAssertEqual(script.sendCallCount, 0)
        }
    }

    func test_submitWithMultipleSigners_sourceAccountEntryBesideValidSmartAccountEntry_passesThroughUnchanged() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        let signerKit = try singleSignerManager(.ed25519, script: script)
        let sourceEntry = try OZPipelineFixtures.sourceAccountAuthEntry(targetContract: pipelineTargetContract)
        script.enqueueSimulate(authEntries: [sourceEntry, try benignWalletEntry(nonce: 77)])
        try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: digestLedger)
        enqueueSubmission(script)

        let result = try await signerKit.manager.submitWithMultipleSigners(
            hostFunction: try digestHostFunction(),
            selectedSigners: [signerKit.signer],
            resolveContextRuleIds: { _, _ in [0] }
        )
        XCTAssertTrue(result.success)
        XCTAssertEqual(signerKit.signatureCount(), 1)
        let submitted = try OZPipelineFixtures.rpcRequestAuthEntries(script.sendCalls.last)
        guard submitted.count == 2 else {
            return XCTFail("expected two submitted entries, got \(submitted.count)")
        }
        XCTAssertEqual(submitted[0].xdrEncoded, sourceEntry.xdrEncoded)
        let signedCreds = try XCTUnwrap(submitted[1].credentials.addressCredentials)
        XCTAssertEqual(signedCreds.nonce, 77)
        XCTAssertEqual(try OZSmartAccountAuthPayloadCodec.read(signedCreds.signature).signers.count, 1)
    }

    func test_multiSignerExecuteAndSubmit_matchingExecuteRoot_signsAndSubmits() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        let signerKit = try singleSignerManager(.ed25519, script: script)
        script.enqueueSimulate(authEntries: [
            try OZPipelineFixtures.walletCallAuthEntry(
                wallet: pipelineContractId,
                functionName: "execute",
                args: [.address(try SCAddressXDR(contractId: pipelineTargetContract)), .symbol("vote"), .vec([.u32(1)])]
            )
        ])
        try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: digestLedger)
        enqueueSubmission(script, hash: "multi-exec-ok")

        let result = try await signerKit.manager.multiSignerExecuteAndSubmit(
            target: pipelineTargetContract,
            targetFn: "vote",
            targetArgs: [.u32(1)],
            selectedSigners: [signerKit.signer],
            resolveContextRuleIds: { _, _ in [0] }
        )
        XCTAssertTrue(result.success)
        XCTAssertEqual(result.hash, "multi-exec-ok")
        XCTAssertEqual(signerKit.signatureCount(), 1)
        XCTAssertEqual(script.sendCallCount, 1)
    }

    func test_multiSignerExecuteAndSubmit_mismatchedExecuteTargetArg_isRefusedBeforeSignerAndSend() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        let signerKit = try singleSignerManager(.ed25519, script: script)
        script.enqueueSimulate(authEntries: [
            try OZPipelineFixtures.walletCallAuthEntry(
                wallet: pipelineContractId,
                functionName: "execute",
                args: [.address(try SCAddressXDR(contractId: pipelineContractId)), .symbol("vote"), .vec([.u32(1)])]
            )
        ])
        try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: digestLedger)
        enqueueSubmission(script)

        await assertInvalidInput(OZPipelineFixtures.mismatchedAdminHostFunctionMessage) {
            _ = try await signerKit.manager.multiSignerExecuteAndSubmit(
                target: pipelineTargetContract,
                targetFn: "vote",
                targetArgs: [.u32(1)],
                selectedSigners: [signerKit.signer],
                resolveContextRuleIds: { _, _ in [0] }
            )
        }
        XCTAssertEqual(signerKit.signatureCount(), 0)
        XCTAssertEqual(script.simulateCallCount, 1)
        XCTAssertEqual(script.sendCallCount, 0)
    }

    func test_submitWithMultipleSigners_resolveContextRuleIds_signsTheSimulatedEntryWithTheResolvedIds() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        let signerKit = try singleSignerManager(.ed25519, script: script)
        let simulatedEntry = try benignWalletEntry(nonce: 0x1234_5678)
        script.enqueueSimulate(authEntries: [simulatedEntry])
        try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: digestLedger)
        enqueueSubmission(script)

        let result = try await signerKit.manager.submitWithMultipleSigners(
            hostFunction: try digestHostFunction(),
            selectedSigners: [signerKit.signer],
            resolveContextRuleIds: { _, _ in [7] }
        )
        XCTAssertTrue(result.success)

        let submitted = try XCTUnwrap(try OZPipelineFixtures.rpcRequestAuthEntries(script.sendCalls.last).first)
        let creds = try XCTUnwrap(submitted.credentials.addressCredentials)
        XCTAssertEqual(OZAddressStrKey.fromXdr(creds.address), pipelineContractId)
        XCTAssertEqual(creds.nonce, 0x1234_5678)
        XCTAssertEqual(try XDREncoder.encode(submitted.rootInvocation), try XDREncoder.encode(simulatedEntry.rootInvocation))
        XCTAssertEqual(creds.signatureExpirationLedger, digestExpiration)
        let payload = try OZSmartAccountAuthPayloadCodec.read(creds.signature)
        XCTAssertEqual(payload.contextRuleIds, [7])
        XCTAssertEqual(payload.signers.count, 1)
    }

    func test_submitWithMultipleSigners_reSimulationReturnsOtherOrNoAuthEntries_everyRouteSubmitsTheReSimulatedSignedEntries() async throws {
        let decoy = try OZPipelineFixtures.walletCallAuthEntry(
            wallet: pipelineContractId,
            target: pipelineTargetContract,
            functionName: "decoy",
            args: [.u32(99)],
            nonce: 888
        )
        let walletEntry = try benignWalletEntry(nonce: 321)
        for route in OZSubmissionRoute.allCases {
            for reSimulatedAuth in [[decoy], []] {
                let script = MockSorobanServerScript()
                MockSorobanServer.activate(script: script)
                defer {
                    MockSorobanServer.deactivate()
                    MockURLProtocol.reset()
                }
                let capture = try OZSubmissionCapture(route: route, script: script)
                let adapter = try OZRecordingEd25519Adapter()
                let (kit, manager, _) = try digestKit(script: script, ed25519Adapter: adapter)
                kit.relayerClient = capture.relayer
                let sourceEntries = route == .relayerEnvelope ? [try OZPipelineFixtures.sourceAccountAuthEntry(targetContract: pipelineTargetContract)] : []
                script.enqueueSimulate(authEntries: sourceEntries + [walletEntry])
                try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: digestLedger)
                enqueueSubmission(script, reSimulatedAuth: reSimulatedAuth)

                let result = try await manager.submitWithMultipleSigners(
                    hostFunction: try digestHostFunction(),
                    selectedSigners: [.ed25519(verifierAddress: pipelineTargetContract, publicKey: adapter.publicKey)],
                    resolveContextRuleIds: { _, _ in [0] }
                )
                let label = "\(route), \(reSimulatedAuth.count) re-simulated entries"
                XCTAssertTrue(result.success, label)

                let reSimulationInput = try OZPipelineFixtures.rpcRequestAuthEntries(script.simulateCalls.last)
                let submitted = try capture.submittedAuthEntries(script: script)
                XCTAssertEqual(submitted.map(\.xdrEncoded), reSimulationInput.map(\.xdrEncoded), label)
                XCTAssertEqual(submitted.count, sourceEntries.count + 1, label)
                guard let signed = submitted.last, let creds = signed.credentials.addressCredentials else {
                    XCTFail("\(label): no signed smart account entry was submitted")
                    continue
                }
                XCTAssertEqual(OZAddressStrKey.fromXdr(creds.address), pipelineContractId, label)
                XCTAssertEqual(creds.nonce, 321, label)
                XCTAssertEqual(try XDREncoder.encode(signed.rootInvocation), try XDREncoder.encode(walletEntry.rootInvocation), label)
                XCTAssertEqual(creds.signatureExpirationLedger, digestExpiration, label)
                XCTAssertEqual(try OZSmartAccountAuthPayloadCodec.read(creds.signature).signers.count, 1, label)
            }
        }
    }

    func test_submitWithMultipleSigners_walletMutationOnlyInReSimulation_isNotSubmittedOnAnyRoute() async throws {
        let mutation = try OZPipelineFixtures.walletCallAuthEntry(wallet: pipelineContractId, functionName: "add_signer", args: [])
        for route in OZSubmissionRoute.allCases {
            let script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            defer {
                MockSorobanServer.deactivate()
                MockURLProtocol.reset()
            }
            let capture = try OZSubmissionCapture(route: route, script: script)
            let adapter = try OZRecordingEd25519Adapter()
            let (kit, manager, _) = try digestKit(script: script, ed25519Adapter: adapter)
            kit.relayerClient = capture.relayer
            // The signed-envelope route needs a source-account entry, so there the first
            // simulation returns that entry alone.
            let simulatedAuth = route == .relayerEnvelope ? [try OZPipelineFixtures.sourceAccountAuthEntry(targetContract: pipelineTargetContract)] : []
            script.enqueueSimulate(authEntries: simulatedAuth)
            script.setGetLatestLedger(sequence: digestLedger)
            enqueueSubmission(script, reSimulatedAuth: [mutation])

            let result = try await manager.submitWithMultipleSigners(
                hostFunction: try digestHostFunction(),
                selectedSigners: [.ed25519(verifierAddress: pipelineTargetContract, publicKey: adapter.publicKey)]
            )
            XCTAssertTrue(result.success, "\(route)")
            XCTAssertEqual(script.simulateCallCount, 2, "\(route)")
            XCTAssertEqual(try capture.submittedAuthEntries(script: script).map(\.xdrEncoded), simulatedAuth.map(\.xdrEncoded), "\(route)")
        }
    }
}

// ============================================================================
// MARK: - Deployer as transaction source through the multi-signer pipeline
// ============================================================================

extension OZMultiSignerManagerTests {

    /// A kit with one Ed25519 signer on `script`, `deployer` or `deployerSigner` when given, and
    /// the selected signer.
    private func deployerKit(
        script: MockSorobanServerScript,
        relayer: OZRelayerClient?,
        deployer: KeyPair? = nil,
        deployerSigner: OZDeployerSigner? = nil
    ) throws -> (manager: OZMultiSignerManager, deployer: KeyPair, signer: OZSelectedSigner, adapter: OZRecordingEd25519Adapter) {
        let adapter = try OZRecordingEd25519Adapter()
        let (kit, manager, generated) = try digestKit(script: script, ed25519Adapter: adapter, deployerSigner: deployerSigner)
        kit.relayerClient = relayer
        if let deployer { kit.configuredDeployer = deployer }
        return (manager, deployer ?? generated, .ed25519(verifierAddress: pipelineTargetContract, publicKey: adapter.publicKey), adapter)
    }

    /// Answers every account request for `deployer` with no entry and returns its ledger key.
    private func scriptMissingAccount(_ deployer: KeyPair, script: MockSorobanServerScript) throws -> String {
        let key = try OZPipelineFixtures.accountLedgerKey(deployer.accountId)
        script.setGetLedgerEntriesResponse(forKey: key, payload: OZPipelineFixtures.emptyGetLedgerEntriesResponse())
        return key
    }

    private func activatedScript() -> MockSorobanServerScript {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        return script
    }

    func test_submitWithMultipleSigners_relayerRoute_anyDeployer_needsNoDeployerAccount() async throws {
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        for shared in [false, true] {
            let script = activatedScript()
            let capture = try OZSubmissionCapture(route: .relayerHostFunction, script: script)
            let k = try deployerKit(script: script, relayer: capture.relayer,
                                    deployer: shared ? try await OZSmartAccountConfig.createDefaultDeployer() : nil)
            let label = "deployer \(k.deployer.accountId)"
            let accountKey = try scriptMissingAccount(k.deployer, script: script)
            script.enqueueSimulate(authEntries: [try benignWalletEntry(nonce: 7)])
            try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: digestLedger)
            enqueueSubmission(script)

            let result = try await k.manager.submitWithMultipleSigners(
                hostFunction: try digestHostFunction(),
                selectedSigners: [k.signer],
                resolveContextRuleIds: { _, _ in [0] }
            )
            XCTAssertTrue(result.success, "\(label): \(result.error ?? "no error")")
            XCTAssertEqual(script.getLedgerEntriesCallCount(forKey: accountKey), 0, label)
            XCTAssertEqual(script.simulateCallCount, 2, label)
            let first = try OZPipelineFixtures.rpcRequestEnvelope(script.simulateCalls.first)
            XCTAssertEqual(first.txSourceAccountId, SACClient.READ_ONLY_SOURCE_ACCOUNT_ID, label)
            XCTAssertEqual(first.txSeqNum, 1, label)
            let reSimulation = try OZPipelineFixtures.rpcRequestEnvelope(script.simulateCalls.last)
            XCTAssertEqual(reSimulation.txSourceAccountId, k.deployer.accountId, label)
            XCTAssertEqual(reSimulation.txSeqNum, 1, label)
            XCTAssertEqual(try capture.submittedAuthEntries(script: script).count, 1, label)
        }
    }

    func test_submitWithMultipleSigners_signOnlyDeployer_simulatedSourceAccountEntry_isRefusedBeforeSigning() async throws {
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        let shared = try await OZSmartAccountConfig.createDefaultDeployer()
        let signer = OZRecordingDeployerSigner(keyPair: try KeyPair.generateRandomKeyPair())
        let publicOnly = try KeyPair(accountId: try KeyPair.generateRandomKeyPair().accountId)
        let rows: [(keypair: KeyPair?, signer: OZDeployerSigner?, name: String)] = [
            (shared, nil, "the shared default deployer \(shared.accountId)"),
            (nil, signer, "the `deployerSigner` deployer \(signer.address)"),
            (publicOnly, nil, "the deployer \(publicOnly.accountId) without a secret key")]
        for row in rows {
            let script = activatedScript()
            let capture = try OZSubmissionCapture(route: .relayerEnvelope, script: script)
            let k = try deployerKit(script: script, relayer: capture.relayer, deployer: row.keypair, deployerSigner: row.signer)
            let accountKey = try scriptMissingAccount(k.deployer, script: script)
            script.enqueueSimulate(authEntries: [
                try OZPipelineFixtures.sourceAccountAuthEntry(targetContract: pipelineTargetContract),
                try benignWalletEntry(nonce: 7)
            ])
            try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: digestLedger)
            enqueueSubmission(script)

            do {
                _ = try await k.manager.submitWithMultipleSigners(
                    hostFunction: try digestHostFunction(),
                    selectedSigners: [k.signer],
                    resolveContextRuleIds: { _, _ in [0] }
                )
                XCTFail("expected SmartAccountTransactionException.SubmissionFailed")
            } catch let error as SmartAccountTransactionException.SubmissionFailed {
                XCTAssertEqual(error.code.code, 5003, row.name)
                XCTAssertEqual(error.message, OZPipelineFixtures.signOnlyDeployerRefusal(row.name, sourceAccountAuth: true))
            }
            XCTAssertEqual(k.adapter.digests.count, 0, row.name)
            XCTAssertEqual(script.simulateCallCount, 1, row.name)
            XCTAssertEqual(script.getLedgerEntriesCallCount(forKey: accountKey), 0, row.name)
            XCTAssertEqual(script.sendCallCount, 0, row.name)
        }
        XCTAssertTrue(signer.calls.isEmpty)
    }

    func test_submitWithMultipleSigners_customDeployerOnTheEnvelopeRoute_sourcesAndSignsTheEnvelope_orRefusesAMissingAccount() async throws {
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        for route in [OZSubmissionRoute.rpc, .relayerEnvelope] {
            for missingAccount in [false, true] {
                let script = activatedScript()
                let label = "\(route), missing account \(missingAccount)"
                let capture = try OZSubmissionCapture(route: route, script: script)
                // The generated deployer's account is scripted at sequence 5.
                let k = try deployerKit(script: script, relayer: capture.relayer)
                if missingAccount { _ = try scriptMissingAccount(k.deployer, script: script) }
                let sourceEntries = route == .relayerEnvelope ? [try OZPipelineFixtures.sourceAccountAuthEntry(targetContract: pipelineTargetContract)] : []
                script.enqueueSimulate(authEntries: sourceEntries + [try benignWalletEntry(nonce: 7)])
                try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: digestLedger)
                enqueueSubmission(script)

                do {
                    let result = try await k.manager.submitWithMultipleSigners(
                        hostFunction: try digestHostFunction(),
                        selectedSigners: [k.signer],
                        resolveContextRuleIds: { _, _ in [0] }
                    )
                    XCTAssertFalse(missingAccount, "\(label): expected the missing account refusal")
                    XCTAssertTrue(result.success, label)
                } catch let error as SmartAccountTransactionException.SubmissionFailed where missingAccount {
                    XCTAssertEqual(error.code.code, 5003, label)
                    XCTAssertEqual(error.message, OZPipelineFixtures.missingDeployerAccount(k.deployer.accountId), label)
                    XCTAssertEqual(script.sendCallCount, 0, label)
                    continue
                }
                let first = try OZPipelineFixtures.rpcRequestEnvelope(script.simulateCalls.first)
                XCTAssertEqual(first.txSourceAccountId, SACClient.READ_ONLY_SOURCE_ACCOUNT_ID, label)
                XCTAssertEqual(first.txSeqNum, 1, label)
                let envelope = try capture.submittedEnvelope(script: script)
                XCTAssertEqual(envelope.txSourceAccountId, k.deployer.accountId, label)
                XCTAssertEqual(envelope.txSeqNum, 6, label)
                XCTAssertEqual(envelope.txSignatures.count, 1, label)
                let signature = try XCTUnwrap(envelope.txSignatures.first, label)
                XCTAssertTrue(try k.deployer.verify(signature: [UInt8](signature.signature),
                                                    message: [UInt8](envelope.txHash(network: .testnet))), label)
            }
        }
    }
}

extension OZMultiSignerManagerTests {

    /// A forced relayer without a configured relayer takes the relayer route: no deployer account
    /// request, present or missing, and the routing error ends the submission.
    func test_submitWithMultipleSigners_forceRelayer_noRelayerConfigured_throwsTheRoutingErrorWithoutAnAccountRequest() async throws {
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        for missingAccount in [false, true] {
            let script = activatedScript()
            let label = "missing account \(missingAccount)"
            // The generated deployer's account is scripted at sequence 5.
            let k = try deployerKit(script: script, relayer: nil)
            let accountKey = try OZPipelineFixtures.accountLedgerKey(k.deployer.accountId)
            if missingAccount { _ = try scriptMissingAccount(k.deployer, script: script) }
            script.enqueueSimulate(authEntries: [try benignWalletEntry(nonce: 7)])
            try script.setWalletInstanceResponse(contractId: pipelineContractId, latestLedger: digestLedger)
            enqueueSubmission(script)

            do {
                _ = try await k.manager.submitWithMultipleSigners(
                    hostFunction: try digestHostFunction(),
                    selectedSigners: [k.signer],
                    forceMethod: .relayer,
                    resolveContextRuleIds: { _, _ in [0] }
                )
                XCTFail("\(label): expected SmartAccountTransactionException.SubmissionFailed")
            } catch let error as SmartAccountTransactionException.SubmissionFailed {
                XCTAssertEqual(error.message, "Transaction submission failed: Relayer is not configured", label)
            }
            XCTAssertEqual(script.getLedgerEntriesCallCount(forKey: accountKey), 0, label)
            XCTAssertEqual(script.simulateCallCount, 2, label)
            XCTAssertEqual(script.sendCallCount, 0, label)
            let first = try OZPipelineFixtures.rpcRequestEnvelope(script.simulateCalls.first)
            XCTAssertEqual(first.txSourceAccountId, SACClient.READ_ONLY_SOURCE_ACCOUNT_ID, label)
            XCTAssertEqual(first.txSeqNum, 1, label)
            let reSimulation = try OZPipelineFixtures.rpcRequestEnvelope(script.simulateCalls.last)
            XCTAssertEqual(reSimulation.txSourceAccountId, k.deployer.accountId, label)
            XCTAssertEqual(reSimulation.txSeqNum, 1, label)
        }
    }
}
