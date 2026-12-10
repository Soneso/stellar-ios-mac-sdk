//
//  StellarJSONValue.swift
//  stellarsdk
//
//  Copyright © 2026 Soneso. All rights reserved.
//

import Foundation

/// A JSON value preserving nested objects, arrays, scalars, and nulls in Stellar service responses.
public enum StellarJSONValue: Decodable, Equatable, Hashable, Sendable {
    /// A JSON string.
    case string(String)
    /// A JSON integer that fits in Int64.
    case integer(Int64)
    /// A JSON number represented as Double.
    case double(Double)
    /// A JSON Boolean.
    case bool(Bool)
    /// An ordered JSON array.
    case array([StellarJSONValue])
    /// A JSON object keyed by strings.
    case object([String: StellarJSONValue])
    /// The JSON null value.
    case null

    /// Decodes a JSON scalar, array, object, or null.
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
            return
        }
        if let value = try? container.decode(Bool.self) {
            self = .bool(value)
            return
        }
        if let value = try? container.decode(Int64.self) {
            self = .integer(value)
            return
        }
        if let value = try? container.decode(Double.self) {
            self = .double(value)
            return
        }
        if let value = try? container.decode(String.self) {
            self = .string(value)
            return
        }
        if let value = try? container.decode([StellarJSONValue].self) {
            self = .array(value)
            return
        }
        if let value = try? container.decode([String: StellarJSONValue].self) {
            self = .object(value)
            return
        }
        throw DecodingError.dataCorruptedError(
            in: container,
            debugDescription: "Encountered a JSON value of an unsupported type"
        )
    }

    /// Hashes the case and its payload, sorting object keys for consistent dictionary hashing.
    public func hash(into hasher: inout Hasher) {
        switch self {
        case .null:
            hasher.combine(0)
        case .bool(let value):
            hasher.combine(1)
            hasher.combine(value)
        case .integer(let value):
            hasher.combine(2)
            hasher.combine(value)
        case .double(let value):
            hasher.combine(3)
            hasher.combine(value)
        case .string(let value):
            hasher.combine(4)
            hasher.combine(value)
        case .array(let values):
            hasher.combine(5)
            for element in values {
                hasher.combine(element)
            }
        case .object(let dict):
            hasher.combine(6)
            for (key, value) in dict.sorted(by: { $0.key < $1.key }) {
                hasher.combine(key)
                hasher.combine(value)
            }
        }
    }
}

