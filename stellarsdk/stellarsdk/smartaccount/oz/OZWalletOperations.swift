//
//  OZWalletOperations.swift
//  stellarsdk
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import Foundation
import Security

/// Signed deployment components that a relayer uses to build its own transaction.
public struct OZRelayerDeploymentPayload: Sendable, Hashable {
    /// Base64-encoded host function XDR.
    public let `func`: String
    /// Base64-encoded authorization entry XDR values.
    public let auth: [String]

    /// Creates a deployment payload from encoded components.
    public init(func: String, auth: [String]) {
        self.func = `func`
        self.auth = auth
    }
}

/// Funding outcome, independent of the successful wallet deployment.
public struct OZFundWalletResult: Sendable, Hashable {
    /// Whether funding succeeded.
    public let success: Bool
    /// Funded amount in decimal XLM, present only on success.
    public let amount: String?
    /// Non-empty funding transaction hash, when the submission returned one.
    public let transactionHash: String?
    /// Smart-account error on failure, compared by code and message.
    public let error: SmartAccountException?

    /// Creates a funding outcome and normalizes an empty transaction hash to nil.
    public init(success: Bool, amount: String? = nil, transactionHash: String? = nil,
                error: SmartAccountException? = nil) {
        self.success = success
        self.amount = success ? amount : nil
        self.transactionHash = transactionHash.flatMap { $0.isEmpty ? nil : $0 }
        self.error = success ? nil : error
    }

    /// Compares the funding fields and the error's code and message.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.success == rhs.success && lhs.amount == rhs.amount && lhs.transactionHash == rhs.transactionHash
            && lhs.error?.code == rhs.error?.code && lhs.error?.message == rhs.error?.message
    }

    /// Hashes the funding fields and the error's code and message.
    public func hash(into hasher: inout Hasher) {
        hasher.combine(success)
        hasher.combine(amount)
        hasher.combine(transactionHash)
        hasher.combine(error?.code)
        hasher.combine(error?.message)
    }
}

/// Result of creating a new smart account wallet.
///
/// Carries the credential identifier, the derived contract address, the
/// uncompressed secp256r1 public key, exactly one deployment carrier,
/// and, when auto-submitted, the transaction hash and the write error of the session save.
public struct OZCreateWalletResult: Sendable, Hashable {

    /// Base64URL-encoded WebAuthn credential identifier.
    public let credentialId: String

    /// Smart account contract address (`C…` strkey).
    public let contractId: String

    /// Uncompressed secp256r1 public key (65 bytes starting with `0x04`).
    public let publicKey: Data

    /// Signed deploy envelope for a non-shared deployer keypair with a secret; nil for the shared default deployer or a `deployerSigner`.
    public let signedTransactionXdr: String?

    /// Signed authorization payload for the shared default deployer or a `deployerSigner`; nil for a non-shared deployer keypair with a secret.
    public let relayerPayload: OZRelayerDeploymentPayload?

    /// Funding outcome after confirmed deployment; nil when funding was not attempted.
    public let fundResult: OZFundWalletResult?

    /// Transaction hash assigned at submission time. `nil` when `autoSubmit`
    /// was `false`.
    public let transactionHash: String?

    /// User display name supplied during wallet creation.
    public let nickname: String?

    /// The ``SmartAccountStorageException/WriteFailed`` that the session save threw after the
    /// confirmed creation, compared by code and message; nil when the save returned without an
    /// error or no save was due (`autoSubmit` false). After a confirmed creation with
    /// `autoSubmit`, the kit stays connected to the new wallet whether the save succeeds or
    /// fails. A non-nil error means the session was not confirmed as saved: the wallet stays
    /// usable in this process, but the next app start may not restore it by itself.
    public let sessionSaveError: SmartAccountStorageException?

    public init(
        credentialId: String,
        contractId: String,
        publicKey: Data,
        signedTransactionXdr: String? = nil,
        relayerPayload: OZRelayerDeploymentPayload? = nil,
        fundResult: OZFundWalletResult? = nil,
        transactionHash: String? = nil,
        nickname: String? = nil,
        sessionSaveError: SmartAccountStorageException? = nil
    ) {
        self.credentialId = credentialId
        self.contractId = contractId
        self.publicKey = publicKey
        self.signedTransactionXdr = signedTransactionXdr
        self.relayerPayload = relayerPayload
        self.fundResult = fundResult
        self.transactionHash = transactionHash
        self.nickname = nickname
        self.sessionSaveError = sessionSaveError
    }

    /// Equality compares every field. The `publicKey` field is compared in
    /// constant time so byte-level timing inference is not possible from
    /// equality side channels.
    public static func == (lhs: OZCreateWalletResult, rhs: OZCreateWalletResult) -> Bool {
        guard lhs.credentialId == rhs.credentialId else { return false }
        guard lhs.contractId == rhs.contractId else { return false }
        guard lhs.publicKey.constantTimeEquals(rhs.publicKey) else { return false }
        guard lhs.signedTransactionXdr == rhs.signedTransactionXdr else { return false }
        guard lhs.relayerPayload == rhs.relayerPayload else { return false }
        guard lhs.fundResult == rhs.fundResult else { return false }
        guard lhs.transactionHash == rhs.transactionHash else { return false }
        guard lhs.nickname == rhs.nickname else { return false }
        guard lhs.sessionSaveError?.code == rhs.sessionSaveError?.code,
              lhs.sessionSaveError?.message == rhs.sessionSaveError?.message else { return false }
        return true
    }

    /// Combines every field into the supplied hasher. The `publicKey` field is
    /// hashed by raw byte content so two results with byte-equal public keys
    /// produce the same hash value (matching the constant-time `==` contract).
    public func hash(into hasher: inout Hasher) {
        hasher.combine(credentialId)
        hasher.combine(contractId)
        hasher.combine(publicKey)
        hasher.combine(signedTransactionXdr)
        hasher.combine(relayerPayload)
        hasher.combine(fundResult)
        hasher.combine(transactionHash)
        hasher.combine(nickname)
        hasher.combine(sessionSaveError?.code)
        hasher.combine(sessionSaveError?.message)
    }
}

/// Result of deploying a pending credential when retrying a failed or deferred wallet deployment.
///
/// When auto-submitted, it also carries the transaction hash and the write error of the
/// session save.
public struct OZDeployPendingResult: Sendable, Equatable, Hashable {

    /// Smart account contract address (`C…` strkey).
    public let contractId: String

    /// Signed deploy envelope for a non-shared deployer keypair with a secret; nil for the shared default deployer or a `deployerSigner`.
    public let signedTransactionXdr: String?

    /// Signed authorization payload for the shared default deployer or a `deployerSigner`; nil for a non-shared deployer keypair with a secret.
    public let relayerPayload: OZRelayerDeploymentPayload?

    /// Funding outcome after confirmed deployment; nil when funding was not attempted.
    public let fundResult: OZFundWalletResult?

    /// Transaction hash assigned at submission time. `nil` when `autoSubmit`
    /// was `false`.
    public let transactionHash: String?

    /// The ``SmartAccountStorageException/WriteFailed`` that the session save threw after the
    /// confirmed creation, compared by code and message; nil when the save returned without an
    /// error or no save was due (`autoSubmit` false). After a confirmed creation with
    /// `autoSubmit`, the kit stays connected to the new wallet whether the save succeeds or
    /// fails. A non-nil error means the session was not confirmed as saved: the wallet stays
    /// usable in this process, but the next app start may not restore it by itself.
    public let sessionSaveError: SmartAccountStorageException?

    public init(
        contractId: String,
        signedTransactionXdr: String? = nil,
        relayerPayload: OZRelayerDeploymentPayload? = nil,
        fundResult: OZFundWalletResult? = nil,
        transactionHash: String? = nil,
        sessionSaveError: SmartAccountStorageException? = nil
    ) {
        self.contractId = contractId
        self.signedTransactionXdr = signedTransactionXdr
        self.relayerPayload = relayerPayload
        self.fundResult = fundResult
        self.transactionHash = transactionHash
        self.sessionSaveError = sessionSaveError
    }

    /// Compares every field, the session save error by code and message.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.contractId == rhs.contractId && lhs.signedTransactionXdr == rhs.signedTransactionXdr
            && lhs.relayerPayload == rhs.relayerPayload && lhs.fundResult == rhs.fundResult
            && lhs.transactionHash == rhs.transactionHash
            && lhs.sessionSaveError?.code == rhs.sessionSaveError?.code
            && lhs.sessionSaveError?.message == rhs.sessionSaveError?.message
    }

    /// Hashes every field, the session save error by code and message.
    public func hash(into hasher: inout Hasher) {
        hasher.combine(contractId)
        hasher.combine(signedTransactionXdr)
        hasher.combine(relayerPayload)
        hasher.combine(fundResult)
        hasher.combine(transactionHash)
        hasher.combine(sessionSaveError?.code)
        hasher.combine(sessionSaveError?.message)
    }
}

/// Outcome of a headless ``OZWalletOperations/connectToContract(contractId:)``.
///
/// Carries the verified smart-account contract address. No credential is
/// involved in a headless connection.
public struct OZConnectToContractResult: Sendable, Equatable, Hashable {

    /// Smart account contract address (`C…` strkey) the kit connected to.
    public let contractId: String

    public init(contractId: String) {
        self.contractId = contractId
    }
}

/// Outcome of a connect-wallet operation.
///
/// `connectWallet(options:)` returns one of three results:
/// - `nil`: no valid session and `prompt` was `false`. The caller should show
///   a login UI.
/// - ``OZConnectWalletResult/connected(credentialId:contractId:restoredFromSession:)``:
///   a single contract was resolved for the credential. The kit's connected
///   state has been set and the session has been saved. When the passkey's approved
///   record belongs to another wallet, the kit clears the stored session and connects
///   without one.
/// - ``OZConnectWalletResult/ambiguous(credentialId:candidates:)``: several
///   addresses derived from the passkey and the accepted deployers hold a wallet.
///   The kit's connected state has NOT been set; the caller must let the user pick
///   a candidate and re-call `connectWallet(options:)` with the chosen contract id.
public enum OZConnectWalletResult: Sendable, Equatable, Hashable {

    /// A single contract was resolved for the credential.
    case connected(credentialId: String, contractId: String, restoredFromSession: Bool)

    /// Several derived addresses of the credential hold a wallet; the candidates are
    /// unverified until a connect to one of them succeeds. The caller must let the user
    /// pick a candidate.
    case ambiguous(credentialId: String, candidates: [String])

    /// Base64URL-encoded credential identifier carried by both arms.
    public var credentialId: String {
        switch self {
        case .connected(let credentialId, _, _): return credentialId
        case .ambiguous(let credentialId, _): return credentialId
        }
    }
}

/// Result of standalone passkey authentication, typically used for multi-signer
/// operations that need a signature without a connected wallet.
public struct OZAuthenticatePasskeyResult: Sendable, Hashable {

    /// Base64URL-encoded credential identifier.
    public let credentialId: String

    /// Normalised WebAuthn signature produced during the ceremony.
    public let signature: OZWebAuthnSignature

    /// Stored secp256r1 public key (65 bytes) when the credential is present in
    /// local storage. Empty `Data` otherwise; callers can resolve the key
    /// through the wallet's context rules on chain when needed.
    public let publicKey: Data

    public init(
        credentialId: String,
        signature: OZWebAuthnSignature,
        publicKey: Data
    ) {
        self.credentialId = credentialId
        self.signature = signature
        self.publicKey = publicKey
    }

    /// Equality compares every field. The `publicKey` field is compared in
    /// constant time.
    public static func == (lhs: OZAuthenticatePasskeyResult, rhs: OZAuthenticatePasskeyResult) -> Bool {
        guard lhs.credentialId == rhs.credentialId else { return false }
        guard lhs.signature == rhs.signature else { return false }
        guard lhs.publicKey.constantTimeEquals(rhs.publicKey) else { return false }
        return true
    }

    /// Combines every field into the supplied hasher. The `publicKey` field is
    /// hashed by raw byte content so two results with byte-equal public keys
    /// produce the same hash value (matching the constant-time `==` contract).
    public func hash(into hasher: inout Hasher) {
        hasher.combine(credentialId)
        hasher.combine(signature)
        hasher.combine(publicKey)
    }
}

/// Options controlling how ``OZWalletOperations/connectWallet(options:)`` resolves the credential and contract.
///
/// All fields default to permissive values so a zero-argument call performs a
/// silent session check.
///
/// | Configuration | Behaviour |
/// | --- | --- |
/// | (default) | Restore session if valid; return `nil` otherwise. |
/// | `credentialId`, optionally with `contractId` | Direct connect, skip the session check; WebAuthn without this device's approval of the wallet. |
/// | `fresh = true` | Skip the session, always trigger WebAuthn. |
/// | `prompt = true` | Restore session if valid, trigger WebAuthn otherwise. |
/// | `fresh = true, prompt = true` | `fresh` takes priority; always WebAuthn. |
public struct OZConnectWalletOptions: Sendable, Equatable, Hashable {

    /// Connect directly using this credential identifier (Base64URL-encoded).
    /// When provided alone, the wallet is the one of the stored record or, without one,
    /// the wallet at an address derived from the credential and an accepted deployer.
    public let credentialId: String?

    /// Connect directly to this contract address (`C…` strkey). Must be used
    /// with ``credentialId``.
    public let contractId: String?

    /// Force fresh WebAuthn authentication, skipping the session-restore step; with
    /// ``credentialId`` it prompts the passkey also when this device approved the wallet.
    public let fresh: Bool

    /// When `true`, trigger WebAuthn authentication if no valid session exists.
    /// When `false` (default), `connectWallet` returns `nil` when no session
    /// can be restored.
    public let prompt: Bool

    public init(
        credentialId: String? = nil,
        contractId: String? = nil,
        fresh: Bool = false,
        prompt: Bool = false
    ) {
        self.credentialId = credentialId
        self.contractId = contractId
        self.fresh = fresh
        self.prompt = prompt
    }
}

/// Wallet-lifecycle operations for OpenZeppelin Smart Accounts.
///
/// Handles wallet creation (WebAuthn registration + deterministic contract
/// derivation + deploy-transaction build and submission), wallet connection
/// (session restore and the verified passkey connect), standalone passkey
/// authentication, and retry of a previously deferred or failed deployment.
///
/// Instances are constructed by ``OZSmartAccountKit`` and accessed through
/// `kit.walletOperations`.
///
/// Public async throwing calls end with `CancellationError` when the caller's task is cancelled.
public final class OZWalletOperations: OZManagerHelpers, @unchecked Sendable {

    // MARK: - Stored properties

    let kit: OZSmartAccountKitProtocol
    private let sleep: @Sendable (UInt64) async throws -> Void

    // MARK: - Initialization

    /// Internal initializer; instances are constructed by `OZSmartAccountKit`.
    internal init(
        kit: OZSmartAccountKitProtocol,
        sleep: @escaping @Sendable (UInt64) async throws -> Void = { try await Task.sleep(nanoseconds: $0) }
    ) {
        self.kit = kit
        self.sleep = sleep
    }

    /// Shortcut to the kit's credential manager.
    private var credentialManager: OZCredentialManagerProtocol {
        return kit.credentialManagerProtocol
    }

    /// Creates a new smart-account wallet backed by a fresh WebAuthn credential.
    ///
    /// Registers a passkey, derives the deterministic contract address, builds
    /// and signs the deployment, and optionally submits it. A non-shared deployer keypair with
    /// a secret returns a signed envelope; the shared default deployer and a `deployerSigner`
    /// return a signed authorization payload and require a relayer for auto-submission.
    ///
    /// The stored credential is written once, as primary. Once the network confirms that
    /// the submitted transaction holds exactly this wallet creation, in a ledger, the record
    /// becomes this device's approval of the wallet (`.deployed` with `birthWasmHash`);
    /// only then does the kit connect, emit
    /// ``OZSmartAccountEvent/walletConnected(contractId:credentialId:)``, save a session and
    /// fund. When the session save throws ``SmartAccountStorageException/WriteFailed``, the call
    /// still funds and returns, and `sessionSaveError` holds that error; an adapter error that is
    /// not a storage exception arrives there as `WriteFailed` with the adapter error as `cause`. A
    /// failed approval write, a ``SmartAccountStorageException/ReadFailed`` of the save and a
    /// cancellation still throw. A non-nil `sessionSaveError` means the session was not confirmed
    /// as saved: the wallet stays usable in this process, but the next app start may not restore
    /// it by itself. With `autoSubmit: false` the kit does not connect,
    /// and the record holds the hash of a returned signed envelope.
    ///
    /// - Parameters:
    ///   - userName: Display name persisted with the credential.
    ///   - autoSubmit: When `true`, submits the deploy transaction immediately
    ///     (default `false`). The result carries either `signedTransactionXdr` or
    ///     `relayerPayload` for external submission when false.
    ///   - autoFund: Fund the freshly deployed wallet via Friendbot (testnet
    ///     only). Requires `nativeTokenContract != nil`; runs only with `autoSubmit`.
    ///     Failures are returned in `fundResult`, except cancellation and refused code.
    ///   - nativeTokenContract: Native token (XLM SAC) contract address used
    ///     when `autoFund = true`.
    ///   - forceMethod: Optional submission-method override.
    ///   - policies: Policies to install on the new wallet's default context
    ///     rule at deploy time, keyed by policy contract address with the
    ///     install-param ScVal as the value. `nil` (default) uses
    ///     ``OZSmartAccountConfig/defaultPolicies``; a non-`nil` map overrides
    ///     it and must be `defaultPolicies` or one of
    ///     ``OZSmartAccountConfig/acceptedPolicySets``. Validated before the passkey
    ///     ceremony. Maximum ``OZConstants/maxPolicies``.
    /// - Returns: ``OZCreateWalletResult`` describing the new wallet.
    /// - Throws: ``WebAuthnException``, ``SmartAccountValidationException``,
    ///   ``SmartAccountTransactionException``, ``SmartAccountCredentialException``,
    ///   ``SmartAccountStorageException``. ``SmartAccountWalletException/CodeNotAccepted``
    ///   if the deployed account runs code that is not in
    ///   ``OZSmartAccountConfig/acceptedWasmHashes``; checked when funding waits for the
    ///   deployed instance.
    ///   ``SmartAccountTransactionException/SubmissionFailed`` if the confirmed
    ///   transaction does not hold exactly the wallet creation this call built, and before
    ///   the passkey ceremony if the deployer holds no secret key and no `deployerSigner` is set.
    ///   `CancellationError` when the surrounding task is cancelled, in place of any other error.
    public func createWallet(
        userName: String = "Smart Account User",
        autoSubmit: Bool = false,
        autoFund: Bool = false,
        nativeTokenContract: String? = nil,
        forceMethod: OZSubmissionMethod? = nil,
        policies: [String: SCValXDR]? = nil
    ) async throws -> OZCreateWalletResult {
        return try await endingCancelledCallAsCancellation {
            try await performCreateWallet(
                userName: userName,
                autoSubmit: autoSubmit,
                autoFund: autoFund,
                nativeTokenContract: nativeTokenContract,
                forceMethod: forceMethod,
                policies: policies
            )
        }
    }

    /// Body of ``createWallet(userName:autoSubmit:autoFund:nativeTokenContract:forceMethod:policies:)``.
    private func performCreateWallet(
        userName: String,
        autoSubmit: Bool,
        autoFund: Bool,
        nativeTokenContract: String?,
        forceMethod: OZSubmissionMethod?,
        policies: [String: SCValXDR]?
    ) async throws -> OZCreateWalletResult {
        guard let webauthnProvider = kit.config.webauthnProvider else {
            throw WebAuthnException.notSupported(
                details: "No WebAuthnProvider configured. Set webauthnProvider in config before calling createWallet()."
            )
        }

        // Validate autoFund's nativeTokenContract requirement before any side effect.
        if autoFund && nativeTokenContract == nil {
            throw SmartAccountValidationException.invalidInput(
                field: "nativeTokenContract",
                reason: "nativeTokenContract is required when autoFund is true"
            )
        }

        // Resolve and validate constructor policies before the passkey ceremony,
        // so an invalid policy config never orphans a freshly created credential.
        let effectivePolicies = policies ?? kit.config.defaultPolicies
        try requireValidPolicies(effectivePolicies)
        try OZBirthProfile.requireAcceptedPolicies(effectivePolicies, config: kit.config)
        // Resolve the deployer before registration so cancellation cannot discard a completed ceremony.
        let deployer = try await kit.getDeployer()
        try requireDeployerCanSign(deployer)
        if autoSubmit { try await requireDeploymentRelayer(deployer: deployer, forceMethod: forceMethod) }

        let challengeData = try OZWalletOperations.secureRandomData(count: 32)
        let userIdData = try OZWalletOperations.secureRandomData(count: 32)

        // A cancelled call shows no passkey prompt.
        try Task.checkCancellation()
        let registrationResult: WebAuthnRegistrationResult
        do {
            registrationResult = try await webauthnProvider.register(
                challenge: challengeData,
                userId: userIdData,
                userName: userName
            )
        } catch let error as WebAuthnException {
            throw error
        } catch {
            throw WebAuthnException.registrationFailed(
                reason: SmartAccountException.messageOf(error) ?? "WebAuthn registration failed",
                cause: error
            )
        }

        let publicKey = try SmartAccountUtils.extractPublicKeyFromRegistration(registrationResult)

        try OZBirthProfile.requireCreatableKeyData(publicKey + registrationResult.credentialId)

        let contractId: String
        do {
            contractId = try SmartAccountUtils.deriveContractAddress(
                credentialId: registrationResult.credentialId,
                deployerPublicKey: deployer.accountId,
                networkPassphrase: kit.config.networkPassphrase
            )
        } catch let error as SmartAccountValidationException {
            throw error
        } catch let error as SmartAccountTransactionException {
            throw error
        } catch {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Failed to derive contract address: \(SmartAccountException.messageOf(error) ?? "unknown")",
                cause: error
            )
        }

        let credentialIdBase64url = registrationResult.credentialId.base64URLEncodedString()

        let credential: OZStoredCredential
        do {
            credential = try await credentialManager.createPendingCredentialUnchecked(
                credentialId: credentialIdBase64url,
                publicKey: publicKey,
                contractId: contractId,
                nickname: userName,
                transports: registrationResult.transports,
                deviceType: registrationResult.deviceType,
                backedUp: registrationResult.backedUp,
                isPrimary: true
            )
        } catch let error as SmartAccountCredentialException {
            throw error
        } catch let error as SmartAccountStorageException {
            throw error
        } catch let error as CancellationError {
            throw error
        } catch {
            throw SmartAccountStorageException.writeFailed(
                key: credentialIdBase64url,
                cause: error
            )
        }

        kit.events.emit(.credentialCreated(credential: credential))

        // A call cancelled during the ceremony keeps the stored credential and builds nothing.
        try Task.checkCancellation()
        let built = try await buildCreateContractTransaction(
            publicKey: publicKey,
            credentialId: registrationResult.credentialId,
            credentialIdBase64url: credentialIdBase64url,
            contractId: contractId,
            policies: effectivePolicies,
            forceMethod: forceMethod
        )

        let submission = try await submitOrRecordDeploy(
            built: built, contractId: contractId, credentialIdBase64url: credentialIdBase64url,
            autoSubmit: autoSubmit, autoFund: autoFund, nativeTokenContract: nativeTokenContract,
            forceMethod: forceMethod
        )

        return OZCreateWalletResult(
            credentialId: credentialIdBase64url,
            contractId: contractId,
            publicKey: publicKey,
            signedTransactionXdr: built.envelopeXdr,
            relayerPayload: try built.relayerPayload,
            fundResult: submission?.fundResult,
            transactionHash: submission?.hash,
            nickname: userName,
            sessionSaveError: submission?.sessionSaveError
        )
    }

    /// Output of ``buildCreateContractTransaction(publicKey:credentialId:credentialIdBase64url:contractId:policies:forceMethod:)``.
    /// Carries the simulation transaction and the creation arguments expected in confirmation.
    /// A non-shared deployer keypair with a secret returns an envelope; the shared default
    /// deployer and a `deployerSigner` return a signed authorization payload and no envelope.
    private struct BuiltDeploy {
        let transaction: Transaction
        let envelopeXdr: String?
        let authorization: DeployAuthorization?
        let createContractArgs: CreateContractV2ArgsXDR

        var relayerPayload: OZRelayerDeploymentPayload? {
            get throws {
                guard let authorization else { return nil }
                return OZRelayerDeploymentPayload(
                    func: Data(try XDREncoder.encode(authorization.function)).base64EncodedString(),
                    auth: [Data(try XDREncoder.encode(authorization.entry)).base64EncodedString()])
            }
        }
    }

    private typealias DeployAuthorization = (function: HostFunctionXDR, entry: SorobanAuthorizationEntryXDR)

    /// Builds the deploy carrier. A non-shared deployer keypair with a secret returns a signed
    /// envelope; the shared default deployer and a `deployerSigner` return a signed
    /// authorization payload and no envelope.
    /// When the build raises an error, marks the pending credential as failed while the
    /// task is not cancelled, unless `contractId` already holds a contract.
    ///
    /// - Parameters:
    ///   - publicKey: 65-byte uncompressed secp256r1 public key extracted from
    ///     the WebAuthn registration.
    ///   - credentialId: Raw credential identifier (not Base64URL encoded).
    ///   - credentialIdBase64url: Base64URL-encoded credential identifier used
    ///     for credential-manager bookkeeping.
    ///   - contractId: The address the deployment creates.
    ///   - policies: Resolved constructor policies keyed by policy contract
    ///     address, encoded into the deploy transaction's constructor args.
    ///   - forceMethod: Optional submission-method override forwarded to the
    ///     underlying build helper.
    /// - Returns: ``BuiltDeploy`` carrying the built `Transaction`, its
    ///   envelope or signed authorization payload, and the expected `CreateContractV2ArgsXDR`.
    /// - Throws: ``SmartAccountTransactionException``, ``WebAuthnException``,
    ///   ``SmartAccountValidationException``, `CancellationError`.
    private func buildCreateContractTransaction(
        publicKey: Data,
        credentialId: Data,
        credentialIdBase64url: String,
        contractId: String,
        policies: [String: SCValXDR],
        forceMethod: OZSubmissionMethod?
    ) async throws -> BuiltDeploy {
        let built: (transaction: Transaction, authorization: DeployAuthorization?, createContractArgs: CreateContractV2ArgsXDR)
        do {
            built = try await buildDeployTransaction(
                publicKey: publicKey,
                credentialId: credentialId,
                policies: policies,
                forceMethod: forceMethod
            )
        } catch {
            try await recordDeploymentFailure(
                credentialId: credentialIdBase64url, contractId: contractId,
                reason: SmartAccountException.messageOf(error) ?? "Build failed"
            )
            if let smartError = error as? SmartAccountException {
                throw smartError
            }
            throw SmartAccountTransactionException.submissionFailed(
                reason: "Failed to build deploy transaction: \(SmartAccountException.messageOf(error) ?? "unknown")",
                cause: error
            )
        }
        let envelopeXdr: String?
        do {
            envelopeXdr = built.authorization == nil ? try built.transaction.encodedEnvelope() : nil
        } catch {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Failed to encode envelope: \(SmartAccountException.messageOf(error) ?? "unknown")",
                cause: error
            )
        }
        return BuiltDeploy(
            transaction: built.transaction,
            envelopeXdr: envelopeXdr,
            authorization: built.authorization,
            createContractArgs: built.createContractArgs
        )
    }

    /// With `autoSubmit`, submits the built deployment; once the network confirms it, the
    /// credential holds the approval, then the kit connects, saves the session and optionally
    /// funds the wallet. Without, stores the hash of a returned envelope on the credential.
    ///
    /// - Returns: Deployment transaction hash, optional funding outcome and the write error of
    ///   the session save; `nil` without `autoSubmit`.
    /// - Throws: ``SmartAccountTransactionException``, ``SmartAccountValidationException``,
    ///   ``SmartAccountStorageException``, ``WebAuthnException``, `CancellationError`.
    private func submitOrRecordDeploy(
        built: BuiltDeploy,
        contractId: String,
        credentialIdBase64url: String,
        autoSubmit: Bool,
        autoFund: Bool,
        nativeTokenContract: String?,
        forceMethod: OZSubmissionMethod?
    ) async throws -> (hash: String, fundResult: OZFundWalletResult?, sessionSaveError: SmartAccountStorageException?)? {
        guard autoSubmit else {
            if built.authorization == nil {
                try await recordDeployment(credentialId: credentialIdBase64url, updates: OZStoredCredentialUpdate(
                    deploymentTransactionHash: try envelopeHash(built)))
            }
            return nil
        }
        let transactionHash = try await submitDeployTransaction(
            built: built,
            credentialIdBase64url: credentialIdBase64url,
            contractId: contractId,
            forceMethod: forceMethod
        )

        let sessionSaveError = try await connectAndSaveSession(
            credentialId: credentialIdBase64url,
            contractId: contractId
        )

        var fundResult: OZFundWalletResult?
        if autoFund, let nativeTokenContract {
            fundResult = try await fundDeployedWallet(
                contractId: contractId, nativeTokenContract: nativeTokenContract, forceMethod: forceMethod)
        }
        return (transactionHash, fundResult, sessionSaveError)
    }

    /// Connects to an existing smart-account wallet.
    ///
    /// Returns ``OZConnectWalletResult`` on success, or `nil` when no session restores and
    /// `options.prompt == false`. The non-`nil` result is either an
    /// ``OZConnectWalletResult/connected(credentialId:contractId:restoredFromSession:)`` arm
    /// (kit state set) or an ``OZConnectWalletResult/ambiguous(credentialId:candidates:)``
    /// arm (several addresses derived from the passkey hold a wallet; kit state NOT set, the
    /// caller lets the user pick).
    ///
    /// Every passkey connect checks the wallet: its code against
    /// ``OZSmartAccountConfig/acceptedWasmHashes``, its birth, and the passkey's context rule
    /// on chain (rule 0 for the passkey that created the wallet, the stored rule for an added
    /// one), which must be unexpired and hold the passkey exactly once. When this device holds
    /// its approval of the wallet, or the marker of a passkey it added, no history is read and
    /// no assertion is needed. Otherwise the wallet's creation transaction is verified against
    /// the accepted deployers, ``OZSmartAccountConfig/acceptedBirthWasmHashes`` and policy
    /// sets, the hash coming from the stored record or the indexer, and a fresh passkey
    /// assertion is verified by simulating the configured WebAuthn verifier; a verified connect
    /// stores the approval. A connect by credential ID prompts the passkey only then, or with
    /// `fresh`.
    ///
    /// A session without the approval or the marker stays stored, expired or not, and the
    /// restore makes no network read: a connection with its credential and contract ends, then
    /// `walletDisconnected` is emitted; without `prompt` the call then returns `nil`. An
    /// expired session with the approval or the marker, and a restore that ends with
    /// `ProvenanceUnverified`, `OwnershipUnverified`, `CodeNotAccepted` or `NotFound` end the
    /// session: it is cleared, a connection with its credential and contract ends, then
    /// `sessionExpired` is emitted for an expired session and `walletDisconnected` when the
    /// connection ended; without `prompt` the call then returns `nil`. A connection that
    /// replaced the restored one while the restore ran stays, as does a stored session
    /// replaced before the restore reads it a second time; a session saved after that read
    /// can be cleared. Other errors propagate without this
    /// cleanup, and a failed storage call leaves the stored session as the adapter left it.
    /// A connect by prompt or by IDs refused for a wallet ends the connection to that wallet
    /// and removes its session.
    ///
    /// A connect saves the session before it connects the kit and emits `walletConnected`; a
    /// cancellation that arrives after the session write ends the call once the kit is
    /// connected and the event emitted. A connect that keeps an approved record of another
    /// wallet clears the session and connects without saving one.
    ///
    /// - Parameter options: Connect-wallet options. Defaults to a silent
    ///   session-only restore.
    /// - Returns: ``OZConnectWalletResult`` or `nil`.
    /// - Throws: ``WebAuthnException`` (passkey ceremony),
    ///   ``SmartAccountWalletException/ProvenanceUnverified`` (birth not verified),
    ///   ``SmartAccountWalletException/OwnershipUnverified`` (passkey not proven),
    ///   ``SmartAccountWalletException/IndexerBehind``, ``SmartAccountWalletException/NotFound``,
    ///   ``SmartAccountWalletException/CodeNotAccepted``, ``SmartAccountValidationException``
    ///   (options validation), ``SmartAccountTransactionException`` (RPC failure),
    ///   ``SmartAccountIndexerException`` (indexer request failure),
    ///   ``SmartAccountStorageException`` (storage failure; a failed session write or clear
    ///   keeps the previous connection and emits no event). A failed request keeps the session.
    public func connectWallet(
        options: OZConnectWalletOptions = OZConnectWalletOptions()
    ) async throws -> OZConnectWalletResult? {
        return try await endingCancelledCallAsCancellation {
            try await performConnectWallet(options: options)
        }
    }

    private func performConnectWallet(
        options: OZConnectWalletOptions
    ) async throws -> OZConnectWalletResult? {
        if let credentialId = options.credentialId {
            return try await connectPasskey(
                credentialId: credentialId, namedContract: options.contractId, assertion: nil, fresh: options.fresh)
        }
        if options.contractId != nil {
            throw SmartAccountValidationException.invalidInput(
                field: "contractId",
                reason: "contractId option requires credentialId to be provided"
            )
        }
        if !options.fresh, let restored = try await restoreSession() {
            return restored
        }
        if !options.fresh && !options.prompt {
            return nil
        }
        let assertion = try await assertions.obtain(credentialId: nil, transports: nil)
        return try await connectPasskey(
            credentialId: assertion.credentialId, namedContract: nil, assertion: assertion, fresh: false)
    }

    private var assertions: OZAssertionVerification {
        return OZAssertionVerification(kit: kit)
    }

    /// Restores the stored session. A session whose credential has neither this device's
    /// approval of the wallet nor an addition marker stays stored, expired or not, since its
    /// restore would need a passkey prompt; a connection with its credential and contract that
    /// has not changed since the restore began ends with `walletDisconnected`. An expired
    /// session with either, and a restore refused for its wallet or ending with `NotFound`, end
    /// the session as ``endStaleSession(_:generation:expired:)`` describes. Other errors
    /// propagate and keep the session and the connection.
    ///
    /// - Returns: The restored connection, or `nil` when no session restores.
    private func restoreSession() async throws -> OZConnectWalletResult? {
        let generation = kit.connectionGeneration
        guard let session = try await readSession() else {
            return nil
        }
        let record = try await credentialManager.getCredential(credentialId: session.credentialId)
        guard let record, record.contractOrNil == session.contractId,
              record.isApproved(for: session.contractId) || record.isAdditionMarker else {
            // The session stays: it may be the only stored copy of the wallet's address.
            try Task.checkCancellation()
            if kit.endConnection(atGeneration: generation, credentialId: session.credentialId, contractId: session.contractId) {
                kit.events.emit(.walletDisconnected(contractId: session.contractId))
            }
            return nil
        }
        if session.isExpired {
            try await endStaleSession(session, generation: generation, expired: true)
            return nil
        }
        do {
            let result = try await connectPasskey(
                credentialId: session.credentialId, namedContract: session.contractId, assertion: nil, fresh: false,
                restoring: true)
            return .connected(credentialId: result.credentialId, contractId: session.contractId, restoredFromSession: true)
        } catch where OZWalletOperations.refusesWallet(error) || error is SmartAccountWalletException.NotFound {
            try await endStaleSession(session, generation: generation, expired: false)
            return nil
        }
    }

    /// Clears the restored `session` and ends a connection with its credential and contract,
    /// then emits `sessionExpired` for an `expired` session and `walletDisconnected` when the
    /// connection ended. Does nothing when the connection state changed since `generation` or
    /// the stored session, read a second time, is no longer `session`.
    ///
    /// - Throws: `CancellationError` before any step; ``SmartAccountStorageException`` and the
    ///   adapter's error when the session cannot be read or cleared, with the connection kept,
    ///   no event emitted, and the stored session as the adapter left it.
    private func endStaleSession(_ session: OZStoredSession, generation: UInt64, expired: Bool) async throws {
        try Task.checkCancellation()
        guard kit.connectionGeneration == generation,
              try await readSession() == session,
              kit.connectionGeneration == generation else {
            return
        }
        // No lock spans storage and the connection state: a session saved after the read above
        // is cleared while its connection stays.
        try await kit.getStorage().clearSession()
        let ended = kit.endConnection(
            atGeneration: generation, credentialId: session.credentialId, contractId: session.contractId)
        if expired {
            kit.events.emit(.sessionExpired(contractId: session.contractId, credentialId: session.credentialId))
        }
        if ended {
            kit.events.emit(.walletDisconnected(contractId: session.contractId))
        }
    }

    /// Reads the stored session.
    ///
    /// - Throws: ``SmartAccountStorageException/ReadFailed`` when the read fails.
    private func readSession() async throws -> OZStoredSession? {
        do {
            return try await kit.getStorage().getSession()
        } catch let error as SmartAccountStorageException {
            throw error
        } catch {
            throw SmartAccountStorageException.readFailed(key: "session", cause: error)
        }
    }

    /// Whether `error` refuses the wallet a connect was for, which ends the connection to it.
    private static func refusesWallet(_ error: Error) -> Bool {
        return error is SmartAccountWalletException.ProvenanceUnverified
            || error is SmartAccountWalletException.OwnershipUnverified
            || error is SmartAccountWalletException.CodeNotAccepted
    }

    /// A passkey connect: by prompt (with its `assertion`), by explicit IDs, or as a session
    /// restore.
    ///
    /// Local refusals come before any network read: a named wallet off the derived addresses
    /// and off the passkey's record, and a record of neither kind. Then the wallet's code is
    /// checked, and its birth: an approved record or an addition marker needs no history,
    /// otherwise the creation transaction is verified. The passkey's context rule is read on
    /// chain. A connect without the approval needs a fresh verified assertion, and every
    /// assertion is verified. A verified birth-signer connect saves the approved record,
    /// a confirmed addition marker becomes approved, before the session is saved. A refusal
    /// ends the connection to the refused wallet, except when `restoring`, where the session
    /// restore ends it.
    private func connectPasskey(
        credentialId rawCredentialId: String,
        namedContract: String?,
        assertion: OZFreshAssertion?,
        fresh: Bool,
        restoring: Bool = false
    ) async throws -> OZConnectWalletResult {
        let credentialId = try OZCredentialId.canonical(rawCredentialId)
        if let namedContract {
            try requireContractAddress(namedContract, fieldName: "contractId")
        }
        let credentialIdBytes = try Data(base64URLEncoded: credentialId)
        let record = try await credentialManager.getCredential(credentialId: credentialId)
        let derived = try await kit.config.derivedAddresses(credentialId: credentialIdBytes)
        do {
            return try await connectPasskey(
                credentialId: credentialId, credentialIdBytes: credentialIdBytes, record: record,
                derived: derived, namedContract: namedContract, assertion: assertion, fresh: fresh,
                restoring: restoring)
        } catch let error as SmartAccountWalletException where OZWalletOperations.refusesWallet(error) {
            if !restoring, let contractId = OZWalletOperations.refusedContract(error) {
                try Task.checkCancellation()
                await kit.dropRefusedWallet(contractId: contractId)
            }
            throw error
        }
    }

    private static func refusedContract(_ error: SmartAccountWalletException) -> String? {
        switch error {
        case let error as SmartAccountWalletException.ProvenanceUnverified: return error.contractId
        case let error as SmartAccountWalletException.OwnershipUnverified: return error.contractId
        case let error as SmartAccountWalletException.CodeNotAccepted: return error.contractId
        default: return nil
        }
    }

    private func connectPasskey(
        credentialId: String,
        credentialIdBytes: Data,
        record: OZStoredCredential?,
        derived: [String],
        namedContract: String?,
        assertion: OZFreshAssertion?,
        fresh: Bool,
        restoring: Bool
    ) async throws -> OZConnectWalletResult {
        if let namedContract, !derived.contains(namedContract), record?.contractOrNil != namedContract {
            throw SmartAccountWalletException.provenanceUnverified(
                contractId: namedContract, reason: .notDerivedAddress,
                details: "the wallet is neither at an address derived from this passkey and an accepted deployer nor the wallet of its stored record; list the deployer in acceptedDeployers, or confirm the passkey with confirmPasskeySigner on a device where the wallet is verified")
        }
        // A record counts for this connect only when it names the target, or names no wallet
        // and the derived addresses find the target.
        let counted = record.flatMap { $0.contractOrNil == (namedContract ?? $0.contractOrNil) ? $0 : nil }
        if let counted, let contract = counted.contractOrNil, counted.kind(derivedAddresses: derived) == .neither {
            throw SmartAccountWalletException.ownershipUnverified(
                contractId: contract, credentialId: credentialId,
                details: "the stored record names a wallet off this passkey's derived addresses without a context rule; list the deployer in acceptedDeployers, or confirm the passkey with confirmPasskeySigner")
        }

        let target: String
        let instance: (entry: LedgerEntry, latestLedger: Int)
        if let known = namedContract ?? counted?.contractOrNil {
            target = known
            instance = try await readInstance(contractId: known)
        } else {
            switch try await walletsAtDerivedAddresses(derived) {
            case .none:
                throw SmartAccountWalletException.notFound(
                    identifier: credentialId + " (no wallet exists at an address derived from this passkey; a passkey added to a wallet connects after confirmPasskeySigner, and connectToContract connects by address)")
            case .one(let contractId, let found):
                target = contractId
                instance = found
            case .several(let contractIds):
                return .ambiguous(credentialId: credentialId, candidates: contractIds)
            }
        }
        try await checkAcceptedCode(contractId: target, entry: instance.entry, restoring: restoring)

        let birth = try await connectBirth(
            record: counted, target: target, credentialId: credentialIdBytes, latestLedger: instance.latestLedger)
        let signer = try OZExternalSigner(
            verifierAddress: kit.config.webauthnVerifierAddress, keyData: birth.publicKey + credentialIdBytes)
        guard let read = try await kit.transactionOperations.readContextRule(contractId: target, ruleId: birth.ruleId),
              read.rule.holdsExactly(signer, latestLedger: read.latestLedger) else {
            throw SmartAccountWalletException.ownershipUnverified(
                contractId: target, credentialId: credentialId,
                details: "context rule \(birth.ruleId) does not exist, has expired, or does not hold this passkey exactly once")
        }

        var proof = assertion
        if proof == nil && (!birth.approvedLocally || fresh) {
            proof = try await assertions.obtain(credentialId: credentialIdBytes, transports: record?.transports)
        }
        if let proof {
            try await assertions.verify(proof, keyData: signer.keyData, contractId: target)
        }

        if let approval = birth.approval(record: record, credentialId: credentialId, target: target) {
            try await credentialManager.saveRecord(approval)
        } else if record?.holdsApproval == true && record?.contractOrNil != target {
            // A second wallet of this passkey: the approval of the other wallet stays, and
            // the passkey prompts for this one on every connect.
            try Task.checkCancellation()
            try await kit.getStorage().clearSession()
            try connect(credentialId: credentialId, contractId: target)
            return .connected(credentialId: credentialId, contractId: target, restoredFromSession: false)
        }
        try Task.checkCancellation()
        try await saveSession(credentialId: credentialId, contractId: target)
        // With the session saved, the connection and its event follow even when the caller cancels.
        commitConnection(credentialId: credentialId, contractId: target)
        return .connected(credentialId: credentialId, contractId: target, restoredFromSession: false)
    }

    /// The birth facts a passkey connect works with.
    private struct ConnectBirth {
        let wasmHash: String
        let publicKey: Data
        let ruleId: UInt32
        /// Whether the record approves the wallet or marks this passkey's addition.
        let approvedLocally: Bool
        let isSecondary: Bool

        /// The record to save: the approved birth-signer record, or the approval of an
        /// addition marker; `nil` for an approved secondary record, which stays, and when
        /// `record` approves another wallet.
        func approval(record: OZStoredCredential?, credentialId: String, target: String) -> OZStoredCredential? {
            if isSecondary {
                guard let record, record.isAdditionMarker else {
                    return nil
                }
                return record.approving(contractId: target, birthWasmHash: wasmHash, publicKey: publicKey,
                                        contextRuleId: record.contextRuleId, isPrimary: false,
                                        deploymentTransactionHash: record.deploymentTransactionHash)
            }
            if let record, record.holdsApproval, record.contractOrNil != target {
                return nil
            }
            return OZStoredCredential.approvedBirthSigner(
                record: record, credentialId: credentialId, contractId: target,
                birthWasmHash: wasmHash, publicKey: publicKey)
        }
    }

    /// Establishes the birth of `target` for the counted `record`: from an approval or an
    /// addition marker without history, otherwise by verifying the creation transaction.
    private func connectBirth(
        record: OZStoredCredential?, target: String, credentialId: Data, latestLedger: Int
    ) async throws -> ConnectBirth {
        if let record, record.isApproved(for: target) || record.isAdditionMarker {
            guard let wasmHash = record.birthWasmHash, kit.config.acceptedBirthWasmHashes.contains(wasmHash) else {
                throw SmartAccountWalletException.provenanceUnverified(
                    contractId: target, reason: .birthBuildNotAccepted,
                    details: "the stored record names the creation WASM \(record.birthWasmHash ?? "none"); list it in acceptedBirthWasmHashes to accept such wallets")
            }
            return ConnectBirth(wasmHash: wasmHash, publicKey: record.publicKey, ruleId: record.contextRuleId ?? 0,
                                approvedLocally: true, isSecondary: record.contextRuleId != nil)
        }
        let birth = try await OZBirthVerification(kit: kit).verify(
            contractId: target, credentialId: credentialId, recordKey: record?.publicKey,
            localHash: record?.deploymentTransactionHash, latestLedger: latestLedger)
        return ConnectBirth(wasmHash: birth.wasmHash, publicKey: birth.signer.publicKey, ruleId: 0,
                            approvedLocally: false, isSecondary: false)
    }

    /// The wallets at the derived addresses of a passkey.
    private enum DerivedWallets {
        case none
        case one(contractId: String, instance: (entry: LedgerEntry, latestLedger: Int))
        case several([String])
    }

    /// Reads which derived addresses hold a contract instance, with one request.
    private func walletsAtDerivedAddresses(_ derived: [String]) async throws -> DerivedWallets {
        let keys = try derived.map { try OZTransactionOperations.contractInstanceLedgerKey(contractId: $0) }
        switch await kit.sorobanServer.getLedgerEntries(base64EncodedKeys: keys) {
        case .success(let response):
            let found = zip(derived, keys).compactMap { contractId, key in
                response.entries.first { $0.key == key }.map { (contractId, $0) }
            }
            switch found.count {
            case 0: return .none
            case 1: return .one(contractId: found[0].0, instance: (found[0].1, response.latestLedger))
            default: return .several(found.map(\.0))
            }
        case .failure(let error):
            throw SmartAccountTransactionException.submissionFailed(
                reason: "Contract lookup failed for the derived addresses: \(rpcErrorMessage(error))",
                cause: error
            )
        }
    }

    /// Connects the kit to an already-deployed smart account by contract address,
    /// with no passkey credential.
    ///
    /// Intended for headless callers — an autonomous signer (the reference agent)
    /// or a backend service — that operate the account through the multi-signer /
    /// external-signer pipeline (non-empty `selectedSigners`) and never present a
    /// passkey. Unlike ``connectWallet(options:)``, this does not run a WebAuthn
    /// ceremony, does not consult the credential manager, and does not persist a
    /// session; it also clears any previously saved session so a later silent
    /// reconnect cannot resurrect a stale passkey session.
    ///
    /// After a headless connect the single-passkey paths
    /// (``OZTransactionOperations/submit(hostFunction:auth:forceMethod:resolveContextRuleIds:)``,
    /// ``OZTransactionOperations/transfer(tokenContract:recipient:amount:decimals:forceMethod:resolveContextRuleIds:)``,
    /// ``OZTransactionOperations/contractCall(target:targetFn:targetArgs:forceMethod:resolveContextRuleIds:)``,
    /// ``OZTransactionOperations/executeAndSubmit(target:targetFn:targetArgs:forceMethod:resolveContextRuleIds:)``,
    /// and any manager call left at the default empty `selectedSigners`) are NOT
    /// usable: they require a passkey credential and throw a clear error from the
    /// headless guard. Operate through `kit.multiSignerManager` or the sibling
    /// managers with an explicit non-empty `selectedSigners` list.
    ///
    /// The contract address is validated. Its on-chain existence and its code are
    /// verified before the connected state is set. Nothing else is verified: not the
    /// wallet's creation and not who controls it. Do not show such a wallet as a verified
    /// deposit address. A passkey that signs through this connection with
    /// `selectedSigners` passed no connect check. This connection is the only access to a
    /// wallet that a passkey connect refuses. ``OZSignerManager/addNewPasskeySigner(contextRuleId:userName:selectedSigners:forceMethod:resolveContextRuleIds:)``
    /// and ``OZSignerManager/confirmPasskeySigner(credentialId:contextRuleId:)`` refuse it.
    ///
    /// - Parameter contractId: Smart account contract address (`C…` strkey).
    /// - Returns: ``OZConnectToContractResult`` carrying the verified `contractId`.
    /// - Throws: ``SmartAccountValidationException/InvalidAddress`` when `contractId`
    ///   is not a valid contract address; ``SmartAccountWalletException/NotFound``
    ///   when no contract instance exists at the address;
    ///   ``SmartAccountWalletException/CodeNotAccepted`` if the smart account runs
    ///   code that is not in ``OZSmartAccountConfig/acceptedWasmHashes``, or no WASM
    ///   code; ``SmartAccountTransactionException/SubmissionFailed`` for any RPC
    ///   failure of the existence check.
    public func connectToContract(contractId: String) async throws -> OZConnectToContractResult {
        return try await endingCancelledCallAsCancellation {
            try await performConnectToContract(contractId: contractId)
        }
    }

    private func performConnectToContract(contractId: String) async throws -> OZConnectToContractResult {
        try requireContractAddress(contractId, fieldName: "contractId")

        let instance = try await readInstance(contractId: contractId)
        try await checkAcceptedCode(contractId: contractId, entry: instance.entry)

        // Drop any pre-existing passkey session so a later silent
        // `connectWallet()` restore cannot resurrect a state that contradicts
        // the in-memory headless connection. Best-effort by design.
        try Task.checkCancellation()
        await safeClearSession()

        // Clearing the previous session can cancel the caller.
        try Task.checkCancellation()
        kit.setConnectedState(
            credentialId: nil,
            contractId: contractId
        )
        kit.events.emit(.walletConnectedHeadless(contractId: contractId))

        return OZConnectToContractResult(contractId: contractId)
    }

    /// Authenticates with a passkey without connecting to a wallet.
    ///
    /// Used for multi-signer operations that do not require a fully-connected kit state.
    ///
    /// - Parameters:
    ///   - challenge: Optional challenge bytes to sign. When `nil`, a fresh
    ///     32-byte random challenge is generated.
    ///   - credentialIds: Optional list of allowed credential ids
    ///     (Base64URL-encoded). When provided, only those credentials may be
    ///     used by the authenticator.
    /// - Returns: ``OZAuthenticatePasskeyResult`` carrying the credential id,
    ///   normalised signature, and stored public key (when available).
    /// - Throws: ``WebAuthnException`` (authentication failure / no provider),
    ///   ``SmartAccountValidationException`` (signature normalisation failure),
    ///   ``SmartAccountStorageException/ReadFailed`` when reading a stored credential fails.
    public func authenticatePasskey(
        challenge: Data? = nil,
        credentialIds: [String]? = nil
    ) async throws -> OZAuthenticatePasskeyResult {
        return try await endingCancelledCallAsCancellation {
            try await performAuthenticatePasskey(challenge: challenge, credentialIds: credentialIds)
        }
    }

    private func performAuthenticatePasskey(
        challenge: Data?,
        credentialIds: [String]?
    ) async throws -> OZAuthenticatePasskeyResult {
        guard let webauthnProvider = kit.config.webauthnProvider else {
            throw WebAuthnException.notSupported(
                details: "No WebAuthnProvider configured. Set webauthnProvider in config before calling authenticatePasskey()."
            )
        }

        let challengeData = try challenge ?? OZWalletOperations.secureRandomData(count: 32)

        var allowCredentials: [WebAuthnAllowCredential]? = nil
        if let credentialIds = credentialIds {
            var built: [WebAuthnAllowCredential] = []
            built.reserveCapacity(credentialIds.count)
            for rawCredIdStr in credentialIds {
                let credIdStr = try OZCredentialId.canonical(rawCredIdStr)
                let idBytes = try Data(base64URLEncoded: credIdStr)
                let stored = try await credentialManager.getCredential(credentialId: credIdStr)
                built.append(WebAuthnAllowCredential(id: idBytes, transports: stored?.transports))
            }
            allowCredentials = built
        }

        let authenticationResult = try await promptPasskey(
            webauthnProvider,
            challenge: challengeData,
            allowCredentials: allowCredentials
        )
        let credentialIdBase64url = authenticationResult.credentialId.base64URLEncodedString()
        let webAuthnSignature = try OZWebAuthnSignature(assertion: authenticationResult)

        let publicKey = try await credentialManager.getCredential(credentialId: credentialIdBase64url)?.publicKey ?? Data()

        return OZAuthenticatePasskeyResult(
            credentialId: credentialIdBase64url,
            signature: webAuthnSignature,
            publicKey: publicKey
        )
    }

    /// Deploys a wallet from a previously created pending credential.
    ///
    /// Used to retry a failed deployment or to submit a wallet created with
    /// `createWallet(autoSubmit: false)`. The credential must exist in storage with a valid
    /// public key, without this device's approval of a wallet and without a context rule.
    ///
    /// The stored `contractId`, when the record names one, must equal the address derived
    /// from the credential ID and the configured deployer. The kit connects only after the
    /// network confirms the wallet creation, which approves the record; with
    /// `autoSubmit: false` it does not connect.
    ///
    /// After the connection the kit saves a session. When the save throws
    /// ``SmartAccountStorageException/WriteFailed``, the call still funds and returns, and
    /// `sessionSaveError` holds that error; an adapter error that is not a storage exception
    /// arrives there as `WriteFailed` with the adapter error as `cause`. A failed approval write,
    /// a ``SmartAccountStorageException/ReadFailed`` of the save and a cancellation still throw.
    /// A non-nil `sessionSaveError` means the session was not confirmed as saved: the
    /// wallet stays usable in this process, but the next app start may not restore it by itself.
    ///
    /// - Parameters:
    ///   - credentialId: Base64URL-encoded credential identifier of the
    ///     credential to deploy.
    ///   - autoSubmit: Whether to submit the deploy transaction. Defaults to
    ///     `true` (this entry point is typically used to retry a failed deploy
    ///     so callers usually want submission).
    ///   - autoFund: Whether to fund the freshly deployed wallet using
    ///     Friendbot (testnet only). Requires `autoSubmit = true`.
    ///   - nativeTokenContract: Native token contract address used when
    ///     `autoFund = true`.
    ///   - forceMethod: Optional submission-method override.
    ///   - policies: Policies to install on the default context rule at deploy
    ///     time, keyed by policy contract address with the install-param ScVal
    ///     as the value. `nil` (default) uses
    ///     ``OZSmartAccountConfig/defaultPolicies``; a non-`nil` map overrides
    ///     it and must be `defaultPolicies` or one of
    ///     ``OZSmartAccountConfig/acceptedPolicySets``. Maximum ``OZConstants/maxPolicies``.
    /// - Returns: ``OZDeployPendingResult`` describing the deployment.
    /// - Throws: ``SmartAccountCredentialException``, ``SmartAccountValidationException``,
    ///   ``SmartAccountTransactionException``. ``SmartAccountWalletException/CodeNotAccepted``
    ///   if the deployed account runs code that is not in
    ///   ``OZSmartAccountConfig/acceptedWasmHashes``; checked when funding waits for the
    ///   deployed instance.
    ///   ``SmartAccountTransactionException/SubmissionFailed`` if the confirmed
    ///   transaction does not hold exactly the wallet creation this call built, and before
    ///   any build if the deployer holds no secret key and no `deployerSigner` is set.
    ///   `CancellationError` when the surrounding task is cancelled, in place of any other error.
    public func deployPendingCredential(
        credentialId: String,
        autoSubmit: Bool = true,
        autoFund: Bool = false,
        nativeTokenContract: String? = nil,
        forceMethod: OZSubmissionMethod? = nil,
        policies: [String: SCValXDR]? = nil
    ) async throws -> OZDeployPendingResult {
        return try await endingCancelledCallAsCancellation {
            try await performDeployPendingCredential(
                credentialId: credentialId,
                autoSubmit: autoSubmit,
                autoFund: autoFund,
                nativeTokenContract: nativeTokenContract,
                forceMethod: forceMethod,
                policies: policies
            )
        }
    }

    /// Body of ``deployPendingCredential(credentialId:autoSubmit:autoFund:nativeTokenContract:forceMethod:policies:)``.
    private func performDeployPendingCredential(
        credentialId: String,
        autoSubmit: Bool,
        autoFund: Bool,
        nativeTokenContract: String?,
        forceMethod: OZSubmissionMethod?,
        policies: [String: SCValXDR]?
    ) async throws -> OZDeployPendingResult {
        // Validate autoFund requirements early so the failure occurs before
        // any storage / network calls.
        if autoFund && nativeTokenContract == nil {
            throw SmartAccountValidationException.invalidInput(
                field: "nativeTokenContract",
                reason: "nativeTokenContract is required when autoFund is true"
            )
        }

        // Resolve and validate constructor policies early (before any storage
        // or network calls).
        let effectivePolicies = policies ?? kit.config.defaultPolicies
        try requireValidPolicies(effectivePolicies)
        try OZBirthProfile.requireAcceptedPolicies(effectivePolicies, config: kit.config)

        let credentialId = try OZCredentialId.canonical(credentialId)
        let credentialIdBytes = try Data(base64URLEncoded: credentialId)

        // A cancelled call reads no credential.
        try Task.checkCancellation()
        guard let credential = try await credentialManager.getCredential(credentialId: credentialId) else {
            throw SmartAccountCredentialException.notFound(credentialId: credentialId)
        }

        let publicKey = credential.publicKey
        try SmartAccountUtils.requireValidPublicKey(publicKey)
        try OZBirthProfile.requireCreatableKeyData(publicKey + credentialIdBytes)

        // Only the record of a wallet this passkey would create is deployed: deploying a
        // verified wallet or an added passkey's record would create a second wallet.
        if credential.deploymentStatus == .deployed || credential.contextRuleId != nil {
            throw SmartAccountCredentialException.invalid(
                reason: "Credential '\(credentialId)' belongs to a verified wallet or to a passkey added to a wallet; it is not deployed"
            )
        }

        // why: re-derive the contract address from the credential ID, the
        // deployer and the network passphrase, and compare it against
        // `credential.contractId`. Storage that has been tampered with
        // out-of-band could otherwise drive a deploy against an address that
        // does not correspond to the credential's deterministic identity.
        let deployer = try await kit.getDeployer()
        let contractId = try SmartAccountUtils.deriveContractAddress(
            credentialId: credentialIdBytes,
            deployerPublicKey: deployer.accountId,
            networkPassphrase: kit.config.networkPassphrase
        )
        if let storedContractId = credential.contractOrNil, storedContractId != contractId {
            throw SmartAccountCredentialException.invalid(
                reason: "Stored credential '\(credentialId)' contractId (\(SecretSeedRedaction.keyPositionText(storedContractId))) does not match deterministically derived contractId (\(contractId)); refusing to deploy against a divergent address."
            )
        }

        try requireDeployerCanSign(deployer)
        if autoSubmit { try await requireDeploymentRelayer(deployer: deployer, forceMethod: forceMethod) }
        let built = try await buildCreateContractTransaction(
            publicKey: publicKey, credentialId: credentialIdBytes, credentialIdBase64url: credentialId,
            contractId: contractId, policies: effectivePolicies, forceMethod: forceMethod
        )
        let submission = try await submitOrRecordDeploy(
            built: built, contractId: contractId, credentialIdBase64url: credentialId, autoSubmit: autoSubmit,
            autoFund: autoFund, nativeTokenContract: nativeTokenContract, forceMethod: forceMethod
        )
        return OZDeployPendingResult(
            contractId: contractId, signedTransactionXdr: built.envelopeXdr,
            relayerPayload: try built.relayerPayload, fundResult: submission?.fundResult,
            transactionHash: submission?.hash, sessionSaveError: submission?.sessionSaveError
        )
    }

    // MARK: - Private helpers

    /// Passthrough to the kit's transaction-operations instance.
    private var transactionOperations: OZTransactionOperations {
        return kit.transactionOperations
    }

    /// Verifies the supplied contract address has a live instance ledger entry.
    ///
    /// - An invalid address or an empty RPC answer throws
    ///   ``SmartAccountWalletException/NotFound``; an invalid address never repeats a secret seed.
    /// - Any RPC failure throws ``SmartAccountTransactionException/SubmissionFailed``
    ///   with the RPC error as its cause, because the lookup is inconclusive.
    ///
    /// - Returns: The instance entry and the latest ledger of the read.
    private func readInstance(contractId: String) async throws -> (entry: LedgerEntry, latestLedger: Int) {
        let instance: (entry: LedgerEntry, latestLedger: Int)?
        do {
            instance = try await kit.transactionOperations.readWalletInstance(contractId: contractId)
        } catch is SmartAccountValidationException.InvalidAddress {
            throw SmartAccountWalletException.notFound(
                identifier: SecretSeedRedaction.keyPositionText(contractId)
            )
        }
        guard let instance else {
            throw SmartAccountWalletException.notFound(identifier: contractId)
        }
        return instance
    }

    /// Checks the code of the instance entry. On a refusal it disconnects the
    /// kit from the contract and removes its stored session, except when `restoring`, where
    /// the session restore ends them. A decode failure is a failed lookup: it says nothing
    /// about the code.
    private func checkAcceptedCode(contractId: String, entry: LedgerEntry, restoring: Bool = false) async throws {
        let entryData: LedgerEntryDataXDR
        do {
            entryData = try LedgerEntryDataXDR(fromBase64: entry.xdr)
        } catch {
            throw SmartAccountTransactionException.submissionFailed(
                reason: "Contract lookup failed for \(contractId): failed to decode the instance entry",
                cause: error
            )
        }
        let executable = entryData.contractData?.val.contractInstance?.executable
        do {
            _ = try resolveAcceptedAuthDigestScheme(
                contractId: contractId,
                executable: executable
            )
        } catch let error as SmartAccountWalletException.CodeNotAccepted {
            if !restoring {
                try Task.checkCancellation()
                await kit.dropRefusedWallet(contractId: contractId)
            }
            throw error
        }
    }

    /// Sets the kit's connected state, emits `walletConnected`, and persists the session.
    ///
    /// - Returns: The ``SmartAccountStorageException/WriteFailed`` the save threw, unless a
    ///   cancellation caused it; nil when the session was saved.
    /// - Throws: A ``SmartAccountStorageException/ReadFailed`` of the save, and the `WriteFailed`
    ///   a cancellation caused.
    private func connectAndSaveSession(
        credentialId: String,
        contractId: String
    ) async throws -> SmartAccountStorageException? {
        try connect(credentialId: credentialId, contractId: contractId)
        // A connection listener can cancel before session persistence.
        try Task.checkCancellation()
        do {
            try await saveSession(
                credentialId: credentialId,
                contractId: contractId
            )
            return nil
        } catch let error as SmartAccountStorageException.WriteFailed where !(error.cause is CancellationError) {
            return error
        }
    }

    /// Sets the kit's connected state and emits `walletConnected`.
    private func connect(credentialId: String, contractId: String) throws {
        // A cancelled call keeps the previous connection and session.
        try Task.checkCancellation()
        commitConnection(credentialId: credentialId, contractId: contractId)
    }

    /// Sets the kit's connected state and emits `walletConnected` without a cancellation check.
    private func commitConnection(credentialId: String, contractId: String) {
        kit.setConnectedState(credentialId: credentialId, contractId: contractId)
        kit.events.emit(.walletConnected(contractId: contractId, credentialId: credentialId))
    }

    /// Persists a session for silent reconnection. The session expires at
    /// `now + kit.config.sessionExpiryMs`.
    private func saveSession(credentialId: String, contractId: String) async throws {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let session = OZStoredSession(
            credentialId: credentialId,
            contractId: contractId,
            connectedAt: now,
            expiresAt: now + kit.config.sessionExpiryMs
        )
        do {
            try await kit.getStorage().saveSession(session)
        } catch let error as SmartAccountStorageException {
            throw error
        } catch {
            throw SmartAccountStorageException.writeFailed(
                key: "session:\(credentialId)",
                cause: error
            )
        }
    }

    /// Builds and simulates the deployment. A non-shared deployer keypair with a secret signs
    /// the assembled envelope; the shared default deployer and a `deployerSigner` return a
    /// signed authorization payload and no envelope.
    /// Does not write to storage or mark credentials as
    /// failed; the caller is responsible for failure marking.
    private func buildDeployTransaction(
        publicKey: Data,
        credentialId: Data,
        policies: [String: SCValXDR],
        forceMethod: OZSubmissionMethod?
    ) async throws -> (transaction: Transaction, authorization: DeployAuthorization?, createContractArgs: CreateContractV2ArgsXDR) {
        // key_data = publicKey || credentialId
        var keyData = Data(capacity: publicKey.count + credentialId.count)
        keyData.append(publicKey)
        keyData.append(credentialId)

        let webauthnSigner: OZExternalSigner
        do {
            webauthnSigner = try OZExternalSigner(
                verifierAddress: kit.config.webauthnVerifierAddress,
                keyData: keyData
            )
        } catch {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Failed to create WebAuthn signer: \(SmartAccountException.messageOf(error) ?? "unknown")",
                cause: error
            )
        }

        let signersScVal: SCValXDR
        do {
            signersScVal = .vec([try webauthnSigner.toScVal()])
        } catch {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Failed to convert signer to ScVal: \(SmartAccountException.messageOf(error) ?? "unknown")",
                cause: error
            )
        }

        // Policies installed on the default context rule, keyed by policy
        // contract address and sorted into the host's ScMap key order.
        let policiesScVal: SCValXDR
        do {
            policiesScVal = try OZPolicyManager.policiesToScVal(policies)
        } catch {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Failed to encode constructor policies: \(SmartAccountException.messageOf(error) ?? "unknown")",
                cause: error
            )
        }
        let constructorArgs: [SCValXDR] = [signersScVal, policiesScVal]

        let deployer = try await kit.getDeployer()
        let salt = SmartAccountUtils.getContractSalt(credentialId: credentialId)

        let deployerSCAddress = try SCAddressXDR(accountId: deployer.accountId)
        let preimage = ContractIDPreimageXDR.fromAddress(
            ContractIDPreimageFromAddressXDR(
                address: deployerSCAddress,
                salt: Uint256XDR(salt)
            )
        )

        // WASM hash: convert hex string to 32 bytes
        guard let wasmHashData = kit.config.accountWasmHash.data(using: .hexadecimal),
              wasmHashData.count == 32 else {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Invalid accountWasmHash: must be 64 hex chars decoding to 32 bytes"
            )
        }
        let executable = ContractExecutableXDR.wasm(HashXDR(wasmHashData))

        let createContractArgs = CreateContractV2ArgsXDR(
            contractIDPreimage: preimage,
            executable: executable,
            constructorArgs: constructorArgs
        )
        let hostFunction = HostFunctionXDR.createContractV2(createContractArgs)

        let signOnly = try await kit.config.signOnlyDeployerName(deployer) != nil
        let operation = InvokeHostFunctionOperation(
            hostFunction: hostFunction,
            auth: [],
            sourceAccountId: signOnly ? nil : deployer.accountId
        )

        let deployerAccount: Account
        do {
            // The input account has sequence zero; Transaction increments it to one.
            deployerAccount = signOnly
                ? try placeholderSourceAccount()
                : try await fetchAccount(accountId: deployer.accountId)
        } catch {
            throw SmartAccountTransactionException.submissionFailed(
                reason: "Failed to fetch deployer account: \(SmartAccountException.messageOf(error) ?? "unknown")",
                cause: error
            )
        }

        let nowSeconds = UInt64(Date().timeIntervalSince1970)
        let timeoutSeconds = kit.config.timeoutInSeconds
        let maxTime: UInt64 = timeoutSeconds <= 0 ? 0 : nowSeconds + UInt64(timeoutSeconds)
        let timeBounds = TimeBounds(
            minTime: 0,
            maxTime: maxTime
        )
        let preconditions = TransactionPreconditions(timeBounds: timeBounds)
        let transaction: Transaction
        do {
            transaction = try Transaction(
                sourceAccount: deployerAccount,
                operations: [operation],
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

        let simulation: SimulateTransactionResponse
        do {
            simulation = try await simulate(
                transaction: transaction,
                failureMessagePrefix: "Simulation error: "
            )
        } catch let error as SmartAccountTransactionException {
            throw error
        } catch {
            throw SmartAccountTransactionException.simulationFailed(
                reason: "Failed to simulate deployment transaction: \(SmartAccountException.messageOf(error) ?? "unknown")",
                cause: error
            )
        }

        if signOnly {
            guard transaction.transactionXDR.operations.count == 1,
                  case .invokeHostFunctionOp(let invoke) = transaction.transactionXDR.operations[0].body,
                  case .createContractV2(let operationCreate) = invoke.hostFunction,
                  let auth = simulation.sorobanAuth, auth.count == 1 else {
                throw SmartAccountTransactionException.submissionFailed(
                    reason: "Sign-only deploy simulation did not return one create-contract authorization entry")
            }
            let root = auth[0].rootInvocation
            guard case .createContractV2HostFn(let authorizedCreate) = root.function,
                  try XDREncoder.encode(authorizedCreate) == XDREncoder.encode(operationCreate),
                  root.subInvocations.isEmpty else {
                throw SmartAccountTransactionException.submissionFailed(
                    reason: "Sign-only deploy simulation returned authorization for the wrong deployer")
            }
            guard let latestLedger = UInt32(exactly: simulation.latestLedger),
                  let expiration = UInt32(exactly: UInt64(latestLedger) + UInt64(StellarProtocolConstants.ledgersPerHour)) else {
                throw SmartAccountTransactionException.submissionFailed(
                    reason: "Sign-only deploy simulation did not return one create-contract authorization entry")
            }
            let credentials = SorobanAddressCredentialsXDR(
                address: deployerSCAddress, nonce: try OZTransactionOperations.generateNonce(),
                signatureExpirationLedger: expiration, signature: .void)
            var entry = SorobanAuthorizationEntryXDR(credentials: .address(credentials), rootInvocation: root)
            if let deployerSigner = kit.config.deployerSigner {
                entry = try await deployerSignedEntry(deployerSigner, entry: entry)
            } else {
                try entry.sign(signer: deployer, network: .custom(passphrase: kit.config.networkPassphrase))
            }
            return (transaction, (invoke.hostFunction, entry), operationCreate)
        }

        let useRelayer = resolveSubmissionMethod(forceMethod: forceMethod) == .relayer

        do {
            try OZTransactionOperations.applySimulation(
                simulation: simulation,
                transaction: transaction,
                signedAuthEntries: simulation.sorobanAuth ?? [],
                relayerMode: useRelayer
            )
        } catch {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Failed to assemble transaction: \(SmartAccountException.messageOf(error) ?? "unknown")",
                cause: error
            )
        }

        do {
            try transaction.sign(
                keyPair: deployer,
                network: .custom(passphrase: kit.config.networkPassphrase)
            )
        } catch {
            throw SmartAccountTransactionException.signingFailed(
                reason: "Failed to sign transaction: \(SmartAccountException.messageOf(error) ?? "unknown")",
                cause: error
            )
        }

        return (transaction: transaction, authorization: nil, createContractArgs: createContractArgs)
    }

    /// Submits the deployment, waits for its outcome and records it on the credential.
    ///
    /// The creation hash is stored as soon as it is known: before sending an envelope, and
    /// from the relayer's answer for a payload. A confirmed creation makes the record this
    /// device's approval of the wallet. A refusal, an error before sending and an unknown
    /// outcome without a hash make it failed, unless the address already holds a contract;
    /// an unknown outcome with a hash keeps it pending; an on-chain failure makes it failed
    /// when the address holds no contract.
    ///
    /// - Returns: The creation hash.
    private func submitDeployTransaction(
        built: BuiltDeploy,
        credentialIdBase64url: String,
        contractId: String,
        forceMethod: OZSubmissionMethod?
    ) async throws -> String {
        let deployer = try await kit.getDeployer()
        try await requireDeploymentRelayer(deployer: deployer, forceMethod: forceMethod)

        var outcome = try await sendDeployment(built: built, credentialId: credentialIdBase64url, forceMethod: forceMethod)
        if case .uncertain(let hash?, _) = outcome {
            try await recordDeployment(credentialId: credentialIdBase64url,
                                       updates: OZStoredCredentialUpdate(deploymentTransactionHash: hash))
            outcome = try await pollDeployment(hash: hash)
        }

        switch outcome {
        case .notSent(let reason), .uncertain(nil, let reason):
            try await recordDeploymentFailure(credentialId: credentialIdBase64url, contractId: contractId, reason: reason)
            throw SmartAccountTransactionException.submissionFailed(reason: reason)
        case .uncertain(let hash?, let reason):
            try await recordDeployment(credentialId: credentialIdBase64url, updates: OZStoredCredentialUpdate(
                deploymentStatus: .pending, deploymentError: reason, deploymentTransactionHash: hash))
            throw SmartAccountTransactionException.timeout(details: reason)
        case .known(let hash, let response) where response.status == GetTransactionResponse.STATUS_SUCCESS:
            try await verifyConfirmedDeployment(
                txStatus: response,
                reportedHash: hash,
                expectedCreateContractArgs: built.createContractArgs,
                credentialIdBase64url: credentialIdBase64url
            )
            try await approveCreatedWallet(credentialId: credentialIdBase64url, contractId: contractId)
            return hash
        case .known(let hash, let response):
            let reason = "Deployment failed: \(response.resultXdr ?? "unknown") (transaction \(hash))"
            try await recordDeploymentFailure(
                credentialId: credentialIdBase64url, contractId: contractId, reason: reason, transactionHash: hash)
            throw SmartAccountTransactionException.submissionFailed(reason: reason)
        case .failedOnChain(let hash, let reason):
            try await recordDeploymentFailure(
                credentialId: credentialIdBase64url, contractId: contractId, reason: reason, transactionHash: hash)
            throw SmartAccountTransactionException.submissionFailed(reason: reason)
        }
    }

    /// Sends the deployment through the relayer or the RPC.
    ///
    /// - Returns: ``OZSubmissionOutcome/uncertain(hash:reason:)`` with the hash for a sent
    ///   transaction whose outcome polling decides, or the outcome that ends the submission.
    private func sendDeployment(
        built: BuiltDeploy,
        credentialId: String,
        forceMethod: OZSubmissionMethod?
    ) async throws -> OZSubmissionOutcome {
        let signedHash = built.authorization == nil ? try envelopeHash(built) : nil
        if let signedHash {
            try await recordDeployment(credentialId: credentialId,
                                       updates: OZStoredCredentialUpdate(deploymentTransactionHash: signedHash))
        }
        guard resolveSubmissionMethod(forceMethod: forceMethod) == .relayer else {
            return await sendDeploymentToRpc(built.transaction, hash: try signedHash ?? envelopeHash(built))
        }
        guard let relayer = kit.relayerClient else {
            return .notSent(reason: "Relayer was selected but no relayer is configured")
        }
        let response: OZRelayerResponse
        if let authorization = built.authorization {
            response = await relayer.sendKeepingRejectedHash(hostFunction: authorization.function, authEntries: [authorization.entry])
        } else {
            let envelope: TransactionEnvelopeXDR
            do {
                envelope = try built.transaction.transactionXDR.toEnvelopeXDR()
            } catch {
                return .notSent(reason: "Failed to build signed envelope: \(SmartAccountException.messageOf(error) ?? "unknown")")
            }
            response = await relayer.sendXdrKeepingRejectedHash(transactionEnvelope: envelope)
        }
        let hash = response.hash.flatMap { $0.isEmpty ? nil : $0 }
        if response.success {
            return .uncertain(hash: hash, reason: hash == nil ? "No transaction hash returned from relayer" : "Deployment sent")
        }
        let reason = "Deployment relayer error: \(response.error ?? "Relayer submission failed")"
        if response.errorCode == OZRelayerErrorCodes.ONCHAIN_FAILED, let hash {
            return .failedOnChain(hash: hash, reason: reason)
        }
        if response.outcomeUnknown {
            return .uncertain(hash: hash, reason: reason)
        }
        return .notSent(reason: reason)
    }

    /// - Parameter hash: The hash of the built envelope, the outcome's hash when the send fails in transport.
    private func sendDeploymentToRpc(_ transaction: Transaction, hash: String) async -> OZSubmissionOutcome {
        switch await kit.sorobanServer.sendTransaction(transaction: transaction) {
        case .success(let sendResult):
            // A PENDING submission was accepted into the network's transaction queue and a
            // DUPLICATE one names a transaction already in that queue; ERROR and
            // TRY_AGAIN_LATER report a submission the network did not queue. An answer
            // without a hash counts as not queued, as in the kit.
            if sendResult.status == SendTransactionResponse.STATUS_PENDING
                || sendResult.status == SendTransactionResponse.STATUS_DUPLICATE {
                return sendResult.transactionId.isEmpty
                    ? .notSent(reason: "No transaction hash returned from submission")
                    : .uncertain(hash: sendResult.transactionId, reason: "Deployment sent")
            }
            var reason = "Deployment transaction failed with status: \(sendResult.status)"
            if let errorResultXdr = sendResult.errorResultXdr {
                reason += ", error transaction result xdr: \(errorResultXdr)"
            }
            return .notSent(reason: reason)
        case .failure(let error):
            return .uncertain(hash: hash, reason: "Failed to send deployment transaction: \(rpcErrorMessage(error))")
        }
    }

    /// Polls the deployment `hash`: 10 attempts, 2 seconds apart.
    private func pollDeployment(hash: String) async throws -> OZSubmissionOutcome {
        for _ in 1...10 {
            try await sleep(2_000_000_000)
            if case .success(let response) = await kit.sorobanServer.getTransaction(transactionHash: hash),
               response.status == GetTransactionResponse.STATUS_SUCCESS || response.status == GetTransactionResponse.STATUS_FAILED {
                return .known(hash: hash, response: response)
            }
        }
        return .uncertain(hash: hash, reason: "Deployment confirmation timed out (transaction \(hash))")
    }

    /// The hash of the built envelope, hex.
    private func envelopeHash(_ built: BuiltDeploy) throws -> String {
        return try built.transaction.getTransactionHash(network: .custom(passphrase: kit.config.networkPassphrase))
    }

    /// Verifies that the confirmed `getTransaction` response holds the exact
    /// wallet creation transaction built by this call. On any confirmation
    /// mismatch it keeps the credential pending with the hash while the task is
    /// not cancelled, then throws.
    private func verifyConfirmedDeployment(
        txStatus: GetTransactionResponse,
        reportedHash: String,
        expectedCreateContractArgs: CreateContractV2ArgsXDR,
        credentialIdBase64url: String
    ) async throws {
        func fail(_ reason: String, cause: Error? = nil) async throws -> Never {
            try await recordDeployment(credentialId: credentialIdBase64url, updates: OZStoredCredentialUpdate(
                deploymentStatus: .pending, deploymentError: reason, deploymentTransactionHash: reportedHash))
            throw SmartAccountTransactionException.submissionFailed(
                reason: reason,
                cause: cause
            )
        }

        let unavailableReason =
            "The confirmed deployment transaction is unavailable (transaction \(reportedHash))"
        let wrongHashReason =
            "The confirmed deployment envelope has the wrong transaction hash (transaction \(reportedHash))"
        let unexpectedDeploymentReason =
            "The confirmed transaction does not contain the expected wallet deployment (transaction \(reportedHash))"

        guard let envelope = txStatus.transactionEnvelope, let ledger = txStatus.ledger, ledger >= 1 else {
            try await fail(unavailableReason)
        }

        if case .v0 = envelope {
            // A V0 transaction has no Soroban data extension and cannot carry a wallet creation.
            try await fail(unexpectedDeploymentReason)
        }
        // The reported hash names the transaction itself or, for a fee bump, its inner transaction.
        let hashes: Set<String>
        let operations: [OperationXDR]
        do {
            (hashes, operations) = try OZBirthVerification.hashesAndOperations(
                envelope, network: Network.custom(passphrase: kit.config.networkPassphrase))
        } catch {
            try await fail(unavailableReason, cause: error)
        }
        if !hashes.contains(reportedHash.lowercased()) {
            try await fail(wrongHashReason)
        }

        let expectedArgsBytes: [UInt8]
        do {
            expectedArgsBytes = try XDREncoder.encode(expectedCreateContractArgs)
        } catch {
            try await fail(unavailableReason, cause: error)
        }

        var matchingDeployCount = 0
        for operation in operations {
            guard case .invokeHostFunctionOp(let invokeOp) = operation.body,
                  case .createContractV2(let candidateArgs) = invokeOp.hostFunction else {
                continue
            }
            let candidateBytes: [UInt8]
            do {
                candidateBytes = try XDREncoder.encode(candidateArgs)
            } catch {
                try await fail(unavailableReason, cause: error)
            }
            if candidateBytes == expectedArgsBytes {
                matchingDeployCount += 1
            }
        }

        if matchingDeployCount != 1 {
            try await fail(unexpectedDeploymentReason)
        }
    }

    private func safeClearSession() async {
        do {
            try await kit.getStorage().clearSession()
        } catch {
            // best-effort
        }
    }

    /// A sign-only deployer may authorize creation but cannot source a transaction.
    private func requireDeploymentRelayer(deployer: KeyPair, forceMethod: OZSubmissionMethod?) async throws {
        if let name = try await kit.config.signOnlyDeployerOnEnvelopeRoute(
            deployer, method: resolveSubmissionMethod(forceMethod: forceMethod),
            relayerConfigured: kit.relayerClient != nil) {
            throw SmartAccountTransactionException.submissionFailed(
                reason: "Refusing to source a smart-account deployment from \(name). It is sign-only: it may sign the deploy authorization entry, but must never provide the transaction sequence or fees. Configure a `relayerUrl` and submit through the relayer.")
        }
    }

    /// Refuses, for both `autoSubmit` values, a deployer without a secret key or a `deployerSigner`.
    private func requireDeployerCanSign(_ deployer: KeyPair) throws {
        if deployer.privateKey == nil && kit.config.deployerSigner == nil {
            throw SmartAccountTransactionException.submissionFailed(
                reason: "The deployer \(deployer.accountId) holds no secret key, so it cannot sign its deployment authorization entry. Set a `deployerSigner` for this account instead of the `deployerKeypair`.")
        }
    }

    /// `entry` as `signer` returns it signed; a thrown error or an answer that does not decode
    /// as an authorization entry is a `SigningFailed`.
    private func deployerSignedEntry(
        _ signer: OZDeployerSigner,
        entry: SorobanAuthorizationEntryXDR
    ) async throws -> SorobanAuthorizationEntryXDR {
        let entryXdr = Data(try XDREncoder.encode(entry)).base64EncodedString()
        let signedXdr: String
        do {
            signedXdr = try await signer.signAuthEntry(entryXdr: entryXdr)
        } catch {
            throw SmartAccountTransactionException.signingFailed(
                reason: "deployerSigner failed to sign the deployment authorization entry of \(signer.address): \(SmartAccountException.messageOf(error) ?? "unknown")",
                cause: error)
        }
        do {
            return try SorobanAuthorizationEntryXDR(fromBase64: signedXdr)
        } catch {
            throw SmartAccountTransactionException.signingFailed(
                reason: "deployerSigner returned a value that is not a base64 SorobanAuthorizationEntry XDR for the deployer \(signer.address)",
                cause: error)
        }
    }

    /// Funding cannot hide a confirmed creation; cancellation and refused code still propagate.
    private func fundDeployedWallet(contractId: String, nativeTokenContract: String,
                                    forceMethod: OZSubmissionMethod?) async throws -> OZFundWalletResult {
        do {
            // Confirmation can precede RPC visibility of the new instance. Wait for
            // the instance entry so funding does not simulate against unapplied state.
            let entry = try await transactionOperations.waitForContractVisibleToRpc(contractId: contractId)
            // A cancelled call keeps its connection and stops before refusal cleanup.
            try Task.checkCancellation()
            try await checkAcceptedCode(contractId: contractId, entry: entry)
            return try await transactionOperations.fundWalletResult(
                nativeTokenContract: nativeTokenContract, forceMethod: forceMethod)
        } catch {
            try Task.checkCancellation()
            if error is CancellationError || error is SmartAccountWalletException.CodeNotAccepted { throw error }
            return OZFundWalletResult(success: false, error: error as? SmartAccountException
                ?? SmartAccountTransactionException.submissionFailed(
                    reason: "Wallet funding failed: \(SmartAccountException.messageOf(error) ?? "unknown")", cause: error))
        }
    }

    /// Applies `updates` to the deployment's credential; a failed write is dropped, since
    /// the deployment error that led here reaches the caller.
    private func recordDeployment(credentialId: String, updates: OZStoredCredentialUpdate) async throws {
        // A cancelled call leaves the credential with the status and error it has.
        try Task.checkCancellation()
        do {
            try await credentialManager.updateCredential(credentialId: credentialId, updates: updates)
        } catch let error as CancellationError {
            throw error
        } catch {}
    }

    /// Marks the deployment's credential failed, unless `contractId` already holds a contract:
    /// then sync or a connect verifies the wallet there.
    private func recordDeploymentFailure(
        credentialId: String, contractId: String, reason: String, transactionHash: String? = nil
    ) async throws {
        if case .success(let response) = await kit.sorobanServer.getLedgerEntries(
            base64EncodedKeys: [try OZTransactionOperations.contractInstanceLedgerKey(contractId: contractId)]),
           !response.entries.isEmpty {
            return
        }
        try await recordDeployment(credentialId: credentialId, updates: OZStoredCredentialUpdate(
            deploymentStatus: .failed, deploymentError: reason, deploymentTransactionHash: transactionHash))
    }

    /// Writes this device's approval of the created wallet: the confirmed creation ran
    /// ``OZSmartAccountConfig/accountWasmHash``.
    private func approveCreatedWallet(credentialId: String, contractId: String) async throws {
        try Task.checkCancellation()
        guard let record = try await credentialManager.getCredential(credentialId: credentialId) else {
            throw SmartAccountCredentialException.notFound(credentialId: credentialId)
        }
        try await credentialManager.saveRecord(record.approving(
            contractId: contractId, birthWasmHash: kit.config.accountWasmHash.lowercased(),
            publicKey: record.publicKey, contextRuleId: nil, isPrimary: true,
            deploymentTransactionHash: record.deploymentTransactionHash))
    }

    /// Reads cryptographically random bytes from `SecRandomCopyBytes`; throws on hardware failure rather than returning zero bytes.
    internal static func secureRandomData(count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        guard status == errSecSuccess else {
            throw WebAuthnException.registrationFailed(
                reason: "SecRandomCopyBytes failed with OSStatus \(status); refusing to produce non-random WebAuthn material"
            )
        }
        return Data(bytes)
    }
}
