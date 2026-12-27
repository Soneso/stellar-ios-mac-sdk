//
//  AnchorTestSupport.swift
//  stellarsdkIntegrationTests
//
//  Created by Soneso on 26.12.26.
//  Copyright © 2026 Soneso. All rights reserved.
//

import Foundation
import stellarsdk

/// The domain of the test anchor of the SDF, as SEP-1, SEP-10 and SEP-45 take it.
let anchorDomain = "testanchor.stellar.org"

/// The address of the test anchor, as the services of SEP-6, SEP-12 and SEP-24 take it.
let anchorUrl = "https://" + anchorDomain

/// The reason an anchor did not give what a test asked for. A test that lets it propagate fails
/// with `description`.
///
/// The description never holds a text or a URL of the server, a request or a claim, because an
/// anchor puts tokens into its URLs and the errors of the SDK can hold a whole answer.
struct AnchorTestError: LocalizedError, CustomStringConvertible {
    let description: String

    var errorDescription: String? {
        return description
    }
}

private extension AnchorTestError {

    /// Names the place of the call and the case of the error, and the case of an error inside it.
    init(_ error: any Error, file: StaticString, line: UInt) {
        var reason = caseName(of: error)
        switch error {
        case InteractiveServiceError.horizonError(let requestError),
             TransferServerError.horizonError(let requestError),
             KycServiceError.horizonError(let requestError),
             QuoteServiceError.horizonError(let requestError),
             GetJWTTokenError.requestError(let requestError):
            reason += ", " + caseName(of: requestError)
        case GetContractJWTTokenError.requestError(let requestError):
            reason += ", " + caseName(of: requestError)
        case GetJWTTokenError.validationErrorError(let validationError):
            reason += ", " + caseName(of: validationError)
        case GetContractJWTTokenError.validationError(let validationError):
            reason += ", " + caseName(of: validationError)
        case GetJWTTokenError.parsingError(let clientDomainError as AnchorTestError):
            // The SDK reports what the signing callback of the client domain throws as this case.
            reason += ", " + clientDomainError.description
        case GetContractJWTTokenError.signingError(let message):
            // Holds the localized description of what the callback throws, no text of the anchor.
            reason += ", " + message
        default:
            break
        }
        self.init(description: "The call at \(file):\(line) failed: \(reason)")
    }
}

/// The result enum of a service call. The error of `value()` can hold the answer of the server, so
/// a test calls `get()`.
protocol AnchorResult {
    associatedtype Value

    /// The value of the result, or the error of the SDK.
    func value() throws -> Value
}

extension AnchorResult {

    /// The value of the result.
    ///
    /// - Throws: `AnchorTestError` with the place of the call and the case of the error.
    func get(file: StaticString = #fileID, line: UInt = #line) throws -> Value {
        do {
            return try value()
        } catch {
            throw AnchorTestError(error, file: file, line: line)
        }
    }
}

extension WebAuthenticatorForDomainEnum: AnchorResult {
    func value() throws -> WebAuthenticator {
        switch self {
        case .success(let webAuth): return webAuth
        case .failure(let error): throw error
        }
    }
}

extension GetJWTTokenResponseEnum: AnchorResult {
    func value() throws -> String {
        switch self {
        case .success(let token): return token
        case .failure(let error): throw error
        }
    }
}

// MARK: - Tokens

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

/// Decodes the claims of a JSON Web Token without a check of its signature.
func anchorTokenClaims(_ token: String) throws -> AnchorTokenClaims {
    let parts = token.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3 else {
        throw AnchorTestError(description: "The token has \(parts.count) parts, a JSON Web Token has 3")
    }
    // The SDK's decoding error holds the text it could not decode.
    guard let payload = try? Data(base64URLEncoded: String(parts[1])) else {
        throw AnchorTestError(description: "The payload of the token is not Base64URL")
    }
    do {
        return try JSONDecoder().decode(AnchorTokenClaims.self, from: payload)
    } catch {
        throw AnchorTestError(description: "The payload of the token does not hold the claims: \(caseName(of: error))")
    }
}

/// Logs a new account in at the test anchor with SEP-10. The account does not exist on the network.
func logInAtAnchor() async throws -> (accountId: String, token: String) {
    let user = try KeyPair.generateRandomKeyPair()
    let webAuth = try await WebAuthenticator.from(domain: anchorDomain, network: .testnet).get()
    let token = try await webAuth.jwtToken(forUserAccount: user.accountId, signers: [user]).get()
    return (user.accountId, token)
}
