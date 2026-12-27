//
//  ContractBindingsTest.swift
//  stellarsdkIntegrationTests
//
//  Created by Soneso on 26.12.26.
//  Copyright © 2026 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

private let server = SorobanServer(endpoint: testnetRpcUrl)
private let sdk = StellarSDK.testNet()

/// Calls contracts through the generated clients in `bindings`.
final class ContractBindingsTest: XCTestCase {

    /// Its functions return their arguments and have no state, so the tests that call it share one
    /// instance.
    private static let specContract = server.sharedContract("soroban_bindings_spec_test_contract")

    func testAuthContract() async throws {
        async let fundedSource = server.fundedKeyPair()
        async let fundedUser = server.fundedKeyPair()
        let (source, user) = try await (fundedSource, fundedUser)
        let contractId = try await server.deployContract("soroban_auth_contract", source: source).contractId
        let contract = try await AuthContract.forClientOptions(options: testnetClientOptions(contractId: contractId, source: source))
        XCTAssertEqual(contract.methodNames, ["increment"])

        let start = try await server.latestAccountState(of: source)
        let sourceAddress = try SCAddressXDR(accountId: source.accountId)
        let firstSum = try await contract.increment(user: sourceAddress, value: 10)
        XCTAssertEqual(firstSum, 10)
        let afterFirstCall = try await server.awaitTransaction(of: source, after: start)
        // The contract adds each value to the counter of the user.
        let secondSum = try await contract.increment(user: sourceAddress, value: 5)
        XCTAssertEqual(secondSum, 15)
        try await server.awaitTransaction(of: source, after: afterFirstCall)

        // Another account has to sign its authorization entry.
        let userAddress = try SCAddressXDR(accountId: user.accountId)
        do {
            _ = try await contract.increment(user: userAddress, value: 7)
            XCTFail("the call was accepted without the signature of the user")
        } catch AssembledTransactionError.multipleSignersRequired {}
        let tx = try await contract.buildIncrementTx(user: userAddress, value: 7)
        try await tx.signAuthEntries(signerKeyPair: user)
        let response = try await tx.signAndSend()
        try await server.awaitSuccess(response)
        XCTAssertEqual(response.resultValue?.u32, 7)
    }

    /// Alice and Bob swap tokens in a transaction that a third account submits.
    func testAtomicSwap() async throws {
        async let fundedSource = server.fundedKeyPair()
        async let fundedAlice = server.fundedKeyPair()
        async let fundedBob = server.fundedKeyPair()
        let (source, alice, bob) = try await (fundedSource, fundedAlice, fundedBob)
        let aliceAddress = try SCAddressXDR(accountId: alice.accountId)
        let bobAddress = try SCAddressXDR(accountId: bob.accountId)

        let swapId = try await server.deployContract("soroban_atomic_swap_contract", source: source).contractId
        let tokenAId = try await server.deployToken("TokenA", admin: source).contractId
        let tokenBId = try await server.deployToken("TokenB", admin: source).contractId
        let swapContract = try await AtomicSwapContract.forClientOptions(options: testnetClientOptions(contractId: swapId, source: source))
        let tokenA = try await TokenContract.forClientOptions(options: testnetClientOptions(contractId: tokenAId, source: source))
        let tokenB = try await TokenContract.forClientOptions(options: testnetClientOptions(contractId: tokenBId, source: source))

        let mintedAmount = "10000000000000"
        try await server.awaitSuccess(try await tokenA.buildMintTx(to: aliceAddress, amount: mintedAmount).signAndSend())
        try await server.awaitSuccess(try await tokenB.buildMintTx(to: bobAddress, amount: mintedAmount).signAndSend())
        try await assertBalance(of: aliceAddress, in: tokenA, equals: mintedAmount)
        try await assertBalance(of: bobAddress, in: tokenB, equals: mintedAmount)

        let approvalEnd = UInt32(try await server.latestLedgerSequence()) + 100
        let approval = try await tokenA.buildApproveTx(from: aliceAddress, spender: bobAddress, amount: "250", expiration_ledger: approvalEnd)
        try await approval.signAuthEntries(signerKeyPair: alice)
        try await server.awaitSuccess(try await approval.signAndSend())
        let allowance = try await tokenA.allowance(from: aliceAddress, spender: bobAddress)
        XCTAssertEqual(allowance, "250")

        let swap = try await swapContract.buildSwapTx(
            a: aliceAddress,
            b: bobAddress,
            token_a: try SCAddressXDR(contractId: tokenAId),
            token_b: try SCAddressXDR(contractId: tokenBId),
            amount_a: "1000",
            min_b_for_a: "4500",
            amount_b: "5000",
            min_a_for_b: "950")
        XCTAssertEqual(try swap.needsNonInvokerSigningBy().sorted(), [alice.accountId, bob.accountId].sorted())
        try await swap.signAuthEntries(signerKeyPair: alice)
        try await swap.signAuthEntries(signerKeyPair: bob)
        let response = try await swap.signAndSend()
        try await server.awaitSuccess(response)
        XCTAssertEqual(response.resultValue?.isVoid, true)

        // The contract transfers the minimum amounts: 950 of token A and 4500 of token B.
        try await assertBalance(of: aliceAddress, in: tokenA, equals: "9999999999050")
        try await assertBalance(of: aliceAddress, in: tokenB, equals: "4500")
        try await assertBalance(of: bobAddress, in: tokenA, equals: "950")
        try await assertBalance(of: bobAddress, in: tokenB, equals: "9999999995500")
    }

    func testSpecContractTypes() async throws {
        let specContract = try await Self.specContract.value
        let accountId = specContract.deployer.accountId
        let contract = try await BindingsSpecTestContract.forClientOptions(
            options: testnetClientOptions(contractId: specContract.contractId, source: specContract.deployer))

        // A Double cannot hold 2^53 + 1.
        let u64: UInt64 = 9_007_199_254_740_993
        let u64Result = try await contract.u64(u64: u64)
        XCTAssertEqual(u64Result, u64)
        let i64Result = try await contract.i64(i64: -9_007_199_254_740_993)
        XCTAssertEqual(i64Result, -9_007_199_254_740_993)
        let i32Result = try await contract.i32(i32: .min)
        XCTAssertEqual(i32Result, .min)
        let timepointResult = try await contract.timepoint(timepoint: 1_700_000_000)
        XCTAssertEqual(timepointResult, 1_700_000_000)
        let durationResult = try await contract.duration(duration: 987_654_321)
        XCTAssertEqual(durationResult, 987_654_321)

        let u128Max = "340282366920938463463374607431768211455"
        let u128Result = try await contract.u128(u128: u128Max)
        XCTAssertEqual(u128Result, u128Max)
        let i128Min = "-170141183460469231731687303715884105728"
        let i128Result = try await contract.i128(i128: i128Min)
        XCTAssertEqual(i128Result, i128Min)
        let u256Max = "115792089237316195423570985008687907853269984665640564039457584007913129639935"
        let u256Result = try await contract.u256(u256: u256Max)
        XCTAssertEqual(u256Result, u256Max)
        let i256Min = "-57896044618658097711785492504343953926634992332820282019728792003956564819968"
        let i256Result = try await contract.i256(i256: i256Min)
        XCTAssertEqual(i256Result, i256Min)

        let bytes = Data([0x00, 0x01, 0x02, 0xFE, 0xFF])
        let bytesResult = try await contract.bytes(bytes_: bytes)
        XCTAssertEqual(bytesResult, bytes)
        let vecResult = try await contract.vec(vec: [3, .max, 1])
        XCTAssertEqual(vecResult, [3, .max, 1])
        // The network refuses a map whose keys do not ascend, so the generated code sorts them.
        let map: [UInt32: Bool] = [7: false, 1: true, 2: true]
        let mapResult = try await contract.map(map: map)
        XCTAssertEqual(mapResult, map)
        let tupleResult = try await contract.tuple(tuple: ("hello", 42))
        XCTAssertTrue(tupleResult == ("hello", 42), "\(tupleResult)")
        let setOption = try await contract.option(option: 123)
        XCTAssertEqual(setOption, 123)
        let emptyOption = try await contract.option(option: nil)
        XCTAssertNil(emptyOption)
        let cardResult = try await contract.card(card: .Queen)
        XCTAssertEqual(cardResult, .Queen)

        let addressResult = try await contract.address(address: try SCAddressXDR(accountId: accountId))
        XCTAssertEqual(addressResult.accountId, accountId)
        let muxedAccountId = try MuxedAccount(accountId: accountId, id: 123_456_789).accountId
        let muxedResult = try await contract.muxedAddress(address: try SCAddressXDR(accountId: muxedAccountId))
        XCTAssertEqual(muxedResult.accountId, muxedAccountId)

        let strukt = BindingsSpecTestContractSimpleStruct(a: 42, b: true, c: "world")
        let struktResult = try await contract.strukt(strukt: strukt)
        assertEqual(struktResult, strukt)
        let greeting = try await contract.struktHel(strukt: strukt)
        XCTAssertEqual(greeting, ["Hello", "world"])

        // The functions `void` and `from` and the parameter `finally` have names that are reserved
        // words in some languages.
        try await contract.void()
        let symbolResult = try await contract.from(finally: "keyword")
        XCTAssertEqual(symbolResult, "keyword")

        let oddResult = try await contract.u32FailOnEven(u32_: 7)
        XCTAssertEqual(oddResult, 7)
        let numberMustBeOdd: UInt32 = 1
        do {
            _ = try await contract.u32FailOnEven(u32_: 8)
            XCTFail("the contract accepted an even number")
        } catch let error as AssembledTransactionError {
            XCTAssertEqual(error.reportedContractError?.code, numberMustBeOdd)
        }

        try await assertUnionTypes(contract, accountId: accountId)
    }

    /// The bytes 0xFF and 0xFE never occur in UTF-8. The generated `string` takes a Swift `String`,
    /// which cannot hold them.
    func testStringThatIsNotUTF8() async throws {
        let specContract = try await Self.specContract.value
        let client = try await SorobanClient.forClientOptions(
            options: testnetClientOptions(contractId: specContract.contractId, source: specContract.deployer))
        let bytes = Data([0xFF, 0xFE, 0x20, 0x61, 0x62, 0x63])

        let simulated = try await client.invokeMethod(name: "string", args: [.string(bytes)])
        XCTAssertEqual(stringBytes(simulated), bytes)

        let tx = try await client.buildInvokeMethodTx(name: "string", args: [.string(bytes)])
        let response = try await tx.signAndSend(force: true)
        try await server.awaitSuccess(response)
        XCTAssertEqual(response.resultValue.flatMap(stringBytes), bytes)

        let hash = try XCTUnwrap(response.txHash)
        let horizonRecord = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: hash).get()
        }
        for envelope in [try XCTUnwrap(response.transactionEnvelope), horizonRecord.transactionEnvelope] {
            XCTAssertEqual(stringArgumentBytes(envelope), bytes)
            XCTAssertEqual(try envelope.txHash(network: .testnet).base16EncodedString(), hash)
        }
    }

    /// An option inside a tuple, a struct, a map and a union.
    func testOptionShapes() async throws {
        let source = try await server.fundedKeyPair()
        let contractId = try await server.deployContract("soroban_bindings_option_shapes_contract", source: source).contractId
        let contract = try await OptionShapesContract.forClientOptions(options: testnetClientOptions(contractId: contractId, source: source))

        let setTuple = try await contract.optTuple(tuple: (77, 5))
        XCTAssertTrue(setTuple == (77, 5), "\(setTuple)")
        let emptyTuple = try await contract.optTuple(tuple: (nil, 5))
        XCTAssertTrue(emptyTuple == (nil, 5), "\(emptyTuple)")

        let setStruct = try await contract.optStrukt(strukt: OptionShapesContractMaybeStruct(flag: 1, maybe: 99))
        XCTAssertEqual(setStruct.flag, 1)
        XCTAssertEqual(setStruct.maybe, 99)
        let emptyStruct = try await contract.optStrukt(strukt: OptionShapesContractMaybeStruct(flag: 2, maybe: nil))
        XCTAssertEqual(emptyStruct.flag, 2)
        XCTAssertNil(emptyStruct.maybe)

        let map: [UInt32: UInt32?] = [9: nil, 3: 30, 6: nil, 1: 10]
        let mapResult = try await contract.optMap(map: map)
        XCTAssertEqual(mapResult, map)

        guard case .Nothing = try await contract.optUnion(union: .Nothing) else {
            return XCTFail("the union is not Nothing")
        }
        guard case .Maybe(let setValue) = try await contract.optUnion(union: .Maybe(21)) else {
            return XCTFail("the union is not Maybe")
        }
        XCTAssertEqual(setValue, 21)
        guard case .Maybe(let emptyValue) = try await contract.optUnion(union: .Maybe(nil)) else {
            return XCTFail("the union is not Maybe")
        }
        XCTAssertNil(emptyValue)

        let defaultResult = try await contract.`default`(value: 314)
        XCTAssertEqual(defaultResult, 314)
    }

    private func assertUnionTypes(_ contract: BindingsSpecTestContract, accountId: String) async throws {
        guard case .Second = try await contract.simple(simple: .Second) else {
            return XCTFail("the union is not Second")
        }
        guard case .Void = try await contract.complex(complex: .Void) else {
            return XCTFail("the union is not Void")
        }

        let strukt = BindingsSpecTestContractSimpleStruct(a: 7, b: false, c: "nested")
        guard case .Struct(let returnedStruct) = try await contract.complex(complex: .Struct(strukt)) else {
            return XCTFail("the union is not Struct")
        }
        assertEqual(returnedStruct, strukt)

        let tuple = BindingsSpecTestContractTupleStruct(value: (strukt, .Second))
        guard case .Tuple(let returnedTuple) = try await contract.complex(complex: .Tuple(tuple)) else {
            return XCTFail("the union is not Tuple")
        }
        assertEqual(returnedTuple.value.0, strukt)
        guard case .Second = returnedTuple.value.1 else {
            return XCTFail("the union in the tuple is not Second")
        }

        let i128Max = "170141183460469231731687303715884105727"
        let asset = BindingsSpecTestContractComplexEnum.Asset(try SCAddressXDR(accountId: accountId), i128Max)
        guard case .Asset(let address, let amount) = try await contract.complex(complex: asset) else {
            return XCTFail("the union is not Asset")
        }
        XCTAssertEqual(address.accountId, accountId)
        XCTAssertEqual(amount, i128Max)
    }

    private func assertEqual(_ strukt: BindingsSpecTestContractSimpleStruct, _ expected: BindingsSpecTestContractSimpleStruct,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(strukt.a, expected.a, file: file, line: line)
        XCTAssertEqual(strukt.b, expected.b, file: file, line: line)
        XCTAssertEqual(strukt.c, expected.c, file: file, line: line)
    }

    private func assertBalance(of holder: SCAddressXDR, in token: TokenContract, equals expected: String,
                               file: StaticString = #filePath, line: UInt = #line) async throws {
        let balance = try await token.balance(id: holder)
        XCTAssertEqual(balance, expected, file: file, line: line)
    }

    private func stringBytes(_ value: SCValXDR) -> Data? {
        guard case .string(let bytes) = value else {
            return nil
        }
        return bytes
    }

    /// The bytes of the only argument of the contract call in the envelope.
    private func stringArgumentBytes(_ envelope: TransactionEnvelopeXDR) -> Data? {
        guard case .invokeHostFunctionOp(let operation)? = envelope.txOperations.first?.body,
              case .invokeContract(let call) = operation.hostFunction else {
            return nil
        }
        return call.args.first.flatMap(stringBytes)
    }
}
