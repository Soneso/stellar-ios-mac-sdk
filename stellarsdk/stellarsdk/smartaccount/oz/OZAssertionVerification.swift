//
//  OZAssertionVerification.swift
//  stellarsdk
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import Foundation

/// A WebAuthn assertion over a challenge the SDK generated.
internal struct OZFreshAssertion {

    /// The 32 random bytes the passkey signed.
    let challenge: Data

    /// The authenticator's answer.
    let result: WebAuthnAuthenticationResult

    /// The asserting credential, unpadded base64url.
    var credentialId: String {
        return result.credentialId.base64URLEncodedString()
    }
}

/// Obtains fresh WebAuthn assertions and verifies them by simulating `verify` of the
/// configured WebAuthn verifier, the contract that checks every passkey signature of the
/// wallet. The verifier checks the type `webauthn.get`, the challenge, the user-present and
/// user-verified flags, the backup flags and the P-256 signature; it reads no wallet.
internal struct OZAssertionVerification {

    let kit: OZSmartAccountKitProtocol

    /// Runs a passkey ceremony over a fresh 32-byte challenge, restricted to
    /// `credentialId` when one is given.
    ///
    /// - Throws: ``WebAuthnException/NotSupported`` without a WebAuthn provider;
    ///   ``SmartAccountValidationException/InvalidInput`` when the ceremony names another
    ///   credential than the requested one; the provider's errors.
    func obtain(credentialId: Data?, transports: [String]?) async throws -> OZFreshAssertion {
        guard let provider = kit.config.webauthnProvider else {
            throw WebAuthnException.notSupported(
                details: "No WebAuthnProvider configured. A connect without an approved record needs a fresh passkey assertion."
            )
        }
        let challenge = try OZWalletOperations.secureRandomData(count: 32)
        // A preceding read can cancel the caller before this prompt.
        try Task.checkCancellation()
        let result: WebAuthnAuthenticationResult
        do {
            result = try await provider.authenticate(
                challenge: challenge,
                allowCredentials: credentialId.map { [WebAuthnAllowCredential(id: $0, transports: transports)] }
            )
        } catch let error as WebAuthnException {
            throw error
        } catch {
            throw WebAuthnException.authenticationFailed(
                reason: SmartAccountException.messageOf(error) ?? "WebAuthn authentication failed",
                cause: error
            )
        }
        if let credentialId, result.credentialId != credentialId {
            throw SmartAccountValidationException.invalidInput(
                field: "credentialId",
                reason: "The passkey ceremony returned credential \(result.credentialId.base64URLEncodedString()) instead of the requested \(credentialId.base64URLEncodedString())"
            )
        }
        return OZFreshAssertion(challenge: challenge, result: result)
    }

    /// Verifies `assertion` against the passkey `keyData` (public key followed by credential
    /// ID) by simulating the verifier's `verify`.
    ///
    /// `true` passes. `false`, a contract error of the verifier and a failed cryptographic
    /// check in the host are refusals of the verifier. A restore preamble, any other host
    /// error and any other result say nothing about the assertion, so they are thrown as
    /// simulation failures.
    ///
    /// - Throws: ``SmartAccountWalletException/OwnershipUnverified`` with the simulation
    ///   error for a refusal; ``SmartAccountValidationException/InvalidInput`` for a
    ///   signature that is not strict DER; ``SmartAccountTransactionException/SimulationFailed``
    ///   for a failed simulation or request.
    func verify(_ assertion: OZFreshAssertion, keyData: Data, contractId: String) async throws {
        let signature = try OZWebAuthnSignature(
            authenticatorData: assertion.result.authenticatorData,
            clientData: assertion.result.clientDataJSON,
            signature: try SmartAccountUtils.normalizeSignature(assertion.result.signature)
        )
        let hostFunction = HostFunctionXDR.invokeContract(InvokeContractArgsXDR(
            contractAddress: try SCAddressXDR(contractId: kit.config.webauthnVerifierAddress),
            functionName: OZAssertionVerification.verifyFunction,
            args: [.bytes(assertion.challenge), .bytes(keyData), .bytes(try signature.toAuthPayloadBytes())]
        ))
        let transaction = try Transaction(
            sourceAccount: try kit.transactionOperations.placeholderSourceAccount(),
            operations: [InvokeHostFunctionOperation(hostFunction: hostFunction)],
            memo: Memo.none,
            maxOperationFee: StellarProtocolConstants.MIN_BASE_FEE
        )
        let request = SimulateTransactionRequest(transaction: transaction, useUpgradedAuth: kit.config.useUpgradedAuth)

        let simulation: SimulateTransactionResponse
        switch await kit.sorobanServer.simulateTransaction(simulateTxRequest: request) {
        case .success(let response):
            simulation = response
        case .failure(let error):
            throw SmartAccountTransactionException.simulationFailed(
                reason: "The WebAuthn verifier simulation request failed: \(error)", cause: error)
        }
        if let error = simulation.error {
            switch HostErrorHeader.parse(firstLineOf: Substring(error)) {
            case .contract?, .crypto?:
                throw refusal(assertion, contractId: contractId, detail: error)
            default:
                throw SmartAccountTransactionException.simulationFailed(
                    reason: "The WebAuthn verifier simulation failed: \(error)",
                    diagnosticEventsXdr: simulation.events ?? [],
                    reportedContractError: simulation.reportedContractError()
                )
            }
        }
        if simulation.restorePreamble != nil {
            throw SmartAccountTransactionException.simulationFailed(
                reason: "The WebAuthn verifier simulation needs a restore of archived entries first")
        }
        switch simulation.results?.first?.value {
        case .bool(true)?:
            return
        case .bool(false)?:
            throw refusal(assertion, contractId: contractId, detail: "verify returned false")
        default:
            throw SmartAccountTransactionException.simulationFailed(
                reason: "The WebAuthn verifier simulation returned no boolean")
        }
    }

    /// The verifier function the simulation calls (OpenZeppelin `Verifier::verify`).
    private static let verifyFunction = "verify"

    private func refusal(_ assertion: OZFreshAssertion, contractId: String, detail: String) -> Error {
        return SmartAccountWalletException.ownershipUnverified(
            contractId: contractId,
            credentialId: assertion.credentialId,
            details: "the WebAuthn verifier refused the passkey assertion: \(detail)"
        )
    }
}
