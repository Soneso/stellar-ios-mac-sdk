//
//  AssembledTransaction.swift
//  stellarsdk
//
//  Created by Christian Rogobete on 06.05.25.
//  Copyright © 2025 Soneso. All rights reserved.
//

import Foundation

///
/// The main workhorse of `SorobanClient`. This class is used to wrap a
/// transaction-under-construction and provide high-level interfaces to the most
/// common workflows, while still providing access to low-level stellar-sdk
/// transaction manipulation.
///
/// Most of the time, you will not construct an `AssembledTransaction` directly,
/// but instead receive one as the return value of a `SorobanClient.buildInvokeMethodTx` method.
///
/// Let's look at examples of how to use `AssembledTransaction` for a variety of
/// use-cases:
///
/// #### 1. Simple read call
///
/// Since these only require simulation, you can get the `result` of the call
/// right after constructing your `AssembledTransaction`:
///
///  ```swift
///
/// let clientOptions = ClientOptions(sourceAccountKeyPair: sourceAccountKeyPair,
///                                   contractId: "C123…",
///                                   network: Network.testnet,
///                                   rpcUrl: "https://…")
///
/// let txOptions = AssembledTransactionOptions(clientOptions: clientOptions,
///                                             methodOptions: MethodOptions(),
///                                             method: "myReadMethod",
///                                             arguments: args)
/// let tx = try await AssembledTransaction.build(options: txOptions)
/// let result = try tx.getSimulationData().returnedValue
/// ```
///
///
/// While that looks pretty complicated, most of the time you will use this in
/// conjunction with `SorobanClient`, which simplifies it to:
///
/// ```swift
/// let result = try await client.invokeMethod(name: "myReadMethod", args: args)
/// ```
///
/// #### 2. Simple write call
///
/// For write calls that will be simulated and then sent to the network without
/// further manipulation, only one more step is needed:
///
/// ```swift
/// let tx = try await AssembledTransaction.build(options: txOptions)
/// let response = try await tx.signAndSend()
/// if response.status == GetTransactionResponse.STATUS_SUCCESS {
///     let result = response.resultValue
/// }
/// ```
///
/// If you are using it in conjunction with `SorobanClient`:
///
/// ```swift
/// let result = try await client.invokeMethod(name: "myWriteMethod", args: args)
/// ```
///
/// #### 3. More fine-grained control over transaction construction
///
/// If you need more control over the transaction before simulating it, you can
/// set various `MethodOptions` when constructing your
/// `AssembledTransaction`. With a `SorobanClient`,  this can be passed as an
/// argument when calling `invokeMethod` or `buildInvokeMethodTx` :
///
/// ```swift
/// let methodOptions = MethodOptions(fee: 10000,
///                                   timeoutInSeconds: 20,
///                                   simulate: false)
///
/// let tx = try await client.buildInvokeMethodTx(name: "myWriteMethod",
///                                               args: args,
///                                               methodOptions: methodOptions)
/// ```
///
/// Since we've skipped simulation, we can now edit the `raw` transaction builder and
/// then manually call `simulate`:
///
/// ```swift
/// let timeBounds = TimeBounds(minTime: opensAt, maxTime: closesAt)
/// tx.raw?.setPreconditions(preconditions: TransactionPreconditions(timeBounds: timeBounds))
/// try await tx.simulate()
/// ```
///
/// If you need to inspect the simulation later, you can access it with
/// `let data = try tx.getSimulationData()`
///
///  #### 4. Multi-auth workflows
///
///  Soroban, and Stellar in general, allows multiple parties to sign a
///  transaction.
///
///  Let's consider an Atomic Swap contract. Alice wants to give some of her Token
///  A tokens to Bob for some of his Token B tokens.
///
/// ```swift
///  let swapMethodName = "swap"
///  let amountA = SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 1000))
///  let minBForA = SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 4500))
///
///  let amountB = SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 5000))
///  let minAForB = SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 950))
///  let args:[SCValXDR] = [try SCValXDR.address(SCAddressXDR(accountId: aliceId)),
///                         try SCValXDR.address(SCAddressXDR(accountId: bobId)),
///                         try SCValXDR.address(SCAddressXDR(contractId: tokenAContractId)),
///                         try SCValXDR.address(SCAddressXDR(contractId: tokenBContractId)),
///                         amountA,
///                         minBForA,
///                         amountB,
///                         minAForB]
///
/// ```
///
/// Let's say Alice is also going to be the one signing the final transaction
/// envelope, meaning she is the invoker. So your app, she
/// simulates the `swap` call:
///
/// ```swift
/// let tx = try await atomicSwapClient.buildInvokeMethodTx(name: swapMethodName,
///                                                         args: args)
/// ```
/// But your app can't `signAndSend` this right away, because Bob needs to sign
/// it first. You can check this:
///
/// ```swift
/// let whoElseNeedsToSign = try tx.needsNonInvokerSigningBy()
/// ```
///
/// You can verify that `whoElseNeedsToSign` is an array of length `1`,
/// containing only Bob's public key.
///
/// If you have Bob's secret key, you can sign it right away with:
///
/// ```swift
/// let bobsKeyPair = try KeyPair(secretSeed: "S...")
/// try await tx.signAuthEntries(signerKeyPair: bobsKeyPair)
/// ```
/// But if you don't have Bob's private key, and e.g. need to send it to another server for signing,
/// you can provide a callback function for signing the auth entry:
///
/// ```swift
/// let bobPublicKeyKeypair = try KeyPair(accountId: bobsAccountId)
/// try await tx.signAuthEntries(signerKeyPair: bobPublicKeyKeypair, authorizeEntryCallback: { (entry, network) async throws in
///
///        // You can send it to some other server for signing by encoding it as a base64xdr string
///        let base64Entry = entry.xdrEncoded!
///        
///        // send for signing ...
///        // and on the other server you can decode it:
///        var entryToSign = try SorobanAuthorizationEntryXDR.init(fromBase64: base64Entry)
///        
///        // sign it
///        try entryToSign.sign(signer: bobsSecretKeyPair, network: network)
///        
///        // encode as a base64xdr string and send it back
///        let signedBase64Entry = entryToSign.xdrEncoded!
///
///        // here you can now decode it and return it
///        return try SorobanAuthorizationEntryXDR.init(fromBase64: signedBase64Entry)
/// })
/// ```
///
/// To see an even more complicated example, where Alice swaps with Bob but the
/// transaction is invoked by yet another party, check out in the SorobanClientTest.atomicSwapTest()
///
// @unchecked Sendable: Sequential workflow object (build -> simulate -> sign -> send). Single-owner, not shared across threads.
public final class AssembledTransaction: @unchecked Sendable {

    /// Unconstructed transaction envelope that can be modified before simulation.
    public var raw:Transaction?

    /// Whether the transaction has been signed by the source account.
    public var signed:Transaction?

    /// Soroban RPC simulation result containing resource costs, events, and return values.
    public var simulationResponse:SimulateTransactionResponse?

    private var simulationResult:SimulateHostFunctionResult?
    private let server:SorobanServer

    /// Built transaction ready for submission with simulation results and resource limits applied.
    public var tx:Transaction?

    /// Configuration options for transaction assembly including network, contract, and method parameters.
    public let options:AssembledTransactionOptions

    /// Whether this transaction is built for reading only, as `options.readOnly` states.
    private let readOnly:Bool

    /// Creates a new assembled transaction with specified configuration options.
    ///
    /// With `options.readOnly`, the transaction builds without loading the source account,
    /// on sequence number 0, and refuses to sign its envelope, to submit, and to restore.
    public init(options: AssembledTransactionOptions) {
        self.options = options
        self.readOnly = options.readOnly
        self.server = SorobanServer(endpoint: options.clientOptions.rpcUrl, urlSession: options.clientOptions.urlSession)
        self.server.enableLogging = options.enableServerLogging
    }

    /// Builds an assembled transaction for invoking a contract method with automatic simulation.
    ///
    /// The contract id must be a C... strkey or the 64 hexadecimal characters of the contract id.
    public static func build(options:AssembledTransactionOptions) async throws -> AssembledTransaction {

        let invokeContractHostFunction = try InvokeHostFunctionOperation.forInvokingContract(contractId: options.clientOptions.contractId, functionName: options.method, functionArguments: options.arguments ?? [])
        
        return try await AssembledTransaction.buildWithOp(operation: invokeContractHostFunction, options: options)
    }

    /// Builds an assembled transaction from a custom invoke host function operation.
    ///
    /// An operation that invokes a contract names a contract (C...) as its target; any other
    /// address kind throws `StellarSDKError.invalidArgument` before the source account is fetched.
    public static func buildWithOp(operation: InvokeHostFunctionOperation, options:AssembledTransactionOptions) async throws -> AssembledTransaction {
        if case .invokeContract(let args) = operation.hostFunction,
           let refusal = try ContractAddressGuard.contractIdRefusal(args.contractAddress.toStrKey(), subject: "The contract to invoke") {
            throw StellarSDKError.invalidArgument(message: refusal)
        }
        let aTx = AssembledTransaction(options: options)
        let sourceAccount = try await aTx.getSourceAccount()
        let timeBounds = TimeBounds(minTime: 0,
                                    maxTime: UInt64(Date().timeIntervalSince1970) + options.methodOptions.timeoutInSeconds)
        let preconditions = TransactionPreconditions(timeBounds:timeBounds)
        aTx.raw = try Transaction(sourceAccount: sourceAccount, operations: [operation], memo: nil, preconditions: preconditions, maxOperationFee: options.methodOptions.fee)
        if options.methodOptions.simulate {
            try await aTx.simulate()
        }

        return aTx
    }

    /// Simulates the transaction to calculate resource requirements and validate execution.
    ///
    /// The fee of `tx` becomes its inclusion fee plus the `minResourceFee` of the response. The
    /// inclusion fee is the fee `tx` has, less the `resourceFee` of the Soroban data it carries
    /// when the fee covers it, so a repeated call replaces the resource fee of the previous
    /// simulation. A fee set with `Transaction.setFee(fee:)` is the total fee: a resource fee it
    /// covers is taken off it. A failed simulation and a response without `minResourceFee` leave
    /// the fee as it is.
    ///
    /// A simulation error response without a restore preamble throws
    /// `AssembledTransactionError.simulationFailed` with "Simulation failed with error: " and the
    /// RPC's error text. When that text masks a contract error as `Error(Context, ...)` or
    /// `Error(Auth, ...)` and a diagnostic event reports the code, the message ends with
    /// " (contract error in diagnostic events: Error(Contract, #N), contract C...)";
    /// `AssembledTransactionError.reportedContractError` reads the code back. The response stays
    /// in `simulationResponse`.
    ///
    /// When `restore`, or `options.methodOptions.restore` if `restore` is nil, is true and the
    /// response carries a restore preamble, a restore transaction is signed and sent with
    /// `options.clientOptions.sourceAccountKeyPair`. After its success the transaction is rebuilt
    /// on the current sequence number of its own source account, with its operations, memo,
    /// preconditions, Soroban data and inclusion fee, and simulated again with the same `restore`
    /// decision. The rebuilt transaction carries that data with the `resourceFee` 0, so every
    /// further restore keeps the inclusion fee, and it is simulated again without its auth
    /// entries. `AssembledTransactionError.automaticRestoreFailed` is thrown
    /// when the restore transaction ends with a status other than success; other errors of the
    /// restore (transport, signing, simulation) propagate unchanged.
    ///
    /// A transaction built with `options.readOnly` never restores: where a restore would
    /// run, it throws `AssembledTransactionError.missingPrivateKey` naming the source account,
    /// before any further request.
    public func simulate(restore: Bool? = nil) async throws {
        if tx == nil {
            if raw == nil {
                throw AssembledTransactionError.notYetAssembled(message: "Transaction has not yet been assembled; call 'AssembledTransaction.build' first.")
            }
            tx = raw!
        }
        let shouldRestore = restore ?? options.methodOptions.restore
        simulationResult = nil
        let simRequest = SimulateTransactionRequest(transaction: tx!, useUpgradedAuth: options.methodOptions.useUpgradedAuth)
        let simulationResponseEnum = await server.simulateTransaction(simulateTxRequest: simRequest)
        switch simulationResponseEnum {
        case .success(let response):
            simulationResponse = response
            if let err =  response.error, response.restorePreamble == nil {
                throw AssembledTransactionError.simulationFailed(message: SimulationFailureMessage.compose(
                    prefix: SimulationFailureMessage.simulatePrefix,
                    hostError: err,
                    reported: response.reportedContractError()))
            }
        case .failure(let error):
            throw error
        }
        if shouldRestore, let restorePreamble = simulationResponse?.restorePreamble {
            if readOnly {
                throw readOnlyRefusal()
            }
            if options.clientOptions.sourceAccountKeyPair.privateKey == nil {
                throw AssembledTransactionError.missingPrivateKey(message: "Source account keypair has no private key, but needed for automatic restore.")
            }
            let result = try await restoreFootprint(restorePreamble: restorePreamble)
            if result.status == GetTransactionResponse.STATUS_SUCCESS {
                raw = try await rebuiltOnCurrentSequence(tx!)
                // simulate() assembles the transaction from raw only while tx is nil.
                tx = nil
                try await simulate(restore: shouldRestore)
                return
            }
            let resultXdr = result.resultXdr ?? "not available"
            throw AssembledTransactionError.automaticRestoreFailed(message: "Automatic restore failed! You set 'restore: true' but the attempted restore did not work. Status: \(result.status) , transaction result xdr: \(resultXdr)")
        }
        if let txData = simulationResponse?.transactionData, let transaction = tx {
            // Read before the data that carries the previous resource fee is replaced.
            let inclusionFee = AssembledTransaction.inclusionFee(of: transaction)
            transaction.setSorobanTransactionData(data: txData)
            if let sorobanAuth = simulationResponse?.sorobanAuth {
                transaction.setSorobanAuth(auth: sorobanAuth)
            }
            if let minResourceFee = simulationResponse?.minResourceFee {
                transaction.setFee(fee: inclusionFee + minResourceFee)
            }
        }
    }

    /// Restores expired contract state using the restore preamble from simulation.
    ///
    /// The fee of the restore transaction is `options.methodOptions.fee` plus the resource fee
    /// of its own simulation.
    ///
    /// - Throws: `AssembledTransactionError.missingPrivateKey` naming the source account,
    ///   before any request, when the transaction was built with `options.readOnly`: a
    ///   restore is signed and submitted by the source account.
    public func restoreFootprint(restorePreamble:RestorePreamble) async throws -> GetTransactionResponse {
        if readOnly {
            throw readOnlyRefusal()
        }
        let restoreTx = try await AssembledTransaction.buildFootprintRestoreTransaction(options: options, transactionData: restorePreamble.transactionData)
        return try await restoreTx.signAndSend()
    }

    /// Signs the transaction with source account and submits it to the network.
    ///
    /// - Throws: `AssembledTransactionError.missingPrivateKey` naming the source account,
    ///   before any request, when the transaction was built with `options.readOnly`, also
    ///   with `force` set, with a keypair given, and with `signed` set by hand. While `signed`
    ///   is nil, an unsimulated transaction and a read call without `force` throw their own
    ///   errors first, as in `sign(sourceAccountKeyPair:force:)`.
    public func signAndSend(sourceAccountKeyPair:KeyPair? = nil, force:Bool = false) async throws -> GetTransactionResponse {
        if signed == nil {
            try sign(sourceAccountKeyPair: sourceAccountKeyPair, force: force)
        }
        return try await send()
    }

    /// Signs the transaction envelope with the source account keypair.
    ///
    /// - Throws: `AssembledTransactionError.multipleSignersRequired` while an account address
    ///   that `needsNonInvokerSigningBy()` reports carries no signature.
    ///   `AssembledTransactionError.missingPrivateKey` naming the source account when the
    ///   transaction was built with `options.readOnly`, also with `force` set and with a
    ///   keypair given: such a transaction is never submitted, so its envelope is never
    ///   signed. An unsimulated transaction and a read call without `force` throw their own
    ///   errors first.
    public func sign(sourceAccountKeyPair:KeyPair? = nil, force:Bool = false) throws {
        if tx == nil {
            throw AssembledTransactionError.notYetSimulated(message: "Transaction has not yet been simulated")
        }
        
        let isReadCall = try isReadCall()
        if !force && isReadCall {
            throw AssembledTransactionError.isReadCall(message: "This is a read call. It requires no signature or sending. Use `force: true` to sign and send anyway.")
        }
        if readOnly {
            throw readOnlyRefusal()
        }
        let signerKp = sourceAccountKeyPair ?? options.clientOptions.sourceAccountKeyPair
        if signerKp.privateKey == nil {
            throw AssembledTransactionError.missingPrivateKey(message: "Source account keypair has no private key, but needed for signing.")
        }
        
        // Only unsigned accounts block; a contract's `__check_auth` decides what it needs.
        if try unsignedAuthNodeAddresses(includeAlreadySigned: false).contains(where: { $0.accountId != nil }) {
            throw AssembledTransactionError.multipleSignersRequired(message: "Transaction requires signatures from multiple signers. See `needsNonInvokerSigningBy` for details.")
        }

        // clone tx
        guard let transaction = tx else {
            throw AssembledTransactionError.notYetSimulated(message: "Transaction has not yet been simulated")
        }
        let envelopeXdr = try transaction.encodedEnvelope()
        let clonedTx = try Transaction(envelopeXdr: envelopeXdr)
        
        try clonedTx.sign(keyPair: signerKp, network: options.clientOptions.network)
        signed = clonedTx
    }
    
    /// Submits the signed transaction to the network and polls its status until completion.
    /// Returns the final transaction status including success/failure and return value.
    ///
    /// Polling ends when `options.methodOptions.timeoutInSeconds` has elapsed, status requests
    /// included; one last status request at the deadline can take up to three seconds. Failed
    /// status requests are retried until then.
    ///
    /// - Throws: `AssembledTransactionError.pollInterrupted` naming the last status request
    ///   error when the transaction has not completed by the deadline.
    ///   `AssembledTransactionError.missingPrivateKey` naming the source account, before any
    ///   request and before `signed` is read, when the transaction was built with
    ///   `options.readOnly`.
    public func send() async throws -> GetTransactionResponse {
        if readOnly {
            throw readOnlyRefusal()
        }
        guard let signedTx = signed else {
            throw AssembledTransactionError.notYetSigned(message: "The transaction has not yet been signed. Run `sign` first, or use `signAndSend` instead.")
        }
        
        let sendTxResponseEnum = await server.sendTransaction(transaction: signedTx)
        switch sendTxResponseEnum {
        case .success(let response):
            // A PENDING submission was accepted into the network's transaction
            // queue and a DUPLICATE one names a transaction already in that
            // queue, so both poll to the transaction's true outcome. Any other
            // status reports a submission the network did not queue, so polling
            // its hash cannot find a result.
            if response.status != SendTransactionResponse.STATUS_PENDING
                && response.status != SendTransactionResponse.STATUS_DUPLICATE {
                var message = "Send transaction failed with status: \(response.status)"
                if let errorResultXdr = response.errorResultXdr {
                    message += ", error transaction result xdr: \(errorResultXdr)"
                }
                if let diagnosticEvents = response.diagnosticEvents, !diagnosticEvents.isEmpty {
                    let encodedEvents = diagnosticEvents.compactMap { $0.xdrEncoded }
                    if !encodedEvents.isEmpty {
                        message += ", diagnostic events: \(encodedEvents.joined(separator: ", "))"
                    }
                }
                throw AssembledTransactionError.sendFailed(message: message)
            }
            return try await pollStatus(transactionId: response.transactionId)
        case .failure(let error):
            throw error
        }

    }

    /// Returns the addresses of every node that carries no signature
    /// (`SorobanAuthorizationEntryXDR.carriesSignature(_:)`), across all authorization entries.
    ///
    /// **All three credential arms are supported** (`ADDRESS`, `ADDRESS_V2`,
    /// `ADDRESS_WITH_DELEGATES`). For `WITH_DELEGATES` entries, the top-level node and every
    /// delegate node (depth-first) are reported individually; an unsigned top level is
    /// reported whatever its delegate nodes carry.
    ///
    /// `sign()` and `signAndSend()` throw `AssembledTransactionError.multipleSignersRequired`
    /// while a reported node is an account address. Contract addresses never block them,
    /// because the contract's `__check_auth` decides which signatures it needs.
    ///
    /// `.sourceAccount` entries are ignored (they carry no explicit signer address).
    ///
    /// - Parameter includeAlreadySigned: When `true`, also includes the nodes that carry a
    ///   signature. Defaults to `false`.
    public func needsNonInvokerSigningBy(includeAlreadySigned: Bool = false) throws -> [String] {
        return try unsignedAuthNodeAddresses(includeAlreadySigned: includeAlreadySigned)
            .compactMap { $0.accountId ?? $0.contractId }
    }

    /// The address of every node that carries no signature, or of every node when
    /// `includeAlreadySigned` is true: entry by entry, each top-level node before its
    /// delegate nodes, which follow depth-first.
    private func unsignedAuthNodeAddresses(includeAlreadySigned: Bool) throws -> [SCAddressXDR] {
        guard let transaction = tx else {
            throw AssembledTransactionError.notYetSimulated(message: "Transaction has not yet been simulated")
        }
        let ops = transaction.operations
        if ops.isEmpty {
            throw AssembledTransactionError.unexpectedTxType(message: "Unexpected Transaction type; no operations found.")
        }
        var needed: [SCAddressXDR] = []
        guard let invokeHostFuncOp = ops.first as? InvokeHostFunctionOperation else {
            return needed
        }
        let authEntries = invokeHostFuncOp.auth
        for entry in authEntries {
            switch entry.credentials {
            case .sourceAccount:
                // Source-account entries do not carry an explicit signer address.
                break
            case .address(let creds), .addressV2(let creds):
                if includeAlreadySigned || !SorobanAuthorizationEntryXDR.carriesSignature(creds.signature) {
                    needed.append(creds.address)
                }
            case .addressWithDelegates(let withDelegates):
                let creds = withDelegates.addressCredentials
                if includeAlreadySigned || !SorobanAuthorizationEntryXDR.carriesSignature(creds.signature) {
                    needed.append(creds.address)
                }
                // Delegate nodes: depth-first.
                try collectUnsignedDelegates(nodes: withDelegates.delegates, into: &needed, includeAlreadySigned: includeAlreadySigned)
            }
        }
        return needed
    }

    /// Recursively collects the addresses of the delegate nodes that carry no signature (or
    /// of all, when `includeAlreadySigned` is true) into `result`.
    ///
    /// - Throws: `StellarSDKError.invalidArgument` when nesting exceeds 128 levels.
    private func collectUnsignedDelegates(
        nodes: [SorobanDelegateSignatureXDR],
        into result: inout [SCAddressXDR],
        includeAlreadySigned: Bool,
        depth: Int = 0
    ) throws {
        guard depth <= 128 else {
            throw StellarSDKError.invalidArgument(
                message: "Delegate tree nesting exceeds the maximum allowed depth (128)"
            )
        }
        for node in nodes {
            if includeAlreadySigned || !SorobanAuthorizationEntryXDR.carriesSignature(node.signature) {
                result.append(node.address)
            }
            try collectUnsignedDelegates(nodes: node.nestedDelegates, into: &result, includeAlreadySigned: includeAlreadySigned, depth: depth + 1)
        }
    }
    
    /// Determines if this is a read-only call requiring no signatures or network submission.
    /// Returns true if the call has no auth entries and writes no ledger data.
    public func isReadCall() throws -> Bool {
        let res = try getSimulationData()
        let authsCount = res.auth != nil ? res.auth!.count : 0
        let writeLength = res.transactionData.resources.footprint.readWrite.count
        return authsCount == 0 && writeLength == 0
    }
    
    /// Retrieves parsed simulation data including auth entries and return value.
    /// Throws if transaction has not been simulated or simulation failed.
    ///
    /// A failed simulation throws `AssembledTransactionError.simulationFailed` with
    /// "Transaction simulation failed. Error: " and the RPC's error text, followed by the
    /// contract error suffix `simulate()` describes, or with "Transaction simulation failed"
    /// when the response has neither an error nor transaction data.
    public func getSimulationData() throws -> SimulateHostFunctionResult {
        if simulationResult != nil {
            return simulationResult!
        }
        guard let simResponse = simulationResponse else {
            throw AssembledTransactionError.notYetSimulated(message: "Transaction has not yet been simulated")
        }
        
        if simResponse.error != nil || simResponse.transactionData == nil {
            if let err = simResponse.error {
                throw AssembledTransactionError.simulationFailed(message: SimulationFailureMessage.compose(
                    prefix: SimulationFailureMessage.simulationDataPrefix,
                    hostError: err,
                    reported: simResponse.reportedContractError()))
            }
            throw AssembledTransactionError.simulationFailed(message: "Transaction simulation failed")
        }
        
        if simResponse.restorePreamble != nil {
            throw AssembledTransactionError.restoreNeeded(message: "You need to restore some contract state before you can invoke this method. You can set `restore` to true in the options in order to automatically restore the contract state when needed.")
        }
        
        var resultValue = SCValXDR.void
        if let results = simResponse.results, results.count > 0, let val = results.first?.value {
            resultValue = val
        }
        simulationResult = SimulateHostFunctionResult(transactionData: simResponse.transactionData!, returnedValue: resultValue, auth: simResponse.sorobanAuth)
        
        return simulationResult!
    }

    /// Signs authorization entries for multi-party transactions using a keypair or callback.
    ///
    /// Handles all three credential arms (`ADDRESS`, `ADDRESS_V2`, `ADDRESS_WITH_DELEGATES`).
    /// The credential arm is preserved on write-back; no arm coercion is performed.
    ///
    /// **Delegate routing**: For `WITH_DELEGATES` entries the signer address is matched
    /// against the top-level address AND every delegate node (depth-first) via the
    /// `forAddress` routing in `SorobanAuthorizationEntryXDR.sign`. When the signer matches
    /// a delegate node, the signature lands in that node; the top-level is left untouched
    /// unless the signer's address also matches the top-level.
    ///
    /// **Skipping policy**: `.sourceAccount` entries are skipped silently; they are
    /// authorized by the transaction-envelope signer, not by auth-entry signing. An entry
    /// whose top-level address and delegate tree both differ from the signer is also silently
    /// skipped (multi-party transactions carry entries for different signers).
    ///
    /// **Expiration**: every signature on an entry commits to the entry's single stored
    /// `signatureExpirationLedger`. While any node of a matching entry carries a signature,
    /// the stored value is kept, and a `validUntilLedgerSeq` that differs from it throws
    /// `StellarSDKError.invalidArgument`. Otherwise the entry gets `validUntilLedgerSeq`,
    /// or the latest ledger + 100 when it is `nil`; the latest ledger is fetched at most
    /// once per call, and only when an entry needs it.
    /// `SorobanAuthorizationEntryXDR.carriesSignature(_:)` decides whether a node carries one.
    ///
    /// The transaction's auth entries are replaced only after every matching entry is
    /// signed; on any error the transaction keeps the entries it had.
    ///
    /// An entry whose credential address is a muxed account (M...) or muxed contract (W...)
    /// address throws `StellarSDKError.invalidArgument` before any entry is stamped or handed
    /// to `authorizeEntryCallback`.
    public func signAuthEntries(signerKeyPair: KeyPair, authorizeEntryCallback: ((_ entry: SorobanAuthorizationEntryXDR, _ network: Network) async throws -> SorobanAuthorizationEntryXDR)? = nil, validUntilLedgerSeq: UInt32? = nil) async throws {
        let signerAddress = signerKeyPair.accountId

        guard let transaction = tx else {
            throw AssembledTransactionError.notYetSimulated(message: "Transaction has not yet been simulated")
        }

        let ops = transaction.operations
        if ops.isEmpty {
            throw AssembledTransactionError.unexpectedTxType(message: "Unexpected Transaction type; no operations found.")
        }

        guard let invokeHostFuncOp = ops.first as? InvokeHostFunctionOperation else {
            throw AssembledTransactionError.unexpectedTxType(message: "Unexpected Transaction type; no invoke host function operations found.")
        }
        try requireUnmuxedCredentialAddresses(invokeHostFuncOp.auth)

        var defaultExpirationLedger: UInt32?
        var authEntries = invokeHostFuncOp.auth
        for i in 0..<authEntries.count {
            var entry = authEntries[i]

            // Source-account entries are authorized by the transaction envelope signer;
            // they carry no explicit address to match against.
            guard var creds = entry.credentials.addressCredentials else { continue }

            // A WITH_DELEGATES entry matches when the signer is the top-level address or any
            // delegate node; sign(forAddress:) then routes the signature into every matching
            // node, top-level or delegate, depth-first.
            let forAddress: String?
            if case .addressWithDelegates(let withDelegates) = entry.credentials {
                guard creds.address.accountId == signerAddress
                        || delegateTreeContainsAccountId(nodes: withDelegates.delegates, accountId: signerAddress)
                else { continue }
                forAddress = signerAddress
            } else {
                guard creds.address.accountId == signerAddress else { continue }
                forAddress = nil
            }

            let expirationLedger: UInt32
            if let resolved = try entry.signatureExpirationForNewSignature(requested: validUntilLedgerSeq) {
                expirationLedger = resolved
            } else if let cached = defaultExpirationLedger {
                expirationLedger = cached
            } else {
                expirationLedger = try await latestLedgerSequence() + 100
                defaultExpirationLedger = expirationLedger
            }
            creds.signatureExpirationLedger = expirationLedger
            entry.credentials = try entry.credentials.withAddressCredentials(creds)

            if let callback = authorizeEntryCallback {
                authEntries[i] = try await callback(entry, options.clientOptions.network)
            } else {
                if signerKeyPair.privateKey == nil {
                    throw AssembledTransactionError.missingPrivateKey(message: "Signer keypair requires private key if no authorization callback provided")
                }
                try entry.sign(signer: signerKeyPair, network: options.clientOptions.network, forAddress: forAddress)
                authEntries[i] = entry
            }
        }

        guard let transaction = tx else {
            throw AssembledTransactionError.notYetSimulated(message: "Transaction has not yet been simulated")
        }
        transaction.setSorobanAuth(auth: authEntries)
    }

    /// Sequence of the latest ledger the RPC server reports.
    private func latestLedgerSequence() async throws -> UInt32 {
        switch await server.getLatestLedger() {
        case .success(let response):
            return response.sequence
        case .failure(let error):
            throw error
        }
    }

    /// Returns `true` when any node in the delegate tree has the given account ID.
    /// Returns `false` when nesting exceeds 128 levels (safe default: no match reported).
    private func delegateTreeContainsAccountId(nodes: [SorobanDelegateSignatureXDR], accountId: String, depth: Int = 0) -> Bool {
        guard depth <= 128 else { return false }
        for node in nodes {
            if node.address.accountId == accountId { return true }
            if delegateTreeContainsAccountId(nodes: node.nestedDelegates, accountId: accountId, depth: depth + 1) { return true }
        }
        return false
    }
    
    /// Polls the status of `transactionId` until it leaves NOT_FOUND or
    /// `options.methodOptions.timeoutInSeconds` has elapsed since the poll started.
    ///
    /// The elapsed time includes the status requests. Each request is bounded by the remaining
    /// time; the last one, made at the deadline, by the three second wait time. A failed request
    /// or an RPC error response is retried until the deadline, and the timeout error names the
    /// last one.
    private func pollStatus(transactionId:String) async throws -> GetTransactionResponse {
        let timeout = TimeInterval(options.methodOptions.timeoutInSeconds)
        let waitTime: TimeInterval = 3.0
        // CLOCK_MONOTONIC keeps counting while the device sleeps, like the transaction's time bounds.
        let start = clock_gettime_nsec_np(CLOCK_MONOTONIC)
        func remainingTime() -> TimeInterval {
            return timeout - Double(clock_gettime_nsec_np(CLOCK_MONOTONIC) - start) / Double(NSEC_PER_SEC)
        }
        var lastError: String? = nil
        while true {
            try Task.checkCancellation()
            var remaining = remainingTime()
            // The sleep clamped to the deadline is the last, also when it wakes before the deadline.
            var lastRequest = remaining <= waitTime
            // The zero is typed in these two comparisons; a bare literal 0 selects the BDouble operators of this module.
            if remaining > TimeInterval(0) {
                try await Task.sleep(nanoseconds: UInt64((lastRequest ? remaining : waitTime) * Double(NSEC_PER_SEC)))
            }
            remaining = remainingTime()
            lastRequest = lastRequest || remaining <= TimeInterval(0)
            let bound = lastRequest ? waitTime : remaining
            let status = await transactionStatus(transactionId: transactionId, timeout: bound)
            // A cancelled caller ends the request race early; it gets CancellationError, not a timeout.
            try Task.checkCancellation()
            switch status {
            case .success(let response)?:
                if response.status != GetTransactionResponse.STATUS_NOT_FOUND {
                    return response
                }
            case .failure(.errorResponse(let rpcError))?:
                lastError = "RPC error code: \(rpcError.code), message: \(rpcError.message ?? "none")"
            case .failure(let error)?:
                lastError = "\(error)"
            case nil:
                lastError = "no response within \(String(format: "%.3f", bound)) seconds"
            }
            if lastRequest {
                break
            }
        }
        throw AssembledTransactionError.pollInterrupted(message: "Interrupted after waiting \(options.methodOptions.timeoutInSeconds) seconds (options->timeoutInSeconds) for the transaction \(transactionId) to complete." + (lastError.map { " Last status request error: \($0)" } ?? ""))
    }

    /// Requests the status of `transactionId`, or returns nil when no response has arrived after
    /// `timeout` seconds; the outstanding request is cancelled then.
    private func transactionStatus(transactionId: String, timeout: TimeInterval) async -> GetTransactionResponseEnum? {
        let server = self.server
        // The first child to finish wins: the request, or the timer with nil.
        return await withTaskGroup(of: GetTransactionResponseEnum?.self) { group in
            group.addTask {
                await server.getTransaction(transactionHash: transactionId)
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: AssembledTransaction.statusTimerNanoseconds(for: timeout))
                return nil
            }
            defer { group.cancelAll() }
            return await group.next() ?? nil
        }
    }

    /// The nanoseconds the status request timer sleeps for `timeout` seconds: 0 when `timeout` is not
    /// positive, `timeout` in nanoseconds rounded down, and at most 2^62 nanoseconds, about 146 years.
    static func statusTimerNanoseconds(for timeout: TimeInterval) -> UInt64 {
        // Task.sleep(nanoseconds:) takes a UInt64, and the OS runtimes before macOS 26 and iOS 26 read a
        // count of 2^63 or more as a negative delay and return at once. 2^62 is exact as a Double.
        let cap: UInt64 = 1 << 62
        // The zero is typed for the reason given in pollStatus.
        guard timeout > TimeInterval(0) else {
            return 0
        }
        return UInt64(min(timeout * Double(NSEC_PER_SEC), Double(cap)))
    }
    
    private static func buildFootprintRestoreTransaction(options:AssembledTransactionOptions, transactionData:SorobanTransactionDataXDR) async throws -> AssembledTransaction {
        let restoreTx = AssembledTransaction(options: options)
        let restoreOp = RestoreFootprintOperation()
        let sourceAccount = try await restoreTx.getSourceAccount()
        let timeBounds = TimeBounds(minTime: 0,
                                    maxTime: UInt64(Date().timeIntervalSince1970) + restoreTx.options.methodOptions.timeoutInSeconds)
        let preconditions = TransactionPreconditions(timeBounds:timeBounds)
        restoreTx.raw = try Transaction(sourceAccount: sourceAccount, operations: [restoreOp], memo: nil, preconditions: preconditions, maxOperationFee: options.methodOptions.fee)
        restoreTx.tx = restoreTx.raw
        guard let transaction = restoreTx.tx else {
            throw AssembledTransactionError.notYetSimulated(message: "Failed to build restore transaction")
        }
        // The fee holds no resource fee yet; the simulation reads only the footprint of the data.
        var data = transactionData
        data.resourceFee = 0
        transaction.setSorobanTransactionData(data: data)
        try await restoreTx.simulate(restore: false)
        return restoreTx
    }
    
    /// The fee of `transaction` less the `resourceFee` of the Soroban data it carries when the fee
    /// covers it, otherwise the whole fee.
    private static func inclusionFee(of transaction: Transaction) -> UInt32 {
        guard case .sorobanTransactionData(let data) = transaction.transactionXDR.ext,
              let resourceFee = UInt32(exactly: data.resourceFee), transaction.fee >= resourceFee else {
            return transaction.fee
        }
        return transaction.fee - resourceFee
    }

    /// `transaction` on the current sequence number of its source account, which keeps a muxed
    /// id, with copies of its operations and its memo, preconditions and Soroban data.
    ///
    /// The copy's fee is the inclusion fee of the transaction. With Soroban data, the copy carries
    /// that data with the `resourceFee` 0, and its invoke operations have no auth entries.
    private func rebuiltOnCurrentSequence(_ transaction: Transaction) async throws -> Transaction {
        let source = transaction.sourceAccount
        let account = try await getSourceAccount(accountId: source.keyPair.accountId)
        let rebuilt = try Transaction(
            sourceAccount: MuxedAccount(keyPair: account.keyPair, sequenceNumber: account.sequenceNumber, id: (source as? MuxedAccount)?.id),
            operations: try transaction.operations.map { try Operation.fromXDR(operationXDR: $0.toXDR()) },
            memo: transaction.memo,
            preconditions: transaction.preconditions)
        if case .sorobanTransactionData(var data) = transaction.transactionXDR.ext {
            // The simulation reads only the footprint of the carried data.
            data.resourceFee = 0
            rebuilt.setSorobanTransactionData(data: data)
            rebuilt.setSorobanAuth(auth: nil)
        }
        rebuilt.setFee(fee: AssembledTransaction.inclusionFee(of: transaction))
        return rebuilt
    }

    /// The error refusing to sign the envelope of, submit, or restore for a transaction built
    /// with `options.readOnly`.
    private func readOnlyRefusal() -> AssembledTransactionError {
        return .missingPrivateKey(message: "This transaction was built by a read-only client for source account \(options.clientOptions.sourceAccountKeyPair.accountId), which has no keypair to sign with; build it from a client opened with the submitting account's keypair")
    }

    /// The account the transaction is built on: loaded from the RPC server, or, for a
    /// transaction built with `options.readOnly`, the source account of the options on
    /// sequence number 0 without a request, because a simulation needs no account entry.
    private func getSourceAccount(accountId: String? = nil) async throws -> Account {
        if readOnly {
            return Account(keyPair: options.clientOptions.sourceAccountKeyPair, sequenceNumber: 0)
        }
        let accountResponseEnum = await server.getAccount(accountId: accountId ?? options.clientOptions.sourceAccountKeyPair.accountId)
        switch accountResponseEnum {
        case .success(let response):
            return response
        case .failure(let error):
            throw error
        }
    }
}
