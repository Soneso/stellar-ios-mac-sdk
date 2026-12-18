//
//  OZWalletProvenanceErrors.swift
//  stellarsdk
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import Foundation

extension SmartAccountWalletException {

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

    /// The indexer reports reducer errors and does not list the wallet, without being behind.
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
