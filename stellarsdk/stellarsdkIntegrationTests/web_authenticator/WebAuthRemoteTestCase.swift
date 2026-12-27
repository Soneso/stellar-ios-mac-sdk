//
//  WebAuthRemoteTestCase.swift
//  stellarsdk
//
//  Created by Christian Rogobete on 14.09.23.
//  Copyright © 2023 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

/// Logs accounts in at the test anchor of the SDF with SEP-10.
final class WebAuthRemoteTestCase: XCTestCase {

    func testWithStellarTestAnchor() async throws {
        let webAuth = try await WebAuthenticator.from(domain: anchorDomain, network: .testnet).get()
        let user = try KeyPair.generateRandomKeyPair()

        let accountToken = try await webAuth.jwtToken(forUserAccount: user.accountId, signers: [user]).get()
        XCTAssertEqual(try anchorTokenClaims(accountToken).sub, user.accountId)

        let memo: UInt64 = 1234567890
        let memoToken = try await webAuth.jwtToken(forUserAccount: user.accountId, memo: memo, signers: [user]).get()
        XCTAssertEqual(try anchorTokenClaims(memoToken).sub, "\(user.accountId):\(memo)")
    }

    func testWithStellarTestAnchorAndClientDomain() async throws {
        let clientDomain = "testsigner.stellargate.com"
        let webAuth = try await WebAuthenticator.from(domain: anchorDomain, network: .testnet).get()
        let user = try KeyPair.generateRandomKeyPair()
        let token = try await webAuth.jwtToken(
            forUserAccount: user.accountId,
            signers: [user],
            clientDomain: clientDomain,
            clientDomainAccountKeyPair: try KeyPair(accountId: "GBWW7NMWWIKPDEWZZKTTCSUGV2ZMVN23IZ5JFOZ4FWZBNVQNHMU47HOR"),
            clientDomainSigningFunction: signedByClientDomain
        ).get()

        XCTAssertEqual(try anchorTokenClaims(token).clientDomain, clientDomain)
    }

    /// Lets the signing service of the client domain sign the challenge transaction.
    ///
    /// Source of the service: https://github.com/Soneso/go-server-signer
    private func signedByClientDomain(_ transaction: String) async throws -> String {
        let bearerToken = "7b23fe8428e7fb9b3335ed36c39fb5649d3cd7361af8bf88c2554d62e8ca3017"
        var request = URLRequest(url: try XCTUnwrap(URL(string: "https://testsigner.stellargate.com/sign-sep-10")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode([
            "transaction": transaction,
            "network_passphrase": Network.testnet.passphrase
        ])

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode
        guard status == 200 else {
            throw AnchorTestError(description: "The signing service answered with status \(status.map(String.init) ?? "none")")
        }
        let answer = try JSONDecoder().decode([String: String].self, from: data)
        return try XCTUnwrap(answer["transaction"])
    }
}
