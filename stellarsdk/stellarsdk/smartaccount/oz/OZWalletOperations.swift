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
/// and the transaction hash when auto-submitted.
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

    public init(
        credentialId: String,
        contractId: String,
        publicKey: Data,
        signedTransactionXdr: String? = nil,
        relayerPayload: OZRelayerDeploymentPayload? = nil,
        fundResult: OZFundWalletResult? = nil,
        transactionHash: String? = nil,
        nickname: String? = nil
    ) {
        self.credentialId = credentialId
        self.contractId = contractId
        self.publicKey = publicKey
        self.signedTransactionXdr = signedTransactionXdr
        self.relayerPayload = relayerPayload
        self.fundResult = fundResult
        self.transactionHash = transactionHash
        self.nickname = nickname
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
    }
}

/// Result of deploying a pending credential when retrying a failed or deferred wallet deployment.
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

    public init(
        contractId: String,
        signedTransactionXdr: String? = nil,
        relayerPayload: OZRelayerDeploymentPayload? = nil,
        fundResult: OZFundWalletResult? = nil,
        transactionHash: String? = nil
    ) {
        self.contractId = contractId
        self.signedTransactionXdr = signedTransactionXdr
        self.relayerPayload = relayerPayload
        self.fundResult = fundResult
        self.transactionHash = transactionHash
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
/// - `nil` — no valid session and `prompt` was `false`. The caller should show
///   a login UI.
/// - ``OZConnectWalletResult/connected(credentialId:contractId:restoredFromSession:)``
///   — a single contract was resolved for the credential. The kit's connected
///   state has been set and the session has been saved.
/// - ``OZConnectWalletResult/ambiguous(credentialId:candidates:)`` — the indexer
///   reported multiple contracts where the passkey is registered. The kit's
///   connected state has NOT been set; the caller must let the user pick a
///   candidate and re-call `connectWallet(options:)` with the chosen contract id.
public enum OZConnectWalletResult: Sendable, Equatable, Hashable {

    /// A single contract was resolved for the credential.
    case connected(credentialId: String, contractId: String, restoredFromSession: Bool)

    /// The indexer returned more than one contract for the credential. The
    /// caller must let the user pick a candidate.
    case ambiguous(credentialId: String, candidates: [String])

    /// Base64URL-encoded credential identifier carried by both arms.
    public var credentialId: String {
        switch self {
        case .connected(let credentialId, _, _): return credentialId
        case .ambiguous(let credentialId, _): return credentialId
        }
    }
}

/// Result of standalone passkey authentication, typically used with the indexer to
/// discover deployed contracts before calling `connectWallet(options:)`.
public struct OZAuthenticatePasskeyResult: Sendable, Hashable {

    /// Base64URL-encoded credential identifier.
    public let credentialId: String

    /// Normalised WebAuthn signature produced during the ceremony.
    public let signature: OZWebAuthnSignature

    /// Stored secp256r1 public key (65 bytes) when the credential is present in
    /// local storage. Empty `Data` otherwise — callers can resolve the key
    /// through the indexer or on-chain context rules when needed.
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
/// | `credentialId` and/or `contractId` | Direct connect, skip the session check. |
/// | `fresh = true` | Skip the session, always trigger WebAuthn. |
/// | `prompt = true` | Restore session if valid, trigger WebAuthn otherwise. |
/// | `fresh = true, prompt = true` | `fresh` takes priority; always WebAuthn. |
public struct OZConnectWalletOptions: Sendable, Equatable, Hashable {

    /// Connect directly using this credential identifier (Base64URL-encoded).
    /// When provided alone, the contract address is resolved via the
    /// storage → derivation → indexer cascade.
    public let credentialId: String?

    /// Connect directly to this contract address (`C…` strkey). Must be used
    /// with ``credentialId``.
    public let contractId: String?

    /// Force fresh WebAuthn authentication, skipping the session-restore step.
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
/// (session restore, storage → derivation → indexer cascade, ambiguous-multi-
/// contract handling), standalone passkey authentication, and retry of a
/// previously deferred or failed deployment.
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
    /// The kit connects to the wallet, emits
    /// ``OZSmartAccountEvent/walletConnected(contractId:credentialId:)`` and
    /// saves a session only after the network confirms that the submitted
    /// transaction holds exactly this wallet creation. With `autoSubmit: false`
    /// the kit does not connect.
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
    ///     it. Validated before the passkey ceremony. Maximum
    ///     ``OZConstants/maxPolicies``.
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

        let publicKey: Data
        do {
            publicKey = try SmartAccountUtils.extractPublicKeyFromRegistration(
                publicKey: registrationResult.publicKey,
                attestationObject: registrationResult.attestationObject
            )
        } catch let error as SmartAccountValidationException {
            throw error
        } catch {
            throw SmartAccountValidationException.invalidInput(
                field: "publicKey",
                reason: "Failed to extract public key from registration: \(SmartAccountException.messageOf(error) ?? "unknown")",
                cause: error
            )
        }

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
                backedUp: registrationResult.backedUp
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

        do {
            try await credentialManager.setPrimary(credentialId: credentialIdBase64url)
        } catch let error as CancellationError {
            throw error
        } catch {
            // best-effort; primary tracking is metadata only
        }

        kit.events.emit(.credentialCreated(credential: credential))

        let built = try await buildCreateContractTransaction(
            publicKey: publicKey,
            credentialId: registrationResult.credentialId,
            credentialIdBase64url: credentialIdBase64url,
            policies: effectivePolicies,
            forceMethod: forceMethod
        )

        var submission: (hash: String, fundResult: OZFundWalletResult?)?
        if autoSubmit {
            submission = try await signAndSubmitDeploy(
                built: built,
                contractId: contractId,
                credentialIdBase64url: credentialIdBase64url,
                autoFund: autoFund,
                nativeTokenContract: nativeTokenContract,
                forceMethod: forceMethod
            )
        }

        return OZCreateWalletResult(
            credentialId: credentialIdBase64url,
            contractId: contractId,
            publicKey: publicKey,
            signedTransactionXdr: built.envelopeXdr,
            relayerPayload: try built.relayerPayload,
            fundResult: submission?.fundResult,
            transactionHash: submission?.hash,
            nickname: userName
        )
    }

    /// Output of ``buildCreateContractTransaction(publicKey:credentialId:credentialIdBase64url:policies:forceMethod:)``.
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
    /// task is not cancelled.
    ///
    /// - Parameters:
    ///   - publicKey: 65-byte uncompressed secp256r1 public key extracted from
    ///     the WebAuthn registration.
    ///   - credentialId: Raw credential identifier (not Base64URL encoded).
    ///   - credentialIdBase64url: Base64URL-encoded credential identifier used
    ///     for credential-manager bookkeeping.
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
            try await recordDeploymentOutcomeSafely(
                credentialId: credentialIdBase64url,
                error: SmartAccountException.messageOf(error) ?? "Build failed"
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

    /// Submits the previously-built deploy transaction, connects after the
    /// deployment is confirmed, optionally funds the freshly deployed wallet,
    /// and best-effort deletes the transitional credential.
    ///
    /// - Parameters:
    ///   - built: Deployment carrier and creation arguments checked against confirmation.
    ///   - contractId: Deterministic address of the contract this deploy
    ///     creates; used to connect and to gate funding on the contract becoming
    ///     visible to the Soroban RPC.
    ///   - credentialIdBase64url: Base64URL-encoded credential identifier for
    ///     credential-manager bookkeeping.
    ///   - autoFund: Whether to fund the wallet via Friendbot after the deploy
    ///     confirms.
    ///   - nativeTokenContract: SAC contract used by the funding flow.
    ///   - forceMethod: Optional submission-method override.
    /// - Returns: Deployment transaction hash and optional funding outcome.
    /// - Throws: ``SmartAccountTransactionException``, ``SmartAccountValidationException``,
    ///   ``SmartAccountStorageException``, ``WebAuthnException``, `CancellationError`.
    private func signAndSubmitDeploy(
        built: BuiltDeploy,
        contractId: String,
        credentialIdBase64url: String,
        autoFund: Bool,
        nativeTokenContract: String?,
        forceMethod: OZSubmissionMethod?
    ) async throws -> (hash: String, fundResult: OZFundWalletResult?) {
        let transactionHash = try await submitDeployTransaction(
            built: built,
            credentialIdBase64url: credentialIdBase64url,
            forceMethod: forceMethod
        )

        try await connectAndSaveSession(
            credentialId: credentialIdBase64url,
            contractId: contractId
        )

        var fundResult: OZFundWalletResult?
        if autoFund, let nativeTokenContract {
            fundResult = try await fundDeployedWallet(
                contractId: contractId, nativeTokenContract: nativeTokenContract, forceMethod: forceMethod)
        }

        // A cancelled call keeps the stored credential.
        try Task.checkCancellation()
        do {
            try await credentialManager.deleteCredential(credentialId: credentialIdBase64url)
        } catch let error as CancellationError {
            throw error
        } catch {
            // best-effort: the transitional credential is no longer needed
            // after the deploy confirms; failure to delete it is not fatal.
        }

        return (transactionHash, fundResult)
    }

    /// Connects to an existing smart-account wallet.
    ///
    /// Returns ``OZConnectWalletResult`` on success, or `nil` when no valid
    /// session exists and `options.prompt == false`. The non-`nil` result is
    /// either an ``OZConnectWalletResult/connected(credentialId:contractId:restoredFromSession:)``
    /// arm (single contract resolved, kit state set, session saved) or a
    /// ``OZConnectWalletResult/ambiguous(credentialId:candidates:)`` arm (indexer
    /// reported multiple contracts — kit state NOT set, caller must let the
    /// user pick).
    ///
    /// A stored credential whose deployment failed connects like a pending one
    /// when its contract is on chain. Otherwise a connect by credential ID
    /// without a contract ID, or through the passkey prompt, throws
    /// ``SmartAccountWalletException/NotFound`` with a recovery hint.
    ///
    /// - Parameter options: Connect-wallet options. Defaults to a silent
    ///   session-only restore.
    /// - Returns: ``OZConnectWalletResult`` or `nil`.
    /// - Throws: ``WebAuthnException`` (prompt path), ``SmartAccountWalletException`` (no
    ///   contract resolved), ``SmartAccountValidationException`` (options validation),
    ///   ``SmartAccountTransactionException`` (RPC failure), ``SmartAccountIndexerException``
    ///   (indexer transport failure). ``SmartAccountWalletException/CodeNotAccepted`` if the
    ///   smart account runs code that is not in ``OZSmartAccountConfig/acceptedWasmHashes``,
    ///   or no WASM code. A session restore does not throw in that case or for a missing
    ///   wallet: it clears the stored session and continues as for a wallet that is not
    ///   on-chain.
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
        if options.credentialId != nil || options.contractId != nil {
            return try await connectWithCredentials(
                credentialId: options.credentialId,
                contractId: options.contractId
            )
        }

        if !options.fresh {
            let session: OZStoredSession? = await safeGetSession()

            if let session = session, !session.isExpired {
                do {
                    let result = try await connectWithCredentials(
                        credentialId: session.credentialId,
                        contractId: session.contractId
                    )
                    // The explicit-contractId path always returns Connected;
                    // Ambiguous is by construction unreachable here.
                    switch result {
                    case .connected(let credentialId, let contractId, _):
                        return .connected(
                            credentialId: credentialId,
                            contractId: contractId,
                            restoredFromSession: true
                        )
                    case .ambiguous:
                        // unreachable per the explicit-contractId branch of
                        // connectWithCredentials; surface as a defensive error
                        throw SmartAccountWalletException.notFound(
                            identifier: session.contractId
                        )
                    }
                } catch where error is SmartAccountWalletException.NotFound
                    || error is SmartAccountWalletException.CodeNotAccepted {
                    // A wallet whose code is not accepted is treated like a
                    // missing one. The session is cleared and the caller sees
                    // the error on the next explicit connect.
                    try Task.checkCancellation()
                    do {
                        try await kit.removeSessionIfFor(contractId: session.contractId)
                    } catch {}
                    // fall through
                }
                // Any other exception propagates so transient RPC failures do
                // not silently clear the session.
            } else if let session = session, session.isExpired {
                kit.events.emit(
                    .sessionExpired(
                        contractId: session.contractId,
                        credentialId: session.credentialId
                    )
                )
                // An expiration listener can cancel before session removal.
                try Task.checkCancellation()
                await safeClearSession()
            }

            if !options.prompt {
                return nil
            }
        }

        guard let webauthnProvider = kit.config.webauthnProvider else {
            throw WebAuthnException.notSupported(
                details: "No WebAuthnProvider configured. Set webauthnProvider in config before calling connectWallet()."
            )
        }

        let challengeData = try OZWalletOperations.secureRandomData(count: 32)
        let authenticationResult: WebAuthnAuthenticationResult
        // A preceding read can cancel the caller before this prompt.
        try Task.checkCancellation()
        do {
            authenticationResult = try await webauthnProvider.authenticate(
                challenge: challengeData,
                allowCredentials: nil
            )
        } catch let error as WebAuthnException {
            throw error
        } catch {
            throw WebAuthnException.authenticationFailed(
                reason: SmartAccountException.messageOf(error) ?? "WebAuthn authentication failed",
                cause: error
            )
        }

        let credentialIdBase64url = authenticationResult.credentialId.base64URLEncodedString()

        // why: cascade storage -> deterministic derivation -> indexer fallback.
        // Storage hits short-circuit at stage A; deterministic derivation is the
        // happy path when the contract was deployed by this kit; the indexer is
        // a last-resort lookup for cross-device discovery.
        var contractId: String? = nil
        var storedDeploymentFailed = false

        let stored: OZStoredCredential? = await safeGetCredential(
            credentialId: credentialIdBase64url
        )
        if let stored = stored {
            if stored.deploymentStatus == .failed {
                // A failed record without a contract ID does not fall through to
                // derivation or indexer discovery.
                guard let storedContractId = stored.contractId, !storedContractId.isEmpty else {
                    throw failedDeploymentNotFound(credentialId: credentialIdBase64url)
                }
                storedDeploymentFailed = true
                contractId = storedContractId
            } else {
                contractId = stored.contractId
            }
        }

        if contractId == nil {
            let deployer = try await kit.getDeployer()
            let derivedContractId = try SmartAccountUtils.deriveContractAddress(
                credentialId: authenticationResult.credentialId,
                deployerPublicKey: deployer.accountId,
                networkPassphrase: kit.config.networkPassphrase
            )
            do {
                try await verifyContractExists(contractId: derivedContractId)
                contractId = derivedContractId
            } catch let error as SmartAccountWalletException.NotFound {
                _ = error
                // Address well-formed but no contract on-chain — fall through.
            }
        }

        if contractId == nil {
            guard let indexer = kit.indexerClient else {
                throw SmartAccountWalletException.notFound(
                    identifier: credentialIdBase64url +
                        " (no contract was found at the derived address and no indexer is configured)"
                )
            }
            let lookup = try await indexer.lookupByCredentialId(
                credentialId: credentialIdBase64url
            )
            let candidates = lookup.contracts
            switch candidates.count {
            case 0:
                throw SmartAccountWalletException.notFound(
                    identifier: credentialIdBase64url
                )
            case 1:
                guard let candidate = candidates.first?.contractId else {
                    throw SmartAccountWalletException.notFound(
                        identifier: credentialIdBase64url
                    )
                }
                try await verifyContractExists(contractId: candidate)
                contractId = candidate
            default:
                return .ambiguous(
                    credentialId: credentialIdBase64url,
                    candidates: candidates.map { $0.contractId }
                )
            }
        }

        guard let finalContractId = contractId else {
            throw SmartAccountWalletException.notFound(
                identifier: "Could not determine contract ID for credential \(credentialIdBase64url)"
            )
        }

        // End-of-cascade verify. Redundant for the derivation / N=1 paths;
        // mandatory for the storage-hit path (pending or failed credential).
        // The address alone does not identify the code. An upgrade or a
        // deployment by another party can put other code at it.
        let instanceEntry: LedgerEntry
        do {
            instanceEntry = try await verifyContractExists(contractId: finalContractId)
        } catch let error as SmartAccountWalletException.NotFound {
            // Surface the deployment-failure recovery hint when the failed contract is absent on-chain.
            if storedDeploymentFailed {
                throw failedDeploymentNotFound(credentialId: credentialIdBase64url)
            }
            throw error
        }
        try await checkAcceptedCode(contractId: finalContractId, entry: instanceEntry)

        // best-effort: delete transitional credential after on-chain confirm
        do {
            try await credentialManager.deleteCredential(credentialId: credentialIdBase64url)
        } catch {
            // best-effort
        }

        try await connectAndSaveSession(credentialId: credentialIdBase64url, contractId: finalContractId)

        return .connected(
            credentialId: credentialIdBase64url,
            contractId: finalContractId,
            restoredFromSession: false
        )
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
    /// verified before the connected state is set.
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

        let instanceEntry = try await verifyContractExists(contractId: contractId)
        try await checkAcceptedCode(contractId: contractId, entry: instanceEntry)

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
    /// Used to authenticate the user before contract selection (for example to
    /// discover deployed contracts via the indexer) or for multi-signer
    /// operations that do not require a fully-connected kit state.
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
    ///   ``SmartAccountValidationException`` (signature normalisation failure).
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
                // Storage entries are written under the canonical unpadded
                // Base64URL form produced by ``Data.base64URLEncodedString()``;
                // normalise the caller-supplied id before the storage lookup
                // so padded inputs resolve to the same allow-list entry.
                let credIdStr = OZSmartAccountBuilders.strippedBase64URLPadding(rawCredIdStr)
                let idBytes: Data
                do {
                    idBytes = try Data(base64URLEncoded: credIdStr)
                } catch {
                    throw SmartAccountValidationException.invalidInput(
                        field: "credentialIds",
                        reason: "Invalid Base64URL-encoded credential ID: \(credIdStr)",
                        cause: error
                    )
                }
                let stored = await safeGetCredential(credentialId: credIdStr)
                built.append(WebAuthnAllowCredential(id: idBytes, transports: stored?.transports))
            }
            allowCredentials = built
        }

        let authenticationResult: WebAuthnAuthenticationResult
        // A preceding read can cancel the caller before this prompt.
        try Task.checkCancellation()
        do {
            authenticationResult = try await webauthnProvider.authenticate(
                challenge: challengeData,
                allowCredentials: allowCredentials
            )
        } catch let error as WebAuthnException {
            throw error
        } catch {
            throw WebAuthnException.authenticationFailed(
                reason: SmartAccountException.messageOf(error) ?? "WebAuthn authentication failed",
                cause: error
            )
        }

        let credentialIdBase64url = authenticationResult.credentialId.base64URLEncodedString()

        let normalizedSignature: Data
        do {
            normalizedSignature = try SmartAccountUtils.normalizeSignature(
                authenticationResult.signature
            )
        } catch let error as SmartAccountValidationException {
            throw error
        } catch {
            throw SmartAccountValidationException.invalidInput(
                field: "signature",
                reason: "Failed to normalize WebAuthn signature: \(SmartAccountException.messageOf(error) ?? "unknown")",
                cause: error
            )
        }

        let webAuthnSignature: OZWebAuthnSignature
        do {
            webAuthnSignature = try OZWebAuthnSignature(
                authenticatorData: authenticationResult.authenticatorData,
                clientData: authenticationResult.clientDataJSON,
                signature: normalizedSignature
            )
        } catch let error as SmartAccountValidationException {
            throw error
        } catch {
            throw SmartAccountValidationException.invalidInput(
                field: "signature",
                reason: "Failed to build WebAuthn signature: \(SmartAccountException.messageOf(error) ?? "unknown")",
                cause: error
            )
        }

        // best-effort: look up the stored public key
        var publicKey = Data()
        if let stored = await safeGetCredential(credentialId: credentialIdBase64url) {
            publicKey = stored.publicKey
        }

        return OZAuthenticatePasskeyResult(
            credentialId: credentialIdBase64url,
            signature: webAuthnSignature,
            publicKey: publicKey
        )
    }

    /// Deploys a wallet from a previously created pending credential.
    ///
    /// Used to retry a failed deployment or to submit a wallet created with
    /// `createWallet(autoSubmit: false)`. The credential must exist in storage
    /// with a valid `publicKey` and `contractId`.
    ///
    /// The stored `contractId` must equal the address derived from the
    /// credential ID and the configured deployer. The kit connects only after
    /// the network confirms the wallet creation; with `autoSubmit: false` it
    /// does not connect.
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
    ///     it. Maximum ``OZConstants/maxPolicies``.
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

        // Normalise caller-supplied Base64URL credential id by stripping any
        // trailing `=` padding so storage lookups, connected-state writes,
        // event payloads, and the saved session all use the canonical unpadded
        // form produced by ``Data.base64URLEncodedString()``.
        let credentialId = OZSmartAccountBuilders.strippedBase64URLPadding(credentialId)

        // A cancelled call reads no credential.
        try Task.checkCancellation()
        let credential = try await credentialManager.getCredential(
            credentialId: credentialId
        )
        guard let credential = credential else {
            throw SmartAccountCredentialException.notFound(credentialId: credentialId)
        }

        let publicKey = credential.publicKey
        if publicKey.isEmpty {
            throw SmartAccountCredentialException.invalid(
                reason: "Credential '\(credentialId)' is missing publicKey"
            )
        }
        guard let contractId = credential.contractId, !contractId.isEmpty else {
            throw SmartAccountCredentialException.invalid(
                reason: "Credential '\(credentialId)' is missing contractId"
            )
        }

        let credentialIdBytes: Data
        do {
            credentialIdBytes = try Data(base64URLEncoded: credentialId)
        } catch {
            throw SmartAccountCredentialException.invalid(
                reason: "Invalid Base64URL-encoded credential ID: \(credentialId)",
                cause: error
            )
        }

        // why: re-derive the contract address from the credential ID, the
        // deployer and the network passphrase, and compare it against
        // `credential.contractId`. Storage that has been tampered with
        // out-of-band could otherwise drive a deploy against an address that
        // does not correspond to the credential's deterministic identity.
        let deployer = try await kit.getDeployer()
        let derivedContractId = try SmartAccountUtils.deriveContractAddress(
            credentialId: credentialIdBytes,
            deployerPublicKey: deployer.accountId,
            networkPassphrase: kit.config.networkPassphrase
        )
        if derivedContractId != contractId {
            throw SmartAccountCredentialException.invalid(
                reason: "Stored credential '\(credentialId)' contractId (\(SecretSeedRedaction.keyPositionText(contractId))) does not match deterministically derived contractId (\(derivedContractId)); refusing to deploy against a divergent address."
            )
        }

        try requireDeployerCanSign(deployer)
        if autoSubmit { try await requireDeploymentRelayer(deployer: deployer, forceMethod: forceMethod) }
        let built = try await buildCreateContractTransaction(
            publicKey: publicKey, credentialId: credentialIdBytes,
            credentialIdBase64url: credentialId, policies: effectivePolicies, forceMethod: forceMethod
        )
        let submission = autoSubmit ? try await signAndSubmitDeploy(
            built: built, contractId: contractId, credentialIdBase64url: credentialId,
            autoFund: autoFund, nativeTokenContract: nativeTokenContract, forceMethod: forceMethod
        ) : nil
        return OZDeployPendingResult(
            contractId: contractId, signedTransactionXdr: built.envelopeXdr,
            relayerPayload: try built.relayerPayload, fundResult: submission?.fundResult,
            transactionHash: submission?.hash
        )
    }

    // MARK: - Private helpers

    /// Passthrough to the kit's transaction-operations instance.
    private var transactionOperations: OZTransactionOperations {
        return kit.transactionOperations
    }

    /// Connects to a wallet using an explicit credential id and / or contract
    /// id. When both are supplied, the cascade is bypassed; when only the
    /// credential id is supplied, the storage → derivation → indexer cascade
    /// drives the contract resolution.
    private func connectWithCredentials(
        credentialId: String?,
        contractId: String?
    ) async throws -> OZConnectWalletResult {
        // contractId requires credentialId
        if contractId != nil && credentialId == nil {
            throw SmartAccountValidationException.invalidInput(
                field: "contractId",
                reason: "contractId option requires credentialId to be provided"
            )
        }

        // An empty credential id is not a valid WebAuthn credential. Reject a
        // blank or whitespace-only id up front so the cascade only ever runs
        // against a real Base64URL credential. Headless callers use
        // ``connectToContract(contractId:)`` instead.
        if let credentialId = credentialId,
           credentialId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw SmartAccountValidationException.invalidInput(
                field: "credentialId",
                reason: "credentialId must not be empty or blank"
            )
        }

        // Normalise caller-supplied Base64URL credential id by stripping any
        // trailing `=` padding so storage-key lookups, connected-state writes,
        // event payloads, and the saved session all use the canonical unpadded
        // form produced by ``Data.base64URLEncodedString()``.
        let credentialId = credentialId.map(OZSmartAccountBuilders.strippedBase64URLPadding)

        // A pure-padding credential id (for example "==") is neither empty nor
        // whitespace, so it slips past the blank check above, yet padding
        // stripping collapses it to the empty string here. An empty credential
        // id is not a valid WebAuthn credential, so reject the normalised-empty
        // form too.
        if let credentialId = credentialId, credentialId.isEmpty {
            throw SmartAccountValidationException.invalidInput(
                field: "credentialId",
                reason: "credentialId must not be empty or blank"
            )
        }

        var finalContractId: String? = contractId
        var storedDeploymentFailed = false

        if let credentialId = credentialId, finalContractId == nil {
            // Stage A: storage
            let stored: OZStoredCredential? = await safeGetCredential(
                credentialId: credentialId
            )
            if let stored = stored {
                if stored.deploymentStatus == .failed {
                    // A failed record without a contract ID does not fall through to
                    // derivation or indexer discovery.
                    guard let storedContractId = stored.contractId, !storedContractId.isEmpty else {
                        throw failedDeploymentNotFound(credentialId: credentialId)
                    }
                    storedDeploymentFailed = true
                    finalContractId = storedContractId
                } else {
                    finalContractId = stored.contractId
                }
            }

            // Stage B: derivation
            if finalContractId == nil {
                let deployer = try await kit.getDeployer()
                let credentialIdBytes: Data
                do {
                    credentialIdBytes = try Data(base64URLEncoded: credentialId)
                } catch {
                    throw SmartAccountValidationException.invalidInput(
                        field: "credentialId",
                        reason: "Invalid Base64URL-encoded credential ID",
                        cause: error
                    )
                }
                let derivedContractId = try SmartAccountUtils.deriveContractAddress(
                    credentialId: credentialIdBytes,
                    deployerPublicKey: deployer.accountId,
                    networkPassphrase: kit.config.networkPassphrase
                )
                do {
                    try await verifyContractExists(contractId: derivedContractId)
                    finalContractId = derivedContractId
                } catch let error as SmartAccountWalletException.NotFound {
                    _ = error
                    // fall through to indexer
                }
            }

            // Stage C: indexer
            if finalContractId == nil {
                guard let indexer = kit.indexerClient else {
                    throw SmartAccountWalletException.notFound(
                        identifier: credentialId +
                            " (no contract was found at the derived address and no indexer is configured)"
                    )
                }
                let lookup = try await indexer.lookupByCredentialId(
                    credentialId: credentialId
                )
                let candidates = lookup.contracts
                switch candidates.count {
                case 0:
                    throw SmartAccountWalletException.notFound(
                        identifier: credentialId
                    )
                case 1:
                    guard let candidate = candidates.first?.contractId else {
                        throw SmartAccountWalletException.notFound(
                            identifier: credentialId
                        )
                    }
                    try await verifyContractExists(contractId: candidate)
                    finalContractId = candidate
                default:
                    return .ambiguous(
                        credentialId: credentialId,
                        candidates: candidates.map { $0.contractId }
                    )
                }
            }
        }

        guard let credentialId = credentialId,
              let finalContractId = finalContractId else {
            throw SmartAccountWalletException.notFound(
                identifier: "Could not determine credential ID or contract ID"
            )
        }

        // End-of-cascade on-chain verify.
        let instanceEntry: LedgerEntry
        do {
            instanceEntry = try await verifyContractExists(contractId: finalContractId)
        } catch let error as SmartAccountWalletException.NotFound {
            // Surface the deployment-failure recovery hint when the failed contract is absent on-chain.
            if storedDeploymentFailed {
                throw failedDeploymentNotFound(credentialId: credentialId)
            }
            throw error
        }
        try await checkAcceptedCode(contractId: finalContractId, entry: instanceEntry)

        do {
            try await credentialManager.deleteCredential(credentialId: credentialId)
        } catch {
            // best-effort
        }

        try await connectAndSaveSession(credentialId: credentialId, contractId: finalContractId)

        return .connected(
            credentialId: credentialId,
            contractId: finalContractId,
            restoredFromSession: false
        )
    }

    /// Builds the wallet-not-found error with a recovery hint for a stored
    /// credential whose deployment previously failed.
    private func failedDeploymentNotFound(
        credentialId: String
    ) -> SmartAccountWalletException.NotFound {
        return SmartAccountWalletException.notFound(
            identifier: credentialId +
                " (smart account deployment previously failed; call deployPendingCredential() to retry or deleteCredential() to start over)"
        )
    }

    /// Verifies the supplied contract address has a live instance ledger entry.
    ///
    /// - An invalid address or an empty RPC answer throws
    ///   ``SmartAccountWalletException/NotFound``; an invalid address never repeats a secret seed.
    /// - Any RPC failure throws ``SmartAccountTransactionException/SubmissionFailed``
    ///   with the RPC error as its cause, because the lookup is inconclusive.
    ///
    /// - Returns: The instance entry.
    @discardableResult
    private func verifyContractExists(contractId: String) async throws -> LedgerEntry {
        let instanceKey: String
        do {
            instanceKey = try OZTransactionOperations.contractInstanceLedgerKey(contractId: contractId)
        } catch {
            throw SmartAccountWalletException.notFound(
                identifier: SecretSeedRedaction.keyPositionText(contractId)
            )
        }
        let response = await kit.sorobanServer.getLedgerEntries(base64EncodedKeys: [instanceKey])
        switch response {
        case .success(let response):
            guard let entry = response.entries.first else {
                throw SmartAccountWalletException.notFound(identifier: contractId)
            }
            return entry
        case .failure(let error):
            throw SmartAccountTransactionException.submissionFailed(
                reason: "Contract lookup failed for \(contractId): \(rpcErrorMessage(error))",
                cause: error
            )
        }
    }

    /// Checks the code of the instance entry. On a refusal it disconnects the
    /// kit from the contract and removes its stored session. A decode failure
    /// is a failed lookup: it says nothing about the code.
    private func checkAcceptedCode(contractId: String, entry: LedgerEntry) async throws {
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
            try Task.checkCancellation()
            await kit.dropRefusedWallet(contractId: contractId)
            throw error
        }
    }

    /// Sets the kit's connected state, emits `walletConnected`, and persists the session.
    private func connectAndSaveSession(
        credentialId: String,
        contractId: String
    ) async throws {
        // A cancelled call keeps the previous connection and session.
        try Task.checkCancellation()
        kit.setConnectedState(
            credentialId: credentialId,
            contractId: contractId
        )
        kit.events.emit(
            .walletConnected(
                contractId: contractId,
                credentialId: credentialId
            )
        )
        // A connection listener can cancel before session persistence.
        try Task.checkCancellation()
        try await saveSession(
            credentialId: credentialId,
            contractId: contractId
        )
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
            var credentials = SorobanAddressCredentialsXDR(
                address: deployerSCAddress, nonce: try OZTransactionOperations.generateNonce(),
                signatureExpirationLedger: expiration, signature: .void)
            var entry = SorobanAuthorizationEntryXDR(credentials: .address(credentials), rootInvocation: root)
            if let deployerSigner = kit.config.deployerSigner {
                credentials.signature = try await deployerSignerSignature(deployerSigner, entry: entry, deployer: deployer)
                entry.credentials = .address(credentials)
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

    /// Submits the supplied deploy transaction and polls for confirmation
    /// using the 10-attempt, 2-second cadence required by the deploy path.
    /// Returns only after the confirmed transaction holds exactly the built wallet creation.
    private func submitDeployTransaction(
        built: BuiltDeploy,
        credentialIdBase64url: String,
        forceMethod: OZSubmissionMethod?
    ) async throws -> String {
        let deployer = try await kit.getDeployer()
        try await requireDeploymentRelayer(deployer: deployer, forceMethod: forceMethod)
        let expectedCreateContractArgs = built.createContractArgs
        let useRelayer = resolveSubmissionMethod(forceMethod: forceMethod) == .relayer

        let transactionHash: String

        if useRelayer {
            guard let relayer = kit.relayerClient else {
                throw SmartAccountTransactionException.submissionFailed(
                    reason: "Relayer was selected but no relayer is configured"
                )
            }
            let relayerResponse: OZRelayerResponse
            if let authorization = built.authorization {
                relayerResponse = await relayer.send(
                    hostFunction: authorization.function, authEntries: [authorization.entry])
            } else {
                let envelope: TransactionEnvelopeXDR
                do {
                    envelope = try built.transaction.transactionXDR.toEnvelopeXDR()
                } catch {
                    try await recordDeploymentOutcomeSafely(
                        credentialId: credentialIdBase64url,
                        error: "Failed to build signed envelope: \(SmartAccountException.messageOf(error) ?? "unknown")"
                    )
                    throw SmartAccountTransactionException.submissionFailed(
                        reason: "Failed to build signed envelope: \(SmartAccountException.messageOf(error) ?? "unknown")",
                        cause: error
                    )
                }
                relayerResponse = await relayer.sendXdr(transactionEnvelope: envelope)
            }
            if !relayerResponse.success {
                let errorMsg = relayerResponse.error ?? "Relayer submission failed"
                try await recordDeploymentOutcomeSafely(
                    credentialId: credentialIdBase64url,
                    error: "Relayer error: \(errorMsg)"
                )
                throw SmartAccountTransactionException.submissionFailed(
                    reason: "Deployment relayer error: \(errorMsg)"
                )
            }
            guard let hash = relayerResponse.hash, !hash.isEmpty else {
                try await recordDeploymentOutcomeSafely(
                    credentialId: credentialIdBase64url,
                    error: "No transaction hash returned from relayer"
                )
                throw SmartAccountTransactionException.submissionFailed(
                    reason: "No transaction hash returned from relayer"
                )
            }
            transactionHash = hash
        } else {
            let sendResponse = await kit.sorobanServer.sendTransaction(transaction: built.transaction)
            switch sendResponse {
            case .success(let sendResult):
                // A PENDING submission was accepted into the network's
                // transaction queue and a DUPLICATE one names a transaction
                // already in that queue, so both poll to the true outcome
                // below. Any other status reports a submission the network
                // did not queue, so polling its hash cannot find a result.
                if sendResult.status != SendTransactionResponse.STATUS_PENDING
                    && sendResult.status != SendTransactionResponse.STATUS_DUPLICATE {
                    var errorMessage = "Deployment transaction failed with status: \(sendResult.status)"
                    if let errorResultXdr = sendResult.errorResultXdr {
                        errorMessage += ", error transaction result xdr: \(errorResultXdr)"
                    }
                    try await recordDeploymentOutcomeSafely(
                        credentialId: credentialIdBase64url,
                        error: errorMessage
                    )
                    throw SmartAccountTransactionException.submissionFailed(
                        reason: errorMessage
                    )
                }
                guard !sendResult.transactionId.isEmpty else {
                    try await recordDeploymentOutcomeSafely(
                        credentialId: credentialIdBase64url,
                        error: "No transaction hash returned from submission"
                    )
                    throw SmartAccountTransactionException.submissionFailed(
                        reason: "No transaction hash returned from submission"
                    )
                }
                transactionHash = sendResult.transactionId
            case .failure(let error):
                try await recordDeploymentOutcomeSafely(
                    credentialId: credentialIdBase64url,
                    error: "Failed to send transaction: \(rpcErrorMessage(error))"
                )
                throw SmartAccountTransactionException.submissionFailed(
                    reason: "Failed to send deployment transaction: \(rpcErrorMessage(error))",
                    cause: error
                )
            }
        }

        // Poll for confirmation: 10 attempts, 2 seconds between each.
        var confirmed = false
        for attempt in 1...10 {
            try await sleep(2_000_000_000)
            let txStatusResponse = await kit.sorobanServer.getTransaction(
                transactionHash: transactionHash
            )
            switch txStatusResponse {
            case .success(let txStatus):
                switch txStatus.status {
                case GetTransactionResponse.STATUS_SUCCESS:
                    try await verifyConfirmedDeployment(
                        txStatus: txStatus,
                        reportedHash: transactionHash,
                        expectedCreateContractArgs: expectedCreateContractArgs,
                        credentialIdBase64url: credentialIdBase64url
                    )
                    confirmed = true
                case GetTransactionResponse.STATUS_FAILED:
                    try await recordDeploymentOutcomeSafely(
                        credentialId: credentialIdBase64url,
                        error: "\(txStatus.resultXdr ?? "Deployment failed on-chain") (transaction \(transactionHash))",
                        transactionHash: transactionHash
                    )
                    throw SmartAccountTransactionException.submissionFailed(
                        reason: "Deployment failed: \(txStatus.resultXdr ?? "unknown") (transaction \(transactionHash))"
                    )
                default:
                    continue
                }
            case .failure:
                if attempt < 10 {
                    continue
                }
                try await recordDeploymentOutcomeSafely(
                    credentialId: credentialIdBase64url,
                    error: "Deployment confirmation timed out (transaction \(transactionHash))",
                    transactionHash: transactionHash, status: .pending
                )
                throw SmartAccountTransactionException.timeout(
                    details: "Deployment confirmation timed out (transaction \(transactionHash))"
                )
            }
            if confirmed { break }
        }

        if !confirmed {
            try await recordDeploymentOutcomeSafely(
                credentialId: credentialIdBase64url,
                error: "Deployment confirmation timed out (transaction \(transactionHash))",
                transactionHash: transactionHash, status: .pending
            )
            throw SmartAccountTransactionException.timeout(
                details: "Deployment confirmation timed out (transaction \(transactionHash))"
            )
        }

        return transactionHash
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
            try await recordDeploymentOutcomeSafely(
                credentialId: credentialIdBase64url,
                error: reason, transactionHash: reportedHash, status: .pending
            )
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

        guard let envelope = txStatus.transactionEnvelope else {
            try await fail(unavailableReason)
        }

        let network = Network.custom(passphrase: kit.config.networkPassphrase)
        let envelopeHashData: Data
        let operations: [OperationXDR]
        switch envelope {
        case .v0:
            // A V0 transaction has no Soroban data extension and cannot carry a wallet creation.
            try await fail(unexpectedDeploymentReason)
        case .v1(let v1Envelope):
            // The decoded XDR encodes to the bytes the network hashed.
            do {
                envelopeHashData = try v1Envelope.tx.hash(network: network)
            } catch {
                try await fail(unavailableReason, cause: error)
            }
            operations = v1Envelope.tx.operations
        case .feeBump(let feeBumpEnvelope):
            // The decoded XDR encodes to the bytes the network hashed.
            do {
                envelopeHashData = try feeBumpEnvelope.tx.hash(network: network)
            } catch {
                try await fail(unavailableReason, cause: error)
            }
            switch feeBumpEnvelope.tx.innerTx {
            case .v1(let innerEnvelope):
                operations = innerEnvelope.tx.operations
            }
        }

        if envelopeHashData.base16EncodedString() != reportedHash.lowercased() {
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

    private func safeGetSession() async -> OZStoredSession? {
        do {
            return try await kit.getStorage().getSession()
        } catch {
            return nil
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
                reason: "Refusing to source a smart-account deployment from \(name). It is sign-only: it may sign the deploy authorization entry, but must never provide the transaction sequence or fees. Configure a `relayerUrl`, or set a dedicated `deployerKeypair` you control.")
        }
    }

    /// Refuses, for both `autoSubmit` values, a deployer without a secret key or a `deployerSigner`.
    private func requireDeployerCanSign(_ deployer: KeyPair) throws {
        if deployer.privateKey == nil && kit.config.deployerSigner == nil {
            throw SmartAccountTransactionException.submissionFailed(
                reason: "The deployer \(deployer.accountId) holds no secret key, so it cannot sign its deployment authorization entry. Set a `deployerSigner` that signs for it, or a `deployerKeypair` with its secret key.")
        }
    }

    /// The account signature of `signer` for `entry`; a signer error is a `SigningFailed`.
    private func deployerSignerSignature(
        _ signer: OZDeployerSigner,
        entry: SorobanAuthorizationEntryXDR,
        deployer: KeyPair
    ) async throws -> SCValXDR {
        let preimage = Data(try XDREncoder.encode(entry.buildPreimage(network: .custom(passphrase: kit.config.networkPassphrase))))
        let result: OZSignAuthEntryResult
        do {
            result = try await signer.signAuthEntry(
                preimageXdr: preimage.base64EncodedString(),
                options: OZSignAuthEntryOptions(networkPassphrase: kit.config.networkPassphrase, address: deployer.accountId))
        } catch {
            throw SmartAccountTransactionException.signingFailed(
                reason: "deployerSigner failed to sign the deployment authorization entry of \(deployer.accountId): \(SmartAccountException.messageOf(error) ?? "unknown")",
                cause: error)
        }
        let signature = try OZWalletOperations.verifiedDeployerSignature(result, preimage: preimage, deployer: deployer)
        return OZTransactionOperations.classicalEd25519SignatureScVal(
            publicKey: Data(deployer.publicKey.bytes), signature: signature)
    }

    /// The raw signature of `result`, checked here because with `autoSubmit: false` the signed
    /// entry leaves the kit without a further simulation; a failed check is a `SigningFailed`.
    private static func verifiedDeployerSignature(
        _ result: OZSignAuthEntryResult,
        preimage: Data,
        deployer: KeyPair
    ) throws -> Data {
        let decoded = Data(base64Encoded: result.signedAuthEntry)
        guard let signature = decoded, signature.count == StellarProtocolConstants.ED25519_SIGNATURE_SIZE else {
            throw SmartAccountTransactionException.signingFailed(
                reason: "deployerSigner must return a base64-encoded \(StellarProtocolConstants.ED25519_SIGNATURE_SIZE)-byte Ed25519 signature, got \(decoded.map { "\($0.count) bytes" } ?? "a value that is not base64")")
        }
        if let signerAddress = result.signerAddress, signerAddress != deployer.accountId {
            throw SmartAccountTransactionException.signingFailed(
                reason: "deployerSigner reported the signer \(SecretSeedRedaction.keyPositionText(signerAddress)) instead of the deployer \(deployer.accountId)")
        }
        guard try deployer.verify(signature: [UInt8](signature), message: [UInt8](preimage.sha256Hash)) else {
            throw SmartAccountTransactionException.signingFailed(
                reason: "deployerSigner returned a signature that does not verify against the deployer \(deployer.accountId)")
        }
        return signature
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

    private func recordDeploymentOutcomeSafely(credentialId: String, error: String,
                                            transactionHash: String? = nil,
                                            status: OZCredentialDeploymentStatus = .failed) async throws {
        // A cancelled call leaves the credential with the status and error it has.
        try Task.checkCancellation()
        do {
            if let transactionHash {
                try await kit.getStorage().update(credentialId: credentialId, updates: OZStoredCredentialUpdate(
                    deploymentStatus: status, deploymentError: error,
                    deploymentTransactionHash: transactionHash))
            } else {
                try await credentialManager.markDeploymentFailed(credentialId: credentialId, error: error)
            }
        } catch let error as CancellationError {
            throw error
        } catch {
            // best-effort; the credential update is non-critical
        }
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
