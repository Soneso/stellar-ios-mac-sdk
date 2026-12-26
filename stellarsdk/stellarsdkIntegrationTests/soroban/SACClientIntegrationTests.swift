//
//  SACClientIntegrationTests.swift
//  stellarsdkIntegrationTests
//
//  Created by Soneso on 22.11.26.
//  Copyright © 2026 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

private let server = SorobanServer(endpoint: testnetRpcUrl)
private let sdk = StellarSDK.testNet()

/// Tests `SACClient` and the way `SorobanClient` opens a Stellar Asset Contract, with a new asset
/// for each test.
final class SACClientIntegrationTests: XCTestCase {

    func testSACClient() async throws {
        let (asset, contractId, issuer, holderA, holderB) = try await issueAsset()
        let a = try SCAddressXDR(accountId: holderA.accountId)
        let b = try SCAddressXDR(accountId: holderB.accountId)

        // The contract has no wasm that holds a specification.
        let detected = try await SorobanClient.forClientOptions(options: testnetClientOptions(contractId: contractId, source: holderA))
        XCTAssertEqual(detected.methodNames.sorted(), [
            "admin", "allowance", "approve", "authorized", "balance", "burn", "burn_from", "clawback", "decimals",
            "mint", "name", "set_admin", "set_authorized", "symbol", "transfer", "transfer_from", "trust"
        ])

        let reader = try SACClient.readOnlyForAsset(asset: asset, network: .testnet, rpcUrl: testnetRpcUrl)
        XCTAssertEqual(reader.contractId, contractId)
        let decimals = try await reader.decimals()
        XCTAssertEqual(decimals, 7)
        let name = try await reader.name()
        XCTAssertEqual(name, "TEST:\(issuer.accountId)")
        let symbol = try await reader.symbol()
        XCTAssertEqual(symbol, "TEST")

        // The issuer paid 1000 TEST, and an amount has 7 decimals.
        let readerById = try SACClient.readOnlyForContractId(contractId: contractId, network: .testnet, rpcUrl: testnetRpcUrl)
        let clientById = try SACClient.forContractId(contractId: contractId, sourceAccountKeyPair: holderA, network: .testnet, rpcUrl: testnetRpcUrl)
        for client in [reader, readerById, clientById] {
            try await assertBalance(of: a, in: client, equals: "10000000000")
        }

        let clientOfA = try SACClient.forAsset(asset: asset, sourceAccountKeyPair: holderA, network: .testnet, rpcUrl: testnetRpcUrl)
        try await server.awaitSuccess(try await clientOfA.transferAndSend(to: b, amount: try SACClient.toBaseUnits("100")))
        try await assertBalance(of: a, in: reader, equals: "9000000000")
        try await assertBalance(of: b, in: reader, equals: "1000000000")

        // A transfer to a muxed account credits the account, and the event carries the id.
        let muxedB = try SCAddressXDR(accountId: try MuxedAccount(accountId: holderB.accountId, id: 4242).accountId)
        let muxedTransfer = try await clientOfA.transfer(from: a, to: muxedB, amount: "250000000").signAndSend()
        try await server.awaitSuccess(muxedTransfer)
        let event = try transferEvent(in: muxedTransfer)
        let topics = switch event.body {
        case .v0(let body): body.topics
        }
        let expectedTopics: [SCValXDR] = [.symbol("transfer"), .address(a), .address(b), .string("TEST:\(issuer.accountId)")]
        XCTAssertEqual(topics.map(\.xdrEncoded), expectedTopics.map(\.xdrEncoded))
        let data = try eventDataMap(event)
        XCTAssertEqual(data["amount"]?.i128String, "250000000")
        XCTAssertEqual(data["to_muxed_id"]?.u64, 4242)
        try await assertBalance(of: b, in: reader, equals: "1250000000")

        // The issuer is the source account, so A authorizes the transfer with an entry.
        let clientOfIssuer = try SACClient.forAsset(asset: asset, sourceAccountKeyPair: issuer, network: .testnet, rpcUrl: testnetRpcUrl)
        let authorizedTransfer = try await clientOfIssuer.transfer(from: a, to: b, amount: try SACClient.toBaseUnits("10.5"))
        XCTAssertEqual(try authorizedTransfer.needsNonInvokerSigningBy(), [holderA.accountId])
        try await authorizedTransfer.signAuthEntries(signerKeyPair: holderA)
        try await server.awaitSuccess(try await authorizedTransfer.signAndSend())
        try await assertBalance(of: b, in: reader, equals: "1355000000")

        let native = try XCTUnwrap(Asset(type: AssetType.ASSET_TYPE_NATIVE))
        let nativeReader = try SACClient.readOnlyForAsset(asset: native, network: .testnet, rpcUrl: testnetRpcUrl)
        XCTAssertEqual(nativeReader.contractId, "CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC")
        // Friendbot starts an account with 10,000 XLM, and B is the source of no transaction, so it
        // paid no fee.
        try await assertBalance(of: b, in: nativeReader, equals: "100000000000")
        let nativeDecimals = try await nativeReader.decimals()
        XCTAssertEqual(nativeDecimals, 7)
        let nativeName = try await nativeReader.name()
        XCTAssertEqual(nativeName, "native")
        let nativeSymbol = try await nativeReader.symbol()
        XCTAssertEqual(nativeSymbol, "native")
    }

    func testTransferToMuxedContract() async throws {
        let (asset, contractId, _, holderA, _) = try await issueAsset()
        let client = try SACClient.forAsset(asset: asset, sourceAccountKeyPair: holderA, network: .testnet, rpcUrl: testnetRpcUrl)
        let transfer = try await client.transfer(from: try SCAddressXDR(accountId: holderA.accountId),
                                                 to: try SCAddressXDR(contractId: contractId, id: 7),
                                                 amount: "50000000").signAndSend()
        try await server.awaitSuccess(transfer)

        let data = try eventDataMap(try transferEvent(in: transfer))
        XCTAssertEqual(data["amount"]?.i128String, "50000000")
        XCTAssertEqual(data["to_muxed_id"]?.u64, 7)
        // The contract without the id is credited.
        try await assertBalance(of: try SCAddressXDR(contractId: contractId), in: client, equals: "50000000")
    }

    /// Issues a new asset `TEST`, deploys its contract at the ID that the asset gives, opens the
    /// trustlines of two holders and pays 1000 TEST to the first one.
    private func issueAsset() async throws -> (asset: ChangeTrustAsset, contractId: String, issuer: KeyPair, holderA: KeyPair, holderB: KeyPair) {
        async let fundedIssuer = server.fundedKeyPair(horizon: sdk)
        async let fundedHolderA = server.fundedKeyPair(horizon: sdk)
        async let fundedHolderB = server.fundedKeyPair(horizon: sdk)
        let (issuer, holderA, holderB) = try await (fundedIssuer, fundedHolderA, fundedHolderB)
        let asset = try XCTUnwrap(ChangeTrustAsset(canonicalForm: "TEST:" + issuer.accountId))
        let contractId = try asset.contractId(network: .testnet)

        let trustlines = [holderA, holderB].map { ChangeTrustOperation(sourceAccountId: $0.accountId, asset: asset) }
        let trusted = try await sdk.submit(trustlines, source: try await sdk.accounts.getAccountDetails(accountId: issuer.accountId).get(),
                                           signers: [issuer, holderA, holderB])
        try await server.awaitLedger(trusted.ledger)

        let deployment = try await AssembledTransaction.buildWithOp(
            operation: try InvokeHostFunctionOperation.forDeploySACWithAsset(asset: asset),
            options: AssembledTransactionOptions(clientOptions: testnetClientOptions(contractId: contractId, source: issuer),
                                                 methodOptions: MethodOptions(),
                                                 method: "deploy"))
        let deployed = try await deployment.signAndSend()
        let deploymentLedger = try await server.awaitSuccess(deployed)
        XCTAssertEqual(try XCTUnwrap(deployed.createdContractId).encodeContractIdHex(), contractId)

        // The deployment raised the sequence number of the issuer, which the payment builds on.
        _ = try await readIngested {
            try await sdk.ledgers.getLedger(sequenceNumber: String(deploymentLedger)).get()
        }
        let payment = try PaymentOperation(sourceAccountId: nil, destinationAccountId: holderA.accountId, asset: asset, amount: 1000)
        let paid = try await sdk.submit([payment], source: try await sdk.accounts.getAccountDetails(accountId: issuer.accountId).get(),
                                        signers: [issuer])
        try await server.awaitLedger(paid.ledger)
        return (asset, contractId, issuer, holderA, holderB)
    }

    private func assertBalance(of holder: SCAddressXDR, in client: SACClient, equals expected: String,
                               file: StaticString = #filePath, line: UInt = #line) async throws {
        let balance = try await client.balance(holder: holder)
        XCTAssertEqual(balance, expected, file: file, line: line)
    }
}
