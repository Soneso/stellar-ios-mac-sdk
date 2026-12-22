//
//  WebAuthnCborParser.swift
//  stellarsdk
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import Foundation

/// Pure-Swift CBOR parsing utilities for WebAuthn attestation and authenticator data.
///
/// Consolidates byte-level CBOR parsing logic used by the WebAuthn provider implementation.
/// Has no platform dependencies.
///
/// Every method is resilient to malformed or truncated input — methods return `nil` instead of
/// throwing when data cannot be parsed, so callers decide how a missing key is reported.
///
/// Authenticator data structure (WebAuthn specification):
/// ```
/// [0..31]      rpIdHash         (32 bytes, SHA-256 of the relying party ID)
/// [32]         flags            (1 byte, bit field)
/// [33..36]     signCount        (4 bytes, big-endian)
/// [37..52]     aaguid           (16 bytes, if AT flag set)
/// [53..54]     credentialIdLen  (2 bytes, big-endian uint16, if AT flag set)
/// [55..55+N-1] credentialId     (N bytes, if AT flag set)
/// [55+N..]     COSE public key  (variable, if AT flag set)
/// ```
///
/// Flag bits at offset 32 (relevant to this parser):
/// - Bit 6 (0x40): AT — Attested credential data included
/// - Bit 3 (0x08): BE — Backup Eligibility (multi-device credential)
/// - Bit 4 (0x10): BS — Backup State (currently backed up)
///
/// Module-internal; pubkey extraction methods are used by `SmartAccountUtils`, which owns
/// curve validation and the throw-vs-nil source-selection contract. Flag and authenticator-data
/// parsing methods are used directly by the platform WebAuthn provider.
enum WebAuthnCborParser {

    /// Minimum length of valid authenticator data (rpIdHash + flags + signCount).
    static let authDataMinLength: Int = 37

    /// Byte offset of the flags field within authenticator data.
    static let flagsOffset: Int = 32

    /// Flag bit indicating attested credential data, which holds the credential public key.
    static let flagAT: Int = 0x40

    /// Flag bit indicating Backup Eligibility (multi-device credential).
    static let flagBE: Int = 0x08

    /// Flag bit indicating Backup State (credential is currently backed up).
    static let flagBS: Int = 0x10

    /// Minimum size of the attested credential data header within authenticator data:
    /// rpIdHash (32) + flags (1) + signCount (4) + aaguid (16) + credentialIdLen (2) = 55.
    static let attestedCredDataHeaderSize: Int = 55

    /// Size in bytes of an uncompressed secp256r1 public key (`0x04` prefix + X + Y).
    static let uncompressedKeySize: Int = 65

    /// Uncompressed EC point prefix byte (SEC 1).
    static let uncompressedKeyPrefix: UInt8 = 0x04

    /// String constant for single-device credential type.
    static let deviceTypeSingle: String = "singleDevice"

    /// String constant for multi-device (cloud-synced) credential type.
    static let deviceTypeMulti: String = "multiDevice"

    /// The DER encoding of a P-256 SubjectPublicKeyInfo up to the uncompressed point
    /// (RFC 5480): SEQUENCE { SEQUENCE { id-ecPublicKey, prime256v1 }, BIT STRING }.
    private static let p256SpkiHeader = Data([
        0x30, 0x59, 0x30, 0x13,
        0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01,
        0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07,
        0x03, 0x42, 0x00
    ])

    /// COSE key labels (RFC 9053) and the values an ES256 P-256 key carries.
    private enum CoseKey {
        static let ktyLabel = 1
        static let algLabel = 3
        static let crvLabel = -1
        static let xLabel = -2
        static let yLabel = -3
        static let ktyEC2 = 2
        static let algES256 = -7
        static let crvP256 = 1
        static let coordinateSize = 32
    }

    /// Maximum nested depth that `skipCborValue` will recurse to before refusing to descend
    /// further. Prevents stack overflow on adversarially deep CBOR inputs.
    ///
    /// 64 is well above any realistic WebAuthn attestation nesting (typically 2-3 levels
    /// for `fmt`/`attStmt`/`authData` plus an inner attestation-statement map).
    private static let maxSkipDepth: Int = 64

    /// Parsed authenticator flags from WebAuthn authenticator data.
    ///
    /// `deviceType` is `singleDevice` if the credential is device-bound, `multiDevice` if it is
    /// eligible for cloud sync. Both fields are `nil` when the flags byte could not be read,
    /// indicating that device type and backup state are genuinely unknown.
    struct AuthenticatorFlags: Equatable, Sendable {

        /// `singleDevice` if BE bit clear, `multiDevice` if BE bit set, `nil` if unreadable.
        let deviceType: String?

        /// `true` if the BS bit is set (credential currently backed up to cloud), `false` if
        /// clear, `nil` if unreadable.
        let backedUp: Bool?

        /// Memberwise initializer.
        ///
        /// - Parameters:
        ///   - deviceType: `singleDevice` / `multiDevice` / `nil`.
        ///   - backedUp: backup state bit, `nil` when unreadable.
        init(deviceType: String?, backedUp: Bool?) {
            self.deviceType = deviceType
            self.backedUp = backedUp
        }
    }

    /// Extracts the raw authenticator data from a CBOR-encoded WebAuthn attestation object.
    ///
    /// A WebAuthn attestation object is a CBOR map with the following structure:
    /// ```
    /// {
    ///   "fmt":      text string (attestation format, e.g. "none", "packed")
    ///   "attStmt":  map        (attestation statement, may be empty)
    ///   "authData": bstr       (raw authenticator data bytes)
    /// }
    /// ```
    ///
    /// Iterates the CBOR map rather than pattern-matching at a fixed offset, because
    /// preceding entries (e.g., a non-empty attestation statement) may have variable
    /// length and shift the key offset.
    ///
    /// - Parameter attestationObject: Raw CBOR-encoded attestation object bytes.
    /// - Returns: Authenticator data bytes, or `nil` if the attestation object is malformed,
    ///   empty, not a CBOR map, or does not contain an `"authData"` key.
    static func extractAuthenticatorDataFromAttestation(_ attestationObject: Data) -> Data? {
        if attestationObject.isEmpty { return nil }

        var offset = 0
        let firstByte = Int(attestationObject[attestationObject.startIndex + offset])

        // Verify top-level CBOR type is a map (major type 5).
        let majorType = firstByte >> 5
        if majorType != 5 { return nil }

        let additionalInfo = firstByte & 0x1F
        let mapSize: Int

        if additionalInfo < 24 {
            mapSize = additionalInfo
            offset = 1
        } else if additionalInfo == 24 {
            if offset + 1 >= attestationObject.count { return nil }
            mapSize = Int(attestationObject[attestationObject.startIndex + offset + 1])
            offset = 2
        } else {
            // Maps with > 255 entries are not expected in attestation objects.
            return nil
        }

        // Iterate through map key-value pairs looking for "authData".
        for _ in 0..<mapSize {
            if offset >= attestationObject.count { return nil }

            guard let keyResult = readCborTextString(attestationObject, offset: offset) else {
                return nil
            }
            offset = keyResult.1

            if keyResult.0 == "authData" {
                guard let valueResult = readCborByteString(attestationObject, offset: offset) else {
                    return nil
                }
                return valueResult.0
            } else {
                guard let nextOffset = skipCborValue(attestationObject, offset: offset) else {
                    return nil
                }
                offset = nextOffset
            }
        }

        return nil
    }

    /// Extracts the uncompressed secp256r1 public key from a CBOR-encoded COSE key.
    ///
    /// The data must begin with a CBOR map that holds kty 2 (EC2), alg -7 (ES256), crv 1
    /// (P-256) and the 32-byte coordinates x (label -2) and y (label -3), each label once.
    /// Other entries are skipped; bytes after the map are ignored.
    ///
    /// - Parameter coseKeyData: Raw CBOR-encoded COSE key bytes, starting at the first byte of
    ///   the COSE map.
    /// - Returns: Uncompressed secp256r1 public key (65 bytes: `0x04 || X || Y`), or `nil`
    ///   when the map is malformed or does not describe an ES256 P-256 key.
    static func extractPublicKeyFromCoseKey(_ coseKeyData: Data) -> Data? {
        guard let first = coseKeyData.first, first >> 5 == 5,
              let (mapSize, entriesStart) = readCborLength(coseKeyData, offset: 0) else {
            return nil
        }

        var seenLabels: Set<Int> = []
        var integers: [Int: Int] = [:]
        var coordinates: [Int: Data] = [:]
        var offset = entriesStart
        for _ in 0..<mapSize {
            guard let afterKey = skipCborValue(coseKeyData, offset: offset),
                  let afterValue = skipCborValue(coseKeyData, offset: afterKey) else {
                return nil
            }
            if let label = readCborInteger(coseKeyData, offset: offset) {
                guard seenLabels.insert(label).inserted else {
                    return nil
                }
                if let value = readCborInteger(coseKeyData, offset: afterKey) {
                    integers[label] = value
                } else if let (bytes, _) = readCborByteString(coseKeyData, offset: afterKey) {
                    coordinates[label] = bytes
                }
            }
            offset = afterValue
        }

        guard integers[CoseKey.ktyLabel] == CoseKey.ktyEC2,
              integers[CoseKey.algLabel] == CoseKey.algES256,
              integers[CoseKey.crvLabel] == CoseKey.crvP256,
              let x = coordinates[CoseKey.xLabel], x.count == CoseKey.coordinateSize,
              let y = coordinates[CoseKey.yLabel], y.count == CoseKey.coordinateSize else {
            return nil
        }
        return buildUncompressedKey(x: x, y: y)
    }

    /// Reads the CBOR integer (major type 0 or 1) at `offset` with an argument of at most
    /// 32 bits; `nil` for any other item.
    private static func readCborInteger(_ data: Data, offset: Int) -> Int? {
        let majorType = Int(data[data.startIndex + offset]) >> 5
        guard majorType <= 1, let (argument, _) = readCborLength(data, offset: offset) else {
            return nil
        }
        return majorType == 0 ? argument : -1 - argument
    }

    /// Extracts the uncompressed secp256r1 public key from a P-256 SubjectPublicKeyInfo
    /// (RFC 5480):
    /// ```
    /// SEQUENCE {
    ///   SEQUENCE {
    ///     OID 1.2.840.10045.2.1   (id-ecPublicKey)
    ///     OID 1.2.840.10045.3.1.7 (secp256r1 / prime256v1)
    ///   }
    ///   BIT STRING { 0x04 || X (32 bytes) || Y (32 bytes) }
    /// }
    /// ```
    ///
    /// The input must be exactly this 91-byte DER encoding; the point is not validated here.
    ///
    /// - Parameter spkiBytes: Raw SPKI/DER-encoded public key bytes.
    /// - Returns: Uncompressed 65-byte secp256r1 public key, or `nil` for any other input, an
    ///   SPKI of another curve or algorithm included.
    static func extractPublicKeyFromSpki(_ spkiBytes: Data) -> Data? {
        let header = p256SpkiHeader
        guard spkiBytes.count == header.count + uncompressedKeySize,
              spkiBytes.prefix(header.count) == header,
              spkiBytes[spkiBytes.startIndex + header.count] == uncompressedKeyPrefix else {
            return nil
        }
        return Data(spkiBytes.suffix(uncompressedKeySize))
    }

    /// Parses the flags byte from raw authenticator data and extracts device type and backup
    /// state.
    ///
    /// The flags byte is at offset `flagsOffset` (32) within authenticator data. Two bits are
    /// relevant:
    /// - Bit 3 (`flagBE` = `0x08`): Backup Eligibility. When set, the credential is eligible
    ///   for cloud synchronisation across devices (`deviceType = deviceTypeMulti`). When
    ///   clear, the credential is bound to a single device (`deviceTypeSingle`).
    /// - Bit 4 (`flagBS` = `0x10`): Backup State. When set, the credential is currently
    ///   backed up or synced to a cloud provider.
    ///
    /// If `authenticatorData` is `nil` or shorter than `flagsOffset + 1` bytes, both
    /// `deviceType` and `backedUp` are `nil`, indicating that device type and backup state
    /// are genuinely unknown.
    ///
    /// - Parameter authenticatorData: Raw authenticator data bytes (directly from the
    ///   authenticator response, not CBOR-wrapped). May be `nil`.
    /// - Returns: Parsed `AuthenticatorFlags`. Fields are `nil` when the flags byte cannot
    ///   be read.
    static func parseAuthenticatorFlags(_ authenticatorData: Data?) -> AuthenticatorFlags {
        guard let data = authenticatorData, data.count > flagsOffset else {
            return AuthenticatorFlags(deviceType: nil, backedUp: nil)
        }

        let flags = Int(data[data.startIndex + flagsOffset])

        let deviceType = (flags & flagBE) != 0 ? deviceTypeMulti : deviceTypeSingle
        let backedUp = (flags & flagBS) != 0

        return AuthenticatorFlags(deviceType: deviceType, backedUp: backedUp)
    }

    /// Reads a CBOR byte string (major type 2) at the given offset.
    ///
    /// Supports byte strings with lengths encoded as:
    /// - 0 to 23 bytes (inline additional info)
    /// - 1-byte length prefix (additional info 24)
    /// - 2-byte big-endian length prefix (additional info 25)
    /// - 4-byte big-endian length prefix (additional info 26, with overflow guard)
    ///
    /// - Parameters:
    ///   - data: The CBOR-encoded byte array.
    ///   - offset: Byte offset of the CBOR byte string header.
    /// - Returns: A tuple `(decoded bytes, offset after the byte string)`, or `nil` if the
    ///   data is truncated, the major type is not 2, or a 4-byte length overflows
    ///   `Int.max`.
    static func readCborByteString(_ data: Data, offset: Int) -> (Data, Int)? {
        if offset >= data.count { return nil }

        let base = data.startIndex
        let firstByte = Int(data[base + offset])
        let majorType = firstByte >> 5

        if majorType != 2 { return nil }

        let additionalInfo = firstByte & 0x1F
        let length: Int
        let dataStart: Int

        if additionalInfo < 24 {
            length = additionalInfo
            dataStart = offset + 1
        } else if additionalInfo == 24 {
            if offset + 1 >= data.count { return nil }
            length = Int(data[base + offset + 1])
            dataStart = offset + 2
        } else if additionalInfo == 25 {
            if offset + 2 >= data.count { return nil }
            length = (Int(data[base + offset + 1]) << 8) | Int(data[base + offset + 2])
            dataStart = offset + 3
        } else if additionalInfo == 26 {
            if offset + 4 >= data.count { return nil }
            // Compose the 32-bit big-endian unsigned length into a UInt32 first to model
            // the on-the-wire encoding faithfully, then reject any length above Int32.max
            // so the unsigned 32-bit value cannot become a negative Int after conversion.
            let raw: UInt32 =
                (UInt32(data[base + offset + 1]) << 24) |
                (UInt32(data[base + offset + 2]) << 16) |
                (UInt32(data[base + offset + 3]) << 8) |
                UInt32(data[base + offset + 4])
            if raw > UInt32(Int32.max) { return nil }
            length = Int(raw)
            dataStart = offset + 5
        } else {
            return nil
        }

        if dataStart + length > data.count { return nil }

        let bytes = data.subdata(in: (base + dataStart)..<(base + dataStart + length))
        return (bytes, dataStart + length)
    }

    /// Reads a CBOR text string (major type 3) at the given offset.
    ///
    /// Supports text strings with lengths encoded as:
    /// - 0 to 23 bytes (inline additional info)
    /// - 1-byte length prefix (additional info 24)
    /// - 2-byte big-endian length prefix (additional info 25)
    ///
    /// Bytes are decoded as UTF-8.
    ///
    /// - Parameters:
    ///   - data: The CBOR-encoded byte array.
    ///   - offset: Byte offset of the CBOR text string header.
    /// - Returns: A tuple `(decoded string, offset after the text string)`, or `nil` if the
    ///   data is truncated or the major type is not 3.
    static func readCborTextString(_ data: Data, offset: Int) -> (String, Int)? {
        if offset >= data.count { return nil }

        let base = data.startIndex
        let firstByte = Int(data[base + offset])
        let majorType = firstByte >> 5

        if majorType != 3 { return nil }

        let additionalInfo = firstByte & 0x1F
        let length: Int
        let dataStart: Int

        if additionalInfo < 24 {
            length = additionalInfo
            dataStart = offset + 1
        } else if additionalInfo == 24 {
            if offset + 1 >= data.count { return nil }
            length = Int(data[base + offset + 1])
            dataStart = offset + 2
        } else if additionalInfo == 25 {
            if offset + 2 >= data.count { return nil }
            length = (Int(data[base + offset + 1]) << 8) | Int(data[base + offset + 2])
            dataStart = offset + 3
        } else {
            return nil
        }

        if dataStart + length > data.count { return nil }

        let textBytes = data.subdata(in: (base + dataStart)..<(base + dataStart + length))
        guard let text = String(data: textBytes, encoding: .utf8) else { return nil }
        return (text, dataStart + length)
    }

    /// Reads the length value from a CBOR item head (applicable to major types 2, 3, 4, 5).
    ///
    /// Does not read the actual content — only the length field and the header bytes.
    ///
    /// Supports lengths encoded as:
    /// - Inline (0..23)
    /// - 1-byte (additional info 24)
    /// - 2-byte big-endian (additional info 25)
    /// - 4-byte big-endian (additional info 26, with overflow guard)
    ///
    /// - Parameters:
    ///   - data: The CBOR-encoded byte array.
    ///   - offset: Byte offset of the CBOR item head.
    /// - Returns: A tuple `(length value, offset after the head bytes)`, or `nil` if the data
    ///   is truncated or the additional info encodes an unsupported or overflowing length.
    static func readCborLength(_ data: Data, offset: Int) -> (Int, Int)? {
        if offset >= data.count { return nil }

        let base = data.startIndex
        let firstByte = Int(data[base + offset])
        let additionalInfo = firstByte & 0x1F

        if additionalInfo < 24 {
            return (additionalInfo, offset + 1)
        } else if additionalInfo == 24 {
            if offset + 1 >= data.count { return nil }
            return (Int(data[base + offset + 1]), offset + 2)
        } else if additionalInfo == 25 {
            if offset + 2 >= data.count { return nil }
            let length = (Int(data[base + offset + 1]) << 8) | Int(data[base + offset + 2])
            return (length, offset + 3)
        } else if additionalInfo == 26 {
            if offset + 4 >= data.count { return nil }
            let raw: UInt32 =
                (UInt32(data[base + offset + 1]) << 24) |
                (UInt32(data[base + offset + 2]) << 16) |
                (UInt32(data[base + offset + 3]) << 8) |
                UInt32(data[base + offset + 4])
            if raw > UInt32(Int32.max) { return nil }
            return (Int(raw), offset + 5)
        } else {
            return nil
        }
    }

    /// Skips a single CBOR value at the given offset and returns the offset of the next value.
    ///
    /// Handles all standard CBOR major types:
    /// - 0 (unsigned int): skip head only
    /// - 1 (negative int): skip head only
    /// - 2 (byte string): skip head + content
    /// - 3 (text string): skip head + content
    /// - 4 (array): skip head + N recursively skipped items
    /// - 5 (map): skip head + N recursively skipped key-value pairs
    /// - 6 (tag): skip tag head + 1 recursively skipped tagged value
    /// - 7 (float/simple): skip head only (1, 2, 3, 5, or 9 bytes depending on additional info)
    ///
    /// Bounded by an internal max-depth guard (`maxSkipDepth = 64`) to prevent stack overflow
    /// on adversarially nested inputs; depth exhaustion returns `nil` rather than crashing.
    ///
    /// - Parameters:
    ///   - data: The CBOR-encoded byte array.
    ///   - offset: Byte offset of the CBOR value to skip.
    /// - Returns: The byte offset immediately after the skipped value, or `nil` if the data is
    ///   truncated, an unsupported encoding is encountered, or the depth cap is hit.
    static func skipCborValue(_ data: Data, offset: Int) -> Int? {
        return skipCborValue(data, offset: offset, depth: 0)
    }

    /// Internal recursion-bounded implementation of `skipCborValue`.
    private static func skipCborValue(_ data: Data, offset: Int, depth: Int) -> Int? {
        if depth >= maxSkipDepth { return nil }
        if offset >= data.count { return nil }

        let base = data.startIndex
        let firstByte = Int(data[base + offset])
        let majorType = firstByte >> 5
        let additionalInfo = firstByte & 0x1F

        switch majorType {
        case 0, 1:
            return skipCborHead(data, offset: offset)
        case 2, 3:
            guard let lengthResult = readCborLength(data, offset: offset) else { return nil }
            let length = lengthResult.0
            let contentStart = lengthResult.1
            if contentStart + length > data.count { return nil }
            return contentStart + length
        case 4:
            guard let lengthResult = readCborLength(data, offset: offset) else { return nil }
            let count = lengthResult.0
            var pos = lengthResult.1
            for _ in 0..<count {
                guard let next = skipCborValue(data, offset: pos, depth: depth + 1) else { return nil }
                pos = next
            }
            return pos
        case 5:
            guard let lengthResult = readCborLength(data, offset: offset) else { return nil }
            let count = lengthResult.0
            var pos = lengthResult.1
            for _ in 0..<count {
                guard let afterKey = skipCborValue(data, offset: pos, depth: depth + 1) else { return nil }
                guard let afterValue = skipCborValue(data, offset: afterKey, depth: depth + 1) else { return nil }
                pos = afterValue
            }
            return pos
        case 6:
            guard let headEnd = skipCborHead(data, offset: offset) else { return nil }
            return skipCborValue(data, offset: headEnd, depth: depth + 1)
        case 7:
            switch additionalInfo {
            case 0...23: return offset + 1
            case 24: return offset + 1 < data.count ? offset + 2 : nil
            case 25: return offset + 2 < data.count ? offset + 3 : nil
            case 26: return offset + 4 < data.count ? offset + 5 : nil
            case 27: return offset + 8 < data.count ? offset + 9 : nil
            default: return nil
            }
        default:
            return nil
        }
    }

    /// Skips the initial byte (and any additional info bytes) of a CBOR item head.
    ///
    /// Advances past the type/length header without reading or skipping the content. Used for
    /// integer types (major types 0 and 1) where there is no subsequent content, and
    /// internally within `skipCborValue` for tags.
    ///
    /// - Parameters:
    ///   - data: The CBOR-encoded byte array.
    ///   - offset: Byte offset of the CBOR item head.
    /// - Returns: The byte offset immediately after the head, or `nil` if the data is
    ///   truncated.
    static func skipCborHead(_ data: Data, offset: Int) -> Int? {
        if offset >= data.count { return nil }

        let base = data.startIndex
        let firstByte = Int(data[base + offset])
        let additionalInfo = firstByte & 0x1F

        if additionalInfo < 24 { return offset + 1 }
        if additionalInfo == 24 { return offset + 1 < data.count ? offset + 2 : nil }
        if additionalInfo == 25 { return offset + 2 < data.count ? offset + 3 : nil }
        if additionalInfo == 26 { return offset + 4 < data.count ? offset + 5 : nil }
        if additionalInfo == 27 { return offset + 8 < data.count ? offset + 9 : nil }
        return nil
    }

    /// Constructs an uncompressed secp256r1 public key byte array from X and Y coordinates.
    ///
    /// - Parameters:
    ///   - x: 32-byte X coordinate.
    ///   - y: 32-byte Y coordinate.
    /// - Returns: 65-byte array `uncompressedKeyPrefix || x || y`.
    private static func buildUncompressedKey(x: Data, y: Data) -> Data {
        var publicKey = Data(count: uncompressedKeySize)
        publicKey[0] = uncompressedKeyPrefix
        publicKey.replaceSubrange(1..<33, with: x)
        publicKey.replaceSubrange(33..<65, with: y)
        return publicKey
    }
}
