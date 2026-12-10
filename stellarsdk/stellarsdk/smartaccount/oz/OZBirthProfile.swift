//
//  OZBirthProfile.swift
//  stellarsdk
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import Foundation

/// The constructor every wallet the kit creates, and every wallet whose birth it verifies,
/// holds: one External signer of the configured WebAuthn verifier whose key data is a P-256
/// point followed by a credential ID, and a policy map the configuration accepts. The same
/// profile applies on every device, the creating one included.
internal enum OZBirthProfile {

    /// The passkey a wallet was created for, read from its constructor.
    struct BirthSigner: Equatable {
        /// The uncompressed P-256 public key.
        let publicKey: Data
        /// The raw WebAuthn credential ID.
        let credentialId: Data
    }

    /// Refuses `policies` that are neither `defaultPolicies` nor one of `acceptedPolicySets`,
    /// since a wallet created with them would connect on no device without an approved record.
    ///
    /// - Throws: ``SmartAccountValidationException/InvalidInput`` naming both settings.
    static func requireAcceptedPolicies(_ policies: [String: SCValXDR], config: OZSmartAccountConfig) throws {
        let encoded = OZPolicyManager.scValToXdrBytes(try OZPolicyManager.policiesToScVal(policies))
        if !config.acceptedBirthPolicyMaps.contains(encoded) {
            throw SmartAccountValidationException.invalidInput(
                field: "policies",
                reason: "The policies are neither defaultPolicies nor one of acceptedPolicySets; list them in acceptedPolicySets to create such a wallet"
            )
        }
    }

    /// Refuses signer key data above the contract's limit of
    /// ``OZConstants/maxExternalKeySize`` bytes.
    ///
    /// - Throws: ``SmartAccountValidationException/InvalidInput``.
    static func requireCreatableKeyData(_ keyData: Data) throws {
        if keyData.count > OZConstants.maxExternalKeySize {
            throw SmartAccountValidationException.invalidInput(
                field: "credentialId",
                reason: "The public key and credential ID take \(keyData.count) bytes of signer key data; the smart account accepts at most \(OZConstants.maxExternalKeySize)"
            )
        }
    }

    /// Returns the birth signer of constructor arguments that fit the profile, or `nil`.
    static func birthSigner(constructorArgs: [SCValXDR], config: OZSmartAccountConfig) -> BirthSigner? {
        guard constructorArgs.count == 2,
              case .vec(let signers?) = constructorArgs[0], signers.count == 1,
              case .vec(let signer?) = signers[0], signer.count == 3,
              case .symbol(SignerDiscriminant.external) = signer[0],
              case .address(let verifier) = signer[1],
              (try? verifier.toStrKey()) == config.webauthnVerifierAddress,
              case .bytes(let keyData) = signer[2],
              keyData.count > SmartAccountConstants.secp256r1PublicKeySize,
              constructorArgs[1].isMap,
              config.acceptedBirthPolicyMaps.contains(OZPolicyManager.scValToXdrBytes(constructorArgs[1])) else {
            return nil
        }
        let publicKey = keyData.prefix(SmartAccountConstants.secp256r1PublicKeySize)
        guard (try? SmartAccountUtils.requireValidPublicKey(Data(publicKey))) != nil else {
            return nil
        }
        return BirthSigner(
            publicKey: Data(publicKey),
            credentialId: Data(keyData.dropFirst(SmartAccountConstants.secp256r1PublicKeySize))
        )
    }
}
