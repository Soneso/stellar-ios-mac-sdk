//
//  OZMultiSignerManager.swift
//  stellarsdk
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import Foundation
import Security


/// Manager for multi-signature smart-account operations.
///
/// Collects signatures from a caller-supplied list of signers (passkeys,
/// external wallet addresses, and Ed25519 external signers) and submits the
/// assembled transaction through the kit's transaction operations.
///
/// Signatures are collected sequentially in `selectedSigners` order. Each
/// passkey signer triggers one OS WebAuthn prompt; each wallet signer triggers
/// one external-wallet signing request. The connected passkey is NOT added
/// implicitly — include it explicitly when it should sign.
///
/// Each delegated wallet signer produces its own signed auth entry (root
/// invocation `__check_auth` with the arguments of the wallet's
/// ``OZAuthDigestScheme``: `Bytes(authDigest)` for stellar-accounts 0.7, the
/// `AuthDigestPreimage` for stellar-accounts 0.8.0; `ADDRESS_V2` credentials by
/// default, see ``OZSmartAccountConfig/useUpgradedAuthForWalletSigners``) plus an
/// empty-bytes placeholder in the smart account's signature map. Direct wallet
/// entries are signed via the external wallet adapter and written into the
/// classical `Vec([Map({public_key, signature})])` shape; the smart account
/// signature map is not modified for those entries.
///
/// Example:
/// ```swift
/// let result = try await kit.multiSignerManager.multiSignerTransfer(
///     tokenContract: xlmSac,
///     recipient: recipientAddress,
///     amount: "10",
///     selectedSigners: [.passkey(credentialId: id, credentialIdBytes: idBytes, keyData: key)]
/// )
/// ```
///
/// Public async throwing calls end with `CancellationError` when the caller's task is cancelled.
/// A transaction already submitted stays submitted; the `transactionSubmitted` event
/// carries its hash even if the call subsequently ends with cancellation.
// non-final to allow internal test subclassing in the unit-test target.
public class OZMultiSignerManager: OZManagerHelpers, @unchecked Sendable {

    // MARK: - Stored properties

    private let addressLogPrefixCount = 8

    let kit: OZSmartAccountKitProtocol

    // MARK: - Initialization

    /// Internal initializer; instances are constructed by `OZSmartAccountKit`.
    internal init(kit: OZSmartAccountKitProtocol) {
        self.kit = kit
    }

    // MARK: - Multi-Signer Transfer

    /// Executes a token transfer signed by an explicit list of signers.
    ///
    /// The caller supplies every signer that must sign via `selectedSigners`.
    /// There is no implicit connected passkey — include
    /// ``OZSelectedSigner/passkey(credentialId:credentialIdBytes:keyData:transports:)`` when
    /// the connected passkey should sign. Signatures are collected in list
    /// order; passkey entries trigger one OS WebAuthn prompt each, wallet
    /// entries trigger one external-wallet request each.
    ///
    /// Refuses an authorization entry of the smart account that calls a wallet mutation
    /// function on it; use `adminContractCall` or `multiSignerAdminContractCall` for such a
    /// call.
    ///
    /// Validation order:
    /// Steps 1-4 run inline here; steps 5-6 are enforced downstream by
    /// ``multiSignerContractCall(target:targetFn:targetArgs:selectedSigners:forceMethod:resolveContextRuleIds:)``
    /// (via `validateContractCallArgs`), not in this method.
    /// 1. ``OZSmartAccountKitProtocol/requireConnected()`` — throws
    ///    ``SmartAccountWalletException/NotConnected`` when no wallet is connected.
    /// 2. `requireStellarAddress(_:fieldName:)` over `recipient`.
    /// 3. Self-transfer guard (recipient must differ from the connected
    ///    contract id).
    /// 4. Amount parsing via ``OZTransactionOperations/amountToBaseUnits(_:decimals:)``.
    /// 5. `selectedSigners.isEmpty` — throws ``SmartAccountValidationException/InvalidInput``.
    /// 6. `tokenContract` validation.
    ///
    /// - Parameters:
    ///   - tokenContract: SEP-41 token contract address (`C…` strkey).
    ///   - recipient: Recipient address (`G…` account or `C…` contract). Must
    ///     differ from the connected smart-account contract id.
    ///   - amount: Decimal amount string (for example `"10"` or
    ///     `"100.5"`). Converted to base units using `decimals` when supplied,
    ///     otherwise the token's on-chain `decimals()` is fetched automatically
    ///     via ``OZTransactionOperations/fetchTokenDecimals(tokenContract:)``.
    ///   - decimals: The token's decimal scale used to convert `amount` to base
    ///     units. When `nil` (default) the value is fetched on-chain. Supply it
    ///     to avoid the extra RPC round trip when the scale is already known.
    ///   - selectedSigners: All signers that must sign, in collection order.
    ///     Must be non-empty.
    ///   - forceMethod: Optional submission-method override.
    ///   - resolveContextRuleIds: Optional callback to resolve context rule
    ///     identifiers per auth entry. When `nil` (default), the SDK resolves
    ///     rule identifiers automatically from the supplied signer set and the
    ///     active context rules.
    /// - Returns: An ``OZTransactionResult`` describing the on-chain outcome.
    /// - Throws: ``SmartAccountWalletException/NotConnected`` for unconnected kits;
    ///           ``SmartAccountValidationException`` for invalid inputs;
    ///           ``SmartAccountTransactionException`` for simulation, signing, or
    ///           submission failures;
    ///           ``WebAuthnException`` for biometric-authentication failures.
    ///           ``SmartAccountTransactionException/SubmissionFailed`` before any prompt when the shared
    ///           default deployer or a deployer without a secret key would source the transaction, on the RPC or as a signed envelope.
    public func multiSignerTransfer(
        tokenContract: String,
        recipient: String,
        amount: String,
        decimals: Int? = nil,
        selectedSigners: [OZSelectedSigner],
        forceMethod: OZSubmissionMethod? = nil,
        resolveContextRuleIds: OZResolveContextRuleIds? = nil
    ) async throws -> OZTransactionResult {
        try Task.checkCancellation()
        let connected = try kit.requireConnected()

        try requireStellarAddress(recipient, fieldName: "recipient")

        // why: self-transfer guard fires AFTER requireConnected and after
        // recipient address validation — order matters so the caller receives
        // the most specific error first (NotConnected, then InvalidAddress,
        // then InvalidInput).
        if recipient == connected.contractId {
            throw SmartAccountValidationException.invalidInput(
                field: "recipient",
                reason: "Cannot transfer to self"
            )
        }

        let resolvedDecimals: Int
        if let decimals = decimals {
            resolvedDecimals = decimals
        } else {
            try requireContractAddress(tokenContract, fieldName: "tokenContract")
            try OZTransactionOperations.requireAmountFormatAndSign(amount)
            try await requireNotSignOnlyDeployerSource(forceMethod: forceMethod, selectedSigners: selectedSigners)
            resolvedDecimals = try await kit.transactionOperations.fetchTokenDecimals(
                tokenContract: tokenContract
            )
        }
        let baseUnits = try OZTransactionOperations.amountToBaseUnits(amount, decimals: resolvedDecimals)

        let fromAddress = try SCAddressXDR(contractId: connected.contractId)
        let toAddress: SCAddressXDR
        if recipient.hasPrefix("C") {
            toAddress = try SCAddressXDR(contractId: recipient)
        } else {
            toAddress = try SCAddressXDR(accountId: recipient)
        }

        let targetArgs: [SCValXDR] = [
            .address(fromAddress),
            .address(toAddress),
            try OZTransactionOperations.baseUnitsToI128ScVal(baseUnits, amount: amount)
        ]

        return try await multiSignerContractCall(
            target: tokenContract,
            targetFn: "transfer",
            targetArgs: targetArgs,
            selectedSigners: selectedSigners,
            forceMethod: forceMethod,
            resolveContextRuleIds: resolveContextRuleIds
        )
    }

    // MARK: - Multi-Signer Direct Contract Call

    /// Calls an arbitrary function on an external contract with multi-signer
    /// authorization, bypassing the smart account's `execute` indirection.
    ///
    /// Builds a host function that invokes `target.targetFn(targetArgs)`
    /// directly. A `CallContract(target)` rule or a Default rule matches the
    /// authorization, allowing contract-specific multi-signer rules to apply.
    ///
    /// This is the multi-signer counterpart to
    /// ``OZTransactionOperations/contractCall(target:targetFn:targetArgs:forceMethod:resolveContextRuleIds:)``.
    ///
    /// Refuses an authorization entry of the smart account that calls a wallet mutation
    /// function on it; use `adminContractCall` or `multiSignerAdminContractCall` for such a
    /// call.
    ///
    /// - Parameters:
    ///   - target: Target contract address (`C…` strkey).
    ///   - targetFn: Function name to invoke. Must not be blank.
    ///   - targetArgs: Pre-encoded `SCValXDR` arguments forwarded to the
    ///     function. Defaults to an empty list.
    ///   - selectedSigners: All signers that must sign, in collection order.
    ///     Must be non-empty.
    ///   - forceMethod: Optional submission-method override.
    ///   - resolveContextRuleIds: Optional context-rule resolver override.
    /// - Returns: An ``OZTransactionResult`` describing the on-chain outcome.
    /// - Throws: ``SmartAccountWalletException``, ``SmartAccountValidationException``,
    ///           ``SmartAccountTransactionException``, ``WebAuthnException``,
    ///           ``SmartAccountConfigurationException``.
    ///           ``SmartAccountTransactionException/SubmissionFailed`` before any prompt when the shared
    ///           default deployer or a deployer without a secret key would source the transaction, on the RPC or as a signed envelope.
    public func multiSignerContractCall(
        target: String,
        targetFn: String,
        targetArgs: [SCValXDR] = [],
        selectedSigners: [OZSelectedSigner],
        forceMethod: OZSubmissionMethod? = nil,
        resolveContextRuleIds: OZResolveContextRuleIds? = nil
    ) async throws -> OZTransactionResult {
        try Task.checkCancellation()
        return try await multiSignerContractCallWithIntent(
            target: target,
            targetFn: targetFn,
            targetArgs: targetArgs,
            selectedSigners: selectedSigners,
            forceMethod: forceMethod,
            resolveContextRuleIds: resolveContextRuleIds,
            mutationIntent: .generic
        )
    }

    /// Calls `targetFn` on `target` on the admin signing path.
    ///
    /// The authorization entry of the smart account may carry one call that changes the
    /// wallet (`execute`, `upgrade`, `add_policy`, `remove_policy`, `add_signer`,
    /// `remove_signer`, `add_context_rule`, `remove_context_rule`, `batch_add_signer`,
    /// `update_context_rule_name`, `update_context_rule_valid_until`), as its root and equal
    /// to this call in target, function and arguments. The generic call methods refuse such a
    /// call on the smart account. An `upgrade` call needs a target hash from
    /// ``OZSmartAccountConfig/acceptedWasmHashes`` and the smart account as operator. A call
    /// that changes nothing on the wallet is signed as the generic methods sign it.
    ///
    /// - Parameters:
    ///   - target: Target contract address (`C…` strkey).
    ///   - targetFn: Function name to invoke. Must not be blank.
    ///   - targetArgs: Pre-encoded `SCValXDR` arguments forwarded to the
    ///     function. Defaults to an empty list.
    ///   - selectedSigners: All signers that must sign, in collection order.
    ///     Must be non-empty.
    ///   - forceMethod: Optional submission-method override.
    ///   - resolveContextRuleIds: Optional context-rule resolver override.
    /// - Returns: An ``OZTransactionResult`` describing the on-chain outcome.
    /// - Throws: ``SmartAccountWalletException``, ``SmartAccountValidationException``,
    ///           ``SmartAccountTransactionException``, ``WebAuthnException``,
    ///           ``SmartAccountConfigurationException``.
    ///           ``SmartAccountValidationException/InvalidInput`` (code 7003) when the smart
    ///           account's entry carries a nested or repeated wallet call, a root wallet call
    ///           that differs from this call, or an `upgrade` call with a refused hash or
    ///           operator.
    ///           ``SmartAccountTransactionException/SubmissionFailed`` before any prompt when the shared
    ///           default deployer or a deployer without a secret key would source the transaction, on the RPC or as a signed envelope.
    public func multiSignerAdminContractCall(
        target: String,
        targetFn: String,
        targetArgs: [SCValXDR] = [],
        selectedSigners: [OZSelectedSigner],
        forceMethod: OZSubmissionMethod? = nil,
        resolveContextRuleIds: OZResolveContextRuleIds? = nil
    ) async throws -> OZTransactionResult {
        try Task.checkCancellation()
        return try await multiSignerContractCallWithIntent(
            target: target,
            targetFn: targetFn,
            targetArgs: targetArgs,
            selectedSigners: selectedSigners,
            forceMethod: forceMethod,
            resolveContextRuleIds: resolveContextRuleIds,
            mutationIntent: .admin
        )
    }

    private func multiSignerContractCallWithIntent(
        target: String,
        targetFn: String,
        targetArgs: [SCValXDR],
        selectedSigners: [OZSelectedSigner],
        forceMethod: OZSubmissionMethod?,
        resolveContextRuleIds: OZResolveContextRuleIds?,
        mutationIntent: OZMutationIntent
    ) async throws -> OZTransactionResult {
        _ = try kit.requireConnected()
        try validateContractCallArgs(
            target: target,
            targetFn: targetFn,
            selectedSigners: selectedSigners
        )

        let invokeArgs = InvokeContractArgsXDR(
            contractAddress: try SCAddressXDR(contractId: target),
            functionName: targetFn,
            args: targetArgs
        )
        let hostFunction = HostFunctionXDR.invokeContract(invokeArgs)

        return try await submitWithMultipleSignersWithIntent(
            hostFunction: hostFunction,
            selectedSigners: selectedSigners,
            forceMethod: forceMethod,
            resolveContextRuleIds: resolveContextRuleIds,
            mutationIntent: mutationIntent
        )
    }

    // MARK: - Multi-Signer Execute (Smart-Account Mediated Call)

    /// Executes an arbitrary contract function through the smart account's
    /// `execute` entry point with multi-signer authorization.
    ///
    /// Routes the call through the smart account contract's
    /// `execute(target, target_fn, target_args)` entry point and collects
    /// signatures from every entry in `selectedSigners` before submission.
    ///
    /// Use this method when a contract call must be authorized by more than
    /// one signer — for example, a governance vote, a multi-sig swap, or any
    /// operation gated by a multi-signer context rule.
    ///
    /// - Parameters:
    ///   - target: Target contract address (`C…` strkey).
    ///   - targetFn: Function name to invoke. Must not be blank.
    ///   - targetArgs: Pre-encoded `SCValXDR` arguments. Defaults to an empty
    ///     list.
    ///   - selectedSigners: All signers that must sign, in collection order.
    ///     Must be non-empty.
    ///   - forceMethod: Optional submission-method override.
    ///   - resolveContextRuleIds: Optional context-rule resolver override.
    /// - Returns: An ``OZTransactionResult`` describing the on-chain outcome.
    /// - Throws: ``SmartAccountWalletException``, ``SmartAccountValidationException``,
    ///           ``SmartAccountTransactionException``, ``WebAuthnException``,
    ///           ``SmartAccountConfigurationException``.
    ///           ``SmartAccountTransactionException/SubmissionFailed`` before any prompt when the shared
    ///           default deployer or a deployer without a secret key would source the transaction, on the RPC or as a signed envelope.
    public func multiSignerExecuteAndSubmit(
        target: String,
        targetFn: String,
        targetArgs: [SCValXDR] = [],
        selectedSigners: [OZSelectedSigner],
        forceMethod: OZSubmissionMethod? = nil,
        resolveContextRuleIds: OZResolveContextRuleIds? = nil
    ) async throws -> OZTransactionResult {
        try Task.checkCancellation()
        let connected = try kit.requireConnected()
        try validateContractCallArgs(
            target: target,
            targetFn: targetFn,
            selectedSigners: selectedSigners
        )

        let targetSCAddress = try SCAddressXDR(contractId: target)
        let functionArgs: [SCValXDR] = [
            .address(targetSCAddress),
            .symbol(targetFn),
            .vec(targetArgs)
        ]

        let invokeArgs = InvokeContractArgsXDR(
            contractAddress: try SCAddressXDR(contractId: connected.contractId),
            functionName: "execute",
            args: functionArgs
        )
        let hostFunction = HostFunctionXDR.invokeContract(invokeArgs)

        return try await submitWithMultipleSignersWithIntent(
            hostFunction: hostFunction,
            selectedSigners: selectedSigners,
            forceMethod: forceMethod,
            resolveContextRuleIds: resolveContextRuleIds,
            mutationIntent: .admin
        )
    }

    // MARK: - Shared Multi-Signer Submission Pipeline

    /// Submits a host function through the multi-signer signing pipeline.
    ///
    /// Validates the wallet-signer set, simulates the supplied host function
    /// to discover the authorization entries, signs every matching entry with
    /// every supplied signer, re-simulates the resulting transaction so the
    /// resource fees reflect the real signature payload size, and submits the
    /// final envelope through ``OZTransactionOperations/submitMultiSignerTransaction(hostFunction:signedAuthEntries:signedTransaction:simulation:forceMethod:)``.
    ///
    /// This is the generic multi-signer entry point for a host function the
    /// caller builds. It shares the internal signing pipeline with
    /// ``multiSignerTransfer(tokenContract:recipient:amount:decimals:selectedSigners:forceMethod:resolveContextRuleIds:)``
    /// and ``multiSignerContractCall(target:targetFn:targetArgs:selectedSigners:forceMethod:resolveContextRuleIds:)``,
    /// and with the admin entry points
    /// ``multiSignerAdminContractCall(target:targetFn:targetArgs:selectedSigners:forceMethod:resolveContextRuleIds:)``,
    /// ``multiSignerExecuteAndSubmit(target:targetFn:targetArgs:selectedSigners:forceMethod:resolveContextRuleIds:)``
    /// and the submitting methods of the signer, policy and context-rule
    /// managers with a non-empty `selectedSigners` list.
    ///
    /// Before the first signer is asked, foreign entries included, it checks
    /// that the credential address of every `ADDRESS` or `ADDRESS_V2` entry is
    /// an account or contract address, and reads the wallet's WASM hash once to
    /// select its ``OZAuthDigestScheme``
    /// (``OZSmartAccountConfig/authDigestSchemes``); the same response sets the
    /// signature expiration. Passkey and Ed25519 signers sign the scheme's
    /// digest and wallet signers authorize its `__check_auth` arguments.
    ///
    /// Refuses an authorization entry of the smart account that calls a wallet mutation
    /// function on it; use `adminContractCall` or `multiSignerAdminContractCall` for such a
    /// call. Wallet mutations need an admin entry point, where the signers that a root
    /// `add_signer`, `batch_add_signer` or `add_context_rule` call adds are validated after
    /// the mutation guard: a Delegated signer that `OZSignerManager.addDelegated` or
    /// `OZContextRuleManager.addContextRule` refuses, and a muxed contract address (`W…`) as
    /// a Delegated address or an External verifier, throw a
    /// ``SmartAccountValidationException`` before any signer is asked.
    ///
    /// Validation order (each step is exercised by a dedicated unit test):
    /// 1. ``OZSmartAccountKitProtocol/requireConnected()``.
    /// 2. Per-wallet-signer reachability check via
    ///    ``OZExternalSignerManager/canSignFor(address:)``.
    /// 3. Per-passkey-signer `keyData` precondition — every passkey entry must
    ///    carry pre-fetched `keyData` so context-rule resolution and signature
    ///    binding can run without an extra on-chain lookup.
    /// 4. Initial simulation surface error.
    /// 5. Re-simulation surface error after attaching collected signatures.
    ///
    /// - Parameters:
    ///   - hostFunction: Host function to authorize and submit.
    ///   - selectedSigners: All signers that must sign, in collection order.
    ///     Must be non-empty; an empty list is a routing bug at the call site.
    ///   - forceMethod: Optional submission-method override.
    ///   - resolveContextRuleIds: Optional context-rule resolver override.
    /// - Returns: An ``OZTransactionResult`` describing the on-chain outcome.
    /// - Throws: ``SmartAccountWalletException``, ``SmartAccountValidationException``,
    ///           ``SmartAccountTransactionException``, ``WebAuthnException``,
    ///           ``SmartAccountConfigurationException``.
    ///           ``SmartAccountTransactionException/SubmissionFailed`` before any prompt when the shared
    ///           default deployer or a deployer without a secret key would source the transaction, on the RPC or as a signed envelope.
    public func submitWithMultipleSigners(
        hostFunction: HostFunctionXDR,
        selectedSigners: [OZSelectedSigner],
        forceMethod: OZSubmissionMethod? = nil,
        resolveContextRuleIds: OZResolveContextRuleIds? = nil
    ) async throws -> OZTransactionResult {
        return try await submitWithMultipleSignersWithIntent(
            hostFunction: hostFunction,
            selectedSigners: selectedSigners,
            forceMethod: forceMethod,
            resolveContextRuleIds: resolveContextRuleIds,
            mutationIntent: .generic
        )
    }

    internal func submitWithMultipleSignersWithIntent(
        hostFunction: HostFunctionXDR,
        selectedSigners: [OZSelectedSigner],
        forceMethod: OZSubmissionMethod?,
        resolveContextRuleIds: OZResolveContextRuleIds?,
        mutationIntent: OZMutationIntent
    ) async throws -> OZTransactionResult {
        return try await endingCancelledCallAsCancellation {
            try await performSubmitWithMultipleSignersWithIntent(hostFunction: hostFunction, selectedSigners: selectedSigners, forceMethod: forceMethod, resolveContextRuleIds: resolveContextRuleIds, mutationIntent: mutationIntent)
        }
    }

    private func performSubmitWithMultipleSignersWithIntent(
        hostFunction: HostFunctionXDR,
        selectedSigners: [OZSelectedSigner],
        forceMethod: OZSubmissionMethod?,
        resolveContextRuleIds: OZResolveContextRuleIds?,
        mutationIntent: OZMutationIntent
    ) async throws -> OZTransactionResult {
        let connected = try kit.requireConnected()

        // Step 0: validate signer-set preconditions (per-wallet reachability,
        // passkey keyData, Ed25519 registration).
        let walletSigners = try await validateSignerSet(
            selectedSigners: selectedSigners
        )

        // Step 1: refuse a sign-only deployer on the envelope route, then run the
        // initial simulation from the placeholder source.
        let deployer = try await kit.getDeployer()
        try await requireNotSignOnlyDeployerSource(deployer: deployer, forceMethod: forceMethod)
        let simulationResult = try await runInitialSimulation(hostFunction: hostFunction)
        try await requireNotSignOnlyDeployerSource(
            deployer: deployer,
            forceMethod: forceMethod,
            sourceAccountAuth: hasSourceAccountAuth(simulationResult.authEntries)
        )

        // Step 2: validate the auth entries, select the digest scheme and set
        // the expiration once, before any signer is asked, wallet signers of
        // foreign entries included.
        let signingState = try await prepareSigningOperation(
            contractId: connected.contractId,
            authEntries: simulationResult.authEntries,
            walletMutationHostFunction: mutationIntent == .admin ? hostFunction : nil
        )
        let expirationLedger = signingState.expirationLedger

        // Step 3a: pre-fetch the stored context rules ONCE so the auth-entry
        // loop does not perform N additional RPC calls.
        let contextRules = try await kit.contextRuleManagerProtocol.listContextRules(maxScanId: nil)

        // Step 3b: build per-signer OZSmartAccountSigner instances. Hoisted
        // outside the auth-entry loop because the set is invariant across
        // entries.
        let smartAccountSigners = try buildSmartAccountSigners(
            selectedSigners: selectedSigners
        )

        // Step 4: sign every auth entry against the matching signers.
        var signedAuthEntries: [SorobanAuthorizationEntryXDR] = []
        signedAuthEntries.reserveCapacity(simulationResult.authEntries.count)

        for (entryIndex, entry) in simulationResult.authEntries.enumerated() {
            try Task.checkCancellation()

            // Source-account entries do not need client-side signing; pass through unchanged.
            if case .sourceAccount = entry.credentials {
                signedAuthEntries.append(entry)
                continue
            }

            // WITH_DELEGATES entries require caller-assembled delegate signatures and cannot
            // be auto-signed by this pipeline. The caller must sign each delegate node via
            // SorobanAuthorizationEntryXDR.sign(forAddress:) before submission.
            if case .addressWithDelegates = entry.credentials {
                throw SmartAccountTransactionException.signingFailed(
                    reason: "Authorization entry carries WITH_DELEGATES credentials. " +
                        "Delegated entries must be signed per delegate node via " +
                        "SorobanAuthorizationEntryXDR.sign(forAddress:) before submission."
                )
            }

            guard let addressCreds = entry.credentials.addressCredentials else {
                // Unknown credential arm; fail fast rather than silently skipping.
                throw SmartAccountTransactionException.signingFailed(
                    reason: "Authorization entry has unrecognised credentials and cannot be signed"
                )
            }

            let entryAddressString = OZAddressStrKey.fromXdr(addressCreds.address)
            if entryAddressString != connected.contractId {
                // The auth entry references some address other than the
                // connected smart-account contract. Either it matches one
                // of the wallet signers (sign via the wallet adapter
                // directly), or it is unsupported.
                if let entryAddressString = entryAddressString,
                   walletSigners.contains(entryAddressString) {
                    let signedWalletEntry = try await signWalletAddressAuthEntry(
                        entry: entry,
                        walletAddress: entryAddressString,
                        expirationLedger: expirationLedger
                    )
                    signedAuthEntries.append(signedWalletEntry)
                } else {
                    let displayAddress = entryAddressString ?? "<unparseable address>"
                    throw SmartAccountTransactionException.signingFailed(
                        reason: "Unsupported auth entry for \(displayAddress). " +
                            "Add an external signer for that address or remove it from the transaction."
                    )
                }
                continue
            }

            // Step 4a: clone the entry and stamp the signature expiration
            // ledger before resolving rules and signing.
            var workingEntry = try cloneAndStampExpirationLedger(
                entry: entry,
                expirationLedger: expirationLedger
            )

            // Step 4b: resolve the context rule identifiers either through
            // the caller-provided callback or through the kit's
            // context-rule manager using the hoisted rule list.
            let resolvedContextRuleIds: [UInt32]
            if let resolveContextRuleIds = resolveContextRuleIds {
                resolvedContextRuleIds = try await resolveContextRuleIds(workingEntry, entryIndex)
            } else {
                resolvedContextRuleIds = try await kit.contextRuleManagerProtocol.resolveContextRuleIdsForEntry(
                    entry: workingEntry,
                    signers: smartAccountSigners,
                    contextRules: contextRules,
                    latestLedger: signingState.latestLedger
                )
            }

            // Step 4c: compute the auth digest of the wallet's scheme ONCE per
            // entry. The passkey and Ed25519 signers sign it and the delegated
            // signers authorize its `__check_auth` arguments, so the on-chain
            // verifier binds the rule identifiers without ambiguity.
            // prepareSigningOperation reads the scheme whenever an entry
            // belongs to the wallet.
            let entryDigest = try await OZSmartAccountAuth.computeEntryAuthDigest(
                entry: workingEntry,
                expirationLedger: expirationLedger,
                networkPassphrase: kit.config.networkPassphrase,
                contextRuleIds: resolvedContextRuleIds,
                scheme: signingState.authDigestScheme!
            )
            let authDigest = entryDigest.authDigest

            // Sign with every passkey signer in declaration order.
            workingEntry = try await signEntryWithPasskeys(
                workingEntry: workingEntry,
                authDigest: authDigest,
                expirationLedger: expirationLedger,
                resolvedContextRuleIds: resolvedContextRuleIds,
                selectedSigners: selectedSigners
            )

            // Sign with every Ed25519 signer in declaration order.
            workingEntry = try await signEntryWithEd25519Signers(
                workingEntry: workingEntry,
                authDigest: authDigest,
                expirationLedger: expirationLedger,
                resolvedContextRuleIds: resolvedContextRuleIds,
                selectedSigners: selectedSigners
            )

            // Step 4e: append delegated-signer auth entries and the
            // matching signature-map placeholders.
            workingEntry = try await appendDelegatedAuthEntries(
                workingEntry: workingEntry,
                delegatedAuthArgs: entryDigest.delegatedAuthArgs,
                expirationLedger: expirationLedger,
                resolvedContextRuleIds: resolvedContextRuleIds,
                selectedSigners: selectedSigners,
                connectedContractId: connected.contractId,
                signedAuthEntries: &signedAuthEntries
            )

            signedAuthEntries.append(workingEntry)
        }

        // Step 4f: best-effort lastUsedAt update for every passkey credential
        // that participated. The credential manager's storage write is a
        // tracking concern; storage failures do not block an active caller's submission.
        for signer in selectedSigners {
            if case .passkey(let credentialId, _, _, _) = signer {
                try Task.checkCancellation()
                do {
                    try await kit.credentialManagerProtocol.updateLastUsed(credentialId: credentialId)
                } catch {
                    // best-effort; the credential update is non-critical
                }
            }
        }

        // Step 5 + 6: re-simulate with the signed auth entries and submit.
        return try await resimulateAndSubmit(
            hostFunction: hostFunction,
            signedAuthEntries: signedAuthEntries,
            deployer: deployer,
            forceMethod: forceMethod
        )
    }

    // MARK: - Pipeline step helpers

    /// Validates the selected-signer set:
    /// - Every wallet signer must be reachable through the kit's external-signer manager and
    ///   must not be a muxed account (M...) or muxed contract (W...) address.
    /// - Every passkey signer must carry pre-fetched `keyData` so the
    ///   rule-resolution loop avoids an extra on-chain lookup.
    /// - Every Ed25519 signer must have a valid verifier address, correct public-key length,
    ///   and a registered signing source.
    ///
    /// - Parameter selectedSigners: The signer set supplied by the caller.
    /// - Returns: The extracted wallet signer addresses.
    /// - Throws: ``SmartAccountValidationException`` when any of the preconditions fail.
    internal func validateSignerSet(
        selectedSigners: [OZSelectedSigner]
    ) async throws -> [String] {
        var walletSigners: [String] = []
        for signer in selectedSigners {
            if case .wallet(let accountId) = signer {
                walletSigners.append(accountId)
            }
        }

        try await validateWalletSigners(walletSigners)

        try validatePasskeyKeyData(selectedSigners)

        try await validateEd25519Signers(selectedSigners, signerManager: kit.externalSigners)

        return walletSigners
    }

    /// Verifies that the kit's external-signer manager can sign for every wallet signer address.
    ///
    /// - Parameter walletSigners: G-address strings extracted from the `selectedSigners` list.
    /// - Throws: ``SmartAccountValidationException`` when a signer address is a muxed account
    ///   (M...) or muxed contract (W...) address, which Soroban auth never takes, or has no
    ///   signing source available.
    private func validateWalletSigners(
        _ walletSigners: [String]
    ) async throws {
        guard !walletSigners.isEmpty else { return }
        for walletAddress in walletSigners {
            if let refusal = muxedAuthAddressRefusal(strKey: walletAddress) {
                throw SmartAccountValidationException.invalidInput(field: "selectedSigners", reason: refusal)
            }
            let canSign = await kit.externalSigners.canSignFor(address: walletAddress)
            if !canSign {
                throw SmartAccountValidationException.invalidInput(
                    field: "selectedSigners",
                    reason: "No signing source available for wallet address: \(SecretSeedRedaction.keyPositionText(walletAddress)). " +
                        "Register a keypair via kit.externalSigners.addFromSecret(secretKey:), " +
                        "or supply a wallet adapter via config.externalWallet at kit construction."
                )
            }
        }
    }

    /// Verifies that every passkey signer in `selectedSigners` carries non-nil `keyData`.
    ///
    /// - Parameter selectedSigners: The full signer list; non-passkey entries are skipped.
    /// - Throws: ``SmartAccountValidationException`` when any passkey entry has `keyData == nil`.
    private func validatePasskeyKeyData(_ selectedSigners: [OZSelectedSigner]) throws {
        for signer in selectedSigners {
            if case .passkey(_, _, let keyData, _) = signer {
                if keyData == nil {
                    throw SmartAccountValidationException.invalidInput(
                        field: "selectedSigners",
                        reason: "keyData is required for passkey signers for rule resolution"
                    )
                }
            }
        }
    }

    /// Verifies verifier address format, public-key length, and registration for every
    /// Ed25519 signer in `selectedSigners`.
    ///
    /// - Parameters:
    ///   - selectedSigners: The full signer list; non-Ed25519 entries are skipped.
    ///   - signerManager: The kit's external-signer manager.
    /// - Throws: ``SmartAccountValidationException`` when any Ed25519 precondition fails.
    private func validateEd25519Signers(
        _ selectedSigners: [OZSelectedSigner],
        signerManager: OZExternalSignerManager
    ) async throws {
        for signer in selectedSigners {
            guard case .ed25519(let verifierAddress, let publicKey) = signer else { continue }

            if !verifierAddress.isValidContractId() {
                throw SmartAccountValidationException.invalidInput(
                    field: "selectedSigners",
                    reason: "Ed25519 signer has an invalid verifier address (must be a C... contract strkey): \(SecretSeedRedaction.keyPositionText(verifierAddress))"
                )
            }

            if publicKey.count != SmartAccountConstants.ed25519PublicKeySize {
                throw SmartAccountValidationException.invalidInput(
                    field: "selectedSigners",
                    reason: "Ed25519 signer public key must be exactly \(SmartAccountConstants.ed25519PublicKeySize) bytes, " +
                        "got \(publicKey.count)"
                )
            }

            let canSign = await signerManager.canSignEd25519For(
                verifierAddress: verifierAddress,
                publicKey: publicKey
            )
            if !canSign {
                let prefix = String(verifierAddress.prefix(addressLogPrefixCount))
                throw SmartAccountValidationException.invalidInput(
                    field: "selectedSigners",
                    reason: "Ed25519 signer (verifier=\(prefix)...) has no registered signing source. " +
                        "Register a keypair via kit.externalSigners.addEd25519FromRawKey(...), " +
                        "or supply an Ed25519 adapter via config.externalEd25519Adapter at kit construction."
                )
            }
        }
    }

    /// Initial-simulation result carrying the auth entries the host function
    /// will need authorised.
    private struct InitialSimulationResult {
        let authEntries: [SorobanAuthorizationEntryXDR]
    }

    /// Simulates the host function from the placeholder source, as the
    /// single-signer pipeline does, and returns the auth entries it asks for.
    private func runInitialSimulation(
        hostFunction: HostFunctionXDR
    ) async throws -> InitialSimulationResult {
        let initialOperation = InvokeHostFunctionOperation(
            hostFunction: hostFunction,
            auth: []
        )
        let initialTransaction = try buildTransaction(
            sourceAccount: try placeholderSourceAccount(),
            operations: [initialOperation],
            timeoutSeconds: kit.config.timeoutInSeconds
        )

        let simulation = try await simulate(
            transaction: initialTransaction,
            failureMessagePrefix: "Simulation error: "
        )
        return InitialSimulationResult(authEntries: simulation.sorobanAuth ?? [])
    }

    /// Materialises one ``OZSmartAccountSigner`` instance per selected
    /// signer. Building these once outside the auth-entry loop avoids
    /// repeating the work N times for entries that all reference the same
    /// signer set.
    private func buildSmartAccountSigners(
        selectedSigners: [OZSelectedSigner]
    ) throws -> [any OZSmartAccountSigner] {
        var smartAccountSigners: [any OZSmartAccountSigner] = []
        smartAccountSigners.reserveCapacity(selectedSigners.count)
        for signer in selectedSigners {
            switch signer {
            case .passkey(_, _, let keyData, _):
                guard let keyData = keyData else {
                    // compiler-required unwrap; validateSignerSet rejects nil keyData upstream.
                    throw SmartAccountValidationException.invalidInput(
                        field: "selectedSigners",
                        reason: "keyData is required for passkey signers for rule resolution"
                    )
                }
                let externalSigner = try OZExternalSigner(
                    verifierAddress: kit.config.webauthnVerifierAddress,
                    keyData: keyData
                )
                smartAccountSigners.append(externalSigner)
            case .wallet(let accountId):
                let delegated = try OZDelegatedSigner(address: accountId)
                smartAccountSigners.append(delegated)
            case .ed25519(let verifierAddress, let publicKey):
                let externalSigner = try OZExternalSigner.ed25519(
                    verifierAddress: verifierAddress,
                    publicKey: publicKey
                )
                smartAccountSigners.append(externalSigner)
            }
        }
        return smartAccountSigners
    }

    /// Returns a clone of `entry` with `signatureExpirationLedger` rewritten
    /// to `expirationLedger` so the per-entry signing pass receives a fresh
    /// instance whose expiration matches the value bound into the digest.
    ///
    /// The credential arm is preserved: `ADDRESS_V2` and `ADDRESS_WITH_DELEGATES`
    /// entries are stamped via `withAddressCredentials`, never coerced to `ADDRESS`.
    private func cloneAndStampExpirationLedger(
        entry: SorobanAuthorizationEntryXDR,
        expirationLedger: UInt32
    ) throws -> SorobanAuthorizationEntryXDR {
        var workingEntry = try OZTransactionOperations.cloneAuthEntry(entry)
        if var creds = workingEntry.credentials.addressCredentials {
            creds.signatureExpirationLedger = expirationLedger
            workingEntry.credentials = try workingEntry.credentials.withAddressCredentials(creds)
        }
        return workingEntry
    }

    /// Collects one WebAuthn signature per passkey signer in declaration
    /// order and chains it onto the working entry's signature map. The
    /// chained map is naturally additive because
    /// ``OZSmartAccountAuth/signAuthEntry(entry:signer:signature:expirationLedger:contextRuleIds:)``
    /// merges new entries with the existing map.
    private func signEntryWithPasskeys(
        workingEntry: SorobanAuthorizationEntryXDR,
        authDigest: Data,
        expirationLedger: UInt32,
        resolvedContextRuleIds: [UInt32],
        selectedSigners: [OZSelectedSigner]
    ) async throws -> SorobanAuthorizationEntryXDR {
        var workingEntry = workingEntry
        for (signerIndex, signer) in selectedSigners.enumerated() {
            guard case .passkey(_, let credentialIdBytes, let keyData, let transports) = signer else {
                continue
            }
            try Task.checkCancellation()
            guard let webauthnProvider = kit.config.webauthnProvider else {
                throw SmartAccountValidationException.invalidInput(
                    field: "webauthnProvider",
                    reason: "WebAuthn provider is required for passkey signers but is not configured"
                )
            }
            guard let keyData = keyData else {
                // compiler-required unwrap; validateSignerSet rejects nil keyData upstream.
                throw SmartAccountValidationException.invalidInput(
                    field: "selectedSigners",
                    reason: "keyData is required for passkey signers for rule resolution"
                )
            }

            // why: when credentialIdBytes is available, attach an
            // WebAuthnAllowCredential carrying it and any transport hints so the
            // OS routing layer can pick the correct passkey when more
            // than one is registered for this RP. When credentialIdBytes
            // is nil we pass no allowCredentials list at all so the
            // authenticator falls back to its default credential
            // discovery flow.
            let allowCredentials: [WebAuthnAllowCredential]?
            if let credentialIdBytes = credentialIdBytes {
                allowCredentials = [
                    WebAuthnAllowCredential(
                        id: credentialIdBytes,
                        transports: transports
                    )
                ]
            } else {
                allowCredentials = nil
            }

            let authResult: WebAuthnAuthenticationResult
            do {
                authResult = try await webauthnProvider.authenticate(
                    challenge: authDigest,
                    allowCredentials: allowCredentials
                )
            } catch let error as WebAuthnException {
                throw error
            } catch {
                throw WebAuthnException.authenticationFailed(
                    reason: "WebAuthn authentication failed for passkey signer " +
                        "\(signerIndex + 1)/\(selectedSigners.count): " +
                        (SmartAccountException.messageOf(error) ?? "unknown"),
                    cause: error
                )
            }

            let compactSig = try SmartAccountUtils.normalizeSignature(authResult.signature)
            let webAuthnSig = try OZWebAuthnSignature(
                authenticatorData: authResult.authenticatorData,
                clientData: authResult.clientDataJSON,
                signature: compactSig
            )

            let passkeySigner = try OZExternalSigner(
                verifierAddress: kit.config.webauthnVerifierAddress,
                keyData: keyData
            )

            workingEntry = try await OZSmartAccountAuth.signAuthEntry(
                entry: workingEntry,
                signer: passkeySigner,
                signature: webAuthnSig,
                expirationLedger: expirationLedger,
                contextRuleIds: resolvedContextRuleIds
            )
        }
        return workingEntry
    }

    /// Collects one Ed25519 signature per `.ed25519` signer in declaration order and chains
    /// it onto the working entry's signature map.
    ///
    /// The signing source is resolved via the adapter-first precedence rule documented on
    /// ``OZExternalSignerManager/signEd25519AuthDigest(verifierAddress:publicKey:authDigest:)``.
    /// After the adapter or in-memory keypair returns the 64-byte signature, the pipeline
    /// locally verifies it using the SDK's existing ``KeyPair/verify(signature:message:)``
    /// primitive before accepting it. This prevents an adapter that silently returns a
    /// valid-looking but wrong signature from causing an opaque on-chain failure after
    /// submission.
    ///
    /// - Parameters:
    ///   - workingEntry: The auth entry to accumulate signatures onto.
    ///   - authDigest: 32-byte digest shared across all signers for this entry.
    ///   - expirationLedger: Ledger at which all signatures on this entry expire.
    ///   - resolvedContextRuleIds: Context rule IDs bound into the auth-payload map.
    ///   - selectedSigners: Full signer list; non-Ed25519 entries are skipped.
    /// - Returns: The updated working entry after all Ed25519 signatures have been attached.
    /// - Throws: ``SmartAccountValidationException`` when the external signer manager is not configured;
    ///   ``SmartAccountTransactionException/SigningFailed`` when signing or local verification fails.
    private func signEntryWithEd25519Signers(
        workingEntry: SorobanAuthorizationEntryXDR,
        authDigest: Data,
        expirationLedger: UInt32,
        resolvedContextRuleIds: [UInt32],
        selectedSigners: [OZSelectedSigner]
    ) async throws -> SorobanAuthorizationEntryXDR {
        var workingEntry = workingEntry
        let signerManager = kit.externalSigners

        for signer in selectedSigners {
            guard case .ed25519(let verifierAddress, let publicKey) = signer else { continue }
            try Task.checkCancellation()

            // Request the 64-byte signature from the kit's external-signer manager.
            // The manager implements adapter-first precedence internally and exits
            // actor isolation for any adapter await it performs.
            let rawSignature = try await signerManager.signEd25519AuthDigest(
                verifierAddress: verifierAddress,
                publicKey: publicKey,
                authDigest: authDigest
            )

            // Local signature verification: derive the public key from the raw bytes and
            // verify using the SDK's KeyPair.verify primitive before trusting the signature
            // downstream.
            try locallyVerifyEd25519(
                rawSignature: rawSignature,
                publicKey: publicKey,
                authDigest: authDigest,
                verifierAddress: verifierAddress
            )

            // Wrap the verified 64-byte signature and attach it to the working entry.
            // OZEd25519Signature.toScVal() produces Bytes(<64-byte raw signature>);
            // the public key is not transmitted — the verifier reads it from on-chain storage.
            let ed25519Sig = try OZEd25519Signature(publicKey: publicKey, signature: rawSignature)

            let ed25519Signer = try OZExternalSigner.ed25519(
                verifierAddress: verifierAddress,
                publicKey: publicKey
            )

            workingEntry = try await OZSmartAccountAuth.signAuthEntry(
                entry: workingEntry,
                signer: ed25519Signer,
                signature: ed25519Sig,
                expirationLedger: expirationLedger,
                contextRuleIds: resolvedContextRuleIds
            )
        }

        return workingEntry
    }

    /// Verifies that a raw 64-byte Ed25519 signature covers `authDigest` under the
    /// given `publicKey`.
    ///
    /// - Parameters:
    ///   - rawSignature: 64-byte signature returned by the signing source.
    ///   - publicKey: 32-byte Ed25519 public key used to verify the signature.
    ///   - authDigest: 32-byte message that was signed.
    ///   - verifierAddress: On-chain verifier contract address; used only in error messages.
    /// - Throws: ``SmartAccountTransactionException/signingFailed`` when the length check, key
    ///   construction, or signature verification fails.
    private func locallyVerifyEd25519(
        rawSignature: Data,
        publicKey: Data,
        authDigest: Data,
        verifierAddress: String
    ) throws {
        guard rawSignature.count == SmartAccountConstants.ed25519SignatureSize else {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Ed25519 signing source returned \(rawSignature.count) bytes for verifier " +
                    "\(verifierAddress); expected \(SmartAccountConstants.ed25519SignatureSize)"
            )
        }

        let pubKeyObj: PublicKey
        do {
            pubKeyObj = try PublicKey([UInt8](publicKey))
        } catch {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Failed to construct Ed25519 public key for local verification: " +
                    (SmartAccountException.messageOf(error) ?? "unknown"),
                cause: error
            )
        }
        let signerKeyPair = KeyPair(publicKey: pubKeyObj)

        let signatureValid: Bool
        do {
            signatureValid = try signerKeyPair.verify(
                signature: [UInt8](rawSignature),
                message: [UInt8](authDigest)
            )
        } catch {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Ed25519 signature local verification failed for verifier \(verifierAddress): " +
                    (SmartAccountException.messageOf(error) ?? "unknown"),
                cause: error
            )
        }
        if !signatureValid {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Ed25519 signing source returned a signature that does not verify " +
                    "against the registered public key for verifier \(verifierAddress)"
            )
        }
    }

    /// Produces one delegated-signer auth entry per wallet signer and
    /// appends it to `signedAuthEntries`. Each delegated entry carries
    /// `ADDRESS_V2` credentials by default, with
    /// ``OZSmartAccountConfig/useUpgradedAuthForWalletSigners`` selecting the
    /// legacy `ADDRESS` arm instead. Each entry is signed via
    /// the kit's external-signer manager and contributes a signature-map entry
    /// keyed by the delegated signer with an empty-bytes signature value, so
    /// the rule engine counts the delegated signer when evaluating the active
    /// context rule. The delegated entry authorizes `__check_auth` with
    /// `delegatedAuthArgs`, the arguments of the wallet's digest scheme.
    ///
    /// - Returns: The updated `workingEntry` after every delegated-signer
    ///   placeholder has been merged into its signature map.
    private func appendDelegatedAuthEntries(
        workingEntry: SorobanAuthorizationEntryXDR,
        delegatedAuthArgs: [SCValXDR],
        expirationLedger: UInt32,
        resolvedContextRuleIds: [UInt32],
        selectedSigners: [OZSelectedSigner],
        connectedContractId: String,
        signedAuthEntries: inout [SorobanAuthorizationEntryXDR]
    ) async throws -> SorobanAuthorizationEntryXDR {
        var workingEntry = workingEntry
        for signer in selectedSigners {
            guard case .wallet(let walletAddress) = signer else { continue }

            let checkAuthInvocation = SorobanAuthorizedInvocationXDR(
                function: .contractFn(
                    InvokeContractArgsXDR(
                        contractAddress: try SCAddressXDR(contractId: connectedContractId),
                        functionName: "__check_auth",
                        args: delegatedAuthArgs
                    )
                ),
                subInvocations: []
            )

            let signedDelegatedEntry = try await Self.authorizeInvocation(
                walletAddress: walletAddress,
                validUntilLedger: expirationLedger,
                invocation: checkAuthInvocation,
                networkPassphrase: kit.config.networkPassphrase,
                useUpgradedAuth: kit.config.useUpgradedAuthForWalletSigners,
                externalSigners: kit.externalSigners
            )
            signedAuthEntries.append(signedDelegatedEntry)

            let delegatedSigner = try OZDelegatedSigner(address: walletAddress)
            workingEntry = try OZSmartAccountAuth.addRawSignatureMapEntry(
                entry: workingEntry,
                signerKey: try delegatedSigner.toScVal(),
                signatureValue: .bytes(Data()),
                contextRuleIds: resolvedContextRuleIds
            )
        }
        return workingEntry
    }

    /// Re-simulates the supplied signed transaction (so resource fees reflect
    /// the real signature payload size) and then delegates the final
    /// submission to the kit's transaction-operations pipeline.
    private func resimulateAndSubmit(
        hostFunction: HostFunctionXDR,
        signedAuthEntries: [SorobanAuthorizationEntryXDR],
        deployer: KeyPair,
        forceMethod: OZSubmissionMethod?
    ) async throws -> OZTransactionResult {
        try Task.checkCancellation()
        let sourceAccount = try await resimulationSourceAccount(
            deployer: deployer,
            forceMethod: forceMethod,
            signedAuthEntries: signedAuthEntries
        )
        let signedOperation = InvokeHostFunctionOperation(
            hostFunction: hostFunction,
            auth: signedAuthEntries
        )
        let signedTransaction = try buildTransaction(
            sourceAccount: sourceAccount,
            operations: [signedOperation],
            timeoutSeconds: kit.config.timeoutInSeconds
        )
        let resignedSimulation = try await simulate(
            transaction: signedTransaction,
            failureMessagePrefix: "Re-simulation error: "
        )

        try Task.checkCancellation()
        return try await kit.transactionOperations.submitMultiSignerTransaction(
            hostFunction: hostFunction,
            signedAuthEntries: signedAuthEntries,
            signedTransaction: signedTransaction,
            simulation: resignedSimulation,
            forceMethod: forceMethod
        )
    }

    // MARK: - Private helpers

    /// Validates the shared parameters required by every contract-call entry
    /// point.
    ///
    /// - Parameters:
    ///   - target: Target contract address.
    ///   - targetFn: Function name. Must be non-blank.
    ///   - selectedSigners: Signer set. Must be non-empty.
    /// - Throws: ``SmartAccountValidationException/InvalidAddress`` for malformed
    ///   `target`; ``SmartAccountValidationException/InvalidInput`` for blank `targetFn`
    ///   or empty `selectedSigners`.
    private func validateContractCallArgs(
        target: String,
        targetFn: String,
        selectedSigners: [OZSelectedSigner]
    ) throws {
        try requireContractAddress(target, fieldName: "target")

        try requireNonBlankFunctionName(targetFn)

        if selectedSigners.isEmpty {
            throw SmartAccountValidationException.invalidInput(
                field: "selectedSigners",
                reason: "At least one signer must be provided"
            )
        }
    }

    /// Signs an auth entry whose address credentials match a wallet signer directly,
    /// routing through the kit's external-signer manager.
    ///
    /// All three address-credential arms are supported; the credential arm is preserved
    /// on write-back. The signature is formatted as the classical Stellar
    /// `Vec([Map({"public_key": Bytes, "signature": Bytes})])` shape. The preimage is
    /// built via `SorobanAuthorizationEntryXDR.buildPreimage(network:)`, which selects
    /// the correct envelope type from the credential arm.
    ///
    /// - Parameters:
    ///   - entry: The unsigned auth entry whose address credentials reference
    ///     `walletAddress`.
    ///   - walletAddress: The Stellar `G…` address of the wallet signer.
    ///   - expirationLedger: Ledger sequence at which the signature expires.
    /// - Returns: The signed auth entry.
    /// - Throws: ``SmartAccountTransactionException/SigningFailed``.
    private func signWalletAddressAuthEntry(
        entry: SorobanAuthorizationEntryXDR,
        walletAddress: String,
        expirationLedger: UInt32
    ) async throws -> SorobanAuthorizationEntryXDR {
        // Clone the entry via XDR round-trip so the caller's instance is never mutated,
        // then stamp the new expiration ledger while preserving the credential arm.
        var cloned = try OZTransactionOperations.cloneAuthEntry(entry)

        guard var credentials = cloned.credentials.addressCredentials else {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Expected address credentials on wallet auth entry for \(walletAddress)"
            )
        }
        credentials.signatureExpirationLedger = expirationLedger
        do {
            cloned.credentials = try cloned.credentials.withAddressCredentials(credentials)
        } catch {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Failed to stamp expiration ledger on wallet auth entry for \(walletAddress): " +
                    (SmartAccountException.messageOf(error) ?? "unknown"),
                cause: error
            )
        }

        let preimage: HashIDPreimageXDR
        do {
            preimage = try cloned.buildPreimage(network: .custom(passphrase: kit.config.networkPassphrase))
        } catch {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Failed to build wallet auth preimage for \(walletAddress): " +
                    (SmartAccountException.messageOf(error) ?? "unknown"),
                cause: error
            )
        }
        let preimageBytes: [UInt8]
        do {
            preimageBytes = try XDREncoder.encode(preimage)
        } catch {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Failed to XDR-encode wallet auth preimage: " +
                    (SmartAccountException.messageOf(error) ?? "unknown"),
                cause: error
            )
        }
        let preimageBase64 = Data(preimageBytes).base64EncodedString()

        let signResult = try await kit.externalSigners.signAuthEntry(
            address: walletAddress,
            authEntry: preimageBase64
        )

        guard let signatureBytes = Data(base64Encoded: signResult.signedAuthEntry) else {
            throw SmartAccountTransactionException.signingFailed(
                reason: "External signer returned non-base64 signature for \(walletAddress)"
            )
        }

        let resolvedSignerAddress = signResult.signerAddress ?? walletAddress
        let signerKeyPair: KeyPair
        do {
            signerKeyPair = try KeyPair(accountId: resolvedSignerAddress)
        } catch {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Failed to derive public key from wallet signer address \(resolvedSignerAddress): " +
                    (SmartAccountException.messageOf(error) ?? "unknown"),
                cause: error
            )
        }

        let publicKeyBytes = Data(signerKeyPair.publicKey.bytes)
        let signatureScVal = OZTransactionOperations.classicalEd25519SignatureScVal(
            publicKey: publicKeyBytes,
            signature: signatureBytes
        )

        credentials.signature = signatureScVal
        let updatedEntryCredentials: SorobanCredentialsXDR
        do {
            updatedEntryCredentials = try cloned.credentials.withAddressCredentials(credentials)
        } catch {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Failed to write back signed credentials for wallet entry \(walletAddress): " +
                    (SmartAccountException.messageOf(error) ?? "unknown"),
                cause: error
            )
        }
        return SorobanAuthorizationEntryXDR(
            credentials: updatedEntryCredentials,
            rootInvocation: cloned.rootInvocation
        )
    }

    // MARK: - Delegated external-wallet auth entries

    /// Builds and signs a delegated wallet auth entry for `walletAddress` via the
    /// kit's external-signer manager. Produces the
    /// `Vec([Map({public_key, signature})])` credential shape.
    ///
    /// `useUpgradedAuth` selects the credential arm, and with it the preimage the
    /// wallet signs: `true` builds `SOROBAN_CREDENTIALS_ADDRESS_V2`, whose preimage
    /// (`ENVELOPE_TYPE_SOROBAN_AUTHORIZATION_WITH_ADDRESS`) carries the wallet
    /// address; `false` builds the legacy `ADDRESS` arm and its non-address-bound
    /// preimage (`ENVELOPE_TYPE_SOROBAN_AUTHORIZATION`) for wallet software that
    /// cannot sign the address-bound preimage type.
    /// - Throws: ``SmartAccountTransactionException/SigningFailed``.
    private static func authorizeInvocation(
        walletAddress: String,
        validUntilLedger: UInt32,
        invocation: SorobanAuthorizedInvocationXDR,
        networkPassphrase: String,
        useUpgradedAuth: Bool,
        externalSigners: OZExternalSignerManager
    ) async throws -> SorobanAuthorizationEntryXDR {
        // Generate a cryptographically random nonce. The Soroban host
        // requires unique nonces per credentials value within an envelope.
        let nonce = try OZTransactionOperations.generateNonce()

        let addressCreds = SorobanAddressCredentialsXDR(
            address: try SCAddressXDR(accountId: walletAddress),
            nonce: nonce,
            signatureExpirationLedger: validUntilLedger,
            signature: .void
        )
        // The credential arm drives buildPreimage's envelope-type selection, so the
        // hash the wallet signs matches the one the host reconstructs from the
        // submitted credentials.
        let credentials: SorobanCredentialsXDR = useUpgradedAuth
            ? .addressV2(addressCreds)
            : .address(addressCreds)
        let unsignedEntry = SorobanAuthorizationEntryXDR(
            credentials: credentials,
            rootInvocation: invocation
        )

        let preimage: HashIDPreimageXDR
        do {
            preimage = try unsignedEntry.buildPreimage(network: .custom(passphrase: networkPassphrase))
        } catch {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Failed to build delegated wallet auth preimage: " +
                    (SmartAccountException.messageOf(error) ?? "unknown"),
                cause: error
            )
        }

        let preimageBytes: [UInt8]
        do {
            preimageBytes = try XDREncoder.encode(preimage)
        } catch {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Failed to XDR-encode delegated wallet auth preimage: " +
                    (SmartAccountException.messageOf(error) ?? "unknown"),
                cause: error
            )
        }
        let preimageBase64 = Data(preimageBytes).base64EncodedString()

        let signResult = try await externalSigners.signAuthEntry(
            address: walletAddress,
            authEntry: preimageBase64
        )

        guard let signatureBytes = Data(base64Encoded: signResult.signedAuthEntry) else {
            throw SmartAccountTransactionException.signingFailed(
                reason: "External signer returned non-base64 signature for \(walletAddress)"
            )
        }

        let resolvedSignerAddress = signResult.signerAddress ?? walletAddress
        let signerKeyPair: KeyPair
        do {
            signerKeyPair = try KeyPair(accountId: resolvedSignerAddress)
        } catch {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Failed to derive public key from wallet signer address \(resolvedSignerAddress): " +
                    (SmartAccountException.messageOf(error) ?? "unknown"),
                cause: error
            )
        }

        let publicKeyBytes = Data(signerKeyPair.publicKey.bytes)
        let signatureScVal = OZTransactionOperations.classicalEd25519SignatureScVal(
            publicKey: publicKeyBytes,
            signature: signatureBytes
        )

        var signedCreds = addressCreds
        signedCreds.signature = signatureScVal
        let signedCredentials: SorobanCredentialsXDR
        do {
            signedCredentials = try credentials.withAddressCredentials(signedCreds)
        } catch {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Failed to write back signed credentials for delegated wallet entry \(walletAddress): " +
                    (SmartAccountException.messageOf(error) ?? "unknown"),
                cause: error
            )
        }
        return SorobanAuthorizationEntryXDR(
            credentials: signedCredentials,
            rootInvocation: invocation
        )
    }
}

