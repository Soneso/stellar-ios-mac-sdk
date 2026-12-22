//
//  AppleWebAuthnProvider.swift
//  stellarsdk
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import Foundation
import AuthenticationServices

// ============================================================================
// AppleWebAuthnProvider
// ============================================================================

/// Apple-platform `WebAuthnProvider` backed by `ASAuthorizationPlatformPublicKeyCredentialProvider`.
///
/// Provides passkey registration (secp256r1 key creation via Touch ID / Face ID) and
/// assertion (passkey signing) for iOS 16+ and macOS 13+. Returns
/// ``WebAuthnRegistrationResult`` and ``WebAuthnAuthenticationResult`` respectively.
///
/// On macOS set `presentationContextProvider` before calling `register` or `authenticate`;
/// the system requires a host window reference. iOS handles presentation automatically.
///
/// The host application must declare an `Associated Domains` entitlement
/// (`webcredentials:<rpId>`) and publish a matching AASA file.
/// See `docs/smart-accounts/webauthn-apple.md` for setup details.
///
/// Example:
/// ```swift
/// let provider = try AppleWebAuthnProvider(
///     rpId: "wallet.example.com",
///     rpName: "Example Smart Wallet"
/// )
/// let registration = try await provider.register(
///     challenge: challenge32Bytes,
///     userId: userIdBytes,
///     userName: "user@example.com"
/// )
/// ```
@available(iOS 16.0, macOS 13.0, *)
public final class AppleWebAuthnProvider: NSObject, WebAuthnProvider, @unchecked Sendable {

    // ========================================================================
    // Public Properties
    // ========================================================================

    /// Default operation timeout in milliseconds (60 seconds), used when no
    /// explicit `timeout` is supplied to the initializer or factory.
    public static let defaultTimeoutMs: Int64 = 60_000

    /// WebAuthn Relying Party identifier. Must match an `Associated Domains`
    /// entitlement entry in the host application.
    public let rpId: String

    /// Human-readable Relying Party name. Apple's passkey requests take only the relying
    /// party ID; `rpName` is not sent.
    public let rpName: String

    /// Operation timeout in milliseconds. Applied to both `register` and
    /// `authenticate`; when exceeded, the provider dismisses the passkey sheet
    /// and the call throws `WebAuthnException.RegistrationFailed` or
    /// `WebAuthnException.AuthenticationFailed` respectively.
    public let timeout: Int64

    /// Optional presentation context provider for the underlying
    /// `ASAuthorizationController`.
    ///
    /// On macOS, `ASAuthorizationController` requires a context provider to
    /// supply the window in which to display the passkey UI. Without it the
    /// system fails the request with ASAuthorizationError code 1004. On iOS
    /// the system handles presentation automatically and this property may
    /// remain `nil`.
    ///
    /// The provider holds a strong reference; assign before invoking `register`
    /// or `authenticate`. This property is not synchronized, so mutating it
    /// concurrently with an in-flight call is undefined behavior.
    public var presentationContextProvider: ASAuthorizationControllerPresentationContextProviding?

    // ========================================================================
    // Internal State
    // ========================================================================

    /// Creates the controller for a request on the main queue. Unit tests
    /// replace it with a controller that records `performRequests()` and
    /// `cancel()` and shows no UI.
    internal var makeAuthorizationController: @MainActor (ASAuthorizationRequest) -> ASAuthorizationController = {
        ASAuthorizationController(authorizationRequests: [$0])
    }

    /// Arms the timeout of a request: calls `fire` after the given number of
    /// milliseconds unless the returned task is cancelled first. Unit tests
    /// replace it to fire the timeout themselves.
    internal var armTimeout: @Sendable (Int64, @escaping @Sendable () -> Void) -> Task<Void, Never> = { milliseconds, fire in
        Task.detached {
            // `Task.sleep` throws when the request ends first and stops the watchdog.
            do {
                try await Task.sleep(nanoseconds: UInt64(milliseconds) * 1_000_000)
            } catch {
                return
            }
            fire()
        }
    }

    // ========================================================================
    // Initialization
    // ========================================================================

    /// Initializes a new `AppleWebAuthnProvider`.
    ///
    /// - Parameters:
    ///   - rpId: WebAuthn Relying Party identifier. Must be non-blank.
    ///   - rpName: Human-readable RP name. Must be non-blank. Apple's passkey requests
    ///     take only the relying party ID; `rpName` is not sent.
    ///   - timeout: Operation timeout in milliseconds. Must be strictly
    ///     positive. Defaults to `defaultTimeoutMs` (60000).
    /// - Throws: `SmartAccountConfigurationException.InvalidConfig` when any input fails
    ///   validation.
    public init(
        rpId: String,
        rpName: String,
        timeout: Int64 = AppleWebAuthnProvider.defaultTimeoutMs
    ) throws {
        if rpId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw SmartAccountConfigurationException.invalidConfig(details: "rpId must not be blank")
        }
        if rpName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw SmartAccountConfigurationException.invalidConfig(details: "rpName must not be blank")
        }
        if timeout <= 0 {
            throw SmartAccountConfigurationException.invalidConfig(details: "timeout must be positive")
        }
        self.rpId = rpId
        self.rpName = rpName
        self.timeout = timeout
        super.init()
    }

    /// Throwing convenience factory equivalent to `init(rpId:rpName:timeout:)`.
    ///
    /// - Parameters:
    ///   - rpId: WebAuthn Relying Party identifier.
    ///   - rpName: Human-readable RP name.
    ///   - timeout: Operation timeout in milliseconds. Defaults to
    ///     `defaultTimeoutMs`.
    /// - Returns: A new configured `AppleWebAuthnProvider`.
    /// - Throws: `SmartAccountConfigurationException.InvalidConfig` for invalid inputs.
    public static func create(
        rpId: String,
        rpName: String,
        timeout: Int64 = AppleWebAuthnProvider.defaultTimeoutMs
    ) throws -> AppleWebAuthnProvider {
        return try AppleWebAuthnProvider(rpId: rpId, rpName: rpName, timeout: timeout)
    }

    // ========================================================================
    // WebAuthnProvider — Registration
    // ========================================================================

    public func register(
        challenge: Data,
        userId: Data,
        userName: String
    ) async throws -> WebAuthnRegistrationResult {
        let provider = ASAuthorizationPlatformPublicKeyCredentialProvider(
            relyingPartyIdentifier: rpId
        )
        let request = provider.createCredentialRegistrationRequest(
            challenge: challenge,
            name: userName,
            userID: userId
        )
        // userVerificationPreference left at system default: the UV bit is checked at
        // assertion time (see below), not here. Requesting .direct attestation would
        // break iOS Simulator registration (its authenticators cannot produce statements).

        let authorization = try await performAuthorizationRequest(
            request: request,
            isRegistration: true
        )

        // LCOV_EXCL_START
        guard let registration = authorization.credential
            as? ASAuthorizationPlatformPublicKeyCredentialRegistration
        else {
            throw WebAuthnException.registrationFailed(
                reason: "Unexpected credential type: \(type(of: authorization.credential))"
            )
        }

        let credentialId = registration.credentialID
        guard let attestationObject = registration.rawAttestationObject else {
            throw WebAuthnException.registrationFailed(reason: "Attestation object is null")
        }

        let publicKey: Data
        do {
            publicKey = try SmartAccountUtils.extractPublicKeyFromAttestationObject(
                attestationObject
            )
        } catch {
            throw WebAuthnException.registrationFailed(
                reason: "Failed to extract public key from attestation: \(error.localizedDescription)",
                cause: error
            )
        }

        let authData = WebAuthnCborParser.extractAuthenticatorDataFromAttestation(attestationObject)
        let parsedFlags = WebAuthnCborParser.parseAuthenticatorFlags(authData)

        return WebAuthnRegistrationResult(
            credentialId: credentialId,
            publicKey: publicKey,
            attestationObject: attestationObject,
            transports: ["internal"],
            deviceType: parsedFlags.deviceType,
            backedUp: parsedFlags.backedUp
        )
        // LCOV_EXCL_STOP
    }

    // ========================================================================
    // WebAuthnProvider — Authentication
    // ========================================================================

    public func authenticate(
        challenge: Data,
        allowCredentials: [WebAuthnAllowCredential]?
    ) async throws -> WebAuthnAuthenticationResult {
        let provider = ASAuthorizationPlatformPublicKeyCredentialProvider(
            relyingPartyIdentifier: rpId
        )
        let request = provider.createCredentialAssertionRequest(challenge: challenge)

        // why: on-chain WebAuthn verifier contracts require the User
        // Verification bit to be set and reject assertions with UV=false; a
        // "preferred" preference can return UV=false on macOS even after Touch
        // ID succeeds, so the assertion would be rejected on-chain. Forcing
        // "required" makes the authenticator set the UV bit unconditionally.
        request.userVerificationPreference = .required

        // Restrict the authenticator picker to the supplied credential IDs
        // when provided. Transport hints are intentionally not forwarded —
        // `ASAuthorizationPlatformPublicKeyCredentialDescriptor` has no
        // transport parameter and Apple selects hybrid / cross-device flows
        // at the OS level.
        if let allow = allowCredentials, !allow.isEmpty {
            request.allowedCredentials = allow.map {
                ASAuthorizationPlatformPublicKeyCredentialDescriptor(credentialID: $0.id)
            }
        }

        let authorization = try await performAuthorizationRequest(
            request: request,
            isRegistration: false
        )

        // LCOV_EXCL_START
        guard let assertion = authorization.credential
            as? ASAuthorizationPlatformPublicKeyCredentialAssertion
        else {
            throw WebAuthnException.authenticationFailed(
                reason: "Unexpected credential type: \(type(of: authorization.credential))"
            )
        }

        let credentialId = assertion.credentialID
        guard let authenticatorData = assertion.rawAuthenticatorData else {
            throw WebAuthnException.authenticationFailed(reason: "Authenticator data is null")
        }
        let clientDataJSON = assertion.rawClientDataJSON
        guard let signature = assertion.signature else {
            throw WebAuthnException.authenticationFailed(reason: "Signature is null")
        }

        return WebAuthnAuthenticationResult(
            credentialId: credentialId,
            authenticatorData: authenticatorData,
            clientDataJSON: clientDataJSON,
            signature: signature
        )
        // LCOV_EXCL_STOP
    }

    // ========================================================================
    // Internal — Authorization Request Execution
    // ========================================================================

    /// Bridges Apple's delegate-based `ASAuthorizationController` API to a
    /// Swift Concurrency continuation, applying the configured timeout.
    ///
    /// The controller is created and `performRequests()` is dispatched on the
    /// main queue — `ASAuthorizationController` rejects requests issued from
    /// background threads with ASAuthorizationError code 1004
    /// ("Told not to present authorization sheet"). The first of the delegate
    /// callback, the timeout and the cancellation of the caller's task ends
    /// the request; the timeout and the cancellation dismiss a presented
    /// passkey sheet.
    ///
    /// - Parameters:
    ///   - request: The authorization request to perform.
    ///   - isRegistration: `true` when the call originated from `register`,
    ///     `false` for `authenticate`. Selects the appropriate
    ///     `WebAuthnException` subclass when mapping errors.
    /// - Returns: The successful `ASAuthorization` result.
    /// - Throws: A `WebAuthnException` subclass selected from the underlying
    ///   `NSError` code, a timeout-flavoured failure when the configured
    ///   `timeout` elapses before any callback fires, or `CancellationError`
    ///   when the caller's task is cancelled.
    private func performAuthorizationRequest(
        request: ASAuthorizationRequest,
        isRegistration: Bool
    ) async throws -> ASAuthorization {
        let state = AuthorizationRequestState()
        let timeoutMs = self.timeout
        let providerRef = self

        let outcome = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<AuthorizationOutcome, Never>) in
                state.install(continuation)

                state.setWatchdog(providerRef.armTimeout(timeoutMs) { [weak state] in
                    state?.terminate(with: .timeout)
                })

                // why: `AuthorizationDelegate` is `@MainActor` because
                // `ASAuthorizationControllerDelegate` is itself main-actor
                // isolated on Swift 6. Constructing both the delegate and the
                // controller on the main thread matches Apple's threading
                // contract for `ASAuthorizationController` and ensures the system
                // delivers callbacks on the same actor.
                DispatchQueue.main.async {
                    // The timeout or the caller's cancellation may have ended
                    // the request before this block ran; no sheet is shown then.
                    if state.isFinished { return }

                    let delegate = AuthorizationDelegate(
                        onSuccess: { state.complete(with: .success($0)) },
                        onError: { state.complete(with: .failure($0)) }
                    )
                    let controller = providerRef.makeAuthorizationController(request)
                    controller.delegate = delegate
                    if let presentation = providerRef.presentationContextProvider {
                        controller.presentationContextProvider = presentation
                    }
                    state.attach(controller, delegate)
                    controller.performRequests()
                }
            }
        } onCancel: {
            state.terminate(with: .cancelled)
        }

        switch outcome {
        case .success(let authorization):
            return authorization
        case .failure(let error):
            throw mapAuthorizationError(error, isRegistration: isRegistration)
        case .cancelled:
            throw CancellationError()
        case .timeout:
            let message = "WebAuthn operation timed out after \(timeoutMs)ms"
            if isRegistration {
                throw WebAuthnException.registrationFailed(reason: message)
            } else {
                throw WebAuthnException.authenticationFailed(reason: message)
            }
        }
    }

    // ========================================================================
    // Internal — Error Mapping
    // ========================================================================

    /// Maps an `NSError` returned by `ASAuthorizationController` to the
    /// matching `WebAuthnException` subclass.
    ///
    /// The mapping covers the four canonical `ASAuthorizationError` codes:
    /// - 1001 → `WebAuthnException.Cancelled`
    /// - 1002 → `RegistrationFailed` or `AuthenticationFailed`
    ///   (invalid response)
    /// - 1003 → `WebAuthnException.NotSupported`
    /// - 1004 → `RegistrationFailed` or `AuthenticationFailed`
    ///   (authenticator failure)
    ///
    /// Any other code is treated as a generic registration / authentication
    /// failure carrying the original code in the message.
    internal func mapAuthorizationError(
        _ error: Error,
        isRegistration: Bool
    ) -> WebAuthnException {
        let nsError = error as NSError
        let localized = nsError.localizedDescription
        switch nsError.code {
        case 1001:
            return WebAuthnException.cancelled()
        case 1002:
            let message = "Invalid response from authenticator: \(localized)"
            return isRegistration
                ? WebAuthnException.registrationFailed(reason: message, cause: error)
                : WebAuthnException.authenticationFailed(reason: message, cause: error)
        case 1003:
            return WebAuthnException.notSupported(
                details: "Passkey operation not handled: \(localized)"
            )
        case 1004:
            let message = "Authenticator operation failed: \(localized)"
            return isRegistration
                ? WebAuthnException.registrationFailed(reason: message, cause: error)
                : WebAuthnException.authenticationFailed(reason: message, cause: error)
        default:
            let message = "Authorization error (code \(nsError.code)): \(localized)"
            return isRegistration
                ? WebAuthnException.registrationFailed(reason: message, cause: error)
                : WebAuthnException.authenticationFailed(reason: message, cause: error)
        }
    }
}

// ============================================================================
// AuthorizationOutcome
// ============================================================================

/// Internal sum type capturing one of the four terminal states of a
/// performed authorization request: a successful authorization, a delegate
/// error, the cancellation of the caller's task, or a timeout.
@available(iOS 16.0, macOS 13.0, *)
private enum AuthorizationOutcome: @unchecked Sendable {
    case success(ASAuthorization)
    case failure(Error)
    case cancelled
    case timeout
}

// ============================================================================
// AuthorizationRequestState
// ============================================================================

/// The state of one authorization request: its continuation, the outcome that
/// ends it, the timeout watchdog, and the presented controller with its
/// delegate.
///
/// The first event to claim the outcome ends the request; later events are
/// ignored. The outcome and the continuation are guarded by `lock`. The
/// controller and the delegate are read and written on the main queue only,
/// so the presentation of a request and its dismissal run in order there.
/// The delegate's callbacks hold the state, and the state holds the delegate
/// until the request ends, because `ASAuthorizationController` retains its
/// delegate weakly.
@available(iOS 16.0, macOS 13.0, *)
private final class AuthorizationRequestState: @unchecked Sendable {

    private let lock = NSLock()
    private var continuation: CheckedContinuation<AuthorizationOutcome, Never>?
    private var outcome: AuthorizationOutcome?
    private var watchdog: Task<Void, Never>?
    private var controller: ASAuthorizationController?
    private var delegate: AuthorizationDelegate?

    var isFinished: Bool {
        lock.withLock { outcome != nil }
    }

    /// Installs the continuation, or resumes it at once when the caller's
    /// cancellation ended the request before it was installed.
    func install(_ continuation: CheckedContinuation<AuthorizationOutcome, Never>) {
        let claimed: AuthorizationOutcome? = lock.withLock {
            if outcome == nil { self.continuation = continuation }
            return outcome
        }
        if let claimed { continuation.resume(returning: claimed) }
    }

    /// Keeps the watchdog until the request ends, or stops it at once when the
    /// request has already ended.
    func setWatchdog(_ task: Task<Void, Never>) {
        let finished: Bool = lock.withLock {
            if outcome == nil { watchdog = task }
            return outcome != nil
        }
        if finished { task.cancel() }
    }

    @MainActor
    func attach(_ controller: ASAuthorizationController, _ delegate: AuthorizationDelegate) {
        self.controller = controller
        self.delegate = delegate
    }

    /// Ends the request from the timeout or the caller's cancellation and
    /// dismisses a presented passkey sheet on the main queue.
    func terminate(with outcome: AuthorizationOutcome) {
        guard claim(outcome) else { return }
        DispatchQueue.main.async { self.finish(dismissingSheet: true) }
    }

    /// Ends the request from a delegate callback.
    @MainActor
    func complete(with outcome: AuthorizationOutcome) {
        guard claim(outcome) else { return }
        finish(dismissingSheet: false)
    }

    private func claim(_ outcome: AuthorizationOutcome) -> Bool {
        lock.withLock {
            guard self.outcome == nil else { return false }
            self.outcome = outcome
            return true
        }
    }

    @MainActor
    private func finish(dismissingSheet: Bool) {
        // why: `cancel()` reports the cancellation to the delegate, possibly
        // before it returns; the outcome is already claimed, so the request
        // ignores that callback.
        if dismissingSheet { controller?.cancel() }
        controller = nil
        delegate = nil
        let (pending, pendingWatchdog, result) = lock.withLock {
            defer { continuation = nil; watchdog = nil }
            return (continuation, watchdog, outcome)
        }
        pendingWatchdog?.cancel()
        if let pending, let result { pending.resume(returning: result) }
    }
}

// ============================================================================
// AuthorizationDelegate
// ============================================================================

/// Internal `ASAuthorizationControllerDelegate` adapter that forwards
/// completion callbacks into Swift closures.
///
/// `ASAuthorizationController` retains its delegate weakly, so the request's
/// `AuthorizationRequestState` holds the delegate until the request ends.
// why: `ASAuthorizationControllerDelegate` inherits `@MainActor` isolation on
// Swift 6 toolchains, so the class is annotated `@MainActor` to keep its
// delegate-method conformance compatible; the provider instantiates it on the
// main queue.
@available(iOS 16.0, macOS 13.0, *)
@MainActor
internal final class AuthorizationDelegate: NSObject, ASAuthorizationControllerDelegate {

    private let onSuccess: (ASAuthorization) -> Void
    private let onError: (Error) -> Void

    init(
        onSuccess: @escaping (ASAuthorization) -> Void,
        onError: @escaping (Error) -> Void
    ) {
        self.onSuccess = onSuccess
        self.onError = onError
        super.init()
    }

    func authorizationController(
        controller: ASAuthorizationController,
        didCompleteWithAuthorization authorization: ASAuthorization
    ) {
        onSuccess(authorization) // LCOV_EXCL_LINE
    }

    func authorizationController(
        controller: ASAuthorizationController,
        didCompleteWithError error: Error
    ) {
        onError(error)
    }
}
