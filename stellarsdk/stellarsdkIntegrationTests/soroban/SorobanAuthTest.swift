//
//  SorobanAuthTest.swift
//  stellarsdk
//
//  Created by Christian Rogobete.
//  Copyright © 2023 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

private let server = SorobanServer(endpoint: testnetRpcUrl)

/// Signs authorization entries by hand between the simulation and the sending of a transaction.
///
/// See: https://developers.stellar.org/docs/learn/fundamentals/contract-development/authorization
class SorobanAuthTest: XCTestCase {

    private static let authContract = server.sharedContract("soroban_auth_contract")

    /// The contract returns the sum per user, so a new user gets this value back.
    private let incrementValue: UInt32 = 4

    /// Ledgers from the simulation until a signature expires.
    private let signatureLifetime: UInt32 = 100

    func testSignAddressV2Entry() async throws {
        try await assertSignedIncrement(credentialsType: .addressV2) { SimulateTransactionRequest(transaction: $0) }
    }

    func testSignAddressEntry() async throws {
        try await assertSignedIncrement(credentialsType: .address) { SimulateTransactionRequest(transaction: $0, useUpgradedAuth: false) }
    }

    /// The `__check_auth` of the modular account verifies no signature of its own. It accepts a call
    /// that one of the signers from its constructor authorizes as delegate.
    func testDelegatedAuthorization() async throws {
        let authContract = try await Self.authContract.value
        let delegate = try await server.fundedKeyPair()
        let signers = SCValXDR.vec([.address(try SCAddressXDR(accountId: delegate.accountId))])
        let accountId = try await server.deployContract("soroban_modular_account_contract", source: authContract.deployer,
                                                        constructorArgs: [signers]).contractId

        let transaction = try await incrementTransaction(user: try SCAddressXDR(contractId: accountId), authContract: authContract)
        let feeBeforeSimulation = transaction.fee
        let simulation = try await server.simulate(SimulateTransactionRequest(transaction: transaction))
        let auth = try XCTUnwrap(simulation.sorobanAuth)
        XCTAssertEqual(auth.count, 1)
        let simulatedEntry = try XCTUnwrap(auth.first)
        let simulatedCredentials = try XCTUnwrap(simulatedEntry.credentials.addressCredentials)
        XCTAssertEqual(try simulatedCredentials.address.toStrKey(), accountId)

        let expirationLedger = UInt32(simulation.latestLedger) + signatureLifetime
        var entry = try SorobanAuthorizationEntryXDR.withDelegates(
            entry: simulatedEntry,
            delegates: [SorobanDelegateDescriptor(address: delegate.accountId)],
            expirationLedger: expirationLedger)
        try entry.sign(signer: delegate, network: .testnet, forAddress: delegate.accountId)

        guard case .addressWithDelegates(let credentials) = entry.credentials else {
            return XCTFail("the entry holds no delegates")
        }
        XCTAssertEqual(credentials.addressCredentials.nonce, simulatedCredentials.nonce)
        XCTAssertEqual(credentials.addressCredentials.signatureExpirationLedger, expirationLedger)
        XCTAssertTrue(credentials.addressCredentials.signature.isVoid)
        XCTAssertEqual(try credentials.delegates.map { try $0.address.toStrKey() }, [delegate.accountId])
        try assertSignature(try XCTUnwrap(credentials.delegates.first).signature, of: delegate, over: entry)

        // Only the enforcing simulation runs __check_auth, so only its footprint and resources cover
        // what the account and its delegate read.
        transaction.setSorobanAuth(auth: [entry])
        let enforced = try await server.simulate(SimulateTransactionRequest(transaction: transaction, authMode: "enforce"))
        try transaction.apply(enforced, signedAuth: [entry])
        XCTAssertEqual(transaction.fee, feeBeforeSimulation + (try XCTUnwrap(enforced.minResourceFee)))

        let response = try await server.signAndSend(transaction, source: authContract.deployer)
        XCTAssertEqual(response.resultValue?.u32, incrementValue)
    }

    /// A user signs the entry for a call that another account submits.
    ///
    /// - Parameters:
    ///   - credentialsType: The type of the credentials that the simulation returns.
    ///   - request: Builds the simulation request that asks for this type.
    private func assertSignedIncrement(credentialsType: SorobanCredentialsType,
                                       request: (Transaction) -> SimulateTransactionRequest) async throws {
        let authContract = try await Self.authContract.value
        let user = try await server.fundedKeyPair()
        let transaction = try await incrementTransaction(user: try SCAddressXDR(accountId: user.accountId), authContract: authContract)
        let simulation = try await server.simulate(request(transaction))

        let auth = try XCTUnwrap(simulation.sorobanAuth)
        XCTAssertEqual(auth.count, 1)
        var entry = try XCTUnwrap(auth.first)
        XCTAssertEqual(entry.credentials.type(), credentialsType.rawValue)
        XCTAssertEqual(entry.credentials.addressCredentials?.address.accountId, user.accountId)

        let expirationLedger = UInt32(simulation.latestLedger) + signatureLifetime
        try entry.sign(signer: user, network: .testnet, signatureExpirationLedger: expirationLedger)
        XCTAssertEqual(entry.credentials.type(), credentialsType.rawValue)
        let credentials = try XCTUnwrap(entry.credentials.addressCredentials)
        XCTAssertEqual(credentials.signatureExpirationLedger, expirationLedger)
        try assertSignature(credentials.signature, of: user, over: entry)

        try transaction.apply(simulation, signedAuth: [entry])
        let response = try await server.signAndSend(transaction, source: authContract.deployer)
        XCTAssertEqual(response.resultValue?.u32, incrementValue)
    }

    /// An unsigned call that adds to the counter of `user`, for which the contract requires the
    /// authorization of `user`.
    private func incrementTransaction(user: SCAddressXDR, authContract: SharedContract) async throws -> Transaction {
        let operation = try InvokeHostFunctionOperation.forInvokingContract(
            contractId: authContract.contractId,
            functionName: "increment",
            functionArguments: [.address(user), .u32(incrementValue)])
        return try await server.buildTransaction(operation, source: authContract.deployer)
    }
}
