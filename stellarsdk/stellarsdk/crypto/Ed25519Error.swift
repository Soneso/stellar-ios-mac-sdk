//
//  Ed25519Error.swift
//  stellarsdk
//
//  Created by Razvan Chelemen on 29/01/2018.
//  Copyright © 2018 Soneso. All rights reserved.
//

/// Errors that can occur during Ed25519 cryptographic operations.
///
/// These errors indicate issues with key material, signatures, or cryptographic operations
/// related to Ed25519 keypairs used in Stellar.
public enum Ed25519Error: Error, Sendable {

    /// Cryptographic random seed generation failed.
    ///
    /// Thrown when the system's secure random number generator fails to produce
    /// the required entropy for seed generation. This is a critical error that
    /// should be rare in normal circumstances.
    case seedGenerationFailed

    /// The provided seed string (S-address) is invalid or malformed.
    ///
    /// Thrown when a secret seed string is decoded into a seed and it is not a well formed
    /// strkey encoded ed25519 secret seed. This occurs when:
    /// - The string is not 56 characters long, the length a 32 byte seed is encoded in
    /// - The string is not canonical base32
    /// - The string carries a version byte other than the ed25519 secret seed one
    /// - The CRC-16 checksum does not match the body it covers
    case invalidSeed

    /// The seed byte array has an incorrect length.
    ///
    /// Seeds must be exactly 32 bytes. This error is thrown when attempting
    /// to create a Seed from a byte array of any other length.
    case invalidSeedLength

    /// The scalar value has an incorrect length.
    ///
    /// Ed25519 scalars must be exactly 32 bytes.
    case invalidScalarLength

    /// The provided public key string (G-address) is invalid or malformed.
    ///
    /// Thrown when an account id is decoded into a public key and it is not a well formed
    /// strkey encoded ed25519 public key. This occurs when:
    /// - The string is not 56 characters long, the length a 32 byte key is encoded in
    /// - The string is not canonical base32
    /// - The string carries a version byte other than the ed25519 public key one
    /// - The CRC-16 checksum does not match the body it covers
    case invalidPublicKey

    /// The public key byte array has an incorrect length.
    ///
    /// Public keys must be exactly 32 bytes. This error is thrown when attempting
    /// to create a PublicKey from a byte array of any other length.
    case invalidPublicKeyLength

    /// The provided private key is invalid.
    ///
    /// Thrown when attempting to create a KeyPair from a public key byte array and a private key
    /// byte array that does not belong to it.
    case invalidPrivateKey

    /// The private key byte array has an incorrect length.
    ///
    /// Private keys must be exactly 64 bytes (32 bytes secret scalar + 32 bytes prefix that the
    /// signature's nonce is derived from).
    /// This error is thrown when attempting to create a PrivateKey from a byte array
    /// of any other length.
    case invalidPrivateKeyLength

    /// The signature byte array has an incorrect length.
    ///
    /// Ed25519 signatures must be exactly 64 bytes. This error is thrown when
    /// attempting to verify a signature that doesn't match the expected length.
    case invalidSignatureLength

    /// The keypair does not contain a private key and cannot sign.
    ///
    /// Thrown when attempting to sign a message with a public-key-only keypair.
    /// Create the keypair from a secret seed or generate a new keypair to sign.
    case missingPrivateKey
}
