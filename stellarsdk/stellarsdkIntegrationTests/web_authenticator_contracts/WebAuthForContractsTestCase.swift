//
//  WebAuthForContractsTestCase.swift
//  stellarsdk
//
//  Created by Christian Rogobete on 13/12/2025.
//  Copyright © 2025 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

private let server = SorobanServer(endpoint: testnetRpcUrl)

/// Logs a contract account in at the test anchor of the SDF with SEP-45.
class WebAuthForContractsTestCase: XCTestCase {

    /// A contract account whose `__check_auth` accepts the signature of `signer`.
    private struct ContractAccount {
        let contractId: String
        let signer: KeyPair
    }

    private static let contractAccount = Task {
        let source = try await server.fundedKeyPair()
        let signer = try KeyPair.generateRandomKeyPair()
        let admin = SCValXDR.address(try SCAddressXDR(accountId: source.accountId))
        let contractId = try await server.deployContract(
            "sep_45_account", source: source, constructorArgs: [admin, .bytes(Data(signer.publicKey.bytes))]).contractId
        return ContractAccount(contractId: contractId, signer: signer)
    }

    private let anchorDomain = "testanchor.stellar.org"

    func testWithStellarTestAnchor() async throws {
        let account = try await Self.contractAccount.value
        let webAuth = try await WebAuthForContracts.from(domain: anchorDomain, network: .testnet).get()
        let token = try await webAuth.jwtToken(forContractAccount: account.contractId, signers: [account.signer]).get()

        let claims = try assertClaims(of: token, account: account)
        XCTAssertNil(claims.clientDomain)
    }

    func testWithStellarTestAnchorAndClientDomain() async throws {
        let clientDomain = "testsigner.stellargate.com"
        let account = try await Self.contractAccount.value
        let webAuth = try await WebAuthForContracts.from(domain: anchorDomain, network: .testnet).get()
        let token = try await webAuth.jwtToken(
            forContractAccount: account.contractId,
            signers: [account.signer],
            clientDomain: clientDomain,
            clientDomainSigningCallback: signedByClientDomain
        ).get()

        let claims = try assertClaims(of: token, account: account)
        XCTAssertEqual(claims.clientDomain, clientDomain)
    }

    /// Checks the claims that do not depend on a client domain and returns all claims.
    private func assertClaims(of token: String, account: ContractAccount) throws -> AnchorTokenClaims {
        let claims = try anchorTokenClaims(token)
        let now = Date().timeIntervalSince1970
        XCTAssertEqual(claims.sub, account.contractId)
        // SEP-45 calls `iss` a URI. The Anchor Platform writes the bare home domain of the request.
        XCTAssertEqual(claims.iss, anchorDomain)
        XCTAssertEqual(claims.iat, now, accuracy: 300)
        XCTAssertGreaterThan(claims.exp, now)
        return claims
    }

    /// Lets the signing service of the client domain sign its entry.
    ///
    /// Source of the service: https://github.com/Soneso/go-server-signer
    private func signedByClientDomain(_ entry: SorobanAuthorizationEntryXDR) async throws -> SorobanAuthorizationEntryXDR {
        let bearerToken = "7b23fe8428e7fb9b3335ed36c39fb5649d3cd7361af8bf88c2554d62e8ca3017"
        var request = URLRequest(url: try XCTUnwrap(URL(string: "https://testsigner.stellargate.com/sign-sep-45")))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode([
            "authorization_entry": try XCTUnwrap(entry.xdrEncoded),
            "network_passphrase": Network.testnet.passphrase
        ])

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode
        guard status == 200 else {
            throw GetContractJWTTokenError.signingError(message: "The signing service answered with status \(status.map(String.init) ?? "none")")
        }
        let answer = try JSONDecoder().decode([String: String].self, from: data)
        return try SorobanAuthorizationEntryXDR(xdr: try XCTUnwrap(answer["authorization_entry"]))
    }
}

private extension WebAuthForContractsForDomainEnum {
    func get() throws -> WebAuthForContracts {
        switch self {
        case .success(let webAuth): return webAuth
        case .failure(let error): throw error
        }
    }
}

private extension GetContractJWTTokenResponseEnum {
    func get() throws -> String {
        switch self {
        case .success(let token): return token
        case .failure(let error): throw error
        }
    }
}
