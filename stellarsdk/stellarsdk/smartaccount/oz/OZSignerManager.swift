//
//  OZSignerManager.swift
//  stellarsdk
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import Foundation


/// Internal collaborator surface used by ``OZSignerManager`` to resolve a signer's
/// on-chain numeric identifier via the kit's context-rule manager.
internal protocol OZContextRuleParser: AnyObject, Sendable {

    func getContextRule(contextRuleId: UInt32) async throws -> SCValXDR

    func parseContextRule(_ scVal: SCValXDR) throws -> OZParsedContextRule
}


/// WebAuthn registration result and on-chain transaction outcome from adding a new passkey signer.
public struct OZAddPasskeySignerResult: Sendable, Hashable {

    /// Base64URL-encoded credential identifier (no padding).
    public let credentialId: String

    /// Uncompressed secp256r1 public key (65 bytes, starting with `0x04`).
    public let publicKey: Data

    /// Outcome of the on-chain signer-addition transaction.
    public let transactionResult: OZTransactionResult

    public init(
        credentialId: String,
        publicKey: Data,
        transactionResult: OZTransactionResult
    ) {
        self.credentialId = credentialId
        self.publicKey = publicKey
        self.transactionResult = transactionResult
    }

    /// Field-by-field equality using a constant-time comparison for the
    /// `publicKey` bytes so the comparison cost does not depend on where the
    /// first differing byte sits in the buffer.
    public static func == (lhs: OZAddPasskeySignerResult, rhs: OZAddPasskeySignerResult) -> Bool {
        if lhs.credentialId != rhs.credentialId { return false }
        if lhs.transactionResult != rhs.transactionResult { return false }
        return lhs.publicKey.constantTimeEquals(rhs.publicKey)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(credentialId)
        hasher.combine(publicKey)
        hasher.combine(transactionResult)
    }
}


/// Manager for signer operations on OpenZeppelin Smart Accounts.
///
/// Manages the signer set bound to a context rule. Supported signer kinds:
/// - WebAuthn passkeys (secp256r1, verified through a verifier contract)
/// - Delegated signers (`G…` accounts or `C…` contracts via `require_auth`)
/// - Ed25519 signers (32-byte keys verified by a verifier contract)
///
/// All state-changing methods accept an optional `selectedSigners` list. An
/// empty list routes through the single-signer path (connected passkey);
/// a non-empty list routes through the multi-signer ceremony coordinator.
///
/// The manager itself performs no on-chain state mutation; effects flow through
/// the kit's transaction operations or the multi-signer submitter.
///
/// Example:
/// ```swift
/// let result = try await kit.signerManager.addDelegated(
///     contextRuleId: 0,
///     address: "GA7QYNF7SOWQ..."
/// )
/// ```
///
/// Public async throwing calls end with `CancellationError` when the caller's task is cancelled.
/// A transaction already submitted stays submitted; the `transactionSubmitted` event
/// carries its hash even if the call subsequently ends with cancellation.
public final class OZSignerManager: OZManagerHelpers, @unchecked Sendable {

    // MARK: - Stored properties

    let kit: OZSmartAccountKitProtocol

    /// Context-rule parser consulted when ``removeSignerBySigner(contextRuleId:signer:selectedSigners:forceMethod:resolveContextRuleIds:)``
    /// needs to resolve a signer value to its on-chain numeric identifier.
    ///
    /// Optional so the manager can be constructed and unit-tested without
    /// wiring the full context-rule manager. When `nil`, calls that require
    /// the parser throw a configuration error so the misconfiguration is
    /// surfaced at the call site rather than producing a confusing runtime
    /// failure deeper in the resolution path.
    private let contextRuleParser: OZContextRuleParser?

    /// WebAuthn provider override used by ``addNewPasskeySigner(contextRuleId:userName:selectedSigners:forceMethod:resolveContextRuleIds:)``
    /// when the caller wants to drive the registration ceremony through an
    /// adapter other than the one configured on the kit. When `nil`, the
    /// provider from the kit configuration is used.
    private let webauthnProviderOverride: WebAuthnProvider?

    /// Credential manager used by ``addNewPasskeySigner(contextRuleId:userName:selectedSigners:forceMethod:resolveContextRuleIds:)``
    /// to persist the new credential in the `pending` deployment state. When
    /// `nil`, the credential manager exposed on the kit is used.
    ///
    /// The override exists so tests can drive the new-passkey flow without
    /// instantiating the concrete ``OZCredentialManager`` and its storage
    /// adapter dependency graph.
    private let credentialManagerOverride: OZCredentialManagerProtocol?

    // MARK: - Initialization

    /// Internal initializer; instances are constructed by `OZSmartAccountKit`.
    internal init(
        kit: OZSmartAccountKitProtocol,
        contextRuleParser: OZContextRuleParser? = nil,
        webauthnProvider: WebAuthnProvider? = nil,
        credentialManager: OZCredentialManagerProtocol? = nil
    ) {
        self.kit = kit
        self.contextRuleParser = contextRuleParser
        self.webauthnProviderOverride = webauthnProvider
        self.credentialManagerOverride = credentialManager
    }

    // MARK: - Add Signers (high-level)

    /// Registers a new WebAuthn passkey and adds it as a signer to a context
    /// rule.
    ///
    /// Needs a connection made with a passkey whose stored record holds this device's
    /// approval of the connected wallet, and checks it, the WebAuthn provider and the
    /// existence of the context rule before the registration ceremony. On a connection made
    /// with ``OZWalletOperations/connectToContract(contractId:)``, use
    /// ``addPasskey(contextRuleId:publicKey:credentialId:selectedSigners:forceMethod:resolveContextRuleIds:)``.
    ///
    /// After the ceremony the manager validates the new public key, stores the passkey's
    /// record as `.pending` with the context rule ID and the wallet's birth WASM, which marks
    /// an addition, emits ``OZSmartAccountEvent/credentialCreated(credential:)``, and submits
    /// `add_signer`. The record keeps the addition's transaction hash once the transaction is
    /// sent. The outcome decides the record:
    /// - The transaction did not leave the device, or the relayer or the RPC refused it: the
    ///   record becomes `.failed`.
    /// - The outcome is unknown, a polling timeout included: the record stays `.pending` with
    ///   the hash, and the result is failed with that hash and the reason; when every poll
    ///   failed with a request error, the call throws that failure instead. A later connect or
    ///   ``OZCredentialManager/sync(credentialId:)`` approves the passkey once its signer is on
    ///   chain.
    /// - The network included the transaction: the stored rule is read. When it holds the new
    ///   signer exactly once, the record becomes this device's approval of the wallet; otherwise
    ///   it stays `.pending` after a successful transaction and becomes `.failed` after a failed one.
    ///   A failed rule read leaves it `.pending` and is thrown.
    ///
    /// Retry a `.failed` addition with
    /// ``addPasskey(contextRuleId:publicKey:credentialId:selectedSigners:forceMethod:resolveContextRuleIds:)``
    /// and the record's key; sync then approves it.
    ///
    /// The wallet authorizes the change through one of its context rules, which automatic
    /// resolution or `resolveContextRuleIds` selects; it need not be the rule the change edits.
    /// In single-signer mode the user is prompted twice: for the registration and for the
    /// authorization.
    ///
    /// - Parameters:
    ///   - contextRuleId: Context-rule identifier the new signer is being
    ///     added to (zero is the default rule).
    ///   - userName: User-friendly name for the new passkey (displayed by the
    ///     authenticator).
    ///   - selectedSigners: Optional list of signers participating in the
    ///     on-chain authorization ceremony. Empty (default) routes through
    ///     single-signer submission with the connected passkey credential.
    ///   - forceMethod: Optional submission-method override.
    ///   - resolveContextRuleIds: Optional context-rule resolver override.
    /// - Returns: An ``OZAddPasskeySignerResult`` carrying the credential id,
    ///   the public key, and the on-chain transaction outcome.
    /// - Throws: ``SmartAccountWalletException/NotConnected`` when no wallet is connected;
    ///   ``SmartAccountValidationException/InvalidInput`` on a connection without a passkey,
    ///   for a context rule that does not exist and for a registered key that is not a P-256
    ///   point; ``SmartAccountWalletException/OwnershipUnverified`` without this device's
    ///   approval of the connected wallet; ``WebAuthnException/NotSupported`` when no WebAuthn
    ///   provider is configured; ``WebAuthnException`` when the registration ceremony fails or
    ///   the user cancels; ``SmartAccountCredentialException/AlreadyExists`` when the registered
    ///   credential already approves a wallet; ``SmartAccountStorageException`` when credential
    ///   storage fails; ``SmartAccountTransactionException`` when a request of the addition
    ///   fails, every poll after the send included.
    ///   ``SmartAccountTransactionException/SubmissionFailed`` when the shared default deployer
    ///   or a deployer without a secret key would source the transaction: on the RPC route before the registration; as a signed
    ///   envelope to the relayer before the signing pass, after the registration.
    public func addNewPasskeySigner(
        contextRuleId: UInt32,
        userName: String,
        selectedSigners: [OZSelectedSigner] = [],
        forceMethod: OZSubmissionMethod? = nil,
        resolveContextRuleIds: OZResolveContextRuleIds? = nil
    ) async throws -> OZAddPasskeySignerResult {
        return try await endingCancelledCallAsCancellation {
            try await performAddNewPasskeySigner(contextRuleId: contextRuleId, userName: userName, selectedSigners: selectedSigners, forceMethod: forceMethod, resolveContextRuleIds: resolveContextRuleIds)
        }
    }

    private func performAddNewPasskeySigner(
        contextRuleId: UInt32,
        userName: String,
        selectedSigners: [OZSelectedSigner],
        forceMethod: OZSubmissionMethod?,
        resolveContextRuleIds: OZResolveContextRuleIds?
    ) async throws -> OZAddPasskeySignerResult {
        let wallet = try await approvedPasskeyConnection(
            operation: "addNewPasskeySigner",
            headlessRemedy: " Use addPasskey to add a signer on this connection.",
            approvalRemedy: "; connect with the passkey's prompt, or confirm the passkey with confirmPasskeySigner")

        guard let webauthnProvider = webauthnProviderOverride ?? kit.config.webauthnProvider else {
            throw WebAuthnException.notSupported(
                details: "No WebAuthnProvider configured. Set webauthnProvider in config before calling addNewPasskeySigner()."
            )
        }
        try await requireNotSignOnlyDeployerSource(forceMethod: forceMethod, selectedSigners: selectedSigners)
        guard try await kit.transactionOperations.readContextRule(contractId: wallet.contractId, ruleId: contextRuleId) != nil else {
            throw SmartAccountValidationException.invalidInput(
                field: "contextRuleId",
                reason: "Context rule \(contextRuleId) does not exist on the connected wallet"
            )
        }

        // why: drawing both the WebAuthn challenge and the user-id from the
        // system CSPRNG with strict error propagation prevents a hardware
        // failure from silently producing a predictable zero buffer. The same
        // helper is used by `OZWalletOperations.createWallet` so the two
        // entry points stay aligned on the random-source policy.
        let challengeData = try OZWalletOperations.secureRandomData(count: 32)
        let userIdData = try OZWalletOperations.secureRandomData(count: 32)

        let registrationResult: WebAuthnRegistrationResult
        do {
            registrationResult = try await webauthnProvider.register(
                challenge: challengeData,
                userId: userIdData,
                userName: userName
            )
        } catch let error as WebAuthnException {
            throw error
        } catch {
            throw WebAuthnException.registrationFailed(
                reason: SmartAccountException.messageOf(error) ?? "WebAuthn registration failed",
                cause: error
            )
        }

        let publicKey = try SmartAccountUtils.extractPublicKeyFromRegistration(registrationResult)
        try OZBirthProfile.requireCreatableKeyData(publicKey + registrationResult.credentialId)
        let credentialIdBase64url = registrationResult.credentialId.base64URLEncodedString()
        let credentialManager = credentialManagerOverride ?? kit.credentialManagerProtocol

        // The marker names the rule and the wallet's birth build, so a later connect or sync
        // approves the passkey once its signer is on chain.
        let marker = OZStoredCredential(
            credentialId: credentialIdBase64url,
            publicKey: publicKey,
            contractId: wallet.contractId,
            contextRuleId: contextRuleId,
            birthWasmHash: wallet.birthWasmHash,
            transports: registrationResult.transports,
            deviceType: registrationResult.deviceType,
            backedUp: registrationResult.backedUp
        )
        try await credentialManager.saveAdditionMarker(marker)
        kit.events.emit(.credentialCreated(credential: marker))

        let recorder = OZSubmissionRecorder { [self] hash in
            await recordAddition(of: credentialIdBase64url, OZStoredCredentialUpdate(deploymentTransactionHash: hash))
        }
        let transactionResult: OZTransactionResult
        do {
            transactionResult = try await OZSubmissionRecorder.$current.withValue(recorder) {
                try await addPasskey(
                    contextRuleId: contextRuleId,
                    publicKey: publicKey,
                    credentialId: registrationResult.credentialId,
                    selectedSigners: selectedSigners,
                    forceMethod: forceMethod,
                    resolveContextRuleIds: resolveContextRuleIds
                )
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // The thrown error wins over the unknown outcome it may leave.
            try? await settleAddition(
                marker, credentialId: registrationResult.credentialId, wallet: wallet, ruleId: contextRuleId,
                outcome: recorder.outcome ?? .notSent(reason: SmartAccountException.messageOf(error) ?? "The addition failed"))
            throw error
        }
        let outcome = recorder.outcome ?? .notSent(reason: transactionResult.error ?? "The addition failed")
        try await settleAddition(
            marker, credentialId: registrationResult.credentialId, wallet: wallet, ruleId: contextRuleId, outcome: outcome)
        if let pollingFailure = recorder.pollingFailure {
            // Polls that all failed are thrown, as in the kit; a later connect or sync approves
            // the passkey once its signer is on chain.
            throw SmartAccountTransactionException.submissionFailed(
                reason: transactionResult.error ?? "Polling failed", cause: pollingFailure)
        }

        // An unknown outcome returns the hash that finds the addition, also one the relayer did not name.
        let result: OZTransactionResult
        if case .uncertain(let hash, let reason) = outcome {
            result = OZTransactionResult(success: false, hash: hash, error: transactionResult.error ?? reason)
        } else {
            result = transactionResult
        }
        return OZAddPasskeySignerResult(
            credentialId: credentialIdBase64url,
            publicKey: publicKey,
            transactionResult: result
        )
    }

    /// Records the outcome of the addition of `marker`'s passkey to `wallet`.
    ///
    /// - Throws: The error of a failed rule read after a known outcome.
    private func settleAddition(
        _ marker: OZStoredCredential, credentialId: Data, wallet: PasskeyWallet, ruleId: UInt32,
        outcome: OZSubmissionOutcome
    ) async throws {
        let failed: Bool
        let hash: String?
        switch outcome {
        case .notSent(let reason):
            await recordAddition(of: marker.credentialId, OZStoredCredentialUpdate(deploymentStatus: .failed, deploymentError: reason))
            return
        case .uncertain(let uncertainHash, _):
            if let uncertainHash {
                await recordAddition(of: marker.credentialId, OZStoredCredentialUpdate(deploymentTransactionHash: uncertainHash))
            }
            return
        case .known(let knownHash, let response):
            failed = response.status != GetTransactionResponse.STATUS_SUCCESS
            hash = knownHash
        case .failedOnChain(let knownHash, _):
            failed = true
            hash = knownHash
        }
        // A repeated addition fails on chain while the signer is present, so the rule decides.
        let signer = try OZExternalSigner(verifierAddress: kit.config.webauthnVerifierAddress, keyData: marker.publicKey + credentialId)
        if let read = try await kit.transactionOperations.readContextRule(contractId: wallet.contractId, ruleId: ruleId),
           read.rule.holdsExactly(signer, latestLedger: read.latestLedger) {
            try Task.checkCancellation()
            try await (credentialManagerOverride ?? kit.credentialManagerProtocol).saveRecord(marker.approving(
                contractId: wallet.contractId, birthWasmHash: wallet.birthWasmHash, publicKey: marker.publicKey,
                contextRuleId: ruleId, isPrimary: false, deploymentTransactionHash: hash))
        } else if failed {
            await recordAddition(of: marker.credentialId, OZStoredCredentialUpdate(
                deploymentStatus: .failed, deploymentError: "The addition transaction\(hash.map { " \($0)" } ?? "") failed"))
        }
    }

    /// Writes an addition's record change; a failed write leaves the record as it is.
    private func recordAddition(of credentialId: String, _ updates: OZStoredCredentialUpdate) async {
        let credentialManager = credentialManagerOverride ?? kit.credentialManagerProtocol
        try? await credentialManager.updateCredential(credentialId: credentialId, updates: updates)
    }

    /// The connection of an addition or a confirmation: made with a passkey whose record
    /// holds this device's approval of the connected wallet.
    ///
    /// - Throws: ``SmartAccountValidationException/InvalidInput`` on a connection without a
    ///   passkey; ``SmartAccountWalletException/OwnershipUnverified`` without the approval.
    private func approvedPasskeyConnection(
        operation: String, headlessRemedy: String, approvalRemedy: String
    ) async throws -> PasskeyWallet {
        let connected = try kit.requireConnected()
        guard let credentialId = connected.credentialId else {
            throw SmartAccountValidationException.invalidInput(
                field: "connection",
                reason: "\(operation) needs a connection made with a passkey; this kit is connected with connectToContract.\(headlessRemedy)"
            )
        }
        let credentialManager = credentialManagerOverride ?? kit.credentialManagerProtocol
        guard let record = try await credentialManager.getCredential(credentialId: credentialId),
              record.isApproved(for: connected.contractId), let birthWasmHash = record.birthWasmHash else {
            throw SmartAccountWalletException.ownershipUnverified(
                contractId: connected.contractId, credentialId: credentialId,
                details: "this device holds no approval of the connected wallet for the connected passkey\(approvalRemedy)")
        }
        return PasskeyWallet(contractId: connected.contractId, birthWasmHash: birthWasmHash)
    }

    /// A wallet this device approves for the connected passkey.
    private struct PasskeyWallet {
        let contractId: String
        /// The WASM the wallet was created with, lowercase hex.
        let birthWasmHash: String
    }

    // MARK: - Confirm Signers

    /// Confirms on this device a passkey that is already a signer of the connected wallet,
    /// for example one added on another device, and stores this device's approval of the
    /// wallet for it. No transaction is sent.
    ///
    /// Needs a connection made with a passkey whose record approves the connected wallet.
    /// With `contextRuleId` the manager reads only that rule, otherwise every rule from ID 0
    /// below ``OZSmartAccountConfig/maxContextRuleScanId``. The External signers of the rules
    /// read whose key data ends with the credential ID must be one signer, of the configured
    /// WebAuthn verifier. The lowest rule that is unexpired and holds it exactly once is
    /// stored. Then a passkey prompt for that credential runs, and the configured WebAuthn
    /// verifier must accept its assertion against the signer's key. The saved record replaces
    /// a record of the passkey, also one for another wallet.
    ///
    /// - Parameters:
    ///   - credentialId: The passkey's credential ID, in any base64url spelling.
    ///   - contextRuleId: The rule that holds the passkey, when known.
    /// - Returns: The saved record.
    /// - Throws:
    ///   - ``SmartAccountWalletException/NotConnected`` when no wallet is connected.
    ///   - ``SmartAccountValidationException/InvalidInput`` on a connection without a passkey,
    ///     for the wallet's creating passkey, for several signers of the credential, for a
    ///     signer of another verifier or with a key that is not a P-256 point, and when the
    ///     prompt returns another credential.
    ///   - ``SmartAccountWalletException/OwnershipUnverified`` without this device's approval of
    ///     the connected wallet, when no rule read holds the signer unexpired and exactly once,
    ///     and when the verifier refuses the assertion.
    ///   - ``SmartAccountSignerException/NotFound`` when no rule read holds the passkey; the
    ///     message names ``OZSmartAccountConfig/maxContextRuleScanId`` when rules beyond it
    ///     were not read.
    ///   - ``WebAuthnException`` when the prompt fails; ``SmartAccountTransactionException``
    ///     when a read fails; ``SmartAccountStorageException`` when storage fails.
    public func confirmPasskeySigner(credentialId: String, contextRuleId: UInt32? = nil) async throws -> OZStoredCredential {
        return try await endingCancelledCallAsCancellation {
            try await performConfirmPasskeySigner(credentialId: credentialId, contextRuleId: contextRuleId)
        }
    }

    private func performConfirmPasskeySigner(credentialId rawCredentialId: String, contextRuleId: UInt32?) async throws -> OZStoredCredential {
        let wallet = try await approvedPasskeyConnection(operation: "confirmPasskeySigner", headlessRemedy: "", approvalRemedy: "")
        let credentialId = try OZCredentialId.canonical(rawCredentialId)
        let credentialIdBytes = try Data(base64URLEncoded: credentialId)
        if try await kit.config.derivedAddresses(credentialId: credentialIdBytes).contains(wallet.contractId) {
            throw SmartAccountValidationException.invalidInput(
                field: "credentialId",
                reason: "The passkey created the connected wallet; connect with it instead of confirming it"
            )
        }

        let (rules, latestLedger, unreadRules) = try await confirmationRules(
            contractId: wallet.contractId, contextRuleId: contextRuleId, credentialId: credentialId)
        let boundNote = unreadRules
            ? "; the wallet stores rules with IDs from maxContextRuleScanId \(kit.config.maxContextRuleScanId) upward, which were not read; pass contextRuleId"
            : ""

        let signers = Set(rules.flatMap { $0.signers.compactMap { $0 as? OZExternalSigner } }.filter {
            $0.keyData.count > SmartAccountConstants.secp256r1PublicKeySize
                && $0.keyData.dropFirst(SmartAccountConstants.secp256r1PublicKeySize) == credentialIdBytes
        })
        guard signers.count <= 1 else {
            throw SmartAccountValidationException.invalidInput(
                field: "credentialId",
                reason: "The wallet's context rules hold \(signers.count) different signers for this credential"
            )
        }
        guard let signer = signers.first else {
            throw SmartAccountSignerException.notFound(signerId: credentialId + boundNote)
        }
        let publicKey = Data(signer.keyData.prefix(SmartAccountConstants.secp256r1PublicKeySize))
        try SmartAccountUtils.requireValidPublicKey(publicKey)
        guard signer.verifierAddress == kit.config.webauthnVerifierAddress else {
            throw SmartAccountValidationException.invalidInput(
                field: "credentialId",
                reason: "The passkey's signer uses the verifier \(signer.verifierAddress), not the configured webauthnVerifierAddress"
            )
        }
        guard let ruleId = rules.filter({ $0.holdsExactly(signer, latestLedger: latestLedger) }).map(\.id).min() else {
            if unreadRules {
                throw SmartAccountSignerException.notFound(signerId: credentialId + boundNote)
            }
            throw SmartAccountWalletException.ownershipUnverified(
                contractId: wallet.contractId, credentialId: credentialId,
                details: "no unexpired context rule holds the passkey exactly once")
        }

        let credentialManager = credentialManagerOverride ?? kit.credentialManagerProtocol
        let existing = try await credentialManager.getCredential(credentialId: credentialId)
        let assertions = OZAssertionVerification(kit: kit)
        let assertion = try await assertions.obtain(credentialId: credentialIdBytes, transports: existing?.transports)
        try await assertions.verify(assertion, keyData: signer.keyData, contractId: wallet.contractId)

        let confirmed = (existing ?? OZStoredCredential(credentialId: credentialId, publicKey: publicKey))
            .withCredentialId(credentialId)
            .approving(contractId: wallet.contractId, birthWasmHash: wallet.birthWasmHash, publicKey: publicKey,
                       contextRuleId: ruleId, isPrimary: false, deploymentTransactionHash: nil)
        try Task.checkCancellation()
        try await credentialManager.saveRecord(confirmed)
        return confirmed
    }

    /// The context rules a confirmation reads: rule `contextRuleId` alone, or every rule below
    /// ``OZSmartAccountConfig/maxContextRuleScanId``, with the latest ledger of the read and
    /// whether the wallet stores rules that were not read.
    ///
    /// - Throws: ``SmartAccountSignerException/NotFound`` when rule `contextRuleId` does not
    ///   exist; ``SmartAccountTransactionException`` when a read fails.
    private func confirmationRules(
        contractId: String, contextRuleId: UInt32?, credentialId: String
    ) async throws -> (rules: [OZParsedContextRule], latestLedger: Int, unreadRules: Bool) {
        if let contextRuleId {
            guard let read = try await kit.transactionOperations.readContextRule(contractId: contractId, ruleId: contextRuleId) else {
                throw SmartAccountSignerException.notFound(signerId: "\(credentialId) (context rule \(contextRuleId) does not exist)")
            }
            return ([read.rule], read.latestLedger, false)
        }
        let scan = try await kit.transactionOperations.readContextRules(
            contractId: contractId, maxScanId: kit.config.maxContextRuleScanId)
        // A rule that does not decode cannot hold the passkey, as for a connect.
        let rules = scan.rules.compactMap { try? kit.contextRuleManagerProtocol.parseContextRule($0) }
        return (rules, scan.latestLedger, scan.count > UInt32(scan.rules.count))
    }

    /// Adds a WebAuthn passkey signer to a context rule.
    ///
    /// Creates a WebAuthn external signer via ``OZExternalSigner/webAuthn(verifierAddress:publicKey:credentialId:)``
    /// and submits an `add_signer` invocation against the connected
    /// smart-account contract. The verifier address is sourced from
    /// ``OZSmartAccountConfig/webauthnVerifierAddress``.
    ///
    /// The wallet authorizes the change through one of its context rules, which automatic
    /// resolution or `resolveContextRuleIds` selects; it need not be the rule the change edits.
    ///
    /// Contract call: `smart_account.add_signer(context_rule_id, signer) -> u32`.
    /// The assigned numeric id surfaces on
    /// ``OZParsedContextRule/signerIds`` once the rule is refetched.
    ///
    /// - Parameters:
    ///   - contextRuleId: Context-rule identifier the new signer is being
    ///     added to.
    ///   - publicKey: Uncompressed secp256r1 public key
    ///     (``SmartAccountConstants/secp256r1PublicKeySize`` bytes starting
    ///     with ``SmartAccountConstants/uncompressedPubkeyPrefix``).
    ///   - credentialId: WebAuthn credential identifier bytes; must not be
    ///     empty.
    ///   - selectedSigners: Optional multi-signer participants list.
    ///   - forceMethod: Optional submission-method override.
    ///   - resolveContextRuleIds: Optional context-rule resolver override.
    /// - Returns: An ``OZTransactionResult`` describing the on-chain outcome.
    /// - Throws: ``SmartAccountValidationException`` for invalid input;
    ///   ``SmartAccountWalletException`` for missing connection;
    ///   ``SmartAccountTransactionException`` for submission failures.
    ///   ``SmartAccountTransactionException/SubmissionFailed`` before any prompt when the shared
    ///   default deployer or a deployer without a secret key would source the transaction, on the RPC or as a signed envelope.
    public func addPasskey(
        contextRuleId: UInt32,
        publicKey: Data,
        credentialId: Data,
        selectedSigners: [OZSelectedSigner] = [],
        forceMethod: OZSubmissionMethod? = nil,
        resolveContextRuleIds: OZResolveContextRuleIds? = nil
    ) async throws -> OZTransactionResult {
        try Task.checkCancellation()
        _ = try kit.requireConnected()

        if publicKey.count != SmartAccountConstants.secp256r1PublicKeySize {
            throw SmartAccountValidationException.invalidInput(
                field: "publicKey",
                reason: "Public key must be \(SmartAccountConstants.secp256r1PublicKeySize) bytes, got: \(publicKey.count)"
            )
        }
        if publicKey[publicKey.startIndex] != SmartAccountConstants.uncompressedPubkeyPrefix {
            let firstByteHex = String(format: "%02x", publicKey[publicKey.startIndex])
            throw SmartAccountValidationException.invalidInput(
                field: "publicKey",
                reason: "Public key must start with 0x04 (uncompressed format), got: 0x\(firstByteHex)"
            )
        }
        if credentialId.isEmpty {
            throw SmartAccountValidationException.invalidInput(
                field: "credentialId",
                reason: "Credential ID cannot be empty"
            )
        }

        let signer = try OZExternalSigner.webAuthn(
            verifierAddress: kit.config.webauthnVerifierAddress,
            publicKey: publicKey,
            credentialId: credentialId
        )

        return try await addSigner(
            contextRuleId: contextRuleId,
            signer: signer,
            selectedSigners: selectedSigners,
            forceMethod: forceMethod,
            resolveContextRuleIds: resolveContextRuleIds
        )
    }

    /// Adds a delegated signer (Stellar account) to a context rule.
    ///
    /// Creates an ``OZDelegatedSigner`` that authorises through the host's
    /// built-in `require_auth` mechanism and submits an `add_signer`
    /// invocation against the connected smart-account contract. The supplied
    /// `address` must be a `G…` Stellar account other than the shared default
    /// deployer, whose secret derives from a public string. A contract
    /// address, the wallet included, is refused, because a contract delegate
    /// can let anyone authorize the account (GHSA-jpg9-m7w4-c7wc).
    ///
    /// The wallet authorizes the change through one of its context rules, which automatic
    /// resolution or `resolveContextRuleIds` selects; it need not be the rule the change edits.
    ///
    /// - Parameters:
    ///   - contextRuleId: Context-rule identifier the new signer is being
    ///     added to.
    ///   - address: Stellar account (`G…`) strkey of the signer.
    ///   - selectedSigners: Optional multi-signer participants list.
    ///   - forceMethod: Optional submission-method override.
    ///   - resolveContextRuleIds: Optional context-rule resolver override.
    /// - Returns: An ``OZTransactionResult`` describing the on-chain outcome.
    /// - Throws: ``SmartAccountValidationException/InvalidInput`` when `address`
    ///   is the shared default deployer or the wallet itself;
    ///   ``SmartAccountValidationException/InvalidAddress`` when the address
    ///   strkey is malformed or is not a `G…` address;
    ///   ``SmartAccountWalletException/NotConnected`` when no wallet is
    ///   connected; ``SmartAccountTransactionException`` for submission
    ///   failures.
    ///   ``SmartAccountTransactionException/SubmissionFailed`` before any prompt when the shared
    ///   default deployer or a deployer without a secret key would source the transaction, on the RPC or as a signed envelope.
    public func addDelegated(
        contextRuleId: UInt32,
        address: String,
        selectedSigners: [OZSelectedSigner] = [],
        forceMethod: OZSubmissionMethod? = nil,
        resolveContextRuleIds: OZResolveContextRuleIds? = nil
    ) async throws -> OZTransactionResult {
        try Task.checkCancellation()
        _ = try kit.requireConnected()

        let signer = try OZDelegatedSigner(address: address)

        return try await addSigner(
            contextRuleId: contextRuleId,
            signer: signer,
            selectedSigners: selectedSigners,
            forceMethod: forceMethod,
            resolveContextRuleIds: resolveContextRuleIds
        )
    }

    /// Adds an Ed25519 signer to a context rule.
    ///
    /// Creates an ``OZExternalSigner`` configured for Ed25519 verification via
    /// the supplied verifier-contract address and submits an `add_signer`
    /// invocation against the connected smart-account contract. The public
    /// key must be the canonical 32-byte Ed25519 encoding.
    ///
    /// The wallet authorizes the change through one of its context rules, which automatic
    /// resolution or `resolveContextRuleIds` selects; it need not be the rule the change edits.
    ///
    /// - Parameters:
    ///   - contextRuleId: Context-rule identifier the new signer is being
    ///     added to.
    ///   - verifierAddress: Verifier contract address (`C…` strkey).
    ///   - publicKey: Ed25519 public key (``SmartAccountConstants/ed25519PublicKeySize``
    ///     bytes).
    ///   - selectedSigners: Optional multi-signer participants list.
    ///   - forceMethod: Optional submission-method override.
    ///   - resolveContextRuleIds: Optional context-rule resolver override.
    /// - Returns: An ``OZTransactionResult`` describing the on-chain outcome.
    /// - Throws: ``SmartAccountValidationException`` for invalid input;
    ///   ``SmartAccountWalletException/NotConnected`` when no wallet is connected;
    ///   ``SmartAccountTransactionException`` for submission failures.
    ///   ``SmartAccountTransactionException/SubmissionFailed`` before any prompt when the shared
    ///   default deployer or a deployer without a secret key would source the transaction, on the RPC or as a signed envelope.
    public func addEd25519(
        contextRuleId: UInt32,
        verifierAddress: String,
        publicKey: Data,
        selectedSigners: [OZSelectedSigner] = [],
        forceMethod: OZSubmissionMethod? = nil,
        resolveContextRuleIds: OZResolveContextRuleIds? = nil
    ) async throws -> OZTransactionResult {
        try Task.checkCancellation()
        _ = try kit.requireConnected()

        let signer = try OZExternalSigner.ed25519(
            verifierAddress: verifierAddress,
            publicKey: publicKey
        )

        return try await addSigner(
            contextRuleId: contextRuleId,
            signer: signer,
            selectedSigners: selectedSigners,
            forceMethod: forceMethod,
            resolveContextRuleIds: resolveContextRuleIds
        )
    }

    // MARK: - Remove Signer

    /// Removes a signer from a context rule by its on-chain numeric id.
    ///
    /// The id is assigned by the smart-account contract when the signer is
    /// added and surfaces on ``OZParsedContextRule/signerIds`` after the rule
    /// is fetched. Use ``removeSignerBySigner(contextRuleId:signer:selectedSigners:forceMethod:resolveContextRuleIds:)``
    /// when only the signer value is known — that overload performs one extra
    /// RPC round trip to resolve the id internally.
    ///
    /// - Important: A context rule cannot have its last signer removed unless
    ///   the rule has policies that supply authorization. The smart-account
    ///   contract rejects the removal (contract error NoSignersAndPolicies,
    ///   code 3004) if the last signer is removed with no policies configured.
    ///
    /// Contract call: `smart_account.remove_signer(context_rule_id, signer_id)`.
    ///
    /// - Parameters:
    ///   - contextRuleId: Context-rule identifier the signer is being removed
    ///     from.
    ///   - signerId: Numeric signer identifier assigned at addition time.
    ///   - selectedSigners: Optional multi-signer participants list.
    ///   - forceMethod: Optional submission-method override.
    ///   - resolveContextRuleIds: Optional context-rule resolver override.
    /// - Returns: An ``OZTransactionResult`` describing the on-chain outcome.
    /// - Throws: ``SmartAccountWalletException/NotConnected`` when no wallet is
    ///   connected; ``SmartAccountTransactionException`` for submission failures.
    ///   ``SmartAccountTransactionException/SubmissionFailed`` before any prompt when the shared
    ///   default deployer or a deployer without a secret key would source the transaction, on the RPC or as a signed envelope.
    public func removeSigner(
        contextRuleId: UInt32,
        signerId: UInt32,
        selectedSigners: [OZSelectedSigner] = [],
        forceMethod: OZSubmissionMethod? = nil,
        resolveContextRuleIds: OZResolveContextRuleIds? = nil
    ) async throws -> OZTransactionResult {
        try Task.checkCancellation()
        let connected = try kit.requireConnected()

        let hostFunction = try OZSignerManager.buildRemoveSignerFunction(
            contractId: connected.contractId,
            contextRuleId: contextRuleId,
            signerId: signerId
        )

        return try await routeSubmission(
            hostFunction: hostFunction,
            selectedSigners: selectedSigners,
            forceMethod: forceMethod,
            resolveContextRuleIds: resolveContextRuleIds,
            mutationIntent: .admin
        )
    }

    /// Removes a signer from a context rule by matching the signer value.
    ///
    /// Convenience overload that resolves the on-chain numeric signer id
    /// internally before delegating to
    /// ``removeSigner(contextRuleId:signerId:selectedSigners:forceMethod:resolveContextRuleIds:)``.
    /// Fetches the target context rule (single RPC call), parses it through
    /// the kit's context-rule parser, locates the signer by equality, and
    /// uses the positionally-aligned identifier.
    ///
    /// - Parameters:
    ///   - contextRuleId: Context-rule identifier the signer is being removed
    ///     from.
    ///   - signer: The signer value to match against the rule's signer list.
    ///   - selectedSigners: Optional multi-signer participants list.
    ///   - forceMethod: Optional submission-method override.
    ///   - resolveContextRuleIds: Optional context-rule resolver override.
    /// - Returns: An ``OZTransactionResult`` describing the on-chain outcome.
    /// - Throws: ``SmartAccountWalletException/NotConnected`` when no wallet is
    ///   connected; ``SmartAccountValidationException`` when the signer is not found on
    ///   the supplied rule or the rule's `signers` and `signerIds` arrays are
    ///   misaligned; ``SmartAccountConfigurationException`` when the manager was
    ///   constructed without a context-rule parser; ``SmartAccountTransactionException``
    ///   for simulation, signing, or submission failures.
    ///   ``SmartAccountTransactionException/SubmissionFailed`` before any prompt when the shared
    ///   default deployer or a deployer without a secret key would source the transaction, on the RPC or as a signed envelope.
    ///
    /// - Note: The Swift name differs from the underlying contract method to
    ///   distinguish this overload at the call site from the id-based
    ///   ``removeSigner(contextRuleId:signerId:selectedSigners:forceMethod:resolveContextRuleIds:)``.
    ///   The `BySigner` suffix keeps the call site self-documenting.
    public func removeSignerBySigner(
        contextRuleId: UInt32,
        signer: any OZSmartAccountSigner,
        selectedSigners: [OZSelectedSigner] = [],
        forceMethod: OZSubmissionMethod? = nil,
        resolveContextRuleIds: OZResolveContextRuleIds? = nil
    ) async throws -> OZTransactionResult {
        try Task.checkCancellation()
        _ = try kit.requireConnected()

        guard let parser = contextRuleParser else {
            // why: in production the kit always installs the context-rule
            // parser at construction time. Reaching this branch means a
            // unit-test or alternate kit composition wired the manager
            // without a parser yet still asked for value-based removal;
            // surface a configuration error so the caller can correct the
            // composition root rather than seeing a confusing parse failure
            // deeper in the resolution path.
            throw SmartAccountConfigurationException.invalidConfig(
                details: "Value-based signer removal requested but no context-rule parser is wired into the signer manager"
            )
        }

        try await requireNotSignOnlyDeployerSource(forceMethod: forceMethod, selectedSigners: selectedSigners)
        let ruleScVal = try await parser.getContextRule(contextRuleId: contextRuleId)
        let rule = try parser.parseContextRule(ruleScVal)

        guard let signerIndex = rule.signers.firstIndex(where: { existing in
            OZSmartAccountBuilders.signersEqual(existing, signer)
        }) else {
            throw SmartAccountValidationException.invalidInput(
                field: "signer",
                reason: "Signer not found on context rule \(contextRuleId)"
            )
        }

        if signerIndex >= rule.signerIds.count {
            throw SmartAccountValidationException.invalidInput(
                field: "signer",
                reason: "Signer found at index \(signerIndex) but signerIds has only \(rule.signerIds.count) entries"
            )
        }

        let signerId = rule.signerIds[signerIndex]
        return try await removeSigner(
            contextRuleId: contextRuleId,
            signerId: signerId,
            selectedSigners: selectedSigners,
            forceMethod: forceMethod,
            resolveContextRuleIds: resolveContextRuleIds
        )
    }

    // MARK: - Private helpers

    /// Internal helper that builds the `add_signer` host function and routes
    /// the submission through the appropriate code path.
    ///
    /// Used by every public `add*` method. The contract assigns a `u32`
    /// signer identifier to the newly added signer; the identifier is not
    /// included in the returned ``OZTransactionResult``. Callers that need the
    /// id must refetch the context rule and read
    /// ``OZParsedContextRule/signerIds``.
    ///
    /// - Parameters:
    ///   - contextRuleId: Context-rule identifier the signer is being added
    ///     to.
    ///   - signer: The signer being added.
    ///   - selectedSigners: Multi-signer participants. Empty selects
    ///     single-signer routing.
    ///   - forceMethod: Optional submission-method override.
    ///   - resolveContextRuleIds: Optional context-rule resolver override.
    /// - Returns: An ``OZTransactionResult`` describing the on-chain outcome.
    /// - Throws: ``SmartAccountWalletException/NotConnected`` when no wallet is
    ///   connected; ``SmartAccountValidationException`` when the signer's key data
    ///   exceeds ``OZConstants/maxExternalKeySize`` bytes, when a Delegated signer
    ///   is refused by ``requireValidSigners(_:walletContractId:)``, or when the
    ///   signer cannot be encoded; ``SmartAccountTransactionException`` for
    ///   submission failures.
    private func addSigner(
        contextRuleId: UInt32,
        signer: any OZSmartAccountSigner,
        selectedSigners: [OZSelectedSigner] = [],
        forceMethod: OZSubmissionMethod? = nil,
        resolveContextRuleIds: OZResolveContextRuleIds? = nil
    ) async throws -> OZTransactionResult {
        return try await endingCancelledCallAsCancellation {
            try await performAddSigner(contextRuleId: contextRuleId, signer: signer, selectedSigners: selectedSigners, forceMethod: forceMethod, resolveContextRuleIds: resolveContextRuleIds)
        }
    }

    private func performAddSigner(
        contextRuleId: UInt32,
        signer: any OZSmartAccountSigner,
        selectedSigners: [OZSelectedSigner],
        forceMethod: OZSubmissionMethod?,
        resolveContextRuleIds: OZResolveContextRuleIds?
    ) async throws -> OZTransactionResult {
        let connected = try kit.requireConnected()

        try await requireValidSigners([signer], walletContractId: connected.contractId)

        let hostFunction = try OZSignerManager.buildAddSignerFunction(
            contractId: connected.contractId,
            contextRuleId: contextRuleId,
            signer: signer
        )

        return try await routeSubmission(
            hostFunction: hostFunction,
            selectedSigners: selectedSigners,
            forceMethod: forceMethod,
            resolveContextRuleIds: resolveContextRuleIds,
            mutationIntent: .admin
        )
    }

    // MARK: - Host-function builders (internal for unit-test access)

    /// Builds the host function that invokes the smart-account contract's
    /// `add_signer` method.
    ///
    /// - Parameters:
    ///   - contractId: Smart-account contract address (`C…` strkey).
    ///   - contextRuleId: Context-rule identifier the signer is being added
    ///     to.
    ///   - signer: The signer being added; encoded via
    ///     ``OZSmartAccountSigner/toScVal()``.
    /// - Returns: The matching ``HostFunctionXDR`` ready for transaction
    ///   assembly.
    /// - Throws: ``SmartAccountValidationException/InvalidInput`` when the signer cannot
    ///   be encoded; ``StellarSDKError`` when the contract id cannot be
    ///   decoded into an ``SCAddressXDR``.
    internal static func buildAddSignerFunction(
        contractId: String,
        contextRuleId: UInt32,
        signer: any OZSmartAccountSigner
    ) throws -> HostFunctionXDR {
        let contractScAddress = try SCAddressXDR(contractId: contractId)
        let signerScVal = try signer.toScVal()

        let invokeArgs = InvokeContractArgsXDR(
            contractAddress: contractScAddress,
            functionName: "add_signer",
            args: [
                .u32(contextRuleId),
                signerScVal
            ]
        )
        return HostFunctionXDR.invokeContract(invokeArgs)
    }

    /// Builds the host function that invokes the smart-account contract's
    /// `remove_signer` method.
    ///
    /// - Parameters:
    ///   - contractId: Smart-account contract address (`C…` strkey).
    ///   - contextRuleId: Context-rule identifier the signer is being removed
    ///     from.
    ///   - signerId: Numeric signer identifier assigned at addition time.
    /// - Returns: The matching ``HostFunctionXDR`` ready for transaction
    ///   assembly.
    /// - Throws: ``StellarSDKError`` when the contract id cannot be decoded
    ///   into an ``SCAddressXDR``.
    internal static func buildRemoveSignerFunction(
        contractId: String,
        contextRuleId: UInt32,
        signerId: UInt32
    ) throws -> HostFunctionXDR {
        let contractScAddress = try SCAddressXDR(contractId: contractId)

        let invokeArgs = InvokeContractArgsXDR(
            contractAddress: contractScAddress,
            functionName: "remove_signer",
            args: [
                .u32(contextRuleId),
                .u32(signerId)
            ]
        )
        return HostFunctionXDR.invokeContract(invokeArgs)
    }
}
