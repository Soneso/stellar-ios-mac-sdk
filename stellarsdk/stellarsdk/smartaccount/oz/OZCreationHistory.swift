//
//  OZCreationHistory.swift
//  stellarsdk
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import Foundation

/// A transaction read from the network history.
internal struct OZHistoryTransaction {

    /// The envelope as the network holds it; a fee bump envelope for a fee bump.
    let envelope: TransactionEnvelopeXDR

    /// Whether the transaction succeeded; for a fee bump, the inner transaction included.
    let successful: Bool

    /// The ledger that includes the transaction.
    let ledger: Int
}

/// Reads a transaction of a wallet by hash, its creation or a signer addition: from the RPC,
/// whose window is short, then from the Horizon source the configuration names.
internal enum OZCreationHistory {

    /// Reads the transaction `hash`, found by its outer or inner hash.
    ///
    /// - Returns: The transaction, or `nil` when neither the RPC nor Horizon holds it.
    ///   Horizon answers HTTP 404 for a hash it does not know and 410 before its history
    ///   window.
    /// - Throws: ``SmartAccountWalletException/ProvenanceUnverified`` with
    ///   ``SmartAccountWalletProvenanceReason/historyUndecodable`` for an answer that does not
    ///   decode; ``SmartAccountTransactionException/SubmissionFailed`` for a failed request.
    static func transaction(
        hash: String,
        contractId: String,
        sorobanServer: SorobanServer,
        horizon: TransactionsService?
    ) async throws -> OZHistoryTransaction? {
        switch await sorobanServer.getTransaction(transactionHash: hash) {
        case .success(let response) where response.status == GetTransactionResponse.STATUS_SUCCESS
            || response.status == GetTransactionResponse.STATUS_FAILED:
            guard let envelope = response.transactionEnvelope, let ledger = response.ledger else {
                throw undecodable(hash: hash, contractId: contractId, source: "the RPC")
            }
            return OZHistoryTransaction(
                envelope: envelope,
                successful: response.status == GetTransactionResponse.STATUS_SUCCESS,
                ledger: ledger
            )
        case .success:
            break
        case .failure(let error):
            throw SmartAccountTransactionException.submissionFailed(
                reason: "Reading the transaction \(hash) from the RPC failed: \(error)",
                cause: error
            )
        }

        guard let horizon else {
            return nil
        }
        switch await horizon.getTransactionDetails(transactionHash: hash) {
        case .success(let details):
            return OZHistoryTransaction(
                envelope: details.transactionEnvelope,
                successful: details.successful,
                ledger: details.ledger
            )
        case .failure(.notFound), .failure(.beforeHistory):
            return nil
        case .failure(.parsingResponseFailed):
            throw undecodable(hash: hash, contractId: contractId, source: "Horizon")
        case .failure(let error):
            throw SmartAccountTransactionException.submissionFailed(
                reason: "Reading the transaction \(hash) from Horizon failed: \(error)",
                cause: error
            )
        }
    }

    private static func undecodable(hash: String, contractId: String, source: String) -> Error {
        return SmartAccountWalletException.provenanceUnverified(
            contractId: contractId,
            reason: .historyUndecodable,
            details: "the transaction \(hash) from \(source) does not decode"
        )
    }
}
