//
//  OZBirthVerificationTests.swift
//  stellarsdkUnitTests
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import XCTest
@testable import stellarsdk

/// Birth verification of a wallet against the birth profile, with the RPC, the indexer and
/// Horizon answered by `MockURLProtocol`.
final class OZBirthVerificationTests: XCTestCase {

    private let verifier = "CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC"
    private let wasm = "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a"
    private let otherWasm = String(repeating: "ab", count: 32)
    private let credentialId = Data("birth-passkey".utf8)
    private let deployer = KeyPair(seed: try! Seed(bytes: [UInt8](repeating: 0x31, count: 32)))
    private var script: MockSorobanServerScript!
    private let indexerAnswer = LockedBox<String?>(nil)
    private let indexerRequests = LockedBox(0)
    private let horizonAnswers = LockedBox<[(status: Int, body: String)]>([])

    override func setUp() {
        super.setUp()
        script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        let script = script!
        let indexerAnswer = indexerAnswer, indexerRequests = indexerRequests, horizonAnswers = horizonAnswers
        MockURLProtocol.requestHandler = { request in
            func answer(_ status: Int, _ body: String) -> MockURLProtocol.HandlerResult {
                let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                               headerFields: ["Content-Type": "application/json"])!
                return .success((response, Data(body.utf8)))
            }
            switch request.url?.host {
            case "indexer.test":
                indexerRequests.modify { $0 += 1 }
                return answer(200, indexerAnswer.get() ?? "{}")
            case "horizon.test":
                var next: (status: Int, body: String) = (404, "{}")
                horizonAnswers.modify { if !$0.isEmpty { next = $0.removeFirst() } }
                return answer(next.status, next.body)
            default:
                return MockSorobanServer.handle(request: request, script: script)
            }
        }
    }

    override func tearDown() {
        MockSorobanServer.deactivate()
        MockURLProtocol.reset()
        super.tearDown()
    }

    // MARK: - Fixtures

    private var target: String {
        return try! SmartAccountUtils.deriveContractAddress(
            credentialId: credentialId, deployerPublicKey: deployer.accountId,
            networkPassphrase: Network.testnet.passphrase)
    }

    private func makeVerification(
        indexer: Bool = true,
        horizon: Bool = true,
        acceptedDeployers: [String] = [],
        acceptedBirthWasmHashes: [String]? = nil,
        acceptedPolicySets: [[String: SCValXDR]] = []
    ) throws -> OZBirthVerification {
        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: wasm,
            webauthnVerifierAddress: verifier,
            deployerKeypair: deployer,
            acceptedDeployers: acceptedDeployers,
            acceptedBirthWasmHashes: acceptedBirthWasmHashes,
            acceptedPolicySets: acceptedPolicySets
        )
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer(),
            indexerClient: indexer
                ? try OZIndexerClient(indexerUrl: "https://indexer.test", urlSession: URLSession(configuration: configuration))
                : nil
        )
        kit.horizonTransactions = horizon ? TransactionsService(baseURL: "https://horizon.test") : nil
        return OZBirthVerification(kit: kit)
    }

    /// A transaction by `creator` whose operations each run `hostFunction`.
    private func transaction(_ hostFunctions: [HostFunctionXDR], creator: KeyPair? = nil) throws -> Transaction {
        let source = creator ?? deployer
        let transaction = try Transaction(
            sourceAccount: Account(keyPair: source, sequenceNumber: 1),
            operations: hostFunctions.map {
                InvokeHostFunctionOperation(hostFunction: $0, auth: [], sourceAccountId: source.accountId)
            },
            memo: Memo.none)
        try transaction.sign(keyPair: source, network: .testnet)
        return transaction
    }

    /// A CreateContractV2 creation of the wallet a passkey and a deployer derive, by default
    /// the profile's creation of ``target``.
    private func creation(
        creator: KeyPair? = nil,
        salt: Data? = nil,
        wasmHex: String? = nil,
        constructorArgs: [SCValXDR]? = nil
    ) throws -> HostFunctionXDR {
        return .createContractV2(CreateContractV2ArgsXDR(
            contractIDPreimage: try defaultCreationPreimage(
                deployer: creator ?? deployer, salt: salt ?? SmartAccountUtils.getContractSalt(credentialId: credentialId)),
            executable: .wasm(HashXDR(try XCTUnwrap((wasmHex ?? wasm).data(using: .hexadecimal)))),
            constructorArgs: try constructorArgs ?? defaultCreationConstructorArgs(
                publicKey: generatorPointPublicKey(), credentialId: credentialId, verifier: verifier)))
    }

    private func rpcHolds(_ transaction: Transaction, successful: Bool = true, ledger: Int = 900) throws {
        script.enqueueGetTransaction(
            status: successful ? GetTransactionResponse.STATUS_SUCCESS : GetTransactionResponse.STATUS_FAILED,
            ledger: ledger, envelopeXdr: try transaction.encodedEnvelope())
    }

    private func rpcHoldsEnvelope(_ envelopeXdr: String, ledger: Int = 900) {
        script.enqueueGetTransaction(status: GetTransactionResponse.STATUS_SUCCESS, ledger: ledger, envelopeXdr: envelopeXdr)
    }

    private func rpcMisses() {
        script.enqueueGetTransaction(status: GetTransactionResponse.STATUS_NOT_FOUND)
    }

    private let reducerErrors = #""incompleteReasons": ["reducer_errors"],"#

    /// An indexer answer with `candidates`, by default complete and current.
    private func indexerAnswers(_ candidates: [String], complete: Bool = true, indexedThrough: Int = 1000,
                                extra: String = "") {
        indexerAnswer.set("""
        {"credentialId": "\(credentialId.base16EncodedString())", "schema": 2, "complete": \(complete),
         "indexed_through_ledger": \(indexedThrough), "count": \(candidates.count), \(extra)
         "contracts": [\(candidates.joined(separator: ","))]}
        """)
    }

    /// The indexer candidate of `contractId` that claims the creation `hash`.
    private func candidate(
        _ contractId: String? = nil, hash: String, ledger: Int = 900, wasmHex: String? = nil,
        incomplete: String = #", "incomplete": false"#
    ) -> String {
        return """
        {"contract_id": "\(contractId ?? target)", "context_rule_count": 1, "external_signer_count": 1,
         "delegated_signer_count": 0, "native_signer_count": 0, "first_seen_ledger": \(ledger),
         "last_seen_ledger": \(ledger), "context_rule_ids": [0], "creation_transaction_hash": "\(hash)",
         "creation_ledger": \(ledger), "birth_wasm_hash": "\(wasmHex ?? wasm)", "current_wasm_hash": "\(wasm)",
         "derived_address": true, "collision": false\(incomplete)}
        """
    }

    private func horizonAnswers(_ status: Int, _ body: String = "{}") {
        horizonAnswers.modify { $0.append((status, body)) }
    }

    /// A Horizon transaction record of `envelopeXdr`.
    private func horizonRecord(_ envelopeXdr: String, hash: String, successful: Bool = true, ledger: Int = 900) -> String {
        return """
        {"_links": {"self": {"href": "https://horizon.test/transactions/\(hash)"},
          "account": {"href": "https://horizon.test/accounts/\(deployer.accountId)"},
          "ledger": {"href": "https://horizon.test/ledgers/\(ledger)"},
          "operations": {"href": "https://horizon.test/transactions/\(hash)/operations", "templated": true},
          "effects": {"href": "https://horizon.test/transactions/\(hash)/effects", "templated": true},
          "precedes": {"href": "https://horizon.test/transactions?cursor=1"},
          "succeeds": {"href": "https://horizon.test/transactions?cursor=1"}},
         "id": "\(hash)", "paging_token": "1", "successful": \(successful), "hash": "\(hash)", "ledger": \(ledger),
         "created_at": "2026-01-01T00:00:00Z", "source_account": "\(deployer.accountId)",
         "source_account_sequence": "1", "fee_account": "\(deployer.accountId)", "fee_charged": "100",
         "max_fee": "1000", "operation_count": 1, "envelope_xdr": "\(envelopeXdr)",
         "result_xdr": "AAAAAAAAAGQAAAAAAAAAAQAAAAAAAAAGAAAAAAAAAAA=",
         "memo_type": "none", "signatures": [], "fee_meta_xdr": "AAAAAA=="}
        """
    }

    private func verify(
        _ verification: OZBirthVerification, localHash: String? = nil, recordKey: Data? = nil, latestLedger: Int = 1000
    ) async throws -> OZVerifiedBirth {
        return try await verification.verify(
            contractId: target, credentialId: credentialId, recordKey: recordKey,
            localHash: localHash, latestLedger: latestLedger)
    }

    @discardableResult
    private func assertProvenance(
        _ reason: SmartAccountWalletProvenanceReason,
        _ verification: OZBirthVerification,
        _ name: String = "",
        localHash: String? = nil,
        latestLedger: Int = 1000,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async -> String {
        do {
            _ = try await verify(verification, localHash: localHash, latestLedger: latestLedger)
            XCTFail("\(name): expected ProvenanceUnverified \(reason)", file: file, line: line)
        } catch let error as SmartAccountWalletException.ProvenanceUnverified {
            XCTAssertEqual(error.reason, reason, "\(name): \(error.message)", file: file, line: line)
            XCTAssertEqual(error.contractId, target, file: file, line: line)
            return error.message
        } catch {
            XCTFail("\(name): expected ProvenanceUnverified \(reason), got \(error)", file: file, line: line)
        }
        return ""
    }

    private var profileBirth: OZVerifiedBirth {
        return OZVerifiedBirth(wasmHash: wasm, signer: OZBirthProfile.BirthSigner(
            publicKey: generatorPointPublicKey(), credentialId: credentialId))
    }

    // MARK: - Creation hash: local record first, then the indexer

    func test_localHashOfSuccessfulCreation_decidesWithoutTheIndexer() async throws {
        let created = try transaction([try creation()])
        try rpcHolds(created)

        let birth = try await verify(try makeVerification(), localHash: try created.getTransactionHash(network: .testnet))

        XCTAssertEqual(birth, profileBirth)
        XCTAssertEqual(indexerRequests.get(), 0)
    }

    func test_localHashOfContradictingCreation_endsWithoutTheIndexer() async throws {
        let created = try transaction([try creation(), try creation()])
        try rpcHolds(created)

        await assertProvenance(.claimMismatch, try makeVerification(),
                               localHash: try created.getTransactionHash(network: .testnet))
        XCTAssertEqual(indexerRequests.get(), 0)
    }

    func test_localHashOfFailedTransactionOrOtherTransaction_asksTheIndexer() async throws {
        let created = try transaction([try creation()])
        let createdHash = try created.getTransactionHash(network: .testnet)
        let unrelated = try Transaction(
            sourceAccount: Account(keyPair: deployer, sequenceNumber: 1),
            operations: [try PaymentOperation(sourceAccountId: nil, destinationAccountId: deployer.accountId,
                                              asset: Asset(type: AssetType.ASSET_TYPE_NATIVE)!, amount: 1)],
            memo: Memo.none)
        for local in ["failed", "unrelated", "missing"] {
            switch local {
            case "failed": try rpcHolds(created, successful: false)
            case "unrelated": try rpcHolds(unrelated)
            default: rpcMisses(); horizonAnswers(404)
            }
            try rpcHolds(created)
            indexerAnswers([candidate(hash: createdHash)])

            let birth = try await verify(try makeVerification(), localHash: String(repeating: "1", count: 64))

            XCTAssertEqual(birth, profileBirth, local)
        }
        XCTAssertEqual(indexerRequests.get(), 3)
    }

    func test_noLocalHashAndNoIndexer_creationHashUnknown() async throws {
        await assertProvenance(.creationHashUnknown, try makeVerification(indexer: false))
        XCTAssertTrue(script.getTransactionCalls.isEmpty)
    }

    func test_localHashInNoHistoryAndNoIndexer_creationHistoryUnavailableNamesHorizon() async throws {
        let localHash = String(repeating: "5", count: 64)
        rpcMisses()
        horizonAnswers(404)

        let message = await assertProvenance(.creationHistoryUnavailable, try makeVerification(indexer: false),
                                             localHash: localHash)

        for part in [localHash, "full-history Horizon", "horizonUrl"] {
            XCTAssertTrue(message.contains(part), "\(part): \(message)")
        }
    }

    func test_localHashOfFailedTransactionOrOtherCreationAndNoIndexer_creationHashUnknown() async throws {
        let created = try transaction([try creation()])
        let otherWallet = try transaction([try creation(salt: Data(repeating: 0x09, count: 32))])
        for (name, local, successful) in [("failed", created, false), ("other creation", otherWallet, true)] {
            try rpcHolds(local, successful: successful)

            let message = await assertProvenance(.creationHashUnknown, try makeVerification(indexer: false), name,
                                                 localHash: try local.getTransactionHash(network: .testnet))

            XCTAssertTrue(message.contains("no usable"), "\(name): \(message)")
        }
    }

    func test_claimedTransactionInNoHistory_creationHistoryUnavailableNamesHorizon() async throws {
        let hash = String(repeating: "2", count: 64)
        indexerAnswers([candidate(hash: hash)])
        for status in [404, 410] {
            rpcMisses()
            horizonAnswers(status)
            await assertProvenance(.creationHistoryUnavailable, try makeVerification())
        }
        rpcMisses()
        await assertProvenance(.creationHistoryUnavailable, try makeVerification(horizon: false))
    }

    // MARK: - History reads

    func test_creationOnlyOnHorizon_verifies() async throws {
        let created = try transaction([try creation()])
        let hash = try created.getTransactionHash(network: .testnet)
        indexerAnswers([candidate(hash: hash)])
        rpcMisses()
        horizonAnswers(200, horizonRecord(try created.encodedEnvelope(), hash: hash))

        let birth = try await verify(try makeVerification())

        XCTAssertEqual(birth, profileBirth)
    }

    func test_failedRpcRequest_isThrown() async throws {
        indexerAnswers([candidate(hash: String(repeating: "6", count: 64))])
        // The script holds no getTransaction answer, so the RPC answers with an error.
        do {
            _ = try await verify(try makeVerification())
            XCTFail("expected SubmissionFailed")
        } catch let error as SmartAccountTransactionException.SubmissionFailed {
            XCTAssertTrue(error.message.contains("from the RPC failed"), error.message)
        }
    }

    func test_horizonServerError_isThrown() async throws {
        indexerAnswers([candidate(hash: String(repeating: "3", count: 64))])
        rpcMisses()
        horizonAnswers(500)
        do {
            _ = try await verify(try makeVerification())
            XCTFail("expected SubmissionFailed")
        } catch is SmartAccountTransactionException.SubmissionFailed {}
    }

    func test_undecodableHistory_historyUndecodable() async throws {
        let hash = String(repeating: "4", count: 64)
        indexerAnswers([candidate(hash: hash)])
        rpcMisses()
        horizonAnswers(200, #"{"id": "not a transaction"}"#)
        await assertProvenance(.historyUndecodable, try makeVerification())

        script.enqueueGetTransaction(status: GetTransactionResponse.STATUS_SUCCESS, ledger: 900)
        await assertProvenance(.historyUndecodable, try makeVerification())
    }

    // MARK: - The claim against the transaction

    func test_feeBumpFoundByInnerOrOuterHash_verifies() async throws {
        let created = try transaction([try creation()])
        let bumped = try wrapInFeeBump(envelopeXdr: try created.encodedEnvelope(), feeSource: KeyPair.generateRandomKeyPair())
        for hash in [try created.getTransactionHash(network: .testnet), bumped.hash] {
            indexerAnswers([candidate(hash: hash)])
            rpcHoldsEnvelope(bumped.envelopeXdr)

            let birth = try await verify(try makeVerification())

            XCTAssertEqual(birth, profileBirth)
        }
    }

    func test_claimedHashOfAnotherEnvelope_claimMismatch() async throws {
        indexerAnswers([candidate(hash: String(repeating: "5", count: 64))])
        try rpcHolds(try transaction([try creation()]))
        await assertProvenance(.claimMismatch, try makeVerification())
    }

    func test_failedTransactionOrOtherLedger_claimMismatch() async throws {
        let created = try transaction([try creation()])
        let hash = try created.getTransactionHash(network: .testnet)
        indexerAnswers([candidate(hash: hash)])
        try rpcHolds(created, successful: false)
        await assertProvenance(.claimMismatch, try makeVerification())

        try rpcHolds(created, ledger: 901)
        await assertProvenance(.claimMismatch, try makeVerification())

        // Reducer errors leave a complete target to the check against its claimed transaction.
        indexerAnswers([candidate(hash: hash)], complete: false, extra: reducerErrors)
        try rpcHolds(created, ledger: 901)
        let callsBefore = script.getTransactionCalls.count
        await assertProvenance(.claimMismatch, try makeVerification())
        XCTAssertEqual(Array(script.getTransactionCalls.dropFirst(callsBefore)), [hash])
    }

    func test_localHashOfTransaction_needsALedgerOfAtLeastOne() async throws {
        let created = try transaction([try creation()])
        let hash = try created.getTransactionHash(network: .testnet)
        try rpcHolds(created, ledger: 1)
        let birth = try await verify(try makeVerification(indexer: false), localHash: hash)
        XCTAssertEqual(birth, profileBirth)

        try rpcHolds(created, ledger: 0)
        await assertProvenance(.claimMismatch, try makeVerification(indexer: false), localHash: hash)
    }

    func test_claimedWasmOtherThanTheCreation_claimMismatch() async throws {
        let created = try transaction([try creation()])
        indexerAnswers([candidate(hash: try created.getTransactionHash(network: .testnet), wasmHex: otherWasm)])
        try rpcHolds(created)
        await assertProvenance(.claimMismatch, try makeVerification())
    }

    func test_versionOneCreation_birthProfileMismatch() async throws {
        let v1 = HostFunctionXDR.createContract(CreateContractArgsXDR(
            contractIDPreimage: try defaultCreationPreimage(
                deployer: deployer, salt: SmartAccountUtils.getContractSalt(credentialId: credentialId)),
            executable: .wasm(HashXDR(try XCTUnwrap(wasm.data(using: .hexadecimal))))))
        let created = try transaction([v1])
        try rpcHolds(created)
        await assertProvenance(.birthProfileMismatch, try makeVerification(indexer: false),
                               localHash: try created.getTransactionHash(network: .testnet))
    }

    func test_noTopLevelCreation_notTopLevelCreation() async throws {
        let call = try transaction([.invokeContract(InvokeContractArgsXDR(
            contractAddress: try SCAddressXDR(contractId: verifier), functionName: "deploy", args: []))])
        indexerAnswers([candidate(hash: try call.getTransactionHash(network: .testnet))])
        try rpcHolds(call)
        await assertProvenance(.notTopLevelCreation, try makeVerification())
    }

    // MARK: - The birth profile

    func test_profileParts_eachRefusedAlone() async throws {
        let other = KeyPair(seed: try Seed(bytes: [UInt8](repeating: 0x32, count: 32)))
        let key = generatorPointPublicKey()
        let policy = try OZPolicyManager.policiesToScVal([verifier: .void])
        let signer = try OZExternalSigner(verifierAddress: verifier, keyData: key + credentialId).toScVal()
        let otherVerifierSigner = try OZExternalSigner(verifierAddress: OZCancellationFixture.contract,
                                                       keyData: key + credentialId).toScVal()
        let emptyPolicies = try OZPolicyManager.policiesToScVal([:])
        var offCurveKey = Data(repeating: 1, count: 65)
        offCurveKey[0] = 0x04
        let offCurveSigner = try OZExternalSigner(verifierAddress: verifier, keyData: offCurveKey + credentialId).toScVal()
        let assetCreation = HostFunctionXDR.createContractV2(CreateContractV2ArgsXDR(
            contractIDPreimage: try defaultCreationPreimage(
                deployer: deployer, salt: SmartAccountUtils.getContractSalt(credentialId: credentialId)),
            executable: .token, constructorArgs: []))
        let cases: [(HostFunctionXDR, SmartAccountWalletProvenanceReason)] = [
            (try creation(wasmHex: otherWasm), .birthBuildNotAccepted),
            (try creation(constructorArgs: [.vec([signer, signer]), emptyPolicies]), .birthProfileMismatch),
            (try creation(constructorArgs: [.vec([otherVerifierSigner]), emptyPolicies]), .birthProfileMismatch),
            (try creation(constructorArgs: [.vec([signer]), policy]), .birthProfileMismatch),
            (try creation(constructorArgs: [.vec([offCurveSigner]), emptyPolicies]), .birthProfileMismatch),
            (assetCreation, .birthProfileMismatch)
        ]
        for (hostFunction, reason) in cases {
            let created = try transaction([hostFunction])
            try rpcHolds(created)
            await assertProvenance(reason, try makeVerification(indexer: false),
                                   localHash: try created.getTransactionHash(network: .testnet))
        }
        // A creation by another deployer or with another salt makes another address, which
        // the wallet's own claim names; the profile refuses it.
        for (name, created) in [("deployer", try transaction([try creation(creator: other)], creator: other)),
                                ("salt", try transaction([try creation(salt: Data(repeating: 7, count: 32))]))] {
            let address = try XCTUnwrap(createdAddress(created))
            try rpcHolds(created)
            do {
                _ = try await makeVerification(indexer: false).verify(
                    contractId: address, credentialId: credentialId, recordKey: nil,
                    localHash: try created.getTransactionHash(network: .testnet), latestLedger: 1000)
                XCTFail("expected ProvenanceUnverified for \(name)")
            } catch let error as SmartAccountWalletException.ProvenanceUnverified {
                XCTAssertEqual(error.reason, .birthProfileMismatch, name)
            }
        }
    }

    func test_acceptedDeployerBuildAndPolicySet_verify() async throws {
        let other = KeyPair(seed: try Seed(bytes: [UInt8](repeating: 0x32, count: 32)))
        let policies: [String: SCValXDR] = [verifier: .void]
        let created = try transaction([try creation(
            creator: other, wasmHex: otherWasm,
            constructorArgs: defaultCreationConstructorArgs(
                publicKey: generatorPointPublicKey(), credentialId: credentialId, verifier: verifier, policies: policies))],
            creator: other)
        let address = try XCTUnwrap(createdAddress(created))
        try rpcHolds(created)

        let birth = try await makeVerification(
            indexer: false, acceptedDeployers: [other.accountId], acceptedBirthWasmHashes: [wasm, otherWasm],
            acceptedPolicySets: [policies]
        ).verify(contractId: address, credentialId: credentialId, recordKey: nil,
                 localHash: try created.getTransactionHash(network: .testnet), latestLedger: 1000)

        XCTAssertEqual(birth.wasmHash, otherWasm)
    }

    func test_creationForAnotherPasskeyOrKey_ownershipUnverified() async throws {
        let created = try transaction([try creation()])
        let hash = try created.getTransactionHash(network: .testnet)
        try rpcHolds(created)
        do {
            _ = try await verify(try makeVerification(indexer: false), localHash: hash, recordKey: Data(repeating: 4, count: 65))
            XCTFail("expected OwnershipUnverified")
        } catch let error as SmartAccountWalletException.OwnershipUnverified {
            XCTAssertEqual(error.contractId, target)
        }

        try rpcHolds(created)
        do {
            _ = try await makeVerification(indexer: false).verify(
                contractId: target, credentialId: Data("other-passkey".utf8), recordKey: nil,
                localHash: hash, latestLedger: 1000)
            XCTFail("expected OwnershipUnverified")
        } catch is SmartAccountWalletException.OwnershipUnverified {}
    }

    // MARK: - The indexer's candidate

    func test_indexerCandidateConditions() async throws {
        let created = try transaction([try creation()])
        let hash = try created.getTransactionHash(network: .testnet)
        let good = candidate(hash: hash)
        let otherIncomplete = candidate(OZCancellationFixture.contract, hash: hash,
                                        incomplete: #", "incomplete": true, "incompleteReasons": ["missing_birth"]"#)
        let reducer = reducerErrors
        let cases: [(String, () -> Void, SmartAccountWalletProvenanceReason)] = [
            ("reducer errors", { self.indexerAnswers([], complete: false, extra: reducer) }, .indexerReducerErrors),
            ("duplicate", { self.indexerAnswers([good, good]) }, .indexerTargetDuplicate),
            ("duplicate, reducer errors", { self.indexerAnswers([good, good], complete: false, extra: reducer) },
             .indexerTargetDuplicate),
            ("incomplete target, reducer errors", { self.indexerAnswers([self.candidate(hash: hash,
                incomplete: #", "incomplete": true, "incompleteReasons": ["missing_birth"]"#)], complete: false, extra: reducer) },
             .indexerTargetIncomplete),
            ("created after the index, reducer errors", { self.indexerAnswers([self.candidate(hash: hash, ledger: 1001)],
                complete: false, extra: reducer) }, .indexerTargetIncomplete),
            ("malformed creation hash, reducer errors", { self.indexerAnswers([self.candidate(hash: "not-a-hash")],
                complete: false, extra: reducer) }, .indexerTargetIncomplete),
            ("missing", { self.indexerAnswers([]) }, .indexerTargetMissing),
            ("incomplete target", { self.indexerAnswers([self.candidate(hash: hash,
                incomplete: #", "incomplete": true, "incompleteReasons": ["missing_birth"]"#)], complete: false) },
             .indexerTargetIncomplete),
            ("created after the index", { self.indexerAnswers([self.candidate(hash: hash, ledger: 1001)],
                                                              indexedThrough: 1000) }, .indexerTargetIncomplete),
            ("incomplete without reason", { self.indexerAnswers([good], complete: false) }, .indexerMalformed),
            ("malformed creation hash", { self.indexerAnswers([self.candidate(hash: "not-a-hash")]) }, .indexerTargetIncomplete),
            ("fullwidth creation hash", { self.indexerAnswers([self.candidate(hash: String(repeating: "\u{FF10}", count: 64))]) },
             .indexerTargetIncomplete),
            ("schema 1", { self.indexerAnswer.set(#"{"credentialId": "00", "contracts": [], "count": 0}"#) }, .indexerMalformed)
        ]
        for (name, answer, reason) in cases {
            answer()
            await assertProvenance(reason, try makeVerification(), name)
        }
        XCTAssertTrue(script.getTransactionCalls.isEmpty)

        // An incomplete candidate of another wallet, a lagging index and reducer errors do not block.
        for (name, answer) in [("other incomplete", { self.indexerAnswers([good, otherIncomplete], complete: false) }),
                               ("behind", { self.indexerAnswers([good], complete: false, indexedThrough: 950) }),
                               ("reducer errors", { self.indexerAnswers([good], complete: false, extra: reducer) }),
                               ("reducer errors and behind", { self.indexerAnswers(
                                   [good], complete: false,
                                   extra: #""incompleteReasons": ["index_behind", "reducer_errors"],"#) })] {
            answer()
            try rpcHolds(created)
            do {
                let birth = try await verify(try makeVerification())
                XCTAssertEqual(birth, profileBirth, name)
            } catch {
                XCTFail("\(name): \(error)")
            }
        }
    }

    func test_candidateCreatedInTheIndexedLedger_verifies() async throws {
        let created = try transaction([try creation()])
        indexerAnswers([candidate(hash: try created.getTransactionHash(network: .testnet), ledger: 1000)], indexedThrough: 1000)
        try rpcHolds(created, ledger: 1000)

        let birth = try await verify(try makeVerification())

        XCTAssertEqual(birth, profileBirth)
    }

    func test_targetMissingFromLaggingIndex_indexerBehind() async throws {
        for (indexedThrough, complete, extra) in [
            (950, true, ""), (950, false, reducerErrors),
            (1000, false, #""incompleteReasons": ["index_behind", "reducer_errors"],"#)
        ] {
            indexerAnswers([], complete: complete, indexedThrough: indexedThrough, extra: extra)
            do {
                _ = try await verify(try makeVerification(), latestLedger: 1000)
                XCTFail("expected IndexerBehind")
            } catch let error as SmartAccountWalletException.IndexerBehind {
                XCTAssertEqual(error.contractId, target)
                XCTAssertEqual(error.indexedThroughLedger, indexedThrough)
                XCTAssertEqual(error.latestLedger, 1000)
            }
        }
    }

    // MARK: - Helpers

    private func createdAddress(_ transaction: Transaction) throws -> String? {
        guard case .invokeHostFunctionOp(let invoke)? = try transaction.transactionXDR.operations.first.map({ $0.body }),
              case .createContractV2(let args) = invoke.hostFunction else {
            return nil
        }
        return try ContractIdUtils.contractId(preimage: args.contractIDPreimage, network: .testnet)
    }
}
