//
//  MockOZSmartAccountKit.swift
//  stellarsdkUnitTests
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import Foundation
@testable import stellarsdk

/// Test double for the smart account kit dependency consumed by
/// ``OZTransactionOperations`` and ``OZWalletOperations``.
///
/// Holds an in-memory connected state, a `SorobanServer` (configured against a
/// non-routable host so live RPC calls fail cleanly unless a `MockSorobanServer`
/// is supplied), a real ``OZInMemoryStorageAdapter``, an in-memory credential
/// manager that satisfies the ``OZCredentialManagerProtocol`` surface, and a
/// stub context-rule manager that returns empty data so the signing pass
/// falls through to the on-chain fallback when it is exercised.
final class MockOZSmartAccountKit: OZSmartAccountKitProtocol, @unchecked Sendable {

    // MARK: - OZSmartAccountKitProtocol surface

    let config: OZSmartAccountConfig
    let sorobanServer: SorobanServer
    var indexerClient: OZIndexerClient?
    var horizonTransactions: TransactionsService?
    var relayerClient: OZRelayerClient?
    let events: OZSmartAccountEventEmitter
    let credentialManagerProtocol: OZCredentialManagerProtocol
    let contextRuleManagerProtocol: OZContextRuleManagerProtocol

    // MARK: - Connected state

    private let stateLock = NSLock()
    private var connectedCredentialId: String?
    private var connectedContractId: String?
    private var generation: UInt64 = 0

    // MARK: - Pinned transactionOperations

    private let txOpsLock = NSLock()
    private var _transactionOperations: OZTransactionOperations?
    var pollingClock: OZTestPollingClock?

    /// Lazy-init pinned transaction-operations instance. Constructing on first
    /// access avoids the circular declaration between the kit and the
    /// operations classes; subsequent calls return the same instance so test
    /// assertions over invocation counts remain stable.
    var transactionOperations: OZTransactionOperations {
        txOpsLock.lock()
        defer { txOpsLock.unlock() }
        if let existing = _transactionOperations {
            return existing
        }
        let created: OZTransactionOperations
        if let clock = pollingClock {
            created = OZTransactionOperations(kit: self, now: { clock.now() }, sleep: { try await clock.sleep($0) })
        } else {
            created = OZTransactionOperations(kit: self)
        }
        _transactionOperations = created
        return created
    }

    // MARK: - Manager surface

    private let managerLock = NSLock()
    private var _signerManager: OZSignerManager?
    private var _policyManager: OZPolicyManager?
    private var _multiSignerManager: OZMultiSignerManager?

    /// Test override for ``signerManager``. When set, the supplied instance is
    /// returned instead of the lazily-constructed default.
    var signerManagerOverride: OZSignerManager?

    /// Test override for ``policyManager``.
    var policyManagerOverride: OZPolicyManager?

    /// Test override for ``multiSignerManager``. Tests that need to assert
    /// invocation behaviour install a recording subclass here.
    var multiSignerManagerOverride: OZMultiSignerManager?

    /// Pre-built external-signer manager returned by ``externalSigners``.
    /// Tests that exercise the wallet or Ed25519 signing path install one here
    /// (or rely on the default manager constructed from ``config``).
    var externalSignersOverride: OZExternalSignerManager?

    /// Lazily-constructed signer manager bound to this kit. Returns the
    /// override when one is installed.
    var signerManager: OZSignerManager {
        if let override = signerManagerOverride { return override }
        managerLock.lock()
        defer { managerLock.unlock() }
        if let existing = _signerManager { return existing }
        let created = OZSignerManager(kit: self)
        _signerManager = created
        return created
    }

    /// Lazily-constructed policy manager bound to this kit.
    var policyManager: OZPolicyManager {
        if let override = policyManagerOverride { return override }
        managerLock.lock()
        defer { managerLock.unlock() }
        if let existing = _policyManager { return existing }
        let created = OZPolicyManager(kit: self)
        _policyManager = created
        return created
    }

    /// Lazily-constructed multi-signer manager bound to this kit.
    var multiSignerManager: OZMultiSignerManager {
        if let override = multiSignerManagerOverride { return override }
        managerLock.lock()
        defer { managerLock.unlock() }
        if let existing = _multiSignerManager { return existing }
        let created = OZMultiSignerManager(kit: self)
        _multiSignerManager = created
        return created
    }

    /// Kit-owned external-signer manager returned by the protocol requirement.
    ///
    /// Returns ``externalSignersOverride`` when set, otherwise lazily constructs
    /// a manager from the mock config's wallet adapter and Ed25519 adapter so
    /// tests that don't need a custom manager still satisfy the protocol.
    var externalSigners: OZExternalSignerManager {
        if let override = externalSignersOverride { return override }
        return OZExternalSignerManager(
            networkPassphrase: config.networkPassphrase,
            walletAdapter: config.externalWallet,
            ed25519Adapter: config.externalEd25519Adapter
        )
    }

    /// Connected contract identifier or `nil` when no wallet is connected.
    var contractId: String? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return connectedContractId
    }

    // MARK: - Test hooks

    /// Pre-set deployer keypair used for `getDeployer()`. When nil, a fresh
    /// random keypair is created on every call.
    var configuredDeployer: KeyPair?
    var onGetDeployer: (@Sendable () throws -> Void)?
    var onRequireConnected: (@Sendable () throws -> Void)?

    /// Underlying storage adapter (also returned by `getStorage()` unless `storageOverride` is set).
    let storage: OZInMemoryStorageAdapter

    /// Optional storage adapter returned by `getStorage()` instead of `storage`.
    var storageOverride: OZStorageAdapter?

    /// Records the last `setConnectedState` invocation so tests can assert
    /// state writes occurred. The credential id is `nil` for a headless connection.
    private(set) var setConnectedStateInvocations: [(credentialId: String?, contractId: String)] = []

    // MARK: - Initialization

    init(
        config: OZSmartAccountConfig,
        sorobanServer: SorobanServer? = nil,
        relayerClient: OZRelayerClient? = nil,
        indexerClient: OZIndexerClient? = nil,
        events: OZSmartAccountEventEmitter? = nil,
        credentialManager: MockCredentialManager? = nil,
        contextRuleManager: OZContextRuleManagerProtocol? = nil
    ) {
        self.config = config
        // why: pointing at localhost with a high port that nothing listens on
        // yields an immediate connection-refused error from the local TCP
        // stack rather than waiting for the OS-level connection timeout. This
        // keeps RPC-touching tests fast (sub-second) while still exercising
        // the failure path through SorobanServer.
        self.sorobanServer = sorobanServer ?? SorobanServer(
            endpoint: "http://127.0.0.1:1"
        )
        self.relayerClient = relayerClient
        self.indexerClient = indexerClient
        self.events = events ?? OZSmartAccountEventEmitter()
        self.storage = config.storage as? OZInMemoryStorageAdapter ?? OZInMemoryStorageAdapter()
        self.credentialManagerProtocol = credentialManager ?? MockCredentialManager(storage: self.storage)
        self.contextRuleManagerProtocol = contextRuleManager ?? StubContextRuleManager()
    }

    func getStorage() -> OZStorageAdapter {
        return storageOverride ?? storage
    }

    func getDeployer() async throws -> KeyPair {
        try onGetDeployer?()
        if let deployer = configuredDeployer {
            return deployer
        }
        return try await config.effectiveDeployer()
    }

    func requireConnected() throws -> ConnectedState {
        try onRequireConnected?()
        stateLock.lock()
        defer { stateLock.unlock() }
        guard let contractId = connectedContractId else {
            throw SmartAccountWalletException.notConnected(
                details: "No wallet connected"
            )
        }
        return ConnectedState(credentialId: connectedCredentialId, contractId: contractId)
    }

    func setConnectedState(credentialId: String?, contractId: String) {
        stateLock.lock()
        writeConnection(credentialId: credentialId, contractId: contractId)
        setConnectedStateInvocations.append((credentialId, contractId))
        stateLock.unlock()
    }

    /// Writes the connection state and raises the generation, as the kit does; the caller holds `stateLock`.
    private func writeConnection(credentialId: String?, contractId: String?) {
        connectedCredentialId = credentialId
        connectedContractId = contractId
        generation += 1
    }

    var connectionGeneration: UInt64 {
        stateLock.lock()
        defer { stateLock.unlock() }
        return generation
    }

    func endConnection(atGeneration generation: UInt64, credentialId: String, contractId: String) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard self.generation == generation, connectedCredentialId == credentialId, connectedContractId == contractId else {
            return false
        }
        writeConnection(credentialId: nil, contractId: nil)
        return true
    }

    func dropRefusedWallet(contractId: String) async {
        let cleared = clearConnectedStateIfMatching(contractId: contractId)
        do {
            try await removeSessionIfFor(contractId: contractId)
        } catch {}
        if cleared {
            events.emit(.walletDisconnected(contractId: contractId))
        }
    }

    func removeSessionIfFor(contractId: String) async throws {
        let activeStorage = getStorage()
        if let session = try await activeStorage.getSession(), session.contractId == contractId {
            try await activeStorage.clearSession()
        }
    }

    func clearConnection() -> String? {
        stateLock.lock()
        defer { stateLock.unlock() }
        let previous = connectedContractId
        writeConnection(credentialId: nil, contractId: nil)
        return previous
    }

    private func clearConnectedStateIfMatching(contractId: String) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard connectedContractId == contractId else {
            return false
        }
        writeConnection(credentialId: nil, contractId: nil)
        return true
    }

    // MARK: - Test helpers

    /// Returns the current connected state without throwing. Used by tests.
    var currentConnectedState: ConnectedState? {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard let contractId = connectedContractId else {
            return nil
        }
        return ConnectedState(credentialId: connectedCredentialId, contractId: contractId)
    }

    var isConnected: Bool {
        return currentConnectedState != nil
    }

    /// Clears the connected state. Used by tests to model `disconnect`.
    func clearConnectedState() {
        _ = clearConnection()
    }
}

// ============================================================================
// MockCredentialManager
// ============================================================================

/// In-memory credential manager used by the operations-unit tests. Persists
/// credentials in the supplied ``OZInMemoryStorageAdapter`` and records the
/// most recent invocations so tests can assert call counts and arguments.
final class MockCredentialManager: OZCredentialManagerProtocol, @unchecked Sendable {

    private let storage: OZInMemoryStorageAdapter
    private let stateQueue = DispatchQueue(label: "MockCredentialManager.state")

    // Recorded invocations
    private var _createPendingCalls: [(credentialId: String, publicKey: Data, contractId: String)] = []
    private var _getCredentialCalls: [String] = []
    private var _updateCalls: [(credentialId: String, updates: OZStoredCredentialUpdate)] = []
    private var _savedRecords: [OZStoredCredential] = []
    private var _updateLastUsedCalls: [String] = []

    // Hooks
    var throwOnCreatePending: Error?
    var throwOnSaveRecord: Error?
    var throwOnGetCredential: SmartAccountException?
    /// Returns the error an update throws, nil to apply it.
    var updateError: ((OZStoredCredentialUpdate) -> Error?)?
    var throwOnUpdateLastUsed: SmartAccountException?

    var createPendingCalls: [(credentialId: String, publicKey: Data, contractId: String)] {
        return stateQueue.sync { _createPendingCalls }
    }
    var getCredentialCalls: [String] {
        return stateQueue.sync { _getCredentialCalls }
    }
    var updateCalls: [(credentialId: String, updates: OZStoredCredentialUpdate)] {
        return stateQueue.sync { _updateCalls }
    }
    /// The `.failed` updates, the deployment failures the operations recorded.
    var failureUpdates: [(credentialId: String, updates: OZStoredCredentialUpdate)] {
        return updateCalls.filter { $0.updates.deploymentStatus == .failed }
    }
    var savedRecords: [OZStoredCredential] {
        return stateQueue.sync { _savedRecords }
    }
    var updateLastUsedCalls: [String] {
        return stateQueue.sync { _updateLastUsedCalls }
    }

    init(storage: OZInMemoryStorageAdapter) {
        self.storage = storage
    }

    func createPendingCredential(
        credentialId: String,
        publicKey: Data,
        contractId: String,
        nickname: String?,
        transports: [String]?,
        deviceType: String?,
        backedUp: Bool?
    ) async throws -> OZStoredCredential {
        return try await createPendingCredentialUnchecked(
            credentialId: credentialId, publicKey: publicKey, contractId: contractId, nickname: nickname,
            transports: transports, deviceType: deviceType, backedUp: backedUp, isPrimary: false)
    }

    /// Saves a completed ceremony without checking the caller's cancellation.
    func createPendingCredentialUnchecked(
        credentialId: String,
        publicKey: Data,
        contractId: String,
        nickname: String?,
        transports: [String]?,
        deviceType: String?,
        backedUp: Bool?,
        isPrimary: Bool
    ) async throws -> OZStoredCredential {
        let hook: Error? = stateQueue.sync {
            _createPendingCalls.append((credentialId, publicKey, contractId))
            return throwOnCreatePending
        }
        if let hook = hook { throw hook }
        let credential = OZStoredCredential(
            credentialId: credentialId,
            publicKey: publicKey,
            contractId: contractId,
            deploymentStatus: .pending,
            nickname: nickname,
            isPrimary: isPrimary,
            transports: transports,
            deviceType: deviceType,
            backedUp: backedUp
        )
        try await storage.save(credential: credential)
        return credential
    }

    func getCredential(credentialId: String) async throws -> OZStoredCredential? {
        let hook: SmartAccountException? = stateQueue.sync {
            _getCredentialCalls.append(credentialId)
            return throwOnGetCredential
        }
        if let hook = hook { throw hook }
        return try await storage.get(credentialId: credentialId)
    }

    func updateCredential(credentialId: String, updates: OZStoredCredentialUpdate) async throws {
        let hook: Error? = stateQueue.sync {
            _updateCalls.append((credentialId, updates))
            return updateError?(updates)
        }
        if let hook = hook { throw hook }
        try await storage.update(credentialId: credentialId, updates: updates)
    }

    func saveRecord(_ record: OZStoredCredential) async throws {
        let hook: Error? = stateQueue.sync {
            _savedRecords.append(record)
            return throwOnSaveRecord
        }
        if let hook = hook { throw hook }
        try await storage.save(credential: record)
    }

    func saveAdditionMarker(_ record: OZStoredCredential) async throws {
        if try await storage.get(credentialId: record.credentialId)?.holdsApproval == true {
            throw SmartAccountCredentialException.alreadyExists(credentialId: record.credentialId)
        }
        try await storage.save(credential: record)
    }

    func updateLastUsed(credentialId: String) async throws {
        let hook: SmartAccountException? = stateQueue.sync {
            _updateLastUsedCalls.append(credentialId)
            return throwOnUpdateLastUsed
        }
        if let hook = hook { throw hook }
    }
}

// ============================================================================
// StubContextRuleManager
// ============================================================================

/// Empty-context-rule manager used by tests that exercise the validation surface
/// of ``OZTransactionOperations``. Returns empty rule lists so the signing pass
/// (when reached) falls through to the on-chain fallback without performing
/// real RPC traffic.
final class StubContextRuleManager: OZContextRuleManagerProtocol, @unchecked Sendable {

    var listRulesResult: [OZParsedContextRule] = []
    var resolveContextRuleIdsResult: [UInt32] = []
    var getAllContextRulesResult: [SCValXDR] = []
    var resolveLatestLedgers: [UInt32?] = []

    var throwOnListContextRules: SmartAccountException?
    var throwOnResolveContextRuleIdsForEntry: SmartAccountException?
    var throwOnGetAllContextRules: SmartAccountException?

    func listContextRules(maxScanId: UInt32? = nil) async throws -> [OZParsedContextRule] {
        if let hook = throwOnListContextRules { throw hook }
        return listRulesResult
    }

    func resolveContextRuleIdsForEntry(
        entry: SorobanAuthorizationEntryXDR,
        signers: [any OZSmartAccountSigner],
        contextRules: [OZParsedContextRule],
        latestLedger: UInt32?
    ) async throws -> [UInt32] {
        resolveLatestLedgers.append(latestLedger)
        if let hook = throwOnResolveContextRuleIdsForEntry { throw hook }
        return resolveContextRuleIdsResult
    }

    func getAllContextRules(maxScanId: UInt32? = nil) async throws -> [SCValXDR] {
        if let hook = throwOnGetAllContextRules { throw hook }
        return getAllContextRulesResult
    }

    // MARK: - Context-rule manager extended surface

    /// Pre-set raw rule keyed by id for ``getContextRule(id:)``.
    var getContextRuleResultsById: [UInt32: SCValXDR] = [:]

    /// Pre-set parsed rule returned by ``parseContextRule(_:)``.
    var parseContextRuleResult: OZParsedContextRule?

    /// Optional thrown error for ``getContextRule(id:)``.
    var throwOnGetContextRule: SmartAccountException?

    /// Optional thrown error for ``parseContextRule(_:)``.
    var throwOnParseContextRule: SmartAccountException?

    /// Records every call to ``getContextRule(id:)`` so tests can assert the
    /// stub was consulted.
    private(set) var getContextRuleCalls: [UInt32] = []

    /// Counts every invocation of ``parseContextRule(_:)``.
    private(set) var parseContextRuleCalls: Int = 0

    func getContextRule(id: UInt32) async throws -> SCValXDR {
        getContextRuleCalls.append(id)
        if let hook = throwOnGetContextRule { throw hook }
        if let value = getContextRuleResultsById[id] { return value }
        return SCValXDR.void
    }

    func parseContextRule(_ scVal: SCValXDR) throws -> OZParsedContextRule {
        parseContextRuleCalls += 1
        if let hook = throwOnParseContextRule { throw hook }
        if let value = parseContextRuleResult { return value }
        throw SmartAccountValidationException.invalidInput(
            field: "scVal",
            reason: "Stub holds no parsed rule"
        )
    }
}

/// Advances visibility deadlines without making RPC-script tests wait in real time.
final class OZTestPollingClock: Sendable {
    private let time = LockedBox<UInt64>(1)

    func now() -> DispatchTime {
        DispatchTime(uptimeNanoseconds: time.get())
    }

    func sleep(_ nanoseconds: UInt64) async throws {
        try Task.checkCancellation()
        time.modify { $0 += nanoseconds }
    }
}
