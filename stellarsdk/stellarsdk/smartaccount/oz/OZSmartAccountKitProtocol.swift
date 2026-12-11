//
//  OZSmartAccountKitProtocol.swift
//  stellarsdk
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import Foundation

// MARK: - Connected State

/// The connected state of an OpenZeppelin Smart Account Kit.
///
/// Returned by ``OZSmartAccountKitProtocol/requireConnected()`` after a successful
/// wallet connection. Identifies the contract address bound to the active session
/// and the passkey credential, when one is present.
internal struct ConnectedState: Sendable, Equatable, Hashable {

    /// WebAuthn credential ID (Base64URL-encoded, no padding), or `nil` for a
    /// headless ``OZWalletOperations/connectToContract(contractId:)`` connection
    /// bound to the contract without a passkey credential.
    let credentialId: String?

    /// Smart account contract address (`C…` strkey).
    let contractId: String

    /// Initializes a new `ConnectedState`.
    init(credentialId: String?, contractId: String) {
        self.credentialId = credentialId
        self.contractId = contractId
    }

    /// `true` when this state carries no passkey credential — a headless
    /// ``OZWalletOperations/connectToContract(contractId:)`` connection bound to
    /// the contract alone. The single-passkey submit path consults this to
    /// reject headless callers up front.
    var isHeadless: Bool { credentialId == nil }
}

// MARK: - Credential Manager Protocol

/// Internal credential-metadata persistence protocol consumed by wallet and transaction operations.
internal protocol OZCredentialManagerProtocol: AnyObject, Sendable {

    /// Persists a new credential in the `pending` deployment state.
    ///
    /// - Parameters:
    ///   - credentialId: Base64URL-encoded credential identifier.
    ///   - publicKey: Uncompressed secp256r1 public key (65 bytes starting with `0x04`).
    ///   - contractId: Derived smart account contract address.
    ///   - nickname: Optional display name carried into the stored credential.
    ///   - transports: Optional WebAuthn transport hints captured during registration.
    ///   - deviceType: Optional authenticator device type (`singleDevice` / `multiDevice`).
    ///   - backedUp: Optional cloud-sync flag from the WebAuthn ceremony.
    /// - Returns: The persisted ``OZStoredCredential``.
    /// - Throws: ``SmartAccountValidationException`` for malformed inputs, ``SmartAccountCredentialException``
    ///           for duplicate identifiers, ``SmartAccountStorageException`` for write failures.
    func createPendingCredential(
        credentialId: String,
        publicKey: Data,
        contractId: String,
        nickname: String?,
        transports: [String]?,
        deviceType: String?,
        backedUp: Bool?
    ) async throws -> OZStoredCredential

    /// Saves a completed ceremony without checking the caller's cancellation; `isPrimary`
    /// is written with the record.
    func createPendingCredentialUnchecked(
        credentialId: String,
        publicKey: Data,
        contractId: String,
        nickname: String?,
        transports: [String]?,
        deviceType: String?,
        backedUp: Bool?,
        isPrimary: Bool
    ) async throws -> OZStoredCredential

    /// Fetches a previously stored credential by identifier.
    ///
    /// - Parameter credentialId: Base64URL-encoded credential identifier.
    /// - Returns: The credential when present, otherwise `nil`.
    /// - Throws: ``SmartAccountStorageException`` on read failure.
    func getCredential(credentialId: String) async throws -> OZStoredCredential?

    /// Applies the non-nil fields of `updates` to the stored credential.
    ///
    /// - Throws: ``SmartAccountCredentialException/NotFound``, ``SmartAccountStorageException``.
    func updateCredential(credentialId: String, updates: OZStoredCredentialUpdate) async throws

    /// Replaces the stored record of `record.credentialId` with `record`, clearing every
    /// field `record` leaves nil.
    ///
    /// - Throws: ``SmartAccountValidationException/InvalidInput`` for an ID that is not
    ///   base64url; ``SmartAccountStorageException``.
    func saveRecord(_ record: OZStoredCredential) async throws

    /// Saves `record`, the marker of a passkey addition, unless the stored record of its
    /// credential holds an approval. A completed registration is saved also in a cancelled
    /// task.
    ///
    /// - Throws: ``SmartAccountCredentialException/AlreadyExists`` when the stored record holds
    ///   an approval; ``SmartAccountStorageException`` when storage fails.
    func saveAdditionMarker(_ record: OZStoredCredential) async throws

    /// Updates the credential's last-used timestamp to the current wall-clock time.
    ///
    /// - Parameter credentialId: Base64URL-encoded credential identifier.
    /// - Throws: ``SmartAccountCredentialException``, ``SmartAccountStorageException``.
    func updateLastUsed(credentialId: String) async throws
}

// MARK: - Context Rule Manager Protocol

/// Context-rule introspection surface consumed by transaction operations.
///
/// Wallet operations pre-fetch the stored context rule set before iterating
/// authorization entries so the auth-entry signing loop avoids `N+1` RPC round
/// trips. The raw `SCValXDR` accessor supports inline credential-id discovery
/// for entries whose verifier key data is only available on-chain.
internal protocol OZContextRuleManagerProtocol: AnyObject, Sendable {

    /// Returns the parsed view of the stored context rules on the connected smart
    /// account contract, up to the scan bound.
    ///
    /// - Returns: Parsed context rules in ascending rule-id order.
    /// - Throws: ``SmartAccountTransactionException`` on simulation failure, ``SmartAccountIndexerException``
    ///           when the indexer fallback fails.
    func listContextRules(maxScanId: UInt32?) async throws -> [OZParsedContextRule]

    /// Resolves which context-rule identifiers should be bound into the signing
    /// digest for the supplied authorization entry.
    ///
    /// - Parameters:
    ///   - entry: The authorization entry being signed.
    ///   - signers: The signer values participating in the current ceremony.
    ///   - contextRules: Pre-fetched rule view, supplied to avoid repeated RPC calls.
    ///   - latestLedger: The latest ledger of the signing operation, or `nil` to keep expired rules.
    /// - Returns: One rule identifier per invocation context of the entry.
    /// - Throws: ``SmartAccountValidationException`` when no unique rule matches a context.
    func resolveContextRuleIdsForEntry(
        entry: SorobanAuthorizationEntryXDR,
        signers: [any OZSmartAccountSigner],
        contextRules: [OZParsedContextRule],
        latestLedger: UInt32?
    ) async throws -> [UInt32]

    /// Returns the raw `SCValXDR` representation of the stored context rules, used
    /// for low-level credential-id lookups when local storage is not authoritative.
    ///
    /// - Returns: Raw `Map` ScVal representation of each stored rule up to the scan bound.
    /// - Throws: ``SmartAccountTransactionException`` on simulation failure.
    func getAllContextRules(maxScanId: UInt32?) async throws -> [SCValXDR]

    /// Retrieves the raw `SCValXDR` payload of a single context rule by its
    /// numeric identifier.
    ///
    /// Issues a simulated host-function invocation against the connected
    /// smart-account contract. Use ``parseContextRule(_:)`` to convert the
    /// returned payload into the typed ``OZParsedContextRule`` shape.
    ///
    /// - Parameter id: The context-rule identifier to look up.
    /// - Returns: The raw `SCValXDR` payload returned by the contract.
    /// - Throws: ``SmartAccountWalletException/NotConnected`` when no wallet is connected;
    ///   ``SmartAccountTransactionException`` when the simulation fails.
    func getContextRule(id: UInt32) async throws -> SCValXDR

    /// Parses a raw context-rule `SCValXDR` payload into the typed
    /// ``OZParsedContextRule`` representation.
    ///
    /// - Parameter scVal: The raw `SCValXDR` payload returned by the contract.
    /// - Returns: A typed view over the rule's signers, signer ids, policies,
    ///   policy ids, name, and the last ledger at which the rule applies.
    /// - Throws: ``SmartAccountValidationException`` when the payload is malformed.
    func parseContextRule(_ scVal: SCValXDR) throws -> OZParsedContextRule
}

// MARK: - OZSmartAccountKit Protocol

/// Internal surface that ``OZTransactionOperations`` and ``OZWalletOperations``
/// consume to interact with the kit they belong to.
///
/// The smart-account kit conforms to this protocol. Wallet- and
/// transaction-operations capture a strong reference to the kit through this
/// protocol so they can resolve RPC endpoints, configuration, event emission,
/// persistent storage, and managers without holding a typed kit reference
/// (which would create a circular declaration order between the operations
/// classes and the kit / manager modules they belong to).
///
/// Lifetime: the kit owns both operations classes (`kit.transactionOperations`
/// and `kit.walletOperations`). Each operations instance holds a strong
/// reference back to the kit through this protocol. The kit's own
/// `close()` method is responsible for breaking the cycle when the kit
/// is torn down.
internal protocol OZSmartAccountKitProtocol: AnyObject, Sendable {

    /// Active configuration for the kit.
    var config: OZSmartAccountConfig { get }

    /// Soroban RPC client used for simulation, submission, polling, account
    /// lookups, and contract-data reads.
    var sorobanServer: SorobanServer { get }

    /// Optional indexer client. When `nil`, the cascade in ``OZWalletOperations``
    /// surfaces a "no contract found" error instead of falling through.
    var indexerClient: OZIndexerClient? { get }

    /// Horizon transactions service that reads wallet creations the RPC no longer holds;
    /// `nil` without a Horizon source.
    var horizonTransactions: TransactionsService? { get }

    /// Optional relayer client used for fee-sponsored submission. Auto-detection
    /// in `resolveSubmissionMethod(forceMethod:)` falls back to RPC when this is `nil`.
    var relayerClient: OZRelayerClient? { get }

    /// Event emitter for the kit; receives lifecycle events emitted by wallet
    /// and transaction operations.
    var events: OZSmartAccountEventEmitter { get }

    /// Credential storage and metadata manager.
    var credentialManagerProtocol: OZCredentialManagerProtocol { get }

    /// Context-rule manager used to introspect on-chain rules during the
    /// signing pass and to resolve rule identifiers for authorization entries.
    var contextRuleManagerProtocol: OZContextRuleManagerProtocol { get }

    /// Transaction-operations instance bound to this kit. Wallet operations
    /// delegate the funding flow to this pinned instance so a single
    /// allocation site is shared across all callers.
    var transactionOperations: OZTransactionOperations { get }

    /// Returns the storage adapter used by the kit.
    func getStorage() -> OZStorageAdapter

    /// Returns the deployer keypair, deriving the default deterministic deployer
    /// when no explicit deployer is configured.
    ///
    /// - Returns: The keypair used to deploy smart-account contracts. A custom deployer
    ///   sources and pays every transaction submitted through the RPC or as a signed
    ///   envelope; the shared default signs only the deployment authorization entry and
    ///   requires a relayer for every deployment and transaction. With
    ///   ``OZSmartAccountConfig/deployerSigner`` it is the keypair of the signer's address,
    ///   which holds no secret key.
    /// - Throws: ``SmartAccountConfigurationException`` when default-deployer construction
    ///           fails.
    func getDeployer() async throws -> KeyPair

    /// Returns the connected wallet identity.
    ///
    /// - Returns: ``ConnectedState`` carrying the contract identifier and the
    ///   active credential when one is present (`nil` credential for a headless
    ///   connection).
    /// - Throws: ``SmartAccountWalletException/NotConnected`` when no wallet is connected.
    func requireConnected() throws -> ConnectedState

    /// Records the connected state on the kit.
    ///
    /// - Parameters:
    ///   - credentialId: Base64URL-encoded credential identifier, or `nil` for a
    ///     headless connection bound to the contract alone.
    ///   - contractId: Smart account contract address.
    func setConnectedState(credentialId: String?, contractId: String)

    /// Raised by every write of the connection state, so a session restore can tell whether
    /// the connection it started from is still the current one.
    var connectionGeneration: UInt64 { get }

    /// Ends the connection when it is still the connection of `credentialId` and `contractId`
    /// at `generation`. Emits nothing.
    ///
    /// - Returns: Whether it ended the connection.
    func endConnection(atGeneration generation: UInt64, credentialId: String, contractId: String) -> Bool

    /// Removes the stored session when it names this contract, and disconnects the kit when it
    /// is connected to this contract. Any other connection and any other session stay untouched.
    /// A failure to remove the stored session is dropped, so the error that led here reaches
    /// the caller.
    func dropRefusedWallet(contractId: String) async

    /// Ends the connection without touching storage.
    ///
    /// - Returns: The contract of the connection that ended, `nil` without a connection.
    func clearConnection() -> String?

    /// Removes the stored session when it names this contract.
    func removeSessionIfFor(contractId: String) async throws

    /// Signer manager bound to this kit. Exposed through the protocol so
    /// sibling managers and tests can resolve it without holding a typed
    /// reference to the kit's concrete class.
    var signerManager: OZSignerManager { get }

    /// Policy manager bound to this kit.
    var policyManager: OZPolicyManager { get }

    /// Multi-signer manager bound to this kit. Coordinates signature
    /// collection across passkey and wallet signers when a manager method is
    /// invoked with a non-empty `selectedSigners` list.
    var multiSignerManager: OZMultiSignerManager { get }

    /// Kit-owned external-signer manager. The single front door for all
    /// external (non-passkey) signing sources. Constructed at kit
    /// initialization from the configuration's wallet adapter and Ed25519
    /// adapter; always non-`nil` and valid after ``close()``.
    var externalSigners: OZExternalSignerManager { get }

    /// Connected smart-account contract identifier, when a wallet is
    /// connected. Returns `nil` when no wallet is connected; callers that
    /// require connectivity should use ``requireConnected()`` instead.
    var contractId: String? { get }
}
