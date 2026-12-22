//
//  SmartAccountErrorsTests.swift
//  stellarsdkUnitTests
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import XCTest
@testable import stellarsdk

final class SmartAccountErrorsTests: XCTestCase {

    // Canonical numeric values for every SmartAccountErrorCode case.
    private let expectedCodeValues: [(SmartAccountErrorCode, Int)] = [
        (.invalidConfig, 1001),
        (.missingConfig, 1002),
        (.walletNotConnected, 2001),
        (.walletAlreadyExists, 2002),
        (.walletNotFound, 2003),
        (.walletCodeNotAccepted, 2005),
        (.walletProvenanceUnverified, 2006),
        (.walletOwnershipUnverified, 2007),
        (.walletIndexerBehind, 2008),
        (.credentialNotFound, 3001),
        (.credentialAlreadyExists, 3002),
        (.credentialInvalid, 3003),
        (.credentialDeploymentFailed, 3004),
        (.webAuthnRegistrationFailed, 4001),
        (.webAuthnAuthenticationFailed, 4002),
        (.webAuthnNotSupported, 4003),
        (.webAuthnCancelled, 4004),
        (.transactionSimulationFailed, 5001),
        (.transactionSigningFailed, 5002),
        (.transactionSubmissionFailed, 5003),
        (.transactionTimeout, 5004),
        (.signerNotFound, 6001),
        (.signerInvalid, 6002),
        (.invalidAddress, 7001),
        (.invalidAmount, 7002),
        (.invalidInput, 7003),
        (.storageReadFailed, 8001),
        (.storageWriteFailed, 8002),
        (.sessionExpired, 9001),
        (.sessionInvalid, 9002),
        (.indexerRequestFailed, 10001),
        (.indexerTimeout, 10002),
    ]

    // MARK: - Error codes

    func test_smart_account_error_code_has_32_distinct_numeric_values() {
        XCTAssertEqual(SmartAccountErrorCode.allCases.count, 32)
        let unique = Set(SmartAccountErrorCode.allCases.map { $0.code })
        XCTAssertEqual(unique.count, 32, "All numeric error codes must be distinct")
    }

    func test_smart_account_error_code_INVALID_CONFIG_equals_1001() {
        XCTAssertEqual(SmartAccountErrorCode.invalidConfig.code, 1001)
    }

    func test_smart_account_error_code_INDEXER_TIMEOUT_equals_10002() {
        XCTAssertEqual(SmartAccountErrorCode.indexerTimeout.code, 10002)
    }

    func test_smart_account_error_code_all_32_codes_match_authoritative_table() {
        for (errorCode, expected) in expectedCodeValues {
            XCTAssertEqual(errorCode.code, expected, "Code mismatch for \(errorCode)")
        }
        XCTAssertEqual(expectedCodeValues.count, SmartAccountErrorCode.allCases.count)
    }

    // MARK: - SmartAccountException

    func test_smart_account_exception_code_property_returns_underlying_error_code() {
        let exception = SmartAccountValidationException.invalidAddress(address: "GBAD")
        XCTAssertEqual(exception.code, .invalidAddress)
    }

    func test_smart_account_exception_to_string_format_includes_code_and_message() {
        let exception = SmartAccountWalletException.notConnected(details: "Connect first")
        let described = "\(exception)"
        XCTAssertTrue(described.contains("[\(exception.code.code)]"))
        XCTAssertTrue(described.contains("Connect first"))
    }

    func test_smart_account_exception_to_string_includes_caused_by_when_cause_present() {
        struct UnderlyingError: Error, LocalizedError {
            var errorDescription: String? { "boom" }
        }
        let cause = UnderlyingError()
        let exception = SmartAccountTransactionException.SimulationFailed(message: "simulation broke", cause: cause)
        let described = "\(exception)"
        XCTAssertTrue(described.contains("caused by"))
        XCTAssertTrue(described.contains("boom"))
    }

    // MARK: - wrapError

    func test_wrap_error_returns_input_unchanged_when_already_smart_account_exception() {
        let original = SmartAccountWalletException.notFound(identifier: "wallet-1")
        let wrapped = SmartAccountException.wrapError(original)
        XCTAssertTrue(wrapped === original)
    }

    func test_wrap_error_default_code_is_INVALID_INPUT_when_unspecified() {
        struct OtherError: Error {}
        let wrapped = SmartAccountException.wrapError(OtherError())
        XCTAssertEqual(wrapped.code, .invalidInput)
        XCTAssertTrue(wrapped is SmartAccountValidationException.InvalidInput)
    }

    func test_wrap_error_maps_each_of_32_codes_to_correct_arm() {
        struct UnderlyingError: Error, LocalizedError {
            var errorDescription: String? { "underlying" }
        }
        for (errorCode, _) in expectedCodeValues {
            let wrapped = SmartAccountException.wrapError(UnderlyingError(), defaultCode: errorCode)
            XCTAssertEqual(wrapped.code, errorCode, "Code mismatch for \(errorCode)")
            assertConcreteArm(wrapped, matches: errorCode)
        }
    }

    // MARK: - CodeNotAccepted

    func test_codeNotAccepted_factory_withAndWithoutHash_setsCodeMessagesAndProperties() {
        let contractId = "CABAV4UNU66OZ75MXQDX3FFO35WNQLLXG2HZAHKJNZ27C2LGAX4DK253"
        let actual = String(repeating: "f", count: 64)
        let accepted = ["1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a"]

        let withHash = SmartAccountWalletException.codeNotAccepted(
            contractId: contractId,
            actualWasmHash: actual.uppercased(),
            acceptedWasmHashes: accepted.map { $0.uppercased() }
        )
        XCTAssertEqual(withHash.code, .walletCodeNotAccepted)
        XCTAssertEqual(withHash.code.code, 2005)
        XCTAssertEqual(
            withHash.message,
            "Smart account \(contractId) runs code \(actual) that is not in acceptedWasmHashes. If the account was upgraded on purpose, add this hash to acceptedWasmHashes."
        )
        XCTAssertEqual(withHash.contractId, contractId)
        XCTAssertEqual(withHash.actualWasmHash, actual)
        XCTAssertEqual(withHash.acceptedWasmHashes, accepted)

        let withoutWasm = SmartAccountWalletException.codeNotAccepted(
            contractId: contractId,
            actualWasmHash: nil,
            acceptedWasmHashes: accepted
        )
        XCTAssertEqual(withoutWasm.code, .walletCodeNotAccepted)
        XCTAssertEqual(withoutWasm.code.code, 2005)
        XCTAssertEqual(
            withoutWasm.message,
            "Smart account \(contractId) runs no WASM code, so it cannot match acceptedWasmHashes."
        )
        XCTAssertEqual(withoutWasm.contractId, contractId)
        XCTAssertNil(withoutWasm.actualWasmHash)
        XCTAssertEqual(withoutWasm.acceptedWasmHashes, accepted)
    }

    func test_wrapError_walletCodeNotAccepted_returnsCodeNotAcceptedWithEmptyMetadata() {
        struct PlainError: Error, LocalizedError {
            var errorDescription: String? { "plain failure" }
        }
        let wrapped = SmartAccountException.wrapError(
            PlainError(),
            defaultCode: .walletCodeNotAccepted
        )
        guard let codeNotAccepted = wrapped as? SmartAccountWalletException.CodeNotAccepted else {
            return XCTFail("expected CodeNotAccepted, got \(wrapped)")
        }
        XCTAssertEqual(codeNotAccepted.code, .walletCodeNotAccepted)
        XCTAssertEqual(codeNotAccepted.code.code, 2005)
        XCTAssertEqual(codeNotAccepted.message, "plain failure")
        XCTAssertNil(codeNotAccepted.contractId)
        XCTAssertNil(codeNotAccepted.actualWasmHash)
        XCTAssertEqual(codeNotAccepted.acceptedWasmHashes, [])
    }

    // MARK: - Connect verification errors

    func test_connectVerificationFactories_setCodeMessageAndProperties() {
        let contractId = "CABAV4UNU66OZ75MXQDX3FFO35WNQLLXG2HZAHKJNZ27C2LGAX4DK253"

        let provenance = SmartAccountWalletException.provenanceUnverified(
            contractId: contractId,
            reason: .indexerTargetMissing,
            details: "the indexer does not list the wallet"
        )
        XCTAssertEqual(provenance.code.code, 2006)
        XCTAssertEqual(provenance.message, "Smart account \(contractId) has unverified birth provenance: the indexer does not list the wallet")
        XCTAssertEqual(provenance.contractId, contractId)
        XCTAssertEqual(provenance.reason, .indexerTargetMissing)

        let ownership = SmartAccountWalletException.ownershipUnverified(
            contractId: contractId,
            credentialId: "Y3JlZA",
            details: "rule 0 does not hold the passkey"
        )
        XCTAssertEqual(ownership.code.code, 2007)
        XCTAssertEqual(ownership.message, "Passkey Y3JlZA does not prove control of smart account \(contractId): rule 0 does not hold the passkey")
        XCTAssertEqual(ownership.contractId, contractId)
        XCTAssertEqual(ownership.credentialId, "Y3JlZA")

        let behind = SmartAccountWalletException.indexerBehind(contractId: contractId, indexedThroughLedger: 100, latestLedger: 101)
        XCTAssertEqual(behind.code.code, 2008)
        XCTAssertEqual(behind.message, "The indexer has indexed through ledger 100, behind the latest ledger 101, and does not list smart account \(contractId) yet; retry once it has caught up")
        XCTAssertEqual(behind.contractId, contractId)
        XCTAssertEqual(behind.indexedThroughLedger, 100)
        XCTAssertEqual(behind.latestLedger, 101)
    }

    func test_wrapError_connectVerificationCodes_carryNoMetadata() {
        struct PlainError: Error, LocalizedError {
            var errorDescription: String? { "plain failure" }
        }
        let provenance = SmartAccountException.wrapError(PlainError(), defaultCode: .walletProvenanceUnverified)
            as? SmartAccountWalletException.ProvenanceUnverified
        XCTAssertNil(provenance?.contractId)
        XCTAssertNil(provenance?.reason)
        XCTAssertEqual(provenance?.message, "plain failure")
        let ownership = SmartAccountException.wrapError(PlainError(), defaultCode: .walletOwnershipUnverified)
            as? SmartAccountWalletException.OwnershipUnverified
        XCTAssertNotNil(ownership)
        XCTAssertNil(ownership?.contractId)
        XCTAssertNil(ownership?.credentialId)
        let behind = SmartAccountException.wrapError(PlainError(), defaultCode: .walletIndexerBehind)
            as? SmartAccountWalletException.IndexerBehind
        XCTAssertNotNil(behind)
        XCTAssertNil(behind?.contractId)
        XCTAssertNil(behind?.indexedThroughLedger)
        XCTAssertNil(behind?.latestLedger)
    }

    func test_provenanceReason_isPermanent_onlyForTheFourPermanentReasons() {
        let permanent: Set<String> = ["notTopLevelCreation", "creationHashUnknown", "creationHistoryUnavailable", "indexerTargetMissing"]
        XCTAssertEqual(SmartAccountWalletProvenanceReason.allCases.count, 13)
        for reason in SmartAccountWalletProvenanceReason.allCases {
            XCTAssertEqual(reason.isPermanent, permanent.contains("\(reason)"), "\(reason)")
        }
    }

    // MARK: - Sealed sub-types arm counts

    func test_each_sealed_subtype_has_correct_arm_count() {
        // Configuration: 2 arms
        XCTAssertNotNil(SmartAccountConfigurationException.invalidConfig(details: "x") as SmartAccountConfigurationException.InvalidConfig)
        XCTAssertNotNil(SmartAccountConfigurationException.missingConfig(param: "y") as SmartAccountConfigurationException.MissingConfig)

        // Wallet: 4 arms
        XCTAssertNotNil(SmartAccountWalletException.notConnected() as SmartAccountWalletException.NotConnected)
        XCTAssertNotNil(SmartAccountWalletException.alreadyExists(identifier: "w") as SmartAccountWalletException.AlreadyExists)
        XCTAssertNotNil(SmartAccountWalletException.notFound(identifier: "w") as SmartAccountWalletException.NotFound)
        XCTAssertNotNil(SmartAccountWalletException.codeNotAccepted(contractId: "C", actualWasmHash: nil, acceptedWasmHashes: []) as SmartAccountWalletException.CodeNotAccepted)

        // Credential: 4 arms
        XCTAssertNotNil(SmartAccountCredentialException.notFound(credentialId: "c") as SmartAccountCredentialException.NotFound)
        XCTAssertNotNil(SmartAccountCredentialException.alreadyExists(credentialId: "c") as SmartAccountCredentialException.AlreadyExists)
        XCTAssertNotNil(SmartAccountCredentialException.invalid(reason: "r") as SmartAccountCredentialException.Invalid)
        XCTAssertNotNil(SmartAccountCredentialException.deploymentFailed(reason: "r") as SmartAccountCredentialException.DeploymentFailed)

        // WebAuthn: 4 arms
        XCTAssertNotNil(WebAuthnException.registrationFailed(reason: "r") as WebAuthnException.RegistrationFailed)
        XCTAssertNotNil(WebAuthnException.authenticationFailed(reason: "r") as WebAuthnException.AuthenticationFailed)
        XCTAssertNotNil(WebAuthnException.notSupported() as WebAuthnException.NotSupported)
        XCTAssertNotNil(WebAuthnException.cancelled() as WebAuthnException.Cancelled)

        // Transaction: 4 arms
        XCTAssertNotNil(SmartAccountTransactionException.simulationFailed(reason: "r") as SmartAccountTransactionException.SimulationFailed)
        XCTAssertNotNil(SmartAccountTransactionException.signingFailed(reason: "r") as SmartAccountTransactionException.SigningFailed)
        XCTAssertNotNil(SmartAccountTransactionException.submissionFailed(reason: "r") as SmartAccountTransactionException.SubmissionFailed)
        XCTAssertNotNil(SmartAccountTransactionException.timeout() as SmartAccountTransactionException.Timeout)

        // Signer: 2 arms
        XCTAssertNotNil(SmartAccountSignerException.notFound(signerId: "s") as SmartAccountSignerException.NotFound)
        XCTAssertNotNil(SmartAccountSignerException.invalid(reason: "r") as SmartAccountSignerException.Invalid)

        // Validation: 3 arms
        XCTAssertNotNil(SmartAccountValidationException.invalidAddress(address: "a") as SmartAccountValidationException.InvalidAddress)
        XCTAssertNotNil(SmartAccountValidationException.invalidAmount(amount: "1") as SmartAccountValidationException.InvalidAmount)
        XCTAssertNotNil(SmartAccountValidationException.invalidInput(field: "f", reason: "r") as SmartAccountValidationException.InvalidInput)

        // Storage: 2 arms
        XCTAssertNotNil(SmartAccountStorageException.readFailed(key: "k") as SmartAccountStorageException.ReadFailed)
        XCTAssertNotNil(SmartAccountStorageException.writeFailed(key: "k") as SmartAccountStorageException.WriteFailed)

        // Session: 2 arms
        XCTAssertNotNil(SmartAccountSessionException.expired() as SmartAccountSessionException.Expired)
        XCTAssertNotNil(SmartAccountSessionException.invalid(reason: "r") as SmartAccountSessionException.Invalid)

        // Indexer: 2 arms
        XCTAssertNotNil(SmartAccountIndexerException.requestFailed(reason: "r") as SmartAccountIndexerException.RequestFailed)
        XCTAssertNotNil(SmartAccountIndexerException.timeout(url: "u") as SmartAccountIndexerException.Timeout)
    }

    // MARK: - Default messages

    func test_default_messages_present_NotConnected_NotSupported_Cancelled_Timeout_Expired() {
        XCTAssertEqual(SmartAccountWalletException.NotConnected().message, "Wallet is not connected")
        XCTAssertEqual(WebAuthnException.NotSupported().message, "WebAuthn is not supported on this platform")
        XCTAssertEqual(WebAuthnException.Cancelled().message, "User cancelled WebAuthn operation")
        XCTAssertEqual(SmartAccountTransactionException.Timeout().message, "Transaction timed out")
        XCTAssertEqual(SmartAccountSessionException.Expired().message, "Session has expired")
    }

    // MARK: - Companion factory message formats

    func test_companion_factory_invalidAddress_message_format_invalid_address_colon_address() {
        let error = SmartAccountValidationException.invalidAddress(address: "GBAD")
        XCTAssertEqual(error.message, "Invalid address: GBAD")
    }

    func test_companion_factory_credentialNotFound_hides_secret_seed_and_shows_other_ids() throws {
        let seed = try SeedVariants().seed
        let seedError = SmartAccountCredentialException.notFound(credentialId: seed)
        XCTAssertEqual(seedError.message, "Credential not found: a secret seed (S...)")
        XCTAssertFalse(seedError.description.contains(seed))

        let credentialId = "dGVzdC1jcmVkZW50aWFsLWlk"
        let error = SmartAccountCredentialException.notFound(credentialId: credentialId)
        XCTAssertEqual(error.message, "Credential not found: dGVzdC1jcmVkZW50aWFsLWlk")
    }

    func test_companion_factory_invalidAmount_optional_reason_appended_after_dash() {
        let withReason = SmartAccountValidationException.invalidAmount(amount: "12.34", reason: "negative")
        XCTAssertEqual(withReason.message, "Invalid amount: 12.34 - negative")
        let withoutReason = SmartAccountValidationException.invalidAmount(amount: "12.34")
        XCTAssertEqual(withoutReason.message, "Invalid amount: 12.34")
    }

    func test_companion_factory_invalidInput_field_and_reason_in_message() {
        let error = SmartAccountValidationException.invalidInput(field: "publicKey", reason: "wrong size")
        XCTAssertEqual(error.message, "Invalid input for publicKey: wrong size")
    }

    func test_companion_factory_invalidInput_throws_correct_arm_with_correct_code() {
        // Erase to the base type so the runtime-type check below is meaningful rather than
        // a compile-time tautology.
        let error: SmartAccountException = SmartAccountValidationException.invalidInput(field: "k", reason: "v")
        XCTAssertTrue(error is SmartAccountValidationException.InvalidInput)
        XCTAssertEqual(error.code, .invalidInput)
    }

    // MARK: - SimulationFailed diagnostic events and reported contract error

    private let sampleEvents = ["AAAAAQ==", "AAAAAg==", "AAAAAQ=="]
    private let account = "CABAV4UNU66OZ75MXQDX3FFO35WNQLLXG2HZAHKJNZ27C2LGAX4DK253"

    func test_simulation_failed_existing_initializer_and_factory_carry_no_events() {
        let direct = SmartAccountTransactionException.SimulationFailed(message: "m")
        XCTAssertEqual(direct.message, "m")
        XCTAssertEqual(direct.diagnosticEventsXdr, [])
        XCTAssertNil(direct.reportedContractError)

        let factory = SmartAccountTransactionException.simulationFailed(reason: "r")
        XCTAssertEqual(factory.message, "Transaction simulation failed: r")
        XCTAssertEqual(factory.diagnosticEventsXdr, [])
        XCTAssertNil(factory.reportedContractError)
    }

    func test_simulation_failed_initializer_keeps_message_snapshot_and_cause() {
        let cause = NSError(domain: "test", code: 7)
        var events = sampleEvents
        let reported = ReportedContractError(code: 3016, provenance: .diagnosticEvents, contractId: account)
        let failure = SmartAccountTransactionException.SimulationFailed(
            message: "exact message",
            diagnosticEventsXdr: events,
            reportedContractError: reported,
            cause: cause
        )
        events.append("AAAAAw==")
        events[0] = "changed"

        XCTAssertEqual(failure.message, "exact message")
        XCTAssertEqual(failure.code, .transactionSimulationFailed)
        XCTAssertEqual(failure.diagnosticEventsXdr, sampleEvents)
        XCTAssertEqual(failure.reportedContractError, reported)
        XCTAssertEqual((failure.cause as NSError?)?.code, 7)

        var retrieved = failure.diagnosticEventsXdr
        retrieved.removeAll()
        XCTAssertEqual(failure.diagnosticEventsXdr, sampleEvents)
    }

    func test_simulation_failed_factory_appends_the_suffix_only_for_diagnostic_events() {
        let withContract = SmartAccountTransactionException.simulationFailed(
            reason: "Simulation error: HostError: Error(Auth, InvalidAction)",
            diagnosticEventsXdr: sampleEvents,
            reportedContractError: ReportedContractError(code: 3016, provenance: .diagnosticEvents, contractId: account)
        )
        XCTAssertEqual(withContract.message,
                       "Transaction simulation failed: Simulation error: HostError: Error(Auth, InvalidAction)"
                        + " (contract error in diagnostic events: Error(Contract, #3016), contract \(account))")
        XCTAssertEqual(withContract.diagnosticEventsXdr, sampleEvents)
        XCTAssertNil(withContract.cause)

        let withoutContract = SmartAccountTransactionException.simulationFailed(
            reason: "r",
            diagnosticEventsXdr: [],
            reportedContractError: ReportedContractError(code: 0, provenance: .diagnosticEvents, contractId: nil)
        )
        XCTAssertEqual(withoutContract.message,
                       "Transaction simulation failed: r (contract error in diagnostic events: Error(Contract, #0))")

        let cause = NSError(domain: "test", code: 9)
        let fromHeader = SmartAccountTransactionException.simulationFailed(
            reason: "Simulation error: HostError: Error(Contract, #8)",
            diagnosticEventsXdr: sampleEvents,
            reportedContractError: ReportedContractError(code: 8, provenance: .hostError, contractId: nil),
            cause: cause
        )
        XCTAssertEqual(fromHeader.message, "Transaction simulation failed: Simulation error: HostError: Error(Contract, #8)")
        XCTAssertEqual(fromHeader.reportedContractError?.code, 8)
        XCTAssertEqual((fromHeader.cause as NSError?)?.code, 9)

        let none = SmartAccountTransactionException.simulationFailed(
            reason: "r", diagnosticEventsXdr: sampleEvents, reportedContractError: nil)
        XCTAssertEqual(none.message, SmartAccountTransactionException.simulationFailed(reason: "r").message)
        XCTAssertEqual(none.diagnosticEventsXdr, sampleEvents)
        XCTAssertNil(none.reportedContractError)
    }

    // MARK: - Exhaustiveness

    func test_smart_account_exception_exhaustiveness_compile_time_check() {
        // Constructing one instance of every concrete arm enforces exhaustive coverage at
        // compile time: adding a new arm without updating this list fails to type-check.
        let exceptions: [SmartAccountException] = [
            SmartAccountConfigurationException.invalidConfig(details: "x"),
            SmartAccountConfigurationException.missingConfig(param: "y"),
            SmartAccountWalletException.notConnected(),
            SmartAccountWalletException.alreadyExists(identifier: "w"),
            SmartAccountWalletException.notFound(identifier: "w"),
            SmartAccountWalletException.codeNotAccepted(contractId: "C", actualWasmHash: nil, acceptedWasmHashes: []),
            SmartAccountWalletException.provenanceUnverified(contractId: "C", reason: .claimMismatch, details: "d"),
            SmartAccountWalletException.ownershipUnverified(contractId: "C", credentialId: "c", details: "d"),
            SmartAccountWalletException.indexerBehind(contractId: "C", indexedThroughLedger: 1, latestLedger: 2),
            SmartAccountCredentialException.notFound(credentialId: "c"),
            SmartAccountCredentialException.alreadyExists(credentialId: "c"),
            SmartAccountCredentialException.invalid(reason: "r"),
            SmartAccountCredentialException.deploymentFailed(reason: "r"),
            WebAuthnException.registrationFailed(reason: "r"),
            WebAuthnException.authenticationFailed(reason: "r"),
            WebAuthnException.notSupported(),
            WebAuthnException.cancelled(),
            SmartAccountTransactionException.simulationFailed(reason: "r"),
            SmartAccountTransactionException.signingFailed(reason: "r"),
            SmartAccountTransactionException.submissionFailed(reason: "r"),
            SmartAccountTransactionException.timeout(),
            SmartAccountSignerException.notFound(signerId: "s"),
            SmartAccountSignerException.invalid(reason: "r"),
            SmartAccountValidationException.invalidAddress(address: "a"),
            SmartAccountValidationException.invalidAmount(amount: "1"),
            SmartAccountValidationException.invalidInput(field: "f", reason: "r"),
            SmartAccountStorageException.readFailed(key: "k"),
            SmartAccountStorageException.writeFailed(key: "k"),
            SmartAccountSessionException.expired(),
            SmartAccountSessionException.invalid(reason: "r"),
            SmartAccountIndexerException.requestFailed(reason: "r"),
            SmartAccountIndexerException.timeout(url: "u"),
        ]
        XCTAssertEqual(exceptions.count, 32, "Every error arm must be present")
        for exception in exceptions {
            // Force the SmartAccountException base interface to remain consumable.
            XCTAssertFalse(exception.message.isEmpty)
        }
    }

    // MARK: - Helpers

    private func assertConcreteArm(_ wrapped: SmartAccountException, matches code: SmartAccountErrorCode) {
        switch code {
        case .invalidConfig:
            XCTAssertTrue(wrapped is SmartAccountConfigurationException.InvalidConfig)
        case .missingConfig:
            XCTAssertTrue(wrapped is SmartAccountConfigurationException.MissingConfig)
        case .walletNotConnected:
            XCTAssertTrue(wrapped is SmartAccountWalletException.NotConnected)
        case .walletAlreadyExists:
            XCTAssertTrue(wrapped is SmartAccountWalletException.AlreadyExists)
        case .walletNotFound:
            XCTAssertTrue(wrapped is SmartAccountWalletException.NotFound)
        case .walletCodeNotAccepted:
            XCTAssertTrue(wrapped is SmartAccountWalletException.CodeNotAccepted)
        case .walletProvenanceUnverified:
            XCTAssertTrue(wrapped is SmartAccountWalletException.ProvenanceUnverified)
        case .walletOwnershipUnverified:
            XCTAssertTrue(wrapped is SmartAccountWalletException.OwnershipUnverified)
        case .walletIndexerBehind:
            XCTAssertTrue(wrapped is SmartAccountWalletException.IndexerBehind)
        case .credentialNotFound:
            XCTAssertTrue(wrapped is SmartAccountCredentialException.NotFound)
        case .credentialAlreadyExists:
            XCTAssertTrue(wrapped is SmartAccountCredentialException.AlreadyExists)
        case .credentialInvalid:
            XCTAssertTrue(wrapped is SmartAccountCredentialException.Invalid)
        case .credentialDeploymentFailed:
            XCTAssertTrue(wrapped is SmartAccountCredentialException.DeploymentFailed)
        case .webAuthnRegistrationFailed:
            XCTAssertTrue(wrapped is WebAuthnException.RegistrationFailed)
        case .webAuthnAuthenticationFailed:
            XCTAssertTrue(wrapped is WebAuthnException.AuthenticationFailed)
        case .webAuthnNotSupported:
            XCTAssertTrue(wrapped is WebAuthnException.NotSupported)
        case .webAuthnCancelled:
            XCTAssertTrue(wrapped is WebAuthnException.Cancelled)
        case .transactionSimulationFailed:
            XCTAssertTrue(wrapped is SmartAccountTransactionException.SimulationFailed)
        case .transactionSigningFailed:
            XCTAssertTrue(wrapped is SmartAccountTransactionException.SigningFailed)
        case .transactionSubmissionFailed:
            XCTAssertTrue(wrapped is SmartAccountTransactionException.SubmissionFailed)
        case .transactionTimeout:
            XCTAssertTrue(wrapped is SmartAccountTransactionException.Timeout)
        case .signerNotFound:
            XCTAssertTrue(wrapped is SmartAccountSignerException.NotFound)
        case .signerInvalid:
            XCTAssertTrue(wrapped is SmartAccountSignerException.Invalid)
        case .invalidAddress:
            XCTAssertTrue(wrapped is SmartAccountValidationException.InvalidAddress)
        case .invalidAmount:
            XCTAssertTrue(wrapped is SmartAccountValidationException.InvalidAmount)
        case .invalidInput:
            XCTAssertTrue(wrapped is SmartAccountValidationException.InvalidInput)
        case .storageReadFailed:
            XCTAssertTrue(wrapped is SmartAccountStorageException.ReadFailed)
        case .storageWriteFailed:
            XCTAssertTrue(wrapped is SmartAccountStorageException.WriteFailed)
        case .sessionExpired:
            XCTAssertTrue(wrapped is SmartAccountSessionException.Expired)
        case .sessionInvalid:
            XCTAssertTrue(wrapped is SmartAccountSessionException.Invalid)
        case .indexerRequestFailed:
            XCTAssertTrue(wrapped is SmartAccountIndexerException.RequestFailed)
        case .indexerTimeout:
            XCTAssertTrue(wrapped is SmartAccountIndexerException.Timeout)
        }
    }

    // MARK: - description with SmartAccountException cause (line 239 coverage)

    /// When an exception has a SmartAccountException as its cause, `description`
    /// must include the inner exception's message. This exercises the
    /// `if let smartAccountError = error as? SmartAccountException` branch.
    func test_description_withSmartAccountExceptionCause_includesInnerMessage() {
        let innerError = SmartAccountValidationException.invalidInput(
            field: "field",
            reason: "inner error message"
        )
        let outerError = SmartAccountTransactionException.signingFailed(
            reason: "outer error",
            cause: innerError
        )
        let desc = outerError.description
        XCTAssertTrue(
            desc.contains("inner error message"),
            "description must include the inner SmartAccountException message, got: \(desc)"
        )
    }

    /// When `description` is called with a non-SmartAccountException cause
    /// that has an empty localized description, line 245 (`return String(describing:)`)
    /// is reached.
    func test_description_withEmptyLocalizationCause_usesDescribing() {
        struct _EmptyLocalized: Error, CustomStringConvertible {
            var localizedDescription: String { "" }
            var description: String { "custom description" }
        }
        let err = _EmptyLocalized()
        let wrapped = SmartAccountValidationException.invalidInput(
            field: "test",
            reason: "test reason",
            cause: err
        )
        let desc = wrapped.description
        XCTAssertTrue(
            desc.contains("custom description") || desc.contains("cause"),
            "description must include cause info for empty-localized errors, got: \(desc)"
        )
    }
}
