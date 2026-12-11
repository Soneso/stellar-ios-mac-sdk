//
//  OZCredentialRecords.swift
//  stellarsdk
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import Foundation

/// How a stored credential record relates to the wallet it names.
internal enum OZRecordKind: Equatable {

    /// The record names a wallet at a derived address of its credential, or no wallet, and
    /// has no context rule: its passkey is the wallet's birth signer.
    case birthSigner

    /// The record holds a context rule ID: its passkey was added to or confirmed on the wallet.
    case secondary

    /// The record has no context rule and names a wallet off the derived addresses.
    case neither
}

extension OZStoredCredential {

    /// The record's wallet; `nil` for none and for the empty string `saveCredential` stores.
    internal var contractOrNil: String? {
        guard let contractId, !contractId.isEmpty else {
            return nil
        }
        return contractId
    }

    /// Whether the record holds this device's approval of the wallet `contractId`.
    internal func isApproved(for contractId: String) -> Bool {
        return holdsApproval && contractOrNil == contractId
    }

    /// Whether the record marks a passkey this device added and has not approved yet.
    internal var isAdditionMarker: Bool {
        return contextRuleId != nil && deploymentStatus != .deployed
    }

    /// The kind of the record, given the derived addresses of its credential. The accepted
    /// deployers are read at call time, so removing a deployer turns its records into
    /// records of neither kind.
    internal func kind(derivedAddresses: [String]) -> OZRecordKind {
        if contextRuleId != nil {
            return .secondary
        }
        guard let contract = contractOrNil else {
            return .birthSigner
        }
        return derivedAddresses.contains(contract) ? .birthSigner : .neither
    }

    /// The same record under `credentialId`.
    internal func withCredentialId(_ credentialId: String) -> OZStoredCredential {
        return OZStoredCredential(
            credentialId: credentialId,
            publicKey: publicKey,
            contractId: contractId,
            deploymentStatus: deploymentStatus,
            deploymentError: deploymentError,
            deploymentTransactionHash: deploymentTransactionHash,
            contextRuleId: contextRuleId,
            birthWasmHash: birthWasmHash,
            createdAt: createdAt,
            lastUsedAt: lastUsedAt,
            nickname: nickname,
            isPrimary: isPrimary,
            transports: transports,
            deviceType: deviceType,
            backedUp: backedUp
        )
    }

    /// The record with the status `status` and the error `error`, everything else kept.
    internal func withStatus(_ status: OZCredentialDeploymentStatus, error: String?) -> OZStoredCredential {
        return OZStoredCredential(
            credentialId: credentialId,
            publicKey: publicKey,
            contractId: contractId,
            deploymentStatus: status,
            deploymentError: error,
            deploymentTransactionHash: deploymentTransactionHash,
            contextRuleId: contextRuleId,
            birthWasmHash: birthWasmHash,
            createdAt: createdAt,
            lastUsedAt: lastUsedAt,
            nickname: nickname,
            isPrimary: isPrimary,
            transports: transports,
            deviceType: deviceType,
            backedUp: backedUp
        )
    }

    /// The record as this device's approval of `contractId`: status `.deployed` with
    /// `birthWasmHash`, no error, and the app's metadata kept.
    internal func approving(
        contractId: String,
        birthWasmHash: String,
        publicKey: Data,
        contextRuleId: UInt32?,
        isPrimary: Bool,
        deploymentTransactionHash: String?
    ) -> OZStoredCredential {
        return OZStoredCredential(
            credentialId: credentialId,
            publicKey: publicKey,
            contractId: contractId,
            deploymentStatus: .deployed,
            deploymentTransactionHash: deploymentTransactionHash,
            contextRuleId: contextRuleId,
            birthWasmHash: birthWasmHash,
            createdAt: createdAt,
            lastUsedAt: lastUsedAt,
            nickname: nickname,
            isPrimary: isPrimary,
            transports: transports,
            deviceType: deviceType,
            backedUp: backedUp
        )
    }

    /// The record a verified birth-signer connect saves: the approval of `contractId` with
    /// the birth signer's key, as primary, without rule ID or transaction hash. The app's
    /// metadata of `record` is kept; without a record one is created.
    internal static func approvedBirthSigner(
        record: OZStoredCredential?,
        credentialId: String,
        contractId: String,
        birthWasmHash: String,
        publicKey: Data
    ) -> OZStoredCredential {
        let base = record ?? OZStoredCredential(credentialId: credentialId, publicKey: publicKey)
        return base.approving(contractId: contractId, birthWasmHash: birthWasmHash, publicKey: publicKey,
                              contextRuleId: nil, isPrimary: true, deploymentTransactionHash: nil)
    }
}

extension OZSmartAccountConfig {

    /// The configured deployer followed by ``acceptedDeployers``, without duplicates.
    internal func acceptedDeployerAccounts() async throws -> [String] {
        var accounts = [try await effectiveDeployer().accountId]
        for deployer in acceptedDeployers where !accounts.contains(deployer) {
            accounts.append(deployer)
        }
        return accounts
    }

    /// The wallet addresses derived from `credentialId` and each accepted deployer, the
    /// configured deployer's first.
    internal func derivedAddresses(credentialId: Data) async throws -> [String] {
        return try await acceptedDeployerAccounts().map { deployer in
            try SmartAccountUtils.deriveContractAddress(
                credentialId: credentialId,
                deployerPublicKey: deployer,
                networkPassphrase: networkPassphrase
            )
        }
    }
}
