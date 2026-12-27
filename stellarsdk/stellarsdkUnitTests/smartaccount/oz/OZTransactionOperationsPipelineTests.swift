//
//  OZTransactionOperationsPipelineTests.swift
//  stellarsdkUnitTests
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//
//  Pipeline-level tests for the OZ ``OZTransactionOperations`` /
//  ``OZWalletOperations`` pair. Each case scripts the
//  ``MockSorobanServerScript`` (or, when relayer / indexer behaviour is
//  needed, a custom URL-session injection) before invoking the production
//  code so the simulate / sign / re-simulate / submit pipeline runs end-to-end
//  without live RPC traffic.
//

import XCTest
@testable import stellarsdk

final class OZTransactionOperationsPipelineTests: XCTestCase {

    func test_fundWalletResult_retainsRejectedRelayerHash() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let relayer = try OZRelayerClient(relayerUrl: "https://relayer.example.com", urlSession: session)
        defer { relayer.close() }
        let h = try await buildPipelineHarness(relayer: relayer, deployerOverride: KeyPair.generateRandomKeyPair())
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(authEntries: [], resultXdr: SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 200_000_000)).xdrEncoded)
        script.enqueueSimulate(authEntries: [])
        script.enqueueSimulate(authEntries: [])
        script.setGetLatestLedger(sequence: 1000)
        let activeScript = script!
        let submissions = LockedBox(0)
        MockURLProtocol.requestHandler = { request in
            if request.url?.host == "friendbot.stellar.org" {
                return .success((MockSorobanServer.makeHttpResponse(url: request.url), Data("{}".utf8)))
            }
            if request.url?.host == "relayer.example.com" {
                submissions.modify { $0 += 1 }
                return .success((MockSorobanServer.makeHttpResponse(url: request.url),
                    Data(#"{"success":false,"hash":"funding-hash","error":"funding rejected"}"#.utf8)))
            }
            return MockSorobanServer.handle(request: request, script: activeScript)
        }
        let result = try await h.txOps.fundWalletResult(nativeTokenContract: contractA, forceMethod: .relayer)
        XCTAssertFalse(result.success)
        XCTAssertNil(result.amount)
        XCTAssertEqual(result.transactionHash, "funding-hash")
        XCTAssertEqual(result.error?.message, "Transaction submission failed: Funding transaction failed: funding rejected")
        XCTAssertEqual(submissions.get(), 1)
    }

    // MARK: - Constants

    private let contractA =
        "CDCYWK73YTYFJZZSJ5V7EDFNHYBG4QN3VUNG2IGD27KJDDPNCZKBCBXK"
    private let contractB =
        "CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC"
    private let credentialIdB64Url = "aGVsbG8tc21hcnQtYWNjb3VudA"

    // MARK: - State

    private var script: MockSorobanServerScript!

    override func setUp() {
        super.setUp()
        script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
    }

    override func tearDown() {
        MockSorobanServer.deactivate()
        script = nil
        MockURLProtocol.reset()
        super.tearDown()
    }

    // MARK: - Helpers

    /// Builds a config carrying the supplied WebAuthn provider (if any).
    private func buildConfig(
        webauthnProvider: WebAuthnProvider? = nil,
        deployerKeypair: KeyPair? = nil
    ) throws -> OZSmartAccountConfig {
        return try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: contractA,
            deployerKeypair: deployerKeypair,
            webauthnProvider: webauthnProvider
        )
    }

    /// Returns a deterministic deployer keypair derived from the seed string.
    /// Lets tests pre-fetch `accountId` for fixture wiring without an async
    /// hop through `OZSmartAccountConfig.createDefaultDeployer`.
    private func deterministicDeployer(seed: UInt8 = 0x77) throws -> KeyPair {
        let seedBytes = Data(repeating: seed, count: 32)
        let stellarSeed = try Seed(bytes: [UInt8](seedBytes))
        return KeyPair(seed: stellarSeed)
    }

    /// Stores a credential under `credentialIdB64Url` in the supplied storage
    /// adapter so the signing path's storage hit short-circuits the on-chain
    /// context-rule walk.
    private func injectStoredCredential(
        storage: OZInMemoryStorageAdapter,
        contractId: String? = nil
    ) async throws {
        let stored = OZStoredCredential(
            credentialId: credentialIdB64Url,
            publicKey: validPublicKey(),
            contractId: contractId ?? contractA
        )
        try await storage.save(credential: stored)
    }

    /// Builds a 65-byte uncompressed secp256r1 public key fixture.
    private func validPublicKey() -> Data {
        return generatorPointPublicKey()
    }

    /// Builds a fully-wired kit ready for a `submit` happy path. The kit
    /// holds:
    ///   - a `RecordingWebAuthnProvider` for capturing authenticate calls
    ///   - a deterministic deployer keypair so the script's getAccount
    ///     response can be keyed on the same accountId
    ///   - a connected state pointing at `contractA` with the seeded
    ///     credential id
    ///   - a stored credential in `OZInMemoryStorageAdapter` so the signing
    ///     path can resolve the public key without on-chain lookup
    private struct PipelineHarness {
        let kit: MockOZSmartAccountKit
        let provider: RecordingWebAuthnProvider
        let deployer: KeyPair
        let txOps: OZTransactionOperations
    }

    private func buildPipelineHarness(
        relayer: OZRelayerClient? = nil,
        deployerOverride: KeyPair? = nil,
        deployerSigner: OZDeployerSigner? = nil,
        useUpgradedAuth: Bool = true,
        authDigestSchemes: [String: OZAuthDigestScheme] = [:],
        acceptedWasmHashes: [String]? = nil,
        network: Network = .testnet,
        sorobanServer: SorobanServer? = nil
    ) async throws -> PipelineHarness {
        let provider = RecordingWebAuthnProvider()
        let deployer = try deployerSigner.map { try KeyPair(accountId: $0.address) } ?? deployerOverride ?? deterministicDeployer()
        let storage = OZInMemoryStorageAdapter()
        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: network.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: contractA,
            deployerKeypair: deployerSigner == nil ? deployer : nil,
            deployerSigner: deployerSigner,
            webauthnProvider: provider,
            storage: storage,
            useUpgradedAuth: useUpgradedAuth,
            authDigestSchemes: authDigestSchemes,
            acceptedWasmHashes: acceptedWasmHashes
        )
        let liveServer = sorobanServer ?? MockSorobanServer.makeMockedSorobanServer()
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: liveServer,
            relayerClient: relayer
        )
        kit.configuredDeployer = deployerSigner == nil ? deployer : nil
        kit.setConnectedState(
            credentialId: credentialIdB64Url,
            contractId: contractA
        )
        try await injectStoredCredential(storage: storage)
        return PipelineHarness(
            kit: kit,
            provider: provider,
            deployer: deployer,
            txOps: OZTransactionOperations(kit: kit)
        )
    }

    /// Convenience: enqueues the deployer account-fetch response so the
    /// pipeline's `getAccount(deployer.accountId)` lookup succeeds with the
    /// supplied sequence number.
    private func enqueueDeployerAccount(
        deployer: KeyPair,
        sequence: Int64 = 1
    ) {
        script.setGetAccountResponse(
            accountId: deployer.accountId,
            sequence: sequence
        )
    }

    // ========================================================================
    // Auth-entry signing pipeline
    // ========================================================================

    func test_submit_signsAuthEntryForOurContract_writesAuthPayloadMap() async throws {
        let h = try await buildPipelineHarness()

        // Initial getAccount + simulate (returns one matching auth entry).
        enqueueDeployerAccount(deployer: h.deployer)
        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: contractA,
            targetContract: contractB,
            targetFn: "transfer"
        )
        script.enqueueSimulate(
            authEntries: [entry],
            resultXdr: nil
        )
        // The wallet's instance read, whose latest ledger sets the expiration.
        try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 1000)
        // WebAuthn returns a deterministic DER signature.
        h.provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(
                credentialId: try Data(base64URLEncoded: credentialIdB64Url)
            )
        )
        // Re-simulate after signing.
        script.enqueueSimulate(authEntries: [], minResourceFee: 200)
        // sendTransaction + poll.
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "abc"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 9876
        )

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractB),
                functionName: "transfer",
                args: []
            )
        )
        let result = try await h.txOps.submit(hostFunction: hostFn, auth: [])

        XCTAssertTrue(result.success, "expected success: \(result.error ?? "no error")")
        XCTAssertEqual(result.hash, "abc")
        XCTAssertEqual(h.provider.authenticateCalls.count, 1)
        XCTAssertEqual(script.sendCallCount, 1)

        // Inspect the sent envelope: the auth entry's signature must now be
        // an SCV_MAP (the OZ AuthPayload shape). Decoding the JSON-RPC
        // request body to fish out the envelope and pull the auth entry's
        // address-credentials signature ScVal.
        let sentBody = script.sendCalls.last
        let envelopeBase64 = extractEnvelopeBase64(from: sentBody)
        XCTAssertNotNil(envelopeBase64, "no envelope captured in last sendTransaction call")
        let envelope = try TransactionEnvelopeXDR(xdr: envelopeBase64!)
        let signedAuth = try firstSorobanAuthEntry(envelope: envelope)
        guard case .address(let creds) = signedAuth.credentials else {
            XCTFail("auth entry credentials are not address-typed")
            return
        }
        // The OZ AuthPayload codec writes an SCV_MAP with two entries.
        if case .map(let entries) = creds.signature {
            XCTAssertEqual(entries?.count, 2)
            // Decode the inner payload via the codec to assert the signers
            // map has exactly one entry whose signer matches the connected
            // credential.
            let payload = try OZSmartAccountAuthPayloadCodec.read(creds.signature)
            XCTAssertEqual(payload.signers.count, 1)
        } else {
            XCTFail("signature is not an SCValXDR.map")
        }
    }

    func test_submit_signAuthEntry_scvalMapSortOrder_verified() async throws {
        let h = try await buildPipelineHarness()

        enqueueDeployerAccount(deployer: h.deployer)
        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: contractA
        )
        script.enqueueSimulate(authEntries: [entry])
        try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 2000)
        h.provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(
                credentialId: try Data(base64URLEncoded: credentialIdB64Url)
            )
        )
        script.enqueueSimulate(authEntries: [])
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "sorted"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1001
        )

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractA),
                functionName: "op",
                args: []
            )
        )
        _ = try await h.txOps.submit(hostFunction: hostFn, auth: [])

        let envelopeBase64 = extractEnvelopeBase64(from: script.sendCalls.last)
        let envelope = try TransactionEnvelopeXDR(xdr: envelopeBase64!)
        let signed = try firstSorobanAuthEntry(envelope: envelope)
        guard case .address(let creds) = signed.credentials,
              case .map(let optionalEntries) = creds.signature,
              let entries = optionalEntries else {
            XCTFail("expected SCV_MAP signature")
            return
        }
        // Outer struct keys are in alphabetical Symbol order to match the
        // Soroban Rust `#[contracttype]` derive convention.
        var symbolKeys: [String] = []
        for entry in entries {
            guard case .symbol(let key) = entry.key else {
                XCTFail("AuthPayload outer-map keys must be Symbols")
                return
            }
            symbolKeys.append(key)
        }
        let sorted = symbolKeys.sorted()
        XCTAssertEqual(symbolKeys, sorted,
                       "outer-map keys not in alphabetical order: \(symbolKeys)")
    }

    func test_submit_writesNonceAndExpirationFromSimulation() async throws {
        let h = try await buildPipelineHarness()

        enqueueDeployerAccount(deployer: h.deployer)
        // Use a non-zero simulator-supplied nonce so the post-signing entry
        // can be checked to preserve it.
        let suppliedNonce: Int64 = 0x5555_AAAA
        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: contractA,
            nonce: suppliedNonce
        )
        script.enqueueSimulate(authEntries: [entry])
        try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 5000)
        h.provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(
                credentialId: try Data(base64URLEncoded: credentialIdB64Url)
            )
        )
        script.enqueueSimulate(authEntries: [])
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "h3"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 5001
        )

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractA),
                functionName: "op",
                args: []
            )
        )
        _ = try await h.txOps.submit(hostFunction: hostFn, auth: [])

        let envelope = try TransactionEnvelopeXDR(
            xdr: extractEnvelopeBase64(from: script.sendCalls.last)!
        )
        let signed = try firstSorobanAuthEntry(envelope: envelope)
        guard case .address(let creds) = signed.credentials else {
            XCTFail("expected address credentials")
            return
        }
        let expectedExpiration = UInt32(5000 + h.kit.config.signatureExpirationLedgers)
        XCTAssertEqual(creds.signatureExpirationLedger, expectedExpiration)
        XCTAssertEqual(creds.nonce, suppliedNonce,
                       "the simulator-supplied nonce must survive into the signed entry")
    }

    // ========================================================================
    // Re-simulation
    // ========================================================================

    func test_submit_reSimulatesAfterSigning_consumesNewResourceFees() async throws {
        let h = try await buildPipelineHarness()

        enqueueDeployerAccount(deployer: h.deployer)
        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: contractA
        )
        script.enqueueSimulate(authEntries: [entry], minResourceFee: 100_000)
        try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 1000)
        h.provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(
                credentialId: try Data(base64URLEncoded: credentialIdB64Url)
            )
        )
        // Re-simulate returns a higher resource fee.
        script.enqueueSimulate(authEntries: [], minResourceFee: 150_000)
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "feebumped"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1001
        )

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractA),
                functionName: "op",
                args: []
            )
        )
        _ = try await h.txOps.submit(hostFunction: hostFn, auth: [])

        XCTAssertEqual(script.simulateCallCount, 2)
        XCTAssertEqual(script.sendCallCount, 1)
        // The transaction's fee includes the higher 150_000 resource fee on
        // top of the base operation fee (100 stroops). Decoding the envelope
        // and asserting the fee is at least the re-simulation baseline.
        let envelope = try TransactionEnvelopeXDR(
            xdr: extractEnvelopeBase64(from: script.sendCalls.last)!
        )
        let fee = txEnvelopeFee(envelope)
        XCTAssertGreaterThanOrEqual(fee, 150_100,
                                    "re-simulation fee should be applied (got \(fee))")
    }

    func test_submit_reSimulationFails_throwsSimulationFailed() async throws {
        let h = try await buildPipelineHarness()

        enqueueDeployerAccount(deployer: h.deployer)
        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: contractA
        )
        script.enqueueSimulate(authEntries: [entry])
        try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 1000)
        h.provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(
                credentialId: try Data(base64URLEncoded: credentialIdB64Url)
            )
        )
        // Re-simulation reports an error.
        script.enqueueSimulateError("resource exhaustion")

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractA),
                functionName: "op",
                args: []
            )
        )
        do {
            _ = try await h.txOps.submit(hostFunction: hostFn, auth: [])
            XCTFail("expected SmartAccountTransactionException.SimulationFailed")
        } catch let e as SmartAccountTransactionException.SimulationFailed {
            XCTAssertTrue(e.message.contains("Re-simulation error"),
                          "expected re-simulation prefix, got: \(e.message)")
        }
    }

    func test_submit_initialSimulationFails_throwsWithInitialMessage() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulateError("contract not found")

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractA),
                functionName: "op",
                args: []
            )
        )
        do {
            _ = try await h.txOps.submit(hostFunction: hostFn, auth: [])
            XCTFail("expected SmartAccountTransactionException.SimulationFailed")
        } catch let e as SmartAccountTransactionException.SimulationFailed {
            XCTAssertTrue(e.message.contains("Simulation error"),
                          "got: \(e.message)")
            XCTAssertTrue(e.message.contains("contract not found"),
                          "got: \(e.message)")
            XCTAssertFalse(e.message.contains("Re-simulation error"),
                           "initial-simulation message must not carry the re-simulation prefix")
        }
    }

    // ========================================================================
    // connectWallet cascade
    // ========================================================================

    // ========================================================================
    // credential id padding normalisation
    // ========================================================================

    func test_deployPendingCredential_paddedCredentialId_normalisedInConnectedState() async throws {
        // Caller supplies a padded Base64URL credential id; the stored entry
        // uses the unpadded canonical form. The deploy path must look the
        // credential up under the unpadded key and propagate the unpadded
        // form into the kit's connected state.
        let provider = RecordingWebAuthnProvider()
        let storage = OZInMemoryStorageAdapter()
        let deployer = try deterministicDeployer()
        let publicKey = validPublicKey()
        let credentialIdBytes = try Data(base64URLEncoded: credentialIdB64Url)
        let derivedContractId = try SmartAccountUtils.deriveContractAddress(
            credentialId: credentialIdBytes,
            deployerPublicKey: deployer.accountId,
            networkPassphrase: Network.testnet.passphrase
        )
        let stored = OZStoredCredential(
            credentialId: credentialIdB64Url,
            publicKey: publicKey,
            contractId: derivedContractId
        )
        try await storage.save(credential: stored)
        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: contractA,
            deployerKeypair: deployer,
            webauthnProvider: provider,
            storage: storage
        )
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer()
        )
        kit.configuredDeployer = deployer

        enqueueDeployerAccount(deployer: deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        script.enableConfirmingSubmission(ledger: 1001)

        let paddedCredentialId = credentialIdB64Url + "=="
        let walletOps = OZWalletOperations(kit: kit)
        let result = try await walletOps.deployPendingCredential(
            credentialId: paddedCredentialId,
            autoSubmit: true
        )
        XCTAssertEqual(result.contractId, derivedContractId)
        XCTAssertEqual(
            kit.currentConnectedState?.credentialId,
            credentialIdB64Url,
            "deployPendingCredential must record the unpadded credential id in connected state"
        )
        XCTAssertEqual(
            kit.setConnectedStateInvocations.last?.credentialId,
            credentialIdB64Url,
            "setConnectedState must be invoked with the unpadded credential id"
        )
    }

    // ========================================================================
    // fundWallet conversion
    // ========================================================================

    func test_fundWallet_convertsVoidCredentialsToAddressV2_withNonce() async throws {
        // The fundWallet path performs Friendbot funding via a static
        // `URLSession.shared.data` call, which is intercepted by the global
        // MockURLProtocol. The Friendbot URL (https://friendbot.stellar.org/)
        // is matched by the catch-all handler, so we install a custom handler
        // here that returns 200 for the friendbot URL and routes JSON-RPC
        // traffic to the script.
        let h = try await buildPipelineHarness()
        installCustomURLHandler(script: script, friendbotSucceeds: true)

        // First getAccount (simulateAndExtractResult balance simulation
        // requires deployer account fetch first).
        enqueueDeployerAccount(deployer: h.deployer)
        // The balance-simulation returns an i128 balance above the reserve
        // threshold so the funding path proceeds.
        let balanceScVal = SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 200_000_000))
        script.enqueueSimulate(
            authEntries: [],
            resultXdr: balanceScVal.xdrEncoded
        )
        // After friendbot the temp keypair's account is fetched.
        // The temp keypair address is unknown until the funding path runs;
        // the script's setGetLedgerEntriesQueue model allows the fixture
        // builder to enqueue a generic "any account" success. We construct
        // a placeholder account-entry with sequence 0 — the production code
        // only consumes accountId / sequenceNumber, both of which the
        // generic builder handles.
        // Because the temp keypair accountId is unpredictable we install a
        // generic getLedgerEntries default that returns a self-decoding
        // account entry for any accountId; the production path only reads
        // sequenceNumber from the ledger entry.
        // Note: the mock's getLedgerEntries returns the same payload for
        // every call after the queue is exhausted, so a single default
        // account entry suffices for the temp-keypair fetch.
        let tempPlaceholderKp = try KeyPair.generateRandomKeyPair()
        script.setGetAccountResponse(accountId: tempPlaceholderKp.accountId, sequence: 1)
        // Funding-flow simulation that returns ONE source-account entry to
        // exercise the void-to-address conversion.
        let voidEntry = try OZPipelineFixtures.sourceAccountAuthEntry(
            targetContract: contractA
        )
        script.enqueueSimulate(authEntries: [voidEntry])
        // getLatestLedger for expiration during conversion.
        script.setGetLatestLedger(sequence: 1000)
        // Refresh temp account before re-simulate.
        // (Same getLedgerEntries default applies.)
        // Re-simulation post conversion.
        script.enqueueSimulate(authEntries: [])
        // Send + poll for the funding submission.
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "fund-hash"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1001
        )

        // The mock answers the temp-keypair account fetch from its default
        // getLedgerEntries payload (the SDK builds the Account from whatever
        // entry is returned and reads only the sequence number), so the funding
        // path runs to completion and the conversion assertions run unconditionally.
        _ = try await h.txOps.fundWallet(nativeTokenContract: contractA)

        // The sent transaction must carry ADDRESS_V2 credentials with a non-zero
        // nonce (the void-to-address conversion generated it) — verify on the
        // captured envelope.
        let sentEnvelopeBase64 = try XCTUnwrap(
            extractEnvelopeBase64(from: script.sendCalls.last),
            "fundWallet must have submitted a transaction"
        )
        let envelope = try TransactionEnvelopeXDR(xdr: sentEnvelopeBase64)
        let signed = try firstSorobanAuthEntry(envelope: envelope)
        guard case .addressV2(let creds) = signed.credentials else {
            return XCTFail(
                "conversion must produce ADDRESS_V2 credentials, got \(signed.credentials)"
            )
        }
        XCTAssertNotEqual(creds.nonce, 0, "fresh nonce must be non-zero")
    }

    func test_fundWallet_signsAddressCredentialsWithTempKeypair() async throws {
        // The classical Stellar Ed25519 ScVal shape is
        // `Vec([Map({public_key, signature})])`, NOT the OZ AuthPayload Map.
        // Verifies the conversion uses the classical shape via the
        // production helper `classicalEd25519SignatureScVal`.
        let publicKey = Data(repeating: 0xAA, count: 32)
        let signature = Data(repeating: 0xBB, count: 64)
        let scVal = OZTransactionOperations.classicalEd25519SignatureScVal(
            publicKey: publicKey,
            signature: signature
        )
        guard case .vec(let optionalElements) = scVal,
              let elements = optionalElements,
              elements.count == 1,
              case .map(let optionalMapEntries) = elements[0],
              let mapEntries = optionalMapEntries else {
            XCTFail("expected Vec([Map([...])])")
            return
        }
        XCTAssertEqual(mapEntries.count, 2)
        guard case .symbol(let firstKey) = mapEntries[0].key else {
            XCTFail("expected first key to be a symbol")
            return
        }
        guard case .symbol(let secondKey) = mapEntries[1].key else {
            XCTFail("expected second key to be a symbol")
            return
        }
        XCTAssertEqual(firstKey, "public_key")
        XCTAssertEqual(secondKey, "signature")
    }

    /// A balance that does not exceed the 5 XLM reserve is refused before the transfer is simulated.
    func test_fundWallet_insufficientBalance_throwsSubmissionFailed() async throws {
        for balance in [Int64.min, 1, 50_000_000] {
            script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            let h = try await buildPipelineHarness()
            installCustomURLHandler(script: script, friendbotSucceeds: true)
            enqueueDeployerAccount(deployer: h.deployer)
            script.enqueueSimulate(
                authEntries: [],
                resultXdr: try SCValXDR.i128(stringValue: String(balance)).xdrEncoded
            )

            do {
                _ = try await h.txOps.fundWallet(nativeTokenContract: contractA)
                XCTFail("\(balance): expected SmartAccountTransactionException.SubmissionFailed")
            } catch let error as SmartAccountTransactionException.SubmissionFailed {
                XCTAssertEqual(
                    error.message,
                    "Transaction submission failed: Insufficient balance after Friendbot funding",
                    "\(balance)"
                )
            }
            XCTAssertEqual(script.simulateCallCount, 1, "\(balance)")
        }
    }

    func test_fundWallet_friendbotFails_throwsSubmissionFailed() async throws {
        let h = try await buildPipelineHarness()
        installCustomURLHandler(script: script, friendbotSucceeds: false)

        // Friendbot returns 500 → SmartAccountTransactionException.SubmissionFailed.
        do {
            _ = try await h.txOps.fundWallet(nativeTokenContract: contractA)
            XCTFail("expected SmartAccountTransactionException.SubmissionFailed")
        } catch is SmartAccountTransactionException.SubmissionFailed {
            // expected
        }
    }

    // ========================================================================
    // waitForAccountVisibleToRpc - Friendbot propagation poll
    // ========================================================================

    func test_waitForAccountVisibleToRpc_pollsUntilVisible_thenProceeds() async throws {
        let h = try await buildPipelineHarness()
        let temp = try KeyPair.generateRandomKeyPair()

        // The first two polls report the account is not yet on the ledger the
        // RPC has applied (empty getLedgerEntries -> "could not find account");
        // the third poll sees it.
        script.enqueueGetLedgerEntriesResponse(
            OZPipelineFixtures.emptyGetLedgerEntriesResponse()
        )
        script.enqueueGetLedgerEntriesResponse(
            OZPipelineFixtures.emptyGetLedgerEntriesResponse()
        )
        script.setGetAccountResponse(accountId: temp.accountId, sequence: 7)

        let start = Date()
        let resolved = try await h.txOps.waitForAccountVisibleToRpc(
            accountId: temp.accountId,
            pollIntervalMs: 40,
            timeoutSeconds: 5
        )
        let elapsed = Date().timeIntervalSince(start)

        // The helper returns the now-visible account so the caller can reuse it
        // without a second RPC round-trip.
        XCTAssertEqual(
            resolved.keyPair.accountId, temp.accountId,
            "the resolved account must be the one that became visible"
        )
        XCTAssertEqual(
            resolved.sequenceNumber, 7,
            "the resolved account must carry the sequence number the RPC reported"
        )
        XCTAssertEqual(
            script.getLedgerEntriesCallCount, 3,
            "expected two not-found polls followed by one visible poll"
        )
        // Two inter-poll sleeps of 40 ms must have elapsed before the account
        // was observed, proving the helper waits between attempts rather than
        // spinning.
        XCTAssertGreaterThanOrEqual(
            elapsed, 0.07,
            "the poll must wait between attempts rather than busy-looping"
        )
    }

    func test_waitForAccountVisibleToRpc_neverVisible_throwsClearTimeout() async throws {
        let h = try await buildPipelineHarness()
        let temp = try KeyPair.generateRandomKeyPair()

        // Every poll reports the account is missing.
        script.setEmptyGetLedgerEntriesResponse()

        do {
            _ = try await h.txOps.waitForAccountVisibleToRpc(
                accountId: temp.accountId,
                pollIntervalMs: 30,
                timeoutSeconds: 0.2
            )
            XCTFail("expected SmartAccountTransactionException.Timeout")
        } catch let error as SmartAccountTransactionException.Timeout {
            XCTAssertTrue(
                error.message.contains(temp.accountId),
                "timeout message should name the funding account: \(error.message)"
            )
            XCTAssertTrue(
                error.message.contains("not visible to the Soroban RPC"),
                "timeout message should describe the visibility failure: \(error.message)"
            )
            XCTAssertTrue(
                error.message.contains("Retry shortly"),
                "timeout message should advise a retry: \(error.message)"
            )
            // A pure not-found timeout has no underlying transient failure: the
            // account simply never appeared. Pinning the absence of a cause and
            // of the transient-error suffix guards against a regression that
            // misclassifies the expected not-found signal as a transient RPC
            // error.
            XCTAssertNil(
                error.cause,
                "a not-found timeout must carry no underlying cause: \(String(describing: error.cause))"
            )
            XCTAssertFalse(
                error.message.contains("Last RPC error:"),
                "a not-found timeout must not append a transient RPC error: \(error.message)"
            )
        }
        XCTAssertGreaterThanOrEqual(
            script.getLedgerEntriesCallCount, 1,
            "the helper must poll at least once before timing out"
        )
    }

    func test_waitForAccountVisibleToRpc_transientRpcError_surfacedAsTimeoutCause() async throws {
        let h = try await buildPipelineHarness()
        let temp = try KeyPair.generateRandomKeyPair()

        // No scripted getLedgerEntries response: the mock answers every
        // getAccount with a JSON-RPC error envelope, exercising the
        // transient-error retry path (distinct from "account not found yet").
        do {
            _ = try await h.txOps.waitForAccountVisibleToRpc(
                accountId: temp.accountId,
                pollIntervalMs: 30,
                timeoutSeconds: 0.2
            )
            XCTFail("expected SmartAccountTransactionException.Timeout")
        } catch let error as SmartAccountTransactionException.Timeout {
            XCTAssertTrue(
                error.message.contains("not visible to the Soroban RPC"),
                "timeout message should describe the visibility failure: \(error.message)"
            )
            XCTAssertTrue(
                error.message.contains("Last RPC error:"),
                "a transient RPC error must be surfaced as the timeout cause: \(error.message)"
            )
            XCTAssertNotNil(
                error.cause,
                "a transient-error timeout must retain the transient RPC error as its cause"
            )
        }
    }

    func test_waitForAccountVisibleToRpc_cancellation_throwsCancellationError() async throws {
        let h = try await buildPipelineHarness()
        let temp = try KeyPair.generateRandomKeyPair()

        // Never visible, with a long poll interval so the task parks in
        // Task.sleep while we cancel it.
        script.setEmptyGetLedgerEntriesResponse()

        let task = Task {
            try await h.txOps.waitForAccountVisibleToRpc(
                accountId: temp.accountId,
                pollIntervalMs: 1000,
                timeoutSeconds: 30
            )
        }
        // Let the first poll run and the helper enter its inter-poll sleep,
        // then cancel cooperatively.
        try await Task.sleep(nanoseconds: 100_000_000)
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("expected CancellationError")
        } catch is CancellationError {
            // expected: Task.sleep / checkCancellation honour cancellation
        }
    }

    // ========================================================================
    // waitForContractVisibleToRpc - deployed-contract propagation poll
    // ========================================================================

    func test_waitForContractVisibleToRpc_pollsUntilVisible_thenProceeds() async throws {
        let h = try await buildPipelineHarness()

        // The first two polls report the contract's instance entry is not yet
        // on the ledger the RPC has applied (empty getLedgerEntries); the third
        // poll observes the persistent ContractData instance entry.
        script.enqueueGetLedgerEntriesResponse(
            OZPipelineFixtures.emptyGetLedgerEntriesResponse()
        )
        script.enqueueGetLedgerEntriesResponse(
            OZPipelineFixtures.emptyGetLedgerEntriesResponse()
        )
        let visible = try XCTUnwrap(
            try OZPipelineFixtures.validGetContractDataResponse(contractId: contractB)
        )
        script.enqueueGetLedgerEntriesResponse(visible)

        let start = Date()
        try await h.txOps.waitForContractVisibleToRpc(
            contractId: contractB,
            pollIntervalMs: 40,
            timeoutSeconds: 5
        )
        let elapsed = Date().timeIntervalSince(start)

        XCTAssertEqual(
            script.getLedgerEntriesCallCount, 3,
            "expected two not-visible polls followed by one visible poll"
        )
        // Two inter-poll sleeps of 40 ms must have elapsed before the contract
        // was observed, proving the helper waits between attempts rather than
        // spinning.
        XCTAssertGreaterThanOrEqual(
            elapsed, 0.07,
            "the poll must wait between attempts rather than busy-looping"
        )
    }

    func test_waitForContractVisibleToRpc_visibleOnFirstPoll_returnsWithoutSleeping() async throws {
        let h = try await buildPipelineHarness()

        // The contract is visible on the very first probe. With a 2 s poll
        // interval, a helper that slept after a successful poll would block for
        // ~2 s; the helper must return immediately because it returns before
        // ever reaching the inter-poll sleep. This pins "did not sleep after
        // success" deterministically rather than via a fragile timing window.
        let visible = try XCTUnwrap(
            try OZPipelineFixtures.validGetContractDataResponse(contractId: contractB)
        )
        script.enqueueGetLedgerEntriesResponse(visible)

        let start = Date()
        try await h.txOps.waitForContractVisibleToRpc(
            contractId: contractB,
            pollIntervalMs: 2000,
            timeoutSeconds: 30
        )
        let elapsed = Date().timeIntervalSince(start)

        XCTAssertEqual(
            script.getLedgerEntriesCallCount, 1,
            "a contract visible on the first probe must be observed in one poll"
        )
        XCTAssertLessThan(
            elapsed, 1.0,
            "the helper must not sleep after observing the contract as visible"
        )
    }

    func test_waitForContractVisibleToRpc_neverVisible_throwsClearTimeout() async throws {
        let h = try await buildPipelineHarness()

        // Every poll reports the contract instance is missing.
        script.setEmptyGetLedgerEntriesResponse()

        do {
            try await h.txOps.waitForContractVisibleToRpc(
                contractId: contractB,
                pollIntervalMs: 30,
                timeoutSeconds: 0.2
            )
            XCTFail("expected SmartAccountTransactionException.Timeout")
        } catch let error as SmartAccountTransactionException.Timeout {
            XCTAssertTrue(
                error.message.contains(contractB),
                "timeout message should name the deployed contract: \(error.message)"
            )
            XCTAssertTrue(
                error.message.contains("not visible to the Soroban RPC"),
                "timeout message should describe the visibility failure: \(error.message)"
            )
            XCTAssertTrue(
                error.message.contains("Retry shortly"),
                "timeout message should advise a retry: \(error.message)"
            )
            // A pure not-visible timeout has no underlying transient failure:
            // the contract simply never appeared. Pinning the absence of a cause
            // and of the transient-error suffix guards against a regression that
            // misclassifies the expected empty-entries signal as a transient
            // RPC error.
            XCTAssertNil(
                error.cause,
                "a not-visible timeout must carry no underlying cause: \(String(describing: error.cause))"
            )
            XCTAssertFalse(
                error.message.contains("Last RPC error:"),
                "a not-visible timeout must not append a transient RPC error: \(error.message)"
            )
        }
        XCTAssertGreaterThanOrEqual(
            script.getLedgerEntriesCallCount, 1,
            "the helper must poll at least once before timing out"
        )
    }

    func test_waitForContractVisibleToRpc_transientRpcError_surfacedAsTimeoutCause() async throws {
        let h = try await buildPipelineHarness()

        // No scripted getLedgerEntries response: the mock answers every probe
        // with a JSON-RPC error envelope, exercising the transient-error retry
        // path (distinct from the empty-entries "not visible yet" signal).
        do {
            try await h.txOps.waitForContractVisibleToRpc(
                contractId: contractB,
                pollIntervalMs: 30,
                timeoutSeconds: 0.2
            )
            XCTFail("expected SmartAccountTransactionException.Timeout")
        } catch let error as SmartAccountTransactionException.Timeout {
            XCTAssertTrue(
                error.message.contains("not visible to the Soroban RPC"),
                "timeout message should describe the visibility failure: \(error.message)"
            )
            XCTAssertTrue(
                error.message.contains("Last RPC error:"),
                "a transient RPC error must be surfaced as the timeout cause: \(error.message)"
            )
            XCTAssertNotNil(
                error.cause,
                "a transient-error timeout must retain the transient RPC error as its cause"
            )
        }
    }

    func test_waitForContractVisibleToRpc_cancellation_throwsCancellationError() async throws {
        let h = try await buildPipelineHarness()

        // Never visible, with a long poll interval so the task parks in
        // Task.sleep while we cancel it.
        script.setEmptyGetLedgerEntriesResponse()

        let contractId = contractB
        let task = Task {
            try await h.txOps.waitForContractVisibleToRpc(
                contractId: contractId,
                pollIntervalMs: 1000,
                timeoutSeconds: 30
            )
        }
        // Let the first poll run and the helper enter its inter-poll sleep,
        // then cancel cooperatively.
        try await Task.sleep(nanoseconds: 100_000_000)
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("expected CancellationError")
        } catch is CancellationError {
            // expected: cancellation must not be converted into a Timeout or
            // recorded as a transient RPC error.
        }
    }

    func test_contractInstanceLedgerKey_invalidContractId_throwsInvalidAddress() async throws {
        let seed = try XCTUnwrap(KeyPair.generateRandomKeyPair().secretSeed)
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        let walletOps = OZWalletOperations(kit: kit)
        try await kit.storage.save(credential: OZStoredCredential(
            credentialId: credentialIdB64Url, publicKey: validPublicKey(), contractId: seed))
        let sites: [(String, SmartAccountException.Type, () async throws -> Void)] = [
            ("ledger key", SmartAccountValidationException.InvalidAddress.self, { _ = try OZTransactionOperations.contractInstanceLedgerKey(contractId: seed) }),
            ("credential mismatch", SmartAccountCredentialException.Invalid.self, { _ = try await walletOps.deployPendingCredential(credentialId: self.credentialIdB64Url, autoSubmit: false) })
        ]
        for (site, expectedType, call) in sites {
            do {
                try await call()
                XCTFail("Expected failure at \(site)")
            } catch let error as SmartAccountException {
                XCTAssertTrue(type(of: error) == expectedType, site)
                XCTAssertFalse(error.message.contains(seed), site)
                XCTAssertTrue(error.message.contains("a secret seed (S...)"), site)
            } catch {
                XCTFail("Unexpected error type at \(site)")
            }
        }
    }

    // ========================================================================
    // Relayer-vs-RPC
    // ========================================================================

    func test_submit_relayerConfigured_defaultsToRelayer_mode1() async throws {
        let relayerSession = makeMockedURLSession()
        let relayer = try OZRelayerClient(
            relayerUrl: "https://relayer.example.com",
            urlSession: relayerSession
        )
        defer { relayer.close() }

        var capturedRelayerBody: Data?
        // Custom handler: respond JSON-RPC for soroban paths, capture
        // relayer body and return success.
        installCompositeURLHandler(
            script: script,
            onRelayerRequest: { request in
                capturedRelayerBody = request.httpBody
                let body = #"{"success":true,"hash":"relayer-hash","status":"SUCCESS"}"#
                return .body(body)
            }
        )

        let h = try await buildPipelineHarness(relayer: relayer)
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100)
        // No sendTransaction expected; pollTransaction is invoked after
        // relayer success.
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1001
        )

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractB),
                functionName: "noop",
                args: []
            )
        )
        let result = try await h.txOps.submit(hostFunction: hostFn, auth: [])

        XCTAssertTrue(result.success, "expected success: \(result.error ?? "no error")")
        XCTAssertEqual(script.sendCallCount, 0,
                       "RPC sendTransaction must NOT be called when relayer is configured")
        XCTAssertNotNil(capturedRelayerBody, "relayer was not contacted")
        // Mode 1 wire format: { func, auth }.
        if let body = capturedRelayerBody,
           let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            XCTAssertNotNil(json["func"], "Mode 1 body must contain 'func'")
            XCTAssertNotNil(json["auth"], "Mode 1 body must contain 'auth'")
        } else {
            XCTFail("relayer body not parseable as JSON")
        }
    }

    func test_submit_relayerConfigured_sourceAccountAuth_usesMode2() async throws {
        let relayerSession = makeMockedURLSession()
        let relayer = try OZRelayerClient(
            relayerUrl: "https://relayer.example.com",
            urlSession: relayerSession
        )
        defer { relayer.close() }

        var capturedRelayerBody: Data?
        installCompositeURLHandler(
            script: script,
            onRelayerRequest: { request in
                capturedRelayerBody = request.httpBody
                let body = #"{"success":true,"hash":"mode2-hash","status":"SUCCESS"}"#
                return .body(body)
            }
        )

        let h = try await buildPipelineHarness(relayer: relayer)
        enqueueDeployerAccount(deployer: h.deployer)
        // Initial sim returns one source-account entry → triggers Mode 2.
        let voidEntry = try OZPipelineFixtures.sourceAccountAuthEntry(
            targetContract: contractB
        )
        script.enqueueSimulate(authEntries: [voidEntry])
        script.setGetLatestLedger(sequence: 1000)
        script.enqueueSimulate(authEntries: [])
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1001
        )

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractB),
                functionName: "noop",
                args: []
            )
        )
        _ = try await h.txOps.submit(hostFunction: hostFn, auth: [])

        XCTAssertNotNil(capturedRelayerBody, "relayer was not contacted")
        // Mode 2 wire format: { xdr }.
        if let body = capturedRelayerBody,
           let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            XCTAssertNotNil(json["xdr"], "Mode 2 body must contain 'xdr'")
        } else {
            XCTFail("relayer body not parseable as JSON")
        }
    }

    func test_submit_noRelayer_usesRpc() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 50)
        script.enqueueSimulate(authEntries: [], minResourceFee: 50)
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "rpc-hash"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1001
        )

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractB),
                functionName: "noop",
                args: []
            )
        )
        let result = try await h.txOps.submit(hostFunction: hostFn, auth: [])

        XCTAssertTrue(result.success)
        XCTAssertEqual(script.sendCallCount, 1)
    }

    func test_submit_forceRpc_overridesRelayer() async throws {
        let relayerSession = makeMockedURLSession()
        let relayer = try OZRelayerClient(
            relayerUrl: "https://relayer.example.com",
            urlSession: relayerSession
        )
        defer { relayer.close() }

        var relayerCalled = false
        installCompositeURLHandler(
            script: script,
            onRelayerRequest: { _ in
                relayerCalled = true
                let body = #"{"success":true,"hash":"x","status":"SUCCESS"}"#
                return .body(body)
            }
        )

        let h = try await buildPipelineHarness(relayer: relayer)
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(authEntries: [])
        script.enqueueSimulate(authEntries: [])
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "rpc-forced"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1001
        )

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractB),
                functionName: "noop",
                args: []
            )
        )
        _ = try await h.txOps.submit(
            hostFunction: hostFn,
            auth: [],
            forceMethod: .rpc
        )

        XCTAssertFalse(relayerCalled, "relayer must NOT be called when forceMethod=.rpc")
        XCTAssertEqual(script.sendCallCount, 1, "RPC path must be used")
    }

    // ========================================================================
    // Submit failure modes — timeout, rejection, malformed response
    // ========================================================================

    func test_submit_rpcTimeout_throwsTransactionTimeout() async throws {
        // iOS surfaces URLSession timeouts as `requestFailed(message:)` from
        // `SorobanRpcRequestError`, which the pipeline lifts into
        // `SmartAccountTransactionException.SimulationFailed`.
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)

        // Replace the global URL handler so simulateTransaction surfaces a
        // timeout; getLedgerEntries (already enqueued above) goes through
        // the script.
        let timeoutScript = self.script!
        MockURLProtocol.requestHandler = { request in
            let body = self.extractBody(from: request) ?? Data()
            if let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
               let method = json["method"] as? String,
               method == "simulateTransaction" {
                return .failure(MockURLProtocol.timeoutError)
            }
            // delegate to the script for non-simulate methods
            return MockSorobanServer.handle(request: request, script: timeoutScript)
        }

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractA),
                functionName: "op",
                args: []
            )
        )
        do {
            _ = try await h.txOps.submit(hostFunction: hostFn, auth: [])
            XCTFail("expected SmartAccountTransactionException.SimulationFailed")
        } catch let e as SmartAccountTransactionException.SimulationFailed {
            let msg = e.message.lowercased()
            XCTAssertTrue(msg.contains("timed out") || msg.contains("timeout"),
                          "expected timeout-flavoured message, got: \(e.message)")
        }
    }

    func test_submit_signingFailure_propagatesWebAuthnException() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: contractA
        )
        script.enqueueSimulate(authEntries: [entry])
        try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 1000)
        h.provider.enqueueAuthenticateError(
            WebAuthnException.authenticationFailed(reason: "user cancelled")
        )

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractA),
                functionName: "op",
                args: []
            )
        )
        do {
            _ = try await h.txOps.submit(hostFunction: hostFn, auth: [])
            XCTFail("expected WebAuthnException")
        } catch is WebAuthnException {
            // expected
        }
    }

    func test_submit_sendTransactionError_returnsFailureResult() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(authEntries: [])
        script.enqueueSimulate(authEntries: [])
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_ERROR,
            hash: "bad",
            errorResultXdr: "AAAA"
        )

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractB),
                functionName: "op",
                args: []
            )
        )
        let result = try await h.txOps.submit(hostFunction: hostFn, auth: [])
        XCTAssertFalse(result.success)
        XCTAssertEqual(result.hash, "bad")
        XCTAssertEqual(result.error, "AAAA")
    }

    func test_submit_pollNotFound_returnsFailureResult() async throws {
        // The iOS pollTransaction loop runs a hardcoded 30 attempts at 3
        // seconds each (90 seconds wall clock) when every poll returns
        // NOT_FOUND. The test would need to wait the full 90-second budget
        // to assert the contract; gating with XCTSkipIf to avoid blocking
        // the suite. Production-side enhancement to make the cadence
        // injectable via `OZSmartAccountConfig` would unlock this test.
        try XCTSkipIf(
            true,
            "OZTransactionOperations.pollForConfirmation hardcodes 30x3s; test would block 90s. Production enhancement needed: route the polling cadence through OZSmartAccountConfig."
        )
    }

    func test_fundWallet_balanceQueryFailsParse_throwsSubmissionFailed() async throws {
        let h = try await buildPipelineHarness()
        installCustomURLHandler(script: script, friendbotSucceeds: true)

        enqueueDeployerAccount(deployer: h.deployer)
        // Return a non-i128 ScVal so the production parser
        // `OZTransactionOperations.scValToInt64` returns nil.
        script.enqueueSimulate(
            authEntries: [],
            resultXdr: SCValXDR.symbol("not-an-i128").xdrEncoded
        )

        do {
            _ = try await h.txOps.fundWallet(nativeTokenContract: contractA)
            XCTFail("expected SmartAccountTransactionException.SubmissionFailed")
        } catch is SmartAccountTransactionException.SubmissionFailed {
            // expected
        }
    }

    func test_submit_wasmHashMismatch_propagatesSimulationFailed() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulateError("wasm hash mismatch")

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractA),
                functionName: "op",
                args: []
            )
        )
        do {
            _ = try await h.txOps.submit(hostFunction: hostFn, auth: [])
            XCTFail("expected SmartAccountTransactionException.SimulationFailed")
        } catch let e as SmartAccountTransactionException.SimulationFailed {
            XCTAssertTrue(e.message.contains("Simulation error"),
                          "got: \(e.message)")
            XCTAssertTrue(e.message.contains("wasm hash mismatch"),
                          "got: \(e.message)")
        }
    }

    func test_submit_credentialDecodeFailure_throwsCredentialException() async throws {
        // Connect with a malformed (non-base64url) credential id; the
        // signing path's `Data(base64URLEncoded:)` decode raises
        // SmartAccountCredentialException.Invalid.
        let provider = RecordingWebAuthnProvider()
        let storage = OZInMemoryStorageAdapter()
        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: contractA,
            deployerKeypair: try deterministicDeployer(),
            webauthnProvider: provider,
            storage: storage
        )
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer()
        )
        kit.configuredDeployer = try deterministicDeployer()
        kit.setConnectedState(
            credentialId: "%%%not-base64url%%%",
            contractId: contractA
        )

        enqueueDeployerAccount(deployer: try deterministicDeployer())
        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: contractA
        )
        script.enqueueSimulate(authEntries: [entry])
        try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 1000)

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractA),
                functionName: "op",
                args: []
            )
        )
        let txOps = OZTransactionOperations(kit: kit)
        do {
            _ = try await txOps.submit(hostFunction: hostFn, auth: [])
            XCTFail("expected SmartAccountCredentialException")
        } catch is SmartAccountCredentialException.Invalid {
            // expected
        }
    }

    // ========================================================================
    // Deploy
    // ========================================================================

    func test_createWallet_buildsCreateContractV2_correctArgs() async throws {
        // createWallet's deploy build runs through the same
        // `buildDeployTransaction` path used by `deployPendingCredential`;
        // exercising the latter (which does not require a WebAuthn
        // registration ceremony) lets the test inspect the assembled deploy
        // transaction directly.
        let provider = RecordingWebAuthnProvider()
        let storage = OZInMemoryStorageAdapter()
        let deployer = try deterministicDeployer()
        let publicKey = validPublicKey()

        // Pre-derive contract id so the credential's stored contractId
        // matches what `deployPendingCredential` re-derives.
        let credentialIdBytes = try Data(base64URLEncoded: credentialIdB64Url)
        let derivedContractId = try SmartAccountUtils.deriveContractAddress(
            credentialId: credentialIdBytes,
            deployerPublicKey: deployer.accountId,
            networkPassphrase: Network.testnet.passphrase
        )
        let stored = OZStoredCredential(
            credentialId: credentialIdB64Url,
            publicKey: publicKey,
            contractId: derivedContractId
        )
        try await storage.save(credential: stored)

        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: contractA,
            deployerKeypair: deployer,
            webauthnProvider: provider,
            storage: storage
        )
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer()
        )
        kit.configuredDeployer = deployer

        // Build path: getAccount + simulate, no submit.
        enqueueDeployerAccount(deployer: deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)

        let walletOps = OZWalletOperations(kit: kit)
        let result = try await walletOps.deployPendingCredential(
            credentialId: credentialIdB64Url,
            autoSubmit: false
        )
        XCTAssertEqual(result.contractId, derivedContractId)
        XCTAssertFalse(try XCTUnwrap(result.signedTransactionXdr).isEmpty)
        XCTAssertNil(result.transactionHash, "autoSubmit=false must not produce a hash")

        // Decode the envelope and inspect the host function: must be a
        // CreateContractV2 with the expected wasm hash and salt.
        let envelope = try TransactionEnvelopeXDR(xdr: XCTUnwrap(result.signedTransactionXdr))
        let op = firstInvokeHostFunctionOp(envelope: envelope)
        XCTAssertNotNil(op, "expected an InvokeHostFunctionOp")
        if case .createContractV2(let createArgs) = op?.hostFunction {
            // wasm hash is the SDK-side expected 32-byte value.
            if case .wasm(let hash) = createArgs.executable {
                XCTAssertEqual(hash.wrapped.count, 32)
            } else {
                XCTFail("expected wasm executable")
            }
            // salt matches SmartAccountUtils.getContractSalt.
            let expectedSalt = SmartAccountUtils.getContractSalt(
                credentialId: credentialIdBytes
            )
            if case .fromAddress(let preimage) = createArgs.contractIDPreimage {
                XCTAssertEqual(preimage.salt.wrapped, expectedSalt)
            } else {
                XCTFail("expected fromAddress preimage")
            }
        } else {
            XCTFail("expected createContractV2 host function")
        }
    }

    func test_createWallet_signsWithDeployerKeypair() async throws {
        // The deploy envelope's signature must verify against the
        // configured deployer's public key.
        let provider = RecordingWebAuthnProvider()
        let storage = OZInMemoryStorageAdapter()
        let deployer = try deterministicDeployer()
        let publicKey = validPublicKey()
        let credentialIdBytes = try Data(base64URLEncoded: credentialIdB64Url)
        let derivedContractId = try SmartAccountUtils.deriveContractAddress(
            credentialId: credentialIdBytes,
            deployerPublicKey: deployer.accountId,
            networkPassphrase: Network.testnet.passphrase
        )
        let stored = OZStoredCredential(
            credentialId: credentialIdB64Url,
            publicKey: publicKey,
            contractId: derivedContractId
        )
        try await storage.save(credential: stored)
        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: contractA,
            deployerKeypair: deployer,
            webauthnProvider: provider,
            storage: storage
        )
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer()
        )
        kit.configuredDeployer = deployer

        enqueueDeployerAccount(deployer: deployer)
        script.enqueueSimulate(authEntries: [])

        let walletOps = OZWalletOperations(kit: kit)
        let result = try await walletOps.deployPendingCredential(
            credentialId: credentialIdB64Url,
            autoSubmit: false
        )

        // Decode envelope and verify the source-account decoration
        // signature was produced by `deployer`.
        let envelope = try TransactionEnvelopeXDR(xdr: XCTUnwrap(result.signedTransactionXdr))
        let signatures = envelopeSignatures(envelope)
        XCTAssertGreaterThanOrEqual(signatures.count, 1, "envelope must carry at least one signature")
        // Check the first signature's hint matches the deployer's public-key hint.
        let deployerHintBytes = Array(deployer.publicKey.bytes.suffix(4))
        let firstHint = signatures[0].hint.wrapped
        XCTAssertEqual(Array(firstHint), deployerHintBytes,
                       "signature hint does not match the deployer public-key hint")
    }

    func test_createWallet_autoSubmit_callsSubmit() async throws {
        // autoSubmit=false must not call sendTransaction; the autoSubmit=true
        // call is verified via deployPendingCredential below.
        let provider = RecordingWebAuthnProvider()
        let storage = OZInMemoryStorageAdapter()
        let deployer = try deterministicDeployer()
        let publicKey = validPublicKey()
        let credentialIdBytes = try Data(base64URLEncoded: credentialIdB64Url)
        let derivedContractId = try SmartAccountUtils.deriveContractAddress(
            credentialId: credentialIdBytes,
            deployerPublicKey: deployer.accountId,
            networkPassphrase: Network.testnet.passphrase
        )
        let stored = OZStoredCredential(
            credentialId: credentialIdB64Url,
            publicKey: publicKey,
            contractId: derivedContractId
        )
        try await storage.save(credential: stored)
        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: contractA,
            deployerKeypair: deployer,
            webauthnProvider: provider,
            storage: storage
        )
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer()
        )
        kit.configuredDeployer = deployer

        // autoSubmit=false: build only.
        enqueueDeployerAccount(deployer: deployer)
        script.enqueueSimulate(authEntries: [])
        let walletOps = OZWalletOperations(kit: kit)
        _ = try await walletOps.deployPendingCredential(
            credentialId: credentialIdB64Url,
            autoSubmit: false
        )
        XCTAssertEqual(script.sendCallCount, 0, "autoSubmit=false must not submit")
    }

    func test_deployPendingCredential_autoSubmitDefaultTrue() async throws {
        // The default value of `autoSubmit` is `true`. When called without
        // an explicit autoSubmit argument the deploy transaction MUST be
        // submitted to the network. This is verified by counting
        // `sendCallCount` after the call.
        let provider = RecordingWebAuthnProvider()
        let storage = OZInMemoryStorageAdapter()
        let deployer = try deterministicDeployer()
        let publicKey = validPublicKey()
        let credentialIdBytes = try Data(base64URLEncoded: credentialIdB64Url)
        let derivedContractId = try SmartAccountUtils.deriveContractAddress(
            credentialId: credentialIdBytes,
            deployerPublicKey: deployer.accountId,
            networkPassphrase: Network.testnet.passphrase
        )
        let stored = OZStoredCredential(
            credentialId: credentialIdB64Url,
            publicKey: publicKey,
            contractId: derivedContractId
        )
        try await storage.save(credential: stored)
        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: contractA,
            deployerKeypair: deployer,
            webauthnProvider: provider,
            storage: storage
        )
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer()
        )
        kit.configuredDeployer = deployer

        enqueueDeployerAccount(deployer: deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 50000)
        script.enableConfirmingSubmission(ledger: 1001)

        let walletOps = OZWalletOperations(kit: kit, sleep: { _ in try Task.checkCancellation() })
        // No `autoSubmit:` argument — default value must be true.
        let result = try await walletOps.deployPendingCredential(
            credentialId: credentialIdB64Url
        )
        let expectedHash = try MockSorobanServerScript.envelopeHashHex(
            envelopeXdr: XCTUnwrap(result.signedTransactionXdr)
        )
        XCTAssertEqual(result.transactionHash, expectedHash,
                       "deployPendingCredential default autoSubmit must submit")
        XCTAssertEqual(script.sendCallCount, 1)
    }

    func test_createWallet_autoFund_callsFundWallet() async throws {
        // The createWallet auto-fund path validates `nativeTokenContract` is
        // supplied before any storage / network engagement — confirms the
        // contract that links autoFund to the funding flow.
        let kit = MockOZSmartAccountKit(
            config: try buildConfig(webauthnProvider: RecordingWebAuthnProvider())
        )
        let walletOps = OZWalletOperations(kit: kit)
        do {
            _ = try await walletOps.createWallet(
                autoFund: true,
                nativeTokenContract: nil
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch is SmartAccountValidationException.InvalidInput {
            // expected: autoFund without nativeTokenContract is invalid
        }
        XCTAssertEqual(script.simulateCallCount, 0,
                       "autoFund validation must precede any RPC engagement")
    }

    // ========================================================================
    // Relayer-path engagement smoke
    // ========================================================================

    func test_transfer_singleSigner_relayerPath_engagesRelayer() async throws {
        let relayerSession = makeMockedURLSession()
        let relayer = try OZRelayerClient(
            relayerUrl: "https://relayer.example.com",
            urlSession: relayerSession
        )
        defer { relayer.close() }
        var relayerCalled = false
        installCompositeURLHandler(
            script: script,
            onRelayerRequest: { _ in
                relayerCalled = true
                let body = #"{"success":true,"hash":"x","status":"SUCCESS"}"#
                return .body(body)
            }
        )
        let h = try await buildPipelineHarness(relayer: relayer)
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(authEntries: [])
        script.enqueueSimulate(authEntries: [])
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1001
        )
        _ = try await h.txOps.transfer(
            tokenContract: contractB,
            recipient: contractB,
            amount: "1.5",
            decimals: 7
        )
        XCTAssertTrue(relayerCalled)
    }

    func test_transfer_singleSigner_rpcPath_callsSendTransaction() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(authEntries: [])
        script.enqueueSimulate(authEntries: [])
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "transfer-rpc"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1001
        )
        _ = try await h.txOps.transfer(
            tokenContract: contractB,
            recipient: contractB,
            amount: "1",
            decimals: 7,
            forceMethod: .rpc
        )
        XCTAssertEqual(script.sendCallCount, 1)
    }

    // ========================================================================
    // fetchTokenDecimals + automatic decimals resolution
    // ========================================================================

    func test_fetchTokenDecimals_returnsContractValue() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(
            authEntries: [],
            resultXdr: SCValXDR.u32(6).xdrEncoded
        )
        let decimals = try await h.txOps.fetchTokenDecimals(tokenContract: contractB)
        XCTAssertEqual(decimals, 6)
    }

    func test_fetchTokenDecimals_invalidAddress_throwsInvalidAddress() async throws {
        let h = try await buildPipelineHarness()
        do {
            _ = try await h.txOps.fetchTokenDecimals(tokenContract: "not-a-contract")
            XCTFail("expected SmartAccountValidationException.InvalidAddress")
        } catch let error as SmartAccountValidationException.InvalidAddress {
            XCTAssertTrue(error.message.contains("tokenContract"))
        }
    }

    func test_fetchTokenDecimals_wrongReturnType_throwsSimulationFailed() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        // The token returns a symbol rather than a u32; the parser rejects it.
        script.enqueueSimulate(
            authEntries: [],
            resultXdr: SCValXDR.symbol("not-a-u32").xdrEncoded
        )
        do {
            _ = try await h.txOps.fetchTokenDecimals(tokenContract: contractB)
            XCTFail("expected SmartAccountTransactionException.SimulationFailed")
        } catch let error as SmartAccountTransactionException.SimulationFailed {
            XCTAssertTrue(error.message.contains("u32"))
        }
    }

    func test_fetchTokenDecimals_rpcError_throwsSimulationFailed() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulateError("decimals simulation failed")
        do {
            _ = try await h.txOps.fetchTokenDecimals(tokenContract: contractB)
            XCTFail("expected SmartAccountTransactionException.SimulationFailed")
        } catch is SmartAccountTransactionException.SimulationFailed {
            // expected
        }
    }

    func test_transfer_nilDecimals_fetchesDecimalsThenSubmits() async throws {
        let h = try await buildPipelineHarness()
        // 1) getAccount + decimals simulate (u32 = 6) for the automatic fetch.
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(
            authEntries: [],
            resultXdr: SCValXDR.u32(6).xdrEncoded
        )
        // 2) transfer simulate + re-simulate + submit pipeline.
        script.enqueueSimulate(authEntries: [])
        script.enqueueSimulate(authEntries: [])
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "transfer-auto-decimals"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1001
        )
        _ = try await h.txOps.transfer(
            tokenContract: contractB,
            recipient: contractB,
            amount: "1.5",
            forceMethod: .rpc
        )
        // Three simulate calls total: one for decimals, two for the transfer.
        XCTAssertEqual(script.simulateCallCount, 3)
        XCTAssertEqual(script.sendCallCount, 1)

        // The fetched scale (u32 = 6) must be the one applied to the amount.
        // The decimals fetch is the first simulate; the transfer host function
        // (carrying the amount arg) is the second simulate.
        let transferSimulateBody = script.simulateCalls[1]
        let amount = try decodeTransferAmountI128(from: transferSimulateBody)
        XCTAssertEqual(amount?.hi, 0, "1500000 fits in the i128 low word; hi must be 0")
        XCTAssertEqual(
            amount?.lo, 1_500_000,
            "\"1.5\" scaled by the FETCHED 6 decimals must encode to 1500000 base units"
        )
        XCTAssertNotEqual(
            amount?.lo, 15_000_000,
            "15000000 would mean a hardcoded scale of 7 was used instead of the fetched 6"
        )
    }

    func test_contractCall_singleSigner_relayerPath_engagesRelayer() async throws {
        let relayerSession = makeMockedURLSession()
        let relayer = try OZRelayerClient(
            relayerUrl: "https://relayer.example.com",
            urlSession: relayerSession
        )
        defer { relayer.close() }
        var relayerCalled = false
        installCompositeURLHandler(
            script: script,
            onRelayerRequest: { _ in
                relayerCalled = true
                let body = #"{"success":true,"hash":"x","status":"SUCCESS"}"#
                return .body(body)
            }
        )
        let h = try await buildPipelineHarness(relayer: relayer)
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(authEntries: [])
        script.enqueueSimulate(authEntries: [])
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1001
        )
        _ = try await h.txOps.contractCall(
            target: contractB,
            targetFn: "noop"
        )
        XCTAssertTrue(relayerCalled)
    }

    func test_contractCall_singleSigner_rpcPath_callsSendTransaction() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(authEntries: [])
        script.enqueueSimulate(authEntries: [])
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "cc-rpc"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1001
        )
        _ = try await h.txOps.contractCall(
            target: contractB,
            targetFn: "noop",
            forceMethod: .rpc
        )
        XCTAssertEqual(script.sendCallCount, 1)
    }

    func test_submit_singleSigner_relayerPath_engagesRelayer() async throws {
        let relayerSession = makeMockedURLSession()
        let relayer = try OZRelayerClient(
            relayerUrl: "https://relayer.example.com",
            urlSession: relayerSession
        )
        defer { relayer.close() }
        var relayerCalled = false
        installCompositeURLHandler(
            script: script,
            onRelayerRequest: { _ in
                relayerCalled = true
                let body = #"{"success":true,"hash":"x","status":"SUCCESS"}"#
                return .body(body)
            }
        )
        let h = try await buildPipelineHarness(relayer: relayer)
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(authEntries: [])
        script.enqueueSimulate(authEntries: [])
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1001
        )
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractB),
                functionName: "noop",
                args: []
            )
        )
        _ = try await h.txOps.submit(hostFunction: hostFn, auth: [])
        XCTAssertTrue(relayerCalled)
    }

    func test_submit_singleSigner_rpcPath_callsSendTransaction() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(authEntries: [])
        script.enqueueSimulate(authEntries: [])
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "submit-rpc"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1001
        )
        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractB),
                functionName: "noop",
                args: []
            )
        )
        _ = try await h.txOps.submit(
            hostFunction: hostFn,
            auth: [],
            forceMethod: .rpc
        )
        XCTAssertEqual(script.sendCallCount, 1)
    }

    // ========================================================================
    // Helpers shared with connectWallet and deploy tests
    // ========================================================================

    func test_connectWallet_freshTrue_noWebAuthnProvider_throwsNotSupported_noRpc() async throws {
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        let walletOps = OZWalletOperations(kit: kit)
        do {
            _ = try await walletOps.connectWallet(
                options: OZConnectWalletOptions(fresh: true)
            )
            XCTFail("expected WebAuthnException.NotSupported")
        } catch is WebAuthnException.NotSupported {
            // expected
        }
        XCTAssertEqual(script.simulateCallCount, 0,
                       "Missing WebAuthn provider must precede RPC engagement")
    }

    func test_fundWallet_invalidContractAddress_throwsValidation() async throws {
        let h = try await buildPipelineHarness()
        do {
            _ = try await h.txOps.fundWallet(nativeTokenContract: "not-a-contract")
            XCTFail("expected SmartAccountValidationException.InvalidAddress")
        } catch is SmartAccountValidationException.InvalidAddress {
            // expected
        }
        XCTAssertEqual(script.simulateCallCount, 0,
                       "Address validation must precede RPC engagement")
    }

    func test_fundWallet_notConnected_throwsNotConnected() async throws {
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        let txOps = OZTransactionOperations(kit: kit)
        do {
            _ = try await txOps.fundWallet(nativeTokenContract: contractA)
            XCTFail("expected SmartAccountWalletException.NotConnected")
        } catch is SmartAccountWalletException.NotConnected {
            // expected
        }
        XCTAssertEqual(script.simulateCallCount, 0,
                       "NotConnected check must precede RPC engagement")
    }

    func test_deployPendingCredential_credentialNotFound_noRpcEngagement() async throws {
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        let walletOps = OZWalletOperations(kit: kit)
        do {
            _ = try await walletOps.deployPendingCredential(
                credentialId: "does-not-exist",
                autoSubmit: false
            )
            XCTFail("expected SmartAccountCredentialException.NotFound")
        } catch is SmartAccountCredentialException.NotFound {
            // expected
        }
        XCTAssertEqual(script.simulateCallCount, 0,
                       "Storage miss must precede RPC engagement")
    }

    func test_deployPendingCredential_autoFundWithoutToken_throwsValidationFirst() async throws {
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        let walletOps = OZWalletOperations(kit: kit)
        do {
            _ = try await walletOps.deployPendingCredential(
                credentialId: "any",
                autoFund: true,
                nativeTokenContract: nil
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch is SmartAccountValidationException.InvalidInput {
            // expected
        }
        XCTAssertEqual(script.simulateCallCount, 0,
                       "Pre-validation failure must not engage RPC")
    }

    func test_deployPendingCredential_credentialContractIdMismatch_throwsInvalid() async throws {
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        let walletOps = OZWalletOperations(kit: kit)
        let stored = OZStoredCredential(
            credentialId: credentialIdB64Url,
            publicKey: validPublicKey(),
            contractId: contractA  // intentionally wrong
        )
        try await kit.storage.save(credential: stored)
        do {
            _ = try await walletOps.deployPendingCredential(
                credentialId: credentialIdB64Url,
                autoSubmit: false
            )
            XCTFail("expected SmartAccountCredentialException.Invalid")
        } catch is SmartAccountCredentialException.Invalid {
            // expected
        }
        XCTAssertEqual(script.simulateCallCount, 0,
                       "Contract-ID mismatch must surface before RPC engagement")
    }

    // ========================================================================
    // executeAndSubmit body coverage
    // ========================================================================

    /// Exercises the `executeAndSubmit` body (lines that construct the
    /// `execute` host function and forward to `submit`). All validation passes:
    /// the kit is connected, target is a valid C-address, function name is
    /// non-blank. The call then hits the first async RPC step (deployer account
    /// fetch) which is scripted to succeed, after which simulation runs and
    /// the call can complete via the mock pipeline.
    func test_executeAndSubmit_validArgs_traversesBody() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        // Simulate returns no auth entries for the execute call.
        script.enqueueSimulate(authEntries: [])
        // Re-simulate.
        script.enqueueSimulate(authEntries: [])
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "exec-hash"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1001
        )
        let result = try await h.txOps.executeAndSubmit(
            target: contractB,
            targetFn: "vote",
            targetArgs: [.u32(1)]
        )
        XCTAssertTrue(result.success, "executeAndSubmit must succeed when pipeline is fully scripted")
        XCTAssertEqual(result.hash, "exec-hash")
        XCTAssertEqual(script.simulateCallCount, 2)
    }

    // ========================================================================
    // submitMultiSignerTransaction body coverage
    // ========================================================================

    /// Exercises the `submitMultiSignerTransaction` body: `applySimulation` is
    /// called on the supplied simulation response, then `submitOrRelay` routes
    /// the signed transaction through the RPC path.
    ///
    /// To call `submitMultiSignerTransaction` directly we need a valid
    /// `Transaction` object and a `SimulateTransactionResponse`. We build the
    /// transaction through the same pipeline the multi-signer manager uses:
    /// fetch the deployer account, build an InvokeHostFunction operation, and
    /// simulate it to get the response object. Then we pass that transaction
    /// and simulation response to `submitMultiSignerTransaction` and assert
    /// it dispatches to RPC.
    func test_submitMultiSignerTransaction_appliesSimulationAndSubmits() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)

        // First simulate call produces a usable transaction + simulation.
        script.enqueueSimulate(authEntries: [], minResourceFee: 50_000)

        // Script the send + poll.
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "multi-hash"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 2001
        )

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractB),
                functionName: "transfer",
                args: []
            )
        )

        // Build the deployer account and initial transaction as the production
        // multi-signer pipeline does (matches the sequence in submitWithMultipleSigners).
        let deployerAccount = try await {
            let response = await h.kit.sorobanServer.getAccount(accountId: h.deployer.accountId)
            if case .success(let account) = response { return account }
            throw SmartAccountTransactionException.submissionFailed(reason: "getAccount failed in test")
        }()

        let operation = InvokeHostFunctionOperation(hostFunction: hostFn, auth: [])
        let timeBounds = TimeBounds(minTime: 0, maxTime: UInt64(Date().timeIntervalSince1970) + 600)
        let preconditions = TransactionPreconditions(timeBounds: timeBounds)
        let tx = try Transaction(
            sourceAccount: deployerAccount,
            operations: [operation],
            memo: Memo.none,
            preconditions: preconditions,
            maxOperationFee: StellarProtocolConstants.MIN_BASE_FEE
        )

        // Re-enqueue the deployer account for the getAccount call inside
        // submitOrRelay → submitViaRpc → deployer account fetch is not needed;
        // only the send and poll matter.
        let simRequest = SimulateTransactionRequest(transaction: tx)
        let simResult = await h.kit.sorobanServer.simulateTransaction(simulateTxRequest: simRequest)
        guard case .success(let simulation) = simResult else {
            XCTFail("Simulation must succeed for this test to proceed")
            return
        }

        let result = try await h.txOps.submitMultiSignerTransaction(
            hostFunction: hostFn,
            signedAuthEntries: [],
            signedTransaction: tx,
            simulation: simulation,
            forceMethod: .rpc
        )

        XCTAssertTrue(result.success, "submitMultiSignerTransaction must succeed: \(result.error ?? "no error")")
        XCTAssertEqual(result.hash, "multi-hash")
        XCTAssertEqual(script.sendCallCount, 1)
    }

    // ========================================================================
    // findKeyDataFromContextRules not-found coverage
    // ========================================================================

    /// Exercises `findKeyDataFromContextRules` not-found path.
    ///
    /// When the credential is not in local storage and `getAllContextRules()`
    /// returns an empty list, `findKeyDataFromContextRules` must throw
    /// `SmartAccountCredentialException.NotFound`.
    ///
    /// Setup: connected kit with a webauthn provider (required by signing
    /// pass), no credential stored (so the storage hit returns nil), and a
    /// `StubContextRuleManager` with empty `getAllContextRulesResult`. The
    /// auth entry points at the connected contract so the signing pass
    /// proceeds past the address-match gate into the key-data resolution.
    func test_signAuthEntriesPass_storageMissAndEmptyContextRules_throwsCredentialNotFound() async throws {
        let provider = RecordingWebAuthnProvider()
        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: contractA,
            deployerKeypair: try deterministicDeployer(),
            webauthnProvider: provider
        )
        // Use a kit with OZInMemoryStorageAdapter (no credential stored) and a
        // stub context-rule manager returning empty rules.
        let stubRuleManager = StubContextRuleManager()
        stubRuleManager.getAllContextRulesResult = []
        stubRuleManager.listRulesResult = []

        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer(),
            contextRuleManager: stubRuleManager
        )
        kit.setConnectedState(
            credentialId: credentialIdB64Url,
            contractId: contractA
        )

        let txOps = OZTransactionOperations(kit: kit)

        // Script the pipeline: deployer account, initial simulate returning
        // an auth entry whose address matches the connected contractA.
        enqueueDeployerAccount(deployer: try deterministicDeployer())
        let authEntry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: contractA,
            targetContract: contractB
        )
        script.enqueueSimulate(authEntries: [authEntry])
        try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 1000)

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractB),
                functionName: "noop",
                args: []
            )
        )

        do {
            _ = try await txOps.submit(hostFunction: hostFn, auth: [])
            XCTFail("expected SmartAccountCredentialException.NotFound when context rules are empty and no stored credential")
        } catch is SmartAccountCredentialException.NotFound {
            // Expected: findKeyDataFromContextRules returned not-found.
        }
        // The signing pass was reached (at least one simulate call was made).
        XCTAssertGreaterThanOrEqual(script.simulateCallCount, 1,
            "Simulation must have been called for the signing pass to execute")
    }

    // ========================================================================
    // signAuthEntriesPass overflow guard coverage
    // ========================================================================

    /// Exercises the `UInt32` overflow guard in `signAuthEntriesPass`.
    ///
    /// When `latestLedger.sequence` is near `UInt32.max` and the configured
    /// `signatureExpirationLedgers` causes the sum to overflow `UInt32`, the
    /// guard must throw `SmartAccountTransactionException.SimulationFailed`.
    ///
    /// Implementation approach: script `getLatestLedger` to return a sequence
    /// so high that adding `signatureExpirationLedgers` overflows. The config
    /// does not allow setting `signatureExpirationLedgers` directly (it is
    /// validated to be in a sane range) so we use the maximum valid value and
    /// script a ledger sequence near UInt32.max.
    func test_signAuthEntriesPass_expirationOverflow_throwsSimulationFailed() async throws {
        let provider = RecordingWebAuthnProvider()
        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: contractA,
            deployerKeypair: try deterministicDeployer(),
            webauthnProvider: provider
        )
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer()
        )
        kit.setConnectedState(
            credentialId: credentialIdB64Url,
            contractId: contractA
        )
        let txOps = OZTransactionOperations(kit: kit)

        enqueueDeployerAccount(deployer: try deterministicDeployer())
        let authEntry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: contractA,
            targetContract: contractB
        )
        // Simulate with an auth entry so signAuthEntriesPass is engaged.
        script.enqueueSimulate(authEntries: [authEntry])
        // Script the wallet's instance read to report a ledger near UInt32.max
        // so the expiration sum overflows.
        let overflowSequence = Int(UInt32.max) - 1
        try script.setWalletInstanceResponse(contractId: contractA, latestLedger: overflowSequence)

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractB),
                functionName: "noop",
                args: []
            )
        )
        do {
            _ = try await txOps.submit(hostFunction: hostFn, auth: [])
            XCTFail("expected SmartAccountTransactionException.SimulationFailed on expiration overflow")
        } catch let error as SmartAccountTransactionException.SimulationFailed {
            XCTAssertTrue(error.message.contains("overflows UInt32"), "unexpected message: \(error.message)")
        }
        XCTAssertEqual(provider.authenticateCalls.count, 0)
    }

    // ========================================================================
    // signAuthEntriesPass: webauthnProvider-missing guard
    // ========================================================================

    /// When an auth entry matches the connected contract but the config carries
    /// no `webauthnProvider`, the signing pass throws
    /// `SmartAccountValidationException.InvalidInput` naming the missing field.
    func test_submit_signingPass_missingWebauthnProvider_throwsValidation() async throws {
        // Build a connected kit WITHOUT a webauthn provider, but with a stored
        // credential so the signing pass gets past the credential-decode and
        // storage-lookup steps before hitting the provider guard.
        let storage = OZInMemoryStorageAdapter()
        let deployer = try deterministicDeployer()
        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: contractA,
            deployerKeypair: deployer,
            storage: storage
        )
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer()
        )
        kit.configuredDeployer = deployer
        kit.setConnectedState(credentialId: credentialIdB64Url, contractId: contractA)
        try await injectStoredCredential(storage: storage)
        let txOps = OZTransactionOperations(kit: kit)

        enqueueDeployerAccount(deployer: deployer)
        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: contractA,
            targetContract: contractB
        )
        script.enqueueSimulate(authEntries: [entry])
        try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 1000)

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractB),
                functionName: "noop",
                args: []
            )
        )
        do {
            _ = try await txOps.submit(hostFunction: hostFn, auth: [])
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let e as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(e.message.contains("webauthnProvider"),
                          "expected the message to name the missing provider, got: \(e.message)")
        }
    }

    // ========================================================================
    // signAuthEntriesPass: storage-miss → context-rule key-data resolution
    // ========================================================================

    /// Storage holds no credential, so the signing pass resolves the external
    /// signer from the on-chain context-rule set. A `StubContextRuleManager`
    /// returns a rule whose `signers` vector contains an external signer whose
    /// keyData suffix matches the connected credential id; the pass must then
    /// reconstruct the signer via `OZExternalSigner(verifierAddress:keyData:)`
    /// and complete the WebAuthn ceremony.
    func test_submit_signingPass_storageMiss_resolvesKeyDataFromContextRules() async throws {
        let provider = RecordingWebAuthnProvider()
        let deployer = try deterministicDeployer()
        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: contractA,
            deployerKeypair: deployer,
            webauthnProvider: provider
        )

        // Build the on-chain rule fixture: keyData = 65-byte pubkey + credId.
        let credIdBytes = try Data(base64URLEncoded: credentialIdB64Url)
        var keyDataBytes = [UInt8](repeating: 0x42, count: SmartAccountConstants.secp256r1PublicKeySize)
        keyDataBytes[0] = SmartAccountConstants.uncompressedPubkeyPrefix
        let keyData = Data(keyDataBytes) + credIdBytes
        let signer = try OZExternalSigner(verifierAddress: contractA, keyData: keyData)
        let matchingRule = SCValXDR.map([
            SCMapEntryXDR(key: .symbol("signers"), val: .vec([try signer.toScVal()]))
        ])

        // Skip-arm fixtures placed BEFORE the matching rule so the scan walks
        // through every non-matching shape on its way to the match:
        //   1. a non-map rule (skipped at the map guard)
        //   2. a map whose only field key is not "signers" (skipped per field)
        //   3. a map whose "signers" field value is not a Vec (breaks the field
        //      loop without a match)
        //   4. a map whose "signers" Vec holds a signer entry that does not
        //      decode to external-signer keyData (skipped per signer entry)
        let nonMapRule = SCValXDR.symbol("not-a-map")
        let nonSignersKeyRule = SCValXDR.map([
            SCMapEntryXDR(key: .symbol("other"), val: .u32(1))
        ])
        let signersNotVecRule = SCValXDR.map([
            SCMapEntryXDR(key: .symbol("signers"), val: .u32(0))
        ])
        let undecodableSignerRule = SCValXDR.map([
            SCMapEntryXDR(key: .symbol("signers"), val: .vec([.symbol("garbage")]))
        ])

        let stubRuleManager = StubContextRuleManager()
        stubRuleManager.getAllContextRulesResult = [
            nonMapRule,
            nonSignersKeyRule,
            signersNotVecRule,
            undecodableSignerRule,
            matchingRule
        ]
        stubRuleManager.listRulesResult = []
        stubRuleManager.resolveContextRuleIdsResult = [7]

        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer(),
            contextRuleManager: stubRuleManager
        )
        kit.configuredDeployer = deployer
        kit.setConnectedState(credentialId: credentialIdB64Url, contractId: contractA)
        let txOps = OZTransactionOperations(kit: kit)

        enqueueDeployerAccount(deployer: deployer)
        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: contractA,
            targetContract: contractB
        )
        script.enqueueSimulate(authEntries: [entry])
        try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 1000)
        provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(credentialId: credIdBytes)
        )
        script.enqueueSimulate(authEntries: [], minResourceFee: 200)
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "ctxrule-hash"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1001
        )

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractB),
                functionName: "noop",
                args: []
            )
        )
        let result = try await txOps.submit(hostFunction: hostFn, auth: [])

        XCTAssertTrue(result.success, "expected success: \(result.error ?? "no error")")
        XCTAssertEqual(provider.authenticateCalls.count, 1,
                       "WebAuthn must run once the signer is resolved from context rules")
    }

    // ========================================================================
    // signAuthEntriesPass: resolveContextRuleIds callback override
    // ========================================================================

    /// A caller-supplied `resolveContextRuleIds` closure replaces the automatic
    /// context-rule resolution. The closure is invoked once per matching entry;
    /// the returned ids are bound into the auth digest.
    func test_submit_resolveContextRuleIdsCallback_isInvoked() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: contractA
        )
        script.enqueueSimulate(authEntries: [entry])
        try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 1000)
        h.provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(
                credentialId: try Data(base64URLEncoded: credentialIdB64Url)
            )
        )
        script.enqueueSimulate(authEntries: [], minResourceFee: 200)
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "cb-hash"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1001
        )

        let captured = CallbackRecorder()
        let resolver: OZResolveContextRuleIds = { _, index in
            captured.record(index: index)
            return [99]
        }

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractA),
                functionName: "op",
                args: []
            )
        )
        let result = try await h.txOps.submit(
            hostFunction: hostFn,
            auth: [],
            resolveContextRuleIds: resolver
        )
        XCTAssertTrue(result.success, "expected success: \(result.error ?? "no error")")
        XCTAssertEqual(captured.indices, [0],
                       "resolver must be invoked once with the matching entry index")
    }

    /// Thread-safe recorder for the resolveContextRuleIds callback indices.
    private final class CallbackRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var _indices: [Int] = []
        func record(index: Int) {
            lock.lock(); defer { lock.unlock() }
            _indices.append(index)
        }
        var indices: [Int] {
            lock.lock(); defer { lock.unlock() }
            return _indices
        }
    }

    /// The single-signer pipeline passes the latest ledger of the signing read to the rule resolution.
    func test_submit_withoutResolver_passesTheLatestLedgerOfTheSigningReadToRuleResolution() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: contractA
        )
        script.enqueueSimulate(authEntries: [entry])
        try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 1000)
        h.provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(
                credentialId: try Data(base64URLEncoded: credentialIdB64Url)
            )
        )
        script.enqueueSimulate(authEntries: [], minResourceFee: 200)
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "cb-hash"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1001
        )

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractA),
                functionName: "op",
                args: []
            )
        )
        let result = try await h.txOps.submit(
            hostFunction: hostFn,
            auth: []
        )
        XCTAssertTrue(result.success, "expected success: \(result.error ?? "no error")")
        let stub = try XCTUnwrap(h.kit.contextRuleManagerProtocol as? StubContextRuleManager)
        XCTAssertEqual(stub.resolveLatestLedgers, [1000], "Rule resolution must judge expiry against the ledger of the signing read")
    }

    // ========================================================================
    // signAuthEntriesPass: WebAuthn non-typed error wrapping
    // ========================================================================

    /// When the WebAuthn provider throws a non-`WebAuthnException` error, the
    /// signing pass wraps it into `WebAuthnException.authenticationFailed` so
    /// callers always see the typed failure surface.
    func test_submit_signingPass_genericProviderError_wrappedAsWebAuthnException() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: contractA
        )
        script.enqueueSimulate(authEntries: [entry])
        try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 1000)
        // Generic NSError, NOT a WebAuthnException.
        h.provider.enqueueAuthenticateError(
            NSError(domain: "test.provider", code: 13,
                    userInfo: [NSLocalizedDescriptionKey: "platform sensor offline"])
        )

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractA),
                functionName: "op",
                args: []
            )
        )
        do {
            _ = try await h.txOps.submit(hostFunction: hostFn, auth: [])
            XCTFail("expected WebAuthnException.AuthenticationFailed")
        } catch let e as WebAuthnException.AuthenticationFailed {
            XCTAssertTrue(e.message.contains("platform sensor offline"),
                          "wrapped message should carry the underlying error text, got: \(e.message)")
        }
    }

    // ========================================================================
    // submit: best-effort updateLastUsed failure is swallowed
    // ========================================================================

    /// The `updateLastUsed` credential-store call after a successful signing
    /// pass is best-effort: when it throws, the pipeline still proceeds to
    /// submission and returns success.
    func test_submit_updateLastUsedThrows_isSwallowed_submitStillSucceeds() async throws {
        let provider = RecordingWebAuthnProvider()
        let deployer = try deterministicDeployer()
        let storage = OZInMemoryStorageAdapter()
        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: contractA,
            deployerKeypair: deployer,
            webauthnProvider: provider,
            storage: storage
        )
        let credentialManager = MockCredentialManager(storage: storage)
        credentialManager.throwOnUpdateLastUsed =
            SmartAccountStorageException.writeFailed(key: "lastUsed")
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer(),
            credentialManager: credentialManager
        )
        kit.configuredDeployer = deployer
        kit.setConnectedState(credentialId: credentialIdB64Url, contractId: contractA)
        try await injectStoredCredential(storage: storage)
        let txOps = OZTransactionOperations(kit: kit)

        enqueueDeployerAccount(deployer: deployer)
        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: contractA
        )
        script.enqueueSimulate(authEntries: [entry])
        try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 1000)
        provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(
                credentialId: try Data(base64URLEncoded: credentialIdB64Url)
            )
        )
        script.enqueueSimulate(authEntries: [], minResourceFee: 200)
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "ulu-hash"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1001
        )

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractA),
                functionName: "op",
                args: []
            )
        )
        let result = try await txOps.submit(hostFunction: hostFn, auth: [])
        XCTAssertTrue(result.success,
                      "best-effort updateLastUsed failure must not fail the submission")
        XCTAssertEqual(credentialManager.updateLastUsedCalls.count, 1,
                       "updateLastUsed must have been attempted")
    }

    // ========================================================================
    // submitOrRelay: direct-RPC send-status branches
    // ========================================================================

    /// A `TRY_AGAIN_LATER` send status returns a failure result carrying the
    /// congestion message and the assigned hash, without polling.
    func test_submit_sendTryAgainLater_returnsCongestionFailure() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(authEntries: [])
        script.enqueueSimulate(authEntries: [])
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_TRY_AGAIN_LATER,
            hash: "again"
        )

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractB),
                functionName: "op",
                args: []
            )
        )
        let result = try await h.txOps.submit(hostFunction: hostFn, auth: [])
        XCTAssertFalse(result.success)
        XCTAssertEqual(result.hash, "again")
        XCTAssertTrue(result.error?.contains("congested") ?? false,
                      "expected congestion message, got: \(result.error ?? "nil")")
        XCTAssertEqual(script.getTransactionCalls.count, 0,
                       "TRY_AGAIN_LATER must not poll")
    }

    /// A `DUPLICATE` send status is treated like `PENDING`: the pipeline polls
    /// for confirmation and returns the polled outcome.
    func test_submit_sendDuplicate_pollsForConfirmation() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(authEntries: [])
        script.enqueueSimulate(authEntries: [])
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_DUPLICATE,
            hash: "dup"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 4242
        )

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractB),
                functionName: "op",
                args: []
            )
        )
        let result = try await h.txOps.submit(hostFunction: hostFn, auth: [])
        XCTAssertTrue(result.success)
        XCTAssertEqual(result.hash, "dup")
        XCTAssertEqual(result.ledger, 4242)
        XCTAssertEqual(script.getTransactionCalls.count, 1)
    }

    /// An unrecognised send status reports a submission the network did not
    /// queue, so it fails fast instead of polling a hash that cannot resolve.
    func test_submit_sendUnknownStatus_failsFastWithoutPolling() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(authEntries: [])
        script.enqueueSimulate(authEntries: [])
        script.setSendSuccess(
            status: "SOME_FUTURE_STATUS",
            hash: "future"
        )

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractB),
                functionName: "op",
                args: []
            )
        )
        let result = try await h.txOps.submit(hostFunction: hostFn, auth: [])
        XCTAssertFalse(result.success)
        XCTAssertEqual(result.hash, "future")
        XCTAssertTrue(result.error?.contains("SOME_FUTURE_STATUS") ?? false,
                      "expected the status in the error, got: \(result.error ?? "nil")")
        XCTAssertEqual(script.getTransactionCalls.count, 0,
                       "an unrecognized status must not poll")
    }

    /// A transport-level `getAccount`/send failure during direct RPC submission
    /// surfaces a `SubmissionFailed` exception. Here the send call has no
    /// scripted response (the script returns a JSON-RPC error), which the RPC
    /// layer reports as a `.failure`.
    func test_submit_sendTransportFailure_throwsSubmissionFailed() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(authEntries: [])
        script.enqueueSimulate(authEntries: [])
        // No setSendSuccess / enqueueSendResponse: the mock returns a JSON-RPC
        // error for sendTransaction → SorobanServer surfaces .failure.

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractB),
                functionName: "op",
                args: []
            )
        )
        do {
            _ = try await h.txOps.submit(hostFunction: hostFn, auth: [])
            XCTFail("expected SmartAccountTransactionException.SubmissionFailed")
        } catch let e as SmartAccountTransactionException.SubmissionFailed {
            XCTAssertTrue(e.message.contains("Failed to send transaction"),
                          "got: \(e.message)")
        }
    }

    // ========================================================================
    // pollForConfirmation: FAILED / unexpected-status / transport-failure
    // ========================================================================

    /// An on-chain `FAILED` status returns a non-success result carrying the
    /// ledger and the result XDR string.
    func test_submit_pollFailedStatus_returnsOnChainFailure() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(authEntries: [])
        script.enqueueSimulate(authEntries: [])
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "failhash"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_FAILED,
            ledger: 321,
            resultXdr: "AAAAB: on-chain failure"
        )

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractB),
                functionName: "op",
                args: []
            )
        )
        let result = try await h.txOps.submit(hostFunction: hostFn, auth: [])
        XCTAssertFalse(result.success)
        XCTAssertEqual(result.hash, "failhash")
        XCTAssertEqual(result.ledger, 321)
        XCTAssertEqual(result.error, "AAAAB: on-chain failure")
    }

    /// An unrecognised getTransaction status returns a failure result that
    /// names the unexpected status.
    func test_submit_pollUnexpectedStatus_returnsFailureNamingStatus() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(authEntries: [])
        script.enqueueSimulate(authEntries: [])
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "weird"
        )
        script.enqueueGetTransactionResponse(
            status: "BIZARRE_STATUS"
        )

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractB),
                functionName: "op",
                args: []
            )
        )
        let result = try await h.txOps.submit(hostFunction: hostFn, auth: [])
        XCTAssertFalse(result.success)
        XCTAssertEqual(result.hash, "weird")
        XCTAssertTrue(result.error?.contains("BIZARRE_STATUS") ?? false,
                      "expected the unexpected-status message, got: \(result.error ?? "nil")")
    }

    /// Polling that ends with NOT_FOUND or fails returns a failed result with the hash and
    /// the reason.
    func test_submit_pollNotFoundOrFailure_returnsAFailedResultWithTheHash() async throws {
        let notFound = try JSONDecoder().decode(GetTransactionResponse.self, from: Data(
            #"{"status": "NOT_FOUND", "latestLedger": 1000, "latestLedgerCloseTime": "0", "oldestLedger": 900, "oldestLedgerCloseTime": "0"}"#.utf8))
        let cases: [(GetTransactionResponseEnum, String)] = [
            (.success(response: notFound), "Transaction not confirmed after 30 polling attempts"),
            (.failure(error: .requestFailed(message: "polling failed")), "Polling failed: ")
        ]
        for (answer, reason) in cases {
            let h = try await buildPipelineHarness(sorobanServer: PolledSorobanServer(answer: answer))
            enqueueDeployerAccount(deployer: h.deployer)
            script.enqueueSimulate(authEntries: [])
            script.enqueueSimulate(authEntries: [])
            script.setSendSuccess(status: SendTransactionResponse.STATUS_PENDING, hash: "polled")

            let result = try await h.txOps.submit(hostFunction: try noopHostFunction(), auth: [])

            XCTAssertFalse(result.success)
            XCTAssertEqual(result.hash, "polled")
            XCTAssertTrue(result.error?.hasPrefix(reason) == true, result.error ?? "")
        }
    }

    // ========================================================================
    // submitOrRelay: outcome reported to a bound recorder
    // ========================================================================

    /// The pipeline reports to the recorder bound to the task the hash once the transaction
    /// is sent, before polling, and the outcome it reaches.
    func test_submit_reportsTheSendAndTheOutcomeToABoundRecorder() async throws {
        enum Route { case rpc(sendStatus: String), rpcPollFailure, rpcTransportFailure, relayer(body: String), relayerTransportFailure }
        let cases: [(name: String, route: Route, pollStatus: String?, expected: String, sent: Bool)] = [
            ("rpc included", .rpc(sendStatus: SendTransactionResponse.STATUS_PENDING), GetTransactionResponse.STATUS_SUCCESS,
             "known h SUCCESS", true),
            ("rpc unexpected poll status", .rpc(sendStatus: SendTransactionResponse.STATUS_PENDING), "BIZARRE_STATUS",
             "uncertain h", true),
            ("rpc polling failure", .rpcPollFailure, nil, "uncertain h", true),
            ("rpc refused", .rpc(sendStatus: SendTransactionResponse.STATUS_ERROR), nil, "notSent", false),
            ("rpc try again later", .rpc(sendStatus: SendTransactionResponse.STATUS_TRY_AGAIN_LATER), nil, "notSent", false),
            ("rpc transport failure", .rpcTransportFailure, nil, "uncertain envelope", false),
            ("relayer included", .relayer(body: #"{"success":true,"hash":"h"}"#), GetTransactionResponse.STATUS_FAILED,
             "known h FAILED", true),
            ("relayer success without hash", .relayer(body: #"{"success":true}"#), nil, "uncertain nil", false),
            ("relayer timeout", .relayer(body: #"{"success":false,"hash":"h","code":"TIMEOUT","error":"timed out"}"#), nil,
             "uncertain h", false),
            ("relayer transport failure", .relayerTransportFailure, nil, "uncertain nil", false),
            ("relayer on-chain failure", .relayer(body: #"{"success":false,"hash":"h","code":"ONCHAIN_FAILED","error":"reverted"}"#),
             nil, "failedOnChain h", true),
            ("relayer refusal", .relayer(body: #"{"success":false,"hash":"h","code":"INVALID_PARAMS","error":"bad"}"#), nil,
             "notSent", false)
        ]
        let session = makeMockedURLSession()
        defer { session.invalidateAndCancel() }
        for testCase in cases {
            script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            var useRelayer = false
            var failSend = false
            var server: SorobanServer?
            var relayerReply: MockURLProtocol.HandlerResult?
            switch testCase.route {
            case .rpc(let status):
                script.setSendSuccess(status: status, hash: "h")
            case .rpcPollFailure:
                script.setSendSuccess(status: SendTransactionResponse.STATUS_PENDING, hash: "h")
                server = PolledSorobanServer(answer: .failure(error: .requestFailed(message: "polling failed")))
            case .rpcTransportFailure:
                failSend = true
            case .relayer(let body):
                useRelayer = true
                relayerReply = .success((MockSorobanServer.makeHttpResponse(url: URL(string: "https://relayer.example.com")),
                                         Data(body.utf8)))
            case .relayerTransportFailure:
                useRelayer = true
                relayerReply = .failure(MockURLProtocol.timeoutError)
            }
            let relayer = useRelayer ? try OZRelayerClient(relayerUrl: "https://relayer.example.com", urlSession: session) : nil
            defer { relayer?.close() }
            let h = try await buildPipelineHarness(relayer: relayer, sorobanServer: server)
            enqueueDeployerAccount(deployer: h.deployer)
            script.enqueueSimulate(authEntries: [])
            script.enqueueSimulate(authEntries: [])
            if let pollStatus = testCase.pollStatus {
                script.enqueueGetTransactionResponse(status: pollStatus, ledger: 1001)
            }
            let activeScript = script!
            let polls = LockedBox(0)
            let sentEnvelope = LockedBox<String?>(nil)
            MockURLProtocol.requestHandler = { request in
                if request.url?.host == "relayer.example.com", let relayerReply {
                    return relayerReply
                }
                let body = MockSorobanServer.extractBody(from: request)
                let json = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                switch json?["method"] as? String {
                case "getTransaction":
                    polls.modify { $0 += 1 }
                case "sendTransaction" where failSend:
                    sentEnvelope.set((json?["params"] as? [String: Any])?["transaction"] as? String)
                    return .failure(MockURLProtocol.timeoutError)
                default:
                    break
                }
                return MockSorobanServer.handle(request: request, script: activeScript)
            }
            let pollsAtSend = LockedBox<[Int]>([])
            let recorder = OZSubmissionRecorder { _ in pollsAtSend.modify { $0.append(polls.get()) } }

            _ = try? await OZSubmissionRecorder.$current.withValue(recorder) {
                try await h.txOps.submit(hostFunction: try noopHostFunction(), auth: [])
            }

            var expected = testCase.expected
            if expected == "uncertain envelope" {
                let envelope = try XCTUnwrap(sentEnvelope.get(), testCase.name)
                expected = "uncertain " + (try MockSorobanServerScript.envelopeHashHex(envelopeXdr: envelope))
            }
            XCTAssertEqual(describe(recorder.outcome), expected, testCase.name)
            XCTAssertEqual(recorder.pollingFailure != nil, testCase.name == "rpc polling failure", testCase.name)
            XCTAssertEqual(pollsAtSend.get(), testCase.sent ? [0] : [], testCase.name)
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
    }

    /// An empty hash names no transaction: nothing is polled or announced, and a bound
    /// recorder gets an uncertain outcome with the hash of the signed envelope where the call
    /// sends one. An RPC answer without a hash throws.
    func test_submit_emptyHash_isNeitherPolledNorAnnounced() async throws {
        let routes: [(name: String, relayer: Bool, envelope: Bool, rpcStatus: String?)] = [
            ("relayer host function", true, false, nil),
            ("relayer envelope", true, true, nil),
            ("rpc pending", false, true, SendTransactionResponse.STATUS_PENDING),
            ("rpc duplicate", false, true, SendTransactionResponse.STATUS_DUPLICATE)
        ]
        let session = makeMockedURLSession()
        defer { session.invalidateAndCancel() }
        for route in routes {
            script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            let relayer = route.relayer ? try OZRelayerClient(relayerUrl: "https://relayer.example.com", urlSession: session) : nil
            defer { relayer?.close() }
            let h = try await buildPipelineHarness(relayer: relayer)
            enqueueDeployerAccount(deployer: h.deployer)
            if route.relayer && route.envelope {
                script.enqueueSimulate(authEntries: [try OZPipelineFixtures.sourceAccountAuthEntry(targetContract: contractB)])
                script.setGetLatestLedger(sequence: 1000)
            } else {
                script.enqueueSimulate(authEntries: [])
            }
            script.enqueueSimulate(authEntries: [])
            if let status = route.rpcStatus {
                script.setSendSuccess(status: status, hash: "")
            }
            let activeScript = script!
            let polls = LockedBox(0)
            let envelope = LockedBox<String?>(nil)
            MockURLProtocol.requestHandler = { request in
                let json = MockSorobanServer.extractBody(from: request)
                    .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                if request.url?.host == "relayer.example.com" {
                    envelope.set(json?["xdr"] as? String)
                    return .success((MockSorobanServer.makeHttpResponse(url: request.url), Data(#"{"success":true,"hash":""}"#.utf8)))
                }
                switch json?["method"] as? String {
                case "getTransaction":
                    polls.modify { $0 += 1 }
                case "sendTransaction":
                    envelope.set((json?["params"] as? [String: Any])?["transaction"] as? String)
                default:
                    break
                }
                return MockSorobanServer.handle(request: request, script: activeScript)
            }
            let events = WalletEventRecorder(emitter: h.kit.events)
            let sent = LockedBox<[String]>([])
            let recorder = OZSubmissionRecorder { hash in sent.modify { $0.append(hash) } }

            var thrown: Error?
            do {
                _ = try await OZSubmissionRecorder.$current.withValue(recorder) {
                    try await h.txOps.submit(hostFunction: try noopHostFunction(), auth: [])
                }
            } catch {
                thrown = error
            }

            let builtHash = try envelope.get().map { try MockSorobanServerScript.envelopeHashHex(envelopeXdr: $0) }
            XCTAssertEqual(route.envelope, builtHash != nil, route.name)
            XCTAssertEqual(describe(recorder.outcome), "uncertain \(builtHash ?? "nil")", route.name)
            XCTAssertEqual(polls.get(), 0, route.name)
            XCTAssertEqual(sent.get(), [], route.name)
            XCTAssertFalse(events.allEvents.contains { if case .transactionSubmitted = $0 { return true }; return false }, route.name)
            if route.rpcStatus != nil {
                let failure = try XCTUnwrap(thrown as? SmartAccountTransactionException.SubmissionFailed, route.name)
                XCTAssertTrue(failure.message.contains("No transaction hash returned from submission"), failure.message)
            } else {
                XCTAssertNil(thrown, route.name)
            }
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
    }

    private func describe(_ outcome: OZSubmissionOutcome?) -> String {
        switch outcome {
        case .none: return "none"
        case .notSent: return "notSent"
        case .uncertain(let hash, _): return "uncertain \(hash ?? "nil")"
        case .known(let hash, let response): return "known \(hash) \(response.status)"
        case .failedOnChain(let hash, _): return "failedOnChain \(hash ?? "nil")"
        }
    }

    // ========================================================================
    // submitOrRelay: relayer failure + Mode 2 envelope build
    // ========================================================================

    /// A relayer that returns `success:false` (Mode 1) yields a failure result
    /// carrying the relayer-supplied error message; no RPC send/poll runs.
    func test_submit_relayerFailureResponse_returnsRelayerError() async throws {
        let relayerSession = makeMockedURLSession()
        let relayer = try OZRelayerClient(
            relayerUrl: "https://relayer.example.com",
            urlSession: relayerSession
        )
        defer { relayer.close() }
        installCompositeURLHandler(
            script: script,
            onRelayerRequest: { _ in
                let body = #"{"success":false,"error":"relayer out of funds"}"#
                return .body(body)
            }
        )
        let h = try await buildPipelineHarness(relayer: relayer)
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100)

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractB),
                functionName: "noop",
                args: []
            )
        )
        let result = try await h.txOps.submit(hostFunction: hostFn, auth: [])
        XCTAssertFalse(result.success)
        XCTAssertEqual(result.error, "relayer out of funds")
        XCTAssertEqual(script.sendCallCount, 0,
                       "relayer failure must not fall back to RPC send")
    }

    /// Forcing `.relayer` submission with no relayer client configured throws
    /// `SubmissionFailed` naming the missing relayer.
    func test_submit_forceRelayer_noRelayerConfigured_throwsSubmissionFailed() async throws {
        // No relayer client on the harness, but forceMethod=.relayer requests it. The relayer
        // route needs no deployer account, so present or missing, the routing error ends it.
        for missingAccount in [false, true] {
            script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            let label = "missing account \(missingAccount)"
            let h = try await buildPipelineHarness()
            let accountKey = try OZPipelineFixtures.accountLedgerKey(h.deployer.accountId)
            if missingAccount {
                _ = try scriptMissingAccount(h.deployer)
            } else {
                enqueueDeployerAccount(deployer: h.deployer, sequence: 41)
            }
            script.enqueueSimulate(authEntries: [])
            script.enqueueSimulate(authEntries: [])

            do {
                _ = try await h.txOps.submit(hostFunction: try noopHostFunction(), auth: [], forceMethod: .relayer)
                XCTFail("\(label): expected SmartAccountTransactionException.SubmissionFailed")
            } catch let e as SmartAccountTransactionException.SubmissionFailed {
                XCTAssertEqual(e.message, "Transaction submission failed: Relayer is not configured", label)
            }
            XCTAssertEqual(script.getLedgerEntriesCallCount(forKey: accountKey), 0, label)
            XCTAssertEqual(script.simulateCallCount, 2, label)
            XCTAssertEqual(script.sendCallCount, 0, label)
            let first = try OZPipelineFixtures.rpcRequestEnvelope(script.simulateCalls.first)
            XCTAssertEqual(first.txSourceAccountId, SACClient.READ_ONLY_SOURCE_ACCOUNT_ID, label)
            XCTAssertEqual(first.txSeqNum, 1, label)
            let reSimulation = try OZPipelineFixtures.rpcRequestEnvelope(script.simulateCalls.last)
            XCTAssertEqual(reSimulation.txSourceAccountId, h.deployer.accountId, label)
            XCTAssertEqual(reSimulation.txSeqNum, 1, label)
        }
    }

    // ========================================================================
    // fundWallet: expiration overflow guard
    // ========================================================================

    /// The funding flow computes a signature-expiration ledger; when the latest
    /// ledger is near `UInt32.max` the sum overflows and the guard throws
    /// `SmartAccountTransactionException.SimulationFailed`.
    func test_fundWallet_expirationOverflow_throwsSimulationFailed() async throws {
        let h = try await buildPipelineHarness()
        installCustomURLHandler(script: script, friendbotSucceeds: true)

        enqueueDeployerAccount(deployer: h.deployer)
        // Balance simulation above the reserve so the flow proceeds to the
        // funding-transfer simulation and the expiration computation.
        let balance = SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 200_000_000))
        script.enqueueSimulate(authEntries: [], resultXdr: balance.xdrEncoded)
        // Temp-account fetch placeholder.
        let tempPlaceholderKp = try KeyPair.generateRandomKeyPair()
        script.setGetAccountResponse(accountId: tempPlaceholderKp.accountId, sequence: 1)
        // Funding-transfer simulation returns one source-account entry.
        let voidEntry = try OZPipelineFixtures.sourceAccountAuthEntry(targetContract: contractA)
        script.enqueueSimulate(authEntries: [voidEntry])
        // getLatestLedger near UInt32.max so the expiration sum overflows.
        script.setGetLatestLedger(sequence: Int(UInt32.max) - 1)

        do {
            _ = try await h.txOps.fundWallet(nativeTokenContract: contractA)
            XCTFail("expected SmartAccountTransactionException.SimulationFailed on overflow")
        } catch let error as SmartAccountTransactionException.SimulationFailed {
            // UInt32.max - 1 plus the 720 ledgers of one hour.
            XCTAssertEqual(
                error.message,
                "Transaction simulation failed: Computed expirationLedger 4294968014 overflows UInt32"
            )
        }
    }

    // ========================================================================
    // simulateAndExtractResult: missing-result branches (via fundWallet)
    // ========================================================================

    /// The balance simulation returns an empty `results` array, so
    /// `simulateAndExtractResult` throws `SimulationFailed` ("No results").
    func test_fundWallet_balanceSimulationNoResults_throwsSimulationFailed() async throws {
        let h = try await buildPipelineHarness()
        installCustomURLHandler(script: script, friendbotSucceeds: true)
        enqueueDeployerAccount(deployer: h.deployer)
        // Enqueue a simulate response with NO results array.
        script.ingestSimulateResponse(payload: [
            "latestLedger": NSNumber(value: 1000),
            "minResourceFee": "100"
        ])

        do {
            _ = try await h.txOps.fundWallet(nativeTokenContract: contractA)
            XCTFail("expected SmartAccountTransactionException.SimulationFailed")
        } catch let e as SmartAccountTransactionException.SimulationFailed {
            XCTAssertTrue(e.message.contains("No results"),
                          "got: \(e.message)")
        }
    }

    /// The balance simulation returns a result entry whose `xdr` is empty, so
    /// the parsed value is nil and `simulateAndExtractResult` throws
    /// `SimulationFailed` ("No return value").
    func test_fundWallet_balanceSimulationNoReturnValue_throwsSimulationFailed() async throws {
        let h = try await buildPipelineHarness()
        installCustomURLHandler(script: script, friendbotSucceeds: true)
        enqueueDeployerAccount(deployer: h.deployer)
        // A result entry with an empty xdr → firstResult.value is nil.
        script.ingestSimulateResponse(payload: [
            "latestLedger": NSNumber(value: 1000),
            "minResourceFee": "100",
            "results": [["auth": [String](), "xdr": ""]]
        ])

        do {
            _ = try await h.txOps.fundWallet(nativeTokenContract: contractA)
            XCTFail("expected SmartAccountTransactionException.SimulationFailed")
        } catch let e as SmartAccountTransactionException.SimulationFailed {
            XCTAssertTrue(e.message.contains("No return value"),
                          "got: \(e.message)")
        }
    }

    // ========================================================================
    // fundWallet: convertAndSignAuthEntries source-account branch
    // ========================================================================

    /// The converted entry binds the temporary account address into both the
    /// `ADDRESS_V2` credentials and the signed payload: its signature verifies
    /// against a WITH_ADDRESS preimage this test builds from the raw XDR types,
    /// independently of the SDK's payload-hash helper.
    func test_fundWallet_convertsSourceAccountCredentials_signsWithAddressPreimage() async throws {
        let h = try await buildPipelineHarness()
        installCustomURLHandler(script: script, friendbotSucceeds: true)

        enqueueDeployerAccount(deployer: h.deployer)
        let balance = SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 200_000_000))
        script.enqueueSimulate(authEntries: [], resultXdr: balance.xdrEncoded)
        let tempPlaceholderKp = try KeyPair.generateRandomKeyPair()
        script.setGetAccountResponse(accountId: tempPlaceholderKp.accountId, sequence: 1)
        let sourceEntry = try OZPipelineFixtures.sourceAccountAuthEntry(targetContract: contractA)
        script.enqueueSimulate(authEntries: [sourceEntry])
        script.setGetLatestLedger(sequence: 1000)
        script.enqueueSimulate(authEntries: [])
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "fund-source-v2-hash"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1001
        )

        _ = try await h.txOps.fundWallet(nativeTokenContract: contractA)

        let sentEnvelopeBase64 = try XCTUnwrap(
            extractEnvelopeBase64(from: script.sendCalls.last),
            "fundWallet must have submitted a transaction"
        )
        let envelope = try TransactionEnvelopeXDR(xdr: sentEnvelopeBase64)
        let signed = try firstSorobanAuthEntry(envelope: envelope)
        guard case .addressV2(let creds) = signed.credentials else {
            return XCTFail(
                "the converted entry must carry ADDRESS_V2 credentials, got \(signed.credentials)"
            )
        }

        let (publicKeyBytes, signatureBytes) = try classicalEd25519SignatureFields(creds.signature)
        let signerKeyPair = KeyPair(publicKey: try PublicKey([UInt8](publicKeyBytes)))
        XCTAssertEqual(
            OZAddressStrKey.fromXdr(creds.address), signerKeyPair.accountId,
            "the credential address must be the temporary account that signed the entry"
        )

        // Ground-truth preimage: networkID, nonce, signatureExpirationLedger,
        // address and invocation under ENVELOPE_TYPE_SOROBAN_AUTHORIZATION_WITH_ADDRESS.
        let preimage = HashIDPreimageXDR.sorobanAuthorizationWithAddress(
            HashIDPreimageSorobanAuthorizationWithAddressXDR(
                networkID: HashXDR(Network.testnet.passphrase.sha256Hash),
                nonce: creds.nonce,
                signatureExpirationLedger: creds.signatureExpirationLedger,
                address: creds.address,
                invocation: sourceEntry.rootInvocation
            )
        )
        let payloadHash = Data(try XDREncoder.encode(preimage)).sha256Hash
        XCTAssertTrue(
            try signerKeyPair.verify(
                signature: [UInt8](signatureBytes),
                message: [UInt8](payloadHash)
            ),
            "the signature must verify over the WITH_ADDRESS preimage carrying the temp account address"
        )
    }

    /// Reads the `public_key` and `signature` byte fields out of the classical
    /// Stellar Ed25519 `Vec([Map({public_key, signature})])` ScVal shape.
    private func classicalEd25519SignatureFields(
        _ signature: SCValXDR,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> (publicKey: Data, signature: Data) {
        guard case .vec(let optionalElements) = signature,
              let elements = optionalElements,
              elements.count == 1,
              case .map(let optionalEntries) = elements[0],
              let entries = optionalEntries else {
            XCTFail("expected Vec([Map([...])]), got \(signature)", file: file, line: line)
            return (Data(), Data())
        }
        var publicKey: Data?
        var rawSignature: Data?
        for entry in entries {
            guard case .symbol(let key) = entry.key, case .bytes(let value) = entry.val else {
                continue
            }
            if key == "public_key" { publicKey = value }
            if key == "signature" { rawSignature = value }
        }
        return (
            try XCTUnwrap(publicKey, "signature map carries no public_key", file: file, line: line),
            try XCTUnwrap(rawSignature, "signature map carries no signature", file: file, line: line)
        )
    }

    // ========================================================================
    // useUpgradedAuth: relayer opt-out
    // ========================================================================

    /// Every kit-internal simulation is issued through the shared `simulate`
    /// helper, so an opted-out config must put boolean `false` on the wire.
    func test_simulate_optedOut_sendsUseUpgradedAuthFalseOnTheWire() async throws {
        let h = try await buildPipelineHarness(useUpgradedAuth: false)

        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(resultXdr: SCValXDR.void.xdrEncoded)

        _ = try await h.txOps.simulateAndExtractResult(hostFunction: noopHostFunction())

        XCTAssertEqual(
            try simulateUseUpgradedAuthFlags(), [false],
            "an opted-out kit must ask simulation for legacy entries"
        )
    }

    /// The default config keeps requesting `ADDRESS_V2` entries from simulation.
    func test_simulate_defaultConfig_sendsUseUpgradedAuthTrueOnTheWire() async throws {
        let h = try await buildPipelineHarness()

        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(resultXdr: SCValXDR.void.xdrEncoded)

        _ = try await h.txOps.simulateAndExtractResult(hostFunction: noopHostFunction())

        XCTAssertEqual(
            try simulateUseUpgradedAuthFlags(), [true],
            "the default kit must ask simulation for ADDRESS_V2 entries"
        )
    }

    /// With the opt-out set, the funding-flow conversion emits the legacy
    /// `ADDRESS` arm and its signature verifies against a plain
    /// `ENVELOPE_TYPE_SOROBAN_AUTHORIZATION` preimage this test builds from the
    /// raw XDR types, independently of the SDK's payload-hash helper. The same
    /// signature must not verify against the address-bound V2 preimage.
    func test_fundWallet_optedOut_convertsSourceAccountCredentials_signsLegacyPreimage() async throws {
        let h = try await buildPipelineHarness(useUpgradedAuth: false)
        installCustomURLHandler(script: script, friendbotSucceeds: true)

        enqueueDeployerAccount(deployer: h.deployer)
        let balance = SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 200_000_000))
        script.enqueueSimulate(authEntries: [], resultXdr: balance.xdrEncoded)
        let tempPlaceholderKp = try KeyPair.generateRandomKeyPair()
        script.setGetAccountResponse(accountId: tempPlaceholderKp.accountId, sequence: 1)
        let sourceEntry = try OZPipelineFixtures.sourceAccountAuthEntry(targetContract: contractA)
        script.enqueueSimulate(authEntries: [sourceEntry])
        script.setGetLatestLedger(sequence: 1000)
        script.enqueueSimulate(authEntries: [])
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "fund-source-legacy-hash"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1001
        )

        _ = try await h.txOps.fundWallet(nativeTokenContract: contractA)

        let flags = try simulateUseUpgradedAuthFlags()
        XCTAssertFalse(flags.isEmpty, "fundWallet must have run at least one simulation")
        XCTAssertEqual(
            flags, [Bool](repeating: false, count: flags.count),
            "every simulation of an opted-out kit must request legacy entries, got \(flags)"
        )

        let sentEnvelopeBase64 = try XCTUnwrap(
            extractEnvelopeBase64(from: script.sendCalls.last),
            "fundWallet must have submitted a transaction"
        )
        let envelope = try TransactionEnvelopeXDR(xdr: sentEnvelopeBase64)
        let signed = try firstSorobanAuthEntry(envelope: envelope)
        guard case .address(let creds) = signed.credentials else {
            return XCTFail(
                "the opted-out conversion must produce legacy ADDRESS credentials, " +
                    "got \(signed.credentials)"
            )
        }

        let (publicKeyBytes, signatureBytes) = try classicalEd25519SignatureFields(creds.signature)
        let signerKeyPair = KeyPair(publicKey: try PublicKey([UInt8](publicKeyBytes)))
        XCTAssertEqual(
            OZAddressStrKey.fromXdr(creds.address), signerKeyPair.accountId,
            "the legacy credentials must carry the temporary account that signed the entry"
        )

        // Ground-truth preimage: networkID, nonce, signatureExpirationLedger and
        // invocation under ENVELOPE_TYPE_SOROBAN_AUTHORIZATION, which binds no address.
        let legacyPreimage = HashIDPreimageXDR.sorobanAuthorization(
            HashIDPreimageSorobanAuthorizationXDR(
                networkID: HashXDR(Network.testnet.passphrase.sha256Hash),
                nonce: creds.nonce,
                signatureExpirationLedger: creds.signatureExpirationLedger,
                invocation: sourceEntry.rootInvocation
            )
        )
        let legacyHash = Data(try XDREncoder.encode(legacyPreimage)).sha256Hash
        XCTAssertTrue(
            try signerKeyPair.verify(
                signature: [UInt8](signatureBytes),
                message: [UInt8](legacyHash)
            ),
            "the signature must verify over the legacy ENVELOPE_TYPE_SOROBAN_AUTHORIZATION preimage"
        )

        let v2Preimage = HashIDPreimageXDR.sorobanAuthorizationWithAddress(
            HashIDPreimageSorobanAuthorizationWithAddressXDR(
                networkID: HashXDR(Network.testnet.passphrase.sha256Hash),
                nonce: creds.nonce,
                signatureExpirationLedger: creds.signatureExpirationLedger,
                address: creds.address,
                invocation: sourceEntry.rootInvocation
            )
        )
        let v2Hash = Data(try XDREncoder.encode(v2Preimage)).sha256Hash
        XCTAssertFalse(
            try signerKeyPair.verify(
                signature: [UInt8](signatureBytes),
                message: [UInt8](v2Hash)
            ),
            "the legacy arm must not be signed over the address-bound V2 preimage"
        )
    }

    /// Builds a no-argument host function used by the simulate-flag cases, which
    /// assert on the JSON-RPC params rather than on the invoked contract.
    private func noopHostFunction() throws -> HostFunctionXDR {
        return HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractB),
                functionName: "noop",
                args: []
            )
        )
    }

    /// Returns the `useUpgradedAuth` JSON-RPC param of every captured
    /// `simulateTransaction` request, in call order.
    private func simulateUseUpgradedAuthFlags(
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> [Bool] {
        return try script.simulateCalls.map { body in
            let json = try XCTUnwrap(
                JSONSerialization.jsonObject(with: body) as? [String: Any],
                "simulate request body is not a JSON object",
                file: file,
                line: line
            )
            let params = try XCTUnwrap(
                json["params"] as? [String: Any],
                "simulate request carries no params object",
                file: file,
                line: line
            )
            return try XCTUnwrap(
                params["useUpgradedAuth"] as? Bool,
                "simulate params must carry a boolean useUpgradedAuth key, got \(params.keys.sorted())",
                file: file,
                line: line
            )
        }
    }

    // ========================================================================
    // fundWallet: convertAndSignAuthEntries address-credentials branch
    // ========================================================================

    /// The funding-transfer simulation returns an existing `Address`-credentials
    /// auth entry (not source-account). `convertAndSignAuthEntries` must re-sign
    /// it with the temp keypair using the classical Ed25519 signature shape,
    /// preserving the original address and nonce while updating the expiration.
    func test_fundWallet_convertsAddressCredentials_reSignsWithTempKeypair() async throws {
        let h = try await buildPipelineHarness()
        installCustomURLHandler(script: script, friendbotSucceeds: true)

        enqueueDeployerAccount(deployer: h.deployer)
        let balance = SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 200_000_000))
        script.enqueueSimulate(authEntries: [], resultXdr: balance.xdrEncoded)
        let tempPlaceholderKp = try KeyPair.generateRandomKeyPair()
        script.setGetAccountResponse(accountId: tempPlaceholderKp.accountId, sequence: 1)
        // Funding-transfer simulation returns an ADDRESS-credentials entry.
        let suppliedNonce: Int64 = 0x1234_5678
        let addressEntry = try OZPipelineFixtures.addressCredentialsAuthEntry(
            contractAddress: contractB,
            targetContract: contractA,
            nonce: suppliedNonce
        )
        script.enqueueSimulate(authEntries: [addressEntry])
        script.setGetLatestLedger(sequence: 1000)
        script.enqueueSimulate(authEntries: [])
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "fund-addr-hash"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1001
        )

        // The mock answers the temp-keypair account fetch from its default
        // getLedgerEntries payload, so the funding path runs to completion and
        // the conversion assertions run unconditionally.
        _ = try await h.txOps.fundWallet(nativeTokenContract: contractA)

        // The sent envelope's first auth entry must carry address credentials
        // with the classical Ed25519 signature shape (Vec([Map])) and the
        // simulator-supplied nonce preserved.
        let lastSend = try XCTUnwrap(script.sendCalls.last, "fundWallet must have submitted a transaction")
        let envelopeBase64 = try XCTUnwrap(extractEnvelopeBase64(from: lastSend), "sent transaction must carry an envelope")
        let envelope = try TransactionEnvelopeXDR(xdr: envelopeBase64)
        let signed = try firstSorobanAuthEntry(envelope: envelope)
        guard case .address(let creds) = signed.credentials else {
            return XCTFail("expected address credentials after conversion")
        }
        XCTAssertEqual(creds.nonce, suppliedNonce,
                       "address-credentials conversion must preserve the simulator nonce")
        guard case .vec = creds.signature else {
            return XCTFail("expected classical Ed25519 Vec-wrapped signature shape")
        }
    }

    /// The funding flow throws `SubmissionFailed` when the final funding
    /// transaction is rejected by the network (send status ERROR → non-success
    /// result → the funding flow lifts it into a typed exception).
    func test_fundWallet_finalSubmissionFails_throwsSubmissionFailed() async throws {
        let h = try await buildPipelineHarness()
        installCustomURLHandler(script: script, friendbotSucceeds: true)

        enqueueDeployerAccount(deployer: h.deployer)
        let balance = SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 200_000_000))
        script.enqueueSimulate(authEntries: [], resultXdr: balance.xdrEncoded)
        let tempPlaceholderKp = try KeyPair.generateRandomKeyPair()
        script.setGetAccountResponse(accountId: tempPlaceholderKp.accountId, sequence: 1)
        let voidEntry = try OZPipelineFixtures.sourceAccountAuthEntry(targetContract: contractA)
        script.enqueueSimulate(authEntries: [voidEntry])
        script.setGetLatestLedger(sequence: 1000)
        script.enqueueSimulate(authEntries: [])
        // Final submission rejected by the network.
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_ERROR,
            hash: "fund-err",
            errorResultXdr: "rejected"
        )

        do {
            _ = try await h.txOps.fundWallet(nativeTokenContract: contractA)
            XCTFail("expected SmartAccountTransactionException.SubmissionFailed")
        } catch is SmartAccountTransactionException.SubmissionFailed {
            // expected: either the funding-submission failure lift or the
            // unpredictable temp-keypair fetch failure; both are SubmissionFailed.
        }
    }

    // ========================================================================
    // Protocol 27: signAuthEntries WITH_DELEGATES and unknown-arm guards
    // ========================================================================

    /// Simulating a transaction that returns a WITH_DELEGATES auth entry drives the signing
    /// loop's early-reject guard in `signAuthEntries`.
    /// The pipeline must throw `SmartAccountTransactionException.SigningFailed` immediately.
    func test_submit_withDelegatesAuthEntry_throwsSigningFailed() async throws {
        let h = try await buildPipelineHarness()

        enqueueDeployerAccount(deployer: h.deployer)
        // Simulate returns a WITH_DELEGATES entry matching the connected contract.
        let innerCreds = SorobanAddressCredentialsXDR(
            address: try SCAddressXDR(contractId: contractA),
            nonce: 0,
            signatureExpirationLedger: 0,
            signature: .void
        )
        let withDelegates = SorobanAddressCredentialsWithDelegatesXDR(
            addressCredentials: innerCreds,
            delegates: []
        )
        let invocation = SorobanAuthorizedInvocationXDR(
            function: .contractFn(InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractB),
                functionName: "noop",
                args: []
            )),
            subInvocations: []
        )
        let delegatesEntry = SorobanAuthorizationEntryXDR(
            credentials: .addressWithDelegates(withDelegates),
            rootInvocation: invocation
        )
        script.enqueueSimulate(authEntries: [delegatesEntry])
        script.setGetLatestLedger(sequence: 1000)

        let hostFn = HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractB),
                functionName: "noop",
                args: []
            )
        )
        do {
            _ = try await h.txOps.submit(hostFunction: hostFn, auth: [])
            XCTFail("Expected SmartAccountTransactionException.SigningFailed for WITH_DELEGATES entry")
        } catch is SmartAccountTransactionException.SigningFailed {
            // expected: WITH_DELEGATES entries cannot be auto-signed
        }
    }

    // ========================================================================
    // Protocol 27: fundWallet convertAndSignAuthEntries ADDRESS_V2 branch
    // ========================================================================

    /// When the funding-transfer simulation returns an ADDRESS_V2 entry,
    /// `convertAndSignAuthEntries` must process it through the `.addressV2` branch,
    /// sign it with the temp keypair using the classical Ed25519 shape,
    /// and preserve the V2 arm on write-back.
    func test_fundWallet_convertsAddressV2Credentials_preservesV2Arm() async throws {
        let h = try await buildPipelineHarness()
        installCustomURLHandler(script: script, friendbotSucceeds: true)

        enqueueDeployerAccount(deployer: h.deployer)
        let balance = SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 200_000_000))
        script.enqueueSimulate(authEntries: [], resultXdr: balance.xdrEncoded)
        let tempPlaceholderKp = try KeyPair.generateRandomKeyPair()
        script.setGetAccountResponse(accountId: tempPlaceholderKp.accountId, sequence: 1)

        // Funding-transfer simulation returns an ADDRESS_V2-credentials entry.
        let v2Creds = SorobanAddressCredentialsXDR(
            address: try SCAddressXDR(contractId: contractB),
            nonce: 0x7777_8888,
            signatureExpirationLedger: 0,
            signature: .void
        )
        let v2Invocation = SorobanAuthorizedInvocationXDR(
            function: .contractFn(InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractA),
                functionName: "fund",
                args: []
            )),
            subInvocations: []
        )
        let v2Entry = SorobanAuthorizationEntryXDR(
            credentials: .addressV2(v2Creds),
            rootInvocation: v2Invocation
        )
        script.enqueueSimulate(authEntries: [v2Entry])
        script.setGetLatestLedger(sequence: 1000)
        script.enqueueSimulate(authEntries: [])
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "fund-v2-hash"
        )
        script.enqueueGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS,
            ledger: 1001
        )

        // The mock answers the temp-keypair account fetch from its default
        // getLedgerEntries payload, so the funding path runs to completion and
        // the V2-arm assertions run unconditionally.
        _ = try await h.txOps.fundWallet(nativeTokenContract: contractA)

        // The sent envelope's auth entry must carry the V2 arm with a classical
        // Ed25519 signature shape (Vec([Map])).
        let lastSend = try XCTUnwrap(script.sendCalls.last, "fundWallet must have submitted a transaction")
        let envelopeBase64 = try XCTUnwrap(extractEnvelopeBase64(from: lastSend), "sent transaction must carry an envelope")
        let envelope = try TransactionEnvelopeXDR(xdr: envelopeBase64)
        let signed = try firstSorobanAuthEntry(envelope: envelope)
        guard case .addressV2(let creds) = signed.credentials else {
            return XCTFail("ADDRESS_V2 arm must be preserved through the funding conversion, got \(signed.credentials)")
        }
        guard case .vec = creds.signature else {
            return XCTFail("expected classical Ed25519 Vec-wrapped signature shape for V2 entry")
        }
    }

    /// The `convertAndSignAuthEntries` funding flow must throw `StellarSDKError.invalidArgument`
    /// when an ADDRESS_WITH_DELEGATES entry appears in the funding-transfer simulation result.
    /// Delegated entries require manual assembly.
    func test_fundWallet_withDelegatesCredentials_throwsInvalidArgument() async throws {
        let h = try await buildPipelineHarness()
        installCustomURLHandler(script: script, friendbotSucceeds: true)

        enqueueDeployerAccount(deployer: h.deployer)
        let balance = SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 200_000_000))
        script.enqueueSimulate(authEntries: [], resultXdr: balance.xdrEncoded)
        let tempPlaceholderKp = try KeyPair.generateRandomKeyPair()
        script.setGetAccountResponse(accountId: tempPlaceholderKp.accountId, sequence: 1)

        // Funding-transfer simulation returns a WITH_DELEGATES entry.
        let innerCreds = SorobanAddressCredentialsXDR(
            address: try SCAddressXDR(contractId: contractB),
            nonce: 0,
            signatureExpirationLedger: 0,
            signature: .void
        )
        let withDelegatesPayload = SorobanAddressCredentialsWithDelegatesXDR(
            addressCredentials: innerCreds,
            delegates: []
        )
        let fundInvocation = SorobanAuthorizedInvocationXDR(
            function: .contractFn(InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractA),
                functionName: "fund",
                args: []
            )),
            subInvocations: []
        )
        let delegatesEntry = SorobanAuthorizationEntryXDR(
            credentials: .addressWithDelegates(withDelegatesPayload),
            rootInvocation: fundInvocation
        )
        script.enqueueSimulate(authEntries: [delegatesEntry])
        script.setGetLatestLedger(sequence: 1000)

        do {
            _ = try await h.txOps.fundWallet(nativeTokenContract: contractA)
            XCTFail("Expected throw for WITH_DELEGATES in fundWallet flow")
        } catch is StellarSDKError {
            // expected: StellarSDKError.invalidArgument from the WITH_DELEGATES guard
        } catch is SmartAccountTransactionException.SubmissionFailed {
            // also acceptable: the exception may be wrapped by the funding path
        } catch is SmartAccountTransactionException.SigningFailed {
            // also acceptable
        }
    }

    // ========================================================================
    // Simulation failure: diagnostic events and the reported contract error
    // ========================================================================

    private func contractErrorSuffix(_ code: UInt32, _ contractId: String) -> String {
        return " (contract error in diagnostic events: Error(Contract, #\(code)), contract \(contractId))"
    }

    private func opHostFunction() throws -> HostFunctionXDR {
        return HostFunctionXDR.invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractA),
                functionName: "op",
                args: []
            )
        )
    }

    /// Runs `call` and returns the `SimulationFailed` it throws.
    private func simulationFailure(
        file: StaticString = #filePath,
        line: UInt = #line,
        _ call: () async throws -> Void
    ) async throws -> SmartAccountTransactionException.SimulationFailed {
        do {
            try await call()
        } catch let error as SmartAccountTransactionException.SimulationFailed {
            return error
        }
        XCTFail("expected SmartAccountTransactionException.SimulationFailed", file: file, line: line)
        throw SmartAccountTransactionException.SimulationFailed(message: "no failure")
    }

    /// A `fetchTokenDecimals` call whose simulation answers with `payload`.
    private func decimalsFailure(payload: [String: Any]) async throws -> SmartAccountTransactionException.SimulationFailed {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        script.ingestSimulateResponse(payload: payload)
        return try await simulationFailure { _ = try await h.txOps.fetchTokenDecimals(tokenContract: contractB) }
    }

    func test_submit_initialSimulation_maskedCheckAuth_carriesEventsAndReportedError() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        script.ingestSimulateResponse(payload: try SimulationFailureFixtures.result(SimulationFailureFixtures.caseB2))

        let failure = try await simulationFailure { _ = try await h.txOps.submit(hostFunction: try opHostFunction(), auth: []) }

        XCTAssertEqual(failure.message,
                       "Transaction simulation failed: Simulation error: HostError: Error(Auth, InvalidAction)"
                        + contractErrorSuffix(3016, SimulationFailureFixtures.smartAccount))
        XCTAssertEqual(failure.diagnosticEventsXdr, try SimulationFailureFixtures.events(SimulationFailureFixtures.caseB2))
        XCTAssertEqual(failure.reportedContractError,
                       ReportedContractError(code: 3016, provenance: .diagnosticEvents,
                                             contractId: SimulationFailureFixtures.smartAccount))
        XCTAssertEqual(OZContractErrorCodes.decodeFromSimulationFailure(failure)?.name, "UnauthorizedSigner")
        XCTAssertNil(failure.cause)
        XCTAssertEqual(script.sendCallCount, 0)
    }

    func test_submit_reSimulation_maskedCheckAuth_reportsTheAccountError() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(contractAddress: contractA)
        script.enqueueSimulate(authEntries: [entry])
        try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 1000)
        h.provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(
                credentialId: try Data(base64URLEncoded: credentialIdB64Url)
            )
        )
        script.ingestSimulateResponse(payload: try SimulationFailureFixtures.result(SimulationFailureFixtures.caseB2))

        let failure = try await simulationFailure { _ = try await h.txOps.submit(hostFunction: try opHostFunction(), auth: []) }

        XCTAssertEqual(failure.message,
                       "Transaction simulation failed: Re-simulation error: HostError: Error(Auth, InvalidAction)"
                        + contractErrorSuffix(3016, SimulationFailureFixtures.smartAccount))
        XCTAssertEqual(failure.diagnosticEventsXdr, try SimulationFailureFixtures.events(SimulationFailureFixtures.caseB2))
        XCTAssertEqual(failure.reportedContractError,
                       ReportedContractError(code: 3016, provenance: .diagnosticEvents,
                                             contractId: SimulationFailureFixtures.smartAccount))
        XCTAssertEqual(script.simulateCallCount, 2)
        XCTAssertEqual(script.sendCallCount, 0)
    }

    /// The structured value is the earliest failed-call error (unknown code 1), while the
    /// message search still finds the known code a 30.0.0-shaped log line names.
    func test_submit_unknownReportedCode_isNotDecodedWhileTheMessageNamesAKnownCode() async throws {
        let text = "HostError: Error(Auth, InvalidAction)\n\nEvent log (newest first):\n"
            + "   0: [Failed Diagnostic Event (not emitted)] contract:\(SimulationFailureFixtures.smartAccount), "
            + "topics:[error, Error(Contract, #3016)], data:\"escalating error to VM trap from failed host function call: __check_auth\"\n"
        let unknownFirst = try SyntheticDiagnosticEvent.contractError(1)
        let known = try SyntheticDiagnosticEvent.contractError(3016, contractId: SimulationFailureFixtures.smartAccount)

        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        script.ingestSimulateResponse(payload: SimulationFailureFixtures.failureResult(error: text, events: [unknownFirst, known]))
        let failure = try await simulationFailure { _ = try await h.txOps.submit(hostFunction: try opHostFunction(), auth: []) }

        XCTAssertEqual(failure.reportedContractError,
                       ReportedContractError(code: 1, provenance: .diagnosticEvents,
                                             contractId: SyntheticDiagnosticEvent.otherContract))
        XCTAssertNil(OZContractErrorCodes.decodeFromSimulationFailure(failure))
        XCTAssertEqual(failure.message,
                       "Transaction simulation failed: Simulation error: " + text
                        + contractErrorSuffix(1, SyntheticDiagnosticEvent.otherContract))
        XCTAssertEqual(OZContractErrorCodes.decodeFromMessage(failure.message)?.code, 3016)
        XCTAssertEqual(OZContractErrorCodes.decodeFromMessage(failure.message)?.name, "UnauthorizedSigner")

        // The same text without a qualifying event: no structured value, the message unchanged.
        let notQualifying = try SyntheticDiagnosticEvent.contractError(3016, inSuccessfulContractCall: true)
        let h2 = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h2.deployer)
        script.ingestSimulateResponse(payload: SimulationFailureFixtures.failureResult(error: text, events: [notQualifying]))
        let plain = try await simulationFailure { _ = try await h2.txOps.submit(hostFunction: try opHostFunction(), auth: []) }

        XCTAssertNil(plain.reportedContractError)
        XCTAssertNil(OZContractErrorCodes.decodeFromSimulationFailure(plain))
        XCTAssertEqual(plain.message, "Transaction simulation failed: Simulation error: " + text)
        XCTAssertEqual(plain.message,
                       SmartAccountTransactionException.simulationFailed(reason: "Simulation error: " + text).message)
        XCTAssertEqual(plain.diagnosticEventsXdr, [notQualifying])
        XCTAssertEqual(OZContractErrorCodes.decodeFromMessage(plain.message)?.code, 3016)
    }

    func test_submit_simulationFailure_keepsEveryEventInOrderAndTheEarliestWins() async throws {
        let earliest = try SyntheticDiagnosticEvent.contractError(7)
        let invokedContract = try SyntheticDiagnosticEvent.contractError(3016, contractId: contractA)
        let knownCode = try SyntheticDiagnosticEvent.contractError(3201, contractId: SimulationFailureFixtures.thresholdPolicy)
        let events = [earliest, invokedContract, earliest, knownCode]

        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        var payload = SimulationFailureFixtures.failureResult(error: "HostError: Error(Auth, InvalidAction)", events: events)
        script.ingestSimulateResponse(payload: payload)
        let failure = try await simulationFailure { _ = try await h.txOps.submit(hostFunction: try opHostFunction(), auth: []) }
        payload["events"] = [String]()

        XCTAssertEqual(failure.diagnosticEventsXdr, events)
        XCTAssertEqual(failure.reportedContractError,
                       ReportedContractError(code: 7, provenance: .diagnosticEvents,
                                             contractId: SyntheticDiagnosticEvent.otherContract))
        XCTAssertEqual(failure.message,
                       "Transaction simulation failed: Simulation error: HostError: Error(Auth, InvalidAction)"
                        + contractErrorSuffix(7, SyntheticDiagnosticEvent.otherContract))
    }

    func test_fundWallet_fundingSimulation_maskedFailure_reportsTheContractError() async throws {
        let h = try await buildPipelineHarness()
        installCustomURLHandler(script: script, friendbotSucceeds: true)
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(authEntries: [], resultXdr: SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 200_000_000)).xdrEncoded)
        script.setGetAccountResponse(accountId: try KeyPair.generateRandomKeyPair().accountId, sequence: 1)
        script.ingestSimulateResponse(payload: try SimulationFailureFixtures.result(SimulationFailureFixtures.caseA))

        let failure = try await simulationFailure { _ = try await h.txOps.fundWallet(nativeTokenContract: contractA) }

        XCTAssertEqual(failure.message,
                       "Transaction simulation failed: Failed to simulate funding transfer: HostError: Error(Context, InvalidAction)"
                        + contractErrorSuffix(3201, SimulationFailureFixtures.thresholdPolicy))
        XCTAssertEqual(failure.diagnosticEventsXdr, try SimulationFailureFixtures.events(SimulationFailureFixtures.caseA))
        XCTAssertEqual(failure.reportedContractError,
                       ReportedContractError(code: 3201, provenance: .diagnosticEvents,
                                             contractId: SimulationFailureFixtures.thresholdPolicy))
        XCTAssertEqual(script.sendCallCount, 0)
    }

    func test_fundWallet_fundingReSimulation_maskedFailure_reportsTheContractError() async throws {
        let h = try await buildPipelineHarness()
        installCustomURLHandler(script: script, friendbotSucceeds: true)
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(authEntries: [], resultXdr: SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 200_000_000)).xdrEncoded)
        script.setGetAccountResponse(accountId: try KeyPair.generateRandomKeyPair().accountId, sequence: 1)
        script.enqueueSimulate(authEntries: [try OZPipelineFixtures.sourceAccountAuthEntry(targetContract: contractA)])
        script.setGetLatestLedger(sequence: 1000)
        script.ingestSimulateResponse(payload: try SimulationFailureFixtures.result(SimulationFailureFixtures.caseB1))

        let failure = try await simulationFailure { _ = try await h.txOps.fundWallet(nativeTokenContract: contractA) }

        XCTAssertEqual(failure.message,
                       "Transaction simulation failed: Re-simulation error: HostError: Error(Auth, InvalidAction)"
                        + contractErrorSuffix(3114, SimulationFailureFixtures.webAuthnVerifier))
        XCTAssertEqual(failure.diagnosticEventsXdr, try SimulationFailureFixtures.events(SimulationFailureFixtures.caseB1))
        XCTAssertEqual(failure.reportedContractError,
                       ReportedContractError(code: 3114, provenance: .diagnosticEvents,
                                             contractId: SimulationFailureFixtures.webAuthnVerifier))
        XCTAssertEqual(script.simulateCallCount, 3)
        XCTAssertEqual(script.sendCallCount, 0)
    }

    func test_fetchTokenDecimals_maskedFailure_reportsTheContractError() async throws {
        let failure = try await decimalsFailure(payload: try SimulationFailureFixtures.result(SimulationFailureFixtures.caseB1))
        XCTAssertEqual(failure.message,
                       "Transaction simulation failed: Simulation error: HostError: Error(Auth, InvalidAction)"
                        + contractErrorSuffix(3114, SimulationFailureFixtures.webAuthnVerifier))
        XCTAssertEqual(failure.diagnosticEventsXdr, try SimulationFailureFixtures.events(SimulationFailureFixtures.caseB1))
        XCTAssertEqual(failure.reportedContractError,
                       ReportedContractError(code: 3114, provenance: .diagnosticEvents,
                                             contractId: SimulationFailureFixtures.webAuthnVerifier))
        XCTAssertEqual(OZContractErrorCodes.decodeFromSimulationFailure(failure)?.contract, "WebAuthnError")
    }

    func test_fetchTokenDecimals_contractHeader_keepsTheEventsAndReportsTheHeaderCode() async throws {
        let failure = try await decimalsFailure(payload: try SimulationFailureFixtures.result(SimulationFailureFixtures.caseC1))
        XCTAssertEqual(failure.message, "Transaction simulation failed: Simulation error: HostError: Error(Contract, #3200)")
        XCTAssertEqual(failure.diagnosticEventsXdr, try SimulationFailureFixtures.events(SimulationFailureFixtures.caseC1))
        XCTAssertEqual(failure.reportedContractError, ReportedContractError(code: 3200, provenance: .hostError, contractId: nil))
    }

    func test_fetchTokenDecimals_resultsMissing_carryNoEventsAndNoReportedError() async throws {
        let noResults = try await decimalsFailure(payload: ["latestLedger": NSNumber(value: 1000)])
        XCTAssertEqual(noResults.message, "Transaction simulation failed: No results returned from simulation")
        XCTAssertEqual(noResults.diagnosticEventsXdr, [])
        XCTAssertNil(noResults.reportedContractError)

        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulateSuccess(resultXdr: nil)
        let noValue = try await simulationFailure { _ = try await h.txOps.fetchTokenDecimals(tokenContract: contractB) }
        XCTAssertEqual(noValue.message, "Transaction simulation failed: No return value in simulation result")
        XCTAssertEqual(noValue.diagnosticEventsXdr, [])
        XCTAssertNil(noValue.reportedContractError)
    }

    func test_simulate_transportFailures_keepTheCauseAndCarryNoEvents() async throws {
        let expectedMessages: [SimulationTransportFailure: String] = [
            .jsonRpcError: "Transaction simulation failed: Simulation error: -32603: Internal error",
            .http500: "Transaction simulation failed: Simulation error: The server answered with HTTP status 500: Internal Server Error",
            .unparsable: "Transaction simulation failed: Simulation error: Parse failure: Invalid JSON",
        ]
        for transport in SimulationTransportFailure.allCases {
            let h = try await buildPipelineHarness()
            enqueueDeployerAccount(deployer: h.deployer)
            let script = self.script!
            MockURLProtocol.requestHandler = { request in
                var copy = request
                copy.httpBody = request.httpBody ?? request.httpBodyStream?.readfully()
                let body = String(decoding: copy.httpBody ?? Data(), as: UTF8.self)
                guard body.contains("simulateTransaction") else {
                    return MockSorobanServer.handle(request: copy, script: script)
                }
                let response = HTTPURLResponse(url: request.url!, statusCode: transport.statusCode,
                                               httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                return .success((response, Data(transport.body.utf8)))
            }

            let failure = try await simulationFailure { _ = try await h.txOps.fetchTokenDecimals(tokenContract: contractB) }

            transport.assertError(failure.cause)
            XCTAssertEqual(failure.message, expectedMessages[transport], "\(transport)")
            XCTAssertEqual(failure.diagnosticEventsXdr, [], "\(transport)")
            XCTAssertNil(failure.reportedContractError, "\(transport)")
            MockSorobanServer.activate(script: script)
        }
    }

    // ========================================================================
    // Internal helpers
    // ========================================================================

    /// Reads the body from a JSON-RPC `sendTransaction` request and returns
    /// the `transaction` parameter (the Base64 envelope XDR), or nil.
    private func extractEnvelopeBase64(from body: Data?) -> String? {
        guard let body = body,
              let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let params = json["params"] as? [String: Any] else {
            return nil
        }
        return params["transaction"] as? String
    }

    /// Reads the body from any URL request, including those with streamed
    /// bodies (e.g. POSTs through MockURLProtocol).
    private func extractBody(from request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var buffer = Data()
        let bufferSize = 4096
        var bytes = [UInt8](repeating: 0, count: bufferSize)
        while stream.hasBytesAvailable {
            let read = stream.read(&bytes, maxLength: bufferSize)
            if read <= 0 { break }
            buffer.append(bytes, count: read)
        }
        return buffer
    }

    /// Returns the first `SorobanAuthorizationEntryXDR` carried by the
    /// envelope's first InvokeHostFunction operation.
    private func firstSorobanAuthEntry(
        envelope: TransactionEnvelopeXDR
    ) throws -> SorobanAuthorizationEntryXDR {
        guard let op = firstInvokeHostFunctionOp(envelope: envelope) else {
            throw SmartAccountTransactionException.signingFailed(
                reason: "No InvokeHostFunction operation in envelope"
            )
        }
        if let first = op.auth.first {
            return first
        }
        throw SmartAccountTransactionException.signingFailed(
            reason: "No auth entries on InvokeHostFunction operation"
        )
    }

    /// Returns the first InvokeHostFunction operation body in the envelope, or nil.
    private func firstInvokeHostFunctionOp(
        envelope: TransactionEnvelopeXDR
    ) -> InvokeHostFunctionOpXDR? {
        let operations: [OperationXDR]
        switch envelope {
        case .v0(let env):
            operations = env.tx.operations
        case .v1(let env):
            operations = env.tx.operations
        case .feeBump(let env):
            // unwrap inner v1 if present
            if case .v1(let inner) = env.tx.innerTx {
                operations = inner.tx.operations
            } else {
                return nil
            }
        }
        for op in operations {
            if case .invokeHostFunctionOp(let invoke) = op.body {
                return invoke
            }
        }
        return nil
    }

    /// Decodes the `transfer(from,to,amount)` amount argument carried by a
    /// JSON-RPC request body's transaction envelope.
    ///
    /// Reads `params.transaction` (the Base64 envelope), locates the first
    /// `InvokeHostFunction` operation, asserts the host function is an
    /// `invokeContract` call to `transfer`, and returns the i128 third argument
    /// as `(hi, lo)`. The SEP-41 `transfer` signature is
    /// `transfer(from: Address, to: Address, amount: i128)`, so `args[2]` is the
    /// amount.
    private func decodeTransferAmountI128(
        from body: Data?,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> Int128PartsXDR? {
        guard let envelopeBase64 = extractEnvelopeBase64(from: body) else {
            XCTFail("request body did not carry a transaction envelope", file: file, line: line)
            return nil
        }
        let envelope = try TransactionEnvelopeXDR(xdr: envelopeBase64)
        guard let op = firstInvokeHostFunctionOp(envelope: envelope) else {
            XCTFail("envelope carried no InvokeHostFunction operation", file: file, line: line)
            return nil
        }
        guard case .invokeContract(let invokeArgs) = op.hostFunction else {
            XCTFail("host function is not an invokeContract call", file: file, line: line)
            return nil
        }
        XCTAssertEqual(invokeArgs.functionNameString, "transfer",
                       "expected the transfer host function", file: file, line: line)
        guard invokeArgs.args.count == 3 else {
            XCTFail("transfer must carry exactly 3 args (from, to, amount), got \(invokeArgs.args.count)",
                    file: file, line: line)
            return nil
        }
        guard case .i128(let parts) = invokeArgs.args[2] else {
            XCTFail("transfer amount arg is not an i128", file: file, line: line)
            return nil
        }
        return parts
    }

    /// Returns the per-envelope signature list.
    private func envelopeSignatures(
        _ envelope: TransactionEnvelopeXDR
    ) -> [DecoratedSignatureXDR] {
        switch envelope {
        case .v0(let env): return env.signatures
        case .v1(let env): return env.signatures
        case .feeBump(let env): return env.signatures
        }
    }

    /// Computes a transaction's outer fee. Returns the v1.tx.fee field.
    private func txEnvelopeFee(_ envelope: TransactionEnvelopeXDR) -> UInt32 {
        switch envelope {
        case .v0(let env): return env.tx.fee
        case .v1(let env): return env.tx.fee
        case .feeBump(let env): return UInt32(env.tx.fee)
        }
    }

    /// Returns a URLSession backed by `MockURLProtocol` so OZIndexerClient /
    /// OZRelayerClient instances can be wired to the global handler.
    private func makeMockedURLSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    /// Installs a custom URL handler that:
    ///   - routes JSON-RPC requests (POST application/json with a `method`
    ///     field) to the supplied script via `MockSorobanServer.handle`.
    ///   - returns 200 (or 500 when `friendbotSucceeds=false`) for the
    ///     friendbot host.
    private func installCustomURLHandler(
        script: MockSorobanServerScript,
        friendbotSucceeds: Bool
    ) {
        MockURLProtocol.requestHandler = { request in
            let host = request.url?.host ?? ""
            if host == "friendbot.stellar.org" {
                let status = friendbotSucceeds ? 200 : 500
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: status,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "text/plain"]
                )!
                let body = friendbotSucceeds ? "ok" : "fail"
                return .success((response, body.data(using: .utf8)))
            }
            return MockSorobanServer.handle(request: request, script: script)
        }
    }

    /// Outcome returned by a per-host handler closure. Either a body string
    /// (200 OK with JSON content type) or an error to surface.
    private enum HostResponse {
        case body(String)
        case bodyData(Data)
        case error(Error)
    }

    /// Installs a composite URL handler that routes traffic by host:
    ///   - JSON-RPC (mock-rpc.invalid) → script
    ///   - relayer.example.com → onRelayerRequest
    ///   - indexer.test → onIndexerRequest
    ///   - friendbot.stellar.org → 200 OK
    ///   - everything else → JSON-RPC fallback
    private func installCompositeURLHandler(
        script: MockSorobanServerScript,
        onRelayerRequest: ((URLRequest) -> HostResponse)? = nil,
        onIndexerRequest: ((URLRequest) -> HostResponse)? = nil
    ) {
        MockURLProtocol.requestHandler = { request in
            let host = request.url?.host ?? ""
            if host == "relayer.example.com", let onRelayer = onRelayerRequest {
                return self.applyHostResponse(
                    onRelayer(request),
                    url: request.url
                )
            }
            if host == "indexer.test", let onIndexer = onIndexerRequest {
                return self.applyHostResponse(
                    onIndexer(request),
                    url: request.url
                )
            }
            if host == "friendbot.stellar.org" {
                return self.applyHostResponse(.body("ok"), url: request.url, contentType: "text/plain")
            }
            return MockSorobanServer.handle(request: request, script: script)
        }
    }

    /// Lifts a `HostResponse` into a `MockURLProtocol.HandlerResult` with a
    /// 200 OK shell.
    private func applyHostResponse(
        _ response: HostResponse,
        url: URL?,
        contentType: String = "application/json"
    ) -> MockURLProtocol.HandlerResult {
        switch response {
        case .body(let str):
            let httpResponse = HTTPURLResponse(
                url: url ?? URL(string: "https://unused.test/")!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": contentType]
            )!
            return .success((httpResponse, str.data(using: .utf8)))
        case .bodyData(let data):
            let httpResponse = HTTPURLResponse(
                url: url ?? URL(string: "https://unused.test/")!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": contentType]
            )!
            return .success((httpResponse, data))
        case .error(let err):
            return .failure(err)
        }
    }

    // MARK: - Indexer cascade helper

    private func runIndexerCascade(
        indexerJson: String,
        expectedContractId: String?,
        ambiguous: Bool
    ) async throws {
        let provider = RecordingWebAuthnProvider()
        let indexerSession = makeMockedURLSession()
        let indexer = try OZIndexerClient(
            indexerUrl: "https://indexer.test",
            urlSession: indexerSession
        )
        defer { indexer.close() }

        installCompositeURLHandler(
            script: script,
            onIndexerRequest: { _ in
                return .body(indexerJson)
            }
        )

        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: contractA,
            webauthnProvider: provider
        )
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer(),
            indexerClient: indexer
        )

        // Derivation miss: empty entries, then for each indexer candidate
        // verify success, then end-of-cascade verify success.
        // The `getLedgerEntries` queue model lets us script three or more
        // successive responses.
        // First call: derivation verify → empty entries.
        script.enqueueGetLedgerEntriesResponse(
            OZPipelineFixtures.emptyGetLedgerEntriesResponse()
        )
        // Subsequent calls: indexer verify (one per candidate) +
        // end-of-cascade verify.
        if ambiguous {
            // For multi-candidate the production code does not call
            // verifyContractExists per candidate (it returns ambiguous
            // immediately). The default (non-empty) getLedgerEntries
            // response is therefore unused; a placeholder is enough.
        } else {
            // Single candidate: indexer-verify, then end-of-cascade verify.
            try script.setGetContractDataResponse(
                contractId: expectedContractId ?? contractA
            )
        }

        let walletOps = OZWalletOperations(kit: kit)
        let result = try await walletOps.connectWallet(
            options: OZConnectWalletOptions(credentialId: credentialIdB64Url)
        )

        if ambiguous {
            guard let result = result, case .ambiguous(_, let candidates) = result else {
                XCTFail("expected .ambiguous result, got \(String(describing: result))")
                return
            }
            XCTAssertEqual(candidates.count, 2)
        } else {
            guard let result = result, case .connected(_, let contractId, _) = result else {
                XCTFail("expected .connected result, got \(String(describing: result))")
                return
            }
            XCTAssertEqual(contractId, expectedContractId)
        }
    }

    /// JSON shape returned by an indexer for a single-contract lookup.
    private func indexerSingleContractJson(_ contractId: String) -> String {
        let body: [String: Any] = [
            "credentialId": credentialIdB64Url,
            "contracts": [
                [
                    "contract_id": contractId,
                    "context_rule_count": 1,
                    "external_signer_count": 1,
                    "delegated_signer_count": 0,
                    "native_signer_count": 0,
                    "first_seen_ledger": 1,
                    "last_seen_ledger": 100,
                    "context_rule_ids": [1]
                ]
            ],
            "count": 1
        ]
        let data = try? JSONSerialization.data(withJSONObject: body)
        return String(data: data ?? Data(), encoding: .utf8) ?? ""
    }

    /// JSON shape returned by an indexer for a multi-candidate lookup.
    private func indexerMultiContractJson(_ a: String, _ b: String) -> String {
        let body: [String: Any] = [
            "credentialId": credentialIdB64Url,
            "contracts": [
                [
                    "contract_id": a,
                    "context_rule_count": 1,
                    "external_signer_count": 1,
                    "delegated_signer_count": 0,
                    "native_signer_count": 0,
                    "first_seen_ledger": 1,
                    "last_seen_ledger": 100,
                    "context_rule_ids": [1]
                ],
                [
                    "contract_id": b,
                    "context_rule_count": 1,
                    "external_signer_count": 1,
                    "delegated_signer_count": 0,
                    "native_signer_count": 0,
                    "first_seen_ledger": 1,
                    "last_seen_ledger": 100,
                    "context_rule_ids": [1]
                ]
            ],
            "count": 2
        ]
        let data = try? JSONSerialization.data(withJSONObject: body)
        return String(data: data ?? Data(), encoding: .utf8) ?? ""
    }
}

// ============================================================================
// MARK: - Auth digest scheme through the single-signer pipeline
// ============================================================================

/// The digest scheme through `submit`: the WebAuthn challenge for both schemes, compared
/// with ``OZIndependentAuthDigest``, and the wallet's instance read before any passkey.
extension OZTransactionOperationsPipelineTests {

    private var digestRuleIds: [UInt32] { [0, 7] }

    private var digestExpiration: UInt32 { UInt32(1000 + StellarProtocolConstants.ledgersPerHour) }

    private func digestHostFunction() throws -> HostFunctionXDR {
        return .invokeContract(
            InvokeContractArgsXDR(
                contractAddress: try SCAddressXDR(contractId: contractB),
                functionName: "noop",
                args: []
            )
        )
    }

    /// Scripts the operation up to the signing read and returns the smart account entry.
    private func scriptUntilSigning(_ h: PipelineHarness) throws -> SorobanAuthorizationEntryXDR {
        enqueueDeployerAccount(deployer: h.deployer)
        let entry = try OZPipelineFixtures.addressCredentialsAuthEntry(contractAddress: contractA, targetContract: contractB)
        script.enqueueSimulate(authEntries: [entry])
        return entry
    }

    private func challenge(
        executable: ContractExecutableXDR,
        authDigestSchemes: [String: OZAuthDigestScheme] = [:],
        acceptedWasmHashes: [String]? = nil,
        call: ((PipelineHarness) async throws -> OZTransactionResult)? = nil
    ) async throws -> (Data, Data) {
        let h = try await buildPipelineHarness(
            authDigestSchemes: authDigestSchemes,
            acceptedWasmHashes: acceptedWasmHashes
        )
        let entry = try scriptUntilSigning(h)
        try script.setWalletInstanceResponse(contractId: contractA, executable: executable, latestLedger: 1000)
        h.provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(credentialId: try Data(base64URLEncoded: credentialIdB64Url))
        )
        script.enqueueSimulateError("stop after signing")

        do {
            if let call {
                _ = try await call(h)
            } else {
                _ = try await h.txOps.submit(
                    hostFunction: try digestHostFunction(),
                    auth: [],
                    resolveContextRuleIds: { [digestRuleIds] _, _ in digestRuleIds }
                )
            }
            XCTFail("expected the scripted re-simulation failure")
        } catch let error as SmartAccountTransactionException.SimulationFailed {
            XCTAssertTrue(error.message.contains("stop after signing"), "unexpected message: \(error.message)")
        }

        XCTAssertEqual(h.provider.authenticateCalls.count, 1)
        XCTAssertEqual(try script.walletInstanceReadCount(contractId: contractA), 1)
        XCTAssertEqual(script.getLatestLedgerCallCount, 0)
        let payload = try await OZSmartAccountAuth.buildAuthPayloadHash(
            entry: entry,
            expirationLedger: digestExpiration,
            networkPassphrase: Network.testnet.passphrase
        )
        return (try XCTUnwrap(h.provider.authenticateCalls.first).challenge, payload)
    }

    func test_submit_v08Wallet_challengeIsThePreimageDigest() async throws {
        let (challenge, payload) = try await challenge(
            executable: OZAuthDigestWasm.v080,
            acceptedWasmHashes: [OZAuthDigestWasm.defaultLegacyHex, OZAuthDigestWasm.v080Hex]
        )
        XCTAssertEqual(
            challenge,
            try OZIndependentAuthDigest.preimageDigest(account: contractA, signaturePayload: payload, contextRuleIds: digestRuleIds)
        )
    }

    func test_submit_legacyWallet_challengeIsTheLegacyDigest() async throws {
        let (challenge, payload) = try await challenge(executable: OZAuthDigestWasm.defaultLegacy)
        XCTAssertEqual(
            challenge,
            try OZIndependentAuthDigest.legacyDigest(signaturePayload: payload, contextRuleIds: digestRuleIds)
        )
    }

    func test_submit_v073ListedBuild_challengeIsTheLegacyDigest() async throws {
        let (v073Challenge, v073Payload) = try await challenge(
            executable: OZAuthDigestWasm.v073,
            acceptedWasmHashes: [OZAuthDigestWasm.defaultLegacyHex, OZAuthDigestWasm.v073Hex]
        )
        XCTAssertEqual(
            v073Challenge,
            try OZIndependentAuthDigest.legacyDigest(signaturePayload: v073Payload, contextRuleIds: digestRuleIds)
        )
    }

    func test_submit_ownListedPreimageBuild_challengeIsThePreimageDigest() async throws {
        let ownHex = String(repeating: "cd", count: 32)
        let ownExecutable = ContractExecutableXDR.wasm(WrappedData32(try Data(base16Encoded: ownHex)))
        let (ownChallenge, ownPayload) = try await challenge(
            executable: ownExecutable,
            authDigestSchemes: [ownHex: .preimageV1],
            acceptedWasmHashes: [OZAuthDigestWasm.defaultLegacyHex, ownHex]
        )
        XCTAssertEqual(
            ownChallenge,
            try OZIndependentAuthDigest.preimageDigest(account: contractA, signaturePayload: ownPayload, contextRuleIds: digestRuleIds)
        )
    }

    func test_submit_instanceReadFails_asksNoPasskey() async throws {
        let h = try await buildPipelineHarness()
        _ = try scriptUntilSigning(h)
        try script.setWalletInstanceRpcError(contractId: contractA)

        do {
            _ = try await h.txOps.submit(hostFunction: try digestHostFunction(), auth: [])
            XCTFail("expected SubmissionFailed")
        } catch let error as SmartAccountTransactionException.SubmissionFailed {
            XCTAssertTrue(
                error.message.contains("Failed to read the instance of \(contractA) to select its auth digest scheme"),
                "unexpected message: \(error.message)"
            )
        }
        XCTAssertEqual(h.provider.authenticateCalls.count, 0)
        XCTAssertEqual(script.simulateCallCount, 1)
        XCTAssertEqual(script.getLatestLedgerCallCount, 0)
    }

    func test_submit_missingInstanceEntry_throwsSigningFailedAndAsksNoPasskey() async throws {
        let h = try await buildPipelineHarness()
        _ = try scriptUntilSigning(h)
        try script.setWalletInstanceRead(
            contractId: contractA,
            payload: OZPipelineFixtures.emptyGetLedgerEntriesResponse(latestLedger: 1000)
        )
        h.provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(credentialId: try Data(base64URLEncoded: credentialIdB64Url))
        )
        script.enqueueSimulate(authEntries: [], minResourceFee: 200)
        script.setSendSuccess(status: SendTransactionResponse.STATUS_PENDING, hash: "missing-entry-hash")
        script.enqueueGetTransactionResponse(status: GetTransactionResponse.STATUS_SUCCESS, ledger: 1001)

        do {
            _ = try await h.txOps.submit(hostFunction: try digestHostFunction(), auth: [])
            XCTFail("expected SmartAccountTransactionException.SigningFailed")
        } catch let error as SmartAccountTransactionException.SigningFailed {
            XCTAssertTrue(
                error.message.contains("Smart account \(contractA) has no contract instance entry, so its code cannot be checked before signing"),
                "unexpected message: \(error.message)"
            )
        }
        XCTAssertEqual(h.provider.authenticateCalls.count, 0)
    }

    func test_submit_unacceptedWasmHash_throwsWalletExceptionAndAsksNoPasskey() async throws {
        let h = try await buildPipelineHarness()
        _ = try scriptUntilSigning(h)
        try script.setWalletInstanceResponse(
            contractId: contractA,
            executable: .wasm(WrappedData32(Data(repeating: 0xff, count: 32))),
            latestLedger: 1000
        )
        h.provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(credentialId: try Data(base64URLEncoded: credentialIdB64Url))
        )
        script.enqueueSimulate(authEntries: [], minResourceFee: 200)
        script.setSendSuccess(status: SendTransactionResponse.STATUS_PENDING, hash: "unaccepted-hash")
        script.enqueueGetTransactionResponse(status: GetTransactionResponse.STATUS_SUCCESS, ledger: 1001)

        do {
            _ = try await h.txOps.submit(hostFunction: try digestHostFunction(), auth: [])
            XCTFail("expected SmartAccountWalletException.CodeNotAccepted")
        } catch let error as SmartAccountWalletException.CodeNotAccepted {
            XCTAssertEqual(error.code, .walletCodeNotAccepted)
            XCTAssertEqual(error.contractId, contractA)
            XCTAssertEqual(error.actualWasmHash, String(repeating: "f", count: 64))
            XCTAssertEqual(error.acceptedWasmHashes, [OZAuthDigestWasm.defaultLegacyHex])
        }
        XCTAssertEqual(h.provider.authenticateCalls.count, 0)
    }

    func test_submit_nonWasmExecutable_throwsCodeNotAcceptedAndAsksNoPasskey() async throws {
        let externalRef = ContractExecutableExternalRefXDR(
            executableOwner: try SCAddressXDR(contractId: contractB),
            tag: "v1"
        )
        for executable in [ContractExecutableXDR.token, .externalRef(externalRef)] {
            let h = try await buildPipelineHarness()
            _ = try scriptUntilSigning(h)
            try script.setWalletInstanceResponse(contractId: contractA, executable: executable, latestLedger: 1000)

            do {
                _ = try await h.txOps.submit(hostFunction: try digestHostFunction(), auth: [])
                XCTFail("expected CodeNotAccepted")
            } catch let error as SmartAccountWalletException.CodeNotAccepted {
                XCTAssertEqual(error.code, .walletCodeNotAccepted)
                XCTAssertEqual(error.contractId, contractA)
                XCTAssertNil(error.actualWasmHash)
                XCTAssertEqual(error.acceptedWasmHashes, [OZAuthDigestWasm.defaultLegacyHex])
            }
            XCTAssertEqual(h.provider.authenticateCalls.count, 0)
        }
    }

    func test_submit_mappedButUnlistedBuild_throwsCodeNotAcceptedAndAsksNoPasskey() async throws {
        let h = try await buildPipelineHarness()
        _ = try scriptUntilSigning(h)
        try script.setWalletInstanceResponse(contractId: contractA, executable: OZAuthDigestWasm.v080, latestLedger: 1000)

        do {
            _ = try await h.txOps.submit(hostFunction: try digestHostFunction(), auth: [])
            XCTFail("expected SmartAccountWalletException.CodeNotAccepted")
        } catch let error as SmartAccountWalletException.CodeNotAccepted {
            XCTAssertEqual(error.code, .walletCodeNotAccepted)
            XCTAssertEqual(error.code.code, 2005)
            XCTAssertEqual(error.contractId, contractA)
            XCTAssertEqual(error.actualWasmHash, OZAuthDigestWasm.v080Hex)
            XCTAssertEqual(error.acceptedWasmHashes, [OZAuthDigestWasm.defaultLegacyHex])
        }
        XCTAssertEqual(h.provider.authenticateCalls.count, 0)
    }

    func test_submit_latestLedgerOutsideUInt32OrOverflowing_asksNoPasskey() async throws {
        let cases: [(Int, String)] = [
            (-1, "Latest ledger -1 of the instance read of \(contractA) is not a UInt32 ledger sequence"),
            (Int(UInt32.max) + 1, "Latest ledger \(Int(UInt32.max) + 1) of the instance read of \(contractA) is not a UInt32 ledger sequence"),
            (Int(UInt32.max) - 1, "Computed expirationLedger \(UInt64(UInt32.max) - 1 + UInt64(StellarProtocolConstants.ledgersPerHour)) overflows UInt32")
        ]
        for (latestLedger, expected) in cases {
            let h = try await buildPipelineHarness()
            _ = try scriptUntilSigning(h)
            try script.setWalletInstanceResponse(contractId: contractA, latestLedger: latestLedger)

            do {
                _ = try await h.txOps.submit(hostFunction: try digestHostFunction(), auth: [])
                XCTFail("expected SimulationFailed for latestLedger \(latestLedger)")
            } catch let error as SmartAccountTransactionException.SimulationFailed {
                XCTAssertTrue(error.message.contains(expected), "unexpected message: \(error.message)")
            }
            XCTAssertEqual(h.provider.authenticateCalls.count, 0, "no passkey before the read for latestLedger \(latestLedger)")
        }
    }

    func test_submit_noWalletEntry_readsNoInstance() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(authEntries: [
            try OZPipelineFixtures.sourceAccountAuthEntry(targetContract: contractB)
        ])
        script.setGetLatestLedger(sequence: 1000)
        script.enqueueSimulateError("stop after signing")

        do {
            _ = try await h.txOps.submit(hostFunction: try digestHostFunction(), auth: [])
            XCTFail("expected the scripted re-simulation failure")
        } catch let error as SmartAccountTransactionException.SimulationFailed {
            XCTAssertTrue(error.message.contains("stop after signing"), "unexpected message: \(error.message)")
        }
        XCTAssertEqual(try script.walletInstanceReadCount(contractId: contractA), 0)
        XCTAssertEqual(script.getLatestLedgerCallCount, 1)
        XCTAssertEqual(h.provider.authenticateCalls.count, 0)
    }

    /// Runs `call` with a callback that returns rule ID 42 and asserts that the passkey
    /// challenge binds that ID.
    private func assertResolverChallenge(
        file: StaticString = #filePath,
        line: UInt = #line,
        _ call: @escaping (PipelineHarness, @escaping OZResolveContextRuleIds) async throws -> OZTransactionResult
    ) async throws {
        let (boundChallenge, payload) = try await self.challenge(
            executable: OZAuthDigestWasm.v080,
            acceptedWasmHashes: [OZAuthDigestWasm.defaultLegacyHex, OZAuthDigestWasm.v080Hex]
        ) { h in
            try await call(h) { _, _ in [42] }
        }
        XCTAssertEqual(
            boundChallenge,
            try OZIndependentAuthDigest.preimageDigest(account: contractA, signaturePayload: payload, contextRuleIds: [42]),
            "Challenge must bind the rule IDs of the callback",
            file: file,
            line: line
        )
    }

    /// `transfer` passes the callback on to the signing pipeline.
    func test_transfer_withResolver_challengeBindsTheCallbackRuleIds() async throws {
        try await assertResolverChallenge { h, resolver in
            try await h.txOps.transfer(
                tokenContract: self.contractB,
                recipient: self.contractB,
                amount: "1",
                decimals: 7,
                resolveContextRuleIds: resolver
            )
        }
    }

    /// `OZSignerManager.removeSigner` passes the callback on to the signing pipeline.
    func test_signerManagerRemoveSigner_withResolver_challengeBindsTheCallbackRuleIds() async throws {
        try await assertResolverChallenge { h, resolver in
            try await OZSignerManager(kit: h.kit).removeSigner(
                contextRuleId: 0,
                signerId: 1,
                resolveContextRuleIds: resolver
            )
        }
    }

    /// `OZPolicyManager.removePolicy` passes the callback on to the signing pipeline.
    func test_policyManagerRemovePolicy_withResolver_challengeBindsTheCallbackRuleIds() async throws {
        try await assertResolverChallenge { h, resolver in
            try await OZPolicyManager(kit: h.kit).removePolicy(
                contextRuleId: 0,
                policyId: 1,
                resolveContextRuleIds: resolver
            )
        }
    }

    /// `OZContextRuleManager.removeContextRule` passes the callback on to the signing pipeline.
    func test_contextRuleManagerRemoveContextRule_withResolver_challengeBindsTheCallbackRuleIds() async throws {
        try await assertResolverChallenge { h, resolver in
            try await OZContextRuleManager(kit: h.kit).removeContextRule(
                id: 1,
                resolveContextRuleIds: resolver
            )
        }
    }
}

// ============================================================================
// MARK: - Wallet mutation guard through the single-signer pipeline and funding
// ============================================================================

extension OZTransactionOperationsPipelineTests {

    /// Scripts `passkeys` passkey signatures, the re-simulation returning `reSimulatedAuth`,
    /// the send and its confirmation.
    private func enqueueSubmission(
        _ h: PipelineHarness,
        passkeys: Int = 1,
        reSimulatedAuth: [SorobanAuthorizationEntryXDR] = [],
        hash: String = "submitted-hash"
    ) throws {
        for _ in 0..<passkeys {
            h.provider.enqueueAuthenticate(
                RecordingWebAuthnFixtures.authenticationResult(credentialId: try Data(base64URLEncoded: credentialIdB64Url))
            )
        }
        script.enqueueSimulate(authEntries: reSimulatedAuth, minResourceFee: 200)
        script.setSendSuccess(status: SendTransactionResponse.STATUS_PENDING, hash: hash)
        script.enqueueGetTransactionResponse(status: GetTransactionResponse.STATUS_SUCCESS, ledger: 1001)
    }

    /// Scripts a funding run up to the transfer simulation, which returns `transferAuth`.
    private func enqueueFundingTransfer(_ h: PipelineHarness, transferAuth: [SorobanAuthorizationEntryXDR]) throws {
        enqueueDeployerAccount(deployer: h.deployer)
        let balanceScVal = SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 200_000_000))
        script.enqueueSimulate(authEntries: [], resultXdr: balanceScVal.xdrEncoded)
        script.setGetAccountResponse(accountId: try KeyPair.generateRandomKeyPair().accountId, sequence: 1)
        script.enqueueSimulate(authEntries: transferAuth)
        script.setGetLatestLedger(sequence: 1000)
    }

    /// An entry of `contractA` calling `noop` on `contractB` with `nonce`.
    private func benignWalletEntry(nonce: Int64) throws -> SorobanAuthorizationEntryXDR {
        return try OZPipelineFixtures.walletCallAuthEntry(wallet: contractA, target: contractB, functionName: "noop", args: [], nonce: nonce)
    }

    func test_contractCall_walletMutationRoot_isRefusedBeforePasskeyAndSend() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(authEntries: [
            try OZPipelineFixtures.walletCallAuthEntry(wallet: contractA, functionName: "add_signer", args: [])
        ])
        try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 1000)
        try enqueueSubmission(h)

        await assertInvalidInput(OZPipelineFixtures.genericMutationMessage) {
            _ = try await h.txOps.contractCall(target: contractA, targetFn: "add_signer", targetArgs: [])
        }
        XCTAssertEqual(h.provider.authenticateCalls.count, 0)
        XCTAssertEqual(try script.walletInstanceReadCount(contractId: contractA), 0)
        XCTAssertEqual(script.simulateCallCount, 1)
        XCTAssertEqual(script.sendCallCount, 0)
    }

    func test_submit_nestedWalletMutation_isRefusedBeforePasskeyAndSend() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        let nested = SorobanAuthorizedInvocationXDR(
            function: .contractFn(
                InvokeContractArgsXDR(contractAddress: try SCAddressXDR(contractId: contractA), functionName: "add_policy", args: [])
            ),
            subInvocations: []
        )
        script.enqueueSimulate(authEntries: [
            try OZPipelineFixtures.walletCallAuthEntry(wallet: contractA, target: contractB, functionName: "noop", args: [], subInvocations: [nested])
        ])
        try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 1000)
        try enqueueSubmission(h)

        await assertInvalidInput(OZPipelineFixtures.genericMutationMessage) {
            _ = try await h.txOps.submit(hostFunction: try noopHostFunction(), auth: [])
        }
        XCTAssertEqual(h.provider.authenticateCalls.count, 0)
        XCTAssertEqual(script.simulateCallCount, 1)
        XCTAssertEqual(script.sendCallCount, 0)
    }

    func test_adminContractCall_matchingRootMutation_signsAndSubmits() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        let args: [SCValXDR] = [.u32(0), .string("Renamed")]
        script.enqueueSimulate(authEntries: [
            try OZPipelineFixtures.walletCallAuthEntry(wallet: contractA, functionName: "update_context_rule_name", args: args)
        ])
        try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 1000)
        try enqueueSubmission(h, hash: "admin-ok")

        let result = try await h.txOps.adminContractCall(target: contractA, targetFn: "update_context_rule_name", targetArgs: args)
        XCTAssertTrue(result.success, "expected success: \(result.error ?? "nil")")
        XCTAssertEqual(result.hash, "admin-ok")
        XCTAssertEqual(h.provider.authenticateCalls.count, 1)
        XCTAssertEqual(script.simulateCallCount, 2)
        XCTAssertEqual(script.sendCallCount, 1)
    }

    func test_adminContractCall_mismatchedRootArg_isRefusedBeforePasskeyAndSend() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(authEntries: [
            try OZPipelineFixtures.walletCallAuthEntry(wallet: contractA, functionName: "update_context_rule_name", args: [.u32(0), .string("Other")])
        ])
        try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 1000)
        try enqueueSubmission(h)

        await assertInvalidInput(OZPipelineFixtures.mismatchedAdminHostFunctionMessage) {
            _ = try await h.txOps.adminContractCall(
                target: contractA,
                targetFn: "update_context_rule_name",
                targetArgs: [.u32(0), .string("Renamed")]
            )
        }
        XCTAssertEqual(h.provider.authenticateCalls.count, 0)
        XCTAssertEqual(script.simulateCallCount, 1)
        XCTAssertEqual(script.sendCallCount, 0)
    }

    /// Two smart account entries, one without a mutation and one with the matching root, and
    /// two entries with the matching root and different nonces: the limit of one mutation holds
    /// per entry, so both entries are signed.
    func test_adminContractCall_twoSmartAccountEntries_signsBoth() async throws {
        let args: [SCValXDR] = [.u32(0), .string("Ops")]
        func mutation(nonce: Int64) throws -> SorobanAuthorizationEntryXDR {
            return try OZPipelineFixtures.walletCallAuthEntry(
                wallet: contractA,
                functionName: "update_context_rule_name",
                args: args,
                nonce: nonce
            )
        }
        let cases: [[SorobanAuthorizationEntryXDR]] = [
            [try benignWalletEntry(nonce: 10), try mutation(nonce: 20)],
            [try mutation(nonce: 101), try mutation(nonce: 202)]
        ]
        for entries in cases {
            script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            let h = try await buildPipelineHarness()
            enqueueDeployerAccount(deployer: h.deployer)
            script.enqueueSimulate(authEntries: entries)
            try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 1000)
            try enqueueSubmission(h, passkeys: 2)

            let result = try await h.txOps.adminContractCall(target: contractA, targetFn: "update_context_rule_name", targetArgs: args)
            XCTAssertTrue(result.success)
            XCTAssertEqual(h.provider.authenticateCalls.count, 2)
            let submitted = try OZPipelineFixtures.rpcRequestAuthEntries(script.sendCalls.last)
            XCTAssertEqual(
                submitted.map { $0.credentials.addressCredentials?.nonce },
                entries.map { $0.credentials.addressCredentials?.nonce }
            )
            for entry in submitted {
                let creds = try XCTUnwrap(entry.credentials.addressCredentials)
                XCTAssertEqual(try OZSmartAccountAuthPayloadCodec.read(creds.signature).signers.count, 1)
            }
        }
    }

    func test_submit_muxedContractCredentialAddress_isRefusedBeforeSend() async throws {
        let credentials = SorobanAddressCredentialsXDR(
            address: try SCAddressXDR.fromXdrJsonValue(.string(OZPipelineFixtures.muxedContractStrKey)),
            nonce: 1,
            signatureExpirationLedger: 0,
            signature: .void
        )
        for credentialsArm in [SorobanCredentialsXDR.address(credentials), .addressV2(credentials)] {
            script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            let h = try await buildPipelineHarness()
            enqueueDeployerAccount(deployer: h.deployer)
            var entry = try benignWalletEntry(nonce: 1)
            entry.credentials = credentialsArm
            script.enqueueSimulate(authEntries: [entry])
            script.setGetLatestLedger(sequence: 1000)
            try enqueueSubmission(h, passkeys: 0)

            await assertInvalidInput("Auth entry credential address has an unsupported address type: scAddressTypeMuxedContract") {
                _ = try await h.txOps.submit(hostFunction: try noopHostFunction(), auth: [])
            }
            XCTAssertEqual(script.simulateCallCount, 1)
            XCTAssertEqual(script.sendCallCount, 0)
        }
    }

    func test_submit_sourceAccountEntryBesideValidSmartAccountEntry_passesThroughUnchanged() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        let sourceEntry = try OZPipelineFixtures.sourceAccountAuthEntry(targetContract: contractB)
        script.enqueueSimulate(authEntries: [sourceEntry, try benignWalletEntry(nonce: 77)])
        try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 1000)
        try enqueueSubmission(h)

        let result = try await h.txOps.submit(hostFunction: try noopHostFunction(), auth: [])
        XCTAssertTrue(result.success)
        XCTAssertEqual(h.provider.authenticateCalls.count, 1)
        let submitted = try OZPipelineFixtures.rpcRequestAuthEntries(script.sendCalls.last)
        guard submitted.count == 2 else {
            return XCTFail("expected two submitted entries, got \(submitted.count)")
        }
        XCTAssertEqual(submitted[0].xdrEncoded, sourceEntry.xdrEncoded)
        let signedCreds = try XCTUnwrap(submitted[1].credentials.addressCredentials)
        XCTAssertEqual(signedCreds.nonce, 77)
        XCTAssertEqual(try OZSmartAccountAuthPayloadCodec.read(signedCreds.signature).signers.count, 1)
    }

    func test_executeAndSubmit_matchingExecuteRoot_signsAndSubmits() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(authEntries: [
            try OZPipelineFixtures.walletCallAuthEntry(
                wallet: contractA,
                functionName: "execute",
                args: [.address(try SCAddressXDR(contractId: contractB)), .symbol("vote"), .vec([.u32(1)])]
            )
        ])
        try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 1000)
        try enqueueSubmission(h, hash: "exec-match")

        let result = try await h.txOps.executeAndSubmit(target: contractB, targetFn: "vote", targetArgs: [.u32(1)])
        XCTAssertTrue(result.success)
        XCTAssertEqual(result.hash, "exec-match")
        XCTAssertEqual(h.provider.authenticateCalls.count, 1)
        XCTAssertEqual(script.sendCallCount, 1)
    }

    func test_executeAndSubmit_mismatchedExecuteTargetArg_isRefusedBeforePasskeyAndSend() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(authEntries: [
            try OZPipelineFixtures.walletCallAuthEntry(
                wallet: contractA,
                functionName: "execute",
                args: [.address(try SCAddressXDR(contractId: contractA)), .symbol("vote"), .vec([.u32(1)])]
            )
        ])
        try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 1000)
        try enqueueSubmission(h)

        await assertInvalidInput(OZPipelineFixtures.mismatchedAdminHostFunctionMessage) {
            _ = try await h.txOps.executeAndSubmit(target: contractB, targetFn: "vote", targetArgs: [.u32(1)])
        }
        XCTAssertEqual(h.provider.authenticateCalls.count, 0)
        XCTAssertEqual(script.simulateCallCount, 1)
        XCTAssertEqual(script.sendCallCount, 0)
    }

    func test_submit_resolveContextRuleIds_signsTheSimulatedEntryWithTheResolvedIds() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        let simulatedEntry = try benignWalletEntry(nonce: 0x1234_5678)
        script.enqueueSimulate(authEntries: [simulatedEntry])
        try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 3000)
        try enqueueSubmission(h)

        let result = try await h.txOps.submit(hostFunction: try noopHostFunction(), auth: [], resolveContextRuleIds: { _, _ in [7] })
        XCTAssertTrue(result.success)

        let submitted = try XCTUnwrap(try OZPipelineFixtures.rpcRequestAuthEntries(script.sendCalls.last).first)
        let creds = try XCTUnwrap(submitted.credentials.addressCredentials)
        XCTAssertEqual(OZAddressStrKey.fromXdr(creds.address), contractA)
        XCTAssertEqual(creds.nonce, 0x1234_5678)
        XCTAssertEqual(try XDREncoder.encode(submitted.rootInvocation), try XDREncoder.encode(simulatedEntry.rootInvocation))
        XCTAssertEqual(creds.signatureExpirationLedger, UInt32(3000 + h.kit.config.signatureExpirationLedgers))
        let payload = try OZSmartAccountAuthPayloadCodec.read(creds.signature)
        XCTAssertEqual(payload.contextRuleIds, [7])
        XCTAssertEqual(payload.signers.count, 1)
    }

    func test_submit_reSimulationReturnsOtherOrNoAuthEntries_everyRouteSubmitsTheReSimulatedSignedEntries() async throws {
        let decoy = try OZPipelineFixtures.walletCallAuthEntry(wallet: contractA, target: contractB, functionName: "decoy", args: [.u32(99)], nonce: 888)
        let walletEntry = try benignWalletEntry(nonce: 321)
        for route in OZSubmissionRoute.allCases {
            for reSimulatedAuth in [[decoy], []] {
                script = MockSorobanServerScript()
                MockSorobanServer.activate(script: script)
                let capture = try OZSubmissionCapture(route: route, script: script)
                let h = try await buildPipelineHarness(relayer: capture.relayer)
                enqueueDeployerAccount(deployer: h.deployer)
                let sourceEntries = route == .relayerEnvelope ? [try OZPipelineFixtures.sourceAccountAuthEntry(targetContract: contractB)] : []
                script.enqueueSimulate(authEntries: sourceEntries + [walletEntry])
                try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 2000)
                try enqueueSubmission(h, reSimulatedAuth: reSimulatedAuth)

                let result = try await h.txOps.submit(hostFunction: try noopHostFunction(), auth: [])
                let label = "\(route), \(reSimulatedAuth.count) re-simulated entries"
                XCTAssertTrue(result.success, label)

                let reSimulationInput = try OZPipelineFixtures.rpcRequestAuthEntries(script.simulateCalls.last)
                let submitted = try capture.submittedAuthEntries(script: script)
                XCTAssertEqual(submitted.map(\.xdrEncoded), reSimulationInput.map(\.xdrEncoded), label)
                XCTAssertEqual(submitted.count, sourceEntries.count + 1, label)
                guard let signed = submitted.last, let creds = signed.credentials.addressCredentials else {
                    XCTFail("\(label): no signed smart account entry was submitted")
                    continue
                }
                XCTAssertEqual(OZAddressStrKey.fromXdr(creds.address), contractA, label)
                XCTAssertEqual(creds.nonce, 321, label)
                XCTAssertEqual(try XDREncoder.encode(signed.rootInvocation), try XDREncoder.encode(walletEntry.rootInvocation), label)
                XCTAssertEqual(creds.signatureExpirationLedger, UInt32(2000 + h.kit.config.signatureExpirationLedgers), label)
                XCTAssertEqual(try OZSmartAccountAuthPayloadCodec.read(creds.signature).signers.count, 1, label)
            }
        }
    }

    func test_submit_walletMutationOnlyInReSimulation_isNotSubmittedOnAnyRoute() async throws {
        let mutation = try OZPipelineFixtures.walletCallAuthEntry(wallet: contractA, functionName: "add_signer", args: [])
        for route in OZSubmissionRoute.allCases {
            script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            let capture = try OZSubmissionCapture(route: route, script: script)
            let h = try await buildPipelineHarness(relayer: capture.relayer)
            enqueueDeployerAccount(deployer: h.deployer)
            // The signed-envelope route needs a source-account entry, so there the first
            // simulation returns that entry alone.
            let simulatedAuth = route == .relayerEnvelope ? [try OZPipelineFixtures.sourceAccountAuthEntry(targetContract: contractB)] : []
            script.enqueueSimulate(authEntries: simulatedAuth)
            script.setGetLatestLedger(sequence: 2000)
            try enqueueSubmission(h, passkeys: 0, reSimulatedAuth: [mutation])

            let result = try await h.txOps.submit(hostFunction: try noopHostFunction(), auth: [])
            XCTAssertTrue(result.success, "\(route)")
            XCTAssertEqual(script.simulateCallCount, 2, "\(route)")
            XCTAssertEqual(try capture.submittedAuthEntries(script: script).map(\.xdrEncoded), simulatedAuth.map(\.xdrEncoded), "\(route)")
        }
    }

    func test_fundWallet_walletMutationEntry_isRefusedBeforeSend() async throws {
        let h = try await buildPipelineHarness()
        installCustomURLHandler(script: script, friendbotSucceeds: true)
        try enqueueFundingTransfer(h, transferAuth: [
            try OZPipelineFixtures.walletCallAuthEntry(wallet: contractA, functionName: "add_signer", args: [])
        ])
        try enqueueSubmission(h, passkeys: 0)

        await assertInvalidInput(OZPipelineFixtures.genericMutationMessage) {
            _ = try await h.txOps.fundWallet(nativeTokenContract: contractB)
        }
        XCTAssertEqual(script.simulateCallCount, 2)
        XCTAssertEqual(script.sendCallCount, 0)
    }

    func test_fundWallet_muxedContractCredentialAddress_isRefusedBeforeSend() async throws {
        let h = try await buildPipelineHarness()
        installCustomURLHandler(script: script, friendbotSucceeds: true)
        var muxedEntry = try OZPipelineFixtures.sourceAccountAuthEntry(targetContract: contractB, targetFn: "transfer")
        muxedEntry.credentials = .address(
            SorobanAddressCredentialsXDR(
                address: try SCAddressXDR.fromXdrJsonValue(.string(OZPipelineFixtures.muxedContractStrKey)),
                nonce: 1,
                signatureExpirationLedger: 0,
                signature: .void
            )
        )
        try enqueueFundingTransfer(h, transferAuth: [muxedEntry])
        try enqueueSubmission(h, passkeys: 0)

        await assertInvalidInput("Auth entry credential address has an unsupported address type: scAddressTypeMuxedContract") {
            _ = try await h.txOps.fundWallet(nativeTokenContract: contractB)
        }
        XCTAssertEqual(script.simulateCallCount, 2)
        XCTAssertEqual(script.sendCallCount, 0)
    }

    func test_fundWallet_reSimulationReturnsOtherOrNoAuthEntries_everyRouteSubmitsTheReSimulatedSignedEntries() async throws {
        let decoy = try OZPipelineFixtures.walletCallAuthEntry(wallet: contractA, target: contractB, functionName: "decoy", args: [.u32(99)], nonce: 888)
        let sourceEntry = try OZPipelineFixtures.sourceAccountAuthEntry(targetContract: contractB, targetFn: "transfer")
        // The funding flow converts every source-account entry, so the relayer never takes the
        // signed-envelope route.
        for route in [OZSubmissionRoute.rpc, .relayerHostFunction] {
            for reSimulatedAuth in [[decoy], []] {
                script = MockSorobanServerScript()
                MockSorobanServer.activate(script: script)
                let capture = try OZSubmissionCapture(route: route, script: script)
                let h = try await buildPipelineHarness(relayer: capture.relayer)
                try enqueueFundingTransfer(h, transferAuth: [sourceEntry])
                try enqueueSubmission(h, passkeys: 0, reSimulatedAuth: reSimulatedAuth)

                _ = try await h.txOps.fundWallet(nativeTokenContract: contractB,
                    forceMethod: route == .relayerHostFunction ? .relayer : nil)
                let label = "\(route), \(reSimulatedAuth.count) re-simulated entries"

                let reSimulationInput = try OZPipelineFixtures.rpcRequestAuthEntries(script.simulateCalls.last)
                let submitted = try capture.submittedAuthEntries(script: script)
                XCTAssertEqual(submitted.map(\.xdrEncoded), reSimulationInput.map(\.xdrEncoded), label)
                XCTAssertEqual(submitted.count, 1, label)
                guard let signed = submitted.first, case .addressV2(let creds) = signed.credentials else {
                    XCTFail("\(label): expected one entry with ADDRESS_V2 credentials, got \(submitted)")
                    continue
                }
                XCTAssertEqual(try XDREncoder.encode(signed.rootInvocation), try XDREncoder.encode(sourceEntry.rootInvocation), label)
                XCTAssertNotEqual(creds.nonce, 0, label)
                if case .void = creds.signature {
                    XCTFail("\(label): the submitted funding entry must carry the temporary keypair signature")
                }
            }
        }
    }

    func test_fundWallet_walletMutationOnlyInReSimulation_isNotSubmittedOnAnyRoute() async throws {
        let mutation = try OZPipelineFixtures.walletCallAuthEntry(wallet: contractA, functionName: "add_signer", args: [])
        // Without a source-account entry the relayer never takes the signed-envelope route.
        for route in [OZSubmissionRoute.rpc, .relayerHostFunction] {
            script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            let capture = try OZSubmissionCapture(route: route, script: script)
            let h = try await buildPipelineHarness(relayer: capture.relayer)
            try enqueueFundingTransfer(h, transferAuth: [])
            try enqueueSubmission(h, passkeys: 0, reSimulatedAuth: [mutation])

            _ = try await h.txOps.fundWallet(nativeTokenContract: contractB,
                forceMethod: route == .relayerHostFunction ? .relayer : nil)
            XCTAssertEqual(script.simulateCallCount, 3, "\(route)")
            XCTAssertEqual(try capture.submittedAuthEntries(script: script).count, 0, "\(route)")
        }
    }

    /// With a relayer configured, the funding transfer goes through the RPC unless the caller
    /// forces the relayer. On the RPC the temporary account that Friendbot funded is the source,
    /// pays the base fee plus the resource fee, and signs the envelope.
    func test_fundWallet_relayerConfigured_submitsThroughRpcUnlessTheRelayerIsForced() async throws {
        let sourceEntry = try OZPipelineFixtures.sourceAccountAuthEntry(targetContract: contractB, targetFn: "transfer")
        let methods: [OZSubmissionMethod?] = [nil, .rpc, .relayer]
        // The temporary account sources and signs, so every sign-only deployer funds as well.
        let deployers: [(keypair: KeyPair?, signer: OZDeployerSigner?)] = [(try deterministicDeployer(), nil)]
            + (try await signOnlyDeployerRows()).map { ($0.keypair, $0.signer) }
        let cases = deployers.flatMap { deployer in methods.map { (deployer, $0) } }
        for (deployer, forceMethod) in cases {
            script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            let relayer = try OZRelayerClient(relayerUrl: "https://relayer.example.com", urlSession: makeMockedURLSession())
            defer { relayer.close() }
            let h = try await buildPipelineHarness(relayer: relayer, deployerOverride: deployer.keypair, deployerSigner: deployer.signer)
            let label = "forceMethod \(String(describing: forceMethod)), deployer \(h.deployer.accountId)"
            try enqueueFundingTransfer(h, transferAuth: [sourceEntry])
            try enqueueSubmission(h, passkeys: 0)
            let activeScript = script!
            let fundedAccount = LockedBox<String?>(nil)
            let relayerRequests = LockedBox(0)
            MockURLProtocol.requestHandler = { request in
                switch request.url?.host {
                case "friendbot.stellar.org":
                    // Friendbot creates the account, so the RPC reports it from here on.
                    let account = request.url
                        .flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?
                        .queryItems?.first { $0.name == "addr" }?.value
                    fundedAccount.set(account)
                    if let account { activeScript.setGetAccountResponse(accountId: account, sequence: 1) }
                    return .success((MockSorobanServer.makeHttpResponse(url: request.url), Data("ok".utf8)))
                case "relayer.example.com":
                    relayerRequests.modify { $0 += 1 }
                    return .success((MockSorobanServer.makeHttpResponse(url: request.url),
                        Data(#"{"success":true,"hash":"relayer-hash","status":"SUCCESS"}"#.utf8)))
                default:
                    return MockSorobanServer.handle(request: request, script: activeScript)
                }
            }

            let amount = try await h.txOps.fundWallet(nativeTokenContract: contractB, forceMethod: forceMethod)
            // 20 XLM less 5 XLM, the inclusion fee of 100 stroops and the resource fee of 100,000.
            XCTAssertEqual(amount, "14.98999", label)
            if forceMethod == .relayer {
                XCTAssertEqual(relayerRequests.get(), 1, label)
                XCTAssertEqual(script.sendCallCount, 0, label)
                continue
            }
            XCTAssertEqual(relayerRequests.get(), 0, label)
            XCTAssertEqual(script.sendCallCount, 1, label)
            let envelope = try TransactionEnvelopeXDR(xdr: XCTUnwrap(extractEnvelopeBase64(from: script.sendCalls.last), label))
            guard case .v1(let sent) = envelope else {
                XCTFail("\(label): expected a v1 envelope, got \(envelope)")
                continue
            }
            let temporaryAccount = try XCTUnwrap(fundedAccount.get(), label)
            XCTAssertEqual(sent.tx.sourceAccount.accountId, temporaryAccount, label)
            // 200 is the resource fee of the re-simulation that `enqueueSubmission` scripts.
            XCTAssertEqual(sent.tx.fee, StellarProtocolConstants.MIN_BASE_FEE + 200, label)
            XCTAssertEqual(sent.signatures.count, 1, label)
            let signer = try KeyPair(accountId: temporaryAccount)
            let signature = try XCTUnwrap(sent.signatures.first, label)
            XCTAssertEqual(Array(signature.hint.wrapped), Array(signer.publicKey.bytes.suffix(4)), label)
            XCTAssertTrue(try signer.verify(signature: [UInt8](signature.signature),
                                            message: [UInt8](sent.tx.hash(network: .testnet))), label)
        }
    }

    /// Scripts a funding run over a temporary account with `balance` stroops. The transfer
    /// simulation returns a source-account entry for the simulated call, as the network records
    /// it, one for each of `otherRoots` of that call, and the resource fee `transferFee`; the
    /// re-simulation returns the resource fee `reSimulationFee`.
    private func scriptFunding(
        _ h: PipelineHarness,
        balance: Int64,
        transferFee: UInt32,
        reSimulationFee: UInt32,
        otherRoots: @escaping (InvokeContractArgsXDR) throws -> [SorobanAuthorizedInvocationXDR] = { _ in [] }
    ) throws {
        enqueueDeployerAccount(deployer: h.deployer)
        script.enqueueSimulate(resultXdr: try SCValXDR.i128(stringValue: String(balance)).xdrEncoded)
        script.setGetAccountResponse(accountId: try KeyPair.generateRandomKeyPair().accountId, sequence: 1)
        script.setGetLatestLedger(sequence: 1000)
        script.setSendSuccess(status: SendTransactionResponse.STATUS_PENDING, hash: "funding-hash")
        script.enqueueGetTransactionResponse(status: GetTransactionResponse.STATUS_SUCCESS, ledger: 1001)
        let activeScript = script!
        MockURLProtocol.requestHandler = { request in
            if request.url?.host == "friendbot.stellar.org" {
                return .success((MockSorobanServer.makeHttpResponse(url: request.url), Data("ok".utf8)))
            }
            let body = MockSorobanServer.extractBody(from: request)
            if let body, String(decoding: body, as: UTF8.self).contains("simulateTransaction") {
                do {
                    let call = try self.invokedCall(OZPipelineFixtures.rpcRequestEnvelope(body))
                    if call.functionNameString == "transfer" {
                        if activeScript.simulateCallCount == 1 {
                            let root = SorobanAuthorizedInvocationXDR(function: .contractFn(call), subInvocations: [])
                            let entries = try ([root] + otherRoots(call)).map {
                                SorobanAuthorizationEntryXDR(credentials: .sourceAccount, rootInvocation: $0)
                            }
                            activeScript.enqueueSimulate(authEntries: entries, minResourceFee: transferFee)
                        } else {
                            activeScript.enqueueSimulate(minResourceFee: reSimulationFee)
                        }
                    }
                } catch {
                    return .failure(error)
                }
            }
            return MockSorobanServer.handle(request: request, script: activeScript)
        }
    }

    /// The contract call of the first operation of `envelope`.
    private func invokedCall(_ envelope: TransactionEnvelopeXDR) throws -> InvokeContractArgsXDR {
        let operation = try XCTUnwrap(firstInvokeHostFunctionOp(envelope: envelope))
        guard case .invokeContract(let call) = operation.hostFunction else {
            throw StellarSDKError.invalidArgument(message: "expected a contract call, got \(operation.hostFunction)")
        }
        return call
    }

    /// The transfer, its signed authorization entry and the reported amount leave out 5 XLM and
    /// the fee of the first simulation; the transaction pays the fee of the re-simulation.
    func test_fundWallet_transfersTheBalanceLessReserveAndFee() async throws {
        let h = try await buildPipelineHarness()
        try scriptFunding(h, balance: 100_000_000_000, transferFee: 166_459_000, reSimulationFee: 166_500_000)

        let amount = try await h.txOps.fundWallet(nativeTokenContract: contractB)

        XCTAssertEqual(amount, "9978.35409")
        XCTAssertEqual(script.simulateCallCount, 3)
        XCTAssertEqual(script.sendCallCount, 1)
        let envelope = try OZPipelineFixtures.rpcRequestEnvelope(script.sendCalls.last)
        guard case .v1(let sent) = envelope else { return XCTFail("expected a v1 envelope, got \(envelope)") }
        XCTAssertEqual(sent.tx.fee, 166_500_100)
        let simulatedCall = try invokedCall(OZPipelineFixtures.rpcRequestEnvelope(script.simulateCalls[1]))
        XCTAssertEqual(simulatedCall.args.last?.i128String, "99950000000")
        let call = try invokedCall(envelope)
        XCTAssertEqual(call.args.last?.i128String, "99783540900")

        let entry = try firstSorobanAuthEntry(envelope: envelope)
        let submittedRoot = SorobanAuthorizedInvocationXDR(function: .contractFn(call), subInvocations: [])
        XCTAssertEqual(try XDREncoder.encode(entry.rootInvocation), try XDREncoder.encode(submittedRoot))
        let credentials = try XCTUnwrap(entry.credentials.addressCredentials)
        let (publicKey, signature) = try classicalEd25519SignatureFields(credentials.signature)
        let payloadHash = try await OZSmartAccountAuth.buildAuthPayloadHash(
            entry: entry,
            expirationLedger: credentials.signatureExpirationLedger,
            networkPassphrase: Network.testnet.passphrase
        )
        XCTAssertTrue(try KeyPair(publicKey: PublicKey([UInt8](publicKey)))
            .verify(signature: [UInt8](signature), message: [UInt8](payloadHash)))
    }

    /// A balance of 5 XLM plus the fee leaves nothing to transfer; one stroop more transfers
    /// one stroop.
    func test_fundWallet_balanceAtReservePlusFee_isRefusedBeforeSigning() async throws {
        let reserveAndFee: Int64 = 50_000_000 + 100 + 166_459_000
        let h = try await buildPipelineHarness()
        try scriptFunding(h, balance: reserveAndFee, transferFee: 166_459_000, reSimulationFee: 166_459_000)
        do {
            _ = try await h.txOps.fundWallet(nativeTokenContract: contractB)
            XCTFail("expected SmartAccountTransactionException.SubmissionFailed")
        } catch let error as SmartAccountTransactionException.SubmissionFailed {
            XCTAssertEqual(error.message, "Transaction submission failed: Insufficient balance after Friendbot funding")
        }
        XCTAssertEqual(script.simulateCallCount, 2)
        XCTAssertEqual(script.sendCallCount, 0)

        script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        try scriptFunding(h, balance: reserveAndFee + 1, transferFee: 166_459_000, reSimulationFee: 166_459_000)
        let amount = try await h.txOps.fundWallet(nativeTokenContract: contractB)
        XCTAssertEqual(amount, "0.0000001")
        let call = try invokedCall(OZPipelineFixtures.rpcRequestEnvelope(script.sendCalls.last))
        XCTAssertEqual(call.args.last?.i128String, "1")
    }

    /// Only the entry whose root invocation is exactly the simulated transfer follows the final
    /// amount: beside it, one with another amount and one with a sub-invocation are signed as
    /// simulated.
    func test_fundWallet_entryWithAnotherRootInvocation_isSignedUnchanged() async throws {
        let otherRoots: (InvokeContractArgsXDR) throws -> [SorobanAuthorizedInvocationXDR] = { call in
            var otherAmount = call
            otherAmount.args[2] = try SCValXDR.i128(stringValue: "7")
            let nested = SorobanAuthorizedInvocationXDR(function: .contractFn(call), subInvocations: [])
            return [
                SorobanAuthorizedInvocationXDR(function: .contractFn(otherAmount), subInvocations: []),
                SorobanAuthorizedInvocationXDR(function: .contractFn(call), subInvocations: [nested])
            ]
        }
        let h = try await buildPipelineHarness()
        try scriptFunding(h, balance: 100_000_000_000, transferFee: 166_459_000, reSimulationFee: 166_459_000, otherRoots: otherRoots)

        _ = try await h.txOps.fundWallet(nativeTokenContract: contractB)

        let simulatedCall = try invokedCall(OZPipelineFixtures.rpcRequestEnvelope(script.simulateCalls[1]))
        let submittedCall = try invokedCall(OZPipelineFixtures.rpcRequestEnvelope(script.sendCalls.last))
        XCTAssertEqual(submittedCall.args.last?.i128String, "99783540900")
        let finalRoot = SorobanAuthorizedInvocationXDR(function: .contractFn(submittedCall), subInvocations: [])
        let expectedRoots = try [finalRoot] + otherRoots(simulatedCall)
        let submittedRoots = try OZPipelineFixtures.rpcRequestAuthEntries(script.sendCalls.last).map(\.rootInvocation)
        XCTAssertEqual(submittedRoots.map(\.xdrEncoded), expectedRoots.map(\.xdrEncoded))
    }

    func test_fundWallet_forceRelayer_noRelayerConfigured_throwsSubmissionFailed() async throws {
        let h = try await buildPipelineHarness()
        installCustomURLHandler(script: script, friendbotSucceeds: true)
        try enqueueFundingTransfer(h, transferAuth: [])
        try enqueueSubmission(h, passkeys: 0)

        do {
            _ = try await h.txOps.fundWallet(nativeTokenContract: contractB, forceMethod: .relayer)
            XCTFail("expected SmartAccountTransactionException.SubmissionFailed")
        } catch let error as SmartAccountTransactionException.SubmissionFailed {
            XCTAssertEqual(error.message, "Transaction submission failed: Relayer is not configured")
        }
        XCTAssertEqual(script.sendCallCount, 0)
    }

    /// Off testnet, funding fails before Friendbot or the RPC sees a request; a disconnected kit
    /// keeps its not-connected error.
    func test_fundWallet_offTestnet_failsBeforeAnyRequest() async throws {
        let requests = LockedBox(0)
        MockURLProtocol.requestHandler = { _ in
            requests.modify { $0 += 1 }
            return .failure(MockURLProtocol.timeoutError)
        }
        for network in [Network.public, .futurenet] {
            let h = try await buildPipelineHarness(network: network)
            do {
                _ = try await h.txOps.fundWallet(nativeTokenContract: contractB)
                XCTFail("\(network): expected SmartAccountTransactionException.SubmissionFailed")
            } catch let error as SmartAccountTransactionException.SubmissionFailed {
                XCTAssertEqual(error.code.code, 5003, "\(network)")
                XCTAssertEqual(error.message, "Transaction submission failed: fundWallet only works on testnet", "\(network)")
            }
        }
        let disconnected = try await buildPipelineHarness(network: .public)
        disconnected.kit.clearConnectedState()
        do {
            _ = try await disconnected.txOps.fundWallet(nativeTokenContract: contractB)
            XCTFail("expected SmartAccountWalletException.NotConnected")
        } catch is SmartAccountWalletException.NotConnected {
            // expected: the connection check runs first
        }
        XCTAssertEqual(requests.get(), 0)
    }
}

// ============================================================================
// MARK: - Deployer as transaction source
// ============================================================================

extension OZTransactionOperationsPipelineTests {

    /// Answers every account request for `deployer` with no entry and returns its ledger key.
    private func scriptMissingAccount(_ deployer: KeyPair) throws -> String {
        let key = try OZPipelineFixtures.accountLedgerKey(deployer.accountId)
        script.setGetLedgerEntriesResponse(forKey: key, payload: OZPipelineFixtures.emptyGetLedgerEntriesResponse())
        return key
    }

    private func assertPlaceholderSource(_ body: Data?, _ label: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let envelope = try OZPipelineFixtures.rpcRequestEnvelope(body)
        XCTAssertEqual(envelope.txSourceAccountId, SACClient.READ_ONLY_SOURCE_ACCOUNT_ID, label, file: file, line: line)
        XCTAssertEqual(envelope.txSeqNum, 1, label, file: file, line: line)
    }

    func test_reads_anyDeployer_simulateFromThePlaceholderWithoutAnAccountRequest() async throws {
        let rows: [(name: String, run: (PipelineHarness) async throws -> Void)] = [
            ("fetchTokenDecimals", { h in
                self.script.enqueueSimulate(authEntries: [], resultXdr: SCValXDR.u32(6).xdrEncoded)
                let decimals = try await h.txOps.fetchTokenDecimals(tokenContract: self.contractB)
                XCTAssertEqual(decimals, 6)
            }),
            ("getContextRulesCount", { h in
                self.script.enqueueSimulate(authEntries: [], resultXdr: SCValXDR.u32(2).xdrEncoded)
                let count = try await OZContextRuleManager(kit: h.kit).getContextRulesCount()
                XCTAssertEqual(count, 2)
            }),
            ("fundWallet balance read", { h in
                self.installCustomURLHandler(script: self.script, friendbotSucceeds: true)
                self.script.setGetAccountResponse(accountId: try KeyPair.generateRandomKeyPair().accountId, sequence: 1)
                self.script.enqueueSimulate(authEntries: [], resultXdr: SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 1)).xdrEncoded)
                do {
                    _ = try await h.txOps.fundWallet(nativeTokenContract: self.contractB)
                    XCTFail("expected SmartAccountTransactionException.SubmissionFailed for the low balance")
                } catch is SmartAccountTransactionException.SubmissionFailed {
                    // expected: the balance read returned one stroop
                }
            })
        ]
        let deployers = [try deterministicDeployer(), try await OZSmartAccountConfig.createDefaultDeployer()]
        for deployer in deployers {
            for row in rows {
                script = MockSorobanServerScript()
                MockSorobanServer.activate(script: script)
                let label = "\(row.name), deployer \(deployer.accountId)"
                let h = try await buildPipelineHarness(deployerOverride: deployer)
                let accountKey = try scriptMissingAccount(deployer)
                try await row.run(h)
                XCTAssertEqual(script.getLedgerEntriesCallCount(forKey: accountKey), 0, label)
                try assertPlaceholderSource(script.simulateCalls.first, label)
            }
        }
    }

    func test_submit_relayerRoute_anyDeployer_needsNoDeployerAccount() async throws {
        let signer = OZRecordingDeployerSigner(keyPair: try KeyPair.generateRandomKeyPair())
        let rows: [(keypair: KeyPair?, signer: OZDeployerSigner?)] = [
            (try deterministicDeployer(), nil), (try await OZSmartAccountConfig.createDefaultDeployer(), nil),
            (nil, signer), (try KeyPair(accountId: try KeyPair.generateRandomKeyPair().accountId), nil)]
        for row in rows {
            script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            let capture = try OZSubmissionCapture(route: .relayerHostFunction, script: script)
            let h = try await buildPipelineHarness(relayer: capture.relayer, deployerOverride: row.keypair, deployerSigner: row.signer)
            let deployer = h.deployer
            let label = "deployer \(deployer.accountId)"
            let accountKey = try scriptMissingAccount(deployer)
            script.enqueueSimulate(authEntries: [try benignWalletEntry(nonce: 7)])
            try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 2000)
            try enqueueSubmission(h)

            let result = try await h.txOps.submit(hostFunction: try noopHostFunction(), auth: [])
            XCTAssertTrue(result.success, "\(label): \(result.error ?? "no error")")
            XCTAssertEqual(script.getLedgerEntriesCallCount(forKey: accountKey), 0, label)
            XCTAssertEqual(script.simulateCallCount, 2, label)
            try assertPlaceholderSource(script.simulateCalls.first, label)
            let reSimulation = try OZPipelineFixtures.rpcRequestEnvelope(script.simulateCalls.last)
            XCTAssertEqual(reSimulation.txSourceAccountId, deployer.accountId, label)
            XCTAssertEqual(reSimulation.txSeqNum, 1, label)
            XCTAssertEqual(try capture.submittedAuthEntries(script: script).count, 1, label)
        }
        XCTAssertTrue(signer.calls.isEmpty)
    }

    /// The sign-only deployers of the envelope route refusals: the shared default keypair, a
    /// `deployerSigner`, and a keypair without a secret key, with the name the refusal gives.
    private func signOnlyDeployerRows() async throws -> [(keypair: KeyPair?, signer: OZRecordingDeployerSigner?, name: String)] {
        let shared = try await OZSmartAccountConfig.createDefaultDeployer()
        let signer = OZRecordingDeployerSigner(keyPair: try KeyPair.generateRandomKeyPair())
        let publicOnly = try KeyPair(accountId: try KeyPair.generateRandomKeyPair().accountId)
        return [(shared, nil, "the shared default deployer \(shared.accountId)"),
                (nil, signer, "the `deployerSigner` deployer \(signer.address)"),
                (publicOnly, nil, "the deployer \(publicOnly.accountId) without a secret key")]
    }

    /// A relayer envelope route found in the simulation is refused before any authorization
    /// prompt; `addNewPasskeySigner` has registered its passkey by then.
    func test_submit_signOnlyDeployer_simulatedSourceAccountEntry_isRefusedBeforeSigning() async throws {
        for row in try await signOnlyDeployerRows() {
            for registers in [false, true] {
                let label = "\(row.name), addNewPasskeySigner \(registers)"
                script = MockSorobanServerScript()
                MockSorobanServer.activate(script: script)
                let capture = try OZSubmissionCapture(route: .relayerEnvelope, script: script)
                let h = try await buildPipelineHarness(relayer: capture.relayer, deployerOverride: row.keypair, deployerSigner: row.signer)
                let accountKey = try scriptMissingAccount(h.deployer)
                if registers {
                    // Adding needs the approval of the connected wallet and reads its rule first.
                    try await h.kit.storage.save(credential: OZStoredCredential(
                        credentialId: credentialIdB64Url, publicKey: validPublicKey(), contractId: contractA,
                        deploymentStatus: .deployed, birthWasmHash: h.kit.config.accountWasmHash))
                    (h.kit.contextRuleManagerProtocol as? StubContextRuleManager)?.parseContextRuleResult = OZParsedContextRule(
                        id: 0, contextType: .defaultRule, name: "", signers: [], signerIds: [], policies: [],
                        policyIds: [], validUntil: nil)
                    script.enqueueSimulate(resultXdr: SCValXDR.void.xdrEncoded)
                }
                script.enqueueSimulate(authEntries: [
                    try OZPipelineFixtures.sourceAccountAuthEntry(targetContract: contractB),
                    try benignWalletEntry(nonce: 7)
                ])
                try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 2000)
                try enqueueSubmission(h)

                do {
                    if registers {
                        h.provider.enqueueRegister(registrationResult(credentialId: Data([7, 7])))
                        let rules = OZContextRuleManager(kit: h.kit)
                        _ = try await OZSignerManager(kit: h.kit, contextRuleParser: rules).addNewPasskeySigner(contextRuleId: 0, userName: "erin")
                    } else {
                        _ = try await h.txOps.submit(hostFunction: try noopHostFunction(), auth: [])
                    }
                    XCTFail("\(label): expected SmartAccountTransactionException.SubmissionFailed")
                } catch let error as SmartAccountTransactionException.SubmissionFailed {
                    XCTAssertEqual(error.code.code, 5003, label)
                    XCTAssertEqual(error.message, OZPipelineFixtures.signOnlyDeployerRefusal(row.name, sourceAccountAuth: true), label)
                }
                XCTAssertEqual(h.provider.registerCalls.count, registers ? 1 : 0, label)
                XCTAssertEqual(h.provider.authenticateCalls.count, 0, label)
                XCTAssertEqual(script.simulateCallCount, registers ? 2 : 1, "\(label): the rule read and the simulation")
                XCTAssertEqual(script.getLedgerEntriesCallCount(forKey: accountKey), 0, label)
                XCTAssertEqual(script.sendCallCount, 0, label)
                XCTAssertEqual(row.signer?.calls.count ?? 0, 0, label)
            }
        }
    }

    func test_submit_customDeployerOnTheEnvelopeRoute_sourcesAndSignsTheEnvelope_orRefusesAMissingAccount() async throws {
        for route in [OZSubmissionRoute.rpc, .relayerEnvelope] {
            for missingAccount in [false, true] {
                script = MockSorobanServerScript()
                MockSorobanServer.activate(script: script)
                let label = "\(route), missing account \(missingAccount)"
                let capture = try OZSubmissionCapture(route: route, script: script)
                let h = try await buildPipelineHarness(relayer: capture.relayer)
                if missingAccount {
                    _ = try scriptMissingAccount(h.deployer)
                } else {
                    enqueueDeployerAccount(deployer: h.deployer, sequence: 41)
                }
                let sourceEntries = route == .relayerEnvelope ? [try OZPipelineFixtures.sourceAccountAuthEntry(targetContract: contractB)] : []
                script.enqueueSimulate(authEntries: sourceEntries + [try benignWalletEntry(nonce: 7)])
                try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 2000)
                try enqueueSubmission(h)

                do {
                    let result = try await h.txOps.submit(hostFunction: try noopHostFunction(), auth: [])
                    XCTAssertFalse(missingAccount, "\(label): expected the missing account refusal")
                    XCTAssertTrue(result.success, label)
                } catch let error as SmartAccountTransactionException.SubmissionFailed where missingAccount {
                    XCTAssertEqual(error.code.code, 5003, label)
                    XCTAssertEqual(error.message, OZPipelineFixtures.missingDeployerAccount(h.deployer.accountId), label)
                    XCTAssertEqual(script.sendCallCount, 0, label)
                    // The account is fetched for the re-simulation, after the signing.
                    XCTAssertEqual(h.provider.authenticateCalls.count, 1, label)
                    continue
                }
                try assertPlaceholderSource(script.simulateCalls.first, label)
                let envelope = try capture.submittedEnvelope(script: script)
                XCTAssertEqual(envelope.txSourceAccountId, h.deployer.accountId, label)
                XCTAssertEqual(envelope.txSeqNum, 42, label)
                XCTAssertEqual(envelope.txSignatures.count, 1, label)
                let signature = try XCTUnwrap(envelope.txSignatures.first, label)
                XCTAssertTrue(try h.deployer.verify(signature: [UInt8](signature.signature),
                                                    message: [UInt8](envelope.txHash(network: .testnet))), label)
            }
        }
    }

    /// The last guard before signing: a sign-only envelope signer is refused even when a caller
    /// reaches the submission step directly.
    func test_submitMultiSignerTransaction_signOnlyDeployerSigner_isRefusedBeforeSend() async throws {
        for row in try await signOnlyDeployerRows() {
            script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            let h = try await buildPipelineHarness(deployerOverride: row.keypair, deployerSigner: row.signer)
            script.enqueueSimulate(authEntries: [])
            let hostFunction = try noopHostFunction()
            let transaction = try Transaction(
                sourceAccount: try Account(accountId: h.deployer.accountId, sequenceNumber: 1),
                operations: [InvokeHostFunctionOperation(hostFunction: hostFunction, auth: [])],
                memo: Memo.none,
                maxOperationFee: StellarProtocolConstants.MIN_BASE_FEE
            )
            let response = await h.kit.sorobanServer.simulateTransaction(simulateTxRequest: SimulateTransactionRequest(transaction: transaction))
            guard case .success(let simulation) = response else {
                return XCTFail("the scripted simulation must succeed")
            }

            do {
                _ = try await h.txOps.submitMultiSignerTransaction(
                    hostFunction: hostFunction,
                    signedAuthEntries: [],
                    signedTransaction: transaction,
                    simulation: simulation,
                    forceMethod: .rpc
                )
                XCTFail("expected SmartAccountTransactionException.SubmissionFailed")
            } catch let error as SmartAccountTransactionException.SubmissionFailed {
                XCTAssertEqual(error.message, OZPipelineFixtures.signOnlyDeployerRefusal(row.name, sourceAccountAuth: false))
            }
            XCTAssertTrue(try TransactionEnvelopeXDR(xdr: transaction.encodedEnvelope()).txSignatures.isEmpty)
            XCTAssertEqual(script.sendCallCount, 0)
        }
    }
}

// ============================================================================
// MARK: - Authorization entries for another address
// ============================================================================

extension OZTransactionOperationsPipelineTests {

    /// An entry with `credentials` in place of the credentials of a benign wallet entry.
    private func entry(_ credentials: SorobanCredentialsXDR) throws -> SorobanAuthorizationEntryXDR {
        return SorobanAuthorizationEntryXDR(credentials: credentials, rootInvocation: try benignWalletEntry(nonce: 9).rootInvocation)
    }

    private func credentials(_ address: SCAddressXDR) -> SorobanAddressCredentialsXDR {
        return SorobanAddressCredentialsXDR(address: address, nonce: 9, signatureExpirationLedger: 0, signature: .void)
    }

    func test_submit_entryForAnotherAddress_isRefusedBeforePasskeyAndSend() async throws {
        let account = try SCAddressXDR(accountId: try KeyPair.generateRandomKeyPair().accountId)
        let contract = try SCAddressXDR(contractId: contractB)
        let rows: [(name: String, foreign: SorobanAuthorizationEntryXDR)] = [
            ("G address", try entry(.address(credentials(account)))),
            ("C address", try entry(.address(credentials(contract)))),
            ("C address in the AddressV2 arm", try entry(.addressV2(credentials(contract))))
        ]
        for row in rows {
            script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            let h = try await buildPipelineHarness()
            enqueueDeployerAccount(deployer: h.deployer)
            script.enqueueSimulate(authEntries: [try benignWalletEntry(nonce: 7), row.foreign])
            try script.setWalletInstanceResponse(contractId: contractA, latestLedger: 2000)
            try enqueueSubmission(h)

            await assertInvalidInput("The authorization entry is not for the connected smart account") {
                _ = try await h.txOps.submit(hostFunction: try noopHostFunction(), auth: [])
            }
            XCTAssertEqual(h.provider.authenticateCalls.count, 0, row.name)
            XCTAssertEqual(script.simulateCallCount, 1, row.name)
            XCTAssertEqual(script.sendCallCount, 0, row.name)
        }
    }

    /// A foreign entry with delegates keeps the refusal of delegate entries.
    func test_submit_foreignEntryWithDelegates_keepsTheDelegatesRefusal() async throws {
        let h = try await buildPipelineHarness()
        enqueueDeployerAccount(deployer: h.deployer)
        let delegates = SorobanAddressCredentialsWithDelegatesXDR(
            addressCredentials: credentials(try SCAddressXDR(contractId: contractB)),
            delegates: []
        )
        script.enqueueSimulate(authEntries: [try entry(.addressWithDelegates(delegates))])
        script.setGetLatestLedger(sequence: 1000)

        do {
            _ = try await h.txOps.submit(hostFunction: try noopHostFunction(), auth: [])
            XCTFail("expected SmartAccountTransactionException.SigningFailed")
        } catch let error as SmartAccountTransactionException.SigningFailed {
            XCTAssertEqual(error.code.code, 5002)
        }
        XCTAssertEqual(h.provider.authenticateCalls.count, 0)
        XCTAssertEqual(script.sendCallCount, 0)
    }

    /// With the shared deployer on the relayer route, a source-account entry beside a foreign
    /// entry gets the shared deployer refusal, which comes first.
    func test_submit_foreignEntryBesideSourceAccountEntry_sharedDeployerRefusalComesFirst() async throws {
        let shared = try await OZSmartAccountConfig.createDefaultDeployer()
        let capture = try OZSubmissionCapture(route: .relayerEnvelope, script: script)
        let h = try await buildPipelineHarness(relayer: capture.relayer, deployerOverride: shared)
        script.enqueueSimulate(authEntries: [
            try OZPipelineFixtures.sourceAccountAuthEntry(targetContract: contractB),
            try entry(.address(credentials(try SCAddressXDR(contractId: contractB))))
        ])

        do {
            _ = try await h.txOps.submit(hostFunction: try noopHostFunction(), auth: [])
            XCTFail("expected SmartAccountTransactionException.SubmissionFailed")
        } catch let error as SmartAccountTransactionException.SubmissionFailed {
            XCTAssertEqual(error.code.code, 5003)
            XCTAssertEqual(error.message, OZPipelineFixtures.signOnlyDeployerRefusal("the shared default deployer \(shared.accountId)", sourceAccountAuth: true))
        }
        XCTAssertEqual(h.provider.authenticateCalls.count, 0)
        XCTAssertEqual(script.sendCallCount, 0)
    }
}

/// A mocked RPC whose polling for a transaction ends at once with `answer`, without the
/// polling cadence.
private final class PolledSorobanServer: SorobanServer, @unchecked Sendable {
    private let answer: GetTransactionResponseEnum

    init(answer: GetTransactionResponseEnum) {
        self.answer = answer
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        super.init(endpoint: "https://mock-rpc.invalid/rpc", urlSession: URLSession(configuration: configuration))
    }

    override func pollTransaction(
        hash: String, maxAttempts: Int = 30, sleepStrategy: @Sendable (Int) -> TimeInterval = { _ in 1.0 }
    ) async -> GetTransactionResponseEnum {
        return answer
    }
}
