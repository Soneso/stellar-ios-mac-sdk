//
//  OZContextRuleManager+Parsing.swift
//  stellarsdk
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//
//  Read-side decoding helpers for ``OZContextRuleManager``. Co-located with
//  the writer / argument-builder side in ``OZContextRuleManager.swift`` (same
//  directory) so a single edit to a contract-ABI field name (see
//  ``ContextRuleField``, ``ContextTypeDiscriminant``, ``SignerDiscriminant``)
//  covers both encode and decode paths and the file-pair ABI surface remains
//  the single source of truth.
//

import Foundation

// ============================================================================
// MARK: - OZContextRuleManager parsing extension
// ============================================================================

extension OZContextRuleManager {

    // MARK: - parseContextRule

    /// Parses a context rule from its on-chain `SCValXDR` representation.
    ///
    /// The on-chain shape is a Soroban named struct serialised as
    /// `SCVal::Map` with `Symbol`-keyed entries, decoded as the contract spec decodes it:
    /// every key is a known field name, and every field is required except `signer_ids`
    /// and `policy_ids`, which account builds before `1b5f4534` lack and which then read as
    /// empty. Fields are looked up by name (see ``ContextRuleField``).
    ///
    /// - Parameter scVal: The raw `SCValXDR` payload returned by the contract.
    /// - Returns: A parsed view of the rule.
    /// - Throws: ``SmartAccountValidationException/InvalidInput`` when the payload is not
    ///   a map, when a key is not a field name, when a required field is missing, when a
    ///   field has the wrong type, or when a nested discriminant is unknown.
    internal func parseContextRule(scVal: SCValXDR) throws -> OZParsedContextRule {
        guard case .map(let mapEntries) = scVal, let mapEntries = mapEntries else {
            throw SmartAccountValidationException.invalidInput(
                field: "contextRule",
                reason: "Expected Map ScVal for context rule, got: \(scVal.messageText)"
            )
        }

        var fields: [String: SCValXDR] = [:]
        fields.reserveCapacity(mapEntries.count)
        for entry in mapEntries {
            guard case .symbol(let key) = entry.key, ContextRuleField.all.contains(key), fields[key] == nil else {
                throw SmartAccountValidationException.invalidInput(
                    field: "contextRule",
                    reason: "Unexpected context rule key: \(entry.key.messageText)"
                )
            }
            fields[key] = entry.val
        }

        // id (U32)
        guard let idScVal = fields[ContextRuleField.id] else {
            throw SmartAccountValidationException.invalidInput(
                field: "contextRule",
                reason: "Missing required field: \(ContextRuleField.id)"
            )
        }
        guard case .u32(let id) = idScVal else {
            throw SmartAccountValidationException.invalidInput(
                field: ContextRuleField.id,
                reason: "Expected U32 for \(ContextRuleField.id), got: \(idScVal.messageText)"
            )
        }

        // name (String)
        guard let nameScVal = fields[ContextRuleField.name] else {
            throw SmartAccountValidationException.invalidInput(
                field: "contextRule",
                reason: "Missing required field: \(ContextRuleField.name)"
            )
        }
        guard let name = nameScVal.string else {
            throw SmartAccountValidationException.invalidInput(
                field: ContextRuleField.name,
                reason: "Expected String for \(ContextRuleField.name), got: \(nameScVal.messageText)"
            )
        }

        // context_type (Vec discriminant)
        guard let contextTypeScVal = fields[ContextRuleField.contextType] else {
            throw SmartAccountValidationException.invalidInput(
                field: "contextRule",
                reason: "Missing required field: \(ContextRuleField.contextType)"
            )
        }
        let contextType = try parseContextRuleType(scVal: contextTypeScVal)

        // signers (Vec of signer Vec discriminants)
        let signersScVal = try requiredField(ContextRuleField.signers, in: fields)
        guard case .vec(let signerVec) = signersScVal, let signerVec = signerVec else {
            throw SmartAccountValidationException.invalidInput(
                field: ContextRuleField.signers,
                reason: "Expected Vec for \(ContextRuleField.signers), got: \(signersScVal.messageText)"
            )
        }
        let signers: [any OZSmartAccountSigner] = try signerVec.map { try parseSigner(scVal: $0) }

        // signer_ids (Vec of U32) — optional, defaults to [].
        let signerIds: [UInt32]
        if let signerIdsScVal = fields[ContextRuleField.signerIds] {
            guard case .vec(let idsVec) = signerIdsScVal, let idsVec = idsVec else {
                throw SmartAccountValidationException.invalidInput(
                    field: ContextRuleField.signerIds,
                    reason: "Expected Vec for \(ContextRuleField.signerIds), got: \(signerIdsScVal.messageText)"
                )
            }
            var parsedIds: [UInt32] = []
            parsedIds.reserveCapacity(idsVec.count)
            for entry in idsVec {
                guard case .u32(let value) = entry else {
                    throw SmartAccountValidationException.invalidInput(
                        field: ContextRuleField.signerIds,
                        reason: "Expected U32 entries in \(ContextRuleField.signerIds), got: \(entry.messageText)"
                    )
                }
                parsedIds.append(value)
            }
            signerIds = parsedIds
        } else {
            signerIds = []
        }

        // policies (Vec of Address), each decoded to its strkey (C-address)
        let policiesScVal = try requiredField(ContextRuleField.policies, in: fields)
        guard case .vec(let policiesVec) = policiesScVal, let policiesVec = policiesVec else {
            throw SmartAccountValidationException.invalidInput(
                field: ContextRuleField.policies,
                reason: "Expected Vec for \(ContextRuleField.policies), got: \(policiesScVal.messageText)"
            )
        }
        let policies = try policiesVec.map { try parseAccountOrContractAddress(scVal: $0) }

        // policy_ids (Vec of U32) — optional, defaults to [].
        let policyIds: [UInt32]
        if let policyIdsScVal = fields[ContextRuleField.policyIds] {
            guard case .vec(let idsVec) = policyIdsScVal, let idsVec = idsVec else {
                throw SmartAccountValidationException.invalidInput(
                    field: ContextRuleField.policyIds,
                    reason: "Expected Vec for \(ContextRuleField.policyIds), got: \(policyIdsScVal.messageText)"
                )
            }
            var parsedIds: [UInt32] = []
            parsedIds.reserveCapacity(idsVec.count)
            for entry in idsVec {
                guard case .u32(let value) = entry else {
                    throw SmartAccountValidationException.invalidInput(
                        field: ContextRuleField.policyIds,
                        reason: "Expected U32 entries in \(ContextRuleField.policyIds), got: \(entry.messageText)"
                    )
                }
                parsedIds.append(value)
            }
            policyIds = parsedIds
        } else {
            policyIds = []
        }

        // valid_until (Option<U32>: Void = nil, U32 = the last ledger at which the rule applies)
        let validUntil: UInt32?
        let validUntilScVal = try requiredField(ContextRuleField.validUntil, in: fields)
        switch validUntilScVal {
        case .void:
            validUntil = nil
        case .u32(let value):
            validUntil = value
        default:
            throw SmartAccountValidationException.invalidInput(
                field: ContextRuleField.validUntil,
                reason: "Expected U32 or Void for \(ContextRuleField.validUntil), got: \(validUntilScVal.messageText)"
            )
        }

        return OZParsedContextRule(
            id: id,
            contextType: contextType,
            name: name,
            signers: signers,
            signerIds: signerIds,
            policies: policies,
            policyIds: policyIds,
            validUntil: validUntil
        )
    }

    // MARK: - Private parsing helpers

    /// The value of the required field `name`.
    private func requiredField(_ name: String, in fields: [String: SCValXDR]) throws -> SCValXDR {
        guard let value = fields[name] else {
            throw SmartAccountValidationException.invalidInput(
                field: "contextRule",
                reason: "Missing required field: \(name)"
            )
        }
        return value
    }

    /// Parses the `context_type` field from its `Vec` discriminant
    /// representation.
    ///
    /// Format produced by the contract:
    /// - Default: `Vec([Symbol("Default")])`
    /// - CallContract: `Vec([Symbol("CallContract"), Address])`
    /// - CreateContract: `Vec([Symbol("CreateContract"), Bytes])`
    /// - CreateContractExternalRef: `Vec([Symbol("CreateContractExternalRef"), Address, String])`
    ///
    /// The owner of an external-reference rule is kept as the strkey of the stored address,
    /// of any address kind.
    fileprivate func parseContextRuleType(scVal: SCValXDR) throws -> OZContextRuleType {
        guard case .vec(let vec) = scVal, let vec = vec else {
            throw SmartAccountValidationException.invalidInput(
                field: ContextRuleField.contextType,
                reason: "Expected Vec for \(ContextRuleField.contextType), got: \(scVal.messageText)"
            )
        }
        guard let firstElement = vec.first else {
            throw SmartAccountValidationException.invalidInput(
                field: ContextRuleField.contextType,
                reason: "\(ContextRuleField.contextType) Vec is empty"
            )
        }
        guard case .symbol(let discriminant) = firstElement else {
            throw SmartAccountValidationException.invalidInput(
                field: ContextRuleField.contextType,
                reason: "Expected Symbol discriminant in \(ContextRuleField.contextType) Vec, got: \(firstElement.messageText)"
            )
        }

        switch discriminant {
        case ContextTypeDiscriminant.defaultRule:
            return .defaultRule

        case ContextTypeDiscriminant.callContract:
            if vec.count < 2 {
                throw SmartAccountValidationException.invalidInput(
                    field: ContextRuleField.contextType,
                    reason: "\(ContextTypeDiscriminant.callContract) context_type missing address element"
                )
            }
            let address: String
            do {
                address = try parseAccountOrContractAddress(scVal: vec[1])
            } catch {
                throw SmartAccountValidationException.invalidInput(
                    field: ContextRuleField.contextType,
                    reason: "Expected Address for \(ContextTypeDiscriminant.callContract) context_type, got: \(vec[1].messageText)",
                    cause: error
                )
            }
            return .callContract(contractAddress: address)

        case ContextTypeDiscriminant.createContract:
            if vec.count < 2 {
                throw SmartAccountValidationException.invalidInput(
                    field: ContextRuleField.contextType,
                    reason: "\(ContextTypeDiscriminant.createContract) context_type missing wasm hash element"
                )
            }
            guard case .bytes(let wasmHash) = vec[1] else {
                throw SmartAccountValidationException.invalidInput(
                    field: ContextRuleField.contextType,
                    reason: "Expected Bytes for \(ContextTypeDiscriminant.createContract) context_type, got: \(vec[1].messageText)"
                )
            }
            return .createContract(wasmHash: wasmHash)

        case ContextTypeDiscriminant.createContractExternalRef:
            if vec.count < 3 {
                throw SmartAccountValidationException.invalidInput(
                    field: ContextRuleField.contextType,
                    reason: "\(ContextTypeDiscriminant.createContractExternalRef) context_type needs an owner and a tag element, got \(vec.count - 1) element(s)"
                )
            }
            guard case .address(let owner) = vec[1] else {
                throw SmartAccountValidationException.invalidInput(
                    field: ContextRuleField.contextType,
                    reason: "Expected Address for \(ContextTypeDiscriminant.createContractExternalRef) owner, got: \(vec[1].messageText)"
                )
            }
            guard let tag = vec[2].string else {
                throw SmartAccountValidationException.invalidInput(
                    field: ContextRuleField.contextType,
                    reason: "Expected String for \(ContextTypeDiscriminant.createContractExternalRef) tag, got: \(vec[2].messageText)"
                )
            }
            return .createContractExternalRef(owner: try owner.toStrKey(), tag: tag)

        default:
            throw SmartAccountValidationException.invalidInput(
                field: ContextRuleField.contextType,
                reason: "Unknown \(ContextRuleField.contextType) discriminant: \(discriminant)"
            )
        }
    }

    /// Parses a signer from its `Vec` discriminant representation.
    ///
    /// Format produced by the contract:
    /// - Delegated: `Vec([Symbol("Delegated"), Address])`
    /// - External: `Vec([Symbol("External"), Address, Bytes])` — the verifier
    ///   address must be a contract address (`C…`); G-addresses are rejected
    ///   because the on-chain `External` signer dispatches to a verifier
    ///   contract and an account address cannot satisfy that role.
    fileprivate func parseSigner(scVal: SCValXDR) throws -> any OZSmartAccountSigner {
        guard case .vec(let vec) = scVal, let vec = vec else {
            throw SmartAccountValidationException.invalidInput(
                field: "signer",
                reason: "Expected Vec for signer, got: \(scVal.messageText)"
            )
        }
        guard let firstElement = vec.first else {
            throw SmartAccountValidationException.invalidInput(
                field: "signer",
                reason: "Signer Vec is empty"
            )
        }
        guard case .symbol(let discriminant) = firstElement else {
            throw SmartAccountValidationException.invalidInput(
                field: "signer",
                reason: "Expected Symbol discriminant in signer Vec, got: \(firstElement.messageText)"
            )
        }

        switch discriminant {
        case SignerDiscriminant.delegated:
            if vec.count < 2 {
                throw SmartAccountValidationException.invalidInput(
                    field: "signer",
                    reason: "\(SignerDiscriminant.delegated) signer missing address element"
                )
            }
            let address: String
            do {
                address = try parseAccountOrContractAddress(scVal: vec[1])
            } catch {
                throw SmartAccountValidationException.invalidInput(
                    field: "signer",
                    reason: "Expected Address for \(SignerDiscriminant.delegated) signer, got: \(vec[1].messageText)",
                    cause: error
                )
            }
            return try OZDelegatedSigner(address: address)

        case SignerDiscriminant.external:
            if vec.count < 3 {
                throw SmartAccountValidationException.invalidInput(
                    field: "signer",
                    reason: "\(SignerDiscriminant.external) signer missing address or keyData element"
                )
            }
            // why: the OZ contract dispatches an `External` signer through its
            // verifier contract. An account (`G…`) address cannot host a
            // verifier method, so reject anything that is not a strict
            // contract (`C…`) address here rather than constructing a signer
            // that would silently fail at submission time.
            let verifierAddress: String
            do {
                verifierAddress = try parseContractAddress(scVal: vec[1])
            } catch {
                throw SmartAccountValidationException.invalidInput(
                    field: "signer",
                    reason: "Expected contract address for \(SignerDiscriminant.external) signer verifier, got: \(vec[1].messageText)",
                    cause: error
                )
            }
            guard case .bytes(let keyData) = vec[2] else {
                throw SmartAccountValidationException.invalidInput(
                    field: "signer",
                    reason: "Expected Bytes for \(SignerDiscriminant.external) signer keyData, got: \(vec[2].messageText)"
                )
            }
            return try OZExternalSigner(verifierAddress: verifierAddress, keyData: keyData)

        default:
            throw SmartAccountValidationException.invalidInput(
                field: "signer",
                reason: "Unknown signer discriminant: \(discriminant)"
            )
        }
    }

    /// Decodes an `SCValXDR.address` value as a strict contract (`C…`)
    /// strkey. G-addresses produce ``SmartAccountValidationException/InvalidInput``.
    ///
    /// Used at parse sites where the contract ABI requires a contract
    /// address (for example, the verifier address in an `External` signer).
    /// Surfaces a clear validation error rather than masking a malformed
    /// on-chain record by tolerating an account address.
    fileprivate func parseContractAddress(scVal: SCValXDR) throws -> String {
        guard case .address(let scAddress) = scVal else {
            throw SmartAccountValidationException.invalidInput(
                field: "address",
                reason: "Expected Address ScVal, got: \(scVal.messageText)"
            )
        }
        switch scAddress {
        case .contract(let wrapped):
            do {
                return try wrapped.wrapped.encodeContractId()
            } catch {
                throw SmartAccountValidationException.invalidInput(
                    field: "address",
                    reason: "Failed to encode contract address: \(error.localizedDescription)",
                    cause: error
                )
            }
        default:
            let observed = scAddress.accountId ?? "\(scAddress)"
            throw SmartAccountValidationException.invalidInput(
                field: "address",
                reason: "Expected contract address (C...), got non-contract address: \(observed)"
            )
        }
    }

    /// Decodes a generic `SCValXDR.address` into either its `G…` account
    /// strkey or `C…` contract strkey representation. Used by delegated
    /// signer parsing, where both kinds are valid, and at parse sites that
    /// tolerate account addresses for forward compatibility.
    fileprivate func parseAccountOrContractAddress(scVal: SCValXDR) throws -> String {
        guard case .address(let scAddress) = scVal else {
            throw SmartAccountValidationException.invalidInput(
                field: "address",
                reason: "Expected Address ScVal, got: \(scVal.messageText)"
            )
        }
        return try addressString(from: scAddress)
    }
}
