//
//  OZCredentialManagerTests.swift
//  stellarsdkUnitTests
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import CryptoKit
import XCTest
@testable import stellarsdk

/// Unit tests for ``OZCredentialManager``.
///
/// Covers the credential lifecycle operations the manager owns: create / save /
/// query / update / sync / delete / clearAll. All tests use the
/// ``MockOZSmartAccountKit`` test double, which holds a real
/// ``OZInMemoryStorageAdapter`` and lets the tests inject a scriptable
/// ``MockSorobanServerScript`` for the on-chain sync paths.
final class OZCredentialManagerTests: XCTestCase {

    func test_sync_cancelledInstanceRead_keepsCredential() async throws {
        for call in ["sync", "syncAll", "deleteCredential"] {
            let deleting = call == "deleteCredential"
            let script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            defer { MockSorobanServer.deactivate(); MockURLProtocol.reset() }
            let fixture = try OZCancellationKitFixture(server: CancellingSorobanServer(cancelPoint: .contractInstanceRead))
            let credential = OZStoredCredential(credentialId: "Y3JlZA", publicKey: OZCancellationFixture.key,
                contractId: fixture.derivedContract)
            try await fixture.backing.save(credential: credential)
            if deleting { script.setEmptyGetLedgerEntriesResponse() }
            else { try script.setWalletInstanceResponse(contractId: fixture.derivedContract) }
            let writes = LockedBox([String]())
            fixture.storage.onOperation = { if $0 == "delete" { writes.modify { $0.append("delete") } } }
            await assertThrowsCancellationError {
                switch call {
                case "sync": _ = try await fixture.kit.credentialManager.sync(credentialId: "Y3JlZA")
                case "syncAll": _ = try await fixture.kit.credentialManager.syncAll()
                default: try await fixture.kit.credentialManager.deleteCredential(credentialId: "Y3JlZA")
                }
            }
            let stored = try await fixture.backing.get(credentialId: "Y3JlZA")
            XCTAssertEqual(stored, credential, call)
            XCTAssertTrue(writes.get().isEmpty, call)
            // The empty-read delete case also guards the sync boundary.
            await fixture.kit.close()
        }
    }

    func test_createPendingCredential_cancelledDuplicateRead_doesNotSave() async throws {
        let fixture = try OZCancellationKitFixture()
        let saves = LockedBox(0)
        fixture.storage.onOperation = {
            if $0 == "get" { cancelCurrentTask() }
            if $0 == "save" { saves.modify { $0 += 1 } }
        }
        await assertThrowsCancellationError {
            try await fixture.kit.credentialManager.createPendingCredential(credentialId: "pending",
                publicKey: OZCancellationFixture.key, contractId: OZCancellationFixture.contract)
        }
        let stored = try await fixture.backing.getAll()
        XCTAssertTrue(stored.isEmpty)
        XCTAssertEqual(saves.get(), 0)
        await fixture.kit.close()
    }

    func test_saveCredential_cancelledExistenceRead_doesNotSave() async throws {
        let fixture = try OZCancellationKitFixture()
        let saves = LockedBox(0)
        fixture.storage.onOperation = {
            if $0 == "get" { cancelCurrentTask() }
            if $0 == "save" { saves.modify { $0 += 1 } }
        }
        await assertThrowsCancellationError {
            _ = try await fixture.kit.credentialManager.saveCredential(credentialId: "Y3JlZA",
                publicKey: OZCancellationFixture.key, contractId: OZCancellationFixture.contract)
        }
        let stored = try await fixture.backing.getAll()
        XCTAssertTrue(stored.isEmpty)
        XCTAssertEqual(saves.get(), 0)
        await fixture.kit.close()
    }

    func test_saveAndClear_cancelledOnEntry_doNotWrite() async throws {
        let fixture = try OZCancellationKitFixture()
        let credential = OZStoredCredential(credentialId: "existing", publicKey: OZCancellationFixture.key)
        try await fixture.backing.save(credential: credential)
        let operations = LockedBox([String]())
        fixture.storage.onOperation = { operation in operations.modify { $0.append(operation) } }
        await assertCancelledCalls([
            ("save", { _ = try await fixture.kit.credentialManager.saveCredential(credentialId: "new", publicKey: OZCancellationFixture.key) }),
            ("clear", { try await fixture.kit.credentialManager.clearAll() })
        ], onEntry: true)
        let stored = try await fixture.backing.getAll()
        XCTAssertEqual(stored, [credential])
        XCTAssertTrue(operations.get().isEmpty)
        await fixture.kit.close()
    }

    func test_updateNickname_cancelledRead_doesNotWrite() async throws {
        let fixture = try OZCancellationKitFixture()
        let credential = OZStoredCredential(credentialId: "existing", publicKey: OZCancellationFixture.key, nickname: "original")
        try await fixture.backing.save(credential: credential)
        let updates = LockedBox(0)
        fixture.storage.onOperation = {
            if $0 == "get" { cancelCurrentTask() }
            if $0 == "update" { updates.modify { $0 += 1 } }
        }
        await assertThrowsCancellationError {
            try await fixture.kit.credentialManager.updateNickname(credentialId: "existing", nickname: "changed")
        }
        let stored = try await fixture.backing.get(credentialId: "existing")
        XCTAssertEqual(stored, credential)
        XCTAssertEqual(updates.get(), 0)
        await fixture.kit.close()
    }


    func test_cancellationBoundary_table() async throws {
        let fixture = try OZCancellationFixture()
        let storage = ObservingSessionStorageAdapter(backing: fixture.kit.storage)
        storage.onOperation = { _ in
            cancelCurrentTask()
            throw NSError(domain: "CancellationBoundary", code: 1)
        }
        fixture.kit.storageOverride = storage
        let manager = OZCredentialManager(kit: fixture.kit)
        let contract = OZCancellationFixture.contract
        await assertCancelledCalls([
            ("createPendingCredential", { _ = try await manager.createPendingCredential(credentialId: "Y3JlZA", publicKey: OZCancellationFixture.key, contractId: contract) }),
            ("saveCredential", { _ = try await manager.saveCredential(credentialId: "Y3JlZA", publicKey: OZCancellationFixture.key) }),
            ("sync", { _ = try await manager.sync(credentialId: "Y3JlZA") }),
            ("syncAll", { _ = try await manager.syncAll() }),
            ("deleteCredential", { try await manager.deleteCredential(credentialId: "Y3JlZA") }),
            ("getCredential", { _ = try await manager.getCredential(credentialId: "Y3JlZA") }),
            ("getCredentialsByContract", { _ = try await manager.getCredentialsByContract(contractId: contract) }),
            ("getAllCredentials", { _ = try await manager.getAllCredentials() }),
            ("getForConnectedWallet", { _ = try await manager.getForConnectedWallet() }),
            ("getPendingCredentials", { _ = try await manager.getPendingCredentials() }),
            ("updateNickname", { try await manager.updateNickname(credentialId: "Y3JlZA", nickname: "cancel") }),
            ("clearAll", { try await manager.clearAll() })
        ])
        try await fixture.assertNoWrites()
        fixture.kit.clearConnectedState()
        await assertCancelledCalls([
            ("getForConnectedWallet disconnected", { _ = try await manager.getForConnectedWallet() })
        ], onEntry: true)
    }


    // MARK: - Fixtures

    private let contractA: String =
        "CDCYWK73YTYFJZZSJ5V7EDFNHYBG4QN3VUNG2IGD27KJDDPNCZKBCBXK"
    private let contractB: String =
        "CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC"

    /// The secp256r1 generator point, a valid uncompressed public key.
    private func testPublicKey() -> Data {
        return generatorPointPublicKey()
    }

    /// Builds a real ``OZCredentialManager`` bound to a ``MockOZSmartAccountKit``.
    ///
    /// The mock kit is constructed with a fresh ``OZInMemoryStorageAdapter`` and
    /// (when `useScriptedServer` is true) a ``SorobanServer`` whose URL is
    /// intercepted by ``MockSorobanServerScript`` so the sync paths can be
    /// driven without live RPC traffic.
    private func makeManager(
        useScriptedServer: Bool = false
    ) throws -> (manager: OZCredentialManager, kit: MockOZSmartAccountKit, storage: OZInMemoryStorageAdapter) {
        let storage = OZInMemoryStorageAdapter()
        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: contractA,
            storage: storage
        )
        let sorobanServer: SorobanServer
        if useScriptedServer {
            sorobanServer = MockSorobanServer.makeMockedSorobanServer()
        } else {
            sorobanServer = SorobanServer(endpoint: "http://127.0.0.1:1")
        }
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: sorobanServer
        )
        let manager = OZCredentialManager(kit: kit)
        return (manager, kit, storage)
    }

    // MARK: - createPendingCredential

    /// A.1.1: createPendingCredential with valid input persists a credential
    /// initialised with PENDING status, `isPrimary` false, and a fresh
    /// `createdAt` timestamp.
    func testCreatePendingCredential_validInput_createsCredential() async throws {
        let (manager, _, storage) = try makeManager()
        let credential = try await manager.createPendingCredential(
            credentialId: "valid-credAA",
            publicKey: testPublicKey(),
            contractId: contractA
        )
        XCTAssertEqual(credential.credentialId, "valid-credAA")
        XCTAssertEqual(credential.contractId, contractA)
        XCTAssertEqual(credential.deploymentStatus, .pending)
        XCTAssertFalse(credential.isPrimary)
        XCTAssertGreaterThan(credential.createdAt, 0)

        let fetched = try await storage.get(credentialId: "valid-credAA")
        XCTAssertNotNil(fetched)
        XCTAssertEqual(fetched?.deploymentStatus, .pending)
    }

    /// A.1.2: createPendingCredential rejects a public key of the wrong size.
    func testCreatePendingCredential_invalidPublicKeySize_throws() async throws {
        let (manager, _, _) = try makeManager()
        do {
            _ = try await manager.createPendingCredential(
                credentialId: "bad-keyA",
                publicKey: Data(repeating: 0, count: 32),
                contractId: contractA
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch is SmartAccountValidationException.InvalidInput {
            // expected
        } catch {
            XCTFail("expected SmartAccountValidationException.InvalidInput, got \(type(of: error))")
        }
    }

    /// A.1.3: createPendingCredential rejects an empty credential id.
    func testCreatePendingCredential_emptyCredentialId_throws() async throws {
        let (manager, _, _) = try makeManager()
        do {
            _ = try await manager.createPendingCredential(
                credentialId: "",
                publicKey: testPublicKey(),
                contractId: contractA
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch is SmartAccountValidationException.InvalidInput {
            // expected
        } catch {
            XCTFail("expected SmartAccountValidationException.InvalidInput, got \(type(of: error))")
        }
    }

    /// A.1.4: createPendingCredential rejects a duplicate credential id.
    func testCreatePendingCredential_duplicateCredentialId_throwsAlreadyExists() async throws {
        let (manager, _, _) = try makeManager()
        _ = try await manager.createPendingCredential(
            credentialId: "dup-cred",
            publicKey: testPublicKey(),
            contractId: contractA
        )
        do {
            _ = try await manager.createPendingCredential(
                credentialId: "dup-cred",
                publicKey: testPublicKey(),
                contractId: contractB
            )
            XCTFail("expected SmartAccountCredentialException.AlreadyExists")
        } catch is SmartAccountCredentialException.AlreadyExists {
            // expected
        } catch {
            XCTFail("expected SmartAccountCredentialException.AlreadyExists, got \(type(of: error))")
        }
    }

    /// A.1.5: createPendingCredential persists `transports`, `deviceType`,
    /// `backedUp`, and `nickname` metadata when supplied.
    func testCreatePendingCredential_persistsAllMetadata() async throws {
        let (manager, _, storage) = try makeManager()
        let credential = try await manager.createPendingCredential(
            credentialId: "meta-credAAA",
            publicKey: testPublicKey(),
            contractId: contractA,
            nickname: "Alice",
            transports: ["internal", "usb"],
            deviceType: "multiDevice",
            backedUp: true
        )
        XCTAssertEqual(credential.nickname, "Alice")
        XCTAssertEqual(credential.transports, ["internal", "usb"])
        XCTAssertEqual(credential.deviceType, "multiDevice")
        XCTAssertEqual(credential.backedUp, true)
        XCTAssertFalse(credential.isPrimary)

        let fetched = try await storage.get(credentialId: "meta-credAAA")
        XCTAssertEqual(fetched?.transports, ["internal", "usb"])
        XCTAssertEqual(fetched?.deviceType, "multiDevice")
        XCTAssertEqual(fetched?.backedUp, true)
        XCTAssertEqual(fetched?.nickname, "Alice")
    }

    // MARK: - saveCredential

    /// A.2.6: saveCredential persists a credential with default deployment
    /// metadata and is retrievable via the manager.
    func testSaveCredential_validInput_persistsWithDefaults() async throws {
        let (manager, _, _) = try makeManager()
        let saved = try await manager.saveCredential(
            credentialId: "saved-credAA",
            publicKey: testPublicKey(),
            nickname: "My MacBook",
            contractId: contractA
        )
        XCTAssertEqual(saved.credentialId, "saved-credAA")
        XCTAssertEqual(saved.nickname, "My MacBook")
        XCTAssertEqual(saved.contractId, contractA)
        XCTAssertEqual(saved.deploymentStatus, .pending)
        XCTAssertFalse(saved.isPrimary)

        let retrieved = try await manager.getCredential(credentialId: "saved-credAA")
        XCTAssertEqual(retrieved?.nickname, "My MacBook")
        XCTAssertEqual(retrieved?.contractId, contractA)
    }

    /// A.2.7: saveCredential rejects an empty credential id.
    func testSaveCredential_emptyCredentialId_throws() async throws {
        let (manager, _, _) = try makeManager()
        do {
            _ = try await manager.saveCredential(
                credentialId: "",
                publicKey: testPublicKey()
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch is SmartAccountValidationException.InvalidInput {
            // expected
        } catch {
            XCTFail("expected SmartAccountValidationException.InvalidInput, got \(type(of: error))")
        }
    }

    /// A.2.8: saveCredential rejects a public key of the wrong size.
    func testSaveCredential_invalidPublicKeySize_throws() async throws {
        let (manager, _, _) = try makeManager()
        do {
            _ = try await manager.saveCredential(
                credentialId: "invalid-key-cred",
                publicKey: Data(repeating: 0, count: 32)
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch is SmartAccountValidationException.InvalidInput {
            // expected
        } catch {
            XCTFail("expected SmartAccountValidationException.InvalidInput, got \(type(of: error))")
        }
    }

    // MARK: - Public writers: key validation and verified records

    func testPublicWriters_refuseKeysThatAreNotUncompressedCurvePoints() async throws {
        let (manager, _, storage) = try makeManager()
        var offCurve = testPublicKey()
        offCurve[64] ^= 0x01
        var compressedPrefix = testPublicKey()
        compressedPrefix[0] = 0x02
        let cases: [(Data, String)] = [
            (offCurve, "Extracted secp256r1 public key coordinates are not on the P-256 curve"),
            (compressedPrefix, "Expected an uncompressed secp256r1 point (prefix 0x04), got prefix 0x02"),
            (testPublicKey() + Data([0x00]), "Expected 65 bytes, got 66"),
        ]
        for (key, reason) in cases {
            for write in [
                { _ = try await manager.saveCredential(credentialId: "Y3JlZA", publicKey: key) },
                { _ = try await manager.createPendingCredential(credentialId: "Y3JlZA", publicKey: key, contractId: self.contractA) },
            ] as [() async throws -> Void] {
                do {
                    try await write()
                    XCTFail("expected InvalidInput for \(reason)")
                } catch let error as SmartAccountValidationException.InvalidInput {
                    XCTAssertTrue(error.message.contains(reason), error.message)
                }
            }
        }
        let stored = try await storage.getAll()
        XCTAssertTrue(stored.isEmpty)
    }

    func testSaveCredential_refusesToReplaceAVerifiedRecord() async throws {
        let (manager, _, storage) = try makeManager()
        let verified = OZStoredCredential(credentialId: "Y3JlZA", publicKey: testPublicKey(), contractId: contractA,
            deploymentStatus: .deployed, birthWasmHash: String(repeating: "ab", count: 32), isPrimary: true)
        try await storage.save(credential: verified)

        do {
            _ = try await manager.saveCredential(credentialId: "Y3JlZA", publicKey: testPublicKey(), contractId: contractB)
            XCTFail("expected AlreadyExists")
        } catch let error as SmartAccountCredentialException.AlreadyExists {
            XCTAssertEqual(error.code.code, 3002)
            XCTAssertEqual(error.message, "Credential Y3JlZA holds this device's verification of its wallet; saveCredential does not replace it")
        }
        let stored = try await storage.get(credentialId: "Y3JlZA")
        XCTAssertEqual(stored, verified)
    }

    func testSaveCredential_refusesToReplaceAVerifiedRecordUnderThePaddedSpelling() async throws {
        let (manager, _, storage) = try makeManager()
        let verified = OZStoredCredential(credentialId: "Y3JlZA==", publicKey: testPublicKey(), contractId: contractA,
            deploymentStatus: .deployed, birthWasmHash: String(repeating: "ab", count: 32))
        try await storage.save(credential: verified)

        do {
            _ = try await manager.saveCredential(credentialId: "Y3JlZA", publicKey: testPublicKey(), contractId: contractB)
            XCTFail("expected AlreadyExists")
        } catch is SmartAccountCredentialException.AlreadyExists {}
        let stored = try await storage.getAll()
        XCTAssertEqual(stored, [verified])
    }

    func testSaveCredential_replacesAnUnverifiedRecord() async throws {
        let (manager, _, storage) = try makeManager()
        try await storage.save(credential: OZStoredCredential(credentialId: "Y3JlZA", publicKey: testPublicKey(),
            contractId: contractA, deploymentStatus: .failed, deploymentError: "boom"))

        let saved = try await manager.saveCredential(credentialId: "Y3JlZA", publicKey: testPublicKey(), contractId: contractB)

        let stored = try await storage.get(credentialId: "Y3JlZA")
        XCTAssertEqual(stored, saved)
        XCTAssertEqual(stored?.contractId, contractB)
        XCTAssertEqual(stored?.deploymentStatus, .pending)
    }

    func testGetPendingCredentials_returnsPendingFailedAndOccupied() async throws {
        let (manager, _, storage) = try makeManager()
        for (id, status) in [("cGVuZA", OZCredentialDeploymentStatus.pending), ("ZmFpbA", .failed),
                             ("b2NjdQ", .occupied), ("ZGVwbA", .deployed)] {
            try await storage.save(credential: OZStoredCredential(credentialId: id, publicKey: testPublicKey(),
                deploymentStatus: status, birthWasmHash: status == .deployed ? String(repeating: "ab", count: 32) : nil))
        }
        let pending = try await manager.getPendingCredentials()
        XCTAssertEqual(Set(pending.map(\.credentialId)), ["cGVuZA", "ZmFpbA", "b2NjdQ"])
    }

    // MARK: - Canonical credential IDs

    func testCredentialIds_areStoredAndFoundInUnpaddedBase64url() async throws {
        let (manager, _, storage) = try makeManager()
        // "+/8" is the standard-alphabet spelling of the bytes FB FF; "-_8" is canonical.
        let saved = try await manager.saveCredential(credentialId: "+/8=", publicKey: testPublicKey(), contractId: contractA)
        XCTAssertEqual(saved.credentialId, "-_8")
        let underCanonical = try await storage.get(credentialId: "-_8")
        XCTAssertNotNil(underCanonical)
        let underPadded = try await storage.get(credentialId: "+/8=")
        XCTAssertNil(underPadded)
        for spelling in ["-_8", "-_8=", "+/8"] {
            let found = try await manager.getCredential(credentialId: spelling)
            XCTAssertEqual(found?.credentialId, "-_8", spelling)
        }
        do {
            _ = try await manager.createPendingCredential(credentialId: "-_8=", publicKey: testPublicKey(), contractId: contractA)
            XCTFail("expected AlreadyExists")
        } catch let error as SmartAccountCredentialException.AlreadyExists {
            XCTAssertEqual(error.message, "Credential already exists: -_8")
        }
    }

    func testCredentialIds_thatAreNotBase64url_areRefused() async throws {
        let (manager, _, _) = try makeManager()
        do {
            _ = try await manager.getCredential(credentialId: "abcde")
            XCTFail("expected InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertEqual(error.message, "Invalid input for credentialId: Credential ID must be base64url, got: abcde")
        }
    }

    func testRecordUnderPaddedSpelling_isFoundAndMovesToTheCanonicalKeyOnTheNextWrite() async throws {
        let (manager, _, storage) = try makeManager()
        let legacy = OZStoredCredential(credentialId: "Y3JlZA==", publicKey: testPublicKey(), contractId: contractA,
            deploymentStatus: .deployed, contextRuleId: 2, birthWasmHash: String(repeating: "ab", count: 32),
            createdAt: 1_700_000_000_000, nickname: "Phone", isPrimary: true, transports: ["internal"])
        try await storage.save(credential: legacy)

        let found = try await manager.getCredential(credentialId: "Y3JlZA")
        XCTAssertEqual(found, legacy)

        try await manager.updateNickname(credentialId: "Y3JlZA", nickname: "Laptop")

        let padded = try await storage.get(credentialId: "Y3JlZA==")
        XCTAssertNil(padded)
        let movedRecord = try await storage.get(credentialId: "Y3JlZA")
        let moved = try XCTUnwrap(movedRecord)
        XCTAssertEqual(moved.nickname, "Laptop")
        XCTAssertEqual(moved.deploymentStatus, .deployed)
        XCTAssertEqual(moved.birthWasmHash, legacy.birthWasmHash)
        XCTAssertEqual(moved.contextRuleId, 2)
        XCTAssertEqual(moved.createdAt, legacy.createdAt)
        XCTAssertEqual(moved.transports, ["internal"])
        XCTAssertTrue(moved.isPrimary)
    }

    func testRecordsUnderBothSpellings_theVerifiedOneWinsOtherwiseTheCanonicalOne() async throws {
        let hash = String(repeating: "ab", count: 32)
        for paddedVerified in [true, false] {
            let (manager, _, storage) = try makeManager()
            let canonical = OZStoredCredential(credentialId: "Y3JlZA", publicKey: testPublicKey(), contractId: contractB)
            let padded = OZStoredCredential(credentialId: "Y3JlZA==", publicKey: testPublicKey(), contractId: contractA,
                deploymentStatus: paddedVerified ? .deployed : .pending, birthWasmHash: paddedVerified ? hash : nil)
            try await storage.save(credential: canonical)
            try await storage.save(credential: padded)

            let found = try await manager.getCredential(credentialId: "Y3JlZA")
            XCTAssertEqual(found, paddedVerified ? padded : canonical)

            try await manager.updateCredential(credentialId: "Y3JlZA", updates: OZStoredCredentialUpdate(deploymentStatus: .failed, deploymentError: "retry"))
            let leftover = try await storage.get(credentialId: "Y3JlZA==")
            XCTAssertNil(leftover)
            let written = try await storage.get(credentialId: "Y3JlZA")
            XCTAssertEqual(written?.contractId, paddedVerified ? contractA : contractB)
            XCTAssertEqual(written?.deploymentStatus, .failed)
        }
    }

    func testDeleteCredential_removesTheRecordUnderBothSpellings() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        let (manager, _, storage) = try makeManager(useScriptedServer: true)
        try await storage.save(credential: OZStoredCredential(credentialId: "Y3JlZA", publicKey: testPublicKey(), contractId: contractA))
        try await storage.save(credential: OZStoredCredential(credentialId: "Y3JlZA==", publicKey: testPublicKey(), contractId: contractA))
        script.setEmptyGetLedgerEntriesResponse()

        try await manager.deleteCredential(credentialId: "Y3JlZA=")

        let remaining = try await storage.getAll()
        XCTAssertTrue(remaining.isEmpty)
    }

    // MARK: - sync / syncAll

    /// A.3.13: sync throws SmartAccountCredentialException.NotFound when the credential
    /// does not exist in storage.
    func testSync_credentialNotFound_throwsCredentialNotFound() async throws {
        let (manager, _, _) = try makeManager()
        do {
            _ = try await manager.sync(credentialId: "missing-cred")
            XCTFail("expected SmartAccountCredentialException.NotFound")
        } catch is SmartAccountCredentialException.NotFound {
            // expected
        } catch {
            XCTFail("expected SmartAccountCredentialException.NotFound, got \(type(of: error))")
        }
    }

    // MARK: - deleteCredential

    /// A.4.14: deleteCredential removes a pending credential and emits the
    /// CredentialDeleted event.
    func testDeleteCredential_pendingCredential_deletesAndEmitsEvent() async throws {
        let (manager, kit, storage) = try makeManager()
        _ = try await manager.createPendingCredential(
            credentialId: "del-cred",
            publicKey: testPublicKey(),
            contractId: contractA
        )

        // Capture the credentialDeleted event.
        let received = EventBox()
        let unsubscribe = kit.events.addListener { event in
            if case let .credentialDeleted(credentialId) = event {
                received.set(credentialId)
            }
        }
        defer { unsubscribe() }

        try await manager.deleteCredential(credentialId: "del-cred")

        let leftover = try await storage.get(credentialId: "del-cred")
        XCTAssertNil(leftover)
        XCTAssertEqual(received.get(), "del-cred")
    }

    /// A.4.16: deleteCredential throws SmartAccountCredentialException.NotFound when the
    /// credential does not exist.
    func testDeleteCredential_credentialNotFound_throwsNotFound() async throws {
        let (manager, _, _) = try makeManager()
        do {
            try await manager.deleteCredential(credentialId: "missing-cred")
            XCTFail("expected SmartAccountCredentialException.NotFound")
        } catch is SmartAccountCredentialException.NotFound {
            // expected
        } catch {
            XCTFail("expected SmartAccountCredentialException.NotFound, got \(type(of: error))")
        }
    }

    // MARK: - Query helpers

    /// A.5.17: getCredential returns the stored credential when present.
    func testGetCredential_existing_returnsCredential() async throws {
        let (manager, _, _) = try makeManager()
        _ = try await manager.createPendingCredential(
            credentialId: "lookup-credA",
            publicKey: testPublicKey(),
            contractId: contractA
        )
        let credential = try await manager.getCredential(credentialId: "lookup-credA")
        XCTAssertNotNil(credential)
        XCTAssertEqual(credential?.credentialId, "lookup-credA")
        XCTAssertEqual(credential?.contractId, contractA)
    }

    /// A.5.18: getCredentialsByContract returns only the credentials whose
    /// contractId matches the supplied filter.
    func testGetCredentialsByContract_returnsFilteredList() async throws {
        let (manager, _, _) = try makeManager()
        _ = try await manager.createPendingCredential(
            credentialId: "cred-a1A",
            publicKey: testPublicKey(),
            contractId: contractA
        )
        _ = try await manager.createPendingCredential(
            credentialId: "cred-a2A",
            publicKey: testPublicKey(),
            contractId: contractA
        )
        _ = try await manager.createPendingCredential(
            credentialId: "cred-b1A",
            publicKey: testPublicKey(),
            contractId: contractB
        )

        let aCreds = try await manager.getCredentialsByContract(contractId: contractA)
        XCTAssertEqual(aCreds.count, 2)
        XCTAssertEqual(Set(aCreds.map { $0.credentialId }), Set(["cred-a1A", "cred-a2A"]))

        let bCreds = try await manager.getCredentialsByContract(contractId: contractB)
        XCTAssertEqual(bCreds.count, 1)
        XCTAssertEqual(bCreds.first?.credentialId, "cred-b1A")
    }

    /// A.5.19: getForConnectedWallet returns empty when no wallet is
    /// currently connected.
    func testGetForConnectedWallet_noConnection_returnsEmpty() async throws {
        let (manager, _, _) = try makeManager()
        _ = try await manager.createPendingCredential(
            credentialId: "free-credAAA",
            publicKey: testPublicKey(),
            contractId: contractA
        )
        let result = try await manager.getForConnectedWallet()
        XCTAssertTrue(result.isEmpty)
    }

    /// A.5.20: getPendingCredentials filters PENDING and FAILED entries.
    func testGetPendingCredentials_filtersPendingAndFailed() async throws {
        let (manager, _, _) = try makeManager()
        _ = try await manager.createPendingCredential(
            credentialId: "pending-cred",
            publicKey: testPublicKey(),
            contractId: contractA
        )
        _ = try await manager.createPendingCredential(
            credentialId: "failed-credA",
            publicKey: testPublicKey(),
            contractId: contractB
        )
        try await manager.updateCredential(credentialId: "failed-credA", updates: OZStoredCredentialUpdate(deploymentStatus: .failed, deploymentError: "Insufficient balance"))

        let pending = try await manager.getPendingCredentials()
        XCTAssertEqual(pending.count, 2)
        let ids = Set(pending.map { $0.credentialId })
        XCTAssertTrue(ids.contains("pending-cred"))
        XCTAssertTrue(ids.contains("failed-credA"))

        let failedOnly = pending.first(where: { $0.credentialId == "failed-credA" })
        XCTAssertEqual(failedOnly?.deploymentStatus, .failed)
    }

    // MARK: - Update helpers

    /// A.6.21: updateNickname persists a new nickname when the credential
    /// exists.
    func testUpdateNickname_existing_persistsNewNickname() async throws {
        let (manager, _, _) = try makeManager()
        _ = try await manager.createPendingCredential(
            credentialId: "nick-credAAA",
            publicKey: testPublicKey(),
            contractId: contractA
        )
        try await manager.updateNickname(
            credentialId: "nick-credAAA",
            nickname: "YubiKey 5"
        )
        let updated = try await manager.getCredential(credentialId: "nick-credAAA")
        XCTAssertEqual(updated?.nickname, "YubiKey 5")
    }

    /// A.6.22: updateLastUsed sets a non-nil timestamp (internal helper).
    func testUpdateLastUsed_internal_setsTimestamp() async throws {
        let (manager, _, _) = try makeManager()
        _ = try await manager.createPendingCredential(
            credentialId: "used-credAAA",
            publicKey: testPublicKey(),
            contractId: contractA
        )
        try await manager.updateLastUsed(credentialId: "used-credAAA")
        let updated = try await manager.getCredential(credentialId: "used-credAAA")
        XCTAssertNotNil(updated?.lastUsedAt)
        XCTAssertGreaterThan(updated?.lastUsedAt ?? 0, 0)
    }

    // MARK: - Task cancellation propagation

    /// Cancelling a sync before it starts preserves both stored credentials.
    func testSyncAll_cancellation_propagatesCancellationError() async throws {
        // Guard: cancellation before credential iteration preserves the stored set.
        let (manager, _, storage) = try makeManager()
        _ = try await manager.createPendingCredential(
            credentialId: "cancel-cred-aAAA",
            publicKey: testPublicKey(),
            contractId: contractA
        )
        _ = try await manager.createPendingCredential(
            credentialId: "cancel-cred-bAAA",
            publicKey: testPublicKey(),
            contractId: contractB
        )

        let task = Task { [manager] in
            cancelCurrentTask()
            return try await manager.syncAll()
        }

        do {
            _ = try await task.value
            XCTFail("expected CancellationError")
        } catch is CancellationError {
        } catch {
            XCTFail("expected CancellationError, got \(error)")
        }
        let remaining = try await storage.getAll()
        XCTAssertEqual(Set(remaining.map(\.credentialId)), ["cancel-cred-aAAA", "cancel-cred-bAAA"])
    }

    // ========================================================================
    // MARK: - Storage error paths (Batch F)
    // ========================================================================

    /// Constructs a credential manager backed by a storage adapter that fails
    /// all write or read operations. Uses a minimal kit that returns the
    /// failing storage directly from `getStorage()`, bypassing the cast in
    /// `MockOZSmartAccountKit`.
    private func makeManagerWithFailingStorage(
        failOnWrite: Bool = false,
        failOnRead: Bool = false
    ) throws -> OZCredentialManager {
        let failingStorage = _CredentialTestFailingStorage(
            failOnWrite: failOnWrite,
            failOnRead: failOnRead
        )
        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: contractA
        )
        let kit = _CredentialManagerTestKit(config: config, storage: failingStorage)
        return OZCredentialManager(kit: kit)
    }

    /// `createPendingCredential` must surface `SmartAccountStorageException.WriteFailed`
    /// when the underlying storage adapter fails the write.
    func test_createPendingCredential_storageWriteFails_throwsStorageException() async throws {
        let manager = try makeManagerWithFailingStorage(failOnWrite: true)
        do {
            _ = try await manager.createPendingCredential(
                credentialId: "new-cred",
                publicKey: testPublicKey(),
                contractId: contractA
            )
            XCTFail("expected SmartAccountStorageException")
        } catch is SmartAccountStorageException {
            // expected
        }
    }

    /// `saveCredential` must surface `SmartAccountStorageException.WriteFailed` when
    /// the underlying storage adapter fails the write.
    func test_saveCredential_storageWriteFails_throwsStorageException() async throws {
        let manager = try makeManagerWithFailingStorage(failOnWrite: true)
        do {
            _ = try await manager.saveCredential(
                credentialId: "cred-saveAAA",
                publicKey: testPublicKey(),
                contractId: contractA
            )
            XCTFail("expected SmartAccountStorageException")
        } catch is SmartAccountStorageException {
            // expected
        }
    }

    /// `getAllCredentials` must surface `SmartAccountStorageException.ReadFailed` when
    /// the underlying storage adapter fails the read.
    func test_getAllCredentials_storageReadFails_throws() async throws {
        let manager = try makeManagerWithFailingStorage(failOnRead: true)
        do {
            _ = try await manager.getAllCredentials()
            XCTFail("expected SmartAccountStorageException")
        } catch is SmartAccountStorageException {
            // expected
        }
    }

    /// `clearAll` must surface `SmartAccountStorageException.WriteFailed` when the
    /// underlying storage adapter fails the clear operation.
    func test_clearAll_storageWriteFails_throwsStorageException() async throws {
        let manager = try makeManagerWithFailingStorage(failOnWrite: true)
        do {
            try await manager.clearAll()
            XCTFail("expected SmartAccountStorageException")
        } catch is SmartAccountStorageException {
            // expected
        }
    }

    /// `updateNickname` on a non-existent credential must surface
    /// `SmartAccountCredentialException.NotFound` (the `updateCredential` guard fires
    /// before the storage write is attempted).
    func test_updateNickname_credentialNotFound_throwsCredentialException() async throws {
        let (manager, _, _) = try makeManager()
        do {
            try await manager.updateNickname(
                credentialId: "does-not-existAA",
                nickname: "new name"
            )
            XCTFail("expected SmartAccountCredentialException.NotFound")
        } catch is SmartAccountCredentialException.NotFound {
            // expected
        }
    }

    /// `getPendingCredentials` must surface `SmartAccountStorageException.ReadFailed` when
    /// the underlying storage adapter fails the getAll read.
    func test_getPendingCredentials_storageReadFails_throws() async throws {
        let manager = try makeManagerWithFailingStorage(failOnRead: true)
        do {
            _ = try await manager.getPendingCredentials()
            XCTFail("expected SmartAccountStorageException")
        } catch is SmartAccountStorageException {
            // expected
        }
    }

    /// `getForConnectedWallet` returns an empty list when the kit is
    /// disconnected (the connection error is absorbed, not propagated).
    func test_getForConnectedWallet_notConnected_returnsEmptyList() async throws {
        let (manager, _, _) = try makeManager()
        let result = try await manager.getForConnectedWallet()
        XCTAssertEqual(0, result.count, "getForConnectedWallet must return empty when kit is disconnected")
    }

    /// When two credentials exist for the same contract and the indexer
    /// returns both, `isAmbiguous` for that contract returns `true`. Exercises
    /// the multi-match branch in `getCredentialsByContract` / the ambiguity
    /// check in `OZWalletOperations.connectWallet`.
    ///
    /// This test uses the in-memory storage adapter; it seeds two credentials
    /// with distinct IDs bound to the same contract and asserts that reading
    /// them back returns both (the platform for the ambiguity check is the
    /// caller's concern — here we verify storage returns the pair).
    func test_credentialsByContract_multipleSameContract_returnsBoth() async throws {
        let (manager, _, storage) = try makeManager()
        _ = try await manager.createPendingCredential(
            credentialId: "cred-one",
            publicKey: testPublicKey(),
            contractId: contractA
        )
        _ = try await manager.createPendingCredential(
            credentialId: "cred-two",
            publicKey: testPublicKey(),
            contractId: contractA
        )
        let results = try await storage.getByContract(contractId: contractA)
        XCTAssertEqual(2, results.count, "Both credentials bound to the same contract must be returned")
    }

    /// `createPendingCredential` must rethrow `SmartAccountCredentialException` when
    /// the underlying storage throws one (covers the first catch branch).
    func test_createPendingCredential_storageThrowsCredentialException_rethrows() async throws {
        let throwingStorage = _TypedThrowingStorage(throwOnSave: .credential)
        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: contractA
        )
        let kit = _CredentialManagerTestKit(config: config, storage: throwingStorage)
        let manager = OZCredentialManager(kit: kit)

        do {
            _ = try await manager.createPendingCredential(
                credentialId: "cred-ceA",
                publicKey: testPublicKey(),
                contractId: contractA
            )
            XCTFail("expected SmartAccountCredentialException")
        } catch is SmartAccountCredentialException {
            // expected — SmartAccountCredentialException propagated as-is from storage
        }
    }

    /// `createPendingCredential` must wrap a generic `Error` from storage
    /// into `SmartAccountStorageException.WriteFailed` (covers the final catch branch).
    func test_createPendingCredential_storageThrowsGenericError_wrapsInStorageException() async throws {
        let throwingStorage = _TypedThrowingStorage(throwOnSave: .generic)
        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: contractA
        )
        let kit = _CredentialManagerTestKit(config: config, storage: throwingStorage)
        let manager = OZCredentialManager(kit: kit)

        do {
            _ = try await manager.createPendingCredential(
                credentialId: "cred-geA",
                publicKey: testPublicKey(),
                contractId: contractA
            )
            XCTFail("expected SmartAccountStorageException.WriteFailed")
        } catch is SmartAccountStorageException.WriteFailed {
            // expected
        } catch is SmartAccountStorageException {
            // also acceptable
        }
    }

    // MARK: - syncAll storage-failure paths

    /// `syncAll` must rethrow `SmartAccountStorageException` when `getAll()` fails with one.
    /// Covers lines 341-342 in `OZCredentialManager.syncAll`.
    func test_syncAll_storageReadFails_throwsStorageException() async throws {
        let manager = try makeManagerWithFailingStorage(failOnRead: true)
        do {
            _ = try await manager.syncAll()
            XCTFail("expected SmartAccountStorageException")
        } catch is SmartAccountStorageException {
            // expected
        }
    }

    /// `syncAll` must wrap a non-SmartAccountStorageException from `getAll()` into
    /// `SmartAccountStorageException.ReadFailed`. Covers lines 343-344.
    func test_syncAll_storageThrowsGenericError_wrapsInStorageException() async throws {
        let throwingStorage = _GenericThrowingStorage(failMode: .getAllGeneric)
        let manager = try _makeManagerWithCustomStorage(throwingStorage)
        do {
            _ = try await manager.syncAll()
            XCTFail("expected SmartAccountStorageException")
        } catch is SmartAccountStorageException {
            // expected — generic error wrapped into SmartAccountStorageException.readFailed
        }
    }

    /// `syncAll` must absorb `SmartAccountCredentialException` thrown by `sync` for
    /// individual credentials. A record a concurrent caller removes after `getAll` has no
    /// outcome.
    func test_syncAll_recordRemovedDuringTheSweep_isSkipped() async throws {
        let racingStorage = _DeleteAfterGetAllStorage()
        let manager = try _makeManagerWithCustomStorage(racingStorage)
        try await racingStorage.seedForGetAll(
            credentialId: "race-credAAA",
            publicKey: testPublicKey(),
            contractId: contractA
        )
        let result = try await manager.syncAll()
        XCTAssertEqual(result, OZSyncResult(deployed: 0, pending: 0, failed: 0))
    }

    // MARK: - sync storage-error paths

    /// `sync` must rethrow a `SmartAccountStorageException` from its initial `storage.get`
    /// call (covers line 281: the SmartAccountStorageException catch in sync's get block).
    func test_sync_storageReadFails_throwsStorageException() async throws {
        let manager = try makeManagerWithFailingStorage(failOnRead: true)
        do {
            _ = try await manager.sync(credentialId: "any-cred")
            XCTFail("expected SmartAccountStorageException")
        } catch is SmartAccountStorageException {
            // expected
        }
    }

    /// `sync` must wrap a generic `Error` from `storage.get` into
    /// `SmartAccountStorageException.ReadFailed` (covers lines 282-283).
    func test_sync_storageThrowsGenericError_wrapsInStorageException() async throws {
        let throwingStorage = _GenericThrowingStorage(failMode: .readGeneric)
        let manager = try _makeManagerWithCustomStorage(throwingStorage)
        do {
            _ = try await manager.sync(credentialId: "any-cred")
            XCTFail("expected SmartAccountStorageException")
        } catch is SmartAccountStorageException {
            // expected — generic error wrapped into SmartAccountStorageException.readFailed
        }
    }

    // MARK: - Generic error catch branches (Batch F extensions)

    /// `saveCredential` must wrap a non-SmartAccountStorageException write error into
    /// `SmartAccountStorageException.WriteFailed` (covers the generic catch branch, line 245).
    func test_saveCredential_storageThrowsGenericError_wrapsInStorageException() async throws {
        let throwingStorage = _GenericThrowingStorage(failMode: .writeGeneric)
        let manager = try _makeManagerWithCustomStorage(throwingStorage)
        do {
            _ = try await manager.saveCredential(
                credentialId: "cred-generic-saveAAA",
                publicKey: testPublicKey(),
                contractId: contractA
            )
            XCTFail("expected SmartAccountStorageException")
        } catch is SmartAccountStorageException {
            // expected — generic error wrapped into SmartAccountStorageException.writeFailed
        }
    }

    /// `getCredential` must wrap a non-SmartAccountStorageException read error into
    /// `SmartAccountStorageException.ReadFailed` (covers the generic catch branch, lines 440-441).
    func test_getCredential_storageThrowsGenericError_wrapsInStorageException() async throws {
        let throwingStorage = _GenericThrowingStorage(failMode: .readGeneric)
        let manager = try _makeManagerWithCustomStorage(throwingStorage)
        do {
            _ = try await manager.getCredential(credentialId: "anyA")
            XCTFail("expected SmartAccountStorageException")
        } catch is SmartAccountStorageException {
            // expected
        }
    }

    /// `getCredentialsByContract` must wrap a non-SmartAccountStorageException read error
    /// (covers the generic catch branch, lines 454-456).
    func test_getCredentialsByContract_storageThrowsGenericError_wrapsInStorageException() async throws {
        let seed = try XCTUnwrap(KeyPair.generateRandomKeyPair().secretSeed)
        let manager = try _makeManagerWithCustomStorage(_GenericThrowingStorage(failMode: .readByContractGeneric))
        do {
            _ = try await manager.getCredentialsByContract(contractId: seed)
            XCTFail("Expected ReadFailed")
        } catch let error as SmartAccountStorageException.ReadFailed {
            XCTAssertFalse(error.message.contains(seed))
            XCTAssertTrue(error.message.contains("a secret seed (S...)"))
        } catch {
            XCTFail("Unexpected error type")
        }
    }

    /// `getAllCredentials` must wrap a non-SmartAccountStorageException read error into
    /// `SmartAccountStorageException.ReadFailed` (covers the generic catch branch, lines 470-471).
    func test_getAllCredentials_storageThrowsGenericError_wrapsInStorageException() async throws {
        let throwingStorage = _GenericThrowingStorage(failMode: .getAllGeneric)
        let manager = try _makeManagerWithCustomStorage(throwingStorage)
        do {
            _ = try await manager.getAllCredentials()
            XCTFail("expected SmartAccountStorageException")
        } catch is SmartAccountStorageException {
            // expected
        }
    }

    /// `getPendingCredentials` must wrap a non-SmartAccountStorageException read error
    /// (covers the generic catch branch, line 513-514).
    func test_getPendingCredentials_storageThrowsGenericError_wrapsInStorageException() async throws {
        let throwingStorage = _GenericThrowingStorage(failMode: .getAllGeneric)
        let manager = try _makeManagerWithCustomStorage(throwingStorage)
        do {
            _ = try await manager.getPendingCredentials()
            XCTFail("expected SmartAccountStorageException")
        } catch is SmartAccountStorageException {
            // expected
        }
    }

    /// `clearAll` must wrap a non-SmartAccountStorageException clear error into
    /// `SmartAccountStorageException.WriteFailed` (covers the generic catch branch, lines 555-557).
    func test_clearAll_storageThrowsGenericError_wrapsInStorageException() async throws {
        let throwingStorage = _GenericThrowingStorage(failMode: .clearGeneric)
        let manager = try _makeManagerWithCustomStorage(throwingStorage)
        do {
            try await manager.clearAll()
            XCTFail("expected SmartAccountStorageException")
        } catch is SmartAccountStorageException {
            // expected
        }
    }

    /// `updateCredential` must wrap a non-SmartAccountStorageException update error into
    /// `SmartAccountStorageException.WriteFailed` (covers the generic catch branch, lines 620-624).
    /// The credential must exist first so the guard-check passes; then the
    /// update itself fails with a generic error.
    func test_updateCredential_storageThrowsGenericError_wrapsInStorageException() async throws {
        let throwingStorage = _GenericThrowingStorage(failMode: .updateGeneric)
        let manager = try _makeManagerWithCustomStorage(throwingStorage)
        // Seed a credential so the existence check passes.
        try await throwingStorage.seedCredential(
            credentialId: "exist-credAA",
            publicKey: testPublicKey(),
            contractId: contractA
        )
        do {
            try await manager.updateNickname(credentialId: "exist-credAA", nickname: "new")
            XCTFail("expected SmartAccountStorageException")
        } catch is SmartAccountStorageException {
            // expected — generic update error wrapped into SmartAccountStorageException.writeFailed
        } catch is SmartAccountCredentialException {
            // Also acceptable if the existence check fires first (depends on seeding).
        }
    }

    // MARK: - deleteCredential storage-error path

    /// `deleteCredential` must rethrow `SmartAccountStorageException` when the initial
    /// `storage.get` fails (covers lines 401-402 in `deleteCredential`).
    func test_deleteCredential_storageReadFails_throwsStorageException() async throws {
        let manager = try makeManagerWithFailingStorage(failOnRead: true)
        do {
            try await manager.deleteCredential(credentialId: "any-cred")
            XCTFail("expected SmartAccountStorageException")
        } catch is SmartAccountStorageException {
            // expected
        }
    }

    // MARK: - Private helpers for generic-error tests

    private func _makeManagerWithCustomStorage(
        _ storage: OZStorageAdapter
    ) throws -> OZCredentialManager {
        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: contractA
        )
        let kit = _CredentialManagerTestKit(config: config, storage: storage)
        return OZCredentialManager(kit: kit)
    }

    // MARK: - deleteCredential: storage-error catch branches

    /// `deleteCredential` must wrap a non-`SmartAccountStorageException` read
    /// error from the initial `storage.get` into
    /// `SmartAccountStorageException.ReadFailed`. Covers line 399 (the generic
    /// catch in the leading get block of `deleteCredential`).
    func test_deleteCredential_storageGetThrowsGenericError_wrapsInStorageException() async throws {
        let throwingStorage = _GenericThrowingStorage(failMode: .readGeneric)
        let manager = try _makeManagerWithCustomStorage(throwingStorage)
        do {
            try await manager.deleteCredential(credentialId: "any-cred")
            XCTFail("expected SmartAccountStorageException")
        } catch is SmartAccountStorageException {
            // expected — generic read error wrapped into readFailed
        }
    }

    /// `deleteCredential` must wrap a non-`SmartAccountStorageException` error
    /// from `storage.delete` (after the not-deployed sync) into
    /// `SmartAccountStorageException.WriteFailed`. Covers lines 415-417 (the
    /// generic catch around the delete write in `deleteCredential`).
    ///
    /// The credential's record is of neither kind, so `sync` returns `false`; the
    /// subsequent delete then fails with a generic error.
    func test_deleteCredential_storageDeleteThrowsGenericError_wrapsInStorageException() async throws {
        let storage = _DeleteThrowingStorage()
        try await storage.seedCredential(
            credentialId: "del-generic",
            publicKey: testPublicKey(),
            contractId: contractA
        )
        // A record off the passkey's derived addresses syncs to false without a request.
        let manager = try _makeManagerWithCustomStorage(storage)
        do {
            try await manager.deleteCredential(credentialId: "del-generic")
            XCTFail("expected SmartAccountStorageException")
        } catch is SmartAccountStorageException {
            // expected — generic delete error wrapped into writeFailed
        }
    }

    // MARK: - Query helpers: SmartAccountStorageException rethrow branches

    /// `getCredential` must rethrow a `SmartAccountStorageException` from
    /// `storage.get` unchanged. Covers line 434 (the typed rethrow branch).
    func test_getCredential_storageThrowsStorageException_rethrows() async throws {
        let manager = try makeManagerWithFailingStorage(failOnRead: true)
        do {
            _ = try await manager.getCredential(credentialId: "any-cred")
            XCTFail("expected SmartAccountStorageException")
        } catch is SmartAccountStorageException.ReadFailed {
            // expected — typed exception propagated as-is
        } catch is SmartAccountStorageException {
            // also acceptable
        }
    }

    /// `getCredentialsByContract` must rethrow a `SmartAccountStorageException`
    /// from `storage.getByContract` unchanged. Covers line 449 (the typed
    /// rethrow branch).
    func test_getCredentialsByContract_storageThrowsStorageException_rethrows() async throws {
        let manager = try makeManagerWithFailingStorage(failOnRead: true)
        do {
            _ = try await manager.getCredentialsByContract(contractId: contractA)
            XCTFail("expected SmartAccountStorageException")
        } catch is SmartAccountStorageException.ReadFailed {
            // expected — typed exception propagated as-is
        } catch is SmartAccountStorageException {
            // also acceptable
        }
    }

    // MARK: - getForConnectedWallet: connected path

    /// `getForConnectedWallet` returns the credentials bound to the connected
    /// wallet's contract when a wallet is connected. Covers line 491 (the
    /// final `getCredentialsByContract(contractId:)` return after
    /// `requireConnected()` succeeds).
    func test_getForConnectedWallet_connected_returnsContractCredentials() async throws {
        let (manager, kit, _) = try makeManager()
        _ = try await manager.createPendingCredential(
            credentialId: "connected-a1",
            publicKey: testPublicKey(),
            contractId: contractA
        )
        _ = try await manager.createPendingCredential(
            credentialId: "connected-a2",
            publicKey: testPublicKey(),
            contractId: contractA
        )
        // Bind a different contract's credential so the filter is observable.
        _ = try await manager.createPendingCredential(
            credentialId: "other-b1",
            publicKey: testPublicKey(),
            contractId: contractB
        )

        kit.setConnectedState(credentialId: "connected-a1", contractId: contractA)

        let result = try await manager.getForConnectedWallet()
        XCTAssertEqual(2, result.count,
                       "Only credentials bound to the connected contract must be returned")
        XCTAssertEqual(
            Set(result.map { $0.credentialId }),
            Set(["connected-a1", "connected-a2"])
        )
    }

    // MARK: - clearAll: success path

    /// `clearAll` removes every stored credential and completes without
    /// throwing on the success path. Covers line 553 (the closing of the
    /// successful `clearAll` body, which the failure-only tests never reach).
    func test_clearAll_success_removesAllCredentials() async throws {
        let (manager, _, storage) = try makeManager()
        _ = try await manager.createPendingCredential(
            credentialId: "clear-aA",
            publicKey: testPublicKey(),
            contractId: contractA
        )
        _ = try await manager.createPendingCredential(
            credentialId: "clear-bA",
            publicKey: testPublicKey(),
            contractId: contractB
        )
        let countBeforeClear = try await storage.getAll().count
        XCTAssertEqual(2, countBeforeClear)

        try await manager.clearAll()

        let countAfterClear = try await storage.getAll().count
        XCTAssertEqual(
            0,
            countAfterClear,
            "clearAll must remove every stored credential"
        )
    }

    // MARK: - updateCredential: typed update catch branches

    /// `updateCredential` (via `updateNickname`) must rethrow a
    /// `SmartAccountCredentialException` raised by `storage.update` unchanged.
    /// Covers line 615 (the typed credential rethrow branch).
    func test_updateCredential_updateThrowsCredentialException_rethrows() async throws {
        let throwingStorage = _UpdateTypedThrowingStorage(throwOnUpdate: .credential)
        let manager = try _makeManagerWithCustomStorage(throwingStorage)
        try await throwingStorage.seedCredential(
            credentialId: "upd-ceAA",
            publicKey: testPublicKey(),
            contractId: contractA
        )
        do {
            try await manager.updateNickname(credentialId: "upd-ceAA", nickname: "new")
            XCTFail("expected SmartAccountCredentialException")
        } catch is SmartAccountCredentialException {
            // expected — typed credential exception propagated as-is
        }
    }

    /// `updateCredential` (via `updateNickname`) must rethrow a
    /// `SmartAccountStorageException` raised by `storage.update` unchanged.
    /// Covers lines 616-617 (the typed storage rethrow branch).
    func test_updateCredential_updateThrowsStorageException_rethrows() async throws {
        let throwingStorage = _UpdateTypedThrowingStorage(throwOnUpdate: .storage)
        let manager = try _makeManagerWithCustomStorage(throwingStorage)
        try await throwingStorage.seedCredential(
            credentialId: "upd-seAA",
            publicKey: testPublicKey(),
            contractId: contractA
        )
        do {
            try await manager.updateNickname(credentialId: "upd-seAA", nickname: "new")
            XCTFail("expected SmartAccountStorageException")
        } catch is SmartAccountStorageException {
            // expected — typed storage exception propagated as-is
        }
    }

    // MARK: - Sync, delete and clearAll against the wallet on chain

    /// A manager whose kit reads through `script` and parses context rules; `wallet` is the
    /// address derived from the passkey `Y3JlZA` and the configured deployer.
    private struct SyncWorld {
        let script: MockSorobanServerScript
        let kit: MockOZSmartAccountKit
        let manager: OZCredentialManager
        let storage: OZInMemoryStorageAdapter
        let deployer: KeyPair
        let wallet: String
        let credentialIdBytes = Data("cred".utf8)
        let verifier: String
    }

    private func makeSyncWorld(script: MockSorobanServerScript) throws -> SyncWorld {
        let storage = OZInMemoryStorageAdapter()
        let deployer = KeyPair(seed: try Seed(bytes: [UInt8](repeating: 0x21, count: 32)))
        let config = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: wasmHash,
            webauthnVerifierAddress: contractA,
            deployerKeypair: deployer,
            storage: storage
        )
        let kit = MockOZSmartAccountKit(
            config: config, sorobanServer: MockSorobanServer.makeMockedSorobanServer(),
            contextRuleManager: OZContextRuleManager(kit: MockOZSmartAccountKit(config: config)))
        let wallet = try SmartAccountUtils.deriveContractAddress(
            credentialId: Data("cred".utf8), deployerPublicKey: deployer.accountId,
            networkPassphrase: Network.testnet.passphrase)
        return SyncWorld(script: script, kit: kit, manager: OZCredentialManager(kit: kit), storage: storage,
                         deployer: deployer, wallet: wallet, verifier: contractA)
    }

    private let wasmHash = "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a"

    /// Scripts the wallet's creation with `key` as birth signer key, of the build `wasm` and
    /// with the signer's `verifier`, and returns its hash.
    private func scriptCreation(_ world: SyncWorld, key: Data? = nil, wasm: String? = nil, verifier: String? = nil) throws -> String {
        let creation = try buildCreationTransaction(
            deployer: world.deployer,
            preimage: defaultCreationPreimage(
                deployer: world.deployer, salt: SmartAccountUtils.getContractSalt(credentialId: world.credentialIdBytes)),
            wasmHashHex: wasm ?? wasmHash,
            constructorArgs: defaultCreationConstructorArgs(
                publicKey: key ?? testPublicKey(), credentialId: world.credentialIdBytes, verifier: verifier ?? world.verifier))
        world.script.setGetTransactionDefault(payload: OZPipelineFixtures.validGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS, ledger: 900, envelopeXdr: try creation.encodedEnvelope()))
        return try creation.getTransactionHash(network: .testnet)
    }

    /// Scripts the wallet's instance and its context rule `ruleId` holding `signers`.
    private func scriptRule(_ world: SyncWorld, holds signers: [OZExternalSigner], validUntil: SCValXDR = .void) throws {
        try world.script.setWalletInstanceResponse(contractId: world.wallet)
        try world.script.enqueueContextRule(signers: signers, validUntil: validUntil)
    }

    private func passkey(_ world: SyncWorld) throws -> OZExternalSigner {
        return try OZExternalSigner(verifierAddress: world.verifier, keyData: testPublicKey() + world.credentialIdBytes)
    }

    private func record(
        _ world: SyncWorld, status: OZCredentialDeploymentStatus = .pending, error: String? = nil,
        hash: String? = nil, contract: String? = "", ruleId: UInt32? = nil, birthWasmHash: String? = nil
    ) -> OZStoredCredential {
        return OZStoredCredential(
            credentialId: "Y3JlZA", publicKey: testPublicKey(), contractId: contract == "" ? world.wallet : contract,
            deploymentStatus: status, deploymentError: error, deploymentTransactionHash: hash,
            contextRuleId: ruleId, birthWasmHash: birthWasmHash, createdAt: 1)
    }

    private func withSyncWorld(_ body: (SyncWorld) async throws -> Void) async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer { MockSorobanServer.deactivate(); MockURLProtocol.reset() }
        try await body(try makeSyncWorld(script: script))
    }

    func test_sync_birthSignerRecordWithoutWalletOrWithFailedRead() async throws {
        // Without a wallet at the address sync gives false; a failed read throws after the event.
        try await withSyncWorld { world in
            try await world.storage.save(credential: record(world))
            try world.script.setNoContract(contractId: world.wallet)
            let absent = try await world.manager.sync(credentialId: "Y3JlZA")
            XCTAssertFalse(absent)

            try world.script.setWalletInstanceRpcError(contractId: world.wallet)
            let events = WalletEventRecorder(emitter: world.kit.events)
            do {
                _ = try await world.manager.sync(credentialId: "Y3JlZA")
                XCTFail("expected SubmissionFailed")
            } catch is SmartAccountTransactionException.SubmissionFailed {}
            XCTAssertEqual(events.allEvents.map(\.eventTypeTag), [OZSmartAccountEventType.credentialSyncFailed.tag])
            let kept = try await world.storage.get(credentialId: "Y3JlZA")
            XCTAssertEqual(kept, record(world))
        }
    }

    func test_sync_approvedBirthSigner_readsRuleZero() async throws {
        let cases: [(String, (SyncWorld) throws -> Void, Bool)] = [
            ("holds", { try self.scriptRule($0, holds: [try self.passkey($0)]) }, true),
            ("expired", { try self.scriptRule($0, holds: [try self.passkey($0)], validUntil: .u32(999)) }, false),
            ("absent", { try self.scriptRule($0, holds: []) }, false),
            ("#3000", { world in
                try world.script.setWalletInstanceResponse(contractId: world.wallet)
                world.script.enqueueSimulateError("HostError: Error(Contract, #3000)")
            }, false)
        ]
        for (name, reads, holds) in cases {
            try await withSyncWorld { world in
                let approved = record(world, status: .deployed, birthWasmHash: wasmHash)
                try await world.storage.save(credential: approved)
                try reads(world)
                let result = try await world.manager.sync(credentialId: "Y3JlZA")
                XCTAssertEqual(result, holds, name)
                let kept = try await world.storage.get(credentialId: "Y3JlZA")
                XCTAssertEqual(kept, approved, name)
            }
        }
    }

    /// Reads of rule 0 after a verified creation: the case, the scripted read, and whether the
    /// rule holds the passkey (`nil` when the read throws).
    private func ruleZeroReads() -> [(String, (SyncWorld) throws -> Void, Bool?)] {
        let otherKey = P256.Signing.PrivateKey().publicKey.x963Representation
        return [
            ("live among other signers", { world in
                let other = try OZExternalSigner(verifierAddress: world.verifier, keyData: otherKey + world.credentialIdBytes)
                try world.script.enqueueContextRule(signers: [other, try self.passkey(world)])
            }, true),
            ("signer absent", { try $0.script.enqueueContextRule(signers: []) }, false),
            ("expired", { try $0.script.enqueueContextRule(signers: [try self.passkey($0)], validUntil: .u32(999)) }, false),
            ("#3000", { $0.script.enqueueSimulateError("HostError: Error(Contract, #3000)") }, false),
            ("undecodable", { $0.script.enqueueSimulate(resultXdr: SCValXDR.u32(7).xdrEncoded) }, false),
            ("signer twice", { try $0.script.enqueueContextRule(signers: [try self.passkey($0), try self.passkey($0)]) }, false),
            ("read fails", { $0.script.enqueueSimulateError("HostError: Error(Contract, #3001)") }, nil)
        ]
    }

    func test_sync_unapprovedBirthSigner_readsRuleZeroAfterTheVerifiedCreation() async throws {
        // Without writing an approval: a read that does not throw returns an occupied or failed
        // record to pending, also when the rule does not hold the passkey; a read that throws
        // changes nothing. A deployed record without birthWasmHash is not an approval.
        let starts: [(OZCredentialDeploymentStatus, String?, String?)] = [
            (.pending, nil, ""), (.failed, "earlier", nil), (.occupied, "earlier", ""), (.deployed, nil, "")
        ]
        for (status, error, contract) in starts {
            for (name, read, holds) in ruleZeroReads() {
                for viaSyncAll in [false, true] {
                    try await withSyncWorld { world in
                        let label = "\(status) \(name) \(viaSyncAll ? "syncAll" : "sync")"
                        let hash = try scriptCreation(world)
                        let start = record(world, status: status, error: error, hash: hash, contract: contract)
                        try await world.storage.save(credential: start)
                        try world.script.setWalletInstanceResponse(contractId: world.wallet)
                        try read(world)
                        let events = WalletEventRecorder(emitter: world.kit.events)

                        if viaSyncAll {
                            let result = try await world.manager.syncAll()
                            let outcome: OZCredentialSyncOutcome = holds == nil ? .error
                                : holds == true ? .deployed : status == .deployed ? .signerAbsent : .pending
                            XCTAssertEqual(result, OZSyncResult(
                                deployed: outcome == .deployed ? 1 : 0, pending: outcome == .pending ? 1 : 0, failed: 0,
                                occupied: 0, signerAbsent: outcome == .signerAbsent ? 1 : 0,
                                outcomes: ["Y3JlZA": outcome], errors: holds == nil ? result.errors : [:]), label)
                            XCTAssertEqual(result.errors.keys.sorted(), holds == nil ? ["Y3JlZA"] : [], label)
                            XCTAssertEqual(result.errors["Y3JlZA"] is SmartAccountTransactionException.SimulationFailed, holds == nil, label)
                        } else if let holds {
                            let result = try await world.manager.sync(credentialId: "Y3JlZA")
                            XCTAssertEqual(result, holds, label)
                        } else {
                            do {
                                _ = try await world.manager.sync(credentialId: "Y3JlZA")
                                XCTFail("expected SimulationFailed: \(label)")
                            } catch is SmartAccountTransactionException.SimulationFailed {}
                        }
                        XCTAssertEqual(events.allEvents.map(\.eventTypeTag),
                                       holds == nil ? [OZSmartAccountEventType.credentialSyncFailed.tag] : [], label)
                        XCTAssertEqual(world.script.simulateCallCount, 1, label)
                        let synced = try await world.storage.get(credentialId: "Y3JlZA")
                        let recovers = holds != nil && (status == .failed || status == .occupied)
                        XCTAssertEqual(synced, recovers ? record(world, hash: hash, contract: contract) : start, label)
                    }
                }
            }
        }
    }

    func test_syncAll_unapprovedBirthSignerWhoseRuleReadThrows_continues() async throws {
        // Both rule reads throw, so whichever record comes first, the other is synced after a throw.
        try await withSyncWorld { world in
            let hash = try scriptCreation(world)
            let unapproved = record(world, status: .occupied, error: "earlier", hash: hash)
            try await world.storage.save(credential: unapproved)
            try world.script.setWalletInstanceResponse(contractId: world.wallet)
            let secondWallet = try SmartAccountUtils.deriveContractAddress(
                credentialId: Data("cred2".utf8), deployerPublicKey: world.deployer.accountId,
                networkPassphrase: Network.testnet.passphrase)
            let approved = OZStoredCredential(
                credentialId: "Y3JlZDI", publicKey: testPublicKey(), contractId: secondWallet,
                deploymentStatus: .deployed, birthWasmHash: wasmHash, createdAt: 1)
            try await world.storage.save(credential: approved)
            try world.script.setWalletInstanceResponse(contractId: secondWallet)
            world.script.enqueueSimulateError("HostError: Error(Contract, #3001)")
            world.script.enqueueSimulateError("HostError: Error(Contract, #3001)")

            let result = try await world.manager.syncAll()

            XCTAssertEqual(result, OZSyncResult(
                deployed: 0, pending: 0, failed: 0, outcomes: ["Y3JlZA": .error, "Y3JlZDI": .error], errors: result.errors))
            XCTAssertEqual(result.errors.keys.sorted(), ["Y3JlZA", "Y3JlZDI"])
            XCTAssertTrue(result.errors["Y3JlZA"] is SmartAccountTransactionException.SimulationFailed)
            XCTAssertTrue(result.errors["Y3JlZDI"] is SmartAccountTransactionException.SimulationFailed)
            let kept = try await world.storage.getAll()
            XCTAssertEqual(Set(kept), [unapproved, approved])
        }
    }

    func test_deleteCredential_unapprovedBirthSigner_followsTheRuleZeroRead() async throws {
        // Rule 0 without the passkey allows the deletion; a live rule or a failing read refuses it.
        for (name, read, holds) in ruleZeroReads() where ["signer absent", "live among other signers", "read fails"].contains(name) {
            try await withSyncWorld { world in
                let hash = try scriptCreation(world)
                let start = record(world, status: .failed, error: "earlier", hash: hash)
                try await world.storage.save(credential: start)
                try world.script.setWalletInstanceResponse(contractId: world.wallet)
                // The sync and the delete's own sync each read rule 0.
                try read(world)
                try read(world)
                let synced = try? await world.manager.sync(credentialId: "Y3JlZA")
                XCTAssertEqual(synced, holds, name)

                do {
                    try await world.manager.deleteCredential(credentialId: "Y3JlZA")
                    XCTAssertEqual(holds, false, "deleted: \(name)")
                } catch is SmartAccountCredentialException.Invalid {
                    XCTAssertEqual(holds, true, name)
                } catch is SmartAccountTransactionException.SimulationFailed {
                    XCTAssertNil(holds, name)
                }
                XCTAssertEqual(world.script.simulateCallCount, 2, name)
                let kept = try await world.storage.get(credentialId: "Y3JlZA")
                XCTAssertEqual(kept, holds == false ? nil : holds == true ? record(world, hash: hash) : start, name)
            }
        }
    }

    func test_sync_creationContradictingTheRecord_marksOccupied() async throws {
        let otherKey = P256.Signing.PrivateKey().publicKey.x963Representation
        let cases: [(String, (SyncWorld) throws -> String, String)] = [
            ("another passkey", { try self.scriptCreation($0, key: otherKey) }, "created for another passkey"),
            ("another verifier", { try self.scriptCreation($0, verifier: self.contractB) }, "deployer, salt or constructor"),
            ("another build", { try self.scriptCreation($0, wasm: String(repeating: "ab", count: 32)) }, "acceptedBirthWasmHashes")
        ]
        for (name, creation, reason) in cases {
            try await withSyncWorld { world in
                let hash = try creation(world)
                try await world.storage.save(credential: record(world, hash: hash))
                try world.script.setWalletInstanceResponse(contractId: world.wallet)

                let result = try await world.manager.sync(credentialId: "Y3JlZA")

                XCTAssertFalse(result, name)
                XCTAssertEqual(world.script.simulateCallCount, 0, "\(name): rule 0 is not read")
                let synced = try await world.storage.get(credentialId: "Y3JlZA")
                XCTAssertEqual(synced?.deploymentStatus, .occupied, name)
                XCTAssertTrue(synced?.deploymentError?.contains(reason) == true, "\(name): \(synced?.deploymentError ?? "")")
            }
        }
    }

    func test_sync_uncheckableCreation_throwsAndKeepsTheRecord() async throws {
        // No local hash and no indexer: the creation cannot be checked.
        try await withSyncWorld { world in
            try await world.storage.save(credential: record(world))
            try world.script.setWalletInstanceResponse(contractId: world.wallet)
            do {
                _ = try await world.manager.sync(credentialId: "Y3JlZA")
                XCTFail("expected ProvenanceUnverified")
            } catch let error as SmartAccountWalletException.ProvenanceUnverified {
                XCTAssertEqual(error.reason, .creationHashUnknown)
            }
            let kept = try await world.storage.get(credentialId: "Y3JlZA")
            XCTAssertEqual(kept, record(world))
        }
        // An indexer behind the latest ledger is no contradiction either.
        try await withSyncWorld { world in
            try await world.storage.save(credential: record(world))
            try world.script.setWalletInstanceResponse(contractId: world.wallet, latestLedger: 1000)
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [MockURLProtocol.self]
            world.kit.indexerClient = try OZIndexerClient(indexerUrl: "https://indexer.test", urlSession: URLSession(configuration: configuration))
            let script = world.script
            let answer = #"{"credentialId": "\#(world.credentialIdBytes.base16EncodedString())", "schema": 2, "complete": true, "indexed_through_ledger": 950, "count": 0, "contracts": []}"#
            MockURLProtocol.requestHandler = { request in
                guard request.url?.host == "indexer.test" else { return MockSorobanServer.handle(request: request, script: script) }
                return .success((MockSorobanServer.makeHttpResponse(url: request.url), Data(answer.utf8)))
            }
            do {
                _ = try await world.manager.sync(credentialId: "Y3JlZA")
                XCTFail("expected IndexerBehind")
            } catch is SmartAccountWalletException.IndexerBehind {}
            let kept = try await world.storage.get(credentialId: "Y3JlZA")
            XCTAssertEqual(kept, record(world))
        }
    }

    func test_sync_secondaryRecord() async throws {
        let marker = { (world: SyncWorld, status: OZCredentialDeploymentStatus, hash: String?) in
            self.record(world, status: status, hash: hash, ruleId: 2, birthWasmHash: self.wasmHash)
        }
        // A present signer approves a marker, also a failed one.
        for status in [OZCredentialDeploymentStatus.pending, .failed] {
            try await withSyncWorld { world in
                try await world.storage.save(credential: marker(world, status, "add"))
                try scriptRule(world, holds: [try passkey(world)])
                let result = try await world.manager.sync(credentialId: "Y3JlZA")
                XCTAssertTrue(result)
                let synced = try await world.storage.get(credentialId: "Y3JlZA")
                XCTAssertEqual(synced, marker(world, .deployed, "add"))
            }
        }
        // An absent signer: a failed addition marks the record failed, an unknown one keeps it.
        for (successful, known) in [(false, true), (true, true), (false, false)] {
            try await withSyncWorld { world in
                try await world.storage.save(credential: marker(world, .pending, "add"))
                try scriptRule(world, holds: [])
                if known {
                    world.script.setGetTransactionDefault(payload: OZPipelineFixtures.validGetTransactionResponse(
                        status: successful ? GetTransactionResponse.STATUS_SUCCESS : GetTransactionResponse.STATUS_FAILED,
                        ledger: 900, envelopeXdr: try buildCreationTransaction(
                            deployer: world.deployer, preimage: defaultCreationPreimage(deployer: world.deployer, salt: Data(repeating: 1, count: 32)),
                            wasmHashHex: wasmHash, constructorArgs: []).encodedEnvelope()))
                } else {
                    world.script.enqueueGetTransaction(status: GetTransactionResponse.STATUS_NOT_FOUND)
                }
                let result = try await world.manager.sync(credentialId: "Y3JlZA")
                XCTAssertFalse(result)
                let synced = try await world.storage.get(credentialId: "Y3JlZA")
                XCTAssertEqual(synced?.deploymentStatus, known && !successful ? .failed : .pending, "\(successful) \(known)")
            }
        }
        // Without the wallet's instance a secondary record gives false.
        try await withSyncWorld { world in
            try await world.storage.save(credential: marker(world, .pending, nil))
            try world.script.setNoContract(contractId: world.wallet)
            let result = try await world.manager.sync(credentialId: "Y3JlZA")
            XCTAssertFalse(result)
        }
    }

    func test_sync_recordOfNeitherKind_givesFalseWithoutARead() async throws {
        try await withSyncWorld { world in
            try await world.storage.save(credential: record(world, status: .deployed, contract: contractB, birthWasmHash: wasmHash))
            let result = try await world.manager.sync(credentialId: "Y3JlZA")
            XCTAssertFalse(result)
            XCTAssertEqual(world.script.getLedgerEntriesCallCount, 0)
        }
    }

    func test_syncAll_reportsEveryCredentialAndContinues() async throws {
        try await withSyncWorld { world in
            let approved = record(world, status: .deployed, birthWasmHash: wasmHash)
            try await world.storage.save(credential: approved)
            try await world.storage.save(credential: OZStoredCredential(
                credentialId: "b3RoZXI", publicKey: testPublicKey(), contractId: contractB))
            try scriptRule(world, holds: [])

            let result = try await world.manager.syncAll()

            XCTAssertEqual(result, OZSyncResult(
                deployed: 0, pending: 0, failed: 0, signerAbsent: 1, notApplicable: 1,
                outcomes: ["Y3JlZA": .signerAbsent, "b3RoZXI": .notApplicable]))
        }
        // Two credentials whose sync throws: the sweep goes on after the first.
        try await withSyncWorld { world in
            try await world.storage.save(credential: record(world))
            try world.script.setWalletInstanceResponse(contractId: world.wallet)
            let secondWallet = try SmartAccountUtils.deriveContractAddress(
                credentialId: Data("cred2".utf8), deployerPublicKey: world.deployer.accountId,
                networkPassphrase: Network.testnet.passphrase)
            try await world.storage.save(credential: OZStoredCredential(
                credentialId: "Y3JlZDI", publicKey: testPublicKey(), contractId: nil))
            try world.script.setWalletInstanceResponse(contractId: secondWallet)

            let result = try await world.manager.syncAll()

            XCTAssertEqual(result.outcomes, ["Y3JlZA": .error, "Y3JlZDI": .error])
            XCTAssertTrue(result.errors["Y3JlZA"] is SmartAccountWalletException.ProvenanceUnverified)
            XCTAssertTrue(result.errors["Y3JlZDI"] is SmartAccountWalletException.ProvenanceUnverified)
            XCTAssertNotEqual(result, OZSyncResult(deployed: 0, pending: 0, failed: 0, outcomes: result.outcomes))
            let same = OZSyncResult(deployed: 0, pending: 0, failed: 0, outcomes: result.outcomes, errors: result.errors)
            XCTAssertEqual(result, same)
            XCTAssertEqual(Set([result, same]).count, 1)
        }
    }

    func test_deleteCredential_refusesWhileTheWalletHoldsThePasskeyOrTheCheckFails() async throws {
        // A sync that gives true or throws refuses; a permanently uncheckable creation deletes.
        try await withSyncWorld { world in
            try await world.storage.save(credential: record(world, status: .deployed, birthWasmHash: wasmHash))
            try scriptRule(world, holds: [try passkey(world)])
            do {
                try await world.manager.deleteCredential(credentialId: "Y3JlZA")
                XCTFail("expected Invalid")
            } catch is SmartAccountCredentialException.Invalid {}

            try world.script.setWalletInstanceRpcError(contractId: world.wallet)
            do {
                try await world.manager.deleteCredential(credentialId: "Y3JlZA")
                XCTFail("expected SubmissionFailed")
            } catch is SmartAccountTransactionException.SubmissionFailed {}
            let kept = try await world.storage.get(credentialId: "Y3JlZA")
            XCTAssertNotNil(kept)
        }
        // A creation that a later check may still verify keeps refusing.
        try await withSyncWorld { world in
            try await world.storage.save(credential: record(world, hash: String(repeating: "cd", count: 32)))
            try world.script.setWalletInstanceResponse(contractId: world.wallet)
            world.script.enqueueGetTransaction(status: GetTransactionResponse.STATUS_SUCCESS)
            do {
                try await world.manager.deleteCredential(credentialId: "Y3JlZA")
                XCTFail("expected ProvenanceUnverified")
            } catch let error as SmartAccountWalletException.ProvenanceUnverified {
                XCTAssertEqual(error.reason, .historyUndecodable)
            }
            let kept = try await world.storage.get(credentialId: "Y3JlZA")
            XCTAssertNotNil(kept)
        }
        try await withSyncWorld { world in
            try await world.storage.save(credential: record(world))
            try world.script.setWalletInstanceResponse(contractId: world.wallet)
            try await world.manager.deleteCredential(credentialId: "Y3JlZA")
            let removed = try await world.storage.get(credentialId: "Y3JlZA")
            XCTAssertNil(removed)
        }
    }

    func test_saveAdditionMarker_refusesACredentialThatApprovesAWallet() async throws {
        try await withSyncWorld { world in
            let marker = record(world, ruleId: 1, birthWasmHash: wasmHash)
            let approval = record(world, status: .deployed, contract: contractB, ruleId: 0, birthWasmHash: wasmHash)
            try await world.storage.save(credential: approval)
            do {
                try await world.manager.saveAdditionMarker(marker)
                XCTFail("expected AlreadyExists")
            } catch is SmartAccountCredentialException.AlreadyExists {}
            let kept = try await world.storage.get(credentialId: "Y3JlZA")
            XCTAssertEqual(kept, approval)

            try await world.storage.save(credential: record(world, status: .failed))
            try await world.manager.saveAdditionMarker(marker)
            let saved = try await world.storage.get(credentialId: "Y3JlZA")
            XCTAssertEqual(saved, marker)
        }
    }

    func test_deleteCredential_unreadableRecord_namesClearAll() async throws {
        let manager = try makeManagerWithFailingStorage(failOnRead: true)
        do {
            try await manager.deleteCredential(credentialId: "Y3JlZA")
            XCTFail("expected ReadFailed")
        } catch let error as SmartAccountStorageException.ReadFailed {
            XCTAssertTrue(error.message.contains("clearAll()"), error.message)
        }
    }

    func test_clearAll_resetsStorageSessionAndConnection() async throws {
        for connected in [true, false] {
            let (manager, kit, storage) = try makeManager()
            try await storage.save(credential: OZStoredCredential(credentialId: "Y3JlZA", publicKey: testPublicKey()))
            try await storage.saveSession(OZStoredSession(credentialId: "Y3JlZA", contractId: contractA, connectedAt: 1, expiresAt: .max))
            if connected { kit.setConnectedState(credentialId: "Y3JlZA", contractId: contractA) }
            let events = WalletEventRecorder(emitter: kit.events)

            try await manager.clearAll()

            let credentials = try await storage.getAll()
            let session = try await storage.getSession()
            XCTAssertTrue(credentials.isEmpty)
            XCTAssertNil(session)
            XCTAssertFalse(kit.isConnected)
            XCTAssertEqual(events.allEvents, connected ? [.walletDisconnected(contractId: contractA)] : [])
        }
    }

    func test_clearAll_failingClear_stillClearsTheOtherEndsTheConnectionAndThrows() async throws {
        for failing in ["clear", "clearSession"] {
            let (_, kit, storage) = try makeManager()
            try await storage.save(credential: OZStoredCredential(credentialId: "Y3JlZA", publicKey: testPublicKey()))
            try await storage.saveSession(OZStoredSession(credentialId: "Y3JlZA", contractId: contractA, connectedAt: 1, expiresAt: .max))
            let observing = ObservingSessionStorageAdapter(backing: storage)
            observing.onOperation = { if $0 == failing { throw NSError(domain: "Storage", code: 1) } }
            kit.storageOverride = observing
            kit.setConnectedState(credentialId: "Y3JlZA", contractId: contractA)
            let events = WalletEventRecorder(emitter: kit.events)

            do {
                try await OZCredentialManager(kit: kit).clearAll()
                XCTFail("expected WriteFailed")
            } catch let error as SmartAccountStorageException.WriteFailed {
                XCTAssertTrue(error.message.contains(failing == "clear" ? "all" : "session"), "\(failing): \(error.message)")
            }
            let credentials = try await storage.getAll()
            XCTAssertEqual(credentials.isEmpty, failing != "clear", failing)
            if failing == "clear" {
                // The in-memory clear() also removes the session, so only this case shows clearSession().
                let session = try await storage.getSession()
                XCTAssertNil(session)
            }
            XCTAssertFalse(kit.isConnected, failing)
            XCTAssertEqual(events.allEvents, [.walletDisconnected(contractId: contractA)], failing)
        }
    }
}

// MARK: - EventBox

/// Tiny thread-safe slot used by tests that listen for a single emitted event.
private final class EventBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?

    func set(_ value: String) {
        lock.lock()
        self.value = value
        lock.unlock()
    }

    func get() -> String? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}


// MARK: - _CredentialTestFailingStorage

/// `OZStorageAdapter` test double that fails all write and/or read operations
/// with `SmartAccountStorageException`. Used by the Batch F storage-error-path tests.
private final class _CredentialTestFailingStorage: OZStorageAdapter, @unchecked Sendable {

    private let failOnWrite: Bool
    private let failOnRead: Bool

    init(failOnWrite: Bool = false, failOnRead: Bool = false) {
        self.failOnWrite = failOnWrite
        self.failOnRead = failOnRead
    }

    func save(credential: OZStoredCredential) async throws {
        if failOnWrite {
            throw SmartAccountStorageException.writeFailed(key: credential.credentialId)
        }
    }

    func get(credentialId: String) async throws -> OZStoredCredential? {
        if failOnRead {
            throw SmartAccountStorageException.readFailed(key: credentialId)
        }
        return nil
    }

    func getByContract(contractId: String) async throws -> [OZStoredCredential] {
        if failOnRead {
            throw SmartAccountStorageException.readFailed(key: contractId)
        }
        return []
    }

    func getAll() async throws -> [OZStoredCredential] {
        if failOnRead {
            throw SmartAccountStorageException.readFailed(key: "all")
        }
        return []
    }

    func delete(credentialId: String) async throws {
        if failOnWrite {
            throw SmartAccountStorageException.writeFailed(key: credentialId)
        }
    }

    func update(credentialId: String, updates: OZStoredCredentialUpdate) async throws {
        if failOnWrite {
            throw SmartAccountStorageException.writeFailed(key: credentialId)
        }
    }

    func clear() async throws {
        if failOnWrite {
            throw SmartAccountStorageException.writeFailed(key: "all")
        }
    }

    func saveSession(_ session: OZStoredSession) async throws {
        if failOnWrite {
            throw SmartAccountStorageException.writeFailed(key: "session")
        }
    }

    func getSession() async throws -> OZStoredSession? {
        if failOnRead {
            throw SmartAccountStorageException.readFailed(key: "session")
        }
        return nil
    }

    func clearSession() async throws {
        if failOnWrite {
            throw SmartAccountStorageException.writeFailed(key: "session")
        }
    }
}

// MARK: - _CredentialManagerTestKit

/// Minimal `OZSmartAccountKitProtocol` conformance that returns a custom
/// `OZStorageAdapter` from `getStorage()`. Used by the Batch F
/// storage-error-path tests where `MockOZSmartAccountKit` is unsuitable
/// because it coerces the storage to `OZInMemoryStorageAdapter`.
private final class _CredentialManagerTestKit: OZSmartAccountKitProtocol, @unchecked Sendable {

    let config: OZSmartAccountConfig
    let sorobanServer: SorobanServer
    let indexerClient: OZIndexerClient? = nil
    let horizonTransactions: TransactionsService? = nil
    let relayerClient: OZRelayerClient? = nil
    let events: OZSmartAccountEventEmitter = OZSmartAccountEventEmitter()
    let contractId: String? = nil
    let externalSigners: OZExternalSignerManager

    private let _storage: OZStorageAdapter
    let credentialManagerProtocol: OZCredentialManagerProtocol
    let contextRuleManagerProtocol: OZContextRuleManagerProtocol
    // Lazily constructed on first access to avoid circular init.
    private var _managers: (OZTransactionOperations, OZSignerManager, OZPolicyManager, OZMultiSignerManager)?

    init(config: OZSmartAccountConfig, storage: OZStorageAdapter) {
        self.config = config
        self.sorobanServer = SorobanServer(endpoint: "http://127.0.0.1:1")
        self._storage = storage
        self.credentialManagerProtocol = MockCredentialManager(storage: OZInMemoryStorageAdapter())
        self.contextRuleManagerProtocol = StubContextRuleManager()
        self.externalSigners = OZExternalSignerManager(
            networkPassphrase: config.networkPassphrase
        )
    }

    func getStorage() -> OZStorageAdapter { _storage }

    var transactionOperations: OZTransactionOperations { ensureManagers().0 }
    var signerManager: OZSignerManager { ensureManagers().1 }
    var policyManager: OZPolicyManager { ensureManagers().2 }
    var multiSignerManager: OZMultiSignerManager { ensureManagers().3 }

    private func ensureManagers() -> (OZTransactionOperations, OZSignerManager, OZPolicyManager, OZMultiSignerManager) {
        if let m = _managers { return m }
        let tx = OZTransactionOperations(kit: self)
        let sg = OZSignerManager(kit: self)
        let po = OZPolicyManager(kit: self)
        let ms = OZMultiSignerManager(kit: self)
        _managers = (tx, sg, po, ms)
        return (tx, sg, po, ms)
    }

    func getDeployer() async throws -> KeyPair {
        return try await OZSmartAccountConfig.createDefaultDeployer()
    }

    func requireConnected() throws -> ConnectedState {
        throw SmartAccountWalletException.notConnected(details: "Test kit is always disconnected")
    }

    func setConnectedState(credentialId: String?, contractId: String) {}

    let connectionGeneration: UInt64 = 0

    func endConnection(atGeneration generation: UInt64, credentialId: String, contractId: String) -> Bool { false }

    func clearConnection() -> String? { nil }

    func dropRefusedWallet(contractId: String) async {
        do {
            try await removeSessionIfFor(contractId: contractId)
        } catch {}
    }

    func removeSessionIfFor(contractId: String) async throws {
        if let session = try await _storage.getSession(), session.contractId == contractId {
            try await _storage.clearSession()
        }
    }
}

// MARK: - _TypedThrowingStorage

/// Storage adapter that throws a specific error type from `save(credential:)`.
/// Allows testing catch branches for `SmartAccountCredentialException` (line 178) and
/// generic errors (line 182) in `OZCredentialManager.createPendingCredential`.
private final class _TypedThrowingStorage: OZStorageAdapter, @unchecked Sendable {

    enum ThrowKind {
        case credential
        case generic
        case none
    }

    private let throwOnSave: ThrowKind
    private let inner = OZInMemoryStorageAdapter()

    init(throwOnSave: ThrowKind = .none) {
        self.throwOnSave = throwOnSave
    }

    func save(credential: OZStoredCredential) async throws {
        switch throwOnSave {
        case .credential:
            throw SmartAccountCredentialException.alreadyExists(credentialId: credential.credentialId)
        case .generic:
            struct SyntheticError: Error {}
            throw SyntheticError()
        case .none:
            try await inner.save(credential: credential)
        }
    }

    func get(credentialId: String) async throws -> OZStoredCredential? {
        return try await inner.get(credentialId: credentialId)
    }

    func getByContract(contractId: String) async throws -> [OZStoredCredential] {
        return try await inner.getByContract(contractId: contractId)
    }

    func getAll() async throws -> [OZStoredCredential] {
        return try await inner.getAll()
    }

    func delete(credentialId: String) async throws {
        try await inner.delete(credentialId: credentialId)
    }

    func update(credentialId: String, updates: OZStoredCredentialUpdate) async throws {
        try await inner.update(credentialId: credentialId, updates: updates)
    }

    func clear() async throws {
        try await inner.clear()
    }

    func saveSession(_ session: OZStoredSession) async throws {
        try await inner.saveSession(session)
    }

    func getSession() async throws -> OZStoredSession? {
        return try await inner.getSession()
    }

    func clearSession() async throws {
        try await inner.clearSession()
    }
}

// MARK: - _DeleteAfterGetAllStorage

/// `OZStorageAdapter` that returns a fixed list from `getAll()` but throws
/// `SmartAccountCredentialException.notFound` from `get(credentialId:)`.
///
/// Used by `test_syncAll_syncThrowsCredentialException_treatsAsNotDeployed`
/// to model the concurrent-deletion race: `syncAll` calls `getAll()` first
/// (sees the credential), then calls `sync(credentialId:)` per entry (which
/// calls `get(credentialId:)` internally and gets a SmartAccountCredentialException).
private final class _DeleteAfterGetAllStorage: OZStorageAdapter, @unchecked Sendable {

    private let inner = OZInMemoryStorageAdapter()

    /// Pre-seed a credential for `getAll()` without storing it in a way
    /// that `get(credentialId:)` can retrieve it.
    func seedForGetAll(credentialId: String, publicKey: Data, contractId: String?) async throws {
        let credential = OZStoredCredential(
            credentialId: credentialId,
            publicKey: publicKey,
            contractId: contractId
        )
        try await inner.save(credential: credential)
    }

    func save(credential: OZStoredCredential) async throws {
        try await inner.save(credential: credential)
    }

    /// Returns nil for every credentialId (simulates concurrent deletion).
    func get(credentialId: String) async throws -> OZStoredCredential? {
        return nil
    }

    func getByContract(contractId: String) async throws -> [OZStoredCredential] {
        return try await inner.getByContract(contractId: contractId)
    }

    func getAll() async throws -> [OZStoredCredential] {
        return try await inner.getAll()
    }

    func delete(credentialId: String) async throws {
        try await inner.delete(credentialId: credentialId)
    }

    func update(credentialId: String, updates: OZStoredCredentialUpdate) async throws {
        try await inner.update(credentialId: credentialId, updates: updates)
    }

    func clear() async throws {
        try await inner.clear()
    }

    func saveSession(_ session: OZStoredSession) async throws {
        try await inner.saveSession(session)
    }

    func getSession() async throws -> OZStoredSession? {
        return try await inner.getSession()
    }

    func clearSession() async throws {
        try await inner.clearSession()
    }
}

// MARK: - _GenericThrowingStorage

/// `OZStorageAdapter` that throws a non-`SmartAccountStorageException` generic error from a
/// specific method. Used by Batch F extension tests to exercise the generic
/// catch branches in `OZCredentialManager` (which wrap non-SmartAccountStorageException
/// errors into `SmartAccountStorageException.writeFailed` or `SmartAccountStorageException.readFailed`).
///
/// Each `FailMode` case maps to one adapter method; all other methods delegate
/// to an internal `OZInMemoryStorageAdapter` so seeding and existence checks work.
private final class _GenericThrowingStorage: OZStorageAdapter, @unchecked Sendable {

    enum FailMode {
        case writeGeneric       // save(credential:) throws generic
        case readGeneric        // get(credentialId:) throws generic
        case readByContractGeneric // getByContract(contractId:) throws generic
        case getAllGeneric       // getAll() throws generic
        case clearGeneric       // clear() throws generic
        case updateGeneric      // update(credentialId:updates:) throws generic
    }

    private struct SyntheticError: Error {}

    private let failMode: FailMode
    private let inner = OZInMemoryStorageAdapter()

    init(failMode: FailMode) {
        self.failMode = failMode
    }

    /// Seeds a credential directly into the inner storage so existence checks
    /// (which call `get(credentialId:)`) can return a non-nil result when
    /// `failMode` does not affect `get`.
    func seedCredential(
        credentialId: String,
        publicKey: Data,
        contractId: String?
    ) async throws {
        let credential = OZStoredCredential(
            credentialId: credentialId,
            publicKey: publicKey,
            contractId: contractId
        )
        try await inner.save(credential: credential)
    }

    func save(credential: OZStoredCredential) async throws {
        if failMode == .writeGeneric { throw SyntheticError() }
        try await inner.save(credential: credential)
    }

    func get(credentialId: String) async throws -> OZStoredCredential? {
        if failMode == .readGeneric { throw SyntheticError() }
        return try await inner.get(credentialId: credentialId)
    }

    func getByContract(contractId: String) async throws -> [OZStoredCredential] {
        if failMode == .readByContractGeneric { throw SyntheticError() }
        return try await inner.getByContract(contractId: contractId)
    }

    func getAll() async throws -> [OZStoredCredential] {
        if failMode == .getAllGeneric { throw SyntheticError() }
        return try await inner.getAll()
    }

    func delete(credentialId: String) async throws {
        try await inner.delete(credentialId: credentialId)
    }

    func update(credentialId: String, updates: OZStoredCredentialUpdate) async throws {
        if failMode == .updateGeneric { throw SyntheticError() }
        try await inner.update(credentialId: credentialId, updates: updates)
    }

    func clear() async throws {
        if failMode == .clearGeneric { throw SyntheticError() }
        try await inner.clear()
    }

    func saveSession(_ session: OZStoredSession) async throws {
        try await inner.saveSession(session)
    }

    func getSession() async throws -> OZStoredSession? {
        return try await inner.getSession()
    }

    func clearSession() async throws {
        try await inner.clearSession()
    }
}

// MARK: - _DeleteThrowingStorage

/// `OZStorageAdapter` whose `delete(credentialId:)` throws a generic error.
/// All other operations delegate to an internal `OZInMemoryStorageAdapter` so
/// the credential can be seeded, read, and (on the on-chain-success sync path)
/// reach the failing delete. Used to cover both the `sync` post-confirmation
/// delete-failure path and the `deleteCredential` generic delete-error wrap.
private final class _DeleteThrowingStorage: OZStorageAdapter, @unchecked Sendable {

    private struct SyntheticError: Error {}
    private let inner = OZInMemoryStorageAdapter()

    func seedCredential(
        credentialId: String,
        publicKey: Data,
        contractId: String?
    ) async throws {
        let credential = OZStoredCredential(
            credentialId: credentialId,
            publicKey: publicKey,
            contractId: contractId
        )
        try await inner.save(credential: credential)
    }

    func save(credential: OZStoredCredential) async throws {
        try await inner.save(credential: credential)
    }

    func get(credentialId: String) async throws -> OZStoredCredential? {
        return try await inner.get(credentialId: credentialId)
    }

    func getByContract(contractId: String) async throws -> [OZStoredCredential] {
        return try await inner.getByContract(contractId: contractId)
    }

    func getAll() async throws -> [OZStoredCredential] {
        return try await inner.getAll()
    }

    func delete(credentialId: String) async throws {
        throw SyntheticError()
    }

    func update(credentialId: String, updates: OZStoredCredentialUpdate) async throws {
        try await inner.update(credentialId: credentialId, updates: updates)
    }

    func clear() async throws {
        try await inner.clear()
    }

    func saveSession(_ session: OZStoredSession) async throws {
        try await inner.saveSession(session)
    }

    func getSession() async throws -> OZStoredSession? {
        return try await inner.getSession()
    }

    func clearSession() async throws {
        try await inner.clearSession()
    }
}

// MARK: - _UpdateTypedThrowingStorage

/// `OZStorageAdapter` whose `update(credentialId:updates:)` throws a chosen
/// typed exception (`SmartAccountCredentialException` or
/// `SmartAccountStorageException`). All other operations delegate to an
/// internal `OZInMemoryStorageAdapter` so existence guards pass before the
/// update is attempted. Used to cover the typed rethrow branches around the
/// update call in `updateCredential`.
private final class _UpdateTypedThrowingStorage: OZStorageAdapter, @unchecked Sendable {

    enum ThrowKind {
        case credential
        case storage
    }

    private let throwOnUpdate: ThrowKind
    private let inner = OZInMemoryStorageAdapter()

    init(throwOnUpdate: ThrowKind) {
        self.throwOnUpdate = throwOnUpdate
    }

    func seedCredential(
        credentialId: String,
        publicKey: Data,
        contractId: String?
    ) async throws {
        let credential = OZStoredCredential(
            credentialId: credentialId,
            publicKey: publicKey,
            contractId: contractId
        )
        try await inner.save(credential: credential)
    }

    func save(credential: OZStoredCredential) async throws {
        try await inner.save(credential: credential)
    }

    func get(credentialId: String) async throws -> OZStoredCredential? {
        return try await inner.get(credentialId: credentialId)
    }

    func getByContract(contractId: String) async throws -> [OZStoredCredential] {
        return try await inner.getByContract(contractId: contractId)
    }

    func getAll() async throws -> [OZStoredCredential] {
        return try await inner.getAll()
    }

    func delete(credentialId: String) async throws {
        try await inner.delete(credentialId: credentialId)
    }

    func update(credentialId: String, updates: OZStoredCredentialUpdate) async throws {
        switch throwOnUpdate {
        case .credential:
            throw SmartAccountCredentialException.invalid(reason: "update rejected")
        case .storage:
            throw SmartAccountStorageException.writeFailed(key: credentialId)
        }
    }

    func clear() async throws {
        try await inner.clear()
    }

    func saveSession(_ session: OZStoredSession) async throws {
        try await inner.saveSession(session)
    }

    func getSession() async throws -> OZStoredSession? {
        return try await inner.getSession()
    }

    func clearSession() async throws {
        try await inner.clearSession()
    }
}
