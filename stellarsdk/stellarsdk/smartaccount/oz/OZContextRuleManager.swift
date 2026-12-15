//
//  OZContextRuleManager.swift
//  stellarsdk
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import Foundation

// MARK: - Contract-ABI field-name constants

/// Stable wire-format key strings used by `parseContextRule(...)` and the argument builder.
internal enum ContextRuleField {
    static let id = "id"
    static let name = "name"
    static let contextType = "context_type"
    static let signers = "signers"
    static let signerIds = "signer_ids"
    static let policies = "policies"
    static let policyIds = "policy_ids"
    static let validUntil = "valid_until"

    /// Every field name of the struct.
    static let all: Set<String> = [id, name, contextType, signers, signerIds, policies, policyIds, validUntil]
}

/// Contract-ABI discriminant strings for ``OZContextRuleType`` arms.
internal enum ContextTypeDiscriminant {
    static let defaultRule = "Default"
    static let callContract = "CallContract"
    static let createContract = "CreateContract"
    static let createContractExternalRef = "CreateContractExternalRef"
}

/// Contract-ABI discriminant strings for the on-chain `Signer` enum arms.
internal enum SignerDiscriminant {
    static let delegated = "Delegated"
    static let external = "External"
}

/// Contract method names invoked by ``OZContextRuleManager``.
internal enum ContextRuleMethod {
    static let addContextRule = "add_context_rule"
    static let getContextRule = "get_context_rule"
    static let getContextRulesCount = "get_context_rules_count"
    static let updateContextRuleName = "update_context_rule_name"
    static let updateContextRuleValidUntil = "update_context_rule_valid_until"
    static let removeContextRule = "remove_context_rule"
}


/// Manages context rules for an OpenZeppelin Smart Account.
///
/// Context rules define authorization requirements per operation category. Each
/// rule specifies a context type (default, `callContract`, `createContract`, or
/// `createContractExternalRef`), a name, signers, optional policies, and an optional last
/// ledger at which the rule applies. The
/// smart-account contract evaluates inbound transactions against the rule set to
/// determine which signers must sign and which policy contracts must approve.
///
/// Contract limits enforced at validation time: ``OZConstants/maxSigners`` signers
/// and ``OZConstants/maxPolicies`` policies per rule.
///
/// All state-changing methods accept an optional `selectedSigners` list. An
/// empty list routes through the single-signer path; a non-empty list routes
/// through the kit's multi-signer manager.
///
/// Example:
/// ```swift
/// let result = try await kit.contextRuleManager.addContextRule(
///     contextType: .callContract(contractAddress: tokenContractAddress),
///     name: "TokenTransfers",
///     signers: [signer1, signer2, signer3],
///     policies: [policyAddress: installParamsScVal]
/// )
/// ```
///
/// Public async throwing calls end with `CancellationError` when the caller's task is cancelled.
/// A transaction already submitted stays submitted; the `transactionSubmitted` event
/// carries its hash even if the call subsequently ends with cancellation.
public final class OZContextRuleManager: OZContextRuleManagerProtocol, OZManagerHelpers, @unchecked Sendable {

    // MARK: - Stored properties

    let kit: OZSmartAccountKitProtocol

    // MARK: - Initialization

    /// Internal initializer; instances are constructed by `OZSmartAccountKit`.
    internal init(kit: OZSmartAccountKitProtocol) {
        self.kit = kit
    }

    // MARK: - Public API

    /// Adds a new context rule to the connected smart account.
    ///
    /// Validates the inputs, builds the matching `add_context_rule` invocation,
    /// and routes the resulting host function through either the single-signer
    /// or the multi-signer submission path.
    ///
    /// Contract limits enforced before submission:
    /// - Maximum ``OZConstants/maxNameSize`` UTF-8 bytes per rule name.
    /// - Maximum ``OZConstants/maxSigners`` signers per rule.
    /// - Maximum ``OZConstants/maxExternalKeySize`` bytes of key data per
    ///   external signer.
    /// - Maximum ``OZConstants/maxPolicies`` policies per rule.
    ///
    /// - Parameters:
    ///   - contextType: Operation-matching type for the rule.
    ///   - name: Human-readable rule name (must be non-empty and at most
    ///     ``OZConstants/maxNameSize`` UTF-8 bytes).
    ///   - validUntil: The last ledger at which the rule applies; `nil`
    ///     means the rule never expires.
    ///   - signers: Signers authorized by this rule. Either `signers` or
    ///     `policies` must be non-empty. A Delegated signer must be a Stellar
    ///     account (`G…`) other than the shared default deployer; a contract
    ///     address, the wallet included, is refused, because a contract
    ///     delegate can let anyone authorize the account (GHSA-jpg9-m7w4-c7wc).
    ///   - policies: Map of policy contract addresses (`C…` strkey) to their
    ///     installation parameters encoded as `SCValXDR`. Keys are sorted into
    ///     the host's `SCMap` key order before submission.
    ///   - selectedSigners: Optional multi-signer participants list. Empty
    ///     routes through single-signer submission; non-empty routes through
    ///     the multi-signer collaborator.
    ///   - forceMethod: Optional submission-method override.
    ///   - resolveContextRuleIds: Optional context-rule resolver override.
    /// - Returns: An ``OZTransactionResult`` describing the on-chain outcome.
    /// - Throws:
    ///   - ``SmartAccountWalletException/NotConnected`` when no wallet is connected.
    ///   - ``SmartAccountValidationException/InvalidInput`` when validation fails,
    ///     including a Delegated signer that is the shared default deployer or the
    ///     wallet itself.
    ///   - ``SmartAccountValidationException/InvalidAddress`` when a policy address is
    ///     malformed, a Delegated signer is not a `G…` address, or the contract address or
    ///     external-reference owner of `contextType` is not a valid address.
    ///   - ``SmartAccountTransactionException`` for simulation, signing, or submission
    ///     failures.
    ///   - ``SmartAccountTransactionException/SubmissionFailed`` before any prompt when the shared
    ///     default deployer or a deployer without a secret key would source the transaction, on the RPC or as a signed envelope.
    public func addContextRule(
        contextType: OZContextRuleType,
        name: String,
        validUntil: UInt32? = nil,
        signers: [any OZSmartAccountSigner],
        policies: [String: SCValXDR] = [:],
        selectedSigners: [OZSelectedSigner] = [],
        forceMethod: OZSubmissionMethod? = nil,
        resolveContextRuleIds: OZResolveContextRuleIds? = nil
    ) async throws -> OZTransactionResult {
        return try await endingCancelledCallAsCancellation {
            try await performAddContextRule(contextType: contextType, name: name, validUntil: validUntil, signers: signers, policies: policies, selectedSigners: selectedSigners, forceMethod: forceMethod, resolveContextRuleIds: resolveContextRuleIds)
        }
    }

    private func performAddContextRule(
        contextType: OZContextRuleType,
        name: String,
        validUntil: UInt32?,
        signers: [any OZSmartAccountSigner],
        policies: [String: SCValXDR],
        selectedSigners: [OZSelectedSigner],
        forceMethod: OZSubmissionMethod?,
        resolveContextRuleIds: OZResolveContextRuleIds?
    ) async throws -> OZTransactionResult {
        let connected = try kit.requireConnected()

        // Validate inputs.
        try requireValidContextRuleName(name)

        if signers.isEmpty && policies.isEmpty {
            throw SmartAccountValidationException.invalidInput(
                field: "signers",
                reason: "Context rule must have at least one signer or one policy"
            )
        }

        if signers.count > OZConstants.maxSigners {
            throw SmartAccountValidationException.invalidInput(
                field: "signers",
                reason: "Context rule cannot have more than \(OZConstants.maxSigners) signers, got: \(signers.count)"
            )
        }

        try await requireValidSigners(signers, walletContractId: connected.contractId)

        try requireValidPolicies(policies)

        // Build function arguments.
        //
        // arg 0: context_type — Vec discriminant encoding.
        let contextTypeScVal = try contextType.toScVal()

        // arg 1: name — Soroban String type (not Symbol).
        let nameScVal = SCValXDR.string(name)

        // arg 2: valid_until — Option<u32> represented as Void for None and U32 for Some.
        let validUntilScVal: SCValXDR
        if let validUntil = validUntil {
            validUntilScVal = .u32(validUntil)
        } else {
            validUntilScVal = .void
        }

        // arg 3: signers — Vec<Signer> where each Signer is the Vec discriminant shape.
        let signersScValList: [SCValXDR] = try signers.map { try $0.toScVal() }
        let signersScVal = SCValXDR.vec(signersScValList)

        // arg 4: policies — Map<Address, ScVal> sorted into the host's ScMap
        // key order; delegated to ``OZPolicyManager/policiesToScVal(_:)``.
        let policiesScVal = try OZPolicyManager.policiesToScVal(policies)

        // Build invocation.
        let invokeArgs = InvokeContractArgsXDR(
            contractAddress: try SCAddressXDR(contractId: connected.contractId),
            functionName: ContextRuleMethod.addContextRule,
            args: [
                contextTypeScVal,
                nameScVal,
                validUntilScVal,
                signersScVal,
                policiesScVal
            ]
        )
        let hostFunction = HostFunctionXDR.invokeContract(invokeArgs)

        return try await routeSubmission(
            hostFunction: hostFunction,
            selectedSigners: selectedSigners,
            forceMethod: forceMethod,
            resolveContextRuleIds: resolveContextRuleIds,
            mutationIntent: .admin
        )
    }

    /// Returns the raw `SCValXDR` payload for the rule with the given `id`.
    /// For a typed view, parse with ``parseContextRule(scVal:)`` or use ``listContextRules()``.
    ///
    /// - Parameter id: The context-rule identifier to look up.
    /// - Returns: The raw `SCValXDR` returned by the contract.
    /// - Throws: ``SmartAccountWalletException/NotConnected``, ``SmartAccountTransactionException/SimulationFailed``.
    public func getContextRule(id: UInt32) async throws -> SCValXDR {
        return try await endingCancelledCallAsCancellation {
            try await performGetContextRule(id: id)
        }
    }

    private func performGetContextRule(id: UInt32) async throws -> SCValXDR {
        let connected = try kit.requireConnected()

        let invokeArgs = InvokeContractArgsXDR(
            contractAddress: try SCAddressXDR(contractId: connected.contractId),
            functionName: ContextRuleMethod.getContextRule,
            args: [.u32(id)]
        )
        let hostFunction = HostFunctionXDR.invokeContract(invokeArgs)

        return try await kit.transactionOperations.simulateAndExtractResult(
            hostFunction: hostFunction
        )
    }

    /// Retrieves the number of context rules currently configured on the
    /// connected smart account.
    ///
    /// This is a read-only operation that issues a simulated invocation
    /// against the connected contract.
    ///
    /// - Returns: The stored rule count, expired rules included, parsed as `UInt32`.
    /// - Throws:
    ///   - ``SmartAccountWalletException/NotConnected`` when no wallet is connected.
    ///   - ``SmartAccountTransactionException`` when the simulation fails.
    ///   - ``SmartAccountValidationException/InvalidInput`` when the on-chain result is
    ///     not a `U32`.
    public func getContextRulesCount() async throws -> UInt32 {
        return try await endingCancelledCallAsCancellation {
            try await performGetContextRulesCount()
        }
    }

    private func performGetContextRulesCount() async throws -> UInt32 {
        let connected = try kit.requireConnected()
        return try await kit.transactionOperations.readContextRuleCount(contractId: connected.contractId).count
    }

    /// Retrieves the stored context rules of the connected contract as raw
    /// `SCValXDR` map payloads, with an optional per-call scan upper bound
    /// override.
    ///
    /// When `maxScanId` is non-`nil` the supplied value is used as the scan
    /// upper bound in place of the kit-level default
    /// (``OZSmartAccountConfig/maxContextRuleScanId``). Pass `nil` to use the
    /// kit default.
    ///
    /// The contract assigns monotonically increasing identifiers; when a rule
    /// is removed its slot becomes empty but the identifier is never reused,
    /// creating gaps. This method iterates identifiers from zero upward,
    /// skipping gaps, which the contract reports as error #3000, until either the stored
    /// rule count has been collected or the effective scan upper bound is reached.
    ///
    /// - Parameter maxScanId: Per-call scan upper bound override. When `nil`,
    ///   the kit configuration's ``OZSmartAccountConfig/maxContextRuleScanId``
    ///   is used.
    /// - Returns: One raw `SCValXDR` per collected context rule in ascending id
    ///   order.
    /// - Throws:
    ///   - ``SmartAccountWalletException/NotConnected`` when no wallet is connected.
    ///   - ``SmartAccountTransactionException`` for every simulation failure other than a gap.
    ///   - ``SmartAccountValidationException`` when ``getContextRulesCount()`` returns a
    ///     non-`U32` value.
    public func getAllContextRules(maxScanId: UInt32? = nil) async throws -> [SCValXDR] {
        return try await endingCancelledCallAsCancellation {
            let connected = try kit.requireConnected()
            return try await kit.transactionOperations.readContextRules(
                contractId: connected.contractId, maxScanId: maxScanId ?? kit.config.maxContextRuleScanId
            ).rules
        }
    }

    /// Returns the parsed view of the stored context rules on the connected
    /// smart account contract, with an optional per-call scan upper bound
    /// override.
    ///
    /// When `maxScanId` is non-`nil` the supplied value is used as the scan
    /// upper bound in place of the kit-level default
    /// (``OZSmartAccountConfig/maxContextRuleScanId``). Pass `nil` to use the
    /// kit default.
    ///
    /// Fetches the raw payloads through ``getAllContextRules(maxScanId:)`` and
    /// parses each via ``parseContextRule(scVal:)``.
    ///
    /// - Parameter maxScanId: Per-call scan upper bound override. When `nil`,
    ///   the kit configuration's ``OZSmartAccountConfig/maxContextRuleScanId``
    ///   is used.
    /// - Returns: Parsed context rules in ascending rule-id order.
    /// - Throws:
    ///   - ``SmartAccountWalletException/NotConnected`` when no wallet is connected.
    ///   - ``SmartAccountTransactionException`` for simulation failures.
    ///   - ``SmartAccountValidationException`` when a payload cannot be parsed or the
    ///     count is malformed.
    public func listContextRules(maxScanId: UInt32? = nil) async throws -> [OZParsedContextRule] {
        let raw = try await getAllContextRules(maxScanId: maxScanId)
        var result: [OZParsedContextRule] = []
        result.reserveCapacity(raw.count)
        for scVal in raw {
            result.append(try parseContextRule(scVal: scVal))
        }
        return result
    }

    // MARK: - Resolution helpers

    /// Resolves context rule identifiers using a pre-fetched rule list.
    ///
    /// Resolution per invocation context:
    /// 1. Filter rules by context-type match
    ///    (``contextRuleTypeMatches(ruleType:requiredType:)``).
    /// 2. If exactly one rule matches, use it, whatever its signers (fast path).
    /// 3. **Tier 1**, exact signer match: same signer count plus bidirectional
    ///    containment between `signers` and the rule's signer list.
    /// 4. **Tier 2**, rule signers subset of selected with no policies: every
    ///    rule signer must appear in `signers`, and the rule must have no
    ///    installed policies.
    /// 5. In tiers 1 and 2, when the matches hold a rule whose context type is not
    ///    ``OZContextRuleType/defaultRule``, the Default rules are dropped from
    ///    that tier's matches. A rule for the exact context is preferred over a
    ///    Default rule that matches equally, so the policies of the specific
    ///    rule are checked.
    /// 6. Tier 1 decides when exactly one match remains, tier 2 when tier 1 does
    ///    not decide and exactly one match remains. The preference holds per
    ///    tier: when the specific rules of tier 1 tie, tier 2 can still choose a
    ///    Default rule. Two or more remaining tier 2 matches throw.
    /// 7. **Tier 3**, when tier 2 has no match and `signers` is not empty: the
    ///    candidates that have at least one policy and whose signers include
    ///    every selected signer. Exactly one such rule decides, whatever its
    ///    context type; several, a specific and a Default rule included, throw.
    ///    The chosen rule's policies decide on chain whether the selected
    ///    signers suffice.
    ///
    /// With `latestLedger`, a rule whose `validUntil` lies before that ledger is
    /// dropped before the choice. A rule whose `validUntil` equals the latest
    /// ledger is still valid, as the contract judges it. Without `latestLedger`
    /// no rule is dropped.
    ///
    /// Failure semantics:
    /// - No candidates after the context-type filter → ``SmartAccountValidationException``
    ///   advising the caller to add a Default rule. It names the rules the expiry
    ///   filter dropped for the context.
    /// - Several candidates and no tier decides → ``SmartAccountValidationException``
    ///   that lists the candidate rule ids and asks the caller to pass the rule ids
    ///   through `resolveContextRuleIds`.
    ///
    /// - Parameters:
    ///   - entry: The authorization entry being signed.
    ///   - signers: The signer values participating in the current ceremony.
    ///   - contextRules: Pre-fetched rule list.
    ///   - latestLedger: The latest ledger of the signing operation, or `nil` to keep expired rules.
    /// - Returns: One identifier per invocation context.
    /// - Throws: ``SmartAccountValidationException`` for unresolvable or ambiguous cases.
    internal func resolveContextRuleIdsForEntry(
        entry: SorobanAuthorizationEntryXDR,
        signers: [any OZSmartAccountSigner],
        contextRules: [OZParsedContextRule],
        latestLedger: UInt32?
    ) async throws -> [UInt32] {
        let contexts = try buildInvocationContextTypes(entry: entry)
        var activeRules: [OZParsedContextRule] = []
        var expiredRules: [OZParsedContextRule] = []
        for rule in contextRules {
            if let latestLedger, let validUntil = rule.validUntil, validUntil < latestLedger {
                expiredRules.append(rule)
            } else {
                activeRules.append(rule)
            }
        }
        var result: [UInt32] = []
        result.reserveCapacity(contexts.count)

        for contextType in contexts {
            let candidates = activeRules.filter { rule in
                contextRuleTypeMatches(ruleType: rule.contextType, requiredType: contextType)
            }

            // why: a single candidate is unambiguous regardless of signer
            // overlap — the caller already chose to sign with this rule by
            // installing it as the sole matcher for this context type.
            if candidates.count == 1 {
                result.append(candidates[0].id)
                continue
            }

            // Tier 1: bidirectional exact match between selected signers and rule signers.
            let exactSignerMatches = preferSpecificRules(candidates.filter { rule in
                if rule.signers.count != signers.count { return false }
                let allSelectedInRule = everySelectedInRule(rule, signers: signers)
                let allRuleInSelected = rule.signers.allSatisfy { ruleSigner in
                    signers.contains { OZSmartAccountBuilders.signersEqual(ruleSigner, $0) }
                }
                return allSelectedInRule && allRuleInSelected
            })
            if exactSignerMatches.count == 1 {
                result.append(exactSignerMatches[0].id)
                continue
            }

            // Tier 2: rule signers are a subset of selected and the rule has no policies.
            let signerSubsetMatches = preferSpecificRules(candidates.filter { rule in
                if !rule.policies.isEmpty { return false }
                return rule.signers.allSatisfy { ruleSigner in
                    signers.contains { OZSmartAccountBuilders.signersEqual(ruleSigner, $0) }
                }
            })
            if signerSubsetMatches.count == 1 {
                result.append(signerSubsetMatches[0].id)
                continue
            }

            // Tier 3: the rule has policies and its signers include every selected signer. A tie in
            // tier 2 skips it, and so does an empty selection, which every rule would include.
            if signerSubsetMatches.isEmpty && !signers.isEmpty {
                let selectedSubsetPolicyMatches = candidates.filter { rule in
                    !rule.policies.isEmpty && everySelectedInRule(rule, signers: signers)
                }
                if selectedSubsetPolicyMatches.count == 1 {
                    result.append(selectedSubsetPolicyMatches[0].id)
                    continue
                }
            }

            if candidates.isEmpty {
                var reason = "No context rule matches \(contextType). Add a rule for this context type or a Default rule."
                let expiredIds = expiredRules
                    .filter { contextRuleTypeMatches(ruleType: $0.contextType, requiredType: contextType) }
                    .map { String($0.id) }
                    .joined(separator: ", ")
                // why: the public listing still returns expired rules, so the error says why they did not count.
                if let latestLedger, !expiredIds.isEmpty {
                    reason += " Automatic resolution left out the rules that expired before ledger \(latestLedger): \(expiredIds)."
                }
                throw SmartAccountValidationException.invalidInput(field: "contextRuleIds", reason: reason)
            }

            let ids = candidates.map { String($0.id) }.joined(separator: ", ")
            throw SmartAccountValidationException.invalidInput(
                field: "contextRuleIds",
                reason: "Unable to resolve a unique context rule for \(contextType). "
                    + "Pass the rule IDs through resolveContextRuleIds. "
                    + "Matched \(candidates.count) rules: \(ids)."
            )
        }

        return result
    }

    // MARK: - Private helpers

    /// Extracts the context list from an auth entry's invocation tree.
    ///
    /// Walks the root invocation followed by every sub-invocation (depth-first)
    /// and emits one ``InvocationContext`` per invocation node:
    /// - `contractFn` produces ``OZContextRuleType/callContract(contractAddress:)``
    ///   with the invocation's contract address.
    /// - `createContractHostFn` / `createContractV2HostFn` produce the context of
    ///   their executable (``createContractContext(executable:)``).
    private func buildInvocationContextTypes(
        entry: SorobanAuthorizationEntryXDR
    ) throws -> [InvocationContext] {
        var result: [InvocationContext] = []
        try collectInvocationContextTypes(
            function: entry.rootInvocation.function,
            into: &result
        )
        try collectSubInvocationContextTypes(
            subInvocations: entry.rootInvocation.subInvocations,
            into: &result
        )
        return result
    }

    private func collectInvocationContextTypes(
        function: SorobanAuthorizedFunctionXDR,
        into result: inout [InvocationContext]
    ) throws {
        switch function {
        case .contractFn(let invokeArgs):
            let address: String
            do {
                address = try addressString(from: invokeArgs.contractAddress)
            } catch {
                throw SmartAccountValidationException.invalidInput(
                    field: "contractAddress",
                    reason: "Failed to parse contract address from ContractFn invocation: \(error.localizedDescription)",
                    cause: error
                )
            }
            result.append(.rule(.callContract(contractAddress: address)))

        case .createContractHostFn(let args):
            result.append(try createContractContext(executable: args.executable))

        case .createContractV2HostFn(let args):
            result.append(try createContractContext(executable: args.executable))
        }
    }

    private func collectSubInvocationContextTypes(
        subInvocations: [SorobanAuthorizedInvocationXDR],
        into result: inout [InvocationContext]
    ) throws {
        for subInvocation in subInvocations {
            try collectInvocationContextTypes(
                function: subInvocation.function,
                into: &result
            )
            try collectSubInvocationContextTypes(
                subInvocations: subInvocation.subInvocations,
                into: &result
            )
        }
    }

    /// Maps the executable of a create-contract invocation to the context the
    /// deployment matches: ``OZContextRuleType/createContract(wasmHash:)`` for a
    /// WASM hash, ``OZContextRuleType/createContractExternalRef(owner:tag:)`` for
    /// an executable reference. The reference's owner is kept as the strkey of
    /// its address and its tag as the text its bytes spell in UTF-8, every byte
    /// kept. A tag that is not valid UTF-8 gives
    /// ``InvocationContext/externalRefWithInvalidTag(owner:tag:)``, which only a
    /// Default rule matches. Stellar Asset Contract executables (the `.token`
    /// arm) carry no WASM hash and throw.
    private func createContractContext(
        executable: ContractExecutableXDR
    ) throws -> InvocationContext {
        switch executable {
        case .wasm(let hash):
            return .rule(.createContract(wasmHash: Data(hash.wrapped)))
        case .token:
            throw SmartAccountValidationException.invalidInput(
                field: "executable",
                reason: "CreateContract invocation references a Stellar Asset Contract, not a WASM contract"
            )
        case .externalRef(let reference):
            let owner = try reference.executableOwner.toStrKey()
            guard let tag = reference.tagString else {
                return .externalRefWithInvalidTag(owner: owner, tag: reference.tag)
            }
            return .rule(.createContractExternalRef(owner: owner, tag: tag))
        }
    }

    /// The context one invocation needs a rule for.
    private enum InvocationContext: CustomStringConvertible {

        /// A context that the rules of this type match.
        case rule(OZContextRuleType)

        /// A deployment from an executable reference whose tag bytes are not valid UTF-8.
        /// The contract compares tag bytes and a rule's tag is a string, so no
        /// external-reference rule matches it.
        case externalRefWithInvalidTag(owner: String, tag: Data)

        /// The printed form of the context type, with the bytes of an invalid tag in hex.
        var description: String {
            switch self {
            case .rule(let type):
                return type.description
            case .externalRefWithInvalidTag(let owner, let tag):
                return "CreateContractExternalRef:\(owner):invalid UTF-8 tag \(tag.base16EncodedString())"
            }
        }
    }

    internal func addressString(from scAddress: SCAddressXDR) throws -> String {
        guard let address = OZAddressStrKey.fromXdr(scAddress) else {
            throw SmartAccountValidationException.invalidInput(
                field: "address",
                reason: "Unsupported SCAddressXDR variant: \(scAddress)"
            )
        }
        return address
    }

    /// Drops the Default rules from `matches`, the matches of tier 1 or tier 2,
    /// when they hold a rule for the exact context.
    ///
    /// Within such a tier a rule for the exact context is preferred over a Default
    /// rule that matches equally, so the policies of the specific rule are
    /// checked. A later tier can still choose a Default rule. Tier 3 has no such
    /// preference.
    private func preferSpecificRules(_ matches: [OZParsedContextRule]) -> [OZParsedContextRule] {
        let specific = matches.filter { $0.contextType != .defaultRule }
        return specific.isEmpty ? matches : specific
    }

    /// Whether every signer in `signers` is one of the signers of `rule`; tiers 1 and 3 check it.
    private func everySelectedInRule(
        _ rule: OZParsedContextRule,
        signers: [any OZSmartAccountSigner]
    ) -> Bool {
        signers.allSatisfy { selected in
            rule.signers.contains { OZSmartAccountBuilders.signersEqual($0, selected) }
        }
    }

    /// Returns `true` when the rule's context type matches the required
    /// context.
    ///
    /// ``OZContextRuleType/defaultRule`` matches any required context (the
    /// fallback semantics intended by the contract); every other arm requires
    /// an equal context type.
    private func contextRuleTypeMatches(
        ruleType: OZContextRuleType,
        requiredType: InvocationContext
    ) -> Bool {
        if case .defaultRule = ruleType { return true }
        guard case .rule(let type) = requiredType else { return false }
        return ruleType == type
    }

    /// Updates the human-readable name of an existing context rule.
    ///
    /// The on-chain `name` field is metadata only — it has no effect on rule
    /// matching or enforcement.
    ///
    /// - Parameters:
    ///   - id: The context-rule identifier to update.
    ///   - name: The new name (must be non-empty and at most
    ///     ``OZConstants/maxNameSize`` UTF-8 bytes).
    ///   - selectedSigners: Optional multi-signer participants list.
    ///   - forceMethod: Optional submission-method override.
    ///   - resolveContextRuleIds: Optional context-rule resolver override.
    /// - Returns: An ``OZTransactionResult`` describing the on-chain outcome.
    /// - Throws: ``SmartAccountWalletException/NotConnected``,
    ///   ``SmartAccountValidationException/InvalidInput``, ``SmartAccountTransactionException``.
    ///   ``SmartAccountTransactionException/SubmissionFailed`` before any prompt when the shared
    ///   default deployer or a deployer without a secret key would source the transaction, on the RPC or as a signed envelope.
    public func updateName(
        id: UInt32,
        name: String,
        selectedSigners: [OZSelectedSigner] = [],
        forceMethod: OZSubmissionMethod? = nil,
        resolveContextRuleIds: OZResolveContextRuleIds? = nil
    ) async throws -> OZTransactionResult {
        try Task.checkCancellation()
        let connected = try kit.requireConnected()

        try requireValidContextRuleName(name)

        let invokeArgs = InvokeContractArgsXDR(
            contractAddress: try SCAddressXDR(contractId: connected.contractId),
            functionName: ContextRuleMethod.updateContextRuleName,
            args: [
                .u32(id),
                .string(name)
            ]
        )
        let hostFunction = HostFunctionXDR.invokeContract(invokeArgs)

        return try await routeSubmission(
            hostFunction: hostFunction,
            selectedSigners: selectedSigners,
            forceMethod: forceMethod,
            resolveContextRuleIds: resolveContextRuleIds,
            mutationIntent: .admin
        )
    }

    /// Updates the last ledger at which an existing context rule applies.
    ///
    /// Pass `nil` to clear the expiration (the rule becomes non-expiring).
    /// On chain the field is `Option<u32>`, encoded as `Void` for `None` and
    /// `U32` for `Some`.
    ///
    /// - Parameters:
    ///   - id: The context-rule identifier to update.
    ///   - validUntil: The last ledger at which the rule applies, or `nil` to clear.
    ///   - selectedSigners: Optional multi-signer participants list.
    ///   - forceMethod: Optional submission-method override.
    ///   - resolveContextRuleIds: Optional context-rule resolver override.
    /// - Returns: An ``OZTransactionResult`` describing the on-chain outcome.
    /// - Throws: ``SmartAccountWalletException/NotConnected``, ``SmartAccountTransactionException``.
    ///   ``SmartAccountTransactionException/SubmissionFailed`` before any prompt when the shared
    ///   default deployer or a deployer without a secret key would source the transaction, on the RPC or as a signed envelope.
    public func updateValidUntil(
        id: UInt32,
        validUntil: UInt32?,
        selectedSigners: [OZSelectedSigner] = [],
        forceMethod: OZSubmissionMethod? = nil,
        resolveContextRuleIds: OZResolveContextRuleIds? = nil
    ) async throws -> OZTransactionResult {
        try Task.checkCancellation()
        let connected = try kit.requireConnected()

        let validUntilScVal: SCValXDR
        if let validUntil = validUntil {
            validUntilScVal = .u32(validUntil)
        } else {
            validUntilScVal = .void
        }

        let invokeArgs = InvokeContractArgsXDR(
            contractAddress: try SCAddressXDR(contractId: connected.contractId),
            functionName: ContextRuleMethod.updateContextRuleValidUntil,
            args: [
                .u32(id),
                validUntilScVal
            ]
        )
        let hostFunction = HostFunctionXDR.invokeContract(invokeArgs)

        return try await routeSubmission(
            hostFunction: hostFunction,
            selectedSigners: selectedSigners,
            forceMethod: forceMethod,
            resolveContextRuleIds: resolveContextRuleIds,
            mutationIntent: .admin
        )
    }

    /// Removes a context rule from the connected smart account.
    ///
    /// Removed rules leave a numeric gap in the identifier sequence that
    /// ``getAllContextRules()`` skips during enumeration.
    ///
    /// - Parameters:
    ///   - id: The context-rule identifier to remove.
    ///   - selectedSigners: Optional multi-signer participants list.
    ///   - forceMethod: Optional submission-method override.
    ///   - resolveContextRuleIds: Optional context-rule resolver override.
    /// - Returns: An ``OZTransactionResult`` describing the on-chain outcome.
    /// - Throws: ``SmartAccountWalletException/NotConnected``, ``SmartAccountTransactionException``.
    ///   ``SmartAccountTransactionException/SubmissionFailed`` before any prompt when the shared
    ///   default deployer or a deployer without a secret key would source the transaction, on the RPC or as a signed envelope.
    public func removeContextRule(
        id: UInt32,
        selectedSigners: [OZSelectedSigner] = [],
        forceMethod: OZSubmissionMethod? = nil,
        resolveContextRuleIds: OZResolveContextRuleIds? = nil
    ) async throws -> OZTransactionResult {
        try Task.checkCancellation()
        let connected = try kit.requireConnected()

        let invokeArgs = InvokeContractArgsXDR(
            contractAddress: try SCAddressXDR(contractId: connected.contractId),
            functionName: ContextRuleMethod.removeContextRule,
            args: [.u32(id)]
        )
        let hostFunction = HostFunctionXDR.invokeContract(invokeArgs)

        return try await routeSubmission(
            hostFunction: hostFunction,
            selectedSigners: selectedSigners,
            forceMethod: forceMethod,
            resolveContextRuleIds: resolveContextRuleIds,
            mutationIntent: .admin
        )
    }

}
