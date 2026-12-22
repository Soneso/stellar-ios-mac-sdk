//
//  SmartAccountUtils.swift
//  stellarsdk
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import Foundation
import CommonCrypto

/// Cryptographic helpers for smart-account operations.
///
/// Provides utilities for WebAuthn signature processing, public-key extraction, and
/// contract-address derivation. All members operate on raw byte material and do not
/// depend on any platform-specific WebAuthn API.
public enum SmartAccountUtils {

    /// Parses a strictly DER-encoded secp256r1 signature and returns its `(r, s)` components
    /// as unsigned big-endian byte arrays without the DER sign byte (each at most 32 bytes,
    /// in `[1, n-1]`).
    ///
    /// The SEQUENCE uses the short length form and spans the buffer; each INTEGER is
    /// positive and minimally encoded: no leading `0x00` unless the next byte has its high
    /// bit set.
    ///
    /// - Parameter derSignature: DER-encoded signature bytes.
    /// - Returns: `(r, s)` pair.
    /// - Throws: `SmartAccountValidationException.InvalidInput` when the DER structure is malformed
    ///           or `r`/`s` violate secp256r1 constraints.
    internal static func parseDerSignature(_ derSignature: Data) throws -> (r: Data, s: Data) {
        let bytes = [UInt8](derSignature)
        if bytes.count < 8 || bytes[0] != derSequenceTag {
            throw malformedDer("Invalid DER signature format")
        }
        // A short-form length (below 0x80) is the only form a P-256 signature needs.
        if bytes[1] >= 0x80 || Int(bytes[1]) + 2 != bytes.count {
            throw malformedDer("Invalid DER signature format: declared length does not match actual size")
        }
        let (r, sOffset) = try parseDerInteger(bytes, at: 2, name: "r")
        let (s, end) = try parseDerInteger(bytes, at: sOffset, name: "s")
        if end != bytes.count {
            throw malformedDer("Invalid DER signature format: trailing bytes after s component")
        }
        return (r, s)
    }

    /// Parses the DER INTEGER at `offset` as a secp256r1 signature component in `[1, n-1]`.
    ///
    /// - Returns: The value without its sign byte and the offset after the INTEGER.
    private static func parseDerInteger(_ bytes: [UInt8], at offset: Int, name: String) throws -> (Data, Int) {
        if offset + 1 >= bytes.count || bytes[offset] != derIntegerTag {
            throw malformedDer("Invalid DER signature format: missing \(name) component marker")
        }
        let length = Int(bytes[offset + 1])
        let start = offset + 2
        if length == 0 || start + length > bytes.count {
            throw malformedDer("Invalid DER signature format: truncated \(name) component")
        }
        if bytes[start] & 0x80 != 0 {
            throw malformedDer("Invalid DER signature: \(name) component is negative")
        }
        if length > 1 && bytes[start] == 0x00 && bytes[start + 1] & 0x80 == 0 {
            throw malformedDer("Invalid DER signature: \(name) component has a superfluous leading zero")
        }
        // A leading zero byte only marks a value with its high bit set as positive.
        let valueStart = bytes[start] == 0x00 && length > 1 ? start + 1 : start
        let value = Data(bytes[valueStart..<(start + length)])
        if value.count == 1 && value[value.startIndex] == 0x00 {
            throw malformedDer("Invalid DER signature: \(name) component is zero (invalid ECDSA value)")
        }
        if compareUnsignedBigEndian(value, curveOrderBytes) >= 0 {
            throw malformedDer("Invalid DER signature: \(name) component exceeds curve order")
        }
        return (value, start + length)
    }

    /// DER tags of the SEQUENCE that holds a signature and of its INTEGER components.
    private static let derSequenceTag: UInt8 = 0x30
    private static let derIntegerTag: UInt8 = 0x02

    private static func malformedDer(_ reason: String) -> SmartAccountValidationException.InvalidInput {
        return SmartAccountValidationException.invalidInput(field: "derSignature", reason: reason)
    }

    /// Normalises a DER-encoded secp256r1 signature to compact format with low-S
    /// normalisation.
    ///
    /// Steps:
    /// 1. Parse the DER format via `parseDerSignature`.
    /// 2. Normalise `s` to its low-S form (`s = n - s`) when `s > n/2`.
    /// 3. Pad both `r` and `s` to exactly 32 bytes.
    /// 4. Return concatenated `r || s` (64 bytes total).
    ///
    /// Low-S normalisation ensures that signatures with `s` values greater than half the
    /// curve order are converted to their complement, which the Stellar/Soroban verifier
    /// requires.
    ///
    /// - Parameter derSignature: DER-encoded signature bytes.
    /// - Returns: 64-byte compact signature `r || s`.
    /// - Throws: `SmartAccountValidationException.InvalidInput` when the DER format is invalid.
    public static func normalizeSignature(_ derSignature: Data) throws -> Data {
        let parsed = try parseDerSignature(derSignature)
        let r = parsed.r
        var s = parsed.s

        // If `s > halfOrder`, normalise: `s = n - s`.
        if compareUnsignedBigEndian(s, halfCurveOrderBytes) > 0 {
            s = subtractUnsignedBigEndian(curveOrderBytes, s)
        }

        let rPadded = leftPadUnsignedBigEndian(r, length: 32)
        let sPadded = leftPadUnsignedBigEndian(s, length: 32)

        var result = Data(capacity: 64)
        result.append(rPadded)
        result.append(sPadded)
        return result
    }

    /// Extracts the secp256r1 public key from a WebAuthn registration response.
    ///
    /// A non-empty `publicKey` decides: it must be a raw uncompressed point (65 bytes,
    /// `0x04` prefix) or a P-256 SubjectPublicKeyInfo. Without one, the COSE key of the
    /// attested credential data in `authenticatorData`, then in the `authData` of
    /// `attestationObject`, is parsed. The returned point is validated on the curve.
    ///
    /// - Parameters:
    ///   - publicKey: Optional public key from the registration: a raw uncompressed point or
    ///                a P-256 SubjectPublicKeyInfo.
    ///   - authenticatorData: Optional raw authenticator data from registration.
    ///   - attestationObject: Optional raw attestation object from registration.
    /// - Returns: 65-byte uncompressed public key (`0x04` prefix + `X` + `Y`).
    /// - Throws: `SmartAccountValidationException.InvalidInput` when the source that decides is
    ///           malformed, when the point is not on the curve, or when no source holds a key.
    public static func extractPublicKeyFromRegistration(
        publicKey: Data? = nil,
        authenticatorData: Data? = nil,
        attestationObject: Data? = nil
    ) throws -> Data {
        if let publicKey = publicKey, !publicKey.isEmpty {
            if publicKey.count == SmartAccountConstants.secp256r1PublicKeySize {
                try requireValidPublicKey(publicKey)
                return publicKey
            }
            guard let point = WebAuthnCborParser.extractPublicKeyFromSpki(publicKey) else {
                throw SmartAccountValidationException.invalidInput(
                    field: "publicKey",
                    reason: "Expected a 65-byte uncompressed secp256r1 point or a P-256 SubjectPublicKeyInfo, got \(publicKey.count) bytes"
                )
            }
            try requireValidPublicKey(point)
            return point
        }

        if let authenticatorData = authenticatorData,
           let extracted = try extractPublicKeyFromAuthenticatorData(authenticatorData) {
            return extracted
        }

        if let attestationObject = attestationObject {
            return try extractPublicKeyFromAttestationObject(attestationObject)
        }

        throw SmartAccountValidationException.invalidInput(
            field: "registration",
            reason: "Could not extract public key from attestation response: no valid publicKey, authenticatorData, or attestationObject provided"
        )
    }

    /// Extracts the secp256r1 public key from the result of a WebAuthn registration.
    ///
    /// A non-empty `publicKey` of the result decides: it must be a raw uncompressed point
    /// (65 bytes, `0x04` prefix) or a P-256 SubjectPublicKeyInfo. Without one, the COSE key in
    /// the `authData` of its `attestationObject` is parsed. The returned point is validated on
    /// the curve.
    ///
    /// - Parameter registration: The result a ``WebAuthnProvider`` returned for the registration.
    /// - Returns: 65-byte uncompressed public key (`0x04` prefix + `X` + `Y`).
    /// - Throws: `SmartAccountValidationException.InvalidInput` when the source that decides is
    ///           malformed, when the point is not on the curve, or when no source holds a key.
    public static func extractPublicKeyFromRegistration(_ registration: WebAuthnRegistrationResult) throws -> Data {
        return try extractPublicKeyFromRegistration(
            publicKey: registration.publicKey,
            attestationObject: registration.attestationObject
        )
    }

    /// Validates a raw secp256r1 public key: 65 bytes, the uncompressed-point prefix `0x04`,
    /// and a point on the curve.
    ///
    /// - Throws: `SmartAccountValidationException.InvalidInput` naming the failed check.
    internal static func requireValidPublicKey(_ publicKey: Data) throws {
        if publicKey.count != SmartAccountConstants.secp256r1PublicKeySize {
            throw SmartAccountValidationException.invalidInput(
                field: "publicKey",
                reason: "Expected \(SmartAccountConstants.secp256r1PublicKeySize) bytes, got \(publicKey.count)"
            )
        }
        let prefix = publicKey[publicKey.startIndex]
        if prefix != SmartAccountConstants.uncompressedPubkeyPrefix {
            throw SmartAccountValidationException.invalidInput(
                field: "publicKey",
                reason: "Expected an uncompressed secp256r1 point (prefix 0x04), got prefix 0x\(String(format: "%02x", prefix))"
            )
        }
        let start = publicKey.startIndex
        try validatePointOnCurve(
            x: publicKey.subdata(in: (start + 1)..<(start + 33)),
            y: publicKey.subdata(in: (start + 33)..<(start + 65))
        )
    }

    /// Extracts the secp256r1 public key from the attested credential data of WebAuthn
    /// authenticator data.
    ///
    /// Authenticator data layout:
    /// ```
    /// [0..31]   rpIdHash          (32 bytes)
    /// [32]      flags             (1 byte)
    /// [33..36]  signCount         (4 bytes, big-endian)
    /// [37..52]  aaguid            (16 bytes) -- if AT flag set
    /// [53..54]  credentialIdLen   (2 bytes, big-endian) -- if AT flag set
    /// [55..55+N-1] credentialId   (N bytes) -- if AT flag set
    /// [55+N..]  COSE public key   (variable) -- if AT flag set
    /// ```
    ///
    /// - Returns: The validated 65-byte key, or `nil` when the data has no flags byte or the
    ///   AT flag is clear, so it holds no credential public key.
    /// - Throws: `SmartAccountValidationException.InvalidInput` when the attested credential
    ///   data or its COSE key is malformed, or the point is not on the secp256r1 curve.
    internal static func extractPublicKeyFromAuthenticatorData(
        _ authenticatorData: Data
    ) throws -> Data? {
        let bytes = [UInt8](authenticatorData)
        if bytes.count <= WebAuthnCborParser.flagsOffset
            || Int(bytes[WebAuthnCborParser.flagsOffset]) & WebAuthnCborParser.flagAT == 0 {
            return nil
        }
        let malformed = SmartAccountValidationException.invalidInput(
            field: "authenticatorData",
            reason: "COSE key structure is invalid: could not extract secp256r1 coordinates from authenticator data"
        )
        let headerSize = WebAuthnCborParser.attestedCredDataHeaderSize
        if bytes.count <= headerSize {
            throw malformed
        }
        // The two bytes before the credential ID hold its big-endian length.
        let coseKeyStart = headerSize + (Int(bytes[headerSize - 2]) << 8 | Int(bytes[headerSize - 1]))
        guard coseKeyStart < bytes.count,
              let key = WebAuthnCborParser.extractPublicKeyFromCoseKey(Data(bytes[coseKeyStart...])) else {
            throw malformed
        }
        try requireValidPublicKey(key)
        return key
    }

    /// Extracts the secp256r1 public key from the `authData` of a CBOR attestation object.
    ///
    /// - Parameter attestationObject: Raw attestation object bytes.
    /// - Returns: 65-byte uncompressed public key.
    /// - Throws: `SmartAccountValidationException.InvalidInput` when the attestation object has
    ///           no `authData` with attested credential data, its COSE key is malformed, or the
    ///           point is not on the secp256r1 curve.
    internal static func extractPublicKeyFromAttestationObject(
        _ attestationObject: Data
    ) throws -> Data {
        guard let authData = WebAuthnCborParser.extractAuthenticatorDataFromAttestation(attestationObject),
              let key = try extractPublicKeyFromAuthenticatorData(authData) else {
            throw SmartAccountValidationException.invalidInput(
                field: "attestationObject",
                reason: "Attestation object holds no authenticator data with a credential public key"
            )
        }
        return key
    }

    /// Computes the contract salt from a WebAuthn credential ID.
    ///
    /// The salt is used during contract-address derivation so each credential ID maps to a
    /// unique smart-account contract address. The salt is the SHA-256 hash of the
    /// credential ID.
    ///
    /// - Parameter credentialId: WebAuthn credential ID.
    /// - Returns: 32-byte SHA-256 digest of the credential ID.
    public static func getContractSalt(credentialId: Data) -> Data {
        return credentialId.sha256Hash
    }

    /// Derives the smart-account contract address from a credential ID and deployer.
    ///
    /// Computes the deterministic contract address that will be created when deploying a
    /// smart-account contract with the given credential ID from the specified deployer
    /// account on the specified network. The salt is `SHA-256(credentialId)` (see
    /// ``getContractSalt(credentialId:)``) and the derivation is
    /// ``ContractIdUtils/deriveContractId(deployer:salt:network:)`` with the deployer
    /// account address and the network built from the passphrase:
    /// ```
    /// salt = SHA-256(credentialId)
    /// deployerAddress = SCAddress::Account(deployerPublicKey)
    /// networkId = SHA-256(networkPassphrase as UTF-8)
    /// preimage = HashIDPreimage::ContractID {
    ///   networkId,
    ///   contractIDPreimage: ContractIDPreimage::FromAddress {
    ///     address: deployerAddress, salt: Uint256(salt)
    ///   }
    /// }
    /// contractIdBytes = SHA-256(XDR_encode(preimage))
    /// contractId = StrKey.encodeContractId(contractIdBytes)
    /// ```
    ///
    /// - Parameters:
    ///   - credentialId: WebAuthn credential ID used to generate the salt.
    ///   - deployerPublicKey: Stellar account ID (`G…` strkey) of the deployer.
    ///   - networkPassphrase: Network passphrase.
    /// - Returns: Contract address as a `C…` strkey.
    /// - Throws: `SmartAccountValidationException.InvalidAddress` when the deployer key is invalid,
    ///           or `SmartAccountValidationException.InvalidInput` when the contract ID derivation
    ///           fails.
    public static func deriveContractAddress(
        credentialId: Data,
        deployerPublicKey: String,
        networkPassphrase: String
    ) throws -> String {
        let deployerAddress: SCAddressXDR
        do {
            deployerAddress = try SCAddressXDR(accountId: deployerPublicKey)
        } catch {
            throw SmartAccountValidationException.invalidAddress(
                address: SecretSeedRedaction.keyPositionText(deployerPublicKey),
                cause: error
            )
        }

        do {
            return try ContractIdUtils.deriveContractId(
                deployer: deployerAddress,
                salt: getContractSalt(credentialId: credentialId),
                network: .custom(passphrase: networkPassphrase)
            )
        } catch {
            throw SmartAccountValidationException.invalidInput(
                field: "contractId",
                reason: "Failed to derive contract ID: \(error.localizedDescription)",
                cause: error
            )
        }
    }

    /// secp256r1 curve order `n` as a 32-byte unsigned big-endian integer.
    /// Hex: ffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551.
    fileprivate static let curveOrderBytes = Data([
        0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x00,
        0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
        0xBC, 0xE6, 0xFA, 0xAD, 0xA7, 0x17, 0x9E, 0x84,
        0xF3, 0xB9, 0xCA, 0xC2, 0xFC, 0x63, 0x25, 0x51
    ])

    /// Half of the secp256r1 curve order, used for low-S normalisation.
    /// Hex: 7fffffff800000007fffffffffffffffde737d56d38bcf4279dce5617e3192a8.
    fileprivate static let halfCurveOrderBytes = Data([
        0x7F, 0xFF, 0xFF, 0xFF, 0x80, 0x00, 0x00, 0x00,
        0x7F, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
        0xDE, 0x73, 0x7D, 0x56, 0xD3, 0x8B, 0xCF, 0x42,
        0x79, 0xDC, 0xE5, 0x61, 0x7E, 0x31, 0x92, 0xA8
    ])

    /// secp256r1 field prime `p` (FIPS 186-4 / SEC 2).
    /// Hex: ffffffff00000001000000000000000000000000ffffffffffffffffffffffff.
    fileprivate static let curvePBytes = Data([
        0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x01,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0xFF,
        0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF
    ])

    /// secp256r1 curve coefficient `a = p - 3`.
    /// Hex: ffffffff00000001000000000000000000000000fffffffffffffffffffffffc.
    fileprivate static let curveABytes = Data([
        0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x01,
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0xFF,
        0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFC
    ])

    /// secp256r1 curve coefficient `b`.
    /// Hex: 5ac635d8aa3a93e7b3ebbd55769886bc651d06b0cc53b0f63bce3c3e27d2604b.
    fileprivate static let curveBBytes = Data([
        0x5A, 0xC6, 0x35, 0xD8, 0xAA, 0x3A, 0x93, 0xE7,
        0xB3, 0xEB, 0xBD, 0x55, 0x76, 0x98, 0x86, 0xBC,
        0x65, 0x1D, 0x06, 0xB0, 0xCC, 0x53, 0xB0, 0xF6,
        0x3B, 0xCE, 0x3C, 0x3E, 0x27, 0xD2, 0x60, 0x4B
    ])

    /// Validates that the point `(x, y)` lies on the secp256r1 curve.
    ///
    /// Verifies the short Weierstrass equation `y^2 ≡ x^3 + a·x + b (mod p)` and rejects
    /// coordinates with a zero component or coordinates outside the field prime.
    private static func validatePointOnCurve(x: Data, y: Data) throws {
        // Reject the point at infinity and trivially invalid coordinates.
        if isAllZero(x) || isAllZero(y) {
            throw SmartAccountValidationException.invalidInput(
                field: "publicKey",
                reason: "Extracted secp256r1 coordinates contain a zero component; the point is not a valid curve point"
            )
        }

        // Coordinates must be strictly less than the field prime. Values >= p are not valid
        // field elements; accepting them would silently reduce them mod p and could admit
        // multiple encodings of the same logical point.
        if compareUnsignedBigEndian(x, curvePBytes) >= 0
            || compareUnsignedBigEndian(y, curvePBytes) >= 0
        {
            throw SmartAccountValidationException.invalidInput(
                field: "publicKey",
                reason: "Extracted secp256r1 coordinates exceed the field prime"
            )
        }

        let p = curvePBytes
        let lhs = mulMod(y, y, p)
        let xSquared = mulMod(x, x, p)
        let xCubed = mulMod(xSquared, x, p)
        let ax = mulMod(curveABytes, x, p)
        let sum1 = addMod(xCubed, ax, p)
        let rhs = addMod(sum1, curveBBytes, p)

        if compareUnsignedBigEndian(lhs, rhs) != 0 {
            throw SmartAccountValidationException.invalidInput(
                field: "publicKey",
                reason: "Extracted secp256r1 public key coordinates are not on the P-256 curve; the attestation data may be malformed or corrupted"
            )
        }
    }

    /// Returns `true` when every byte in `bytes` is zero.
    private static func isAllZero(_ bytes: Data) -> Bool {
        for byte in bytes where byte != 0 {
            return false
        }
        return true
    }

    /// Compares two unsigned big-endian byte sequences as integers. Returns a negative
    /// value when `a < b`, zero when `a == b`, and a positive value when `a > b`.
    private static func compareUnsignedBigEndian(_ a: Data, _ b: Data) -> Int {
        // Strip leading zeros from both sides so length comparisons reflect magnitude.
        let aStripped = stripLeadingZeros(a)
        let bStripped = stripLeadingZeros(b)
        if aStripped.count != bStripped.count {
            return aStripped.count - bStripped.count
        }
        for i in 0..<aStripped.count {
            let av = Int(aStripped[aStripped.startIndex + i])
            let bv = Int(bStripped[bStripped.startIndex + i])
            if av != bv {
                return av - bv
            }
        }
        return 0
    }

    /// Returns `bytes` with any leading zero bytes removed.
    private static func stripLeadingZeros(_ bytes: Data) -> Data {
        var index = bytes.startIndex
        while index < bytes.endIndex - 1 && bytes[index] == 0 {
            index = bytes.index(after: index)
        }
        if index == bytes.startIndex {
            return bytes
        }
        return bytes.subdata(in: index..<bytes.endIndex)
    }

    /// Left-pads an unsigned big-endian byte sequence to exactly `length` bytes.
    fileprivate static func leftPadUnsignedBigEndian(_ bytes: Data, length: Int) -> Data {
        precondition(length >= 0, "Length must be non-negative")
        if bytes.count == length {
            return Data(bytes)
        }
        if bytes.count < length {
            var result = Data(count: length)
            let offset = length - bytes.count
            result.replaceSubrange(offset..<length, with: bytes)
            return result
        }
        // Strip leading zeros if exactly equal length is achievable; otherwise truncating
        // would lose information. The callers in this file only invoke us after enforcing
        // bounds (R/S strictly less than the curve order, both at most 32 bytes after
        // stripping), so this path indicates a programming error.
        let stripped = stripLeadingZeros(bytes)
        precondition(
            stripped.count <= length,
            "Value requires \(stripped.count) bytes, exceeds target size of \(length)"
        )
        return leftPadUnsignedBigEndian(stripped, length: length)
    }

    /// Subtracts `b` from `a` as unsigned big-endian integers; precondition `a >= b`.
    fileprivate static func subtractUnsignedBigEndian(_ a: Data, _ b: Data) -> Data {
        precondition(compareUnsignedBigEndian(a, b) >= 0, "subtract requires a >= b")
        let length = a.count
        let bPadded = leftPadUnsignedBigEndian(b, length: length)
        var result = Data(count: length)
        var borrow: Int = 0
        for i in stride(from: length - 1, through: 0, by: -1) {
            let av = Int(a[a.startIndex + i])
            let bv = Int(bPadded[bPadded.startIndex + i])
            var diff = av - bv - borrow
            if diff < 0 {
                diff += 256
                borrow = 1
            } else {
                borrow = 0
            }
            result[i] = UInt8(diff)
        }
        return stripLeadingZeros(result)
    }

    /// Adds two unsigned big-endian byte sequences modulo `m`.
    private static func addMod(_ a: Data, _ b: Data, _ m: Data) -> Data {
        let sum = addUnsignedBigEndian(a, b)
        return modUnsignedBigEndian(sum, m)
    }

    /// Multiplies two unsigned big-endian byte sequences modulo `m` using O(n^2)
    /// schoolbook multiplication; the input sizes are bounded by 32 bytes so the constant
    /// factor is small and the operation runs in well under a millisecond.
    private static func mulMod(_ a: Data, _ b: Data, _ m: Data) -> Data {
        let aReduced = modUnsignedBigEndian(a, m)
        let bReduced = modUnsignedBigEndian(b, m)
        let product = mulUnsignedBigEndian(aReduced, bReduced)
        return modUnsignedBigEndian(product, m)
    }

    /// Adds two unsigned big-endian byte sequences. The result is at most one byte longer
    /// than the longer input.
    private static func addUnsignedBigEndian(_ a: Data, _ b: Data) -> Data {
        let length = max(a.count, b.count) + 1
        let aPadded = leftPadUnsignedBigEndian(a, length: length)
        let bPadded = leftPadUnsignedBigEndian(b, length: length)
        var result = Data(count: length)
        var carry: Int = 0
        for i in stride(from: length - 1, through: 0, by: -1) {
            let sum = Int(aPadded[aPadded.startIndex + i])
                + Int(bPadded[bPadded.startIndex + i])
                + carry
            result[i] = UInt8(sum & 0xFF)
            carry = sum >> 8
        }
        return stripLeadingZeros(result)
    }

    /// Multiplies two unsigned big-endian byte sequences using schoolbook multiplication.
    private static func mulUnsignedBigEndian(_ a: Data, _ b: Data) -> Data {
        let aBytes = stripLeadingZeros(a)
        let bBytes = stripLeadingZeros(b)
        if aBytes.count == 1 && aBytes[aBytes.startIndex] == 0 { return Data([0]) }
        if bBytes.count == 1 && bBytes[bBytes.startIndex] == 0 { return Data([0]) }
        let resultLength = aBytes.count + bBytes.count
        var result = Array(repeating: 0, count: resultLength)
        for i in stride(from: aBytes.count - 1, through: 0, by: -1) {
            let av = Int(aBytes[aBytes.startIndex + i])
            if av == 0 { continue }
            var carry = 0
            for j in stride(from: bBytes.count - 1, through: 0, by: -1) {
                let bv = Int(bBytes[bBytes.startIndex + j])
                let position = i + j + 1
                let sum = result[position] + av * bv + carry
                result[position] = sum & 0xFF
                carry = sum >> 8
            }
            result[i] = result[i] + carry
        }
        return stripLeadingZeros(Data(result.map { UInt8($0 & 0xFF) }))
    }

    /// Reduces an unsigned big-endian byte sequence modulo `m` using restoring division.
    private static func modUnsignedBigEndian(_ a: Data, _ m: Data) -> Data {
        let modulus = stripLeadingZeros(m)
        if modulus.count == 1 && modulus[modulus.startIndex] == 0 {
            // Division by zero is undefined; the algorithms in this file never call us
            // with a zero modulus, so this path indicates a programming error.
            preconditionFailure("Modulus must be non-zero")
        }
        var remainder = Data([0])
        for byte in a {
            remainder = shiftLeft8(remainder)
            remainder = addByte(remainder, byte)
            // Reduce until remainder < modulus. At most 256 reductions per byte are
            // required; in practice the loop runs at most twice because remainder fits in
            // (modulus.count + 1) bytes after the shift.
            while compareUnsignedBigEndian(remainder, modulus) >= 0 {
                remainder = subtractUnsignedBigEndian(remainder, modulus)
            }
        }
        return stripLeadingZeros(remainder)
    }

    /// Shifts an unsigned big-endian byte sequence left by 8 bits (appends a zero byte).
    private static func shiftLeft8(_ value: Data) -> Data {
        if value.count == 1 && value[value.startIndex] == 0 {
            return value
        }
        var result = Data(value)
        result.append(0)
        return result
    }

    /// Adds a single byte to an unsigned big-endian byte sequence.
    private static func addByte(_ value: Data, _ byte: UInt8) -> Data {
        var result = Data(value)
        var carry = Int(byte)
        for i in stride(from: result.count - 1, through: 0, by: -1) {
            let sum = Int(result[i]) + carry
            result[i] = UInt8(sum & 0xFF)
            carry = sum >> 8
            if carry == 0 { break }
        }
        if carry > 0 {
            var prefix = Data([UInt8(carry & 0xFF)])
            prefix.append(result)
            return prefix
        }
        return result
    }
}
