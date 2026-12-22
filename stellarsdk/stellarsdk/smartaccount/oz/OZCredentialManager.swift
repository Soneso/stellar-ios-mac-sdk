//
//  OZCredentialManager.swift
//  stellarsdk
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import Foundation


/// The outcome of one credential in ``OZCredentialManager/syncAll()``.
public enum OZCredentialSyncOutcome: String, Sendable, Equatable, Hashable {

    /// ``OZCredentialManager/sync(credentialId:)`` returned `true`.
    case deployed

    /// The record is `.pending` after the sync.
    case pending

    /// The record is `.failed` after the sync.
    case failed

    /// The record is `.occupied` after the sync: the wallet at its address contradicts the
    /// accepted birth profile.
    case occupied

    /// The record has status `.deployed`, but the wallet's context rule does not hold the passkey.
    case signerAbsent

    /// The record names a wallet off the passkey's derived addresses without a context rule.
    case notApplicable

    /// The sync threw; ``OZSyncResult/errors`` holds the error.
    case error
}

/// Result of synchronising every stored credential against on-chain contract state.
///
/// Returned by ``OZCredentialManager/syncAll()``. Every stored credential has an outcome,
/// and the counts mirror the outcomes.
public struct OZSyncResult: Sendable, Equatable, Hashable {

    /// Number of credentials whose sync returned `true`.
    public let deployed: Int

    /// Number of credentials still pending.
    public let pending: Int

    /// Number of credentials whose deployment status is `.failed`.
    public let failed: Int

    /// Number of credentials whose wallet contradicts the accepted birth profile.
    public let occupied: Int

    /// Number of credentials with status `.deployed` whose signer the wallet's context rule does not hold.
    public let signerAbsent: Int

    /// Number of credentials of neither kind, which sync does not check.
    public let notApplicable: Int

    /// The outcome of each credential, keyed by credential ID.
    public let outcomes: [String: OZCredentialSyncOutcome]

    /// The error of each credential whose sync threw, keyed by credential ID.
    public let errors: [String: Error]

    /// Initialises a new ``OZSyncResult``.
    public init(
        deployed: Int,
        pending: Int,
        failed: Int,
        occupied: Int = 0,
        signerAbsent: Int = 0,
        notApplicable: Int = 0,
        outcomes: [String: OZCredentialSyncOutcome] = [:],
        errors: [String: Error] = [:]
    ) {
        self.deployed = deployed
        self.pending = pending
        self.failed = failed
        self.occupied = occupied
        self.signerAbsent = signerAbsent
        self.notApplicable = notApplicable
        self.outcomes = outcomes
        self.errors = errors
    }

    /// Compares the errors by credential ID and description, since `Error` is not `Equatable`.
    public static func == (lhs: OZSyncResult, rhs: OZSyncResult) -> Bool {
        return lhs.deployed == rhs.deployed && lhs.pending == rhs.pending && lhs.failed == rhs.failed
            && lhs.occupied == rhs.occupied && lhs.signerAbsent == rhs.signerAbsent
            && lhs.notApplicable == rhs.notApplicable && lhs.outcomes == rhs.outcomes
            && lhs.errorDescriptions == rhs.errorDescriptions
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(deployed)
        hasher.combine(pending)
        hasher.combine(failed)
        hasher.combine(occupied)
        hasher.combine(signerAbsent)
        hasher.combine(notApplicable)
        hasher.combine(outcomes)
        hasher.combine(errorDescriptions)
    }

    private var errorDescriptions: [String: String] {
        return errors.mapValues { String(describing: $0) }
    }
}


/// Manages the lifecycle of stored Smart Account credentials.
///
/// ``OZCredentialManager`` provides operations for creating, querying, updating,
/// and deleting stored credentials, and for reconciling local credential state
/// with on-chain deployment status. The manager is the only supported entry
/// point for the application-visible side of credential storage; lower-level
/// access goes through the underlying ``OZStorageAdapter``.
///
/// ## Credential State Machine
///
/// ```text
/// pending --[confirmed deployment]------------> deployed (birthWasmHash set)
/// pending --[verified passkey connect]--------> deployed (birthWasmHash set)
/// pending --[deploy failure]------------------> failed (deploymentError set)
/// pending --[addition finds its signer on chain]-> deployed (context rule ID set)
/// pending --[sync finds a contradicting wallet]-> occupied (deploymentError set)
/// occupied/failed --[sync verifies the wallet and reads rule 0]--> pending
/// any     --[deleteCredential, sync returns false]--> credential DELETED from storage
/// ```
///
/// A `.deployed` record is this device's approval of its wallet: later connects with
/// the passkey read no creation history and need no passkey assertion. Failed
/// deployments can be retried with `deployPendingCredential`.
///
/// ## Usage
///
/// ```swift
/// let manager = kit.credentialManager
///
/// // Get all credentials.
/// let all = try await manager.getAllCredentials()
///
/// // Get pending and failed credentials.
/// let pending = try await manager.getPendingCredentials()
///
/// // Check a credential against its wallet on chain.
/// let walletHoldsPasskey = try await manager.sync(credentialId: "base64url-id")
///
/// // Delete a pending credential.
/// try await manager.deleteCredential(credentialId: "base64url-id")
/// ```
///
/// Public async throwing calls end with `CancellationError` when the caller's task is cancelled.
public final class OZCredentialManager: OZCredentialManagerProtocol, @unchecked Sendable {

    // MARK: - Stored properties

    /// Smart Account kit the manager belongs to.
    ///
    /// Held through the internal kit protocol so the manager can resolve the
    /// underlying storage adapter, the connected wallet identifier, the
    /// Soroban RPC client, and the event emitter without binding to a typed
    /// kit reference (which would create a circular declaration order between
    /// the manager and the kit module).
    private let kit: OZSmartAccountKitProtocol

    // MARK: - Initialisation

    /// Internal initializer; instances are constructed by `OZSmartAccountKit`.
    internal init(kit: OZSmartAccountKitProtocol) {
        self.kit = kit
    }

    // MARK: - Computed accessors

    private var storage: OZStorageAdapter {
        return kit.getStorage()
    }

    // MARK: - Public API: Create

    /// Creates a new pending credential and persists it to storage.
    ///
    /// The credential is created with deployment status ``OZCredentialDeploymentStatus/pending``,
    /// `isPrimary` set to `false`, and `createdAt` set to the current wall-clock time in
    /// milliseconds since the Unix epoch.
    ///
    /// ## Validation
    ///
    /// - `publicKey` must be an uncompressed secp256r1 point on the curve:
    ///   ``SmartAccountConstants/secp256r1PublicKeySize`` bytes starting with `0x04`.
    /// - `credentialId` must be base64url; the record is stored under its unpadded form.
    /// - `credentialId` must be unique (no existing credential may share the identifier).
    ///
    /// - Parameters:
    ///   - credentialId: Base64URL-encoded credential identifier (must be unique).
    ///   - publicKey: Uncompressed secp256r1 public key (`secp256r1PublicKeySize` bytes).
    ///   - contractId: Smart account contract address (`C…` strkey).
    ///   - nickname: Optional user-friendly display name.
    ///   - transports: Optional WebAuthn transport hints (e.g. `"usb"`, `"nfc"`, `"ble"`, `"internal"`).
    ///   - deviceType: Optional authenticator device type (`"singleDevice"` or `"multiDevice"`).
    ///   - backedUp: Optional flag indicating whether the passkey is backed up or synced.
    /// - Returns: The persisted ``OZStoredCredential``.
    /// - Throws:
    ///   - ``SmartAccountValidationException/InvalidInput`` when validation fails.
    ///   - ``SmartAccountCredentialException/AlreadyExists`` when a credential with the same identifier already exists.
    ///   - ``SmartAccountStorageException/WriteFailed`` when persistence fails.
    public func createPendingCredential(
        credentialId: String,
        publicKey: Data,
        contractId: String,
        nickname: String? = nil,
        transports: [String]? = nil,
        deviceType: String? = nil,
        backedUp: Bool? = nil
    ) async throws -> OZStoredCredential {
        return try await endingCancelledCallAsCancellation {
            try await performCreatePendingCredential(credentialId: credentialId, publicKey: publicKey, contractId: contractId, nickname: nickname, transports: transports, deviceType: deviceType, backedUp: backedUp, isPrimary: false, checkCancellation: true)
        }
    }

    /// Saves a completed passkey ceremony before its caller observes cancellation.
    internal func createPendingCredentialUnchecked(
        credentialId: String,
        publicKey: Data,
        contractId: String,
        nickname: String?,
        transports: [String]?,
        deviceType: String?,
        backedUp: Bool?,
        isPrimary: Bool
    ) async throws -> OZStoredCredential {
        return try await performCreatePendingCredential(credentialId: credentialId, publicKey: publicKey, contractId: contractId, nickname: nickname, transports: transports, deviceType: deviceType, backedUp: backedUp, isPrimary: isPrimary, checkCancellation: false)
    }

    private func performCreatePendingCredential(
        credentialId: String,
        publicKey: Data,
        contractId: String,
        nickname: String?,
        transports: [String]?,
        deviceType: String?,
        backedUp: Bool?,
        isPrimary: Bool,
        checkCancellation: Bool
    ) async throws -> OZStoredCredential {
        try SmartAccountUtils.requireValidPublicKey(publicKey)
        let id = try OZCredentialId.canonical(credentialId)

        if try await findRecord(id).record != nil {
            throw SmartAccountCredentialException.alreadyExists(credentialId: id)
        }

        let credential = OZStoredCredential(
            credentialId: id,
            publicKey: publicKey,
            contractId: contractId,
            deploymentStatus: .pending,
            createdAt: Int64(Date().timeIntervalSince1970 * 1000),
            nickname: nickname,
            isPrimary: isPrimary,
            transports: transports,
            deviceType: deviceType,
            backedUp: backedUp
        )

        // A completed ceremony must be saved even if its caller is cancelled.
        if checkCancellation { try Task.checkCancellation() }
        try await writing(id) { try await storage.save(credential: credential) }
        return credential
    }

    /// Saves a pending credential directly to storage.
    ///
    /// Unlike
    /// ``createPendingCredential(credentialId:publicKey:contractId:nickname:transports:deviceType:backedUp:)``
    /// this method replaces an existing record of the credential, unless that record holds
    /// this device's verification of its wallet (status ``OZCredentialDeploymentStatus/deployed``).
    /// It does not capture deployment-time WebAuthn metadata (`transports`, `deviceType`,
    /// `backedUp`) and persists `isPrimary = false`. A `nil` `contractId` is stored as the
    /// empty string, which reads as no contract.
    ///
    /// ## Validation
    ///
    /// - `credentialId` must be base64url; the record is stored under its unpadded form.
    /// - `publicKey` must be an uncompressed secp256r1 point on the curve:
    ///   ``SmartAccountConstants/secp256r1PublicKeySize`` bytes starting with `0x04`.
    ///
    /// - Parameters:
    ///   - credentialId: Base64URL-encoded credential identifier.
    ///   - publicKey: Uncompressed secp256r1 public key (`secp256r1PublicKeySize` bytes).
    ///   - nickname: Optional user-friendly display name.
    ///   - contractId: Optional smart account contract address. `nil` is stored as the empty string.
    /// - Returns: The persisted ``OZStoredCredential``.
    /// - Throws:
    ///   - ``SmartAccountValidationException/InvalidInput`` when validation fails.
    ///   - ``SmartAccountCredentialException/AlreadyExists`` when the stored record of the
    ///     credential holds this device's verification of its wallet.
    ///   - ``SmartAccountStorageException/ReadFailed`` when reading the existing record fails.
    ///   - ``SmartAccountStorageException/WriteFailed`` when persistence fails.
    public func saveCredential(
        credentialId: String,
        publicKey: Data,
        nickname: String? = nil,
        contractId: String? = nil
    ) async throws -> OZStoredCredential {
        return try await endingCancelledCallAsCancellation {
            try await performSaveCredential(credentialId: credentialId, publicKey: publicKey, nickname: nickname, contractId: contractId)
        }
    }

    private func performSaveCredential(
        credentialId: String,
        publicKey: Data,
        nickname: String?,
        contractId: String?
    ) async throws -> OZStoredCredential {
        let id = try OZCredentialId.canonical(credentialId)
        try SmartAccountUtils.requireValidPublicKey(publicKey)

        let found = try await findRecord(id)
        if found.record?.holdsApproval == true {
            throw SmartAccountCredentialException.AlreadyExists(
                message: "Credential \(id) holds this device's verification of its wallet; saveCredential does not replace it"
            )
        }
        // The existence read can cancel before the save begins.
        try Task.checkCancellation()

        let credential = OZStoredCredential(
            credentialId: id,
            publicKey: publicKey,
            contractId: contractId ?? "",
            deploymentStatus: .pending,
            createdAt: Int64(Date().timeIntervalSince1970 * 1000),
            nickname: nickname,
            isPrimary: false
        )
        try await saveRecord(credential, replacing: found)
        return credential
    }

    // MARK: - Public API: Sync

    /// Checks a credential against its wallet on chain and returns whether the wallet
    /// holds the passkey.
    ///
    /// The check depends on the kind of the record:
    /// - A record of the wallet's creating passkey, at an address derived from the passkey and
    ///   an accepted deployer, or without a wallet, which is checked at the configured
    ///   deployer's derived address. Without a wallet there the result is `false`. A record that
    ///   holds this device's approval of the wallet reads context rule 0, which must be
    ///   unexpired and hold the passkey exactly once. Any other record verifies the wallet's
    ///   creation, as a connect does. A creation that contradicts the accepted deployers,
    ///   builds, policy sets or the record's passkey makes the record `.occupied` with the
    ///   reason in `deploymentError` and gives `false`. After a verified creation the record
    ///   reads context rule 0 in the same way, without becoming an approval: the result is
    ///   `true` when the rule holds the passkey. Once that read succeeds, an `.occupied` or
    ///   `.failed` record returns to `.pending`, also when the rule does not hold the passkey.
    /// - A record with a context rule ID: the wallet's stored rule must be unexpired and hold the
    ///   passkey exactly once. Then a record of a passkey added on this device becomes this
    ///   device's approval of the wallet. Otherwise such a record becomes `.failed` when its
    ///   addition transaction failed.
    /// - Any other record names a wallet off the passkey's derived addresses: `false`.
    ///
    /// Sync never removes a record.
    ///
    /// - Parameter credentialId: Identifier of the credential to sync, in any base64url
    ///   spelling.
    /// - Returns: Whether the wallet holds the passkey.
    /// - Throws:
    ///   - ``SmartAccountValidationException/InvalidInput`` when `credentialId` is empty or
    ///     not base64url.
    ///   - ``SmartAccountCredentialException/NotFound`` when no credential with the supplied
    ///     identifier exists in storage.
    ///   - ``SmartAccountStorageException`` when reading or writing the credential fails.
    ///   - ``SmartAccountWalletException/ProvenanceUnverified`` and
    ///     ``SmartAccountWalletException/IndexerBehind`` when the creation cannot be checked;
    ///     ``SmartAccountTransactionException`` when a request fails. Before these errors the
    ///     manager emits ``OZSmartAccountEvent/credentialSyncFailed(credentialId:error:)``, and
    ///     the record stays unchanged.
    @discardableResult
    public func sync(credentialId: String) async throws -> Bool {
        return try await endingCancelledCallAsCancellation {
            try await performSync(credentialId: credentialId) == .deployed
        }
    }

    /// Syncs a credential and returns its outcome; ``OZCredentialSyncOutcome/deployed`` when
    /// the wallet holds the passkey.
    private func performSync(credentialId: String) async throws -> OZCredentialSyncOutcome {
        let id = try OZCredentialId.canonical(credentialId)
        guard let record = try await findRecord(id).record else {
            throw SmartAccountCredentialException.notFound(credentialId: id)
        }
        let credentialIdBytes = try Data(base64URLEncoded: id)
        let derived = try await kit.config.derivedAddresses(credentialId: credentialIdBytes)
        do {
            switch record.kind(derivedAddresses: derived) {
            case .birthSigner:
                return try await syncBirthSigner(record, credentialId: credentialIdBytes, target: record.contractOrNil ?? derived[0])
            case .secondary:
                return try await syncSecondary(record, credentialId: credentialIdBytes)
            case .neither:
                return .notApplicable
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            kit.events.emit(.credentialSyncFailed(credentialId: id, error: error))
            throw error
        }
    }

    /// Syncs the record of the wallet's creating passkey against the wallet at `target`.
    private func syncBirthSigner(
        _ record: OZStoredCredential, credentialId: Data, target: String
    ) async throws -> OZCredentialSyncOutcome {
        guard let instance = try await kit.transactionOperations.readWalletInstance(contractId: target) else {
            return OZCredentialManager.outcome(of: record)
        }
        if record.isApproved(for: target) {
            let holds = try await walletHoldsSigner(of: record, credentialId: credentialId, contractId: target, ruleId: 0)
            return holds ? .deployed : OZCredentialManager.outcome(of: record)
        }
        do {
            _ = try await OZBirthVerification(kit: kit).verify(
                contractId: target, credentialId: credentialId, recordKey: record.publicKey,
                localHash: record.deploymentTransactionHash, latestLedger: instance.latestLedger)
        } catch let error as SmartAccountWalletException where OZCredentialManager.contradictsBirthProfile(error) {
            try await saveSynced(record.withStatus(.occupied, error: error.message))
            return .occupied
        }
        let holds = try await walletHoldsSigner(of: record, credentialId: credentialId, contractId: target, ruleId: 0)
        var synced = record
        if record.deploymentStatus == .occupied || record.deploymentStatus == .failed {
            synced = record.withStatus(.pending, error: nil)
            try await saveSynced(synced)
        }
        return holds ? .deployed : OZCredentialManager.outcome(of: synced)
    }

    /// The outcome of a record that the sync leaves as it is and whose wallet does not hold
    /// the passkey.
    private static func outcome(of record: OZStoredCredential) -> OZCredentialSyncOutcome {
        switch record.deploymentStatus {
        case .pending: return .pending
        case .failed: return .failed
        case .occupied: return .occupied
        case .deployed: return .signerAbsent
        }
    }

    /// Whether `error` is a contradiction the wallet's own creation proves: another birth
    /// signer than the record's passkey, or a creation outside the accepted builds and profile.
    private static func contradictsBirthProfile(_ error: SmartAccountWalletException) -> Bool {
        switch error {
        case is SmartAccountWalletException.OwnershipUnverified:
            return true
        case let error as SmartAccountWalletException.ProvenanceUnverified:
            return error.reason == .birthProfileMismatch || error.reason == .birthBuildNotAccepted
        default:
            return false
        }
    }

    /// Syncs the record of a passkey added to or confirmed on its wallet.
    private func syncSecondary(_ record: OZStoredCredential, credentialId: Data) async throws -> OZCredentialSyncOutcome {
        guard let contract = record.contractOrNil, let ruleId = record.contextRuleId,
              try await kit.transactionOperations.readWalletInstance(contractId: contract) != nil else {
            return OZCredentialManager.outcome(of: record)
        }
        if try await walletHoldsSigner(of: record, credentialId: credentialId, contractId: contract, ruleId: ruleId) {
            if record.isAdditionMarker, let birthWasmHash = record.birthWasmHash {
                try await saveSynced(record.approving(
                    contractId: contract, birthWasmHash: birthWasmHash, publicKey: record.publicKey,
                    contextRuleId: ruleId, isPrimary: record.isPrimary,
                    deploymentTransactionHash: record.deploymentTransactionHash))
            }
            return .deployed
        }
        // The history decides a failed addition; an addition it does not hold stays unknown.
        if record.isAdditionMarker, record.deploymentStatus != .failed, let hash = record.deploymentTransactionHash,
           let addition = try await OZCreationHistory.transaction(
               hash: hash, contractId: contract, sorobanServer: kit.sorobanServer, horizon: kit.horizonTransactions),
           !addition.successful {
            try await saveSynced(record.withStatus(.failed, error: "The addition transaction \(hash) failed"))
            return .failed
        }
        return OZCredentialManager.outcome(of: record)
    }

    /// Whether context rule `ruleId` of `contractId` is unexpired and holds the record's
    /// passkey exactly once.
    private func walletHoldsSigner(
        of record: OZStoredCredential, credentialId: Data, contractId: String, ruleId: UInt32
    ) async throws -> Bool {
        let signer = try OZExternalSigner(
            verifierAddress: kit.config.webauthnVerifierAddress, keyData: record.publicKey + credentialId)
        guard let read = try await kit.transactionOperations.readContextRule(contractId: contractId, ruleId: ruleId) else {
            return false
        }
        return read.rule.holdsExactly(signer, latestLedger: read.latestLedger)
    }

    /// Saves the record a sync changed.
    private func saveSynced(_ record: OZStoredCredential) async throws {
        // A cancelled sync leaves the record unchanged.
        try Task.checkCancellation()
        try await saveRecord(record)
    }

    /// Syncs every stored credential and reports each one; a sync that throws does not end
    /// the others.
    ///
    /// - Returns: An ``OZSyncResult`` with the outcome of every credential and the error of
    ///   each sync that threw.
    /// - Throws: ``SmartAccountStorageException/ReadFailed`` when reading the credential
    ///   set fails.
    public func syncAll() async throws -> OZSyncResult {
        return try await endingCancelledCallAsCancellation {
            try await performSyncAll()
        }
    }

    private func performSyncAll() async throws -> OZSyncResult {
        let all = try await reading("all") { try await storage.getAll() }
        var outcomes: [String: OZCredentialSyncOutcome] = [:]
        var errors: [String: Error] = [:]
        for credential in all {
            try Task.checkCancellation()
            let id = (try? OZCredentialId.canonical(credential.credentialId)) ?? credential.credentialId
            do {
                outcomes[id] = try await performSync(credentialId: id)
            } catch is SmartAccountCredentialException.NotFound {
                // A concurrent caller removed the record.
                continue
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                outcomes[id] = .error
                errors[id] = error
            }
        }
        let count = { (outcome: OZCredentialSyncOutcome) in outcomes.values.filter { $0 == outcome }.count }
        return OZSyncResult(
            deployed: count(.deployed), pending: count(.pending), failed: count(.failed),
            occupied: count(.occupied), signerAbsent: count(.signerAbsent),
            notApplicable: count(.notApplicable), outcomes: outcomes, errors: errors)
    }


    // MARK: - Public API: Delete

    /// Deletes a credential from storage when its sync returns `false`.
    ///
    /// Before deletion the manager runs ``sync(credentialId:)``. A sync that returns `true`
    /// refuses the deletion, and so does a sync that throws, unless the wallet's creation can
    /// never be verified: the creation history is unavailable, the indexer does not list the
    /// wallet, no creation hash is known without an indexer, or the creation transaction holds
    /// no top-level creation of the wallet. A `false` result permits deletion; it does not
    /// prove that the passkey has no authority over the wallet.
    ///
    /// On successful deletion the manager emits a
    /// ``OZSmartAccountEvent/credentialDeleted(credentialId:)`` event.
    ///
    /// - Parameter credentialId: Identifier of the credential to delete, in any base64url
    ///   spelling.
    /// - Throws:
    ///   - ``SmartAccountValidationException/InvalidInput`` when `credentialId` is empty or
    ///     not base64url.
    ///   - ``SmartAccountCredentialException/NotFound`` when no credential with the supplied
    ///     identifier exists in storage.
    ///   - ``SmartAccountCredentialException/Invalid`` when the sync returns `true`.
    ///   - The error of the sync that refuses the deletion.
    ///   - ``SmartAccountStorageException/ReadFailed`` when reading the credential fails; for a
    ///     record the adapter cannot read, ``clearAll()`` removes it.
    ///   - ``SmartAccountStorageException/WriteFailed`` when deletion fails.
    public func deleteCredential(credentialId: String) async throws {
        return try await endingCancelledCallAsCancellation {
            try await performDeleteCredential(credentialId: credentialId)
        }
    }

    private func performDeleteCredential(credentialId: String) async throws {
        let id = try OZCredentialId.canonical(credentialId)
        do {
            guard try await findRecord(id).record != nil else {
                throw SmartAccountCredentialException.notFound(credentialId: id)
            }
        } catch let error as SmartAccountStorageException.ReadFailed {
            throw SmartAccountStorageException.ReadFailed(
                message: "\(error.message); clearAll() removes records the storage adapter cannot read", cause: error)
        }

        let walletHoldsPasskey: Bool
        do {
            walletHoldsPasskey = try await performSync(credentialId: id) == .deployed
        } catch let error as SmartAccountWalletException.ProvenanceUnverified where error.reason?.isPermanent == true {
            // A creation that no later check can verify does not keep the record.
            walletHoldsPasskey = false
        }
        if walletHoldsPasskey {
            throw SmartAccountCredentialException.invalid(
                reason: "Cannot delete a deployed credential. The wallet exists on-chain."
            )
        }

        // A cancelled call keeps the record; the sync may have saved it under its canonical ID.
        try Task.checkCancellation()
        try await removeRecord(findRecord(id))
        kit.events.emit(.credentialDeleted(credentialId: id))
    }

    // MARK: - Public API: Query

    /// Retrieves a stored credential by its identifier.
    ///
    /// - Parameter credentialId: Identifier of the credential to look up, in any base64url
    ///   spelling.
    /// - Returns: The ``OZStoredCredential`` when present, otherwise `nil`.
    /// - Throws:
    ///   - ``SmartAccountValidationException/InvalidInput`` when `credentialId` is empty or
    ///     not base64url.
    ///   - ``SmartAccountStorageException/ReadFailed`` when reading fails.
    public func getCredential(credentialId: String) async throws -> OZStoredCredential? {
        return try await endingCancelledCallAsCancellation {
            try await performGetCredential(credentialId: credentialId)
        }
    }

    private func performGetCredential(credentialId: String) async throws -> OZStoredCredential? {
        return try await findRecord(OZCredentialId.canonical(credentialId)).record
    }

    /// Retrieves every credential associated with the supplied contract address.
    ///
    /// - Parameter contractId: Contract address to filter by.
    /// - Returns: Credentials whose `contractId` matches; empty when none match.
    /// - Throws: ``SmartAccountStorageException/ReadFailed`` when reading fails.
    public func getCredentialsByContract(contractId: String) async throws -> [OZStoredCredential] {
        return try await endingCancelledCallAsCancellation {
            try await performGetCredentialsByContract(contractId: contractId)
        }
    }

    private func performGetCredentialsByContract(contractId: String) async throws -> [OZStoredCredential] {
        return try await reading("contract:\(SecretSeedRedaction.keyPositionText(contractId))") {
            try await storage.getByContract(contractId: contractId)
        }
    }

    /// Retrieves every stored credential, regardless of deployment status or
    /// associated contract.
    ///
    /// - Returns: All stored credentials (empty when no credentials exist).
    /// - Throws: ``SmartAccountStorageException/ReadFailed`` when reading fails.
    public func getAllCredentials() async throws -> [OZStoredCredential] {
        return try await endingCancelledCallAsCancellation {
            try await performGetAllCredentials()
        }
    }

    private func performGetAllCredentials() async throws -> [OZStoredCredential] {
        return try await reading("all") { try await storage.getAll() }
    }

    /// Retrieves every credential associated with the kit's currently
    /// connected wallet.
    ///
    /// Returns an empty list when no wallet is connected. The connected
    /// contract is queried through the kit's `contractId` accessor; concrete
    /// kits expose this through the Smart Account Kit's connected-state API.
    ///
    /// - Returns: Credentials whose `contractId` matches the connected
    ///   wallet's contract address (empty when not connected or when no
    ///   credentials match).
    /// - Throws: ``SmartAccountStorageException/ReadFailed`` when reading fails.
    public func getForConnectedWallet() async throws -> [OZStoredCredential] {
        try Task.checkCancellation()
        let state: ConnectedState
        do {
            state = try kit.requireConnected()
        } catch {
            // why: the connected-state lookup throws when no wallet is bound;
            // treat that as "no credentials available" rather than propagating
            // the connection error to a query-style caller.
            return []
        }
        return try await getCredentialsByContract(contractId: state.contractId)
    }

    /// Retrieves every credential whose deployment status is pending, failed or occupied.
    ///
    /// Returned credentials have no wallet this device verified and may need
    /// attention (retry, sync, or delete).
    ///
    /// - Returns: Credentials with status `.pending`, `.failed` or `.occupied` (empty when
    ///   none match).
    /// - Throws: ``SmartAccountStorageException/ReadFailed`` when reading fails.
    public func getPendingCredentials() async throws -> [OZStoredCredential] {
        return try await endingCancelledCallAsCancellation {
            try await performGetPendingCredentials()
        }
    }

    private func performGetPendingCredentials() async throws -> [OZStoredCredential] {
        let all = try await reading("all") { try await storage.getAll() }

        let unverified: Set<OZCredentialDeploymentStatus> = [.pending, .failed, .occupied]
        return all.filter { unverified.contains($0.deploymentStatus) }
    }

    // MARK: - Public API: Update

    /// Updates the nickname of a stored credential.
    ///
    /// Overwrites the nickname when `nickname` is non-nil. Passing `nil` leaves
    /// the existing nickname unchanged (the partial-update path treats `nil` as
    /// a no-op).
    /// The credential must exist before the update; the manager does not create
    /// a new credential as a side effect.
    ///
    /// - Parameters:
    ///   - credentialId: Identifier of the credential to update, in any base64url spelling.
    ///   - nickname: New nickname, or `nil` to leave the existing nickname
    ///     unchanged.
    /// - Throws:
    ///   - ``SmartAccountValidationException/InvalidInput`` when `credentialId` is empty or
    ///     not base64url.
    ///   - ``SmartAccountCredentialException/NotFound`` when the credential does not exist.
    ///   - ``SmartAccountStorageException/WriteFailed`` when the update fails.
    public func updateNickname(credentialId: String, nickname: String?) async throws {
        return try await endingCancelledCallAsCancellation {
            try await performUpdateNickname(credentialId: credentialId, nickname: nickname)
        }
    }

    private func performUpdateNickname(credentialId: String, nickname: String?) async throws {
        let update = OZStoredCredentialUpdate(nickname: nickname)
        try await updateCredential(credentialId: credentialId, updates: update)
    }

    /// Clears every credential and the stored session, without checks, and ends the kit's
    /// connection. When it ends a connection it emits
    /// ``OZSmartAccountEvent/walletDisconnected(contractId:)``.
    ///
    /// This operation is irreversible. Use with caution.
    ///
    /// - Throws: ``SmartAccountStorageException/WriteFailed`` when clearing the credentials or
    ///   the session fails, the first failure; the session is cleared and the connection ends
    ///   also when clearing the credentials fails.
    public func clearAll() async throws {
        return try await endingCancelledCallAsCancellation {
            try await performClearAll()
        }
    }

    private func performClearAll() async throws {
        var failure: Error?
        do {
            try await writing("all") { try await storage.clear() }
        } catch {
            failure = error
        }
        do {
            try await writing("session") { try await storage.clearSession() }
        } catch {
            failure = failure ?? error
        }
        if let contractId = kit.clearConnection() {
            kit.events.emit(.walletDisconnected(contractId: contractId))
        }
        if let failure {
            throw failure
        }
    }

    // MARK: - Internal API: Lifecycle helpers

    /// Updates a credential with the supplied partial changes.
    ///
    /// Only non-nil fields in `updates` are applied. The credential must exist
    /// in storage before the update.
    ///
    /// - Parameters:
    ///   - credentialId: Identifier of the credential to update.
    ///   - updates: The partial updates to apply.
    /// - Throws:
    ///   - ``SmartAccountCredentialException/NotFound`` when the credential does not exist.
    ///   - ``SmartAccountStorageException/WriteFailed`` when the update fails.
    internal func updateCredential(
        credentialId: String,
        updates: OZStoredCredentialUpdate
    ) async throws {
        let found = try await findRecord(OZCredentialId.canonical(credentialId))
        // The existence read can cancel before the update begins.
        try Task.checkCancellation()
        try await updateRecord(found, updates)
    }

    /// Updates the `lastUsedAt` timestamp on a credential to the current
    /// wall-clock time in milliseconds since the Unix epoch.
    ///
    /// - Parameter credentialId: Identifier of the credential to update.
    /// - Throws:
    ///   - ``SmartAccountCredentialException/NotFound`` when the credential does not exist.
    ///   - ``SmartAccountStorageException/WriteFailed`` when the update fails.
    internal func updateLastUsed(credentialId: String) async throws {
        let update = OZStoredCredentialUpdate(
            lastUsedAt: Int64(Date().timeIntervalSince1970 * 1000)
        )
        try await updateCredential(credentialId: credentialId, updates: update)
    }

    /// Replaces the stored record of `record.credentialId` with `record`, under the
    /// canonical credential ID.
    ///
    /// - Throws:
    ///   - ``SmartAccountValidationException/InvalidInput`` when the credential ID is not
    ///     base64url.
    ///   - ``SmartAccountStorageException/ReadFailed`` or
    ///     ``SmartAccountStorageException/WriteFailed`` when storage fails.
    internal func saveRecord(_ record: OZStoredCredential) async throws {
        let found = try await findRecord(OZCredentialId.canonical(record.credentialId))
        try await saveRecord(record.withCredentialId(found.id), replacing: found)
    }

    internal func saveAdditionMarker(_ record: OZStoredCredential) async throws {
        let found = try await findRecord(OZCredentialId.canonical(record.credentialId))
        if found.record?.holdsApproval == true {
            throw SmartAccountCredentialException.alreadyExists(credentialId: found.id)
        }
        try await saveRecord(record.withCredentialId(found.id), replacing: found)
    }

    // MARK: - Record storage

    /// The stored record of one credential and the storage keys that hold a record of it.
    private struct FoundRecord {

        /// The canonical credential ID.
        let id: String

        /// The record; with records under both spellings, the one that holds an approval,
        /// otherwise the one under the canonical ID.
        let record: OZStoredCredential?

        /// The canonical ID and the padded spelling, each when a record sits under it.
        let storedKeys: [String]
    }

    /// Reads the record of the canonical ID `id`, also under its padded spelling.
    private func findRecord(_ id: String) async throws -> FoundRecord {
        let canonicalRecord = try await reading(id) { try await storage.get(credentialId: id) }
        let paddedId = OZCredentialId.paddedSpelling(of: id)
        guard paddedId != id,
              let paddedRecord = try await reading(paddedId, { try await storage.get(credentialId: paddedId) }) else {
            return FoundRecord(id: id, record: canonicalRecord, storedKeys: canonicalRecord == nil ? [] : [id])
        }
        guard let canonicalRecord else {
            return FoundRecord(id: id, record: paddedRecord, storedKeys: [paddedId])
        }
        let winner = paddedRecord.holdsApproval && !canonicalRecord.holdsApproval ? paddedRecord : canonicalRecord
        return FoundRecord(id: id, record: winner, storedKeys: [id, paddedId])
    }

    /// Saves `record`, whose ID is the canonical one, and removes the padded spelling.
    private func saveRecord(_ record: OZStoredCredential, replacing found: FoundRecord) async throws {
        try await writing(found.id) { try await storage.save(credential: record) }
        for key in found.storedKeys where key != found.id {
            try await writing(key) { try await storage.delete(credentialId: key) }
        }
    }

    /// Applies `updates` to the found record; a record found under the padded spelling
    /// moves to the canonical ID.
    private func updateRecord(_ found: FoundRecord, _ updates: OZStoredCredentialUpdate) async throws {
        guard let record = found.record else {
            throw SmartAccountCredentialException.notFound(credentialId: found.id)
        }
        if found.storedKeys == [found.id] {
            try await writing(found.id) { try await storage.update(credentialId: found.id, updates: updates) }
        } else {
            try await saveRecord(record.withCredentialId(found.id).applyUpdate(updates), replacing: found)
        }
    }

    /// Deletes every stored record of the credential.
    private func removeRecord(_ found: FoundRecord) async throws {
        for key in found.storedKeys {
            try await writing(key) { try await storage.delete(credentialId: key) }
        }
    }

    /// Runs a storage read, wrapping an error that is not a storage error as `ReadFailed`.
    private func reading<T>(_ key: String, _ read: () async throws -> T) async throws -> T {
        do {
            return try await read()
        } catch let error as SmartAccountStorageException {
            throw error
        } catch {
            throw SmartAccountStorageException.readFailed(key: key, cause: error)
        }
    }

    /// Runs a storage write, wrapping an error that is neither a credential nor a storage
    /// error as `WriteFailed`.
    private func writing(_ key: String, _ write: () async throws -> Void) async throws {
        do {
            try await write()
        } catch let error as SmartAccountCredentialException {
            throw error
        } catch let error as SmartAccountStorageException {
            throw error
        } catch {
            throw SmartAccountStorageException.writeFailed(key: key, cause: error)
        }
    }
}
