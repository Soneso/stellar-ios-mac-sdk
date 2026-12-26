//
//  AnchorTestSupport.swift
//  stellarsdkIntegrationTests
//
//  Created by Soneso on 26.12.26.
//  Copyright © 2026 Soneso. All rights reserved.
//

import Foundation
import stellarsdk

/// The claims that an anchor writes into its token.
struct AnchorTokenClaims: Decodable {
    let iss: String
    let sub: String
    /// Seconds since 1970, as `exp`.
    let iat: Double
    let exp: Double
    let clientDomain: String?

    private enum CodingKeys: String, CodingKey {
        case iss, sub, iat, exp
        case clientDomain = "client_domain"
    }
}

/// The reason a token gives no claims, without a part of the token.
struct AnchorTokenError: Error, CustomStringConvertible {
    let description: String
}

/// Decodes the claims of a JSON Web Token without a check of its signature.
func anchorTokenClaims(_ token: String) throws -> AnchorTokenClaims {
    let parts = token.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3 else {
        throw AnchorTokenError(description: "The token has \(parts.count) parts, a JSON Web Token has 3")
    }
    // The SDK's decoding error holds the text it could not decode.
    guard let payload = try? Data(base64URLEncoded: String(parts[1])) else {
        throw AnchorTokenError(description: "The payload of the token is not Base64URL")
    }
    return try JSONDecoder().decode(AnchorTokenClaims.self, from: payload)
}
