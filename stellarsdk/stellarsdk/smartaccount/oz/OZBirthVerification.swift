//
//  OZBirthVerification.swift
//  stellarsdk
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import Foundation

/// What a verified wallet creation establishes.
internal struct OZVerifiedBirth: Equatable {

    /// The WASM hash the wallet was created with, lowercase hex.
    let wasmHash: String

    /// The wallet's single constructor signer.
    let signer: OZBirthProfile.BirthSigner
}

/// Verifies a wallet's creation transaction against the birth profile: one routine for a
/// connect and for sync. The creation hash comes from the stored record or, when that
/// transaction is no successful creation of the wallet, from the indexer.
internal struct OZBirthVerification {

    let kit: OZSmartAccountKitProtocol

    /// The creation of a wallet as a claim names it.
    private struct CreationClaim {
        let hash: String
        let ledger: Int?
        let wasmHash: String?
    }

    /// Verifies the creation of `contractId` for the passkey `credentialId`.
    ///
    /// - Parameters:
    ///   - contractId: The wallet.
    ///   - credentialId: The raw credential ID the creation must name as its signer.
    ///   - recordKey: The stored public key the creation must name, when a record holds one.
    ///   - localHash: The creation hash the stored record holds.
    ///   - latestLedger: The latest ledger of the wallet's instance read.
    /// - Throws: ``SmartAccountWalletException/ProvenanceUnverified``,
    ///   ``SmartAccountWalletException/IndexerBehind``,
    ///   ``SmartAccountWalletException/OwnershipUnverified`` when the creation names another
    ///   passkey, and the errors of a failed request.
    func verify(
        contractId: String,
        credentialId: Data,
        recordKey: Data?,
        localHash: String?,
        latestLedger: Int
    ) async throws -> OZVerifiedBirth {
        let birth = try await verifiedCreation(
            contractId: contractId, credentialId: credentialId, localHash: localHash, latestLedger: latestLedger)
        if birth.signer.credentialId != credentialId || (recordKey.map { $0 != birth.signer.publicKey } ?? false) {
            throw SmartAccountWalletException.ownershipUnverified(
                contractId: contractId,
                credentialId: credentialId.base64URLEncodedString(),
                details: "the wallet was created for another passkey; confirm this passkey with confirmPasskeySigner on a device where its wallet is verified"
            )
        }
        return birth
    }

    /// The verified creation of `contractId`, whatever passkey it names.
    private func verifiedCreation(
        contractId: String, credentialId: Data, localHash: String?, latestLedger: Int
    ) async throws -> OZVerifiedBirth {
        let deployers = try await kit.config.acceptedDeployerAccounts()
        var localTransaction: OZHistoryTransaction?
        if let localHash {
            localTransaction = try await history(hash: localHash, contractId: contractId)
            if let transaction = localTransaction, transaction.successful, createsTarget(transaction, contractId: contractId) {
                return try decide(transaction, claim: CreationClaim(hash: localHash, ledger: nil, wasmHash: nil),
                                  contractId: contractId, deployers: deployers)
            }
        }
        guard let indexer = kit.indexerClient else {
            guard let localHash else {
                throw provenance(contractId, .creationHashUnknown, "no creation hash is stored and no indexer is configured")
            }
            guard localTransaction != nil else {
                throw historyUnavailable(contractId, hash: localHash)
            }
            throw provenance(contractId, .creationHashUnknown,
                             "no usable creation hash is known on this device: the stored transaction \(localHash) failed or creates no wallet at this address, and no indexer is configured")
        }
        let claim = try await indexerClaim(
            indexer: indexer, credentialId: credentialId, contractId: contractId, latestLedger: latestLedger)
        guard let transaction = try await history(hash: claim.hash, contractId: contractId) else {
            throw historyUnavailable(contractId, hash: claim.hash)
        }
        return try decide(transaction, claim: claim, contractId: contractId, deployers: deployers)
    }

    /// The refusal for a creation transaction that neither the RPC nor Horizon holds.
    private func historyUnavailable(_ contractId: String, hash: String) -> Error {
        return provenance(contractId, .creationHistoryUnavailable,
                          "neither the RPC nor the configured Horizon source holds the creation transaction \(hash); configure horizonUrl with a full-history Horizon source")
    }

    private func history(hash: String, contractId: String) async throws -> OZHistoryTransaction? {
        return try await OZCreationHistory.transaction(
            hash: hash, contractId: contractId,
            sorobanServer: kit.sorobanServer, horizon: kit.horizonTransactions
        )
    }

    /// The indexer's creation claim for `contractId`; the answer is read as smart-account-kit
    /// reads each candidate, but only the wallet's own candidate must be complete, and reducer
    /// errors and an index behind the latest ledger block only a missing wallet.
    private func indexerClaim(
        indexer: OZIndexerClient, credentialId: Data, contractId: String, latestLedger: Int
    ) async throws -> CreationClaim {
        let answer: OZCredentialLookupResponse
        do {
            answer = try await indexer.validatedLookup(credentialId: credentialId.base64URLEncodedString())
        } catch let malformed as OZMalformedIndexerAnswer {
            throw provenance(contractId, .indexerMalformed, malformed.message)
        }
        let behind = answer.isBehind(latestLedger: latestLedger)
        // An incomplete answer must be explained by the lag, reducer errors or an incomplete candidate.
        if !answer.complete && !behind && !answer.hasReducerErrors
            && !answer.contracts.contains(where: { $0.incomplete == true }) {
            throw provenance(contractId, .indexerMalformed, "the indexer answer is incomplete without a reason")
        }
        let candidates = answer.contracts.filter { $0.contractId == contractId }
        if candidates.count > 1 {
            throw provenance(contractId, .indexerTargetDuplicate, "the indexer lists the wallet \(candidates.count) times")
        }
        guard let candidate = candidates.first else {
            if behind {
                throw SmartAccountWalletException.indexerBehind(
                    contractId: contractId, indexedThroughLedger: answer.indexedThroughLedger, latestLedger: latestLedger)
            }
            if answer.hasReducerErrors {
                throw provenance(contractId, .indexerReducerErrors,
                                 "the indexer reports reducer errors and does not list the wallet")
            }
            throw provenance(contractId, .indexerTargetMissing, "the indexer does not list the wallet for this passkey")
        }
        guard candidate.incomplete == false,
              let hash = OZBirthVerification.hash(candidate.creationTransactionHash),
              let wasmHash = OZBirthVerification.hash(candidate.birthWasmHash),
              OZBirthVerification.hash(candidate.currentWasmHash) != nil,
              candidate.derivedAddress != nil, candidate.collision != nil,
              let ledger = candidate.creationLedger, ledger >= 1, ledger <= answer.indexedThroughLedger else {
            throw provenance(contractId, .indexerTargetIncomplete, "the indexer lists the wallet without complete creation facts")
        }
        return CreationClaim(hash: hash, ledger: ledger, wasmHash: wasmHash)
    }

    /// Decides on a creation transaction: the claim must match it, and the creation must fit
    /// the birth profile.
    private func decide(
        _ transaction: OZHistoryTransaction, claim: CreationClaim, contractId: String, deployers: [String]
    ) throws -> OZVerifiedBirth {
        let network = Network.custom(passphrase: kit.config.networkPassphrase)
        let (hashes, operations) = try OZBirthVerification.hashesAndOperations(transaction.envelope, network: network)
        guard hashes.contains(claim.hash.lowercased()) else {
            throw provenance(contractId, .claimMismatch, "the transaction \(claim.hash) has another hash")
        }
        guard transaction.successful, transaction.ledger >= 1, claim.ledger.map({ $0 == transaction.ledger }) ?? true else {
            throw provenance(contractId, .claimMismatch,
                             "the transaction \(claim.hash) failed or was included in ledger \(transaction.ledger), not the claimed one")
        }
        let creations = operations.compactMap { OZBirthVerification.creation($0, network: network, contractId: contractId) }
        var wallets: [CreateContractV2ArgsXDR] = []
        for creation in creations {
            switch creation {
            case .v2(let args):
                wallets.append(args)
            case .v1:
                throw provenance(contractId, .birthProfileMismatch, "the wallet was created with a CreateContract (v1) operation")
            }
        }
        guard !wallets.isEmpty else {
            throw provenance(contractId, .notTopLevelCreation,
                             "the transaction \(claim.hash) creates the wallet only inside a contract call")
        }
        guard wallets.count == 1, let args = wallets.first else {
            throw provenance(contractId, .claimMismatch, "the transaction \(claim.hash) creates the wallet more than once")
        }
        return try profileCheck(args, claimedWasm: claim.wasmHash, contractId: contractId, deployers: deployers)
    }

    /// Checks deployer, WASM, constructor and salt of the single creation of the wallet.
    private func profileCheck(
        _ args: CreateContractV2ArgsXDR, claimedWasm: String?, contractId: String, deployers: [String]
    ) throws -> OZVerifiedBirth {
        guard case .wasm(let wasm) = args.executable else {
            throw provenance(contractId, .birthProfileMismatch, "the wallet was not created from a WASM hash")
        }
        let wasmHash = wasm.wrapped.base16EncodedString().lowercased()
        if let claimedWasm, claimedWasm != wasmHash {
            throw provenance(contractId, .claimMismatch, "the creation runs WASM \(wasmHash), not the claimed \(claimedWasm)")
        }
        guard kit.config.acceptedBirthWasmHashes.contains(wasmHash) else {
            throw provenance(contractId, .birthBuildNotAccepted,
                             "the wallet was created with WASM \(wasmHash); list it in acceptedBirthWasmHashes to accept such wallets")
        }
        guard case .fromAddress(let preimage) = args.contractIDPreimage,
              let deployer = preimage.address.accountId,
              deployers.contains(deployer),
              let signer = OZBirthProfile.birthSigner(constructorArgs: args.constructorArgs, config: kit.config),
              preimage.salt.wrapped == SmartAccountUtils.getContractSalt(credentialId: signer.credentialId) else {
            throw provenance(contractId, .birthProfileMismatch,
                             "the deployer, salt or constructor of the creation is not accepted; list an earlier deployer in acceptedDeployers and an earlier policy set in acceptedPolicySets")
        }
        return OZVerifiedBirth(wasmHash: wasmHash, signer: signer)
    }

    /// The hashes the envelope's transaction is found by, outer and inner, lowercase hex, and
    /// its top-level operations.
    static func hashesAndOperations(
        _ envelope: TransactionEnvelopeXDR, network: Network
    ) throws -> (Set<String>, [OperationXDR]) {
        // For a fee bump, txHash and txOperations read the inner transaction.
        var hashes: Set<String> = [try envelope.txHash(network: network).base16EncodedString()]
        if case .feeBump(let feeBump) = envelope {
            hashes.insert(try feeBump.tx.hash(network: network).base16EncodedString())
        }
        return (hashes, envelope.txOperations)
    }

    /// A top-level operation that creates the wallet.
    private enum TargetCreation {
        case v2(CreateContractV2ArgsXDR)
        case v1
    }

    /// The creation of `contractId` by `operation`, `nil` for every other operation.
    private static func creation(_ operation: OperationXDR, network: Network, contractId: String) -> TargetCreation? {
        guard case .invokeHostFunctionOp(let invoke) = operation.body else {
            return nil
        }
        switch invoke.hostFunction {
        case .createContractV2(let args):
            return creates(args.contractIDPreimage, contractId, network) ? .v2(args) : nil
        case .createContract(let args):
            return creates(args.contractIDPreimage, contractId, network) ? .v1 : nil
        default:
            return nil
        }
    }

    private static func creates(_ preimage: ContractIDPreimageXDR, _ contractId: String, _ network: Network) -> Bool {
        return (try? ContractIdUtils.contractId(preimage: preimage, network: network)) == contractId
    }

    /// Whether the transaction holds a top-level creation of `contractId`.
    private func createsTarget(_ transaction: OZHistoryTransaction, contractId: String) -> Bool {
        let network = Network.custom(passphrase: kit.config.networkPassphrase)
        guard let (_, operations) = try? OZBirthVerification.hashesAndOperations(transaction.envelope, network: network) else {
            return false
        }
        return operations.contains { OZBirthVerification.creation($0, network: network, contractId: contractId) != nil }
    }

    /// A 32-byte hash as lowercase hex without `0x`, or `nil`.
    private static func hash(_ value: String?) -> String? {
        guard let value else {
            return nil
        }
        let normalized = OZCredentialLookupResponse.normalizedHex(value)
        return isHex32ByteHash(normalized) ? normalized : nil
    }

    private func provenance(_ contractId: String, _ reason: SmartAccountWalletProvenanceReason, _ details: String) -> Error {
        return SmartAccountWalletException.provenanceUnverified(contractId: contractId, reason: reason, details: details)
    }
}
