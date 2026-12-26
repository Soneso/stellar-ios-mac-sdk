//
//  SorobanClientTest.swift
//  stellarsdk
//
//  Created by Christian Rogobete on 12.05.25.
//  Copyright © 2025 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

final class SorobanClientTest: XCTestCase {
    static let testOn = "testnet" // "futurenet"
    let testnetServerUrl = testOn == "testnet" ? "https://soroban-testnet.stellar.org" : "https://rpc-futurenet.stellar.org"
    let network = testOn == "testnet" ? Network.testnet : Network.futurenet
    let helloContractFileName = "soroban_hello_world_contract"
    let authContractFileName = "soroban_auth_contract"
    let swapContractFilename = "soroban_atomic_swap_contract"
    let tokenContractFilename = "soroban_token_contract"
    var sourceAccountKeyPair:KeyPair!

    
    override func setUp() async throws {
        sourceAccountKeyPair = try KeyPair.generateRandomKeyPair()
        print("Signer seed: \(String(describing: sourceAccountKeyPair.secretSeed))")
        let testAccountId = sourceAccountKeyPair.accountId
        try await fundTestAccountAndAwaitVisibility(accountId: testAccountId,
                                                    rpc: SorobanServer(endpoint: testnetServerUrl),
                                                    useFuturenet: network.passphrase != Network.testnet.passphrase)
    }

    func testContracts() async throws {
        try await helloContractTest()
        try await authContractTest()
        try await atomicSwapTest()
        
        // Test with generated bindings
        try await helloContractBindingTest()
        try await authContractBindingTest()
        try await atomicSwapBindingTest()
    }
    
    func helloContractTest() async throws {
        let helloContractWasmHash = try await installContract(fileName: helloContractFileName)
        print("Installed hello contract wasm hash: \(helloContractWasmHash)")
        
        let client = try await deployContract(wasmHash: helloContractWasmHash)
        print("Deployed hello contract contract id: \(client.contractId)")
        
        let methodNames = client.methodNames
        XCTAssertEqual(1, methodNames.count)
        XCTAssertEqual("hello", methodNames.first)
        
        let result = try await client.invokeMethod(name: "hello", args: [SCValXDR.symbol("John")])
        guard let vec = result.vec else {
            XCTFail("Hello contract invocation result is not a vector")
            return
        }
        
        XCTAssertEqual(2, vec.count)
        guard let firstSym = vec[0].symbol, let secondSym = vec[1].symbol else {
            XCTFail("Hello contract invocation result has unexpected values")
            return
        }
        XCTAssertEqual("Hello, John", "\(firstSym), \(secondSym)")
        
        // contract spec test
        let spec = client.getContractSpec()
        let args = try spec.funcArgsToXdrSCValues(name: "hello", args: ["to": "Maria"])
        XCTAssertEqual(1, args.count)
        let specResult = try await client.invokeMethod(name: "hello", args: args)
        guard let specVec = specResult.vec else {
            XCTFail("Hello contract spec invocation result is not a vector")
            return
        }
        
        XCTAssertEqual(2, specVec.count)
        guard let firstSpecSym = specVec[0].symbol, let secondSpecSym = specVec[1].symbol else {
            XCTFail("Hello contract spec invocation result has unexpected values")
            return
        }
        XCTAssertEqual("Hello, Maria", "\(firstSpecSym), \(secondSpecSym)")
    }
    
    func authContractTest() async throws {
        let authContractWasmHash = try await installContract(fileName: authContractFileName)
        print("Installed auth contract wasm hash: \(authContractWasmHash)")
        
        let deployedClient = try await deployContract(wasmHash: authContractWasmHash)
        print("Deployed auth contract contract id: \(deployedClient.contractId)")
        
        // just a small test to check if it can load by contract id
        
        let client = try await SorobanClient.forClientOptions(options: ClientOptions(sourceAccountKeyPair: sourceAccountKeyPair,
                                                                                     contractId: deployedClient.contractId,
                                                                                     network: network,
                                                                                     rpcUrl: testnetServerUrl))
        XCTAssertEqual(deployedClient.contractId, client.contractId)
        
        let methodName = "increment"
        let methodNames = client.methodNames
        XCTAssertEqual(1, methodNames.count)
        XCTAssertEqual(methodName, methodNames.first)
        
        // submitter and invoker use are the same
        // no need to sign auth
        
        let invokerAccountId = sourceAccountKeyPair.accountId
        let spec = client.getContractSpec()
        var args = try spec.funcArgsToXdrSCValues(name: methodName, args: ["user": invokerAccountId, "value": 3])
        let result = try await client.invokeMethod(name: methodName, args: args)
        XCTAssertEqual(3, result.u32)
        
        // submitter and invoker use are NOT the same
        // we need to sign the auth entry
        
        let invokerKeyPair = try KeyPair.generateRandomKeyPair()
        await fundTestnetAccount(accountId: invokerKeyPair.accountId)
        
        let newInvokerAccountId = invokerKeyPair.accountId
        args = try spec.funcArgsToXdrSCValues(name: methodName, args: ["user": newInvokerAccountId, "value": 4])
        
        do {
            let _ = try await client.invokeMethod(name: methodName, args: args)
            XCTFail("should not reach due to missing signature")
        } catch {}
        
        let tx = try await client.buildInvokeMethodTx(name: methodName, args: args, enableServerLogging: true)
        try await tx.signAuthEntries(signerKeyPair: invokerKeyPair)
  
        let response = try await tx.signAndSend()
        guard let authResult = response.resultValue else {
            XCTFail("no result value from auth contract invocation")
            return
        }
        XCTAssertEqual(4, authResult.u32)
    }
    
    func atomicSwapTest() async throws {
        
        let swapContractWasmHash = try await installContract(fileName: swapContractFilename)
        print("Installed swap contract wasm hash: \(swapContractWasmHash)")
        
        let tokenContractWasmHash = try await installContract(fileName: tokenContractFilename)
        print("Installed token contract wasm hash: \(tokenContractWasmHash)")
        
        let adminKeyPair = try KeyPair.generateRandomKeyPair()
        let adminAccountId = adminKeyPair.accountId
        let aliceKeyPair = try KeyPair.generateRandomKeyPair()
        let aliceId = aliceKeyPair.accountId
        let bobKeyPair = try KeyPair.generateRandomKeyPair()
        let bobId = bobKeyPair.accountId
        
        await fundTestnetAccount(accountId: adminAccountId)
        await fundTestnetAccount(accountId: aliceId)
        await fundTestnetAccount(accountId: bobId)
        
        let atomicSwapClient = try await deployContract(wasmHash: swapContractWasmHash)
        print("Deployed swap contract contract id: \(atomicSwapClient.contractId)")
        
        var tokenName = SCValXDR.string("TokenA")
        var tokenSymbol = SCValXDR.string("TokenA")
        let decimal = SCValXDR.u32(8)
        let adminAddress = try SCAddressXDR(accountId: adminKeyPair.accountId)
        let adminAddressScVal = SCValXDR.address(adminAddress)
        
        let tokenAClient = try await deployContract(wasmHash: tokenContractWasmHash,
                                                    constructorArgs: [adminAddressScVal, decimal, tokenName, tokenSymbol])
        let tokenAContractId = tokenAClient.contractId
        print("Deployed token A contract contract id: \(tokenAContractId)")
        
        tokenName = SCValXDR.string("TokenB")
        tokenSymbol = SCValXDR.string("TokenB")
        
        let tokenBClient = try await deployContract(wasmHash: tokenContractWasmHash,
                                                    constructorArgs: [adminAddressScVal, decimal, tokenName, tokenSymbol])
        let tokenBContractId = tokenBClient.contractId
        print("Deployed token B contract contract id: \(tokenBContractId)")
        
        try await mint(tokenClient: tokenAClient, adminKp: adminKeyPair, toAccountId: aliceId, amount: 10000000000000)
        try await mint(tokenClient: tokenBClient, adminKp: adminKeyPair, toAccountId: bobId, amount: 10000000000000)
        print("Alice and Bob funded")
        
        let aliceTokenABalance = try await readBalance(forAccountId: aliceId, tokenClient: tokenAClient)
        XCTAssertEqual(10000000000000, aliceTokenABalance)
        
        let bobTokenBBalance = try await readBalance(forAccountId: bobId, tokenClient: tokenBClient)
        XCTAssertEqual(10000000000000, bobTokenBBalance)

        let swapMethodName = "swap"
        
        let spec = atomicSwapClient.getContractSpec()
        let args = try spec.funcArgsToXdrSCValues(name: swapMethodName, args: [
            "a": aliceId,
            "b": bobId,
            "token_a": tokenAContractId,
            "token_b": tokenBContractId,
            "amount_a": 1000,
            "min_b_for_a": 4500,
            "amount_b": 5000,
            "min_a_for_b": 950
        ])
        try! await Task.sleep(nanoseconds: UInt64(5 * Double(NSEC_PER_SEC)))
        let tx = try await atomicSwapClient.buildInvokeMethodTx(name: swapMethodName, args: args, enableServerLogging: true)
        let whoElseNeedsToSign = try tx.needsNonInvokerSigningBy()
        XCTAssertEqual(2, whoElseNeedsToSign.count)
        XCTAssert(whoElseNeedsToSign.contains(aliceId))
        XCTAssert(whoElseNeedsToSign.contains(bobId))
        
        try await tx.signAuthEntries(signerKeyPair: aliceKeyPair)
        print("Signed by Alice")
        
        // test signing via callback
        let bobPublicKeyKeypair = try KeyPair(accountId: bobId)
        try await tx.signAuthEntries(signerKeyPair: bobPublicKeyKeypair, authorizeEntryCallback: { (entry, network) async throws in
            print("Bob is signing")
            // You can send it to some other server for signing by encoding it as a base64xdr string
            let base64Entry = entry.xdrEncoded!
            // send for signing ...
            // and on the other server you can decode it:
            var entryToSign = try SorobanAuthorizationEntryXDR.init(fromBase64: base64Entry)
            // sign it
            try entryToSign.sign(signer: bobKeyPair, network: network)
            // encode as a base64xdr string and send it back
            let signedBase64Entry = entryToSign.xdrEncoded!
            print("Bob signed")
            // here you can now decode it and return it
            return try SorobanAuthorizationEntryXDR.init(fromBase64: signedBase64Entry)
        })
        print("Signed by Bob")
        
        let response = try await tx.signAndSend()
        guard let result = response.resultValue else {
            XCTFail("no result obtained for invoking swap")
            return
        }
        XCTAssertEqual(SCValType.void.rawValue, result.type())
        print("Swap done")
        
        // small spec functions test
        let tokenSpec = tokenAClient.getContractSpec()
        let functions = tokenSpec.funcs()
        XCTAssertEqual(13, functions.count)
        let mintFunc = tokenSpec.getFunc(name: "mint")
        XCTAssertNotNil(mintFunc)
        XCTAssertEqual("mint", mintFunc?.name)
    }
    
    func mint(tokenClient:SorobanClient, adminKp:KeyPair, toAccountId:String, amount:UInt64) async throws {
        // see https://soroban.stellar.org/docs/reference/interfaces/token-interface
        
        let methodName = "mint"
        let spec = tokenClient.getContractSpec()
        let args = try spec.funcArgsToXdrSCValues(name: methodName, args: [
            "to": toAccountId,
            "amount": Int(amount)
        ])
        let tx = try await tokenClient.buildInvokeMethodTx(name: methodName, args: args, enableServerLogging: true)
        try await tx.signAuthEntries(signerKeyPair: adminKp)
        let _ = try await tx.signAndSend()
    }
    
    func readBalance(forAccountId:String, tokenClient:SorobanClient) async throws -> UInt64 {
        // see https://soroban.stellar.org/docs/reference/interfaces/token-interface

        let methodName = "balance"
        let spec = tokenClient.getContractSpec()
        let args = try spec.funcArgsToXdrSCValues(name: methodName, args: [
            "id": forAccountId
        ])
        
        let resultValue = try await tokenClient.invokeMethod(name: methodName, args: args)
        guard let res = resultValue.i128?.lo else {
            XCTFail("invalid response from get token balance request for account:\(forAccountId)")
            return 0
        }
        return res
        
    }
    
    func installContract(fileName:String) async throws -> String {
        guard let path = Bundle.module.path(forResource: fileName, ofType: "wasm") else {
            // File not found
            XCTFail("File \(fileName).wasm not found.")
            return ""
        }
        guard let contractCode = FileManager.default.contents(atPath: path) else {
            // File not found
            XCTFail("File \(fileName).wasm could not be loaded.")
            return ""
        }
        
        let installRequest = InstallRequest(rpcUrl: testnetServerUrl,
                                            network: network,
                                            sourceAccountKeyPair: sourceAccountKeyPair,
                                            wasmBytes: contractCode,
                                            enableServerLogging: true)
        return try await SorobanClient.install(installRequest: installRequest)
    }
    
    func deployContract(wasmHash:String, constructorArgs: [SCValXDR]? = nil) async throws -> SorobanClient {
        let deployRequest = DeployRequest(rpcUrl: testnetServerUrl,
                                          network: network,
                                          sourceAccountKeyPair: sourceAccountKeyPair,
                                          wasmHash: wasmHash,
                                          constructorArgs: constructorArgs,
                                          enableServerLogging: true)
        
        return try await SorobanClient.deploy(deployRequest: deployRequest)
    }
    
    func fundTestnetAccount(accountId:String) async {
        do {
            try await fundTestAccountAndAwaitVisibility(accountId: accountId,
                                                        rpc: SorobanServer(endpoint: testnetServerUrl),
                                                        useFuturenet: network.passphrase != Network.testnet.passphrase)
        } catch {
            XCTFail("could not create test account \(accountId): \(error)")
            return
        }
    }
    
    // MARK: - Generated Binding Tests
    
    func helloContractBindingTest() async throws {
        print("=== Starting helloContractBindingTest ===")
        
        let helloContractWasmHash = try await installContract(fileName: helloContractFileName)
        print("Installed hello contract wasm hash: \(helloContractWasmHash)")
        
        let client = try await deployContract(wasmHash: helloContractWasmHash)
        let contractId = client.contractId
        print("Deployed hello contract contract id: \(contractId)")
        
        // Test with generated binding
        let clientOptions = ClientOptions(sourceAccountKeyPair: sourceAccountKeyPair, contractId: contractId, network: network, rpcUrl: testnetServerUrl)
        let helloContract = try await HelloContract.forClientOptions(options: clientOptions)
        
        // Test the hello method
        let result: [String] = try await helloContract.hello(to: "World")
        XCTAssertEqual(2, result.count)
        XCTAssertEqual("Hello", result[0])
        XCTAssertEqual("World", result[1])
        print("HelloContract binding test passed with result: \(result[0]), \(result[1])")
        
        // Test with different name
        let result2: [String] = try await helloContract.hello(to: "Stellar")
        XCTAssertEqual(2, result2.count)
        XCTAssertEqual("Hello", result2[0])
        XCTAssertEqual("Stellar", result2[1])
        print("HelloContract binding test passed with result: \(result2[0]), \(result2[1])")
    }
    
    func authContractBindingTest() async throws {
        print("=== Starting authContractBindingTest ===")
        
        let authContractWasmHash = try await installContract(fileName: authContractFileName)
        print("Installed auth contract wasm hash: \(authContractWasmHash)")
        
        let deployedClient = try await deployContract(wasmHash: authContractWasmHash)
        let contractId = deployedClient.contractId
        print("Deployed auth contract contract id: \(contractId)")
        
        // Test with generated binding
        let clientOptions = ClientOptions(sourceAccountKeyPair: sourceAccountKeyPair, contractId: contractId, network: network, rpcUrl: testnetServerUrl)
        let authContract = try await AuthContract.forClientOptions(options: clientOptions)
        
        // Test when submitter and invoker are the same - no auth signing needed
        let invokerAccountId = sourceAccountKeyPair.accountId
        let userAddress = try SCAddressXDR(accountId: invokerAccountId)
        
        let result1 = try await authContract.increment(user: userAddress, value: 10)
        XCTAssertEqual(10, result1)
        print("AuthContract binding test (same invoker) passed with result: \(result1)")
        
        let result2 = try await authContract.increment(user: userAddress, value: 5)
        XCTAssertEqual(15, result2) // 10 + 5
        print("AuthContract binding test (cumulative) passed with result: \(result2)")
        
        // Test when submitter and invoker are different - need auth signing
        let differentInvokerKeyPair = try KeyPair.generateRandomKeyPair()
        await fundTestnetAccount(accountId: differentInvokerKeyPair.accountId)
        
        let differentInvokerAddress = try SCAddressXDR(accountId: differentInvokerKeyPair.accountId)
        
        // First try without signing - should fail
        do {
            let _ = try await authContract.increment(user: differentInvokerAddress, value: 7)
            XCTFail("Should have failed due to missing signature")
        } catch {
            print("Expected failure due to missing signature: \(error)")
        }
        
        // Now build transaction and sign auth entries
        let tx = try await authContract.buildIncrementTx(user: differentInvokerAddress, value: 7)
        try await tx.signAuthEntries(signerKeyPair: differentInvokerKeyPair)
        
        let response = try await tx.signAndSend()
        guard let authResult = response.resultValue else {
            XCTFail("No result value from auth contract invocation")
            return
        }
        XCTAssertEqual(7, authResult.u32)
        print("AuthContract binding test (different invoker with auth) passed with result: \(authResult.u32 ?? 0)")
    }
    
    func atomicSwapBindingTest() async throws {
        print("=== Starting atomicSwapBindingTest ===")
        
        // Install contracts
        let swapContractWasmHash = try await installContract(fileName: swapContractFilename)
        print("Installed swap contract wasm hash: \(swapContractWasmHash)")
        
        let tokenContractWasmHash = try await installContract(fileName: tokenContractFilename)
        print("Installed token contract wasm hash: \(tokenContractWasmHash)")
        
        // Create accounts
        let adminKeyPair = try KeyPair.generateRandomKeyPair()
        let adminAccountId = adminKeyPair.accountId
        let aliceKeyPair = try KeyPair.generateRandomKeyPair()
        let aliceId = aliceKeyPair.accountId
        let bobKeyPair = try KeyPair.generateRandomKeyPair()
        let bobId = bobKeyPair.accountId
        
        await fundTestnetAccount(accountId: adminAccountId)
        await fundTestnetAccount(accountId: aliceId)
        await fundTestnetAccount(accountId: bobId)
        
        // Deploy contracts
        let atomicSwapClient = try await deployContract(wasmHash: swapContractWasmHash)
        let swapContractId = atomicSwapClient.contractId
        print("Deployed swap contract contract id: \(swapContractId)")
        
        var tokenName = SCValXDR.string("TokenA")
        var tokenSymbol = SCValXDR.string("TokenA")
        let decimal = SCValXDR.u32(8)
        let adminAddress = try SCAddressXDR(accountId: adminKeyPair.accountId)
        let adminAddressScVal = SCValXDR.address(adminAddress)
        
        let tokenAClient = try await deployContract(wasmHash: tokenContractWasmHash,
                                                    constructorArgs: [adminAddressScVal, decimal, tokenName, tokenSymbol])
        let tokenAContractId = tokenAClient.contractId
        print("Deployed token A contract contract id: \(tokenAContractId)")
        
        tokenName = SCValXDR.string("TokenB")
        tokenSymbol = SCValXDR.string("TokenB")
        
        let tokenBClient = try await deployContract(wasmHash: tokenContractWasmHash,
                                                    constructorArgs: [adminAddressScVal, decimal, tokenName, tokenSymbol])
        
        let tokenBContractId = tokenBClient.contractId
        print("Deployed token B contract contract id: \(tokenBContractId)")
        
        // Initialize tokens using generated bindings

        let tokenAOptions = ClientOptions(sourceAccountKeyPair: adminKeyPair, contractId: tokenAContractId, network: network, rpcUrl: testnetServerUrl)
        let tokenAContract = try await TokenContract.forClientOptions(options: tokenAOptions)
        
        let tokenBOptions = ClientOptions(sourceAccountKeyPair: adminKeyPair, contractId: tokenBContractId, network: network, rpcUrl: testnetServerUrl)
        let tokenBContract = try await TokenContract.forClientOptions(options: tokenBOptions)
        
        // Mint tokens to Alice and Bob
        let aliceAddress = try SCAddressXDR(accountId: aliceId)
        let bobAddress = try SCAddressXDR(accountId: bobId)
        
        // Build mint transactions with auth signing
        let mintToAliceTx = try await tokenAContract.buildMintTx(to: aliceAddress, amount: "10000000000000")
        try await mintToAliceTx.signAuthEntries(signerKeyPair: adminKeyPair)
        let _ = try await mintToAliceTx.signAndSend()
        
        let mintToBobTx = try await tokenBContract.buildMintTx(to: bobAddress, amount: "10000000000000")
        try await mintToBobTx.signAuthEntries(signerKeyPair: adminKeyPair)
        let _ = try await mintToBobTx.signAndSend()
        print("Alice and Bob funded using bindings")
        
        // Check initial balances
        let aliceInitialBalance = try await tokenAContract.balance(id: aliceAddress)
        XCTAssertEqual("10000000000000", aliceInitialBalance)
        
        let bobInitialBalance = try await tokenBContract.balance(id: bobAddress)
        XCTAssertEqual("10000000000000", bobInitialBalance)
        print("Initial balances verified")
        
        // Perform atomic swap using generated binding
        let swapClientOptions = ClientOptions(sourceAccountKeyPair: sourceAccountKeyPair, contractId: swapContractId, network: network, rpcUrl: testnetServerUrl)
        let atomicSwapContract = try await AtomicSwapContract.forClientOptions(options: swapClientOptions)
        
        let tokenAAddress = try SCAddressXDR(contractId: tokenAContractId)
        let tokenBAddress = try SCAddressXDR(contractId: tokenBContractId)
        
        // Build swap transaction
        let swapTx = try await atomicSwapContract.buildSwapTx(
            a: aliceAddress,
            b: bobAddress,
            token_a: tokenAAddress,
            token_b: tokenBAddress,
            amount_a: "1000",
            min_b_for_a: "4500",
            amount_b: "5000",
            min_a_for_b: "950"
        )
        
        // Verify who needs to sign
        let signers = try swapTx.needsNonInvokerSigningBy()
        XCTAssertEqual(2, signers.count)
        XCTAssert(signers.contains(aliceId))
        XCTAssert(signers.contains(bobId))
        
        // Sign with Alice and Bob
        try await swapTx.signAuthEntries(signerKeyPair: aliceKeyPair)
        print("Signed by Alice")
        
        try await swapTx.signAuthEntries(signerKeyPair: bobKeyPair)
        print("Signed by Bob")
        
        // Execute swap
        let response = try await swapTx.signAndSend()
        guard let result = response.resultValue else {
            XCTFail("No result obtained for invoking swap")
            return
        }
        XCTAssertEqual(SCValType.void.rawValue, result.type())
        print("Swap executed successfully using bindings!")
        
        // Verify final balances
        let aliceFinalTokenA = try await tokenAContract.balance(id: aliceAddress)
        let aliceFinalTokenB = try await tokenBContract.balance(id: aliceAddress)
        let bobFinalTokenA = try await tokenAContract.balance(id: bobAddress)
        let bobFinalTokenB = try await tokenBContract.balance(id: bobAddress)
        
        print("Final balances:")
        print("  Alice - Token A: \(aliceFinalTokenA)")
        print("  Alice - Token B: \(aliceFinalTokenB)")
        print("  Bob - Token A: \(bobFinalTokenA)")
        print("  Bob - Token B: \(bobFinalTokenB)")
        
        // Verify swap occurred
        XCTAssertNotEqual("10000000000000", aliceFinalTokenA) // Alice spent some token A
        XCTAssertNotEqual("0", aliceFinalTokenB) // Alice received some token B
        XCTAssertNotEqual("0", bobFinalTokenA) // Bob received some token A
        XCTAssertNotEqual("10000000000000", bobFinalTokenB) // Bob spent some token B
        
        print("AtomicSwapContract binding test completed successfully!")
    }
}
