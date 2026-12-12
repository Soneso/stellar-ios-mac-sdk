//
//  AppleWebAuthnProviderTests.swift
//  stellarsdkUnitTests
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//
//  Note: register() and authenticate() run here against a recording
//  controller that shows no UI. A successful authorization needs a live
//  AuthenticationServices session (biometric prompt / system UI), because
//  `ASAuthorization` cannot be constructed in a test. Live ASAuthorization
//  paths are validated manually on device / simulator and via the integration
//  smoke tests under the smartaccount integration test tree.
//

import XCTest
import AuthenticationServices
@testable import stellarsdk

@available(iOS 16.0, macOS 13.0, *)
final class AppleWebAuthnProviderTests: XCTestCase {

    // ========================================================================
    // Constructor Validation
    // ========================================================================

    func test_blank_rpId_throws_configuration_exception() {
        XCTAssertThrowsError(try AppleWebAuthnProvider(rpId: "", rpName: "My Wallet")) { error in
            XCTAssertTrue(error is SmartAccountConfigurationException.InvalidConfig)
            if let invalid = error as? SmartAccountConfigurationException.InvalidConfig {
                XCTAssertEqual(invalid.code, .invalidConfig)
                XCTAssertTrue(invalid.message.contains("rpId"))
            }
        }
    }

    func test_whitespace_only_rpId_throws_configuration_exception() {
        XCTAssertThrowsError(try AppleWebAuthnProvider(rpId: "   ", rpName: "My Wallet")) { error in
            XCTAssertTrue(error is SmartAccountConfigurationException.InvalidConfig)
        }
    }

    func test_blank_rpName_throws_configuration_exception() {
        XCTAssertThrowsError(try AppleWebAuthnProvider(rpId: "example.com", rpName: "")) { error in
            XCTAssertTrue(error is SmartAccountConfigurationException.InvalidConfig)
            if let invalid = error as? SmartAccountConfigurationException.InvalidConfig {
                XCTAssertTrue(invalid.message.contains("rpName"))
            }
        }
    }

    func test_whitespace_only_rpName_throws_configuration_exception() {
        XCTAssertThrowsError(try AppleWebAuthnProvider(rpId: "example.com", rpName: "   ")) { error in
            XCTAssertTrue(error is SmartAccountConfigurationException.InvalidConfig)
        }
    }

    func test_zero_timeout_throws_configuration_exception() {
        XCTAssertThrowsError(
            try AppleWebAuthnProvider(rpId: "example.com", rpName: "My Wallet", timeout: 0)
        ) { error in
            XCTAssertTrue(error is SmartAccountConfigurationException.InvalidConfig)
            if let invalid = error as? SmartAccountConfigurationException.InvalidConfig {
                XCTAssertTrue(invalid.message.contains("timeout"))
            }
        }
    }

    func test_negative_timeout_throws_configuration_exception() {
        XCTAssertThrowsError(
            try AppleWebAuthnProvider(rpId: "example.com", rpName: "My Wallet", timeout: -1)
        ) { error in
            XCTAssertTrue(error is SmartAccountConfigurationException.InvalidConfig)
        }
    }

    func test_valid_construction_with_default_timeout() throws {
        let provider = try AppleWebAuthnProvider(rpId: "example.com", rpName: "My Wallet")
        XCTAssertEqual(provider.rpId, "example.com")
        XCTAssertEqual(provider.rpName, "My Wallet")
        XCTAssertEqual(provider.timeout, AppleWebAuthnProvider.defaultTimeoutMs)
        XCTAssertEqual(AppleWebAuthnProvider.defaultTimeoutMs, 60_000)
    }

    func test_valid_construction_with_explicit_timeout() throws {
        let provider = try AppleWebAuthnProvider(
            rpId: "stellar.example.com",
            rpName: "Stellar Smart Wallet",
            timeout: 30_000
        )
        XCTAssertEqual(provider.rpId, "stellar.example.com")
        XCTAssertEqual(provider.rpName, "Stellar Smart Wallet")
        XCTAssertEqual(provider.timeout, 30_000)
    }

    func test_valid_construction_via_factory_method() throws {
        let provider = try AppleWebAuthnProvider.create(
            rpId: "example.com",
            rpName: "My Wallet",
            timeout: AppleWebAuthnProvider.defaultTimeoutMs
        )
        XCTAssertEqual(provider.rpId, "example.com")
        XCTAssertEqual(provider.timeout, AppleWebAuthnProvider.defaultTimeoutMs)
    }

    // ========================================================================
    // Error Mapping (failure-mode coverage; mocked NSError values)
    // ========================================================================

    /// Builds a synthetic `NSError` with the given `ASAuthorizationError` code
    /// and a deterministic localized description for assertion stability.
    private func authError(code: Int, description: String = "synthetic") -> NSError {
        return NSError(
            domain: "com.apple.AuthenticationServices.AuthorizationError",
            code: code,
            userInfo: [NSLocalizedDescriptionKey: description]
        )
    }

    func test_passkey_user_cancel_throws_webauthn_cancelled() throws {
        let provider = try AppleWebAuthnProvider(rpId: "example.com", rpName: "My Wallet")
        let mapped = provider.mapAuthorizationError(
            authError(code: 1001, description: "user cancelled"),
            isRegistration: true
        )
        XCTAssertTrue(mapped is WebAuthnException.Cancelled)
        XCTAssertEqual(mapped.code, .webAuthnCancelled)
    }

    func test_asauthorization_invalid_response_register_throws_registration_failed() throws {
        let provider = try AppleWebAuthnProvider(rpId: "example.com", rpName: "My Wallet")
        let mapped = provider.mapAuthorizationError(
            authError(code: 1002, description: "bad response"),
            isRegistration: true
        )
        XCTAssertTrue(mapped is WebAuthnException.RegistrationFailed)
        XCTAssertEqual(mapped.code, .webAuthnRegistrationFailed)
        XCTAssertTrue(mapped.message.contains("Invalid response"))
        XCTAssertTrue(mapped.message.contains("bad response"))
    }

    func test_asauthorization_invalid_response_authenticate_throws_authentication_failed() throws {
        let provider = try AppleWebAuthnProvider(rpId: "example.com", rpName: "My Wallet")
        let mapped = provider.mapAuthorizationError(
            authError(code: 1002, description: "bad response"),
            isRegistration: false
        )
        XCTAssertTrue(mapped is WebAuthnException.AuthenticationFailed)
        XCTAssertEqual(mapped.code, .webAuthnAuthenticationFailed)
        XCTAssertTrue(mapped.message.contains("Invalid response"))
    }

    func test_asauthorization_not_handled_throws_not_supported() throws {
        let provider = try AppleWebAuthnProvider(rpId: "example.com", rpName: "My Wallet")
        let mapped = provider.mapAuthorizationError(
            authError(code: 1003, description: "no handler"),
            isRegistration: false
        )
        XCTAssertTrue(mapped is WebAuthnException.NotSupported)
        XCTAssertEqual(mapped.code, .webAuthnNotSupported)
        XCTAssertTrue(mapped.message.contains("not handled"))
    }

    func test_asauthorization_failed_register_throws_registration_failed() throws {
        let provider = try AppleWebAuthnProvider(rpId: "example.com", rpName: "My Wallet")
        let mapped = provider.mapAuthorizationError(
            authError(code: 1004, description: "auth failure"),
            isRegistration: true
        )
        XCTAssertTrue(mapped is WebAuthnException.RegistrationFailed)
        XCTAssertEqual(mapped.code, .webAuthnRegistrationFailed)
        XCTAssertTrue(mapped.message.contains("Authenticator operation failed"))
    }

    func test_asauthorization_failed_authenticate_throws_authentication_failed() throws {
        let provider = try AppleWebAuthnProvider(rpId: "example.com", rpName: "My Wallet")
        let mapped = provider.mapAuthorizationError(
            authError(code: 1004, description: "auth failure"),
            isRegistration: false
        )
        XCTAssertTrue(mapped is WebAuthnException.AuthenticationFailed)
        XCTAssertEqual(mapped.code, .webAuthnAuthenticationFailed)
    }

    func test_unknown_error_code_register_throws_registration_failed() throws {
        let provider = try AppleWebAuthnProvider(rpId: "example.com", rpName: "My Wallet")
        let mapped = provider.mapAuthorizationError(
            authError(code: 9999, description: "mystery"),
            isRegistration: true
        )
        XCTAssertTrue(mapped is WebAuthnException.RegistrationFailed)
        XCTAssertTrue(mapped.message.contains("9999"))
    }

    func test_unknown_error_code_authenticate_throws_authentication_failed() throws {
        let provider = try AppleWebAuthnProvider(rpId: "example.com", rpName: "My Wallet")
        let mapped = provider.mapAuthorizationError(
            authError(code: 9999, description: "mystery"),
            isRegistration: false
        )
        XCTAssertTrue(mapped is WebAuthnException.AuthenticationFailed)
        XCTAssertTrue(mapped.message.contains("9999"))
    }

    // ========================================================================
    // Request Lifecycle (recording controller, no UI, test-fired timeout)
    // ========================================================================

    private func makeProvider(
        log: ControllerLog,
        errorsOnPerform: [ASAuthorizationError.Code] = []
    ) throws -> AppleWebAuthnProvider {
        let provider = try AppleWebAuthnProvider(rpId: "example.com", rpName: "My Wallet", timeout: 30_000)
        provider.makeAuthorizationController = {
            RecordingAuthorizationController(request: $0, log: log, errorsOnPerform: errorsOnPerform)
        }
        provider.armTimeout = { _, fire in
            log.armedTimeouts.yield(fire)
            return Task {}
        }
        return provider
    }

    func test_register_timeout_after_presentation_dismisses_sheet() async throws {
        let log = await ControllerLog()
        let provider = try makeProvider(log: log)
        let task = Task { try await registerTester(provider) }
        await fulfillment(of: [log.presented], timeout: 5)
        await log.nextTimeout()()

        let error = await failure(of: task)
        XCTAssertTrue(error is WebAuthnException.RegistrationFailed, "\(String(describing: error))")
        XCTAssertEqual(
            (error as? WebAuthnException)?.message,
            "WebAuthn registration failed: WebAuthn operation timed out after 30000ms"
        )
        await log.assertEnded(performed: 1, cancelled: 1, delivered: 1)
    }

    func test_authenticate_timeout_after_presentation_dismisses_sheet() async throws {
        let log = await ControllerLog()
        let provider = try makeProvider(log: log)
        let task = Task {
            try await provider.authenticate(challenge: Data(repeating: 0x05, count: 32), allowCredentials: nil)
        }
        await fulfillment(of: [log.presented], timeout: 5)
        await log.nextTimeout()()

        let error = await failure(of: task)
        XCTAssertTrue(error is WebAuthnException.AuthenticationFailed, "\(String(describing: error))")
        XCTAssertEqual(
            (error as? WebAuthnException)?.message,
            "WebAuthn authentication failed: WebAuthn operation timed out after 30000ms"
        )
        await log.assertEnded(performed: 1, cancelled: 1, delivered: 1)
    }

    func test_caller_cancellation_after_presentation_dismisses_sheet() async throws {
        let log = await ControllerLog()
        let provider = try makeProvider(log: log)
        let task = Task { try await registerTester(provider) }
        await fulfillment(of: [log.presented], timeout: 5)

        task.cancel()
        let error = await failure(of: task)
        XCTAssertTrue(error is CancellationError, "\(String(describing: error))")
        await log.assertEnded(performed: 1, cancelled: 1, delivered: 1)
    }

    func test_caller_cancellation_before_continuation_shows_no_sheet() async throws {
        let log = await ControllerLog()
        let provider = try makeProvider(log: log)
        let task = Task {
            _ = withUnsafeCurrentTask { $0?.cancel() }
            return try await registerTester(provider)
        }

        let error = await failure(of: task)
        XCTAssertTrue(error is CancellationError, "\(String(describing: error))")
        await log.assertEnded(performed: 0, cancelled: 0, delivered: 0)
    }

    func test_timeout_before_presentation_shows_no_sheet() async throws {
        let log = await ControllerLog()
        let provider = try makeProvider(log: log)
        // Hold the main queue so the presentation block runs only after the
        // timeout has ended the request.
        let gate = DispatchSemaphore(value: 0)
        DispatchQueue.main.async { _ = gate.wait(timeout: .now() + 10) }
        let task = Task { try await registerTester(provider) }
        await log.nextTimeout()()
        gate.signal()

        let error = await failure(of: task)
        XCTAssertEqual(
            (error as? WebAuthnException)?.message,
            "WebAuthn registration failed: WebAuthn operation timed out after 30000ms"
        )
        await log.assertEnded(performed: 0, cancelled: 0, delivered: 0)
    }

    func test_delegate_error_before_timeout_keeps_sheet_and_ignores_later_callbacks() async throws {
        let log = await ControllerLog()
        // The first callback reports a failure, the second a late cancellation.
        let provider = try makeProvider(log: log, errorsOnPerform: [.failed, .canceled])
        let task = Task { try await registerTester(provider) }

        let error = await failure(of: task)
        XCTAssertTrue(error is WebAuthnException.RegistrationFailed, "\(String(describing: error))")
        XCTAssertTrue(
            (error as? WebAuthnException)?.message.hasPrefix(
                "WebAuthn registration failed: Authenticator operation failed: "
            ) == true,
            "\(String(describing: error))"
        )
        // A timeout after the end does not dismiss the sheet.
        await log.nextTimeout()()
        await log.assertEnded(performed: 1, cancelled: 0, delivered: 2)
    }
}

// ============================================================================
// Test Doubles
// ============================================================================

@available(iOS 16.0, macOS 13.0, *)
private func registerTester(_ provider: AppleWebAuthnProvider) async throws -> WebAuthnRegistrationResult {
    try await provider.register(
        challenge: Data(repeating: 0x01, count: 32),
        userId: Data(repeating: 0x02, count: 16),
        userName: "tester"
    )
}

private func failure<T: Sendable>(of task: Task<T, Error>) async -> Error? {
    if case .failure(let error) = await task.result { return error }
    XCTFail("expected the request to throw")
    return nil
}

/// Records what the provider does with the controllers it creates, and the
/// timeouts it arms.
@available(iOS 16.0, macOS 13.0, *)
@MainActor
private final class ControllerLog {
    nonisolated let presented = XCTestExpectation(description: "performRequests() called")
    nonisolated let timeouts: AsyncStream<@Sendable () -> Void>
    nonisolated let armedTimeouts: AsyncStream<@Sendable () -> Void>.Continuation
    var performed = 0
    var cancelled = 0
    var delivered = 0
    weak var controller: ASAuthorizationController?
    weak var delegate: (any ASAuthorizationControllerDelegate)?

    init() {
        (timeouts, armedTimeouts) = AsyncStream.makeStream(of: (@Sendable () -> Void).self)
    }

    /// Waits until the provider arms the request's timeout and returns the
    /// closure that fires it.
    nonisolated func nextTimeout() async -> @Sendable () -> Void {
        var iterator = timeouts.makeAsyncIterator()
        guard let fire = await iterator.next() else {
            return { @Sendable in XCTFail("no timeout armed") }
        }
        return fire
    }

    /// Runs after the main-queue work of the request and checks the recorded
    /// calls, the delegate callbacks delivered, and that the request released
    /// its controller and delegate.
    func assertEnded(
        performed: Int,
        cancelled: Int,
        delivered: Int,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(self.performed, performed, "performRequests() calls", file: file, line: line)
        XCTAssertEqual(self.cancelled, cancelled, "cancel() calls", file: file, line: line)
        XCTAssertEqual(self.delivered, delivered, "delegate callbacks delivered", file: file, line: line)
        XCTAssertNil(controller, "controller released", file: file, line: line)
        XCTAssertNil(delegate, "delegate released", file: file, line: line)
    }
}

/// Stands in for the system controller and shows no UI. `cancel()` reports
/// `ASAuthorizationError.canceled` to the delegate before it returns, as the
/// system may. The provider calls it on the main queue only.
@available(iOS 16.0, macOS 13.0, *)
private final class RecordingAuthorizationController: ASAuthorizationController {
    private let log: ControllerLog
    private let errorsOnPerform: [ASAuthorizationError.Code]

    init(request: ASAuthorizationRequest, log: ControllerLog, errorsOnPerform: [ASAuthorizationError.Code]) {
        self.log = log
        self.errorsOnPerform = errorsOnPerform
        super.init(authorizationRequests: [request])
    }

    override func performRequests() {
        nonisolated(unsafe) let controller = self
        MainActor.assumeIsolated { controller.recordPerform() }
    }

    override func cancel() {
        nonisolated(unsafe) let controller = self
        MainActor.assumeIsolated { controller.recordCancel() }
    }

    @MainActor
    private func recordPerform() {
        log.performed += 1
        log.controller = self
        // Holds the delegate across all callbacks, so a callback after the
        // request has ended still reaches it.
        let recipient = autoreleasepool { delegate }
        log.delegate = recipient
        log.presented.fulfill()
        for code in errorsOnPerform { report(code, to: recipient) }
    }

    @MainActor
    private func recordCancel() {
        log.cancelled += 1
        report(.canceled, to: autoreleasepool { delegate })
    }

    @MainActor
    private func report(_ code: ASAuthorizationError.Code, to recipient: (any ASAuthorizationControllerDelegate)?) {
        guard let recipient else { return }
        log.delivered += 1
        autoreleasepool {
            recipient.authorizationController?(controller: self, didCompleteWithError: ASAuthorizationError(code))
        }
    }
}
