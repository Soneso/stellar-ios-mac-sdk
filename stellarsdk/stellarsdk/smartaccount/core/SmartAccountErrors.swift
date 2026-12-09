//
//  SmartAccountErrors.swift
//  stellarsdk
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import Foundation

/// Stable numeric identifier for every Smart Account error condition.
///
/// Error code ranges:
/// - `1xxx`: Configuration errors
/// - `2xxx`: Wallet state errors
/// - `3xxx`: Credential errors
/// - `4xxx`: WebAuthn errors
/// - `5xxx`: Transaction errors
/// - `6xxx`: Signer errors
/// - `7xxx`: Validation errors
/// - `8xxx`: Storage errors
/// - `9xxx`: Session errors
/// - `10xxx`: Indexer errors
public enum SmartAccountErrorCode: Int, Sendable, CaseIterable {

    // 1xxx: Configuration errors

    case invalidConfig = 1001
    case missingConfig = 1002

    // 2xxx: Wallet state errors

    case walletNotConnected = 2001
    case walletAlreadyExists = 2002
    case walletNotFound = 2003

    /// The smart account runs code the config does not accept.
    case walletCodeNotAccepted = 2005

    /// The smart account's creation could not be verified against the accepted birth profile.
    case walletProvenanceUnverified = 2006

    /// The passkey could not prove that it controls a signer of the smart account.
    case walletOwnershipUnverified = 2007

    /// The indexer has not yet indexed the ledger that holds the smart account's creation.
    case walletIndexerBehind = 2008

    // 3xxx: Credential errors

    case credentialNotFound = 3001
    case credentialAlreadyExists = 3002
    case credentialInvalid = 3003

    /// Deploying a credential-backed wallet contract failed.
    case credentialDeploymentFailed = 3004

    // 4xxx: WebAuthn errors

    /// WebAuthn registration failed before a credential was created.
    case webAuthnRegistrationFailed = 4001

    case webAuthnAuthenticationFailed = 4002
    case webAuthnNotSupported = 4003
    case webAuthnCancelled = 4004

    // 5xxx: Transaction errors

    case transactionSimulationFailed = 5001
    case transactionSigningFailed = 5002
    case transactionSubmissionFailed = 5003

    /// Polling for transaction completion timed out.
    case transactionTimeout = 5004

    // 6xxx: Signer errors

    case signerNotFound = 6001
    case signerInvalid = 6002

    // 7xxx: Validation errors

    /// The supplied address is not a valid Stellar `G…` or `C…` strkey.
    case invalidAddress = 7001

    case invalidAmount = 7002
    case invalidInput = 7003

    // 8xxx: Storage errors

    case storageReadFailed = 8001
    case storageWriteFailed = 8002

    // 9xxx: Session errors

    /// The session has expired and must be re-established.
    case sessionExpired = 9001

    case sessionInvalid = 9002

    // 10xxx: Indexer errors

    case indexerRequestFailed = 10001
    case indexerTimeout = 10002

    /// Stable numeric error code.
    ///
    /// Equivalent to `rawValue`; provided as a named accessor so callers can refer to
    /// the error code by name without depending on the underlying enum representation.
    public var code: Int { rawValue }
}

/// Base class for every error surfaced by the Smart Account Kit.
///
/// Every error path in the kit funnels into a `SmartAccountException` subclass so callers
/// can rely on a single typed channel for error handling and can map errors back to a
/// stable numeric `SmartAccountErrorCode`.
///
/// Every concrete leaf subclass declares the same `init(message: String, cause: Error? = nil)`.
///
/// Example:
/// ```swift
/// do {
///     try await kit.createWallet(name: "My Wallet")
/// } catch let error as WebAuthnException.Cancelled {
///     print("User cancelled authentication")
/// } catch let error as SmartAccountCredentialException.DeploymentFailed {
///     print("Deployment failed: \(error.message)")
/// } catch let error as SmartAccountException {
///     print("Smart account error \(error.code.code): \(error.message)")
/// }
/// ```
public class SmartAccountException: Error, CustomStringConvertible, @unchecked Sendable {

    /// Stable numeric error code identifying the condition that triggered this exception.
    public let code: SmartAccountErrorCode

    /// Human-readable description of the condition.
    public let message: String

    /// Optional underlying error that caused this exception, preserved for diagnostics.
    public let cause: Error?

    /// Initializes a new `SmartAccountException`.
    ///
    /// - Parameters:
    ///   - code: The stable numeric error code for the condition.
    ///   - message: Human-readable description of the condition.
    ///   - cause: Optional underlying error that triggered this exception.
    fileprivate init(code: SmartAccountErrorCode, message: String, cause: Error? = nil) {
        self.code = code
        self.message = message
        self.cause = cause
    }

    /// Stable string representation including the numeric code and message, plus the cause's
    /// message when one is present.
    public var description: String {
        var output = "SmartAccountException [\(code.code)]: \(message)"
        if let causeMessage = SmartAccountException.message(of: cause) {
            output += " (caused by: \(causeMessage))"
        }
        return output
    }

    /// Wraps an arbitrary error into a `SmartAccountException`.
    ///
    /// If `err` is already a `SmartAccountException`, it is returned unchanged so the original
    /// typed information is preserved through pass-through layers. Otherwise a new exception
    /// subclass matching `defaultCode` is constructed, with the original error preserved as
    /// `cause` for diagnostics.
    ///
    /// - Parameters:
    ///   - err: The error to wrap.
    ///   - defaultCode: The error code to use when wrapping a non-`SmartAccountException`
    ///     error. Defaults to `.invalidInput`.
    /// - Returns: A `SmartAccountException` representing the original error.
    public static func wrapError(
        _ err: Error,
        defaultCode: SmartAccountErrorCode = .invalidInput
    ) -> SmartAccountException {
        if let smartAccountError = err as? SmartAccountException {
            return smartAccountError
        }
        let message = SmartAccountException.message(of: err) ?? String(describing: err)
        switch defaultCode {
        case .invalidConfig:
            return SmartAccountConfigurationException.InvalidConfig(message: message, cause: err)
        case .missingConfig:
            return SmartAccountConfigurationException.MissingConfig(message: message, cause: err)
        case .walletNotConnected:
            return SmartAccountWalletException.NotConnected(message: message, cause: err)
        case .walletAlreadyExists:
            return SmartAccountWalletException.AlreadyExists(message: message, cause: err)
        case .walletNotFound:
            return SmartAccountWalletException.NotFound(message: message, cause: err)
        case .walletCodeNotAccepted:
            return SmartAccountWalletException.CodeNotAccepted(message: message, cause: err)
        case .walletProvenanceUnverified:
            return SmartAccountWalletException.ProvenanceUnverified(message: message, cause: err)
        case .walletOwnershipUnverified:
            return SmartAccountWalletException.OwnershipUnverified(message: message, cause: err)
        case .walletIndexerBehind:
            return SmartAccountWalletException.IndexerBehind(message: message, cause: err)
        case .credentialNotFound:
            return SmartAccountCredentialException.NotFound(message: message, cause: err)
        case .credentialAlreadyExists:
            return SmartAccountCredentialException.AlreadyExists(message: message, cause: err)
        case .credentialInvalid:
            return SmartAccountCredentialException.Invalid(message: message, cause: err)
        case .credentialDeploymentFailed:
            return SmartAccountCredentialException.DeploymentFailed(message: message, cause: err)
        case .webAuthnRegistrationFailed:
            return WebAuthnException.RegistrationFailed(message: message, cause: err)
        case .webAuthnAuthenticationFailed:
            return WebAuthnException.AuthenticationFailed(message: message, cause: err)
        case .webAuthnNotSupported:
            return WebAuthnException.NotSupported(message: message, cause: err)
        case .webAuthnCancelled:
            return WebAuthnException.Cancelled(message: message, cause: err)
        case .transactionSimulationFailed:
            return SmartAccountTransactionException.SimulationFailed(message: message, cause: err)
        case .transactionSigningFailed:
            return SmartAccountTransactionException.SigningFailed(message: message, cause: err)
        case .transactionSubmissionFailed:
            return SmartAccountTransactionException.SubmissionFailed(message: message, cause: err)
        case .transactionTimeout:
            return SmartAccountTransactionException.Timeout(message: message, cause: err)
        case .signerNotFound:
            return SmartAccountSignerException.NotFound(message: message, cause: err)
        case .signerInvalid:
            return SmartAccountSignerException.Invalid(message: message, cause: err)
        case .invalidAddress:
            return SmartAccountValidationException.InvalidAddress(message: message, cause: err)
        case .invalidAmount:
            return SmartAccountValidationException.InvalidAmount(message: message, cause: err)
        case .invalidInput:
            return SmartAccountValidationException.InvalidInput(message: message, cause: err)
        case .storageReadFailed:
            return SmartAccountStorageException.ReadFailed(message: message, cause: err)
        case .storageWriteFailed:
            return SmartAccountStorageException.WriteFailed(message: message, cause: err)
        case .sessionExpired:
            return SmartAccountSessionException.Expired(message: message, cause: err)
        case .sessionInvalid:
            return SmartAccountSessionException.Invalid(message: message, cause: err)
        case .indexerRequestFailed:
            return SmartAccountIndexerException.RequestFailed(message: message, cause: err)
        case .indexerTimeout:
            return SmartAccountIndexerException.Timeout(message: message, cause: err)
        }
    }

    /// Best-effort message extraction for an arbitrary error, used when formatting `cause`
    /// information without losing the underlying description.
    private static func message(of error: Error?) -> String? {
        guard let error = error else { return nil }
        if let smartAccountError = error as? SmartAccountException {
            return smartAccountError.message
        }
        let localized = error.localizedDescription
        if !localized.isEmpty {
            return localized
        }
        return String(describing: error)
    }
}

/// Configuration-related errors (1xxx range).
public class SmartAccountConfigurationException: SmartAccountException, @unchecked Sendable {

    /// Indicates that a supplied configuration value is malformed or rejected.
    public final class InvalidConfig: SmartAccountConfigurationException, @unchecked Sendable {

        public init(message: String, cause: Error? = nil) {
            super.init(code: .invalidConfig, message: message, cause: cause)
        }
    }

    /// Indicates that a required configuration parameter is missing.
    public final class MissingConfig: SmartAccountConfigurationException, @unchecked Sendable {

        public init(message: String, cause: Error? = nil) {
            super.init(code: .missingConfig, message: message, cause: cause)
        }
    }

    public static func invalidConfig(details: String, cause: Error? = nil) -> InvalidConfig {
        return InvalidConfig(message: "Invalid configuration: \(details)", cause: cause)
    }

    public static func missingConfig(param: String, cause: Error? = nil) -> MissingConfig {
        return MissingConfig(message: "Missing required configuration: \(param)", cause: cause)
    }
}

/// Wallet state-related errors (2xxx range).
public class SmartAccountWalletException: SmartAccountException, @unchecked Sendable {

    /// Indicates that no wallet is currently connected.
    public final class NotConnected: SmartAccountWalletException, @unchecked Sendable {

        public init(message: String = "Wallet is not connected", cause: Error? = nil) {
            super.init(code: .walletNotConnected, message: message, cause: cause)
        }
    }

    /// Indicates that a wallet with the same identifier already exists.
    public final class AlreadyExists: SmartAccountWalletException, @unchecked Sendable {

        public init(message: String, cause: Error? = nil) {
            super.init(code: .walletAlreadyExists, message: message, cause: cause)
        }
    }

    /// Indicates that the requested wallet was not found.
    public final class NotFound: SmartAccountWalletException, @unchecked Sendable {

        public init(message: String, cause: Error? = nil) {
            super.init(code: .walletNotFound, message: message, cause: cause)
        }
    }

    /// The smart account runs code that is not in `acceptedWasmHashes`, or no WASM code.
    /// An instance made by `wrapError` carries no contract ID, no hash and an empty list.
    public final class CodeNotAccepted: SmartAccountWalletException, @unchecked Sendable {

        /// The refused smart account; `nil` for an instance made by `wrapError`.
        public let contractId: String?

        /// The WASM hash the account runs, in lowercase hex; `nil` when it runs no WASM code
        /// or the instance was made by `wrapError`.
        public let actualWasmHash: String?

        /// The accepted hashes the check applied, in lowercase; empty for an instance made
        /// by `wrapError`.
        public let acceptedWasmHashes: [String]

        /// Creates the error without a contract ID, a hash and a list; `wrapError` uses it.
        public init(message: String, cause: Error? = nil) {
            self.contractId = nil
            self.actualWasmHash = nil
            self.acceptedWasmHashes = []
            super.init(code: .walletCodeNotAccepted, message: message, cause: cause)
        }

        fileprivate init(
            message: String,
            contractId: String?,
            actualWasmHash: String?,
            acceptedWasmHashes: [String],
            cause: Error? = nil
        ) {
            self.contractId = contractId
            self.actualWasmHash = actualWasmHash
            self.acceptedWasmHashes = acceptedWasmHashes
            super.init(code: .walletCodeNotAccepted, message: message, cause: cause)
        }
    }

    /// The creation of a smart account could not be verified against the accepted birth
    /// profile: the configured deployers, `acceptedBirthWasmHashes`, the constructor and the
    /// creation transaction. An instance made by `wrapError` carries no contract ID and no
    /// reason.
    public final class ProvenanceUnverified: SmartAccountWalletException, @unchecked Sendable {

        /// The smart account whose creation was checked; `nil` for an instance made by
        /// `wrapError`.
        public let contractId: String?

        /// Why the creation could not be verified; `nil` for an instance made by `wrapError`.
        public let reason: SmartAccountWalletProvenanceReason?

        /// Creates the error without a contract ID and a reason; `wrapError` uses it.
        public init(message: String, cause: Error? = nil) {
            self.contractId = nil
            self.reason = nil
            super.init(code: .walletProvenanceUnverified, message: message, cause: cause)
        }

        fileprivate init(
            message: String,
            contractId: String,
            reason: SmartAccountWalletProvenanceReason,
            cause: Error?
        ) {
            self.contractId = contractId
            self.reason = reason
            super.init(code: .walletProvenanceUnverified, message: message, cause: cause)
        }
    }

    /// A passkey could not prove that it controls a signer of a smart account. An instance
    /// made by `wrapError` carries no contract ID and no credential ID.
    public final class OwnershipUnverified: SmartAccountWalletException, @unchecked Sendable {

        /// The smart account; `nil` for an instance made by `wrapError`.
        public let contractId: String?

        /// The credential ID of the passkey; `nil` for an instance made by `wrapError`.
        public let credentialId: String?

        /// Creates the error without a contract ID and a credential ID; `wrapError` uses it.
        public init(message: String, cause: Error? = nil) {
            self.contractId = nil
            self.credentialId = nil
            super.init(code: .walletOwnershipUnverified, message: message, cause: cause)
        }

        fileprivate init(message: String, contractId: String, credentialId: String, cause: Error?) {
            self.contractId = contractId
            self.credentialId = credentialId
            super.init(code: .walletOwnershipUnverified, message: message, cause: cause)
        }
    }

    /// The indexer answer does not list the smart account yet and has not indexed the
    /// latest ledger. An instance made by `wrapError` carries no contract ID and no ledgers.
    public final class IndexerBehind: SmartAccountWalletException, @unchecked Sendable {

        /// The smart account; `nil` for an instance made by `wrapError`.
        public let contractId: String?

        /// The last ledger the indexer has indexed; `nil` for an instance made by `wrapError`.
        public let indexedThroughLedger: Int?

        /// The latest ledger the RPC reported; `nil` for an instance made by `wrapError`.
        public let latestLedger: Int?

        /// Creates the error without a contract ID and ledgers; `wrapError` uses it.
        public init(message: String, cause: Error? = nil) {
            self.contractId = nil
            self.indexedThroughLedger = nil
            self.latestLedger = nil
            super.init(code: .walletIndexerBehind, message: message, cause: cause)
        }

        fileprivate init(
            message: String,
            contractId: String,
            indexedThroughLedger: Int,
            latestLedger: Int,
            cause: Error?
        ) {
            self.contractId = contractId
            self.indexedThroughLedger = indexedThroughLedger
            self.latestLedger = latestLedger
            super.init(code: .walletIndexerBehind, message: message, cause: cause)
        }
    }

    public static func notConnected(details: String? = nil, cause: Error? = nil) -> NotConnected {
        return NotConnected(message: details ?? "Wallet is not connected", cause: cause)
    }

    public static func alreadyExists(identifier: String, cause: Error? = nil) -> AlreadyExists {
        return AlreadyExists(message: "Wallet already exists: \(identifier)", cause: cause)
    }

    public static func notFound(identifier: String, cause: Error? = nil) -> NotFound {
        return NotFound(message: "Wallet not found: \(identifier)", cause: cause)
    }

    /// Creates the code identity error for a smart account whose code the config does not
    /// accept.
    ///
    /// - Parameters:
    ///   - contractId: The refused smart account.
    ///   - actualWasmHash: The WASM hash the account runs, or `nil` when it runs no WASM code.
    ///   - acceptedWasmHashes: The accepted hashes the check applied.
    ///   - cause: Optional underlying error that triggered this exception.
    /// - Returns: The code identity error.
    public static func codeNotAccepted(
        contractId: String,
        actualWasmHash: String?,
        acceptedWasmHashes: [String],
        cause: Error? = nil
    ) -> CodeNotAccepted {
        let normalizedActual = actualWasmHash?.lowercased()
        let normalizedAccepted = acceptedWasmHashes.map { $0.lowercased() }
        let message: String
        if let actual = normalizedActual {
            message = "Smart account \(contractId) runs code \(actual) that is not in acceptedWasmHashes. If the account was upgraded on purpose, add this hash to acceptedWasmHashes."
        } else {
            message = "Smart account \(contractId) runs no WASM code, so it cannot match acceptedWasmHashes."
        }
        return CodeNotAccepted(
            message: message,
            contractId: contractId,
            actualWasmHash: normalizedActual,
            acceptedWasmHashes: normalizedAccepted,
            cause: cause
        )
    }

    /// Creates the provenance error for a smart account whose creation could not be verified.
    ///
    /// - Parameters:
    ///   - contractId: The smart account whose creation was checked.
    ///   - reason: Why the creation could not be verified.
    ///   - details: What the check found and what to configure, appended to the message.
    ///   - cause: Optional underlying error that triggered this exception.
    /// - Returns: The provenance error.
    public static func provenanceUnverified(
        contractId: String,
        reason: SmartAccountWalletProvenanceReason,
        details: String,
        cause: Error? = nil
    ) -> ProvenanceUnverified {
        return ProvenanceUnverified(
            message: "Smart account \(contractId) has unverified birth provenance: \(details)",
            contractId: contractId,
            reason: reason,
            cause: cause
        )
    }

    /// Creates the ownership error for a passkey that could not prove control of a signer of
    /// a smart account.
    ///
    /// - Parameters:
    ///   - contractId: The smart account.
    ///   - credentialId: The credential ID of the passkey.
    ///   - details: What the check found and how to proceed, appended to the message.
    ///   - cause: Optional underlying error that triggered this exception.
    /// - Returns: The ownership error.
    public static func ownershipUnverified(
        contractId: String,
        credentialId: String,
        details: String,
        cause: Error? = nil
    ) -> OwnershipUnverified {
        return OwnershipUnverified(
            message: "Passkey \(credentialId) does not prove control of smart account \(contractId): \(details)",
            contractId: contractId,
            credentialId: credentialId,
            cause: cause
        )
    }

    /// Creates the error for an indexer answer that does not list the smart account and has
    /// not indexed the latest ledger.
    ///
    /// - Parameters:
    ///   - contractId: The smart account.
    ///   - indexedThroughLedger: The last ledger the indexer has indexed.
    ///   - latestLedger: The latest ledger the RPC reported.
    ///   - cause: Optional underlying error that triggered this exception.
    /// - Returns: The indexer-behind error.
    public static func indexerBehind(
        contractId: String,
        indexedThroughLedger: Int,
        latestLedger: Int,
        cause: Error? = nil
    ) -> IndexerBehind {
        return IndexerBehind(
            message: "The indexer has indexed through ledger \(indexedThroughLedger), behind the latest ledger \(latestLedger), and does not list smart account \(contractId) yet; retry once it has caught up",
            contractId: contractId,
            indexedThroughLedger: indexedThroughLedger,
            latestLedger: latestLedger,
            cause: cause
        )
    }
}

/// Why the creation of a smart account could not be verified
/// (``SmartAccountWalletException/ProvenanceUnverified``).
public enum SmartAccountWalletProvenanceReason: Sendable, CaseIterable {

    /// The named contract is neither at an address derived from the passkey and an accepted
    /// deployer nor the contract of the passkey's stored record.
    case notDerivedAddress

    /// The wallet was created with a WASM hash outside `acceptedBirthWasmHashes`.
    case birthBuildNotAccepted

    /// The creation does not fit the birth profile: deployer, salt, constructor signer or
    /// policies, or a creation with the CreateContract (v1) operation.
    case birthProfileMismatch

    /// The creation claimed by the local record or the indexer does not match the fetched
    /// transaction: hash, success, ledger, WASM or a single creation of the wallet.
    case claimMismatch

    /// The claimed transaction succeeded but creates the wallet only inside a contract call,
    /// which the transaction envelope cannot prove.
    case notTopLevelCreation

    /// The history source returned a transaction that does not decode.
    case historyUndecodable

    /// No creation hash is known: no usable local hash and no indexer configured.
    case creationHashUnknown

    /// Neither the RPC nor the configured Horizon source holds the creation transaction.
    case creationHistoryUnavailable

    /// The indexer answer is not a well-formed schema-2 answer.
    case indexerMalformed

    /// The indexer answer reports reducer errors.
    case indexerReducerErrors

    /// The indexer lists the wallet as incomplete.
    case indexerTargetIncomplete

    /// The indexer lists the wallet more than once.
    case indexerTargetDuplicate

    /// The indexer answer is current and does not list the wallet.
    case indexerTargetMissing

    /// Whether retrying the same check cannot verify the creation, because the transaction,
    /// the history or the indexer configuration it depends on will not change.
    public var isPermanent: Bool {
        switch self {
        case .notTopLevelCreation, .creationHashUnknown, .creationHistoryUnavailable, .indexerTargetMissing:
            return true
        case .notDerivedAddress, .birthBuildNotAccepted, .birthProfileMismatch, .claimMismatch,
             .historyUndecodable, .indexerMalformed, .indexerReducerErrors, .indexerTargetIncomplete,
             .indexerTargetDuplicate:
            return false
        }
    }
}

/// Credential-related errors (3xxx range).
public class SmartAccountCredentialException: SmartAccountException, @unchecked Sendable {

    /// Indicates that the requested credential was not found.
    public final class NotFound: SmartAccountCredentialException, @unchecked Sendable {

        public init(message: String, cause: Error? = nil) {
            super.init(code: .credentialNotFound, message: message, cause: cause)
        }
    }

    /// Indicates that a credential with the same identifier already exists.
    public final class AlreadyExists: SmartAccountCredentialException, @unchecked Sendable {

        public init(message: String, cause: Error? = nil) {
            super.init(code: .credentialAlreadyExists, message: message, cause: cause)
        }
    }

    /// Indicates that the credential is malformed or rejected during validation.
    public final class Invalid: SmartAccountCredentialException, @unchecked Sendable {

        public init(message: String, cause: Error? = nil) {
            super.init(code: .credentialInvalid, message: message, cause: cause)
        }
    }

    /// Indicates that deploying a credential-backed wallet contract failed.
    public final class DeploymentFailed: SmartAccountCredentialException, @unchecked Sendable {

        public init(message: String, cause: Error? = nil) {
            super.init(code: .credentialDeploymentFailed, message: message, cause: cause)
        }
    }

    public static func notFound(credentialId: String, cause: Error? = nil) -> NotFound {
        return NotFound(message: "Credential not found: \(credentialId)", cause: cause)
    }

    public static func alreadyExists(credentialId: String, cause: Error? = nil) -> AlreadyExists {
        return AlreadyExists(message: "Credential already exists: \(credentialId)", cause: cause)
    }

    public static func invalid(reason: String, cause: Error? = nil) -> Invalid {
        return Invalid(message: "Invalid credential: \(reason)", cause: cause)
    }

    public static func deploymentFailed(reason: String, cause: Error? = nil) -> DeploymentFailed {
        return DeploymentFailed(message: "Credential deployment failed: \(reason)", cause: cause)
    }
}

/// WebAuthn-related errors (4xxx range).
public class WebAuthnException: SmartAccountException, @unchecked Sendable {

    /// Indicates that WebAuthn registration failed before a credential was created.
    public final class RegistrationFailed: WebAuthnException, @unchecked Sendable {

        public init(message: String, cause: Error? = nil) {
            super.init(code: .webAuthnRegistrationFailed, message: message, cause: cause)
        }
    }

    /// Indicates that WebAuthn authentication failed.
    public final class AuthenticationFailed: WebAuthnException, @unchecked Sendable {

        public init(message: String, cause: Error? = nil) {
            super.init(code: .webAuthnAuthenticationFailed, message: message, cause: cause)
        }
    }

    /// Indicates that the platform does not support WebAuthn for this operation.
    public final class NotSupported: WebAuthnException, @unchecked Sendable {

        public init(message: String = "WebAuthn is not supported on this platform", cause: Error? = nil) {
            super.init(code: .webAuthnNotSupported, message: message, cause: cause)
        }
    }

    /// Indicates that the user cancelled the WebAuthn operation.
    public final class Cancelled: WebAuthnException, @unchecked Sendable {

        public init(message: String = "User cancelled WebAuthn operation", cause: Error? = nil) {
            super.init(code: .webAuthnCancelled, message: message, cause: cause)
        }
    }

    public static func registrationFailed(reason: String, cause: Error? = nil) -> RegistrationFailed {
        return RegistrationFailed(message: "WebAuthn registration failed: \(reason)", cause: cause)
    }

    public static func authenticationFailed(reason: String, cause: Error? = nil) -> AuthenticationFailed {
        return AuthenticationFailed(message: "WebAuthn authentication failed: \(reason)", cause: cause)
    }

    public static func notSupported(details: String? = nil, cause: Error? = nil) -> NotSupported {
        return NotSupported(message: details ?? "WebAuthn is not supported on this platform", cause: cause)
    }

    public static func cancelled(cause: Error? = nil) -> Cancelled {
        return Cancelled(cause: cause)
    }
}

/// Transaction-related errors (5xxx range).
public class SmartAccountTransactionException: SmartAccountException, @unchecked Sendable {

    /// Indicates that transaction simulation against the RPC failed.
    ///
    /// A failure the RPC reports in its simulation response carries the response's diagnostic
    /// events in ``diagnosticEventsXdr`` and the contract error the response reports in
    /// ``reportedContractError``; `OZContractErrorCodes.decodeFromSimulationFailure(_:)` names
    /// a known code. Transport, JSON-RPC and parsing failures and the kit's own checks carry
    /// `[]` and `nil`.
    public final class SimulationFailed: SmartAccountTransactionException, @unchecked Sendable {

        /// The diagnostic events of the failed simulation response as base64
        /// `DiagnosticEventXDR` strings in emission order; empty when the failure has no
        /// simulation response or the response has no events.
        public let diagnosticEventsXdr: [String]

        /// The contract error the failed simulation response reports, or `nil`; see
        /// `SimulateTransactionResponse.reportedContractError()`.
        public let reportedContractError: ReportedContractError?

        public init(message: String, cause: Error? = nil) {
            self.diagnosticEventsXdr = []
            self.reportedContractError = nil
            super.init(code: .transactionSimulationFailed, message: message, cause: cause)
        }

        /// Creates the failure with the simulation response's events and reported contract
        /// error. The message is used as given.
        ///
        /// - Parameters:
        ///   - message: Human-readable description of the failure.
        ///   - diagnosticEventsXdr: The response's base64 diagnostic events, copied as given.
        ///   - reportedContractError: The contract error the response reports, or `nil`.
        ///   - cause: Optional underlying error that triggered this exception.
        public init(
            message: String,
            diagnosticEventsXdr: [String],
            reportedContractError: ReportedContractError?,
            cause: Error? = nil
        ) {
            self.diagnosticEventsXdr = diagnosticEventsXdr
            self.reportedContractError = reportedContractError
            super.init(code: .transactionSimulationFailed, message: message, cause: cause)
        }
    }

    /// Indicates that producing or attaching a signature failed.
    public final class SigningFailed: SmartAccountTransactionException, @unchecked Sendable {

        public init(message: String, cause: Error? = nil) {
            super.init(code: .transactionSigningFailed, message: message, cause: cause)
        }
    }

    /// Indicates that submitting the signed transaction failed.
    public final class SubmissionFailed: SmartAccountTransactionException, @unchecked Sendable {

        public init(message: String, cause: Error? = nil) {
            super.init(code: .transactionSubmissionFailed, message: message, cause: cause)
        }
    }

    /// Indicates that polling for transaction completion timed out.
    public final class Timeout: SmartAccountTransactionException, @unchecked Sendable {

        public init(message: String = "Transaction timed out", cause: Error? = nil) {
            super.init(code: .transactionTimeout, message: message, cause: cause)
        }
    }

    public static func simulationFailed(reason: String, cause: Error? = nil) -> SimulationFailed {
        return SimulationFailed(message: "Transaction simulation failed: \(reason)", cause: cause)
    }

    /// Creates a ``SimulationFailed`` for a failed simulation response.
    ///
    /// The message is "Transaction simulation failed: " and `reason`, followed by
    /// " (contract error in diagnostic events: Error(Contract, #N), contract C...)" when
    /// `reportedContractError` comes from the diagnostic events; the contract part is absent
    /// when the event has no contract ID.
    ///
    /// - Parameters:
    ///   - reason: The failure description, typically a prefix and the RPC's error text.
    ///   - diagnosticEventsXdr: The response's base64 diagnostic events.
    ///   - reportedContractError: The contract error the response reports, or `nil`.
    ///   - cause: Optional underlying error that triggered this exception.
    /// - Returns: The simulation failure.
    public static func simulationFailed(
        reason: String,
        diagnosticEventsXdr: [String],
        reportedContractError: ReportedContractError?,
        cause: Error? = nil
    ) -> SimulationFailed {
        return SimulationFailed(
            message: "Transaction simulation failed: \(reason)"
                + SimulationFailureMessage.suffix(for: reportedContractError),
            diagnosticEventsXdr: diagnosticEventsXdr,
            reportedContractError: reportedContractError,
            cause: cause
        )
    }

    public static func signingFailed(reason: String, cause: Error? = nil) -> SigningFailed {
        return SigningFailed(message: "Transaction signing failed: \(reason)", cause: cause)
    }

    public static func submissionFailed(reason: String, cause: Error? = nil) -> SubmissionFailed {
        return SubmissionFailed(message: "Transaction submission failed: \(reason)", cause: cause)
    }

    public static func timeout(details: String? = nil, cause: Error? = nil) -> Timeout {
        return Timeout(message: details ?? "Transaction timed out", cause: cause)
    }
}

/// Signer-related errors (6xxx range).
public class SmartAccountSignerException: SmartAccountException, @unchecked Sendable {

    /// Indicates that the requested signer is not registered on the wallet.
    public final class NotFound: SmartAccountSignerException, @unchecked Sendable {

        public init(message: String, cause: Error? = nil) {
            super.init(code: .signerNotFound, message: message, cause: cause)
        }
    }

    /// Indicates that the signer is malformed or rejected during validation.
    public final class Invalid: SmartAccountSignerException, @unchecked Sendable {

        public init(message: String, cause: Error? = nil) {
            super.init(code: .signerInvalid, message: message, cause: cause)
        }
    }

    public static func notFound(signerId: String, cause: Error? = nil) -> NotFound {
        return NotFound(message: "Signer not found: \(signerId)", cause: cause)
    }

    public static func invalid(reason: String, cause: Error? = nil) -> Invalid {
        return Invalid(message: "Invalid signer: \(reason)", cause: cause)
    }
}

/// Validation-related errors (7xxx range).
public class SmartAccountValidationException: SmartAccountException, @unchecked Sendable {

    /// Indicates that the supplied address is not a valid Stellar `G…` or `C…` strkey.
    public final class InvalidAddress: SmartAccountValidationException, @unchecked Sendable {

        public init(message: String, cause: Error? = nil) {
            super.init(code: .invalidAddress, message: message, cause: cause)
        }
    }

    /// Indicates that the supplied amount is malformed or out of range.
    public final class InvalidAmount: SmartAccountValidationException, @unchecked Sendable {

        public init(message: String, cause: Error? = nil) {
            super.init(code: .invalidAmount, message: message, cause: cause)
        }
    }

    /// Indicates that a user-supplied input failed validation.
    public final class InvalidInput: SmartAccountValidationException, @unchecked Sendable {

        public init(message: String, cause: Error? = nil) {
            super.init(code: .invalidInput, message: message, cause: cause)
        }
    }

    public static func invalidAddress(address: String, cause: Error? = nil) -> InvalidAddress {
        return InvalidAddress(message: "Invalid address: \(address)", cause: cause)
    }

    /// Builds an `InvalidAmount` error with a uniform `"Invalid amount: <amount>"` message,
    /// optionally suffixed with `" - <reason>"` when a reason is provided.
    public static func invalidAmount(
        amount: String,
        reason: String? = nil,
        cause: Error? = nil
    ) -> InvalidAmount {
        let suffix = reason.map { " - \($0)" } ?? ""
        return InvalidAmount(message: "Invalid amount: \(amount)\(suffix)", cause: cause)
    }

    public static func invalidInput(
        field: String,
        reason: String,
        cause: Error? = nil
    ) -> InvalidInput {
        return InvalidInput(message: "Invalid input for \(field): \(reason)", cause: cause)
    }
}

/// Storage-related errors (8xxx range).
public class SmartAccountStorageException: SmartAccountException, @unchecked Sendable {

    /// Indicates that reading from the storage backend failed.
    public final class ReadFailed: SmartAccountStorageException, @unchecked Sendable {

        public init(message: String, cause: Error? = nil) {
            super.init(code: .storageReadFailed, message: message, cause: cause)
        }
    }

    /// Indicates that writing to the storage backend failed.
    public final class WriteFailed: SmartAccountStorageException, @unchecked Sendable {

        public init(message: String, cause: Error? = nil) {
            super.init(code: .storageWriteFailed, message: message, cause: cause)
        }
    }

    public static func readFailed(key: String, cause: Error? = nil) -> ReadFailed {
        return ReadFailed(message: "Storage read failed for key: \(key)", cause: cause)
    }

    public static func writeFailed(key: String, cause: Error? = nil) -> WriteFailed {
        return WriteFailed(message: "Storage write failed for key: \(key)", cause: cause)
    }
}

/// Session-related errors (9xxx range).
public class SmartAccountSessionException: SmartAccountException, @unchecked Sendable {

    /// Indicates that the session has expired.
    public final class Expired: SmartAccountSessionException, @unchecked Sendable {

        public init(message: String = "Session has expired", cause: Error? = nil) {
            super.init(code: .sessionExpired, message: message, cause: cause)
        }
    }

    /// Indicates that the session is malformed or rejected during validation.
    public final class Invalid: SmartAccountSessionException, @unchecked Sendable {

        public init(message: String, cause: Error? = nil) {
            super.init(code: .sessionInvalid, message: message, cause: cause)
        }
    }

    /// Builds an `Expired` error.
    ///
    /// When `sessionId` is provided the message is `"Session expired: <sessionId>"`; otherwise
    /// the default `"Session has expired"` message is used.
    public static func expired(sessionId: String? = nil, cause: Error? = nil) -> Expired {
        let message = sessionId.map { "Session expired: \($0)" } ?? "Session has expired"
        return Expired(message: message, cause: cause)
    }

    public static func invalid(reason: String, cause: Error? = nil) -> Invalid {
        return Invalid(message: "Invalid session: \(reason)", cause: cause)
    }
}

/// Indexer-related errors (10xxx range).
public class SmartAccountIndexerException: SmartAccountException, @unchecked Sendable {

    /// Indicates that an indexer request failed (network error or non-success HTTP status).
    public final class RequestFailed: SmartAccountIndexerException, @unchecked Sendable {

        public init(message: String, cause: Error? = nil) {
            super.init(code: .indexerRequestFailed, message: message, cause: cause)
        }
    }

    /// Indicates that an indexer request timed out.
    public final class Timeout: SmartAccountIndexerException, @unchecked Sendable {

        public init(message: String, cause: Error? = nil) {
            super.init(code: .indexerTimeout, message: message, cause: cause)
        }
    }

    public static func requestFailed(reason: String, cause: Error? = nil) -> RequestFailed {
        return RequestFailed(message: "Indexer request failed: \(reason)", cause: cause)
    }

    public static func timeout(url: String, cause: Error? = nil) -> Timeout {
        return Timeout(message: "Indexer request timed out: \(url)", cause: cause)
    }
}
