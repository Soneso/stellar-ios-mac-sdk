//
//  OZPipelineFixtures.swift
//  stellarsdkUnitTests
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//
//  Reusable XDR fixture builders for the OZ smart-account pipeline tests.
//  Builds JSON-RPC envelopes (as `String` payloads ready to feed back to the
//  scriptable `MockSorobanServerScript`) carrying valid Base64-encoded XDR for
//  every shape the pipeline consumes: simulate / send / get-transaction /
//  get-account / get-contract-data / get-latest-ledger.
//
//  Each builder returns the JSON-RPC `result` payload as a Swift dictionary
//  the caller hands to the script via the existing setters. The XDR pieces are
//  produced with the SDK's own XDR types and serialised via `.xdrEncoded`, so
//  any change to the SDK's XDR encoding is reflected here without manual
//  byte-level edits.
//

import Foundation
import XCTest
@testable import stellarsdk

// ============================================================================
// OZPipelineFixtures
// ============================================================================

/// Reusable XDR fixture builders for the OZ smart-account pipeline tests.
///
/// Every builder returns either a Base64-encoded XDR string (for fields nested
/// inside a JSON-RPC payload) or a fully-formed `[String: Any]` dictionary
/// matching the JSON-RPC `result` payload that `SorobanServer` expects to
/// decode. Tests pass these dictionaries to the existing `MockSorobanServerScript`
/// setters (or extended setters added below) so the scripted-response transport
/// never has to construct XDR by hand at the call site.
enum OZPipelineFixtures {

    // ========================================================================
    // SorobanTransactionData / SorobanResources fixtures
    // ========================================================================

    /// Returns a minimal `SorobanTransactionDataXDR` Base64 string with empty
    /// footprint and zero resources. The pipeline only consumes
    /// `transactionData` as an opaque blob to attach to the rebuilt
    /// transaction; the network would reject it but the in-process pipeline
    /// never re-validates the contents.
    static func transactionDataBase64(resourceFee: Int64 = 0) -> String {
        let footprint = LedgerFootprintXDR(readOnly: [], readWrite: [])
        let resources = SorobanResourcesXDR(
            footprint: footprint,
            instructions: 0,
            diskReadBytes: 0,
            writeBytes: 0
        )
        let data = SorobanTransactionDataXDR(
            ext: .void,
            resources: resources,
            resourceFee: resourceFee
        )
        return data.xdrEncoded ?? ""
    }

    // ========================================================================
    // SorobanAuthorizationEntry fixtures
    // ========================================================================

    /// Builds an `Address`-credentials authorization entry whose credential
    /// address is the supplied contract id, with a `void` placeholder
    /// signature and the supplied nonce / expiration.
    ///
    /// Matches what Soroban simulation returns for unsigned auth entries: the
    /// OZ AuthPayload codec accepts `void` as an empty payload.
    static func addressCredentialsAuthEntry(
        contractAddress: String,
        targetContract: String? = nil,
        targetFn: String = "noop",
        nonce: Int64 = 0,
        expirationLedger: UInt32 = 0
    ) throws -> SorobanAuthorizationEntryXDR {
        let target = targetContract ?? contractAddress
        let invokeArgs = InvokeContractArgsXDR(
            contractAddress: try SCAddressXDR(contractId: target),
            functionName: targetFn,
            args: []
        )
        let function = SorobanAuthorizedFunctionXDR.contractFn(invokeArgs)
        let invocation = SorobanAuthorizedInvocationXDR(
            function: function,
            subInvocations: []
        )
        let credentials = SorobanAddressCredentialsXDR(
            address: try SCAddressXDR(contractId: contractAddress),
            nonce: nonce,
            signatureExpirationLedger: expirationLedger,
            signature: .void
        )
        return SorobanAuthorizationEntryXDR(
            credentials: .address(credentials),
            rootInvocation: invocation
        )
    }

    /// Builds a `SourceAccount`-credentials authorization entry whose root
    /// invocation calls `targetFn` on `targetContract`.
    ///
    /// Used for `fundWallet` conversion tests and relayer Mode 2 routing
    /// tests.
    static func sourceAccountAuthEntry(
        targetContract: String,
        targetFn: String = "noop"
    ) throws -> SorobanAuthorizationEntryXDR {
        let invokeArgs = InvokeContractArgsXDR(
            contractAddress: try SCAddressXDR(contractId: targetContract),
            functionName: targetFn,
            args: []
        )
        let function = SorobanAuthorizedFunctionXDR.contractFn(invokeArgs)
        let invocation = SorobanAuthorizedInvocationXDR(
            function: function,
            subInvocations: []
        )
        return SorobanAuthorizationEntryXDR(
            credentials: .sourceAccount,
            rootInvocation: invocation
        )
    }

    /// Returns the Base64 XDR of an authorization entry. Convenience wrapper
    /// over `XDREncodable.xdrEncoded`.
    static func authEntryBase64(_ entry: SorobanAuthorizationEntryXDR) -> String {
        return entry.xdrEncoded ?? ""
    }

    // ========================================================================
    // simulateTransaction JSON-RPC payload builders
    // ========================================================================

    /// Returns a successful `simulateTransaction` JSON-RPC `result` payload.
    ///
    /// - `latestLedger`: latest-ledger sequence reported alongside the result.
    /// - `minResourceFee`: optional resource-fee suggestion (UInt32 stringified
    ///   in the wire format).
    /// - `transactionData`: optional Base64 SorobanTransactionData; when nil
    ///   a fresh empty-footprint blob is generated.
    /// - `authEntries`: optional list of auth-entry XDR shapes that the
    ///   builder serialises to Base64.
    /// - `resultXdr`: optional Base64 ScVal returned as the host-function
    ///   result (defaults to a void ScVal so the pipeline can parse it).
    static func validSimulateTransactionResponse(
        latestLedger: Int = 1000,
        minResourceFee: UInt32? = 100_000,
        transactionData: String? = nil,
        authEntries: [SorobanAuthorizationEntryXDR] = [],
        resultXdr: String? = nil
    ) -> [String: Any] {
        var payload: [String: Any] = [
            "latestLedger": NSNumber(value: latestLedger)
        ]
        if let minResourceFee = minResourceFee {
            payload["minResourceFee"] = String(minResourceFee)
        }
        let txData = transactionData ?? transactionDataBase64()
        if !txData.isEmpty {
            payload["transactionData"] = txData
        }
        let auth = authEntries.compactMap { $0.xdrEncoded }
        let resultEntry: [String: Any] = [
            "auth": auth,
            "xdr": resultXdr ?? voidScValBase64()
        ]
        payload["results"] = [resultEntry]
        return payload
    }

    /// Returns an `error`-bearing `simulateTransaction` JSON-RPC `result`
    /// payload. The pipeline lifts this into
    /// `SmartAccountTransactionException.SimulationFailed`.
    static func simulateErrorResponse(
        latestLedger: Int = 1000,
        message: String
    ) -> [String: Any] {
        return [
            "latestLedger": NSNumber(value: latestLedger),
            "error": message
        ]
    }

    // ========================================================================
    // sendTransaction JSON-RPC payload builders
    // ========================================================================

    /// Returns a `sendTransaction` JSON-RPC `result` payload.
    ///
    /// - `status`: one of `SendTransactionResponse.STATUS_*`.
    /// - `hash`: transaction hash assigned at submission time.
    /// - `errorResultXdr`: optional Base64 result XDR for failure paths.
    static func validSendTransactionResponse(
        status: String,
        hash: String,
        errorResultXdr: String? = nil,
        latestLedger: Int = 1000
    ) -> [String: Any] {
        var payload: [String: Any] = [
            "hash": hash,
            "status": status,
            "latestLedger": NSNumber(value: latestLedger),
            "latestLedgerCloseTime": "0"
        ]
        if let xdr = errorResultXdr {
            payload["errorResultXdr"] = xdr
        }
        return payload
    }

    // ========================================================================
    // getTransaction JSON-RPC payload builders
    // ========================================================================

    /// Returns a `getTransaction` JSON-RPC `result` payload.
    ///
    /// - `status`: one of `GetTransactionResponse.STATUS_*`.
    /// - `ledger`: optional ledger sequence (present for SUCCESS and FAILED
    ///   statuses).
    /// - `envelopeXdr`: optional Base64 transaction envelope XDR.
    /// - `resultXdr`: optional Base64 transaction result XDR.
    /// - `resultMetaXdr`: optional Base64 transaction meta XDR.
    static func validGetTransactionResponse(
        status: String,
        ledger: Int? = nil,
        envelopeXdr: String? = nil,
        resultXdr: String? = nil,
        resultMetaXdr: String? = nil,
        latestLedger: Int = 1000
    ) -> [String: Any] {
        var payload: [String: Any] = [
            "status": status,
            "latestLedger": NSNumber(value: latestLedger),
            "latestLedgerCloseTime": "0",
            "oldestLedger": NSNumber(value: max(0, latestLedger - 100)),
            "oldestLedgerCloseTime": "0"
        ]
        if let ledger = ledger {
            payload["ledger"] = NSNumber(value: ledger)
        }
        if let envelope = envelopeXdr {
            payload["envelopeXdr"] = envelope
        }
        if let result = resultXdr {
            payload["resultXdr"] = result
        }
        if let meta = resultMetaXdr {
            payload["resultMetaXdr"] = meta
        }
        return payload
    }

    // ========================================================================
    // getLatestLedger JSON-RPC payload builders
    // ========================================================================

    /// Returns a `getLatestLedger` JSON-RPC `result` payload.
    static func validGetLatestLedgerResponse(
        sequence: Int,
        id: String = "mock-ledger",
        protocolVersion: Int = 22
    ) -> [String: Any] {
        return [
            "id": id,
            "protocolVersion": NSNumber(value: protocolVersion),
            "sequence": NSNumber(value: sequence)
        ]
    }

    // ========================================================================
    // getLedgerEntries JSON-RPC payload builders (account / contract data)
    // ========================================================================

    /// Returns a `getLedgerEntries` JSON-RPC `result` payload carrying a
    /// single Account ledger entry for the supplied account id with the
    /// supplied sequence number.
    ///
    /// `SorobanServer.getAccount` consumes this shape: it parses the first
    /// entry's `xdr` field as `LedgerEntryDataXDR.account`, and constructs a
    /// `KeyPair` from `accountID` plus `sequenceNumber`.
    static func validGetAccountResponse(
        accountId: String,
        sequence: Int64,
        balance: Int64 = 100_000_000,
        latestLedger: Int = 1000,
        lastModifiedLedgerSeq: Int = 1000
    ) -> [String: Any]? {
        guard let publicKey = try? PublicKey(accountId: accountId) else {
            return nil
        }
        let accountEntry = AccountEntryXDR(
            accountID: publicKey,
            balance: balance,
            sequenceNumber: sequence,
            numSubEntries: 0,
            inflationDest: nil,
            flags: 0,
            homeDomain: "",
            thresholds: WrappedData4(Data([0, 0, 0, 0])),
            signers: [],
            ext: .void
        )
        let entryData = LedgerEntryDataXDR.account(accountEntry)
        guard let xdrBase64 = entryData.xdrEncoded else {
            return nil
        }
        let key = LedgerKeyXDR.account(LedgerKeyAccountXDR(accountID: publicKey))
        let keyBase64 = key.xdrEncoded ?? ""

        let entry: [String: Any] = [
            "key": keyBase64,
            "xdr": xdrBase64,
            "lastModifiedLedgerSeq": NSNumber(value: lastModifiedLedgerSeq)
        ]
        return [
            "latestLedger": NSNumber(value: latestLedger),
            "entries": [entry]
        ]
    }

    /// Returns a `getLedgerEntries` JSON-RPC `result` payload carrying a
    /// single ContractData ledger entry.
    ///
    /// Used by `connectWallet`'s end-of-cascade verify path: the SDK calls
    /// `getContractData` which underneath issues `getLedgerEntries` for the
    /// `LedgerKeyContractInstance` key.
    static func validGetContractDataResponse(
        contractId: String,
        keyXdr: SCValXDR? = nil,
        valueXdr: SCValXDR? = nil,
        durability: ContractDataDurability = .persistent,
        latestLedger: Int = 1000,
        lastModifiedLedgerSeq: Int = 1000
    ) throws -> [String: Any]? {
        let contractAddress = try SCAddressXDR(contractId: contractId)
        let key = keyXdr ?? .ledgerKeyContractInstance
        let value = valueXdr ?? .void

        let contractDataEntry = ContractDataEntryXDR(
            ext: .void,
            contract: contractAddress,
            key: key,
            durability: durability,
            val: value
        )
        let entryData = LedgerEntryDataXDR.contractData(contractDataEntry)
        guard let xdrBase64 = entryData.xdrEncoded else {
            return nil
        }
        let ledgerKey = LedgerKeyXDR.contractData(
            LedgerKeyContractDataXDR(
                contract: contractAddress,
                key: key,
                durability: durability
            )
        )
        let keyBase64 = ledgerKey.xdrEncoded ?? ""

        let entry: [String: Any] = [
            "key": keyBase64,
            "xdr": xdrBase64,
            "lastModifiedLedgerSeq": NSNumber(value: lastModifiedLedgerSeq)
        ]
        return [
            "latestLedger": NSNumber(value: latestLedger),
            "entries": [entry]
        ]
    }

    /// Returns a `getLedgerEntries` JSON-RPC `result` payload with an empty
    /// `entries` array. Causes `getAccount` / `getContractData` to surface the
    /// "could not find" failure path the production code maps to typed
    /// exceptions.
    static func emptyGetLedgerEntriesResponse(latestLedger: Int = 1000) -> [String: Any] {
        return [
            "latestLedger": NSNumber(value: latestLedger),
            "entries": [[String: Any]]()
        ]
    }

    // ========================================================================
    // Internal helpers
    // ========================================================================

    /// Returns the Base64 XDR of `SCValXDR.void` — a stable placeholder for
    /// host-function result payloads in tests that do not exercise the result
    /// value.
    private static func voidScValBase64() -> String {
        return SCValXDR.void.xdrEncoded ?? ""
    }
}

// ============================================================================
// MockSorobanServerScript convenience extensions
// ============================================================================
//
// The base script (in `MockSorobanServer.swift`) provides primitive
// `enqueueSimulateSuccess`, `setSendSuccess`, etc. methods that build the
// JSON-RPC payload by hand. The extensions below thread the
// `OZPipelineFixtures` builders through those primitives so test cases can
// say `script.enqueueSimulate(authEntries: [...])` and have the entire
// XDR / JSON envelope generated for them.

extension MockSorobanServerScript {

    /// Enqueues a simulate-transaction success response built via the
    /// fixture library.
    ///
    /// - Parameters:
    ///   - authEntries: Auth-entry XDR shapes serialised into the response.
    ///   - minResourceFee: Optional resource-fee suggestion.
    ///   - latestLedger: Latest-ledger sequence reported alongside the result.
    ///   - transactionData: Optional Base64 SorobanTransactionData; defaults
    ///     to a fresh empty-footprint blob.
    ///   - resultXdr: Optional Base64 host-function result.
    func enqueueSimulate(
        authEntries: [SorobanAuthorizationEntryXDR] = [],
        minResourceFee: UInt32? = 100_000,
        latestLedger: Int = 1000,
        transactionData: String? = nil,
        resultXdr: String? = nil
    ) {
        let payload = OZPipelineFixtures.validSimulateTransactionResponse(
            latestLedger: latestLedger,
            minResourceFee: minResourceFee,
            transactionData: transactionData,
            authEntries: authEntries,
            resultXdr: resultXdr
        )
        ingestSimulateResponse(payload: payload)
    }

    /// Enqueues a `getTransaction` response built via the fixture library.
    func enqueueGetTransactionResponse(
        status: String,
        ledger: Int? = nil,
        envelopeXdr: String? = nil,
        resultXdr: String? = nil,
        resultMetaXdr: String? = nil,
        latestLedger: Int = 1000
    ) {
        let payload = OZPipelineFixtures.validGetTransactionResponse(
            status: status,
            ledger: ledger,
            envelopeXdr: envelopeXdr,
            resultXdr: resultXdr,
            resultMetaXdr: resultMetaXdr,
            latestLedger: latestLedger
        )
        ingestGetTransactionResponse(payload: payload)
    }

    /// Configures the deployer-account `getLedgerEntries` response so
    /// `getAccount(deployerAccountId)` succeeds with the supplied sequence
    /// number.
    func setGetAccountResponse(
        accountId: String,
        sequence: Int64,
        balance: Int64 = 100_000_000,
        latestLedger: Int = 1000
    ) {
        guard let payload = OZPipelineFixtures.validGetAccountResponse(
            accountId: accountId,
            sequence: sequence,
            balance: balance,
            latestLedger: latestLedger
        ) else {
            return
        }
        ingestGetLedgerEntriesResponse(payload: payload)
    }

    /// Configures a `getLedgerEntries` response for the supplied contract
    /// instance ledger entry. Used by `connectWallet`'s end-of-cascade verify.
    func setGetContractDataResponse(
        contractId: String,
        keyXdr: SCValXDR? = nil,
        valueXdr: SCValXDR? = nil,
        durability: ContractDataDurability = .persistent,
        latestLedger: Int = 1000
    ) throws {
        let resolvedValue = valueXdr
            ?? .contractInstance(SCContractInstanceXDR(executable: OZAuthDigestWasm.defaultLegacy))
        guard let payload = try OZPipelineFixtures.validGetContractDataResponse(
            contractId: contractId,
            keyXdr: keyXdr,
            valueXdr: resolvedValue,
            durability: durability,
            latestLedger: latestLedger
        ) else {
            return
        }
        ingestGetLedgerEntriesResponse(payload: payload)
    }

    /// Configures an empty `getLedgerEntries` response.
    func setEmptyGetLedgerEntriesResponse(latestLedger: Int = 1000) {
        let payload = OZPipelineFixtures.emptyGetLedgerEntriesResponse(
            latestLedger: latestLedger
        )
        ingestGetLedgerEntriesResponse(payload: payload)
    }

    /// Answers the next simulation, a context rule read, with rule `id`: a Default rule that
    /// holds `signers` and is valid until `validUntil`, read at `latestLedger`.
    func enqueueContextRule(
        id: UInt32 = 0, signers: [OZExternalSigner], validUntil: SCValXDR = .void, latestLedger: Int = 1000
    ) throws {
        let rule = SCValXDR.map([
            SCMapEntryXDR(key: .symbol("context_type"), val: .vec([.symbol("Default")])),
            SCMapEntryXDR(key: .symbol("id"), val: .u32(id)),
            SCMapEntryXDR(key: .symbol("name"), val: .string("")),
            SCMapEntryXDR(key: .symbol("policies"), val: .vec([])),
            SCMapEntryXDR(key: .symbol("signers"), val: .vec(try signers.map { try $0.toScVal() })),
            SCMapEntryXDR(key: .symbol("valid_until"), val: validUntil)
        ])
        enqueueSimulate(latestLedger: latestLedger, resultXdr: rule.xdrEncoded)
    }

    /// Answers the next simulation, the verifier's check of an assertion, with `verified`.
    func enqueueVerifierAnswer(_ verified: Bool) {
        enqueueSimulate(resultXdr: SCValXDR.bool(verified).xdrEncoded)
    }

    /// Answers the instance read of `contractId` with no entry: no contract lives there.
    func setNoContract(contractId: String, latestLedger: Int = 1000) throws {
        setGetLedgerEntriesResponse(
            forKey: try OZTransactionOperations.contractInstanceLedgerKey(contractId: contractId),
            payload: OZPipelineFixtures.emptyGetLedgerEntriesResponse(latestLedger: latestLedger)
        )
    }

    /// Answers the read of the wallet's code: the persistent instance entry of
    /// `contractId`, running `executable`, reported at `latestLedger`. Other
    /// `getLedgerEntries` reads keep their scripted responses.
    func setWalletInstanceResponse(
        contractId: String,
        executable: ContractExecutableXDR = OZAuthDigestWasm.defaultLegacy,
        latestLedger: Int = 1000
    ) throws {
        guard let payload = try OZPipelineFixtures.validGetContractDataResponse(
            contractId: contractId,
            valueXdr: .contractInstance(SCContractInstanceXDR(executable: executable)),
            latestLedger: latestLedger
        ) else {
            throw StellarSDKError.encodingError(message: "contract instance entry did not encode")
        }
        setGetLedgerEntriesResponse(
            forKey: try OZTransactionOperations.contractInstanceLedgerKey(contractId: contractId),
            payload: payload
        )
    }

    /// Answers the read of the wallet's code: the instance key of `contractId`
    /// returns the base64 entry XDR `rawEntryXdr` as given, reported at
    /// `latestLedger`. Other `getLedgerEntries` reads keep their scripted responses.
    func setWalletInstanceResponse(
        contractId: String,
        rawEntryXdr: String,
        latestLedger: Int = 1000
    ) throws {
        let key = try OZTransactionOperations.contractInstanceLedgerKey(contractId: contractId)
        setGetLedgerEntriesResponse(
            forKey: key,
            payload: [
                "latestLedger": NSNumber(value: latestLedger),
                "entries": [[
                    "key": key,
                    "xdr": rawEntryXdr,
                    "lastModifiedLedgerSeq": NSNumber(value: latestLedger)
                ]]
            ]
        )
    }

    /// Answers the wallet code read of `contractId` with `payload`, for
    /// responses other than a contract instance (no entry, another entry type,
    /// an out-of-range `latestLedger`).
    func setWalletInstanceRead(contractId: String, payload: [String: Any]) throws {
        setGetLedgerEntriesResponse(
            forKey: try OZTransactionOperations.contractInstanceLedgerKey(contractId: contractId),
            payload: payload
        )
    }

    /// Answers the wallet code read of `contractId` with a JSON-RPC error.
    func setWalletInstanceRpcError(contractId: String) throws {
        setGetLedgerEntriesError(
            forKey: try OZTransactionOperations.contractInstanceLedgerKey(contractId: contractId)
        )
    }

    /// The number of wallet code reads of `contractId`.
    func walletInstanceReadCount(contractId: String) throws -> Int {
        return getLedgerEntriesCallCount(
            forKey: try OZTransactionOperations.contractInstanceLedgerKey(contractId: contractId)
        )
    }
}

// ============================================================================
// Auth digest test support
// ============================================================================

/// The two stellar-accounts auth digests built from their definitions with raw
/// XDR types, so a pipeline test compares the digest a signer receives with a
/// value the SDK's digest code did not produce. The signature payload comes
/// from the caller.
enum OZIndependentAuthDigest {

    /// `AuthDigestPreimage` of stellar-accounts 0.8.0: a Map with the Symbol
    /// keys in name order.
    static func preimage(account: String, signaturePayload: Data, contextRuleIds: [UInt32]) throws -> SCValXDR {
        return .map([
            SCMapEntryXDR(key: .symbol("account"), val: .address(try SCAddressXDR(contractId: account))),
            SCMapEntryXDR(key: .symbol("context_rule_ids"), val: ruleIdsVec(contextRuleIds)),
            SCMapEntryXDR(key: .symbol("signature_payload"), val: .bytes(signaturePayload))
        ])
    }

    /// `SHA-256(XDR(AuthDigestPreimage))`, the stellar-accounts 0.8.0 digest.
    static func preimageDigest(account: String, signaturePayload: Data, contextRuleIds: [UInt32]) throws -> Data {
        return try xdr(preimage(account: account, signaturePayload: signaturePayload, contextRuleIds: contextRuleIds))
            .sha256Hash
    }

    /// `SHA-256(signature_payload ++ XDR(Vec<U32>))`, the stellar-accounts 0.7 digest.
    static func legacyDigest(signaturePayload: Data, contextRuleIds: [UInt32]) throws -> Data {
        return (signaturePayload + (try xdr(ruleIdsVec(contextRuleIds)))).sha256Hash
    }

    /// The XDR encoding of `value`.
    static func xdr(_ value: SCValXDR) throws -> Data {
        return Data(try XDREncoder.encode(value))
    }

    private static func ruleIdsVec(_ contextRuleIds: [UInt32]) -> SCValXDR {
        return .vec(contextRuleIds.map { SCValXDR.u32($0) })
    }
}

/// The WASM hashes the scheme tests script as the code a wallet runs.
enum OZAuthDigestWasm {

    /// The stellar-contracts 1e513890 build the built-in table maps to `legacyConcat`.
    static let defaultLegacyHex = "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a"

    /// The stellar-contracts 1e513890 build as an executable.
    static var defaultLegacy: ContractExecutableXDR {
        return .wasm(WrappedData32(try! Data(base16Encoded: defaultLegacyHex)))
    }

    /// The stellar-accounts 0.7.3 build the built-in table maps to `legacyConcat`.
    static let v073Hex = "203e2970d9fed24fb5fca2e0aeebb3c1e4648b76dd6601567178e6474c9fec6f"

    /// The stellar-accounts 0.7.3 build as an executable.
    static var v073: ContractExecutableXDR {
        return .wasm(WrappedData32(try! Data(base16Encoded: v073Hex)))
    }

    /// The stellar-accounts 0.8.0 build the built-in table maps to `preimageV1`.
    static let v080Hex = "c514d35ea67eaea9bfc1fb3327854c0c06111bc1ddebd4fe217c504c1004b9e1"

    /// The stellar-accounts 0.8.0 build as an executable.
    static var v080: ContractExecutableXDR {
        return .wasm(WrappedData32(try! Data(base16Encoded: v080Hex)))
    }

    /// An all-zero hash that no table maps.
    static let unmapped: ContractExecutableXDR = .wasm(WrappedData32(Data(count: 32)))
}

/// An Ed25519 adapter over a run-time key that records the digests it signs.
final class OZRecordingEd25519Adapter: OZExternalEd25519SignerAdapter, @unchecked Sendable {

    private let keyPair: KeyPair
    private let lock = NSLock()
    private var _digests: [Data] = []

    /// The raw 32-byte public key of the adapter's key.
    let publicKey: Data

    init() throws {
        keyPair = try KeyPair.generateRandomKeyPair()
        publicKey = Data(keyPair.publicKey.bytes)
    }

    /// Every digest the adapter signed, in call order.
    var digests: [Data] {
        lock.lock(); defer { lock.unlock() }
        return _digests
    }

    func canSignFor(verifierAddress: String, publicKey: Data) -> Bool {
        return publicKey == self.publicKey
    }

    func signAuthDigest(authDigest: Data, publicKey: Data) async throws -> Data {
        record(authDigest)
        return Data(keyPair.sign([UInt8](authDigest)))
    }

    private func record(_ digest: Data) {
        lock.lock(); defer { lock.unlock() }
        _digests.append(digest)
    }
}

/// A wallet adapter over a run-time key that records the preimages it signs.
final class OZRecordingWalletAdapter: OZExternalWalletAdapter, @unchecked Sendable {

    private let keyPair: KeyPair
    private let lock = NSLock()
    private var _preimages: [HashIDPreimageXDR] = []

    /// The `G…` address of the adapter's key.
    let address: String

    init() throws {
        keyPair = try KeyPair.generateRandomKeyPair()
        address = keyPair.accountId
    }

    /// Every preimage the adapter signed, in call order.
    var preimages: [HashIDPreimageXDR] {
        lock.lock(); defer { lock.unlock() }
        return _preimages
    }

    func canSignFor(address: String) -> Bool { return address == self.address }
    func connect() async throws -> OZConnectedWallet? { return nil }
    func disconnect() async throws {}
    func getConnectedWallets() -> [OZConnectedWallet] { return [] }

    func signAuthEntry(
        preimageXdr: String,
        options: OZSignAuthEntryOptions?
    ) async throws -> OZSignAuthEntryResult {
        guard let preimageBytes = Data(base64Encoded: preimageXdr) else {
            throw SmartAccountTransactionException.signingFailed(reason: "adapter received non-base64 preimage")
        }
        record(try XDRDecoder.decode(HashIDPreimageXDR.self, data: [UInt8](preimageBytes)))
        let signature = Data(keyPair.sign([UInt8](preimageBytes.sha256Hash)))
        return OZSignAuthEntryResult(signedAuthEntry: signature.base64EncodedString(), signerAddress: address)
    }

    private func record(_ preimage: HashIDPreimageXDR) {
        lock.lock(); defer { lock.unlock() }
        _preimages.append(preimage)
    }
}

/// A deployer signer for `address`, by default the address of `keyPair`, that records every
/// entry it receives. Without a `respond` override it returns the entry signed by `keyPair`
/// for testnet, the network of the pipeline fixtures.
final class OZRecordingDeployerSigner: OZDeployerSigner, @unchecked Sendable {

    let keyPair: KeyPair
    let address: String
    private let lock = NSLock()
    private var _calls: [String] = []
    private var _respond: (@Sendable (String) async throws -> String)?

    init(keyPair: KeyPair, address: String? = nil) {
        self.keyPair = keyPair
        self.address = address ?? keyPair.accountId
    }

    /// The base64 entry of every call, in call order.
    var calls: [String] {
        lock.lock(); defer { lock.unlock() }
        return _calls
    }

    /// Replaces the answer to the following calls; `nil` restores the entry signed by `keyPair`.
    var respond: (@Sendable (String) async throws -> String)? {
        get { lock.lock(); defer { lock.unlock() }; return _respond }
        set { lock.lock(); defer { lock.unlock() }; _respond = newValue }
    }

    /// The base64 entry `entryXdr` with one signature of each of `signers`, in that order, and
    /// with `expiration` as its signature expiration ledger when given.
    static func signed(_ entryXdr: String, by signers: [KeyPair], expiration: UInt32? = nil) throws -> String {
        var entry = try SorobanAuthorizationEntryXDR(fromBase64: entryXdr)
        for signer in signers {
            try entry.sign(signer: signer, network: .testnet, signatureExpirationLedger: expiration)
        }
        return Data(try XDREncoder.encode(entry)).base64EncodedString()
    }

    func signAuthEntry(entryXdr: String) async throws -> String {
        let respond: (@Sendable (String) async throws -> String)? = {
            lock.lock(); defer { lock.unlock() }
            _calls.append(entryXdr)
            return _respond
        }()
        if let respond {
            return try await respond(entryXdr)
        }
        return try OZRecordingDeployerSigner.signed(entryXdr, by: [keyPair])
    }
}

extension OZPipelineFixtures {

    /// An auth entry of the smart account `wallet` with `nonce` whose root invocation calls
    /// `functionName` with `args` on `target` (the wallet itself by default).
    static func walletCallAuthEntry(
        wallet: String,
        target: String? = nil,
        functionName: String,
        args: [SCValXDR],
        subInvocations: [SorobanAuthorizedInvocationXDR] = [],
        nonce: Int64 = 1
    ) throws -> SorobanAuthorizationEntryXDR {
        let invocation = SorobanAuthorizedInvocationXDR(
            function: .contractFn(
                InvokeContractArgsXDR(
                    contractAddress: try SCAddressXDR(contractId: target ?? wallet),
                    functionName: functionName,
                    args: args
                )
            ),
            subInvocations: subInvocations
        )
        let credentials = SorobanAddressCredentialsXDR(
            address: try SCAddressXDR(contractId: wallet),
            nonce: nonce,
            signatureExpirationLedger: 0,
            signature: .void
        )
        return SorobanAuthorizationEntryXDR(credentials: .address(credentials), rootInvocation: invocation)
    }

    /// An auth entry of the `G…` account `accountId` that a wallet adapter
    /// signs directly, calling `noop` on `target`.
    static func accountAuthEntry(accountId: String, target: String) throws -> SorobanAuthorizationEntryXDR {
        let invocation = SorobanAuthorizedInvocationXDR(
            function: .contractFn(
                InvokeContractArgsXDR(
                    contractAddress: try SCAddressXDR(contractId: target),
                    functionName: "noop",
                    args: []
                )
            ),
            subInvocations: []
        )
        let credentials = SorobanAddressCredentialsXDR(
            address: try SCAddressXDR(accountId: accountId),
            nonce: 2,
            signatureExpirationLedger: 0,
            signature: .void
        )
        return SorobanAuthorizationEntryXDR(credentials: .address(credentials), rootInvocation: invocation)
    }

    /// The raw `Signer::Delegated(address)` value as the contract stores it.
    static func rawDelegatedSigner(_ address: SCAddressXDR) -> SCValXDR {
        return .vec([.symbol("Delegated"), .address(address)])
    }

    /// The raw `Signer::External(verifier, key_data)` value as the contract stores it.
    static func rawExternalSigner(_ verifier: SCAddressXDR, keyData: Data) -> SCValXDR {
        return .vec([.symbol("External"), .address(verifier), .bytes(keyData)])
    }

    /// The `__check_auth` arguments of the root invocation of `preimage`, after
    /// asserting the call targets `wallet`.
    static func checkAuthArgs(
        _ preimage: HashIDPreimageXDR,
        wallet: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> [SCValXDR] {
        let invocation: SorobanAuthorizedInvocationXDR
        switch preimage {
        case .sorobanAuthorizationWithAddress(let body):
            invocation = body.invocation
        case .sorobanAuthorization(let body):
            invocation = body.invocation
        default:
            XCTFail("unexpected preimage \(preimage)", file: file, line: line)
            return []
        }
        guard case .contractFn(let call) = invocation.function else {
            XCTFail("the delegated entry must call a contract function", file: file, line: line)
            return []
        }
        XCTAssertEqual(call.functionNameString, "__check_auth", file: file, line: line)
        XCTAssertEqual(OZAddressStrKey.fromXdr(call.contractAddress), wallet, file: file, line: line)
        return call.args
    }
}

// ============================================================================
// Wallet mutation guard: refusal texts and assertion, submission routes
// ============================================================================

extension OZPipelineFixtures {

    static let genericMutationMessage =
        "Refusing a smart-account mutation on a generic signing path. Use the dedicated admin signing method."
    static let nestedOrMultipleMutationMessage =
        "Refusing nested or multiple smart-account mutations in one authorization tree."
    static let nonInvokeAdminHostFunctionMessage =
        "The admin authorization root does not match an invokeContract transaction."
    static let mismatchedAdminHostFunctionMessage =
        "The admin authorization root does not match the transaction host function."

    /// The refusal of the sign-only deployer that refusal texts name `name` as a transaction
    /// source; `sourceAccountAuth` when an entry has source-account credentials.
    static func signOnlyDeployerRefusal(_ name: String, sourceAccountAuth: Bool) -> String {
        let remedy = sourceAccountAuth
            ? "This call needs the deployer's source-account authorization, which a relayer cannot replace: set a `deployerKeypair` with its secret key."
            : "Configure a `relayerUrl` and submit through the relayer."
        return "Transaction submission failed: Refusing to source a transaction from \(name). It is sign-only: it may sign authorization entries, but must never be a transaction source or fee payer. \(remedy)"
    }

    /// The refusal of an envelope whose source account, the deployer `accountId`, does not exist.
    static func missingDeployerAccount(_ accountId: String) -> String {
        return "Transaction submission failed: The transaction's source account \(accountId) must exist on-chain. Fund this account. A call that does not need this account's authorization can go through a relayer instead."
    }

    /// The refusal of a single-passkey submission on a headless connection.
    static let headlessConnectionMessage = "Invalid input for selectedSigners: This kit is connected headlessly (no passkey); use the multi-signer pipeline with explicit selectedSigners for headless operations."

    /// A muxed contract address (`W…`).
    static let muxedContractStrKey = "WA3D5KRYM6CB7OWQ6TWYRR3Z4T7GNZLKERYNZGGA5SOAOPIFY6YQGAAAAAAAAAPCIA6IG"

    /// The auth entries of the first operation of the Base64 transaction envelope `envelopeXdr`.
    static func envelopeAuthEntries(_ envelopeXdr: String) throws -> [SorobanAuthorizationEntryXDR] {
        let operation = try Transaction(envelopeXdr: envelopeXdr).operations.first
        return try XCTUnwrap(operation as? InvokeHostFunctionOperation, "the envelope carries no InvokeHostFunction operation").auth
    }

    /// The auth entries of the transaction in a JSON-RPC `simulateTransaction` or
    /// `sendTransaction` request body.
    static func rpcRequestAuthEntries(_ body: Data?) throws -> [SorobanAuthorizationEntryXDR] {
        let params = try requestJson(body)["params"] as? [String: Any]
        return try envelopeAuthEntries(try XCTUnwrap(params?["transaction"] as? String, "the request carries no transaction"))
    }

    /// The envelope of the transaction in a JSON-RPC `simulateTransaction` or
    /// `sendTransaction` request body.
    static func rpcRequestEnvelope(_ body: Data?) throws -> TransactionEnvelopeXDR {
        let params = try requestJson(body)["params"] as? [String: Any]
        return try TransactionEnvelopeXDR(xdr: try XCTUnwrap(params?["transaction"] as? String, "the request carries no transaction"))
    }

    /// The Base64 `LedgerKeyXDR` of the account `accountId`.
    static func accountLedgerKey(_ accountId: String) throws -> String {
        return try XCTUnwrap(LedgerKeyXDR.account(LedgerKeyAccountXDR(accountID: try PublicKey(accountId: accountId))).xdrEncoded)
    }

    fileprivate static func requestJson(_ body: Data?) throws -> [String: Any] {
        let body = try XCTUnwrap(body, "no request was recorded")
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any], "the request body is no JSON object")
    }
}

extension XCTestCase {

    /// Runs `block` and asserts it throws `SmartAccountValidationException.InvalidInput`
    /// with code 7003 and the exact `expected` message.
    func assertInvalidInput(
        _ expected: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ block: () async throws -> Void
    ) async {
        do {
            try await block()
            XCTFail("expected SmartAccountValidationException.InvalidInput(\"\(expected)\")", file: file, line: line)
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertEqual(error.code, .invalidInput, file: file, line: line)
            XCTAssertEqual(error.code.code, 7003, file: file, line: line)
            XCTAssertEqual(error.message, expected, file: file, line: line)
        } catch {
            XCTFail("expected SmartAccountValidationException.InvalidInput, got \(error)", file: file, line: line)
        }
    }
}

/// The route on which the kit submits a signed transaction.
enum OZSubmissionRoute: CaseIterable {
    /// `sendTransaction` on the Soroban RPC.
    case rpc
    /// The relayer with the host function and the signed auth entries.
    case relayerHostFunction
    /// The relayer with the signed envelope, taken when an entry has source-account credentials.
    case relayerEnvelope
}

/// Routes the requests of one test: the relayer host to a recorder, Friendbot to success and
/// everything else to `script`, and reads back the auth entries the kit submitted on `route`.
final class OZSubmissionCapture {

    let route: OZSubmissionRoute
    /// The relayer client for the kit, `nil` on the RPC route.
    let relayer: OZRelayerClient?
    private var relayerBodies: [Data] = []

    init(route: OZSubmissionRoute, script: MockSorobanServerScript) throws {
        self.route = route
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        relayer = route == .rpc
            ? nil
            : try OZRelayerClient(relayerUrl: "https://relayer.example.com", urlSession: URLSession(configuration: configuration))
        MockURLProtocol.requestHandler = { request in
            switch request.url?.host {
            case "relayer.example.com":
                self.relayerBodies.append(MockSorobanServer.extractBody(from: request) ?? Data())
                let body = #"{"success":true,"hash":"relayer-hash","status":"SUCCESS"}"#
                return .success((MockSorobanServer.makeHttpResponse(url: request.url), Data(body.utf8)))
            case "friendbot.stellar.org":
                return .success((MockSorobanServer.makeHttpResponse(url: request.url), Data("ok".utf8)))
            default:
                return MockSorobanServer.handle(request: request, script: script)
            }
        }
    }

    /// The auth entries of the transaction submitted on `route`, after asserting that a relayer
    /// route sent nothing to the RPC and used its own request shape.
    func submittedAuthEntries(script: MockSorobanServerScript) throws -> [SorobanAuthorizationEntryXDR] {
        guard route != .rpc else {
            return try OZPipelineFixtures.rpcRequestAuthEntries(script.sendCalls.last)
        }
        XCTAssertEqual(script.sendCallCount, 0, "\(route): RPC sendTransaction must not be called")
        XCTAssertEqual(relayerBodies.count, 1, "\(route): one relayer request")
        let json = try OZPipelineFixtures.requestJson(relayerBodies.last)
        if route == .relayerEnvelope {
            return try OZPipelineFixtures.envelopeAuthEntries(try XCTUnwrap(json["xdr"] as? String, "no xdr in the relayer request"))
        }
        XCTAssertNotNil(json["func"] as? String, "no func in the relayer request")
        let auth = try XCTUnwrap(json["auth"] as? [String], "no auth in the relayer request")
        return try auth.map { try SorobanAuthorizationEntryXDR(fromBase64: $0) }
    }

    /// The envelope submitted on the RPC route or the signed-envelope relayer route.
    func submittedEnvelope(script: MockSorobanServerScript) throws -> TransactionEnvelopeXDR {
        guard route == .relayerEnvelope else {
            XCTAssertEqual(route, .rpc, "the host-function relayer route sends no envelope")
            return try OZPipelineFixtures.rpcRequestEnvelope(script.sendCalls.last)
        }
        let json = try OZPipelineFixtures.requestJson(relayerBodies.last)
        return try TransactionEnvelopeXDR(xdr: try XCTUnwrap(json["xdr"] as? String, "no xdr in the relayer request"))
    }
}

/// Cancels the task that runs the caller.
func cancelCurrentTask() {
    withUnsafeCurrentTask { $0?.cancel() }
}


/// Each row owns its task, so cancellation cannot leak into the test runner.
func assertCancelledCalls(
    _ rows: [(String, @Sendable () async throws -> Void)],
    onEntry: Bool = false,
    file: StaticString = #filePath,
    line: UInt = #line
) async {
    for (name, call) in rows {
        await assertThrowsCancellationError(message: "\(name): ", file: file, line: line) {
            if onEntry { cancelCurrentTask() }
            try await call()
        }
    }
}

/// Stops a pipeline at a dependency without invoking a network request or prompt.
struct OZCancellationFixture {
    static let contract = "CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD2KM"
    static let target = "CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC"
    static let account = "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ"
    static let key = generatorPointPublicKey()
    let kit: MockOZSmartAccountKit
    let provider = RecordingWebAuthnProvider()
    let server = CancellationLookupServer()

    init() throws {
        provider.onRegister = { cancelCurrentTask() }
        provider.onAuthenticate = { cancelCurrentTask() }
        let config = try OZSmartAccountConfig(
            rpcUrl: "http://127.0.0.1:1",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: Self.contract,
            webauthnProvider: provider
        )
        kit = MockOZSmartAccountKit(config: config, sorobanServer: server)
        kit.setConnectedState(credentialId: "Y3JlZA", contractId: Self.contract)
        kit.onGetDeployer = {
            cancelCurrentTask()
            throw NSError(domain: "CancellationBoundary", code: 1)
        }
    }

    /// Stores the approval of ``contract`` for the connected passkey `Y3JlZA`, which adding
    /// and confirming a passkey need.
    func approveConnectedWallet() async throws -> OZStoredCredential {
        let approval = OZStoredCredential(
            credentialId: "Y3JlZA", publicKey: Self.key, contractId: Self.contract, deploymentStatus: .deployed,
            birthWasmHash: kit.config.accountWasmHash, createdAt: 1)
        try await kit.storage.save(credential: approval)
        return approval
    }

    func assertNoWrites(
        seeded: [OZStoredCredential] = [], file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let credentials = try await kit.storage.getAll()
        let session = try await kit.storage.getSession()
        XCTAssertEqual(credentials, seeded, file: file, line: line)
        XCTAssertNil(session, file: file, line: line)
        XCTAssertEqual(kit.setConnectedStateInvocations.count, 1, file: file, line: line)
        let manager = kit.credentialManagerProtocol as! MockCredentialManager
        XCTAssertTrue(manager.updateCalls.isEmpty, file: file, line: line)
        XCTAssertTrue(manager.createPendingCalls.isEmpty, file: file, line: line)
    }
}

final class CancellationLookupServer: SorobanServer, @unchecked Sendable {
    init() { super.init(endpoint: "http://127.0.0.1:1") }

    override func getLedgerEntries(base64EncodedKeys: [String]) async -> GetLedgerEntriesResponseEnum {
        cancelCurrentTask()
        return .failure(error: .requestFailed(message: "cancelled lookup"))
    }

    override func simulateTransaction(simulateTxRequest: SimulateTransactionRequest) async -> SimulateTransactionResponseEnum {
        cancelCurrentTask()
        return .failure(error: .requestFailed(message: "cancelled simulation"))
    }
}

final class ObservingSessionStorageAdapter: OZStorageAdapter, @unchecked Sendable {
    var sessionOverride: OZStoredSession?
    var onOperation: (@Sendable (String) throws -> Void)?
    /// Replaces the record `get(credentialId:)` returns for the stored one.
    var onRecordRead: (@Sendable (_ credentialId: String, _ stored: OZStoredCredential?) -> OZStoredCredential?)?

    private let backing: OZInMemoryStorageAdapter
    private let saveSessionError: Error?
    private let onSaveSession: (@Sendable () -> Void)?
    /// Writes the session before it throws `saveSessionError`.
    private let writesBeforeError: Bool

    init(
        backing: OZInMemoryStorageAdapter,
        saveSessionError: Error? = nil,
        onSaveSession: (@Sendable () -> Void)? = nil,
        writesBeforeError: Bool = false
    ) {
        self.backing = backing
        self.saveSessionError = saveSessionError
        self.onSaveSession = onSaveSession
        self.writesBeforeError = writesBeforeError
    }

    func save(credential: OZStoredCredential) async throws {
        try onOperation?("save")
        try await backing.save(credential: credential)
    }

    func get(credentialId: String) async throws -> OZStoredCredential? {
        try onOperation?("get")
        let stored = try await backing.get(credentialId: credentialId)
        return onRecordRead.map { $0(credentialId, stored) } ?? stored
    }

    func getByContract(contractId: String) async throws -> [OZStoredCredential] {
        try onOperation?("getByContract")
        return try await backing.getByContract(contractId: contractId)
    }

    func getAll() async throws -> [OZStoredCredential] {
        try onOperation?("getAll")
        return try await backing.getAll()
    }

    func delete(credentialId: String) async throws {
        try onOperation?("delete")
        try await backing.delete(credentialId: credentialId)
    }

    func update(credentialId: String, updates: OZStoredCredentialUpdate) async throws {
        try onOperation?("update")
        try await backing.update(credentialId: credentialId, updates: updates)
    }

    func clear() async throws {
        try onOperation?("clear")
        try await backing.clear()
    }

    func saveSession(_ session: OZStoredSession) async throws {
        try onOperation?("saveSession")
        onSaveSession?()
        if let saveSessionError {
            if writesBeforeError { try await backing.saveSession(session) }
            throw saveSessionError
        }
        try await backing.saveSession(session)
    }

    func getSession() async throws -> OZStoredSession? {
        try onOperation?("getSession")
        if let sessionOverride { return sessionOverride }
        return try await backing.getSession()
    }

    func clearSession() async throws {
        try onOperation?("clearSession")
        try await backing.clearSession()
        sessionOverride = nil
    }
}

/// Runs `operation` in its own task, so a dependency can cancel that task
/// without cancelling the test, and asserts that it throws `CancellationError`.
func assertThrowsCancellationError<T: Sendable>(
    message: String = "",
    file: StaticString = #filePath,
    line: UInt = #line,
    _ operation: @escaping @Sendable () async throws -> T
) async {
    let task = Task { try await operation() }
    do {
        _ = try await task.value
        XCTFail("\(message)expected CancellationError", file: file, line: line)
    } catch is CancellationError {
        // expected
    } catch {
        XCTFail("\(message)expected CancellationError, got \(error)", file: file, line: line)
    }
}

/// Uses the production kit and credential manager for cancellation at storage boundaries.
struct OZCancellationKitFixture {
    let backing = OZInMemoryStorageAdapter()
    let storage: ObservingSessionStorageAdapter
    let provider = RecordingWebAuthnProvider()
    let deployer: KeyPair
    let kit: OZSmartAccountKit
    /// The wallet address derived from the passkey `Y3JlZA` and ``deployer``.
    let derivedContract: String

    init(server: SorobanServer? = nil, indexerClient: OZIndexerClient? = nil) throws {
        deployer = try KeyPair.generateRandomKeyPair()
        derivedContract = try SmartAccountUtils.deriveContractAddress(
            credentialId: Data("cred".utf8), deployerPublicKey: deployer.accountId,
            networkPassphrase: Network.testnet.passphrase)
        storage = ObservingSessionStorageAdapter(backing: backing)
        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: OZCancellationFixture.contract,
            deployerKeypair: deployer,
            webauthnProvider: provider,
            storage: storage
        )
        kit = OZSmartAccountKit(config: config, storage: storage,
            sorobanServer: server ?? MockSorobanServer.makeMockedSorobanServer(),
            relayerClient: nil, indexerClient: indexerClient)
    }

    /// The passkey `Y3JlZA` as External signer of the configured verifier.
    func signer() throws -> OZExternalSigner {
        return try OZExternalSigner(verifierAddress: OZCancellationFixture.contract,
                                    keyData: OZCancellationFixture.key + Data("cred".utf8))
    }

    /// Stores this device's approval of the wallet at ``derivedContract`` for the passkey `Y3JlZA`.
    func saveApprovedRecord() async throws {
        try await backing.save(credential: OZStoredCredential(
            credentialId: "Y3JlZA", publicKey: OZCancellationFixture.key, contractId: derivedContract,
            deploymentStatus: .deployed, birthWasmHash: kit.config.accountWasmHash, isPrimary: true))
    }

    func prepareSigning(script: MockSorobanServerScript) async throws -> HostFunctionXDR {
        let contract = OZCancellationFixture.contract
        kit.setConnectedState(credentialId: "Y3JlZA", contractId: contract)
        try await backing.save(credential: OZStoredCredential(credentialId: "Y3JlZA",
            publicKey: OZCancellationFixture.key, contractId: contract))
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 1)
        try script.setWalletInstanceResponse(contractId: contract, latestLedger: 1000)
        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(contractAddress: contract)
        script.enqueueSimulate(authEntries: [entry])
        // The real context-rule manager first reads the number of active rules.
        script.enqueueSimulate(resultXdr: SCValXDR.u32(0).xdrEncoded!)
        return .invokeContract(InvokeContractArgsXDR(contractAddress: try SCAddressXDR(contractId: contract),
                                                     functionName: "noop", args: []))
    }
}

final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func get() -> Value {
        lock.lock(); defer { lock.unlock() }
        return value
    }

    func set(_ newValue: Value) {
        lock.lock(); defer { lock.unlock() }
        value = newValue
    }

    func modify(_ body: (inout Value) -> Void) {
        lock.lock(); defer { lock.unlock() }
        body(&value)
    }
}


/// Passes each RPC call to the scripted transport and cancels the calling
/// task when the chosen call returns its response.
final class CancellingSorobanServer: SorobanServer, @unchecked Sendable {

    enum CancelPoint {
        case simulateTransaction
        case sendTransaction
        case getTransaction
        /// A `getLedgerEntries` read whose first key is a contract instance key.
        case contractInstanceRead
    }

    private let cancelPoint: CancelPoint

    init(cancelPoint: CancelPoint) {
        self.cancelPoint = cancelPoint
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        super.init(
            endpoint: "https://mock-rpc.invalid/rpc",
            urlSession: URLSession(configuration: configuration)
        )
    }

    override func simulateTransaction(
        simulateTxRequest: SimulateTransactionRequest
    ) async -> SimulateTransactionResponseEnum {
        let response = await super.simulateTransaction(simulateTxRequest: simulateTxRequest)
        if cancelPoint == .simulateTransaction {
            cancelCurrentTask()
        }
        return response
    }

    override func sendTransaction(transaction: Transaction) async -> SendTransactionResponseEnum {
        let response = await super.sendTransaction(transaction: transaction)
        if cancelPoint == .sendTransaction {
            cancelCurrentTask()
        }
        return response
    }

    override func getTransaction(transactionHash: String) async -> GetTransactionResponseEnum {
        let response = await super.getTransaction(transactionHash: transactionHash)
        if cancelPoint == .getTransaction {
            cancelCurrentTask()
        }
        return response
    }

    override func getLedgerEntries(base64EncodedKeys: [String]) async -> GetLedgerEntriesResponseEnum {
        let response = await super.getLedgerEntries(base64EncodedKeys: base64EncodedKeys)
        if cancelPoint == .contractInstanceRead,
           let firstKey = base64EncodedKeys.first,
           case .contractData(let contractDataKey)? = try? LedgerKeyXDR(fromBase64: firstKey),
           case .ledgerKeyContractInstance = contractDataKey.key {
            cancelCurrentTask()
        }
        return response
    }
}

final class WalletEventRecorder: Sendable {
    private let recorder = EventRecorder()

    init(
        emitter: OZSmartAccountEventEmitter,
        onEvent: (@Sendable (OZSmartAccountEvent) -> Void)? = nil
    ) {
        _ = emitter.addListener { [weak self] event in
            self?.recorder.append(event)
            onEvent?(event)
        }
    }

    var allEvents: [OZSmartAccountEvent] {
        return recorder.snapshot()
    }

    var walletConnectedEvents: [(contractId: String, credentialId: String)] {
        return recorder.snapshot().compactMap { event in
            if case let .walletConnected(contractId, credentialId) = event {
                return (contractId, credentialId)
            }
            return nil
        }
    }
}

/// Pins both callers of the real credential manager's best-effort last-used update.
func assertCancelledLastUsedUpdate(multipleSigners: Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
    for cancelDuringSigning in [false, true] {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer { MockSorobanServer.deactivate(); MockURLProtocol.reset() }
        let fixture = try OZCancellationKitFixture()
        let hostFunction = try await fixture.prepareSigning(script: script)
        let signed = LockedBox(false)
        let reads = LockedBox(0)
        let postSigningReads = LockedBox(0)
        let updates = LockedBox(0)
        fixture.provider.onAuthenticate = {
            if cancelDuringSigning {
                try await fixture.backing.delete(credentialId: "Y3JlZA")
                cancelCurrentTask()
            }
            signed.set(true)
        }
        fixture.provider.enqueueAuthenticate(RecordingWebAuthnFixtures.authenticationResult(credentialId: Data("cred".utf8)))
        fixture.storage.onOperation = { operation in
            if operation == "get" { reads.modify { $0 += 1 } }
            if operation == "get" && signed.get() {
                postSigningReads.modify { $0 += 1 }
                if !cancelDuringSigning { cancelCurrentTask() }
            }
            if operation == "update" { updates.modify { $0 += 1 } }
        }
        let events = WalletEventRecorder(emitter: fixture.kit.events)
        let keyData = try OZExternalSigner.webAuthn(verifierAddress: OZCancellationFixture.contract,
            publicKey: OZCancellationFixture.key, credentialId: Data("cred".utf8)).keyData
        await assertThrowsCancellationError(file: file, line: line) {
            if multipleSigners {
                return try await fixture.kit.multiSignerManager.submitWithMultipleSigners(hostFunction: hostFunction,
                    selectedSigners: [.passkey(credentialId: "Y3JlZA", credentialIdBytes: Data("cred".utf8), keyData: keyData)],
                    resolveContextRuleIds: { _, _ in [0] })
            }
            return try await fixture.kit.transactionOperations.submit(hostFunction: hostFunction, auth: [],
                resolveContextRuleIds: { _, _ in [0] })
        }
        XCTAssertEqual(fixture.provider.authenticateCalls.count, 1, file: file, line: line)
        // The record lookup reads the canonical ID and its padded spelling.
        XCTAssertEqual(postSigningReads.get(), cancelDuringSigning ? 0 : 2, file: file, line: line)
        if multipleSigners { XCTAssertEqual(reads.get(), cancelDuringSigning ? 0 : 2, file: file, line: line) }
        XCTAssertEqual(updates.get(), 0, file: file, line: line)
        let stored = try await fixture.backing.get(credentialId: "Y3JlZA")
        XCTAssertNil(stored?.lastUsedAt, file: file, line: line)
        XCTAssertFalse(events.allEvents.contains { if case .transactionSigned = $0 { return true }; return false }, file: file, line: line)
        XCTAssertEqual(script.simulateCallCount, 2, file: file, line: line)
        XCTAssertEqual(script.sendCallCount, 0, file: file, line: line)
        await fixture.kit.close()
    }
}

/// A storage cancellation error alone must not abort an active caller's submission.
func assertActiveLastUsedCancellationIsBestEffort(multipleSigners: Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
    let script = MockSorobanServerScript()
    MockSorobanServer.activate(script: script)
    defer { MockSorobanServer.deactivate(); MockURLProtocol.reset() }
    let fixture = try OZCancellationKitFixture()
    let hostFunction = try await fixture.prepareSigning(script: script)
    script.enqueueSimulate(authEntries: [], minResourceFee: 200)
    script.setSendSuccess(status: SendTransactionResponse.STATUS_PENDING, hash: "best-effort-hash")
    script.enqueueGetTransactionResponse(status: GetTransactionResponse.STATUS_SUCCESS, ledger: 1002)
    let signed = LockedBox(false)
    let failedReads = LockedBox(0)
    fixture.provider.onAuthenticate = { signed.set(true) }
    fixture.provider.enqueueAuthenticate(RecordingWebAuthnFixtures.authenticationResult(credentialId: Data("cred".utf8)))
    fixture.storage.onOperation = {
        if $0 == "get" && signed.get() {
            failedReads.modify { $0 += 1 }
            throw CancellationError()
        }
    }
    let keyData = try OZExternalSigner.webAuthn(verifierAddress: OZCancellationFixture.contract,
        publicKey: OZCancellationFixture.key, credentialId: Data("cred".utf8)).keyData
    let result = try await Task {
        if multipleSigners {
            return try await fixture.kit.multiSignerManager.submitWithMultipleSigners(hostFunction: hostFunction,
                selectedSigners: [.passkey(credentialId: "Y3JlZA", credentialIdBytes: Data("cred".utf8), keyData: keyData)],
                resolveContextRuleIds: { _, _ in [0] })
        }
        return try await fixture.kit.transactionOperations.submit(hostFunction: hostFunction, auth: [],
            resolveContextRuleIds: { _, _ in [0] })
    }.value
    XCTAssertEqual(result.hash, "best-effort-hash", file: file, line: line)
    XCTAssertEqual(failedReads.get(), 1, file: file, line: line)
    XCTAssertEqual(script.sendCallCount, 1, file: file, line: line)
    await fixture.kit.close()
}

// MARK: - Wallet creation transactions

/// The contract ID preimage of a creation by `deployer` with `salt`.
func defaultCreationPreimage(
    deployer: KeyPair,
    salt: Data
) throws -> ContractIDPreimageXDR {
    return .fromAddress(
        ContractIDPreimageFromAddressXDR(
            address: try SCAddressXDR(accountId: deployer.accountId),
            salt: Uint256XDR(salt)
        )
    )
}

/// The constructor arguments of the birth profile: one External signer of `verifier` for the
/// passkey, and `policies`.
func defaultCreationConstructorArgs(
    publicKey: Data,
    credentialId: Data,
    verifier: String = "CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC",
    policies: [String: SCValXDR] = [:]
) throws -> [SCValXDR] {
    var keyData = Data(capacity: publicKey.count + credentialId.count)
    keyData.append(publicKey)
    keyData.append(credentialId)
    let signer = try OZExternalSigner(
        verifierAddress: verifier,
        keyData: keyData
    )
    let signersScVal = SCValXDR.vec([try signer.toScVal()])
    let policiesScVal = try OZPolicyManager.policiesToScVal(policies)
    return [signersScVal, policiesScVal]
}

/// Builds a signed transaction carrying `operationCount` identical
/// `CreateContractV2` operations with the supplied preimage, WASM hash,
/// and constructor arguments.
func buildCreationTransaction(
    deployer: KeyPair,
    preimage: ContractIDPreimageXDR,
    wasmHashHex: String,
    constructorArgs: [SCValXDR],
    operationCount: Int = 1
) throws -> Transaction {
    let wasmHashData = try XCTUnwrap(wasmHashHex.data(using: .hexadecimal))
    let createArgs = CreateContractV2ArgsXDR(
        contractIDPreimage: preimage,
        executable: .wasm(HashXDR(wasmHashData)),
        constructorArgs: constructorArgs
    )
    let hostFunction = HostFunctionXDR.createContractV2(createArgs)
    let operations: [stellarsdk.Operation] = (0..<operationCount).map { _ in
        InvokeHostFunctionOperation(
            hostFunction: hostFunction,
            auth: [],
            sourceAccountId: deployer.accountId
        )
    }
    let account = Account(keyPair: deployer, sequenceNumber: 1)
    let transaction = try Transaction(
        sourceAccount: account,
        operations: operations,
        memo: Memo.none
    )
    try transaction.sign(keyPair: deployer, network: .testnet)
    return transaction
}

/// Wraps a Base64-encoded inner transaction envelope in a signed fee bump
/// transaction paid by `feeSource`.
func wrapInFeeBump(
    envelopeXdr: String,
    feeSource: KeyPair
) throws -> (envelopeXdr: String, hash: String) {
    let innerTx = try Transaction(envelopeXdr: envelopeXdr)
    let muxedFeeSource = MuxedAccount(keyPair: feeSource, sequenceNumber: 0)
    let opsCount = UInt64(max(1, innerTx.operations.count))
    let bumpedFee = UInt64(innerTx.transactionXDR.fee) / opsCount
        + UInt64(StellarProtocolConstants.MIN_BASE_FEE)
    let feeBump = try FeeBumpTransaction(
        sourceAccount: muxedFeeSource,
        fee: bumpedFee,
        innerTransaction: innerTx
    )
    try feeBump.sign(keyPair: feeSource, network: .testnet)
    return (
        envelopeXdr: try feeBump.encodedEnvelope(),
        hash: try feeBump.getTransactionHash(network: .testnet)
    )
}

/// secp256r1 generator-point assembled into a 65-byte uncompressed SEC1
/// public key. `extractPublicKeyFromRegistration` validates the point lies
/// on the curve, so a real on-curve point is required for createWallet.
func generatorPointPublicKey() -> Data {
    let x = Data([
        0x6B, 0x17, 0xD1, 0xF2, 0xE1, 0x2C, 0x42, 0x47,
        0xF8, 0xBC, 0xE6, 0xE5, 0x63, 0xA4, 0x40, 0xF2,
        0x77, 0x03, 0x7D, 0x81, 0x2D, 0xEB, 0x33, 0xA0,
        0xF4, 0xA1, 0x39, 0x45, 0xD8, 0x98, 0xC2, 0x96
    ])
    let y = Data([
        0x4F, 0xE3, 0x42, 0xE2, 0xFE, 0x1A, 0x7F, 0x9B,
        0x8E, 0xE7, 0xEB, 0x4A, 0x7C, 0x0F, 0x9E, 0x16,
        0x2B, 0xCE, 0x33, 0x57, 0x6B, 0x31, 0x5E, 0xCE,
        0xCB, 0xB6, 0x40, 0x68, 0x37, 0xBF, 0x51, 0xF5
    ])
    var pk = Data([0x04])
    pk.append(x)
    pk.append(y)
    return pk
}

/// Builds a `WebAuthnRegistrationResult` carrying the supplied credential id
/// and an on-curve public key so createWallet's `extractPublicKeyFromRegistration`
/// returns the key unchanged.
func registrationResult(
    credentialId: Data
) -> WebAuthnRegistrationResult {
    return WebAuthnRegistrationResult(
        credentialId: credentialId,
        publicKey: generatorPointPublicKey(),
        attestationObject: Data(),
        transports: ["internal"],
        deviceType: "multiDevice",
        backedUp: true
    )
}

/// Encodes a CBOR text string (major type 3).
func buildCborTextString(_ text: String) -> Data {
    let utf8 = Data(text.utf8)
    return buildCborHead(majorType: 3, length: utf8.count) + utf8
}

/// Encodes a CBOR byte string (major type 2).
func buildCborByteString(_ data: Data) -> Data {
    return buildCborHead(majorType: 2, length: data.count) + data
}

/// Builds a CBOR head byte (and any extended length bytes) for the given major type and length.
func buildCborHead(majorType: Int, length: Int) -> Data {
    let major = majorType << 5
    if length < 24 {
        return Data([UInt8(major | length)])
    } else if length < 256 {
        return Data([UInt8(major | 24), UInt8(length)])
    } else if length < 65536 {
        return Data([
            UInt8(major | 25),
            UInt8((length >> 8) & 0xFF),
            UInt8(length & 0xFF)
        ])
    } else {
        return Data([
            UInt8(major | 26),
            UInt8((length >> 24) & 0xFF),
            UInt8((length >> 16) & 0xFF),
            UInt8((length >> 8) & 0xFF),
            UInt8(length & 0xFF)
        ])
    }
}

/// Builds authenticator data with the AT flag set, the given credential ID, and a
/// COSE ES256 key whose X/Y coordinates are taken from the supplied public key.
func makeAuthenticatorData(publicKey: Data, credentialId: Data) -> Data {
    var auth = Data()
    auth.append(Data(repeating: 0x00, count: 32)) // rpIdHash
    auth.append(0x40) // flags: AT bit
    auth.append(Data(repeating: 0x00, count: 4)) // signCount
    auth.append(Data(repeating: 0x00, count: 16)) // aaguid
    let credIdLen = credentialId.count
    auth.append(UInt8((credIdLen >> 8) & 0xFF))
    auth.append(UInt8(credIdLen & 0xFF))
    auth.append(credentialId)
    // COSE ES256 prefix
    auth.append(Data([0xA5, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01, 0x21, 0x58, 0x20]))
    // X coordinate from publicKey (skip leading 0x04 prefix when present).
    let xStart = publicKey.first == 0x04 ? 1 : 0
    auth.append(publicKey.subdata(in: xStart..<(xStart + 32)))
    // Y separator
    auth.append(Data([0x22, 0x58, 0x20]))
    // Y coordinate
    auth.append(publicKey.subdata(in: (xStart + 32)..<(xStart + 64)))
    return auth
}

/// Builds a CBOR attestation object `{ "fmt": "none", "attStmt": {}, "authData": ... }`
/// whose authenticator data holds the COSE key of the supplied public key.
func makeAttestationObject(publicKey: Data) -> Data {
    return attestationObject(authData: makeAuthenticatorData(publicKey: publicKey, credentialId: Data([0xAA, 0xBB])))
}

func attestationObject(authData: Data) -> Data {
    var attestation = buildCborHead(majorType: 5, length: 3)
    attestation.append(buildCborTextString("fmt"))
    attestation.append(buildCborTextString("none"))
    attestation.append(buildCborTextString("attStmt"))
    attestation.append(buildCborHead(majorType: 5, length: 0))
    attestation.append(buildCborTextString("authData"))
    attestation.append(buildCborByteString(authData))
    return attestation
}

/// The P-256 SubjectPublicKeyInfo DER encoding of a 65-byte uncompressed point.
func p256Spki(_ point: Data) -> Data {
    var spki = Data([0x30, 0x59, 0x30, 0x13,
                     0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01,
                     0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07,
                     0x03, 0x42, 0x00])
    spki.append(point)
    return spki
}


/// A completed ceremony has durable recovery data before cancellation stops the workflow.
func assertCompletedRegistrationSurvivesCancellation(creatingWallet: Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
    let script = MockSorobanServerScript()
    MockSorobanServer.activate(script: script)
    defer { MockSorobanServer.deactivate(); MockURLProtocol.reset() }
    let fixture = try OZCancellationKitFixture()
    if !creatingWallet {
        // Adding needs the approval of the connected wallet and its rule.
        fixture.kit.setConnectedState(credentialId: "Y3JlZA", contractId: OZCancellationFixture.contract)
        try await fixture.backing.save(credential: OZStoredCredential(
            credentialId: "Y3JlZA", publicKey: OZCancellationFixture.key, contractId: OZCancellationFixture.contract,
            deploymentStatus: .deployed, birthWasmHash: fixture.kit.config.accountWasmHash))
        try script.enqueueContextRule(signers: [])
    }
    let registration = registrationResult(credentialId: Data("new".utf8))
    fixture.provider.enqueueRegister(registration)
    fixture.provider.onRegister = { cancelCurrentTask() }
    let events = WalletEventRecorder(emitter: fixture.kit.events)
    await assertThrowsCancellationError(file: file, line: line) {
        if creatingWallet { _ = try await fixture.kit.walletOperations.createWallet(userName: "new wallet", autoSubmit: true) }
        else { _ = try await fixture.kit.signerManager.addNewPasskeySigner(contextRuleId: 0, userName: "new signer") }
    }
    let stored = try await fixture.backing.get(credentialId: registration.credentialId.base64URLEncodedString())
    let credential = try XCTUnwrap(stored, file: file, line: line)
    let expectedContract = creatingWallet ? try SmartAccountUtils.deriveContractAddress(credentialId: registration.credentialId,
        deployerPublicKey: fixture.deployer.accountId, networkPassphrase: Network.testnet.passphrase) : OZCancellationFixture.contract
    XCTAssertEqual(credential.contractId, expectedContract, file: file, line: line)
    XCTAssertEqual(credential.publicKey, registration.publicKey, file: file, line: line)
    XCTAssertEqual(credential.deploymentStatus, .pending, file: file, line: line)
    XCTAssertNil(credential.deploymentError, file: file, line: line)
    // createWallet writes its record as primary in the same write.
    XCTAssertEqual(credential.isPrimary, creatingWallet, file: file, line: line)
    XCTAssertEqual(credential.transports, registration.transports, file: file, line: line)
    XCTAssertEqual(credential.deviceType, registration.deviceType, file: file, line: line)
    XCTAssertEqual(credential.backedUp, registration.backedUp, file: file, line: line)
    XCTAssertEqual(fixture.provider.registerCalls.count, 1, file: file, line: line)
    XCTAssertEqual(script.getLedgerEntriesCallCount, 0, file: file, line: line)
    XCTAssertEqual(script.simulateCallCount, creatingWallet ? 0 : 1, file: file, line: line)
    XCTAssertEqual(script.sendCallCount, 0, file: file, line: line)
    XCTAssertFalse(events.allEvents.contains { if case .transactionSubmitted = $0 { return true }; return false }, file: file, line: line)
    XCTAssertEqual(fixture.kit.contractId, creatingWallet ? nil : OZCancellationFixture.contract, file: file, line: line)
    await fixture.kit.close()
}
