//
//  OZManagerHelpers.swift
//  stellarsdk
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import Foundation

/// Shared helpers used across the OZ smart-account managers and operations.
///
/// Each conformer holds a reference to the kit and routes its RPC traffic
/// (account / ledger fetch, simulation), transaction assembly, credential
/// lookup, and submission routing through these helpers so error-mapping,
/// resource-fee envelopes, and the relayer-vs-direct submission decision line
/// up across the single- and multi-signer flows.
protocol OZManagerHelpers {
    var kit: OZSmartAccountKitProtocol { get }
}

extension OZManagerHelpers {

    /// Maps a Soroban RPC transport error into a human-readable message.
    func rpcErrorMessage(_ error: SorobanRpcRequestError) -> String {
        switch error {
        case .requestFailed(let message):
            return message
        case .errorResponse(let rpcError):
            if let message = rpcError.message, !message.isEmpty {
                return "\(rpcError.code): \(message)"
            }
            return "RPC error \(rpcError.code)"
        case .parsingResponseFailed(let message, _):
            return "Parse failure: \(message)"
        }
    }

    /// Builds the unsigned transaction shape used by the simulate / re-simulate passes.
    ///
    /// Applies `MIN_BASE_FEE`, the operation list, a no-op memo, and a
    /// `TransactionPreconditions` carrying a time-bounds upper limit of
    /// `now + timeoutSeconds`. A `timeoutSeconds` of `0` yields `max_time = 0`,
    /// the Stellar sentinel for "no upper bound".
    func buildTransaction(
        sourceAccount: TransactionAccount,
        operations: [Operation],
        timeoutSeconds: Int
    ) throws -> Transaction {
        let nowSeconds = UInt64(Date().timeIntervalSince1970)
        let maxTime: UInt64 = timeoutSeconds <= 0 ? 0 : nowSeconds + UInt64(timeoutSeconds)
        let timeBounds = TimeBounds(
            minTime: 0,
            maxTime: maxTime
        )
        let preconditions = TransactionPreconditions(timeBounds: timeBounds)
        do {
            return try Transaction(
                sourceAccount: sourceAccount,
                operations: operations,
                memo: Memo.none,
                preconditions: preconditions,
                maxOperationFee: StellarProtocolConstants.MIN_BASE_FEE
            )
        } catch {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Failed to build transaction: \(SmartAccountException.messageOf(error) ?? "unknown")",
                cause: error
            )
        }
    }

    /// Wraps the kit's RPC `simulateTransaction` and lifts transport-level and
    /// simulation-error responses into `SmartAccountTransactionException.SimulationFailed`.
    /// A simulation-error response passes its diagnostic events and the contract error it
    /// reports to the exception; a transport-level failure keeps the RPC error as `cause`.
    ///
    /// Every simulation the kit runs flows through here, so
    /// ``OZSmartAccountConfig/useUpgradedAuth`` decides for the whole kit whether the
    /// RPC records `ADDRESS_V2` or legacy `ADDRESS` credential arms.
    func simulate(
        transaction: Transaction,
        failureMessagePrefix: String
    ) async throws -> SimulateTransactionResponse {
        let request = SimulateTransactionRequest(
            transaction: transaction,
            useUpgradedAuth: kit.config.useUpgradedAuth
        )
        let response = await kit.sorobanServer.simulateTransaction(
            simulateTxRequest: request
        )
        switch response {
        case .success(let simulation):
            if let error = simulation.error {
                throw SmartAccountTransactionException.simulationFailed(
                    reason: "\(failureMessagePrefix)\(error)",
                    diagnosticEventsXdr: simulation.events ?? [],
                    reportedContractError: simulation.reportedContractError()
                )
            }
            return simulation
        case .failure(let error):
            throw SmartAccountTransactionException.simulationFailed(
                reason: "\(failureMessagePrefix)\(rpcErrorMessage(error))",
                cause: error
            )
        }
    }

    /// Wraps `SorobanServer.getAccount(accountId:)` and lifts transport-level
    /// failures into `SmartAccountTransactionException.SubmissionFailed`.
    func fetchAccount(accountId: String) async throws -> Account {
        let response = await kit.sorobanServer.getAccount(accountId: accountId)
        switch response {
        case .success(let account):
            return account
        case .failure(let error):
            throw SmartAccountTransactionException.submissionFailed(
                reason: "Failed to fetch account \(accountId): \(rpcErrorMessage(error))",
                cause: error
            )
        }
    }

    /// Fetches the deployer account that sources an envelope. A missing account throws
    /// `SmartAccountTransactionException.SubmissionFailed` with the remedy; other failures keep
    /// the ``fetchAccount(accountId:)`` text.
    func fetchDeployerAccount(accountId: String) async throws -> Account {
        let response = await kit.sorobanServer.getAccount(accountId: accountId)
        switch response {
        case .success(let account):
            return account
        case .failure(let error) where OZTransactionOperations.isAccountNotVisibleError(error):
            throw SmartAccountTransactionException.submissionFailed(
                reason: "The transaction's source account \(accountId) must exist on-chain. Fund this account. A call that does not need this account's authorization can go through a relayer instead.",
                cause: error
            )
        case .failure(let error):
            throw SmartAccountTransactionException.submissionFailed(
                reason: "Failed to fetch account \(accountId): \(rpcErrorMessage(error))",
                cause: error
            )
        }
    }

    /// The source of a read and of the first simulation of a submission: the null account
    /// at sequence zero, which needs no account request and exists on no network.
    func placeholderSourceAccount() throws -> Account {
        return try Account(accountId: SACClient.READ_ONLY_SOURCE_ACCOUNT_ID, sequenceNumber: 0)
    }

    /// Whether any authorization entry has source-account credentials, which a relayer
    /// accepts only inside a signed envelope.
    func hasSourceAccountAuth(_ authEntries: [SorobanAuthorizationEntryXDR]) -> Bool {
        return authEntries.contains { entry in
            if case .sourceAccount = entry.credentials { return true }
            return false
        }
    }

    /// Refuses a sign-only deployer (``OZSmartAccountConfig/signOnlyDeployerName(_:)``) on the
    /// envelope route. The submitting entry points call it before their first prompt and
    /// request, and the pipelines again after the first simulation with `sourceAccountAuth`
    /// from the simulated entries.
    func requireNotSignOnlyDeployerSource(
        deployer: KeyPair,
        forceMethod: OZSubmissionMethod?,
        sourceAccountAuth: Bool = false
    ) async throws {
        if let name = try await kit.config.signOnlyDeployerOnEnvelopeRoute(
            deployer,
            method: resolveSubmissionMethod(forceMethod: forceMethod),
            relayerConfigured: kit.relayerClient != nil,
            sourceAccountAuth: sourceAccountAuth
        ) {
            throw signOnlyDeployerSourceRefusal(name: name, sourceAccountAuth: sourceAccountAuth)
        }
    }

    /// The passkey credential of `connected`, which the single-passkey pipeline signs with.
    func requirePasskeyCredential(_ connected: ConnectedState) throws -> String {
        // why: a headless connection carries no passkey credential
        // (credentialId == nil) and is operable only through the multi-signer /
        // external-signer pipeline. The single-passkey path requires a
        // credential, so refuse a headless caller up front, so a misrouted call
        // fails clearly rather than late and confusingly inside the credential
        // lookup or the WebAuthn-provider guard.
        guard let credentialId = connected.credentialId else {
            throw SmartAccountValidationException.invalidInput(
                field: "selectedSigners",
                reason: "This kit is connected headlessly (no passkey); use the " +
                    "multi-signer pipeline with explicit selectedSigners for headless operations."
            )
        }
        return credentialId
    }

    /// The entry-point form of
    /// ``requireNotSignOnlyDeployerSource(deployer:forceMethod:sourceAccountAuth:)`` for the
    /// methods that prompt or read before the common pipeline. The pipeline's input checks
    /// run first, so an input error wins over the refusal: the selected signers, or without
    /// them the passkey credential of the single-passkey pipeline. A cancelled caller ends
    /// with `CancellationError`, as the public methods do.
    func requireNotSignOnlyDeployerSource(
        forceMethod: OZSubmissionMethod?,
        selectedSigners: [OZSelectedSigner]
    ) async throws {
        do {
            if selectedSigners.isEmpty {
                _ = try requirePasskeyCredential(kit.requireConnected())
            }
            _ = try await kit.multiSignerManager.validateSignerSet(selectedSigners: selectedSigners)
            try await requireNotSignOnlyDeployerSource(deployer: kit.getDeployer(), forceMethod: forceMethod)
        } catch {
            try Task.checkCancellation()
            throw error
        }
    }

    /// The refusal of the sign-only deployer `name` as a transaction source or fee payer. With
    /// `sourceAccountAuth`, an entry needs the deployer's source-account authorization, which a
    /// relayer cannot give.
    func signOnlyDeployerSourceRefusal(name: String, sourceAccountAuth: Bool) -> SmartAccountTransactionException.SubmissionFailed {
        let remedy = sourceAccountAuth
            ? "This call needs the deployer's source-account authorization, which a relayer cannot replace: set a `deployerKeypair` with its secret key."
            : "Configure a `relayerUrl` and submit through the relayer."
        return SmartAccountTransactionException.submissionFailed(
            reason: "Refusing to source a transaction from \(name). It is sign-only: it may sign authorization entries, but must never be a transaction source or fee payer. \(remedy)"
        )
    }

    /// The source of the re-simulation with the signed entries: the deployer at sequence
    /// zero when the resolved method is the relayer and no entry has source-account
    /// credentials, where the relayer rebuilds the envelope around the host function, and
    /// the fetched deployer account otherwise. A forced relayer without a configured relayer
    /// takes the relayer form, so its submission ends with the routing error.
    func resimulationSourceAccount(
        deployer: KeyPair,
        forceMethod: OZSubmissionMethod?,
        signedAuthEntries: [SorobanAuthorizationEntryXDR]
    ) async throws -> Account {
        if resolveSubmissionMethod(forceMethod: forceMethod) == .relayer,
           !hasSourceAccountAuth(signedAuthEntries) {
            return try Account(accountId: deployer.accountId, sequenceNumber: 0)
        }
        return try await fetchDeployerAccount(accountId: deployer.accountId)
    }

    /// Wraps `SorobanServer.getLatestLedger()` and lifts transport-level
    /// failures into `SmartAccountTransactionException.SubmissionFailed`.
    func fetchLatestLedger() async throws -> GetLatestLedgerResponse {
        let response = await kit.sorobanServer.getLatestLedger()
        switch response {
        case .success(let ledger):
            return ledger
        case .failure(let error):
            throw SmartAccountTransactionException.submissionFailed(
                reason: "Failed to fetch latest ledger: \(rpcErrorMessage(error))",
                cause: error
            )
        }
    }

    /// Checks credential addresses for every `ADDRESS` or `ADDRESS_V2` entry and runs the wallet
    /// mutation guard and added-signer validation over every entry belonging to `contractId`.
    @discardableResult
    func validateSigningAuthEntries(
        contractId: String,
        authEntries: [SorobanAuthorizationEntryXDR],
        walletMutationHostFunction: HostFunctionXDR?
    ) async throws -> [SorobanAuthorizationEntryXDR] {
        for entry in authEntries {
            switch entry.credentials {
            case .address(let credentials), .addressV2(let credentials):
                _ = try requireAccountOrContractAddress(
                    credentials.address,
                    field: "Auth entry credential address"
                )
            case .addressWithDelegates, .sourceAccount:
                // addressWithDelegates keeps its existing refusal in the signing pipelines.
                break
            }
        }
        let walletEntries = authEntries.filter { entry in
            OZSigningOperationState.belongsTo(entry: entry, contractId: contractId)
        }
        for entry in walletEntries {
            try requireWalletMutationIntent(
                entry: entry,
                walletContractId: contractId,
                adminHostFunction: walletMutationHostFunction,
                acceptedWasmHashes: kit.config.acceptedWasmHashes
            )
            try await requireValidAddedSigners(entry: entry, walletContractId: contractId)
        }
        return walletEntries
    }

    /// Prepares one signing operation over the simulated `authEntries` for the smart account
    /// `contractId`. Both signing pipelines call it once, before they ask any signer.
    ///
    /// For each entry with `ADDRESS` or `ADDRESS_V2` credentials, checks that the credential
    /// address is an account or contract address
    /// (``requireAccountOrContractAddress(_:field:)``). For each auth entry of the smart
    /// account (`ADDRESS` or `ADDRESS_V2` credentials of its address), checks the wallet
    /// mutation intent
    /// (``requireWalletMutationIntent(entry:walletContractId:adminHostFunction:acceptedWasmHashes:)``)
    /// and validates the signers its root invocation adds to the wallet
    /// (``requireValidAddedSigners(entry:walletContractId:)``). With at least one such entry,
    /// reads the wallet's instance once and takes the signature expiration from the latest
    /// ledger of that response; otherwise reads the latest ledger alone and makes no
    /// instance read. The pipelines refuse `ADDRESS_WITH_DELEGATES` entries without signing
    /// them, so this pass leaves them out.
    ///
    /// - Parameters:
    ///   - contractId: The connected smart account (`C…`).
    ///   - authEntries: The auth entries of the simulation.
    ///   - walletMutationHostFunction: The submitted host function on an admin path, or `nil`
    ///     on a generic path.
    /// - Returns: The digest scheme of the wallet's code, `nil` without a wallet entry, the
    ///   signature expiration ledger, and the latest ledger of the read.
    /// - Throws: ``SmartAccountValidationException`` when a credential or invocation target
    ///   address is unsupported, a wallet mutation is refused, or an added signer is refused;
    ///   `SmartAccountTransactionException.SigningFailed` if an added signer is malformed,
    ///   the RPC returns no instance entry, or the entry cannot be read as a contract
    ///   instance; `SmartAccountWalletException.CodeNotAccepted` if the smart account runs
    ///   code that is not accepted; `SmartAccountTransactionException.SubmissionFailed` when
    ///   the RPC reports an error; `SmartAccountTransactionException.SimulationFailed` when
    ///   the latest ledger is not a `UInt32` ledger sequence or the expiration overflows
    ///   `UInt32`.
    func prepareSigningOperation(
        contractId: String,
        authEntries: [SorobanAuthorizationEntryXDR],
        walletMutationHostFunction: HostFunctionXDR?
    ) async throws -> OZSigningOperationState {
        let walletEntries = try await validateSigningAuthEntries(
            contractId: contractId,
            authEntries: authEntries,
            walletMutationHostFunction: walletMutationHostFunction
        )

        if walletEntries.isEmpty {
            let latestLedger = try await fetchLatestLedger()
            return OZSigningOperationState(
                authDigestScheme: nil,
                expirationLedger: try signatureExpirationLedger(latestLedger: latestLedger.sequence),
                latestLedger: latestLedger.sequence
            )
        }

        let read = try await readAuthDigestScheme(contractId: contractId)
        return OZSigningOperationState(
            authDigestScheme: read.scheme,
            expirationLedger: try signatureExpirationLedger(latestLedger: read.latestLedger),
            latestLedger: read.latestLedger
        )
    }

    /// Reads the WASM hash the smart account `contractId` runs and returns its digest scheme.
    /// One `getLedgerEntries` request. Throws the signing error for a missing or unreadable
    /// instance entry and the code identity error for code that is not accepted.
    private func readAuthDigestScheme(
        contractId: String
    ) async throws -> (scheme: OZAuthDigestScheme, latestLedger: UInt32) {
        let ledgerKey = try OZTransactionOperations.contractInstanceLedgerKey(contractId: contractId)
        let response: GetLedgerEntriesResponse
        switch await kit.sorobanServer.getLedgerEntries(base64EncodedKeys: [ledgerKey]) {
        case .success(let entries):
            response = entries
        case .failure(let error):
            throw SmartAccountTransactionException.submissionFailed(
                reason: "Failed to read the instance of \(contractId) to select its auth digest scheme: \(rpcErrorMessage(error))",
                cause: error
            )
        }

        // why: validate before any widening or addition, so a negative or oversized value
        // from the RPC never reaches the expiration arithmetic.
        guard let latestLedger = UInt32(exactly: response.latestLedger) else {
            throw SmartAccountTransactionException.simulationFailed(
                reason: "Latest ledger \(response.latestLedger) of the instance read of \(contractId) is not a UInt32 ledger sequence"
            )
        }

        guard let entry = response.entries.first else {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Smart account \(contractId) has no contract instance entry, so its code cannot be checked before signing"
            )
        }

        let data: LedgerEntryDataXDR
        do {
            data = try LedgerEntryDataXDR(fromBase64: entry.xdr)
        } catch {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Failed to decode the instance entry of \(contractId) to read its code: \(SmartAccountException.messageOf(error) ?? "unknown")",
                cause: error
            )
        }
        guard let instance = data.contractData?.val.contractInstance else {
            let entryType = LedgerEntryType(rawValue: data.type())?.enumName() ?? String(data.type())
            throw SmartAccountTransactionException.signingFailed(
                reason: "The instance entry of \(contractId) is not a contract instance (\(entryType))"
            )
        }

        let scheme = try resolveAcceptedAuthDigestScheme(
            contractId: contractId,
            executable: instance.executable
        )
        return (scheme: scheme, latestLedger: latestLedger)
    }

    /// Returns the digest scheme of the code the smart account runs. Throws the code identity
    /// error when the executable is not a WASM hash or its hash is not accepted. Makes no
    /// request.
    func resolveAcceptedAuthDigestScheme(
        contractId: String,
        executable: ContractExecutableXDR?
    ) throws -> OZAuthDigestScheme {
        guard case .wasm(let wasmHash) = executable else {
            throw SmartAccountWalletException.codeNotAccepted(
                contractId: contractId,
                actualWasmHash: nil,
                acceptedWasmHashes: kit.config.acceptedWasmHashes
            )
        }
        let wasmHashHex = wasmHash.wrapped.base16EncodedString().lowercased()
        guard let scheme = kit.config.acceptedCodeSchemes[wasmHashHex] else {
            throw SmartAccountWalletException.codeNotAccepted(
                contractId: contractId,
                actualWasmHash: wasmHashHex,
                acceptedWasmHashes: kit.config.acceptedWasmHashes
            )
        }
        return scheme
    }

    /// Adds the configured signature expiration window to `latestLedger`.
    ///
    /// - Throws: `SmartAccountTransactionException.SimulationFailed` when the sum overflows
    ///   `UInt32`.
    private func signatureExpirationLedger(latestLedger: UInt32) throws -> UInt32 {
        // why: config validation guarantees the addend is >= 1; the sum is computed in
        // 64-bit arithmetic so a near-`UInt32.max` ledger cannot wrap silently.
        let expirationU64 = UInt64(latestLedger) + UInt64(kit.config.signatureExpirationLedgers)
        guard let expiration = UInt32(exactly: expirationU64) else {
            throw SmartAccountTransactionException.simulationFailed(
                reason: "Computed expirationLedger \(expirationU64) overflows UInt32"
            )
        }
        return expiration
    }

    /// Best-effort credential lookup that returns `nil` instead of throwing.
    func safeGetCredential(credentialId: String) async -> OZStoredCredential? {
        do {
            return try await kit.credentialManagerProtocol.getCredential(
                credentialId: credentialId
            )
        } catch {
            return nil
        }
    }

    /// Resolves the submission method given an optional forced override.
    ///
    /// Priority: forced override > relayer (when configured) > RPC.
    func resolveSubmissionMethod(forceMethod: OZSubmissionMethod?) -> OZSubmissionMethod {
        if let forceMethod = forceMethod {
            return forceMethod
        }
        return kit.relayerClient != nil ? .relayer : .rpc
    }

    /// Routes a host-function submission to the appropriate path: direct
    /// transaction submission when there are no selected signers, otherwise the
    /// multi-signer submission flow.
    func routeSubmission(
        hostFunction: HostFunctionXDR,
        selectedSigners: [OZSelectedSigner],
        forceMethod: OZSubmissionMethod?,
        resolveContextRuleIds: OZResolveContextRuleIds?,
        mutationIntent: OZMutationIntent
    ) async throws -> OZTransactionResult {
        if selectedSigners.isEmpty {
            return try await kit.transactionOperations.submitWithIntent(
                hostFunction: hostFunction,
                auth: [],
                forceMethod: forceMethod,
                resolveContextRuleIds: resolveContextRuleIds,
                mutationIntent: mutationIntent
            )
        }
        return try await kit.multiSignerManager.submitWithMultipleSignersWithIntent(
            hostFunction: hostFunction,
            selectedSigners: selectedSigners,
            forceMethod: forceMethod,
            resolveContextRuleIds: resolveContextRuleIds,
            mutationIntent: mutationIntent
        )
    }
}

/// The state one signing operation signs against, read by
/// ``OZManagerHelpers/prepareSigningOperation(contractId:authEntries:walletMutationHostFunction:)``
/// before any signer is asked.
struct OZSigningOperationState: Sendable {

    /// The digest scheme of the wallet's code, or `nil` when no auth entry belongs to the
    /// wallet and no instance read was made.
    let authDigestScheme: OZAuthDigestScheme?

    /// The ledger at which the signatures expire.
    let expirationLedger: UInt32

    /// The latest ledger the signing read reported; expired context rules are judged against it.
    let latestLedger: UInt32

    /// Whether the signing pipelines sign `entry` for the smart account `contractId`:
    /// `ADDRESS` or `ADDRESS_V2` credentials of its address.
    static func belongsTo(entry: SorobanAuthorizationEntryXDR, contractId: String) -> Bool {
        switch entry.credentials {
        case .address(let credentials), .addressV2(let credentials):
            return OZAddressStrKey.fromXdr(credentials.address) == contractId
        case .addressWithDelegates, .sourceAccount:
            return false
        }
    }
}
