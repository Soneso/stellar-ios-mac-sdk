//
//  OZTransactionOperations.swift
//  stellarsdk
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import Foundation
import Security

/// Outcome of a smart-account transaction submission.
///
/// Carries the success flag, the transaction hash (when one was assigned at the
/// network boundary), the ledger sequence the transaction landed in (when known),
/// and a human-readable error description for failure paths.
///
/// Example:
/// ```swift
/// let result = try await txOps.transfer(
///     tokenContract: "C...",
///     recipient: "G...",
///     amount: "10"
/// )
/// if result.success {
///     print("Confirmed in ledger \(result.ledger ?? 0)")
/// } else {
///     print("Failed: \(result.error ?? "unknown")")
/// }
/// ```
public struct OZTransactionResult: Sendable, Equatable, Hashable {

    /// `true` when the transaction was confirmed successfully on chain. `false` when the
    /// network or the relayer refused it, a simulation failure the relayer reports
    /// included, when it failed on chain, and when polling did not confirm it or failed.
    /// A simulation that fails before submission throws instead of returning a result.
    public let success: Bool

    /// Stellar transaction hash. Set on every result of an RPC submission, a refusal
    /// included. Through the relayer it is set only when the relayer accepted the
    /// transaction and named its hash, and `nil` otherwise, for example after a
    /// simulation failure the relayer reports. For an unknown `addNewPasskeySigner`
    /// outcome, this contains the transaction hash when available.
    public let hash: String?

    /// Ledger sequence number that included the transaction. Set when polling found
    /// the transaction successful or failed on chain.
    public let ledger: UInt32?

    /// Human-readable failure description. `nil` on success.
    public let error: String?

    public init(
        success: Bool,
        hash: String? = nil,
        ledger: UInt32? = nil,
        error: String? = nil
    ) {
        self.success = success
        self.hash = hash
        self.ledger = ledger
        self.error = error
    }
}

/// Callback that resolves the context rule identifiers to bind into the auth
/// digest for a single authorization entry during the signing loop.
///
/// The callback is invoked once per auth entry of the connected smart account;
/// source-account entries and entries of other addresses skip it. The first
/// argument carries the authorization entry being signed; the second is the
/// entry's index in the simulation-supplied list. The returned identifiers replace
/// the automatic context-rule resolution that otherwise runs against the signer set.
///
/// Errors thrown from the callback propagate to the caller of ``OZTransactionOperations/submit(hostFunction:auth:forceMethod:resolveContextRuleIds:)``.
public typealias OZResolveContextRuleIds = @Sendable (
    _ entry: SorobanAuthorizationEntryXDR,
    _ index: Int
) async throws -> [UInt32]

/// Transaction-pipeline operations for OpenZeppelin Smart Accounts.
///
/// Builds, signs, and submits transactions for a connected smart account wallet.
/// Drives the full simulate / sign / re-simulate / submit pipeline, including
/// WebAuthn auth-entry signing, relayer-vs-RPC submission selection, and
/// transaction-result polling.
///
/// When a relayer is configured, submission mode is auto-selected: Mode 1
/// (host function + auth entries, envelope unsigned) when all auth entries use
/// `Address` credentials; Mode 2 (signed envelope XDR forwarded to the relayer)
/// when any auth entry carries `sourceAccount` credentials. The `forceMethod`
/// parameter overrides auto-detection per call.
///
/// The transaction is re-simulated after the signing pass so that resource fees
/// reflect the real WebAuthn signature payload size.
///
/// Instances are constructed by ``OZSmartAccountKit`` and accessed through
/// `kit.transactionOperations`.
///
/// Public async throwing calls end with `CancellationError` when the caller's task is cancelled.
/// A transaction already submitted stays submitted; the `transactionSubmitted` event
/// carries its hash even if the call subsequently ends with cancellation.
/// `fundWallet` emits no such event and may have funded the wallet when its call is cancelled.
public final class OZTransactionOperations: OZManagerHelpers, @unchecked Sendable {

    // MARK: - Stored properties

    let kit: OZSmartAccountKitProtocol
    private let now: @Sendable () -> DispatchTime
    private let sleep: @Sendable (UInt64) async throws -> Void

    // MARK: - Initialization

    /// Internal initializer; instances are constructed by `OZSmartAccountKit`.
    internal init(
        kit: OZSmartAccountKitProtocol,
        now: @escaping @Sendable () -> DispatchTime = { DispatchTime.now() },
        sleep: @escaping @Sendable (UInt64) async throws -> Void = { try await Task.sleep(nanoseconds: $0) }
    ) {
        self.kit = kit
        self.now = now
        self.sleep = sleep
    }

    /// Transfers tokens from the connected smart account to a recipient.
    ///
    /// Compatible with any SEP-41 token (native asset via the Stellar Asset
    /// Contract, or custom Soroban tokens). The decimal amount is converted to
    /// the token's base units before submission: the `decimals` value is used
    /// when supplied, otherwise the token's on-chain `decimals()` is fetched
    /// automatically via ``fetchTokenDecimals(tokenContract:)``. Delegates to
    /// ``contractCall(target:targetFn:targetArgs:forceMethod:resolveContextRuleIds:)``
    /// to drive the full simulate / sign / submit pipeline.
    ///
    /// Refuses an authorization entry of the smart account that calls a wallet mutation
    /// function on it; use `adminContractCall` or `multiSignerAdminContractCall` for such a
    /// call.
    ///
    /// - Parameters:
    ///   - tokenContract: SEP-41 token contract address (`C…` strkey).
    ///   - recipient: Recipient address (`G…` account or `C…` contract).
    ///   - amount: Decimal amount string (for example `"10"` or `"100.5"`).
    ///   - decimals: The token's decimal scale used to convert `amount` to base
    ///     units. When `nil` (default) the value is fetched on-chain via
    ///     ``fetchTokenDecimals(tokenContract:)``. Supply it to avoid the extra
    ///     RPC round trip when the scale is already known.
    ///   - forceMethod: Optional submission-method override.
    ///   - resolveContextRuleIds: Optional context-rule resolver override.
    /// - Returns: ``OZTransactionResult`` describing the on-chain outcome.
    /// - Throws: ``SmartAccountWalletException/NotConnected`` when no wallet is connected;
    ///   ``SmartAccountValidationException`` for invalid inputs or self-transfer;
    ///   ``SmartAccountTransactionException`` for simulation, signing, or submission failures;
    ///   ``WebAuthnException`` for biometric-authentication failures.
    ///   ``SmartAccountTransactionException/SubmissionFailed`` before any prompt when the shared
    ///   default deployer or a deployer without a secret key would source the transaction, on the RPC or as a signed envelope.
    public func transfer(
        tokenContract: String,
        recipient: String,
        amount: String,
        decimals: Int? = nil,
        forceMethod: OZSubmissionMethod? = nil,
        resolveContextRuleIds: OZResolveContextRuleIds? = nil
    ) async throws -> OZTransactionResult {
        try Task.checkCancellation()
        let connected = try kit.requireConnected()
        try requireStellarAddress(recipient, fieldName: "recipient")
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
            try await requireNotSignOnlyDeployerSource(forceMethod: forceMethod, selectedSigners: [])
            resolvedDecimals = try await fetchTokenDecimals(tokenContract: tokenContract)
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

        return try await contractCall(
            target: tokenContract,
            targetFn: "transfer",
            targetArgs: targetArgs,
            forceMethod: forceMethod,
            resolveContextRuleIds: resolveContextRuleIds
        )
    }

    /// Reads the `decimals()` value from a SEP-41 token contract.
    ///
    /// Simulates the token contract's `decimals` function and returns the
    /// reported `u32` scale.
    ///
    /// - Parameter tokenContract: SEP-41 token contract address (`C…` strkey).
    /// - Returns: The token's decimal scale.
    /// - Throws: ``SmartAccountValidationException`` when `tokenContract` is not
    ///   a valid contract address; ``SmartAccountTransactionException`` when the
    ///   simulation fails or the contract does not return a valid `u32` value.
    public func fetchTokenDecimals(tokenContract: String) async throws -> Int {
        return try await endingCancelledCallAsCancellation {
            try await performFetchTokenDecimals(tokenContract: tokenContract)
        }
    }

    private func performFetchTokenDecimals(tokenContract: String) async throws -> Int {
        try requireContractAddress(tokenContract, fieldName: "tokenContract")

        let invokeArgs = InvokeContractArgsXDR(
            contractAddress: try SCAddressXDR(contractId: tokenContract),
            functionName: "decimals",
            args: []
        )
        let hostFunction = HostFunctionXDR.invokeContract(invokeArgs)
        let result = try await simulateAndExtractResult(hostFunction: hostFunction)

        guard let decimals = OZTransactionOperations.scValToUInt32(result) else {
            throw SmartAccountTransactionException.simulationFailed(
                reason: "Token contract \(tokenContract) did not return a valid u32 decimals value"
            )
        }
        return Int(decimals)
    }

    /// Calls an arbitrary function on an external contract directly from the
    /// smart account.
    ///
    /// The smart account authorizes the call via Soroban's `require_auth`
    /// mechanism triggered by the target contract. Use this for any external
    /// contract interaction (token approvals, token transfers, DeFi protocol
    /// calls) where the smart account is the authorized party.
    ///
    /// Refuses an authorization entry of the smart account that calls a wallet mutation
    /// function on it; use `adminContractCall` or `multiSignerAdminContractCall` for such a
    /// call.
    ///
    /// - Parameters:
    ///   - target: Target contract address (`C…` strkey).
    ///   - targetFn: Function name to invoke on the target contract.
    ///   - targetArgs: Pre-encoded SCVal arguments forwarded to the function.
    ///   - forceMethod: Optional submission-method override.
    ///   - resolveContextRuleIds: Optional override of the automatic
    ///     context-rule resolution performed during the signing loop.
    /// - Returns: ``OZTransactionResult`` describing the on-chain outcome.
    /// - Throws: ``SmartAccountWalletException/NotConnected``, ``SmartAccountValidationException``,
    ///   ``SmartAccountTransactionException``, ``WebAuthnException``, ``SmartAccountCredentialException``.
    ///   ``SmartAccountValidationException/InvalidInput`` (code 7003) when `targetFn` is blank or longer than 32 UTF-8 bytes.
    ///   ``SmartAccountTransactionException/SubmissionFailed`` before any prompt when the shared
    ///   default deployer or a deployer without a secret key would source the transaction, on the RPC or as a signed envelope.
    public func contractCall(
        target: String,
        targetFn: String,
        targetArgs: [SCValXDR] = [],
        forceMethod: OZSubmissionMethod? = nil,
        resolveContextRuleIds: OZResolveContextRuleIds? = nil
    ) async throws -> OZTransactionResult {
        try Task.checkCancellation()
        return try await contractCallWithIntent(
            target: target,
            targetFn: targetFn,
            targetArgs: targetArgs,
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
    ///   - targetFn: Function name to invoke on the target contract.
    ///   - targetArgs: Pre-encoded SCVal arguments forwarded to the function.
    ///   - forceMethod: Optional submission-method override.
    ///   - resolveContextRuleIds: Optional override of the automatic
    ///     context-rule resolution performed during the signing loop.
    /// - Returns: ``OZTransactionResult`` describing the on-chain outcome.
    /// - Throws: ``SmartAccountWalletException/NotConnected``, ``SmartAccountValidationException``,
    ///   ``SmartAccountTransactionException``, ``WebAuthnException``, ``SmartAccountCredentialException``.
    ///   ``SmartAccountValidationException/InvalidInput`` (code 7003) when the smart account's
    ///   entry carries a nested or repeated wallet call, a root wallet call that differs from
    ///   this call, or an `upgrade` call with a refused hash or operator, and when the
    ///   simulation returns an `Address` or `AddressV2` entry for another address.
    ///   ``SmartAccountValidationException/InvalidInput`` (code 7003) when `targetFn` is blank or longer than 32 UTF-8 bytes.
    ///   ``SmartAccountTransactionException/SubmissionFailed`` before any prompt when the shared
    ///   default deployer or a deployer without a secret key would source the transaction, on the RPC or as a signed envelope.
    public func adminContractCall(
        target: String,
        targetFn: String,
        targetArgs: [SCValXDR] = [],
        forceMethod: OZSubmissionMethod? = nil,
        resolveContextRuleIds: OZResolveContextRuleIds? = nil
    ) async throws -> OZTransactionResult {
        try Task.checkCancellation()
        return try await contractCallWithIntent(
            target: target,
            targetFn: targetFn,
            targetArgs: targetArgs,
            forceMethod: forceMethod,
            resolveContextRuleIds: resolveContextRuleIds,
            mutationIntent: .admin
        )
    }

    private func contractCallWithIntent(
        target: String,
        targetFn: String,
        targetArgs: [SCValXDR],
        forceMethod: OZSubmissionMethod?,
        resolveContextRuleIds: OZResolveContextRuleIds?,
        mutationIntent: OZMutationIntent
    ) async throws -> OZTransactionResult {
        _ = try kit.requireConnected()

        try requireContractAddress(target, fieldName: "target")
        try requireNonBlankFunctionNameWithinSymbolLimit(targetFn)

        let invokeArgs = InvokeContractArgsXDR(
            contractAddress: try SCAddressXDR(contractId: target),
            functionName: targetFn,
            args: targetArgs
        )
        let hostFunction = HostFunctionXDR.invokeContract(invokeArgs)

        return try await submitWithIntent(
            hostFunction: hostFunction,
            auth: [],
            forceMethod: forceMethod,
            resolveContextRuleIds: resolveContextRuleIds,
            mutationIntent: mutationIntent
        )
    }

    /// Executes an arbitrary function via the smart account contract's `execute`
    /// entry point.
    ///
    /// Calls `execute(target, target_fn, target_args)` on the smart account
    /// contract; the contract dispatches the inner call on behalf of the smart
    /// account after evaluating its context rules and policies.
    ///
    /// - Parameters:
    ///   - target: Target contract address (`C…` strkey).
    ///   - targetFn: Function name to invoke on the target contract.
    ///   - targetArgs: Pre-encoded SCVal arguments forwarded to the inner call.
    ///   - forceMethod: Optional submission-method override.
    ///   - resolveContextRuleIds: Optional context-rule resolver override.
    /// - Returns: ``OZTransactionResult`` describing the on-chain outcome.
    /// - Throws: ``SmartAccountWalletException/NotConnected``, ``SmartAccountValidationException``,
    ///   ``SmartAccountTransactionException``, ``WebAuthnException``, ``SmartAccountCredentialException``.
    ///   ``SmartAccountValidationException/InvalidInput`` (code 7003) when `targetFn` is blank or longer than 32 UTF-8 bytes.
    ///   ``SmartAccountTransactionException/SubmissionFailed`` before any prompt when the shared
    ///   default deployer or a deployer without a secret key would source the transaction, on the RPC or as a signed envelope.
    public func executeAndSubmit(
        target: String,
        targetFn: String,
        targetArgs: [SCValXDR] = [],
        forceMethod: OZSubmissionMethod? = nil,
        resolveContextRuleIds: OZResolveContextRuleIds? = nil
    ) async throws -> OZTransactionResult {
        try Task.checkCancellation()
        let connected = try kit.requireConnected()

        try requireContractAddress(target, fieldName: "target")
        try requireNonBlankFunctionNameWithinSymbolLimit(targetFn)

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

        return try await submitWithIntent(
            hostFunction: hostFunction,
            auth: [],
            forceMethod: forceMethod,
            resolveContextRuleIds: resolveContextRuleIds,
            mutationIntent: .admin
        )
    }

    /// Submits a host function through the full simulate / sign / re-simulate /
    /// submit pipeline.
    ///
    /// This is the generic entry point for a host function the caller builds. It
    /// shares the internal signing pipeline with
    /// ``transfer(tokenContract:recipient:amount:decimals:forceMethod:resolveContextRuleIds:)``
    /// and ``contractCall(target:targetFn:targetArgs:forceMethod:resolveContextRuleIds:)``,
    /// and with the admin entry points
    /// ``adminContractCall(target:targetFn:targetArgs:forceMethod:resolveContextRuleIds:)``,
    /// ``executeAndSubmit(target:targetFn:targetArgs:forceMethod:resolveContextRuleIds:)``
    /// and the submitting methods of the signer, policy and context-rule managers
    /// without selected signers. The auth-entry signing pass writes the OpenZeppelin
    /// AuthPayload Map directly into the credentials' `signature` field; the
    /// transaction is re-simulated after signing because WebAuthn signatures are
    /// larger than the placeholders the initial simulation used.
    ///
    /// Before the first ceremony it checks that the credential address of every
    /// `ADDRESS` or `ADDRESS_V2` entry is an account or contract address, and reads
    /// the wallet's WASM hash once to select its ``OZAuthDigestScheme``
    /// (``OZSmartAccountConfig/authDigestSchemes``); the same response sets the
    /// signature expiration.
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
    /// - Parameters:
    ///   - hostFunction: Host function to execute.
    ///   - auth: Authorization entries supplied as input to the simulation
    ///     (typically empty — the simulation discovers them).
    ///   - forceMethod: Optional submission-method override.
    ///   - resolveContextRuleIds: Optional context-rule resolver override.
    /// - Returns: ``OZTransactionResult`` describing the on-chain outcome.
    /// - Throws: ``SmartAccountWalletException/NotConnected``, ``SmartAccountValidationException``,
    ///   ``SmartAccountTransactionException``, ``WebAuthnException``, ``SmartAccountCredentialException``.
    ///   ``SmartAccountTransactionException/SubmissionFailed`` before any prompt when the shared
    ///   default deployer or a deployer without a secret key would source the transaction, on the RPC or as a signed envelope.
    public func submit(
        hostFunction: HostFunctionXDR,
        auth: [SorobanAuthorizationEntryXDR],
        forceMethod: OZSubmissionMethod? = nil,
        resolveContextRuleIds: OZResolveContextRuleIds? = nil
    ) async throws -> OZTransactionResult {
        return try await submitWithIntent(
            hostFunction: hostFunction,
            auth: auth,
            forceMethod: forceMethod,
            resolveContextRuleIds: resolveContextRuleIds,
            mutationIntent: .generic
        )
    }

    internal func submitWithIntent(
        hostFunction: HostFunctionXDR,
        auth: [SorobanAuthorizationEntryXDR],
        forceMethod: OZSubmissionMethod?,
        resolveContextRuleIds: OZResolveContextRuleIds?,
        mutationIntent: OZMutationIntent
    ) async throws -> OZTransactionResult {
        return try await endingCancelledCallAsCancellation {
            try await performSubmitWithIntent(hostFunction: hostFunction, auth: auth, forceMethod: forceMethod, resolveContextRuleIds: resolveContextRuleIds, mutationIntent: mutationIntent)
        }
    }

    private func performSubmitWithIntent(
        hostFunction: HostFunctionXDR,
        auth: [SorobanAuthorizationEntryXDR],
        forceMethod: OZSubmissionMethod?,
        resolveContextRuleIds: OZResolveContextRuleIds?,
        mutationIntent: OZMutationIntent
    ) async throws -> OZTransactionResult {
        let connected = try kit.requireConnected()
        let credentialId = try requirePasskeyCredential(connected)
        let deployer = try await kit.getDeployer()
        try await requireNotSignOnlyDeployerSource(deployer: deployer, forceMethod: forceMethod)

        let initialOperation = InvokeHostFunctionOperation(
            hostFunction: hostFunction,
            auth: auth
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
        let simulatedAuthEntries = simulation.sorobanAuth ?? []
        try await requireNotSignOnlyDeployerSource(
            deployer: deployer,
            forceMethod: forceMethod,
            sourceAccountAuth: hasSourceAccountAuth(simulatedAuthEntries)
        )

        let signedAuthEntries = try await signAuthEntriesPass(
            simulatedAuthEntries: simulatedAuthEntries,
            connected: connected,
            credentialId: credentialId,
            walletMutationHostFunction: mutationIntent == .admin ? hostFunction : nil,
            resolveContextRuleIds: resolveContextRuleIds
        )

        if !signedAuthEntries.isEmpty {
            try Task.checkCancellation()
            do {
                try await kit.credentialManagerProtocol.updateLastUsed(
                    credentialId: credentialId
                )
            } catch let error as CancellationError where Task.isCancelled {
                throw error
            } catch {
                // best-effort; the credential update is non-critical
            }
        }

        kit.events.emit(
            .transactionSigned(
                contractId: connected.contractId,
                credentialId: signedAuthEntries.isEmpty ? nil : connected.credentialId
            )
        )

        let signedTransaction = try await rebuildAndReSimulate(
            deployer: deployer,
            forceMethod: forceMethod,
            hostFunction: hostFunction,
            signedAuthEntries: signedAuthEntries
        )

        let useRelayer = resolveSubmissionMethod(forceMethod: forceMethod) == .relayer
        return try await submitOrRelay(
            transaction: signedTransaction,
            hostFunction: hostFunction,
            signedAuthEntries: signedAuthEntries,
            signer: deployer,
            useRelayer: useRelayer,
            emitEvents: true
        )
    }

    /// Signs every authorization entry of the connected smart account contract. An `Address`
    /// or `AddressV2` entry for another address throws
    /// ``SmartAccountValidationException/InvalidInput`` before any prompt; entries with
    /// `sourceAccount` credentials are returned unchanged.
    ///
    /// Validates the credential addresses, wallet mutation intent, and added
    /// signers, reads the wallet's code and the latest ledger, and fetches the
    /// stored context-rule set once before the loop, so no passkey is asked
    /// before a refusal or a failed read and rule resolution does not repeat the
    /// fetch per entry. A credential missing from local storage still scans the
    /// rules again.
    ///
    /// - Parameters:
    ///   - simulatedAuthEntries: Entries returned from the initial simulation.
    ///   - connected: Active connected-state pair identifying the smart account.
    ///   - credentialId: Base64URL-encoded passkey credential id of the connected
    ///     wallet, resolved by the caller after the headless guard.
    ///   - walletMutationHostFunction: The submitted host function on an admin
    ///     path, or `nil` on a generic path.
    ///   - resolveContextRuleIds: Optional override of the automatic context-rule
    ///     resolution.
    /// - Returns: Authorization entries with the OZ AuthPayload Map wired into
    ///   the `signature` field of every matching entry.
    /// - Throws: ``SmartAccountValidationException``, ``SmartAccountCredentialException``,
    ///   ``WebAuthnException``, ``SmartAccountTransactionException``.
    private func signAuthEntriesPass(
        simulatedAuthEntries: [SorobanAuthorizationEntryXDR],
        connected: ConnectedState,
        credentialId: String,
        walletMutationHostFunction: HostFunctionXDR?,
        resolveContextRuleIds: OZResolveContextRuleIds?
    ) async throws -> [SorobanAuthorizationEntryXDR] {
        if simulatedAuthEntries.isEmpty {
            return []
        }

        // why: validate the auth entries, select the digest scheme and set the
        // expiration ONCE before the signing loop, so no passkey is asked before a
        // refusal or a failed read and the expiration is constant across all auth
        // entries.
        let signingState = try await prepareSigningOperation(
            contractId: connected.contractId,
            authEntries: simulatedAuthEntries,
            walletMutationHostFunction: walletMutationHostFunction
        )
        let expiration = signingState.expirationLedger

        // why: this pipeline signs only for the connected wallet, so an entry for another
        // address could only go out unsigned; it is refused before any prompt, as the kit
        // refuses it. Entries with delegates keep their own refusal in the signing loop.
        for entry in simulatedAuthEntries {
            switch entry.credentials {
            case .address(let credentials), .addressV2(let credentials):
                if OZAddressStrKey.fromXdr(credentials.address) != connected.contractId {
                    throw SmartAccountValidationException.InvalidInput(
                        message: "The authorization entry is not for the connected smart account"
                    )
                }
            case .sourceAccount, .addressWithDelegates:
                continue
            }
        }

        // why: pre-fetch the stored context rules ONCE; rule resolution reuses
        // them for every entry, as the rule set is stable throughout the signing
        // pass. A credential missing from local storage still scans the rules.
        let contextRules = try await kit.contextRuleManagerProtocol.listContextRules(maxScanId: nil)

        var signedAuthEntries: [SorobanAuthorizationEntryXDR] = []
        signedAuthEntries.reserveCapacity(simulatedAuthEntries.count)

        for (entryIndex, entry) in simulatedAuthEntries.enumerated() {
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

            guard entry.credentials.addressCredentials != nil else {
                // Unknown credential arm; fail fast rather than silently skipping.
                throw SmartAccountTransactionException.signingFailed(
                    reason: "Authorization entry has unrecognised credentials and cannot be signed"
                )
            }

            guard let webauthnProvider = kit.config.webauthnProvider else {
                throw SmartAccountValidationException.invalidInput(
                    field: "webauthnProvider",
                    reason: "WebAuthn provider is required for signing auth entries but is not configured"
                )
            }

            let credIdBytes: Data
            do {
                credIdBytes = try Data(base64URLEncoded: credentialId)
            } catch {
                throw SmartAccountCredentialException.invalid(
                    reason: "Failed to decode credentialId from Base64URL: \(credentialId)",
                    cause: error
                )
            }

            // why: storage hit short-circuits the on-chain lookup; otherwise
            // the stored context rules are scanned for an External signer whose
            // key suffix matches the decoded credential id.
            let stored: OZStoredCredential? = await safeGetCredential(
                credentialId: credentialId
            )
            let signer: OZExternalSigner
            if let stored = stored {
                signer = try OZExternalSigner.webAuthn(
                    verifierAddress: kit.config.webauthnVerifierAddress,
                    publicKey: stored.publicKey,
                    credentialId: credIdBytes
                )
            } else {
                let keyData = try await findKeyDataFromContextRules(
                    credentialIdBytes: credIdBytes
                )
                signer = try OZExternalSigner(
                    verifierAddress: kit.config.webauthnVerifierAddress,
                    keyData: keyData
                )
            }

            let resolvedContextRuleIds: [UInt32]
            if let resolveContextRuleIds = resolveContextRuleIds {
                resolvedContextRuleIds = try await resolveContextRuleIds(entry, entryIndex)
            } else {
                resolvedContextRuleIds = try await kit.contextRuleManagerProtocol.resolveContextRuleIdsForEntry(
                    entry: entry,
                    signers: [signer],
                    contextRules: contextRules,
                    latestLedger: signingState.latestLedger
                )
            }

            // prepareSigningOperation reads the scheme whenever an entry belongs to
            // the wallet.
            let authDigest = try await OZSmartAccountAuth.computeEntryAuthDigest(
                entry: entry,
                expirationLedger: expiration,
                networkPassphrase: kit.config.networkPassphrase,
                contextRuleIds: resolvedContextRuleIds,
                scheme: signingState.authDigestScheme!
            ).authDigest

            let allowCredential = WebAuthnAllowCredential(
                id: credIdBytes,
                transports: stored?.transports
            )
            let authResult = try await promptPasskey(
                webauthnProvider,
                challenge: authDigest,
                allowCredentials: [allowCredential]
            )
            let webAuthnSig = try OZWebAuthnSignature(assertion: authResult)

            let signedEntry = try await OZSmartAccountAuth.signAuthEntry(
                entry: entry,
                signer: signer,
                signature: webAuthnSig,
                expirationLedger: expiration,
                contextRuleIds: resolvedContextRuleIds
            )
            signedAuthEntries.append(signedEntry)
        }

        return signedAuthEntries
    }

    /// Rebuilds the transaction with the signed authorization entries and
    /// re-simulates so resource fees reflect the real WebAuthn signature size.
    ///
    /// WebAuthn signatures are larger than the placeholders the initial
    /// simulation uses; the post-signing transaction must be re-simulated and
    /// have the fresh `sorobanData` and `minResourceFee` applied so the network
    /// will accept the envelope.
    ///
    /// - Parameters:
    ///   - deployer: Keypair whose account sources the transaction envelope.
    ///   - forceMethod: Submission-method override that selects the source
    ///     (``OZManagerHelpers/resimulationSourceAccount(deployer:forceMethod:signedAuthEntries:)``).
    ///   - hostFunction: Host function executed by the transaction.
    ///   - signedAuthEntries: Auth entries with the OZ AuthPayload Map wired
    ///     into every matching entry's `signature` field.
    /// - Returns: A re-simulated transaction with the fresh resource-fee envelope.
    /// - Throws: ``SmartAccountTransactionException`` on re-simulation failure or rebuild
    ///   error.
    private func rebuildAndReSimulate(
        deployer: KeyPair,
        forceMethod: OZSubmissionMethod?,
        hostFunction: HostFunctionXDR,
        signedAuthEntries: [SorobanAuthorizationEntryXDR]
    ) async throws -> Transaction {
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
        let reSimulation = try await simulate(
            transaction: signedTransaction,
            failureMessagePrefix: "Re-simulation error: "
        )
        try OZTransactionOperations.applySimulation(
            simulation: reSimulation,
            transaction: signedTransaction,
            signedAuthEntries: signedAuthEntries,
            relayerMode: false
        )
        return signedTransaction
    }

    /// Submits a multi-signer transaction using the same Mode 1 / Mode 2 routing
    /// as ``submit(hostFunction:auth:forceMethod:resolveContextRuleIds:)``.
    ///
    /// Consumed by the multi-signer manager after it has collected every
    /// signature and produced the final re-simulated transaction shape. The
    /// re-simulation outputs are applied to the transaction here so the caller
    /// does not have to duplicate the hand-assembly logic.
    ///
    /// - Parameters:
    ///   - hostFunction: Host function executed by the transaction.
    ///   - signedAuthEntries: Auth entries with every collected signature.
    ///   - signedTransaction: Transaction carrying the signed auth entries
    ///     prior to envelope assembly.
    ///   - simulation: The re-simulation response that informs resource fees.
    ///   - forceMethod: Optional submission-method override.
    /// - Returns: ``OZTransactionResult`` describing the on-chain outcome.
    /// - Throws: ``SmartAccountTransactionException`` for any submission or polling failure.
    internal func submitMultiSignerTransaction(
        hostFunction: HostFunctionXDR,
        signedAuthEntries: [SorobanAuthorizationEntryXDR],
        signedTransaction: Transaction,
        simulation: SimulateTransactionResponse,
        forceMethod: OZSubmissionMethod? = nil
    ) async throws -> OZTransactionResult {
        let deployer = try await kit.getDeployer()
        let useRelayer = resolveSubmissionMethod(forceMethod: forceMethod) == .relayer

        try OZTransactionOperations.applySimulation(
            simulation: simulation,
            transaction: signedTransaction,
            signedAuthEntries: signedAuthEntries,
            relayerMode: false
        )

        return try await submitOrRelay(
            transaction: signedTransaction,
            hostFunction: hostFunction,
            signedAuthEntries: signedAuthEntries,
            signer: deployer,
            useRelayer: useRelayer,
            emitEvents: true
        )
    }

    /// Funds the connected smart account wallet using Friendbot (testnet only).
    ///
    /// Generates a fresh temporary keypair, funds it via Friendbot, queries its
    /// XLM balance via the native token contract, and transfers the balance less
    /// ``OZConstants/friendbotReserveXlm`` (5 XLM) and less the estimated fee
    /// of the transfer to the smart account contract. The estimate is the inclusion
    /// fee plus the minimum resource fee of the first transfer simulation. Source-account
    /// authorization entries from this simulation are converted to address
    /// credentials carrying the temporary account address, so the relayer can
    /// substitute its own channel accounts for fee sponsoring.
    /// ``OZSmartAccountConfig/useUpgradedAuth`` selects the `ADDRESS_V2` or the
    /// legacy `ADDRESS` arm for the replacement credentials.
    ///
    /// The conversion uses the classical Stellar Ed25519 signature shape
    /// (`Vec([Map({public_key, signature})])`), NOT the OpenZeppelin AuthPayload
    /// Map written by the smart-account signing path — the temp keypair is a
    /// classical Stellar account, not a smart account.
    ///
    /// The transfer goes through the Soroban RPC with the temporary account as
    /// source and fee payer, also when a relayer is configured, because the
    /// relayer sponsors only calls from smart account wallets.
    ///
    /// A kit whose network passphrase is not the testnet passphrase fails with
    /// ``SmartAccountTransactionException/SubmissionFailed`` before any request.
    ///
    /// - Parameters:
    ///   - nativeTokenContract: Native token contract address (`C…` strkey).
    ///   - forceMethod: Optional submission-method override; `.relayer`
    ///     submits the transfer through the relayer instead of the RPC.
    /// - Returns: Funded amount as a decimal XLM string (for example `"100"` or
    ///   `"12.34567"`). Trailing zeroes in the fractional component are trimmed.
    /// - Throws: ``SmartAccountWalletException/NotConnected``, ``SmartAccountValidationException``,
    ///   ``SmartAccountTransactionException``.
    public func fundWallet(
        nativeTokenContract: String,
        forceMethod: OZSubmissionMethod? = nil
    ) async throws -> String {
        return try await endingCancelledCallAsCancellation {
            let result = try await performFundWallet(nativeTokenContract: nativeTokenContract, forceMethod: forceMethod)
            if let error = result.error { throw error }
            return result.amount!
        }
    }

    /// Preserves the funding submission hash for wallet-creation callers.
    internal func fundWalletResult(
        nativeTokenContract: String,
        forceMethod: OZSubmissionMethod? = nil
    ) async throws -> OZFundWalletResult {
        try await endingCancelledCallAsCancellation {
            try await performFundWallet(nativeTokenContract: nativeTokenContract, forceMethod: forceMethod)
        }
    }

    private func performFundWallet(
        nativeTokenContract: String,
        forceMethod: OZSubmissionMethod?
    ) async throws -> OZFundWalletResult {
        let connected = try kit.requireConnected()
        // why: Friendbot funds accounts on testnet only; on another network the
        // temporary account would never appear on the configured RPC.
        guard kit.config.networkPassphrase == Network.testnet.passphrase else {
            throw SmartAccountTransactionException.submissionFailed(
                reason: "fundWallet only works on testnet"
            )
        }
        try requireContractAddress(
            nativeTokenContract,
            fieldName: "nativeTokenContract"
        )

        let tempKeypair = try KeyPair.generateRandomKeyPair()

        // A request started on a cancelled task can still load after this call returned.
        try Task.checkCancellation()
        let funded = await OZTransactionOperations.fundTestnetAccount(
            accountId: tempKeypair.accountId
        )
        if !funded {
            throw SmartAccountTransactionException.submissionFailed(
                reason: "Friendbot funding failed"
            )
        }

        // why: Friendbot confirms on Horizon within milliseconds, but the
        // Soroban RPC may not observe the new account's ledger entry until a
        // later ledger close. Poll the RPC until the temp account is visible
        // rather than assuming a single fixed propagation delay; a fixed wait
        // fails whenever testnet propagation is slower than the guess, because
        // the balance simulation below would then read a not-yet-applied
        // account entry and throw `Error(Contract, #6)` "account entry is
        // missing".
        let tempAccount = try await waitForAccountVisibleToRpc(
            accountId: tempKeypair.accountId
        )

        let reserveStroopsInt64: Int64 =
            Int64(OZConstants.friendbotReserveXlm) * StellarProtocolConstants.stroopsPerXlm

        let balanceArgs: [SCValXDR] = [
            .address(try SCAddressXDR(accountId: tempKeypair.accountId))
        ]
        let balanceInvokeArgs = InvokeContractArgsXDR(
            contractAddress: try SCAddressXDR(contractId: nativeTokenContract),
            functionName: "balance",
            args: balanceArgs
        )
        let balanceHostFunction = HostFunctionXDR.invokeContract(balanceInvokeArgs)
        let balanceResult = try await simulateAndExtractResult(
            hostFunction: balanceHostFunction
        )

        guard let balanceStroops = OZTransactionOperations.scValToInt64(balanceResult) else {
            throw SmartAccountTransactionException.submissionFailed(
                reason: "Failed to query temp account balance"
            )
        }
        let insufficientBalance = SmartAccountTransactionException.submissionFailed(
            reason: "Insufficient balance after Friendbot funding"
        )
        if balanceStroops <= reserveStroopsInt64 { throw insufficientBalance }
        let provisionalStroops = balanceStroops - reserveStroopsInt64

        let fromAddress = try SCAddressXDR(accountId: tempKeypair.accountId)
        let toAddress = try SCAddressXDR(contractId: connected.contractId)
        func transferCall(stroops: Int64) throws -> InvokeContractArgsXDR {
            let amount = String(stroops)
            return InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: nativeTokenContract),
                functionName: "transfer",
                args: [
                    .address(fromAddress),
                    .address(toAddress),
                    try OZTransactionOperations.baseUnitsToI128ScVal(amount, amount: amount)
                ]
            )
        }
        let provisionalCall = try transferCall(stroops: provisionalStroops)

        let transferOperation = InvokeHostFunctionOperation(
            hostFunction: .invokeContract(provisionalCall),
            auth: []
        )
        let transaction = try buildTransaction(
            sourceAccount: tempAccount,
            operations: [transferOperation],
            timeoutSeconds: kit.config.timeoutInSeconds
        )
        let simulation = try await simulate(
            transaction: transaction,
            failureMessagePrefix: "Failed to simulate funding transfer: "
        )

        // why: the network charges the temporary account the fee before the
        // transfer runs, so the transferred amount has to leave room for it.
        let feeStroops = Int64(transaction.fee) + Int64(simulation.minResourceFee ?? 0)
        let transferStroops = provisionalStroops - feeStroops
        if transferStroops <= 0 { throw insufficientBalance }
        let finalCall = try transferCall(stroops: transferStroops)
        let hostFunction = HostFunctionXDR.invokeContract(finalCall)

        // why: the simulated entries authorize the provisional amount, and the
        // network accepts them only for the call the transaction makes.
        let provisionalRoot = try XDREncoder.encode(
            SorobanAuthorizedInvocationXDR(function: .contractFn(provisionalCall), subInvocations: [])
        )
        let transferAuthEntries = try (simulation.sorobanAuth ?? []).map { entry in
            guard try XDREncoder.encode(entry.rootInvocation) == provisionalRoot else { return entry }
            var transferEntry = entry
            transferEntry.rootInvocation.function = .contractFn(finalCall)
            return transferEntry
        }

        let latestLedger = try await fetchLatestLedger()
        // why: compute the expiration ledger in 64-bit arithmetic and clamp
        // via `UInt32(exactly:)` so a near-`UInt32.max` ledger sequence cannot
        // wrap silently.
        let expirationU64 = UInt64(latestLedger.sequence)
            + UInt64(StellarProtocolConstants.ledgersPerHour)
        guard let expirationLedger = UInt32(exactly: expirationU64) else {
            throw SmartAccountTransactionException.simulationFailed(
                reason: "Computed expirationLedger \(expirationU64) overflows UInt32"
            )
        }

        // why: `convertAndSignAuthEntries` signs every address entry with the
        // temporary key, so a wallet mutation or unsupported credential address
        // must not reach it.
        try await validateSigningAuthEntries(
            contractId: connected.contractId,
            authEntries: transferAuthEntries,
            walletMutationHostFunction: nil
        )

        // why: source-account credentials are converted to address credentials
        // signed by the temp keypair so the relayer can substitute its own
        // channel accounts for fee sponsoring.
        let signedAuthEntries = try await convertAndSignAuthEntries(
            authEntries: transferAuthEntries,
            tempKeypair: tempKeypair,
            expirationLedger: expirationLedger
        )

        let tempAccountRefresh = try await fetchAccount(accountId: tempKeypair.accountId)
        let signedOperation = InvokeHostFunctionOperation(
            hostFunction: hostFunction,
            auth: signedAuthEntries
        )
        let signedTransaction = try buildTransaction(
            sourceAccount: tempAccountRefresh,
            operations: [signedOperation],
            timeoutSeconds: kit.config.timeoutInSeconds
        )
        let reSimulation = try await simulate(
            transaction: signedTransaction,
            failureMessagePrefix: "Re-simulation error: "
        )

        try OZTransactionOperations.applySimulation(
            simulation: reSimulation,
            transaction: signedTransaction,
            signedAuthEntries: signedAuthEntries,
            relayerMode: false
        )

        // why: the relayer refuses a transfer whose source is not a wallet
        // contract, so the RPC takes the funding unless the caller forces the
        // relayer.
        let useRelayer = forceMethod == .relayer
        // why: the funding flow does not emit `transactionSigned` /
        // `transactionSubmitted` events because it is an internal helper, not
        // a user-initiated transaction.
        let result = try await submitOrRelay(
            transaction: signedTransaction,
            hostFunction: hostFunction,
            signedAuthEntries: signedAuthEntries,
            signer: tempKeypair,
            useRelayer: useRelayer,
            emitEvents: false,
            retainRejectedRelayerHash: true
        )

        if !result.success {
            return OZFundWalletResult(success: false, transactionHash: result.hash,
                error: SmartAccountTransactionException.submissionFailed(
                    reason: "Funding transaction failed: \(result.error ?? "unknown error")"))
        }

        return OZFundWalletResult(success: true,
            amount: OZTransactionOperations.formatXlmAmount(stroops: transferStroops),
            transactionHash: result.hash)
    }

    /// Outcome of a single visibility probe issued by
    /// ``pollUntilVisible(pollIntervalMs:timeoutSeconds:probe:timeoutReason:)``.
    private enum PollOutcome<T> {
        /// The probed ledger entry is visible; carries the resolved payload the
        /// wait returns.
        case visible(T)
        /// The entry is not yet applied on the ledger the RPC has observed; the
        /// poll continues.
        case notYetVisible
        /// The probe failed for a transport reason; retained as the eventual
        /// timeout cause while the poll continues.
        case transient(SorobanRpcRequestError)
    }

    /// Polls a Soroban-RPC visibility probe on a fixed interval until it reports
    /// the target ledger entry as visible, then returns the probe's payload.
    ///
    /// A freshly funded account or freshly deployed contract confirms on Horizon
    /// within milliseconds, but the Soroban RPC may not observe the new ledger
    /// entry until a later ledger close; polling absorbs that variable
    /// propagation delay rather than assuming a single fixed wait. Each `probe`
    /// round trip is classified as ``PollOutcome/visible(_:)`` (the wait returns
    /// the carried payload), ``PollOutcome/notYetVisible`` (the entry is not yet
    /// applied, so another poll is issued), or ``PollOutcome/transient(_:)`` (a
    /// transport failure retained as the eventual timeout cause). Every transient
    /// error is retained and surfaced as the timeout cause when the entry never
    /// becomes visible. The deadline is measured against a monotonic clock so it
    /// cannot be perturbed by wall-clock adjustments while the wait is in flight.
    /// The wait is cooperatively cancellable through Swift task cancellation.
    ///
    /// - Parameters:
    ///   - pollIntervalMs: Delay between probes in milliseconds, clamped to a
    ///     minimum of 1 ms to avoid a busy-loop.
    ///   - timeoutSeconds: Overall budget in seconds.
    ///   - probe: The per-attempt visibility probe.
    ///   - timeoutReason: Builds the timeout message from the elapsed budget and
    ///     the last transient error, when any was retained.
    /// - Returns: The payload carried by the first ``PollOutcome/visible(_:)``.
    /// - Throws: ``SmartAccountTransactionException/Timeout`` when the entry is
    ///   not visible within `timeoutSeconds`; `CancellationError` when the
    ///   surrounding task is cancelled.
    private func pollUntilVisible<T>(
        pollIntervalMs: Int,
        timeoutSeconds: Double,
        probe: () async -> PollOutcome<T>,
        timeoutReason: (_ seconds: Double, _ lastError: SorobanRpcRequestError?) -> String
    ) async throws -> T {
        let pollIntervalNanos = UInt64(max(1, pollIntervalMs)) * 1_000_000
        // Monotonic deadline: DispatchTime advances independently of wall-clock
        // changes, so a clock adjustment cannot shorten or extend the budget.
        let deadline = now() + timeoutSeconds
        var lastTransientError: SorobanRpcRequestError?

        while true {
            try Task.checkCancellation()

            switch await probe() {
            case .visible(let payload):
                return payload
            case .notYetVisible:
                break
            case .transient(let error):
                lastTransientError = error
            }

            if now() >= deadline {
                break
            }
            try await sleep(pollIntervalNanos)
        }

        throw SmartAccountTransactionException.timeout(
            details: timeoutReason(timeoutSeconds, lastTransientError),
            cause: lastTransientError
        )
    }

    /// Polls the Soroban RPC for a Friendbot-funded temporary account's ledger
    /// entry until it is visible, then returns the resolved account.
    ///
    /// Friendbot confirms the funding on Horizon within milliseconds, but the
    /// Soroban RPC may not observe the new account's ledger entry until a later
    /// ledger close. Simulating the native SAC's `balance(<temp account>)`
    /// before the entry is visible fails with `Error(Contract, #6)`
    /// "account entry is missing"; this poll gates the balance simulation on the
    /// account actually being present rather than assuming a single fixed
    /// propagation delay, which fails when testnet propagation is slower than
    /// the assumed wait.
    ///
    /// ``SorobanServer/getAccount(accountId:)`` reports a not-yet-visible
    /// account as a `.requestFailed` carrying
    /// ``SorobanServer/accountNotFoundMessage``; that outcome drives another
    /// poll. Any other RPC failure is treated as a transient error: it is
    /// retried up to the deadline and, when the account never becomes visible,
    /// surfaced as the timeout cause. The successfully resolved account is
    /// returned so the caller can reuse it without a second round-trip. The
    /// wait is cooperatively cancellable through Swift task cancellation.
    ///
    /// - Parameters:
    ///   - accountId: The temporary funding account's `G...` address.
    ///   - pollIntervalMs: Delay between polls in milliseconds, clamped to a
    ///     minimum of 1 ms to avoid a busy-loop. Defaults to
    ///     ``OZConstants/rpcVisibilityPollIntervalMs``.
    ///   - timeoutSeconds: Overall budget in seconds, measured against a
    ///     monotonic clock. Defaults to
    ///     ``OZConstants/rpcVisibilityTimeoutSeconds``.
    /// - Returns: The funding account, now visible to the Soroban RPC, with its
    ///   current sequence number.
    /// - Throws: ``SmartAccountTransactionException/Timeout`` when the account
    ///   is not visible within `timeoutSeconds`; `CancellationError` when the
    ///   surrounding task is cancelled.
    internal func waitForAccountVisibleToRpc(
        accountId: String,
        pollIntervalMs: Int = OZConstants.rpcVisibilityPollIntervalMs,
        timeoutSeconds: Double = Double(OZConstants.rpcVisibilityTimeoutSeconds)
    ) async throws -> Account {
        return try await pollUntilVisible(
            pollIntervalMs: pollIntervalMs,
            timeoutSeconds: timeoutSeconds,
            probe: { () -> PollOutcome<Account> in
                switch await kit.sorobanServer.getAccount(accountId: accountId) {
                case .success(let account):
                    return .visible(account)
                case .failure(let error):
                    // "account not found yet" is the expected propagation case
                    // and simply drives another poll; every other failure is a
                    // transient RPC error retained as the eventual timeout cause.
                    return OZTransactionOperations.isAccountNotVisibleError(error)
                        ? .notYetVisible
                        : .transient(error)
                }
            },
            timeoutReason: { seconds, lastError in
                let timeoutText = OZTransactionOperations.describeSeconds(seconds)
                var reason =
                    "Funding account \(accountId) not visible to the Soroban RPC within " +
                    "\(timeoutText)s after Friendbot funding; testnet propagation may be " +
                    "delayed. Retry shortly."
                if let lastError = lastError {
                    reason += " Last RPC error: \(self.rpcErrorMessage(lastError))."
                }
                return reason
            }
        )
    }

    /// Polls the Soroban RPC for a freshly deployed smart-account contract's
    /// instance ledger entry until it is visible, then returns.
    ///
    /// The deploy transaction may confirm on Horizon a ledger or more before the
    /// Soroban RPC's simulation endpoint observes the new contract instance.
    /// Simulating the funding flow against the contract before its instance
    /// entry is visible fails; this poll gates the funding flow on the contract
    /// actually being present rather than assuming a single fixed propagation
    /// delay, which fails when testnet propagation is slower than the assumed
    /// wait.
    ///
    /// Visibility is detected structurally, without string-matching:
    /// ``SorobanServer/getLedgerEntries(base64EncodedKeys:)`` is queried for the
    /// contract's persistent instance ledger entry (the ``ContractDataEntryXDR``
    /// keyed by ``SCValXDR/ledgerKeyContractInstance`` under
    /// ``ContractDataDurability/persistent``, the exact key the funding flow's
    /// simulation later reads). An empty `entries` array means the entry is not
    /// yet applied on the ledger the RPC has observed and drives another poll; a
    /// present entry means the contract is visible and the wait returns. Any RPC
    /// transport failure is treated as a transient error: it is retried up to
    /// the deadline and, when the contract never becomes visible, surfaced as
    /// the timeout cause. The wait is cooperatively cancellable through Swift
    /// task cancellation.
    ///
    /// - Parameters:
    ///   - contractId: The deployed smart-account contract address (`C...`
    ///     strkey).
    ///   - pollIntervalMs: Delay between polls in milliseconds, clamped to a
    ///     minimum of 1 ms to avoid a busy-loop. Defaults to
    ///     ``OZConstants/rpcVisibilityPollIntervalMs``.
    ///   - timeoutSeconds: Overall budget in seconds, measured against a
    ///     monotonic clock. Defaults to
    ///     ``OZConstants/rpcVisibilityTimeoutSeconds``.
    /// - Returns: The instance entry that ended the wait.
    /// - Throws: ``SmartAccountTransactionException/Timeout`` when the contract
    ///   is not visible within `timeoutSeconds`;
    ///   ``SmartAccountValidationException/InvalidAddress`` when `contractId`
    ///   cannot be encoded into a ledger key; `CancellationError` when the
    ///   surrounding task is cancelled.
    @discardableResult
    internal func waitForContractVisibleToRpc(
        contractId: String,
        pollIntervalMs: Int = OZConstants.rpcVisibilityPollIntervalMs,
        timeoutSeconds: Double = Double(OZConstants.rpcVisibilityTimeoutSeconds)
    ) async throws -> LedgerEntry {
        let ledgerKeyBase64 = try OZTransactionOperations.contractInstanceLedgerKey(
            contractId: contractId
        )
        return try await pollUntilVisible(
            pollIntervalMs: pollIntervalMs,
            timeoutSeconds: timeoutSeconds,
            probe: { () -> PollOutcome<LedgerEntry> in
                switch await kit.sorobanServer.getLedgerEntries(
                    base64EncodedKeys: [ledgerKeyBase64]
                ) {
                case .success(let response):
                    // A present instance entry means the RPC has applied the
                    // ledger carrying the deployed contract; an empty result is
                    // the structural "not visible yet" signal that drives another
                    // poll.
                    return response.entries.first.map { .visible($0) } ?? .notYetVisible
                case .failure(let error):
                    // Every RPC transport failure is a transient error retained
                    // as the eventual timeout cause; the not-visible signal is
                    // the empty-entries success above, never a failure.
                    return .transient(error)
                }
            },
            timeoutReason: { seconds, lastError in
                let timeoutText = OZTransactionOperations.describeSeconds(seconds)
                var reason =
                    "Deployed contract \(contractId) not visible to the Soroban RPC " +
                    "within \(timeoutText)s after deployment; testnet propagation may " +
                    "be delayed. Retry shortly."
                if let lastError = lastError {
                    reason += " Last RPC error: \(self.rpcErrorMessage(lastError))."
                }
                return reason
            }
        )
    }

    /// Builds the Base64-encoded `LedgerKey` for a contract's persistent
    /// instance ledger entry: the ``ContractDataEntryXDR`` keyed by
    /// ``SCValXDR/ledgerKeyContractInstance`` under
    /// ``ContractDataDurability/persistent``. This is the entry the Soroban RPC
    /// reports for a deployed contract; probing it via
    /// ``SorobanServer/getLedgerEntries(base64EncodedKeys:)`` is the visibility
    /// signal for ``waitForContractVisibleToRpc(contractId:pollIntervalMs:timeoutSeconds:)``.
    ///
    /// Mirrors the key ``SorobanServer/getContractData(contractId:key:durability:)``
    /// constructs internally so the visibility probe queries the exact entry the
    /// funding flow's simulation later reads.
    ///
    /// - Throws: ``SmartAccountValidationException/InvalidAddress`` when
    ///   `contractId` is not a valid contract address or its ledger key cannot
    ///   be XDR-encoded.
    internal static func contractInstanceLedgerKey(contractId: String) throws -> String {
        let contractAddress: SCAddressXDR
        do {
            contractAddress = try SCAddressXDR(contractId: contractId)
        } catch {
            throw SmartAccountValidationException.invalidAddress(
                address: SecretSeedRedaction.keyPositionText(contractId),
                cause: error
            )
        }
        let contractDataKey = LedgerKeyContractDataXDR(
            contract: contractAddress,
            key: .ledgerKeyContractInstance,
            durability: .persistent
        )
        let ledgerKey = LedgerKeyXDR.contractData(contractDataKey)
        guard let ledgerKeyBase64 = ledgerKey.xdrEncoded else {
            throw SmartAccountValidationException.invalidAddress(address: contractId)
        }
        return ledgerKeyBase64
    }

    /// Simulates a host function in isolation and returns the parsed `SCValXDR`
    /// result. The transaction's source is ``OZManagerHelpers/placeholderSourceAccount()``,
    /// so a read needs no deployer account.
    ///
    /// Used by ``fundWallet(nativeTokenContract:forceMethod:)`` to query the
    /// temp keypair's balance, and by other managers that read on-chain state
    /// through simulated host-function calls (for example, context-rule
    /// introspection).
    ///
    /// - Parameter hostFunction: Host function to simulate.
    /// - Returns: The parsed `SCValXDR` returned by the simulation.
    /// - Throws: ``SmartAccountTransactionException`` on simulation failure or when the
    ///   simulation produced no result.
    internal func simulateAndExtractResult(
        hostFunction: HostFunctionXDR
    ) async throws -> SCValXDR {
        return try await simulateRead(hostFunction: hostFunction).value
    }

    /// Simulates a host function in isolation, as ``simulateAndExtractResult(hostFunction:)``
    /// does, and also returns the latest ledger the simulation ran at.
    internal func simulateRead(
        hostFunction: HostFunctionXDR
    ) async throws -> (value: SCValXDR, latestLedger: Int) {
        let operation = InvokeHostFunctionOperation(hostFunction: hostFunction)
        let transaction = try buildTransaction(
            sourceAccount: try placeholderSourceAccount(),
            operations: [operation],
            timeoutSeconds: kit.config.timeoutInSeconds
        )

        let simulation = try await simulate(
            transaction: transaction,
            failureMessagePrefix: "Simulation error: "
        )

        guard let firstResult = simulation.results?.first else {
            throw SmartAccountTransactionException.simulationFailed(
                reason: "No results returned from simulation"
            )
        }
        guard let parsedValue = firstResult.value else {
            throw SmartAccountTransactionException.simulationFailed(
                reason: "No return value in simulation result"
            )
        }
        return (parsedValue, simulation.latestLedger)
    }

    /// Reads the context rule `ruleId` of the smart account `contractId`, without a
    /// connection.
    ///
    /// - Returns: The rule and the latest ledger of the read; `nil` when the rule does not
    ///   exist (contract error #3000) or does not decode as a context rule, which a connect
    ///   and sync refuse alike.
    /// - Throws: ``SmartAccountTransactionException`` for every other failed simulation.
    internal func readContextRule(contractId: String, ruleId: UInt32) async throws -> (rule: OZParsedContextRule, latestLedger: Int)? {
        guard let read = try await readRawContextRule(contractId: contractId, ruleId: ruleId),
              let rule = try? kit.contextRuleManagerProtocol.parseContextRule(read.value) else {
            return nil
        }
        return (rule, read.latestLedger)
    }

    /// Reads the raw context rule `ruleId` of `contractId`; `nil` when it does not exist
    /// (contract error #3000).
    private func readRawContextRule(contractId: String, ruleId: UInt32) async throws -> (value: SCValXDR, latestLedger: Int)? {
        let hostFunction = HostFunctionXDR.invokeContract(InvokeContractArgsXDR(
            contractAddress: try SCAddressXDR(contractId: contractId),
            functionName: ContextRuleMethod.getContextRule,
            args: [.u32(ruleId)]
        ))
        do {
            return try await simulateRead(hostFunction: hostFunction)
        } catch let error as SmartAccountTransactionException.SimulationFailed
                    where error.reportedContractError?.code == UInt32(OZContractErrorCodes.contextRuleNotFound) {
            return nil
        }
    }

    /// Reads the number of context rules stored on `contractId`, expired rules included.
    ///
    /// - Returns: The count and the latest ledger of the read.
    /// - Throws: ``SmartAccountTransactionException`` when the simulation fails;
    ///   ``SmartAccountValidationException/InvalidInput`` when the result is not a `U32`.
    internal func readContextRuleCount(contractId: String) async throws -> (count: UInt32, latestLedger: Int) {
        let read = try await simulateRead(hostFunction: .invokeContract(InvokeContractArgsXDR(
            contractAddress: try SCAddressXDR(contractId: contractId),
            functionName: ContextRuleMethod.getContextRulesCount,
            args: []
        )))
        guard case .u32(let count) = read.value else {
            throw SmartAccountValidationException.invalidInput(
                field: "result",
                reason: "Expected U32 result from \(ContextRuleMethod.getContextRulesCount), got: \(read.value.messageText)"
            )
        }
        return (count, read.latestLedger)
    }

    /// Reads the stored context rules of `contractId` from rule ID 0 upward, below
    /// `maxScanId`, until the stored rule count is collected. A removed rule leaves its ID
    /// empty (contract error #3000), which is skipped; every other failure throws.
    ///
    /// - Returns: The raw rules in ascending ID order, the stored rule count, and the latest
    ///   ledger of the count read.
    internal func readContextRules(
        contractId: String, maxScanId: UInt32
    ) async throws -> (rules: [SCValXDR], count: UInt32, latestLedger: Int) {
        let stored = try await readContextRuleCount(contractId: contractId)
        var rules: [SCValXDR] = []
        var id: UInt32 = 0
        while id < maxScanId && UInt32(rules.count) < stored.count {
            try Task.checkCancellation()
            if let rule = try await readRawContextRule(contractId: contractId, ruleId: id) {
                rules.append(rule.value)
            }
            id += 1
        }
        return (rules, stored.count, stored.latestLedger)
    }

    /// Reads the instance entry of the wallet `contractId`.
    ///
    /// - Returns: The entry and the latest ledger of the read; `nil` when no contract lives
    ///   at the address.
    /// - Throws: ``SmartAccountValidationException/InvalidAddress`` for an address that is
    ///   no contract address; ``SmartAccountTransactionException/SubmissionFailed`` with the
    ///   RPC error as cause when the read fails.
    internal func readWalletInstance(contractId: String) async throws -> (entry: LedgerEntry, latestLedger: Int)? {
        let instanceKey = try OZTransactionOperations.contractInstanceLedgerKey(contractId: contractId)
        switch await kit.sorobanServer.getLedgerEntries(base64EncodedKeys: [instanceKey]) {
        case .success(let response):
            return response.entries.first.map { ($0, response.latestLedger) }
        case .failure(let error):
            throw SmartAccountTransactionException.submissionFailed(
                reason: "Contract lookup failed for \(contractId): \(rpcErrorMessage(error))",
                cause: error
            )
        }
    }

    // MARK: - Private helpers

    /// Searches the on-chain context-rule set for an external signer whose key
    /// data ends with the supplied credential id. Used during the auth-entry
    /// signing pass when the credential is not present in local storage.
    private func findKeyDataFromContextRules(
        credentialIdBytes: Data
    ) async throws -> Data {
        let allRules = try await kit.contextRuleManagerProtocol.getAllContextRules(maxScanId: nil)
        for ruleScVal in allRules {
            guard case .map(let mapEntries) = ruleScVal,
                  let mapEntries = mapEntries else {
                continue
            }
            for field in mapEntries {
                guard case .symbol(let key) = field.key, key == ContextRuleField.signers else {
                    continue
                }
                guard case .vec(let signerEntries) = field.val,
                      let signerEntries = signerEntries else {
                    break
                }
                for signerScVal in signerEntries {
                    guard let keyDataBytes = OZTransactionOperations.tryFromContextRuleSignerScVal(signerScVal) else {
                        continue
                    }
                    let prefix = SmartAccountConstants.secp256r1PublicKeySize
                    if keyDataBytes.count > prefix {
                        let suffix = keyDataBytes.suffix(keyDataBytes.count - prefix)
                        if suffix == credentialIdBytes {
                            return keyDataBytes
                        }
                    }
                }
                break
            }
        }

        throw SmartAccountCredentialException.notFound(
            credentialId: credentialIdBytes.base64URLEncodedString()
        )
    }

    /// Attempts to decode an on-chain context-rule signer entry into its raw
    /// `keyData` bytes. Returns `nil` for any ScVal shape that is not a valid
    /// external-signer `Vec([Symbol("External"), Address, Bytes])` triple.
    ///
    /// Single source of truth for the encode-decode pair: the encode side is
    /// ``OZExternalSigner/toScVal()``; this is its decode-side counterpart used
    /// by the on-chain credential-id lookup when local storage is not
    /// authoritative.
    ///
    /// - Parameter signerScVal: A single entry from a context rule's `signers`
    ///   vector.
    /// - Returns: The raw `keyData` bytes when the entry encodes an external
    ///   signer; `nil` otherwise.
    internal static func tryFromContextRuleSignerScVal(_ signerScVal: SCValXDR) -> Data? {
        guard case .vec(let partsOpt) = signerScVal,
              let parts = partsOpt,
              parts.count >= 3 else {
            return nil
        }
        guard case .symbol(let tag) = parts[0], tag == "External" else {
            return nil
        }
        guard case .bytes(let keyDataBytes) = parts[2] else {
            return nil
        }
        return keyDataBytes
    }

    /// Converts the simulation-supplied auth entries for the funding flow into a
    /// shape acceptable to the relayer. Source-account credentials are replaced
    /// with address credentials carrying the temporary account address, a fresh
    /// nonce, and a classical Ed25519 signature over the matching preimage;
    /// existing address credentials are re-signed by the temp keypair using the
    /// same classical Ed25519 shape, with their arm preserved.
    ///
    /// ``OZSmartAccountConfig/useUpgradedAuth`` selects the arm of the replacement
    /// credentials: `ADDRESS_V2` over the address-bound
    /// `ENVELOPE_TYPE_SOROBAN_AUTHORIZATION_WITH_ADDRESS` preimage when `true`, the
    /// legacy `ADDRESS` arm over `ENVELOPE_TYPE_SOROBAN_AUTHORIZATION` when `false`.
    /// Both arms carry the temporary account address in the credentials.
    ///
    /// The signature shape is `Vec([Map({"public_key", "signature"})])` — the
    /// classical Stellar Ed25519 ScVal used by stock accounts, NOT the smart
    /// account's AuthPayload Map. The two shapes are not interchangeable; using
    /// the AuthPayload Map here would fail the classical Stellar verifier.
    private func convertAndSignAuthEntries(
        authEntries: [SorobanAuthorizationEntryXDR],
        tempKeypair: KeyPair,
        expirationLedger: UInt32
    ) async throws -> [SorobanAuthorizationEntryXDR] {
        var result: [SorobanAuthorizationEntryXDR] = []
        result.reserveCapacity(authEntries.count)

        for entry in authEntries {
            switch entry.credentials {
            case .sourceAccount:
                let nonce = try OZTransactionOperations.generateNonce()
                let tempAddress = try SCAddressXDR(accountId: tempKeypair.accountId)
                let useUpgradedAuth = kit.config.useUpgradedAuth
                // The credential arm drives the preimage the host reconstructs, so the
                // hash signed here is built in the same arm the credentials below carry.
                let payloadHash = try await OZSmartAccountAuth.buildSourceAccountAuthPayloadHash(
                    entry: entry,
                    address: tempAddress,
                    nonce: nonce,
                    expirationLedger: expirationLedger,
                    networkPassphrase: kit.config.networkPassphrase,
                    useUpgradedAuth: useUpgradedAuth
                )
                let signature = Data(tempKeypair.sign([UInt8](payloadHash)))
                let signatureVec = OZTransactionOperations.classicalEd25519SignatureScVal(
                    publicKey: Data(tempKeypair.publicKey.bytes),
                    signature: signature
                )
                let addressCredentials = SorobanAddressCredentialsXDR(
                    address: tempAddress,
                    nonce: nonce,
                    signatureExpirationLedger: expirationLedger,
                    signature: signatureVec
                )
                result.append(
                    SorobanAuthorizationEntryXDR(
                        credentials: useUpgradedAuth
                            ? .addressV2(addressCredentials)
                            : .address(addressCredentials),
                        rootInvocation: entry.rootInvocation
                    )
                )
            case .address(let credentials):
                // Clone the entry via XDR round-trip so the caller's instance is
                // never mutated. Preserve the `.address` arm on write-back.
                let cloned = try OZTransactionOperations.cloneAuthEntry(entry)
                let payloadHash = try await OZSmartAccountAuth.buildAuthPayloadHash(
                    entry: cloned,
                    expirationLedger: expirationLedger,
                    networkPassphrase: kit.config.networkPassphrase
                )
                let signature = Data(tempKeypair.sign([UInt8](payloadHash)))
                let signatureVec = OZTransactionOperations.classicalEd25519SignatureScVal(
                    publicKey: Data(tempKeypair.publicKey.bytes),
                    signature: signature
                )
                var updatedCredentials = credentials
                updatedCredentials.signatureExpirationLedger = expirationLedger
                updatedCredentials.signature = signatureVec
                result.append(
                    SorobanAuthorizationEntryXDR(
                        credentials: .address(updatedCredentials),
                        rootInvocation: cloned.rootInvocation
                    )
                )
            case .addressV2(let credentials):
                // ADDRESS_V2 entries are handled identically to ADDRESS, preserving the V2 arm.
                var cloned = try OZTransactionOperations.cloneAuthEntry(entry)
                let payloadHash = try await OZSmartAccountAuth.buildAuthPayloadHash(
                    entry: cloned,
                    expirationLedger: expirationLedger,
                    networkPassphrase: kit.config.networkPassphrase
                )
                let signature = Data(tempKeypair.sign([UInt8](payloadHash)))
                let signatureVec = OZTransactionOperations.classicalEd25519SignatureScVal(
                    publicKey: Data(tempKeypair.publicKey.bytes),
                    signature: signature
                )
                var updatedCredentials = credentials
                updatedCredentials.signatureExpirationLedger = expirationLedger
                updatedCredentials.signature = signatureVec
                cloned.credentials = .addressV2(updatedCredentials)
                result.append(cloned)
            case .addressWithDelegates:
                // WITH_DELEGATES entries cannot be auto-signed by this funding flow:
                // which signer covers which delegate node is caller policy, not SDK policy.
                // The caller must assemble and sign delegate nodes via
                // SorobanAuthorizationEntryXDR.sign(forAddress:) before submission.
                throw StellarSDKError.invalidArgument(
                    message: "convertAndSignAuthEntries: ADDRESS_WITH_DELEGATES entries " +
                        "cannot be auto-signed by the funding flow. " +
                        "Sign each delegate node via SorobanAuthorizationEntryXDR.sign(forAddress:) before submission."
                )
            }
        }

        return result
    }

    /// Signs the envelope (when required) and submits the transaction via the
    /// relayer or directly to Soroban RPC. Polls the network for confirmation
    /// using the 30-attempt / 3-second cadence required to absorb ledger close
    /// times and brief congestion windows.
    private func submitOrRelay(
        transaction: Transaction,
        hostFunction: HostFunctionXDR,
        signedAuthEntries: [SorobanAuthorizationEntryXDR],
        signer: KeyPair,
        useRelayer: Bool,
        emitEvents: Bool,
        retainRejectedRelayerHash: Bool = false
    ) async throws -> OZTransactionResult {
        // Mode 2 (a signed envelope to the relayer) when an entry has source-account
        // credentials; Mode 1 (host function and auth entries) otherwise.
        let hasSourceAuth = hasSourceAccountAuth(signedAuthEntries)

        // Sign the envelope unless we're forwarding to the relayer in Mode 1.
        // RPC submission and Mode 2 both require a signed envelope.
        if !useRelayer || hasSourceAuth {
            if let name = try await kit.config.signOnlyDeployerName(signer) {
                throw signOnlyDeployerSourceRefusal(name: name, sourceAccountAuth: hasSourceAuth)
            }
            do {
                try transaction.sign(
                    keyPair: signer,
                    network: .custom(passphrase: kit.config.networkPassphrase)
                )
            } catch {
                throw SmartAccountTransactionException.signingFailed(
                    reason: "Failed to sign transaction envelope: \(SmartAccountException.messageOf(error) ?? "unknown")",
                    cause: error
                )
            }
        }

        let recorder = OZSubmissionRecorder.current
        // The signed envelope's hash finds a transaction whose send has no known outcome.
        let builtHash = { try? transaction.getTransactionHash(network: .custom(passphrase: self.kit.config.networkPassphrase)) }
        if useRelayer {
            guard let relayer = kit.relayerClient else {
                throw SmartAccountTransactionException.submissionFailed(
                    reason: "Relayer is not configured"
                )
            }
            // A recorder reads the hash of a refused transaction too.
            let keepRejectedHash = retainRejectedRelayerHash || recorder != nil
            let relayerResponse: OZRelayerResponse
            if hasSourceAuth {
                let envelope: TransactionEnvelopeXDR
                do {
                    envelope = try transaction.transactionXDR.toEnvelopeXDR()
                } catch {
                    throw SmartAccountTransactionException.submissionFailed(
                        reason: "Failed to build signed envelope: \(SmartAccountException.messageOf(error) ?? "unknown")",
                        cause: error
                    )
                }
                relayerResponse = keepRejectedHash
                    ? await relayer.sendXdrKeepingRejectedHash(transactionEnvelope: envelope)
                    : await relayer.sendXdr(transactionEnvelope: envelope)
            } else if keepRejectedHash {
                relayerResponse = await relayer.sendKeepingRejectedHash(
                    hostFunction: hostFunction, authEntries: signedAuthEntries)
            } else {
                relayerResponse = await relayer.send(
                    hostFunction: hostFunction,
                    authEntries: signedAuthEntries
                )
            }

            // An empty hash names no transaction.
            let relayerHash = relayerResponse.hash.flatMap { $0.isEmpty ? nil : $0 }
            if emitEvents, let hash = relayerHash {
                kit.events.emit(
                    .transactionSubmitted(
                        hash: hash,
                        success: relayerResponse.success
                    )
                )
            }

            let error = relayerResponse.error ?? "Relayer submission failed"
            if relayerResponse.success, let hash = relayerHash {
                await recorder?.sent(hash)
                return try await pollForConfirmation(hash: hash)
            }
            if relayerResponse.success || relayerResponse.outcomeUnknown {
                // The relayer builds the transaction of a host function call, so only an
                // envelope has a hash of its own.
                recorder?.record(.uncertain(hash: relayerHash ?? (hasSourceAuth ? builtHash() : nil), reason: error))
            } else if relayerResponse.errorCode == OZRelayerErrorCodes.ONCHAIN_FAILED {
                if let hash = relayerHash {
                    await recorder?.sent(hash)
                }
                recorder?.record(.failedOnChain(hash: relayerHash, reason: error))
            } else {
                recorder?.record(.notSent(reason: error))
            }
            return OZTransactionResult(
                success: false,
                hash: retainRejectedRelayerHash ? relayerHash : nil,
                error: error
            )
        }

        // Direct RPC submission.
        let sendResponse = await kit.sorobanServer.sendTransaction(
            transaction: transaction
        )
        switch sendResponse {
        case .success(let sendResult):
            if sendResult.status != SendTransactionResponse.STATUS_PENDING
                && sendResult.status != SendTransactionResponse.STATUS_DUPLICATE {
                recorder?.record(.notSent(reason: "Transaction submission returned status \(sendResult.status)"))
            }
            switch sendResult.status {
            case SendTransactionResponse.STATUS_ERROR:
                return OZTransactionResult(
                    success: false,
                    hash: sendResult.transactionId,
                    error: sendResult.errorResultXdr ?? "Transaction rejected by network"
                )
            case SendTransactionResponse.STATUS_TRY_AGAIN_LATER:
                return OZTransactionResult(
                    success: false,
                    hash: sendResult.transactionId,
                    error: "Network is congested. Try again later."
                )
            case SendTransactionResponse.STATUS_PENDING,
                 SendTransactionResponse.STATUS_DUPLICATE:
                guard !sendResult.transactionId.isEmpty else {
                    // A queued answer without a hash names nothing to poll.
                    let reason = "No transaction hash returned from submission"
                    recorder?.record(.uncertain(hash: builtHash(), reason: reason))
                    throw SmartAccountTransactionException.submissionFailed(reason: reason)
                }
                if emitEvents {
                    kit.events.emit(
                        .transactionSubmitted(
                            hash: sendResult.transactionId,
                            success: true
                        )
                    )
                }
                await recorder?.sent(sendResult.transactionId)
                return try await pollForConfirmation(hash: sendResult.transactionId)
            default:
                // A status other than PENDING or DUPLICATE reports a
                // submission the network did not queue, so polling its hash
                // cannot find a result.
                return OZTransactionResult(
                    success: false,
                    hash: sendResult.transactionId,
                    error: "Transaction submission returned unrecognized status: \(sendResult.status)"
                )
            }
        case .failure(let error):
            // The network may have received the transaction; its hash finds it.
            let reason = "Failed to send transaction: \(rpcErrorMessage(error))"
            recorder?.record(.uncertain(hash: builtHash(), reason: reason))
            throw SmartAccountTransactionException.submissionFailed(reason: reason, cause: error)
        }
    }

    /// Polls Soroban RPC for confirmation using a 30-attempt, 3-second cadence
    /// (90-second wall-clock budget) that accommodates ledger close times and
    /// brief congestion windows.
    private func pollForConfirmation(hash: String) async throws -> OZTransactionResult {
        let response = await kit.sorobanServer.pollTransaction(
            hash: hash,
            maxAttempts: 30,
            sleepStrategy: { _ in 3.0 }
        )
        let recorder = OZSubmissionRecorder.current
        switch response {
        case .success(let txResponse):
            if txResponse.status == GetTransactionResponse.STATUS_SUCCESS
                || txResponse.status == GetTransactionResponse.STATUS_FAILED {
                recorder?.record(.known(hash: hash, response: txResponse))
            } else {
                recorder?.record(.uncertain(hash: hash, reason: "Transaction status \(txResponse.status) after polling"))
            }
            switch txResponse.status {
            case GetTransactionResponse.STATUS_SUCCESS:
                let ledger: UInt32? = txResponse.ledger.map { UInt32($0) }
                return OZTransactionResult(success: true, hash: hash, ledger: ledger)
            case GetTransactionResponse.STATUS_FAILED:
                let ledger: UInt32? = txResponse.ledger.map { UInt32($0) }
                return OZTransactionResult(
                    success: false,
                    hash: hash,
                    ledger: ledger,
                    error: txResponse.resultXdr ?? "Transaction failed on-chain"
                )
            case GetTransactionResponse.STATUS_NOT_FOUND:
                return OZTransactionResult(
                    success: false,
                    hash: hash,
                    error: "Transaction not confirmed after 30 polling attempts"
                )
            default:
                return OZTransactionResult(
                    success: false,
                    hash: hash,
                    error: "Unexpected transaction status: \(txResponse.status)"
                )
            }
        case .failure(let error):
            recorder?.record(.uncertain(hash: hash, reason: "Polling failed: \(rpcErrorMessage(error))"), pollingFailure: error)
            return OZTransactionResult(
                success: false,
                hash: hash,
                error: "Polling failed: \(rpcErrorMessage(error))"
            )
        }
    }

    // MARK: - Static helpers

    /// Maximum number of decimal places accepted by ``amountToBaseUnits(_:decimals:)``.
    ///
    /// `10^38` already exceeds the `i128` range used for token amounts, so a
    /// larger scale could never produce a representable base-units value.
    internal static let maxTokenDecimals: Int = 38

    /// Converts a positive decimal amount string to its base-units representation
    /// scaled by `decimals` decimal places.
    ///
    /// Rejects scientific notation, empty or non-numeric strings, values less than
    /// or equal to zero, and values carrying more fractional digits than `decimals`
    /// allows. Accepted shape: `^[0-9]+(\.[0-9]+)?$` with at most `decimals`
    /// fractional digits and a result greater than zero.
    ///
    /// - Parameters:
    ///   - amount: Positive decimal string (for example `"10"` or `"100.5"`).
    ///   - decimals: The token's decimal scale. Must be in `0...maxTokenDecimals`.
    ///     A value of `0` accepts only integer amounts and rejects any fractional digit.
    /// - Returns: The base-units amount as a non-negative decimal integer string
    ///   with no leading zeros (except the single digit `"0"`).
    /// - Throws: ``SmartAccountValidationException/InvalidAmount`` when the input
    ///   is invalid or out of the `i128` representable range.
    public static func amountToBaseUnits(_ amount: String, decimals: Int) throws -> String {
        if decimals < 0 {
            throw SmartAccountValidationException.invalidAmount(
                amount: amount,
                reason: "Token decimals must not be negative"
            )
        }
        if decimals > maxTokenDecimals {
            throw SmartAccountValidationException.invalidAmount(
                amount: amount,
                reason: "Token decimals must not exceed \(maxTokenDecimals)"
            )
        }

        let trimmed = amount.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            throw SmartAccountValidationException.invalidAmount(
                amount: amount,
                reason: "Amount must not be empty"
            )
        }

        // Strict numeric validation: optional leading sign + digits + optional
        // single dot + digits. Scientific notation is rejected outright;
        // `1e5`-style inputs are not accepted.
        let pattern = "^-?[0-9]+(\\.[0-9]+)?$"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            throw SmartAccountValidationException.invalidAmount(
                amount: amount,
                reason: "Internal amount validator error"
            )
        }
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        if regex.firstMatch(in: trimmed, options: [], range: range) == nil {
            throw SmartAccountValidationException.invalidAmount(
                amount: amount,
                reason: "Amount must be a positive decimal number"
            )
        }

        // Reject negative values.
        if trimmed.hasPrefix("-") {
            throw SmartAccountValidationException.invalidAmount(
                amount: amount,
                reason: "Amount must be positive"
            )
        }

        // Split into whole and fractional parts.
        let parts = trimmed.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let wholePart = String(parts[0])
        let fractionPart: String = parts.count > 1 ? String(parts[1]) : ""

        if fractionPart.count > decimals {
            throw SmartAccountValidationException.invalidAmount(
                amount: amount,
                reason: "Amount has more than \(decimals) fractional digits"
            )
        }

        let paddedFraction = fractionPart.padding(
            toLength: decimals,
            withPad: "0",
            startingAt: 0
        )
        let combined = wholePart + paddedFraction
        // Canonical non-negative integer string in base units (leading zeros removed).
        // The range is validated where the value is encoded as i128.
        let baseUnits = String(combined.drop(while: { $0 == "0" }))
        if baseUnits.isEmpty {
            throw SmartAccountValidationException.invalidAmount(
                amount: amount,
                reason: "Amount must be greater than zero"
            )
        }
        return baseUnits
    }

    /// Checks the format and the sign of `amount` before the token decimals are known, so
    /// only the precision check of ``amountToBaseUnits(_:decimals:)`` remains.
    internal static func requireAmountFormatAndSign(_ amount: String) throws {
        // The largest supported scale admits the precision of every token.
        _ = try amountToBaseUnits(amount, decimals: maxTokenDecimals)
    }

    /// Encodes a non-negative integer base-units string as an `i128` `SCValXDR`,
    /// surfacing an out-of-range value as a tagged validation error.
    ///
    /// - Parameters:
    ///   - baseUnits: Amount in the token's base units as a non-negative decimal
    ///     integer string.
    ///   - amount: The original caller-supplied amount, used for error messages.
    internal static func baseUnitsToI128ScVal(_ baseUnits: String, amount: String) throws -> SCValXDR {
        do {
            return try SCValXDR.i128(stringValue: baseUnits)
        } catch {
            throw SmartAccountValidationException.invalidAmount(
                amount: amount,
                reason: "Amount is outside the supported i128 range",
                cause: error
            )
        }
    }

    /// Generates a cryptographically random 64-bit nonce. Reads 8 bytes from
    /// Apple's `SecRandomCopyBytes` and interprets them as a signed Int64 (big
    /// endian).
    ///
    /// - Throws: ``SmartAccountTransactionException/SigningFailed`` when the system CSPRNG
    ///   returns a non-success status; throws rather than returning zero bytes.
    internal static func generateNonce() throws -> Int64 {
        var bytes = [UInt8](repeating: 0, count: 8)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else {
            throw SmartAccountTransactionException.signingFailed(
                reason: "SecRandomCopyBytes failed with OSStatus \(status); refusing to produce a non-random nonce"
            )
        }
        var nonce: Int64 = 0
        for byte in bytes {
            nonce = (nonce &<< 8) | Int64(byte)
        }
        return nonce
    }

    /// Constructs the classical Stellar Ed25519 signature ScVal used by
    /// stock accounts (NOT the OpenZeppelin AuthPayload Map). Shape:
    /// `Vec([Map({"public_key": <bytes>, "signature": <bytes>})])`.
    internal static func classicalEd25519SignatureScVal(
        publicKey: Data,
        signature: Data
    ) -> SCValXDR {
        let mapEntries: [SCMapEntryXDR] = [
            SCMapEntryXDR(key: .symbol("public_key"), val: .bytes(publicKey)),
            SCMapEntryXDR(key: .symbol("signature"), val: .bytes(signature))
        ]
        return .vec([.map(mapEntries)])
    }

    /// Clones a `SorobanAuthorizationEntryXDR` via an XDR round trip so the
    /// caller's instance is never mutated when the funding flow re-signs
    /// existing `Address` credentials.
    internal static func cloneAuthEntry(
        _ entry: SorobanAuthorizationEntryXDR
    ) throws -> SorobanAuthorizationEntryXDR {
        let encoded: [UInt8]
        do {
            encoded = try XDREncoder.encode(entry)
        } catch {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Failed to clone auth entry (encode): \(SmartAccountException.messageOf(error) ?? "unknown")",
                cause: error
            )
        }
        do {
            return try XDRDecoder.decode(SorobanAuthorizationEntryXDR.self, data: encoded)
        } catch {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Failed to clone auth entry (decode): \(SmartAccountException.messageOf(error) ?? "unknown")",
                cause: error
            )
        }
    }

    /// Extracts an `Int64`-fitting balance from an `SCValXDR.i128` value, used
    /// to parse the temp keypair's XLM balance during the funding flow. Returns
    /// `nil` when the supplied ScVal is not an `i128` or when the value does
    /// not fit in `Int64`.
    internal static func scValToInt64(_ scVal: SCValXDR) -> Int64? {
        guard case .i128(let parts) = scVal else {
            return nil
        }
        // Friendbot funds at most a few hundred million XLM (well within Int64
        // range). High-order bits must be zero (positive) or all-ones
        // (negative) for the low bits to fit.
        if parts.hi == 0 {
            if parts.lo > UInt64(Int64.max) {
                return nil
            }
            return Int64(parts.lo)
        }
        if parts.hi == -1 {
            if parts.lo >= UInt64(bitPattern: Int64.min) {
                return Int64(bitPattern: parts.lo)
            }
            return nil
        }
        return nil
    }

    /// Returns `true` when a ``SorobanServer/getAccount(accountId:)`` failure
    /// denotes an account not yet present on the ledger applied by the RPC,
    /// rather than a transport or protocol error. `getAccount` reports a missing
    /// account entry as a `.requestFailed` carrying
    /// ``SorobanServer/accountNotFoundMessage``; matching that single shared
    /// constant keeps this classification in lockstep with the message
    /// `getAccount` actually emits. Every other failure shape is treated as a
    /// transient RPC error.
    internal static func isAccountNotVisibleError(_ error: SorobanRpcRequestError) -> Bool {
        if case .requestFailed(let message) = error {
            return message == SorobanServer.accountNotFoundMessage
        }
        return false
    }

    /// Formats a seconds value for human-readable error text, dropping the
    /// fractional component when the value is a whole number of seconds.
    internal static func describeSeconds(_ seconds: Double) -> String {
        if seconds == seconds.rounded(.towardZero) {
            return String(Int(seconds))
        }
        return String(seconds)
    }

    /// Extracts a `UInt32` from an `SCValXDR.u32` value, used to parse a token
    /// contract's `decimals()` return value. Returns `nil` when the supplied
    /// ScVal is not a `u32`.
    internal static func scValToUInt32(_ scVal: SCValXDR) -> UInt32? {
        guard case .u32(let value) = scVal else {
            return nil
        }
        return value
    }

    /// Formats a non-negative stroops amount as a decimal XLM string. Trims
    /// trailing zeroes in the fractional part; suppresses the decimal point
    /// when the amount is a whole number of XLM.
    internal static func formatXlmAmount(stroops: Int64) -> String {
        let stroopsPerXlm: Int64 = StellarProtocolConstants.stroopsPerXlm
        let whole = stroops / stroopsPerXlm
        let fraction = stroops % stroopsPerXlm
        if fraction == 0 {
            return String(whole)
        }
        var fractionString = String(fraction)
        while fractionString.count < 7 {
            fractionString = "0" + fractionString
        }
        while fractionString.hasSuffix("0") {
            fractionString.removeLast()
        }
        return "\(whole).\(fractionString)"
    }

    /// Hand-rolled Friendbot HTTP GET. Returns `true` iff the Friendbot
    /// endpoint responds with a 2xx HTTP status.
    internal static func fundTestnetAccount(accountId: String) async -> Bool {
        guard let escaped = accountId.addingPercentEncoding(
            withAllowedCharacters: .urlQueryAllowed
        ),
        let url = URL(string: "https://friendbot.stellar.org/?addr=\(escaped)") else {
            return false
        }

        do {
            let (_, response) = try await URLSession.shared.data(from: url)
            guard let httpResponse = response as? HTTPURLResponse else {
                return false
            }
            return (200..<300).contains(httpResponse.statusCode)
        } catch {
            return false
        }
    }

    /// Applies the post-simulation outputs to the supplied transaction by
    /// setting auth entries, soroban transaction data, and the final fee.
    /// When `relayerMode` is `true` the transaction fee is set to `minResourceFee`
    /// only so the relayer can wrap the inner transaction with its own fee-bump
    /// without double-counting the classical operation fee.
    internal static func applySimulation(
        simulation: SimulateTransactionResponse,
        transaction: Transaction,
        signedAuthEntries: [SorobanAuthorizationEntryXDR],
        relayerMode: Bool
    ) throws {
        if let data = simulation.transactionData {
            transaction.setSorobanTransactionData(data: data)
        }
        transaction.setSorobanAuth(auth: signedAuthEntries)
        if let minResourceFee = simulation.minResourceFee {
            if relayerMode {
                transaction.setFee(fee: minResourceFee)
            } else {
                transaction.addResourceFee(resourceFee: minResourceFee)
            }
        } else if relayerMode {
            throw SmartAccountTransactionException.submissionFailed(
                reason: "Failed to get min resource fee from simulation"
            )
        }
    }
}

/// What the SDK knows about a transaction it submitted.
internal enum OZSubmissionOutcome {

    /// The transaction did not leave the device, or the RPC or the relayer refused it.
    case notSent(reason: String)

    /// The transaction may have reached the network and its outcome is not known; the hash,
    /// when known, finds it.
    case uncertain(hash: String?, reason: String)

    /// The network included the transaction; `response` has the status `SUCCESS` or
    /// `FAILED`.
    case known(hash: String, response: GetTransactionResponse)

    /// The relayer reports that the network included the transaction and it failed; the
    /// hash when the relayer names it.
    case failedOnChain(hash: String?, reason: String)
}

/// Receives the outcome the submission pipeline reaches for the task it is bound to. A
/// passkey addition records its signer from that outcome, which the public
/// ``OZTransactionResult`` does not tell apart: a refused send and an unknown outcome both
/// read as a failed result.
internal final class OZSubmissionRecorder: @unchecked Sendable {

    /// The recorder bound to the current task, if any.
    @TaskLocal static var current: OZSubmissionRecorder?

    /// Called with the transaction hash once the transaction is sent, before polling.
    let sent: @Sendable (String) async -> Void

    private let lock = NSLock()
    private var recorded: OZSubmissionOutcome?
    private var failure: Error?

    init(sent: @escaping @Sendable (String) async -> Void) {
        self.sent = sent
    }

    /// The outcome the pipeline reached; `nil` when it ended before the send.
    var outcome: OZSubmissionOutcome? {
        lock.lock(); defer { lock.unlock() }
        return recorded
    }

    /// The request error of the last poll when every poll after the send failed.
    var pollingFailure: Error? {
        lock.lock(); defer { lock.unlock() }
        return failure
    }

    func record(_ outcome: OZSubmissionOutcome, pollingFailure: Error? = nil) {
        lock.lock(); defer { lock.unlock() }
        recorded = outcome
        failure = pollingFailure
    }
}
