//
//  AccountFlagsUpdatedEffectResponse.swift
//  stellarsdk
//
//  Created by Rogobete Christian on 05.02.18.
//  Copyright © 2018 Soneso. All rights reserved.
//

import Foundation

/// Represents an account flags update effect.
/// This effect occurs when an account's authorization flags are modified through a Set Options operation.
/// Flags control asset issuer authorization requirements and account mutability.
/// See [Stellar developer docs](https://developers.stellar.org)
public class AccountFlagsUpdatedEffectResponse: EffectResponse, @unchecked Sendable {

    /// Indicates whether the account requires authorization before other accounts can hold its issued assets.
    /// Nil when the operation does not change this flag or Horizon omits it or sends null.
    public let authRequired:Bool?

    /// Indicates whether the account can revoke authorization for its issued assets held by other accounts.
    /// Nil when the operation does not change this flag or Horizon omits it or sends null.
    /// Horizon v30 does not deliver this flag because ingestion writes auth_revocable_flag while its response type reads auth_revokable_flag.
    public let authRevocable:Bool?

    /// The immutable flag from a response that supplies it. Nil when omitted or null.
    @available(*, deprecated, message: "Horizon's account flags effect response does not expose the immutable flag.")
    public var authImmutable:Bool? { immutableFlag }

    private let immutableFlag:Bool?
    
    // Properties to encode and decode
    enum CodingKeys: String, CodingKey {
        case authRequired = "auth_required_flag"
        case legacyAuthRequired = "auth_required"
        // Horizon uses auth_revokable_flag; ingestion's auth_revocable_flag spelling is not emitted.
        case authRevocable = "auth_revokable_flag"
        case legacyAuthRevocable = "auth_revocable"
        case authImmutable = "auth_immutable"
    }
    
    /**
        Initializer - creates a new instance by decoding from the given decoder.
     
        - Parameter decoder: The decoder containing the data
     */
    public required init(from decoder: Decoder) throws {

        let values = try decoder.container(keyedBy: CodingKeys.self)

        authRequired = try values.decodeIfPresent(Bool.self, forKey: values.contains(.authRequired) ? .authRequired : .legacyAuthRequired)
        authRevocable = try values.decodeIfPresent(Bool.self, forKey: values.contains(.authRevocable) ? .authRevocable : .legacyAuthRevocable)
        immutableFlag = try values.decodeIfPresent(Bool.self, forKey: .authImmutable)

        try super.init(from: decoder)
    }
}

