//
//  SorobanClientTest.swift
//  stellarsdk
//
//  Created by Christian Rogobete.
//  Copyright © 2025 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

private let server = SorobanServer(endpoint: testnetRpcUrl)

/// Installs, deploys and calls contracts with `SorobanClient` and `AssembledTransaction`.
class SorobanClientTest: XCTestCase {

    /// The hello contract has no state, so the tests that only call it share one instance.
    private static let helloContract = server.sharedContract("soroban_hello_world_contract")

    func testInstallAndDeploy() async throws {
        let source = try await server.fundedKeyPair()
        let start = try await server.latestAccountState(of: source)
        let wasm = try newContractWasm("soroban_hello_world_contract")
        let wasmHash = wasm.sha256Hash.base16EncodedString()
        let installRequest = InstallRequest(rpcUrl: testnetRpcUrl, network: .testnet, sourceAccountKeyPair: source,
                                            wasmBytes: wasm, enableServerLogging: false)

        let installedHash = try await SorobanClient.install(installRequest: installRequest)
        XCTAssertEqual(installedHash, wasmHash)
        let installed = try await server.awaitTransaction(of: source, after: start)
        XCTAssertEqual(installed.sequenceNumber - start.sequenceNumber, 1)

        let knownHash = try await SorobanClient.install(installRequest: installRequest)
        XCTAssertEqual(knownHash, wasmHash)
        let countAfterKnownCode = try await transactionCount(of: source, since: start)
        XCTAssertEqual(countAfterKnownCode, 1)

        let forcedHash = try await SorobanClient.install(installRequest: installRequest, force: true)
        XCTAssertEqual(forcedHash, wasmHash)
        let forced = try await server.awaitTransaction(of: source, after: installed)
        XCTAssertEqual(forced.sequenceNumber - start.sequenceNumber, 2)

        let salt = randomBytes32()
        let client = try await SorobanClient.deploy(deployRequest: DeployRequest(
            rpcUrl: testnetRpcUrl, network: .testnet, sourceAccountKeyPair: source,
            wasmHash: wasmHash, salt: WrappedData32(salt), enableServerLogging: false))
        let deployer = try SCAddressXDR(accountId: source.accountId)
        XCTAssertEqual(client.contractId, try ContractIdUtils.deriveContractId(deployer: deployer, salt: salt, network: .testnet))
        let deployed = try await server.awaitTransaction(of: source, after: forced)
        XCTAssertEqual(deployed.sequenceNumber - start.sequenceNumber, 3)
    }

    func testInvokeWithContractSpec() async throws {
        let hello = try await Self.helloContract.value
        let client = try await SorobanClient.forClientOptions(options: testnetClientOptions(contractId: hello.contractId, source: hello.deployer))
        XCTAssertEqual(client.methodNames, ["hello"])

        let spec = client.getContractSpec()
        XCTAssertEqual(spec.funcs().map(\.name), ["hello"])
        let function = try XCTUnwrap(spec.getFunc(name: "hello"))
        XCTAssertEqual(function.name, "hello")
        XCTAssertEqual(function.inputs.map(\.name), ["to"])

        let greetingForJohn = try await client.invokeMethod(name: "hello", args: [.symbol("John")])
        XCTAssertEqual(greetingForJohn.vec?.map(\.symbol), ["Hello", "John"])

        let args = try spec.funcArgsToXdrSCValues(name: "hello", args: ["to": "Maria"])
        XCTAssertEqual(args.map(\.xdrEncoded), [SCValXDR.symbol("Maria").xdrEncoded])
        let greetingForMaria = try await client.invokeMethod(name: "hello", args: args)
        XCTAssertEqual(greetingForMaria.vec?.map(\.symbol), ["Hello", "Maria"])
    }

    func testAuthContract() async throws {
        async let fundedSource = server.fundedKeyPair()
        async let fundedUser = server.fundedKeyPair()
        let (source, user) = try await (fundedSource, fundedUser)
        let contractId = try await server.deployContract("soroban_auth_contract", source: source).contractId
        let client = try await SorobanClient.forClientOptions(options: testnetClientOptions(contractId: contractId, source: source))
        XCTAssertEqual(client.contractId, contractId)
        XCTAssertEqual(client.methodNames, ["increment"])
        let start = try await server.latestAccountState(of: source)

        // The signature of the source account on the transaction covers its own authorization.
        let ownCall = try await client.buildInvokeMethodTx(name: "increment", args: incrementArgs(client, user: source, value: 3)).signAndSend()
        let ownCallLedger = try await server.awaitSuccess(ownCall)
        XCTAssertEqual(ownCall.resultValue?.u32, 3)
        let countAfterOwnCall = try await transactionCount(of: source, since: start, asOf: ownCallLedger)
        XCTAssertEqual(countAfterOwnCall, 1)

        // Another account has to sign its authorization entry.
        let userArgs = try incrementArgs(client, user: user, value: 4)
        do {
            _ = try await client.invokeMethod(name: "increment", args: userArgs)
            XCTFail("the call was accepted without the signature of the user")
        } catch AssembledTransactionError.multipleSignersRequired {}
        let countAfterRefusal = try await transactionCount(of: source, since: start)
        XCTAssertEqual(countAfterRefusal, 1)

        let tx = try await client.buildInvokeMethodTx(name: "increment", args: userArgs)
        XCTAssertEqual(try tx.needsNonInvokerSigningBy(), [user.accountId])
        XCTAssertEqual(try authorizationEntries(of: tx).map { $0.credentials.type() }, [SorobanCredentialsType.addressV2.rawValue])
        try await tx.signAuthEntries(signerKeyPair: user)
        let signedEntries = try authorizationEntries(of: tx)
        XCTAssertEqual(signedEntries.map { $0.credentials.type() }, [SorobanCredentialsType.addressV2.rawValue])
        let signedEntry = try XCTUnwrap(signedEntries.first)
        let credentials = try XCTUnwrap(signedEntry.credentials.addressCredentials)
        XCTAssertEqual(credentials.address.accountId, user.accountId)
        try assertSignature(credentials.signature, of: user, over: signedEntry)

        let userCall = try await tx.signAndSend()
        let userCallLedger = try await server.awaitSuccess(userCall)
        XCTAssertEqual(userCall.resultValue?.u32, 4)
        // By default a signature expires 100 ledgers after the latest one. That one lay between the
        // two calls.
        XCTAssertTrue((ownCallLedger + 100 ..< userCallLedger + 100).contains(Int(credentials.signatureExpirationLedger)),
                      "the signature expires in ledger \(credentials.signatureExpirationLedger)")
        let userCallState = try await server.accountState(of: source, asOf: userCallLedger)
        XCTAssertEqual(userCallState.sequenceNumber - start.sequenceNumber, 2)

        // The contract keeps one counter per user and adds each value to it.
        let sum = try await client.invokeMethod(name: "increment", args: incrementArgs(client, user: source, value: 5))
        XCTAssertEqual(sum.u32, 8)
        let end = try await server.awaitTransaction(of: source, after: userCallState)
        XCTAssertEqual(end.sequenceNumber - start.sequenceNumber, 3)
    }

    /// Alice and Bob swap tokens in a transaction that a third account submits.
    func testAtomicSwap() async throws {
        async let fundedSource = server.fundedKeyPair()
        async let fundedAlice = server.fundedKeyPair()
        async let fundedBob = server.fundedKeyPair()
        let (source, alice, bob) = try await (fundedSource, fundedAlice, fundedBob)
        let swapClient = try await server.deployContract("soroban_atomic_swap_contract", source: source)
        let tokenAId = try await server.deployToken("TokenA", admin: source).contractId
        let tokenBId = try await server.deployToken("TokenB", admin: source).contractId
        for contractId in [swapClient.contractId, tokenAId] {
            let info = try await server.getContractInfoForContractId(contractId: contractId).get()
            XCTAssertFalse(info.specEntries.isEmpty)
            XCTAssertFalse(info.metaEntries.isEmpty)
        }

        let tokenA = try await SorobanClient.forClientOptions(options: testnetClientOptions(contractId: tokenAId, source: source))
        let tokenB = try await SorobanClient.forClientOptions(options: testnetClientOptions(contractId: tokenBId, source: source))
        let tokenSpec = tokenA.getContractSpec()
        XCTAssertEqual(tokenSpec.funcs().map(\.name).sorted(), [
            "__constructor", "allowance", "approve", "balance", "burn", "burn_from", "decimals",
            "mint", "name", "set_admin", "symbol", "transfer", "transfer_from"
        ])
        XCTAssertEqual(tokenSpec.getFunc(name: "mint")?.name, "mint")

        let mintedAmount = 10_000_000_000_000
        try await mint(tokenA, to: alice, amount: mintedAmount)
        try await mint(tokenB, to: bob, amount: mintedAmount)
        try await assertBalance(of: alice, in: tokenA, equals: String(mintedAmount))
        try await assertBalance(of: bob, in: tokenB, equals: String(mintedAmount))

        let args = try swapClient.getContractSpec().funcArgsToXdrSCValues(name: "swap", args: [
            "a": alice.accountId,
            "b": bob.accountId,
            "token_a": tokenAId,
            "token_b": tokenBId,
            "amount_a": 1000,
            "min_b_for_a": 4500,
            "amount_b": 5000,
            "min_a_for_b": 950
        ])
        let argsBuiltByHand: [SCValXDR] = [
            .address(try SCAddressXDR(accountId: alice.accountId)),
            .address(try SCAddressXDR(accountId: bob.accountId)),
            .address(try SCAddressXDR(contractId: tokenAId)),
            .address(try SCAddressXDR(contractId: tokenBId)),
            try .i128(stringValue: "1000"),
            try .i128(stringValue: "4500"),
            try .i128(stringValue: "5000"),
            try .i128(stringValue: "950")
        ]
        XCTAssertEqual(args.map(\.xdrEncoded), argsBuiltByHand.map(\.xdrEncoded))

        let tx = try await swapClient.buildInvokeMethodTx(name: "swap", args: args)
        XCTAssertEqual(try tx.getSimulationData().auth?.count, 2)
        XCTAssertEqual(try tx.needsNonInvokerSigningBy().sorted(), [alice.accountId, bob.accountId].sorted())

        let expirationLedger = UInt32(try await server.latestLedgerSequence()) + 50
        try await tx.signAuthEntries(signerKeyPair: alice, validUntilLedgerSeq: expirationLedger)
        // Bob signs elsewhere: the entry travels to the signer and back as base64 XDR.
        try await tx.signAuthEntries(signerKeyPair: try KeyPair(accountId: bob.accountId), authorizeEntryCallback: { entry, network in
            var receivedEntry = try SorobanAuthorizationEntryXDR(fromBase64: try XCTUnwrap(entry.xdrEncoded))
            try receivedEntry.sign(signer: bob, network: network)
            return try SorobanAuthorizationEntryXDR(fromBase64: try XCTUnwrap(receivedEntry.xdrEncoded))
        }, validUntilLedgerSeq: expirationLedger)
        for signer in [alice, bob] {
            let entry = try XCTUnwrap(try authorizationEntries(of: tx).first { $0.credentials.addressCredentials?.address.accountId == signer.accountId })
            let credentials = try XCTUnwrap(entry.credentials.addressCredentials)
            XCTAssertEqual(credentials.signatureExpirationLedger, expirationLedger)
            try assertSignature(credentials.signature, of: signer, over: entry)
        }

        try tx.sign()
        let envelope = try XCTUnwrap(tx.signed).encodedEnvelope()
        XCTAssertEqual(try Transaction(envelopeXdr: envelope).encodedEnvelope(), envelope)
        let response = try await tx.send()
        try await server.awaitSuccess(response)
        XCTAssertEqual(response.resultValue?.isVoid, true)

        // The contract transfers the minimum amounts: 950 of token A and 4500 of token B.
        try await assertBalance(of: alice, in: tokenA, equals: "9999999999050")
        try await assertBalance(of: alice, in: tokenB, equals: "4500")
        try await assertBalance(of: bob, in: tokenA, equals: "950")
        try await assertBalance(of: bob, in: tokenB, equals: "9999999995500")
    }

    func testBuildWithoutSimulation() async throws {
        let source = try await server.fundedKeyPair()
        let client = try await server.deployContract("soroban_auth_contract", source: source)
        let fee: UInt32 = 2500
        let value: UInt32 = 6

        let tx = try await client.buildInvokeMethodTx(name: "increment", args: incrementArgs(client, user: source, value: value),
                                                      methodOptions: MethodOptions(fee: fee, simulate: false))
        XCTAssertNotNil(tx.raw)
        XCTAssertNil(tx.tx)
        XCTAssertNil(tx.simulationResponse)

        try await tx.simulate()
        try tx.sign()
        let response = try await tx.send()
        try await server.awaitSuccess(response)
        XCTAssertEqual(response.resultValue?.u32, value)
        let resourceFee = try XCTUnwrap(tx.simulationResponse?.minResourceFee)
        XCTAssertEqual(response.transactionEnvelope?.txFee, fee + resourceFee)
    }

    func testForceSendReadCall() async throws {
        let contractId = try await Self.helloContract.value.contractId
        let source = try await server.fundedKeyPair()
        let client = try await SorobanClient.forClientOptions(options: testnetClientOptions(contractId: contractId, source: source))
        let start = try await server.latestAccountState(of: source)
        let args = [SCValXDR.symbol("Maria")]

        let tx = try await client.buildInvokeMethodTx(name: "hello", args: args)
        XCTAssertTrue(try tx.isReadCall())
        do {
            try tx.sign()
            XCTFail("a read call was signed without force")
        } catch AssembledTransactionError.isReadCall {}

        let simulatedGreeting = try await client.invokeMethod(name: "hello", args: args)
        XCTAssertEqual(simulatedGreeting.vec?.map(\.symbol), ["Hello", "Maria"])
        let countAfterReadCall = try await transactionCount(of: source, since: start)
        XCTAssertEqual(countAfterReadCall, 0)

        let sentGreeting = try await client.invokeMethod(name: "hello", args: args, force: true)
        XCTAssertEqual(sentGreeting.vec?.map(\.symbol), ["Hello", "Maria"])
        let end = try await server.awaitTransaction(of: source, after: start)
        XCTAssertEqual(end.sequenceNumber - start.sequenceNumber, 1)
    }

    func testSimulationFailure() async throws {
        let source = try await server.fundedKeyPair()
        let contractId = try await server.deployContract("soroban_bindings_spec_test_contract", source: source).contractId
        let client = try await SorobanClient.forClientOptions(options: testnetClientOptions(contractId: contractId, source: source))
        let start = try await server.latestAccountState(of: source)
        let numberMustBeOdd: UInt32 = 1

        do {
            _ = try await client.invokeMethod(name: "u32_fail_on_even", args: [.u32(2)])
            XCTFail("the contract accepted an even number")
        } catch let error as AssembledTransactionError {
            guard case .simulationFailed = error else { throw error }
            XCTAssertEqual(error.reportedContractError?.code, numberMustBeOdd)
        }

        let result = try await client.invokeMethod(name: "u32_fail_on_even", args: [.u32(3)])
        XCTAssertEqual(result.u32, 3)

        // A transaction that a call sent would be in one of the next two ledgers.
        let secondLedger = try await server.latestLedgerSequence() + 2
        let count = try await transactionCount(of: source, since: start, asOf: secondLedger)
        XCTAssertEqual(count, 0)
    }

    /// The number of transactions of `source` since `start`, as of `ledger` or else the latest ledger.
    private func transactionCount(of source: KeyPair, since start: AccountState, asOf ledger: Int? = nil) async throws -> Int64 {
        let state: AccountState
        if let ledger {
            state = try await server.accountState(of: source, asOf: ledger)
        } else {
            state = try await server.latestAccountState(of: source)
        }
        return state.sequenceNumber - start.sequenceNumber
    }

    /// The authorization entries that the operation of a simulated transaction holds.
    private func authorizationEntries(of tx: AssembledTransaction) throws -> [SorobanAuthorizationEntryXDR] {
        return try XCTUnwrap(tx.tx?.operations.first as? InvokeHostFunctionOperation).auth
    }

    /// Arguments that add `value` to the counter of `user` in the auth contract.
    private func incrementArgs(_ client: SorobanClient, user: KeyPair, value: UInt32) throws -> [SCValXDR] {
        return try client.getContractSpec().funcArgsToXdrSCValues(name: "increment", args: ["user": user.accountId, "value": value])
    }

    private func mint(_ token: SorobanClient, to holder: KeyPair, amount: Int) async throws {
        let args = try token.getContractSpec().funcArgsToXdrSCValues(name: "mint", args: ["to": holder.accountId, "amount": amount])
        try await server.awaitSuccess(try await token.buildInvokeMethodTx(name: "mint", args: args).signAndSend())
    }

    private func assertBalance(of holder: KeyPair, in token: SorobanClient, equals expected: String,
                               file: StaticString = #filePath, line: UInt = #line) async throws {
        let args = try token.getContractSpec().funcArgsToXdrSCValues(name: "balance", args: ["id": holder.accountId])
        let balance = try await token.invokeMethod(name: "balance", args: args)
        XCTAssertEqual(balance.i128String, expected, file: file, line: line)
    }
}
