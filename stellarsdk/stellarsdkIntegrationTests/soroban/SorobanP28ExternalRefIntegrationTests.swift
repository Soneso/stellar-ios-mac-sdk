//
//  SorobanP28ExternalRefIntegrationTests.swift
//  stellarsdkIntegrationTests
//
//  Created by Soneso on 18.08.26.
//  Copyright © 2026 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

private let server = SorobanServer(endpoint: testnetRpcUrl)

/// Deploys a contract from an external reference (CAP-85). The code of the owner contract, which
/// stores the executable tag entries, is in `tools/p28-owner-fixture`.
final class SorobanP28ExternalRefIntegrationTests: XCTestCase {

    func testExternalRefLifecycle() async throws {
        let source = try await server.fundedKeyPair()
        let ownerClient = try await server.deployContract("p28_owner_fixture", source: source)
        XCTAssertTrue(ownerClient.methodNames.contains("set_executable"))
        let owner = try SCAddressXDR(contractId: ownerClient.contractId)

        let targetWasmHash = try await server.installContract("soroban_hello_world_contract", source: source)
        let targetHashBytes = try XCTUnwrap(targetWasmHash.data(using: .hexadecimal))
        let tag = "sdk-e2e-v1"
        let tagged = try await ownerClient.buildInvokeMethodTx(name: "set_executable", args: [.string(tag), .bytes(targetHashBytes)]).signAndSend()
        let taggedLedger = try await server.awaitSuccess(tagged)
        let resolvedHash = try await server.getExternalRefWasmHash(ref: ContractExecutableExternalRefXDR(executableOwner: owner, tag: tag)).get()
        XCTAssertEqual(resolvedHash, targetHashBytes)

        // The error of the lookup does not tell whether the RPC accepted the ledger key, so the test
        // also reads the key itself.
        let unusedTag = "no entry exists under this tag"
        let unusedKey = LedgerKeyXDR.contractData(LedgerKeyContractDataXDR(contract: owner, key: .executableTag(unusedTag), durability: .persistent))
        let unusedEntries = try await server.ledgerEntries([try XCTUnwrap(unusedKey.xdrEncoded)], asOf: taggedLedger).entries
        XCTAssertTrue(unusedEntries.isEmpty)
        let unusedLookup = await server.getExternalRefWasmHash(ref: ContractExecutableExternalRefXDR(executableOwner: owner, tag: unusedTag))
        guard case .failure(.requestFailed(let message)) = unusedLookup else {
            return XCTFail("the lookup found an entry for the unused tag or failed for another reason")
        }
        XCTAssertTrue(message.contains("no executable tag entry found"), "unexpected message: \(message)")

        let salt = randomBytes32()
        let beforeDeployment = try await server.latestAccountState(of: source)
        let client = try await SorobanClient.deployFromExternalRef(deployRequest: DeployFromExternalRefRequest(
            rpcUrl: testnetRpcUrl,
            network: .testnet,
            sourceAccountKeyPair: source,
            executableOwner: ownerClient.contractId,
            tag: tag,
            salt: WrappedData32(salt),
            enableServerLogging: false))
        try await server.awaitTransaction(of: source, after: beforeDeployment)
        let deployer = try SCAddressXDR(accountId: source.accountId)
        XCTAssertEqual(client.contractId, try ContractIdUtils.deriveContractId(deployer: deployer, salt: salt, network: .testnet))
        XCTAssertEqual(client.methodNames, ["hello"])

        let instance = try await server.getContractData(contractId: client.contractId, key: .ledgerKeyContractInstance, durability: .persistent).get()
        guard case .externalRef(let ref)? = instance.valueXdr?.contractData?.val.contractInstance?.executable else {
            return XCTFail("the instance does not run the code of an external reference")
        }
        XCTAssertEqual(try ref.executableOwner.toStrKey(), ownerClient.contractId)
        XCTAssertEqual(ref.tag, Data(tag.utf8))

        let code = try await server.getContractCodeForContractId(contractId: client.contractId).get()
        XCTAssertEqual(code.hash.wrapped, targetHashBytes)
        XCTAssertEqual(code.code, try contractWasm("soroban_hello_world_contract"))
        let info = try await server.getContractInfoForContractId(contractId: client.contractId).get()
        XCTAssertEqual(info.funcs.map(\.name), ["hello"])

        let greeting = try await client.invokeMethod(name: "hello", args: [.symbol("friend")])
        XCTAssertEqual(greeting.vec?.map(\.symbol), ["Hello", "friend"])
    }
}
