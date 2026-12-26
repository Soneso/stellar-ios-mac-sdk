//
//  SorobanDocTest.swift
//  stellarsdkIntegrationTests
//
//  Runs the examples of docs/soroban.md that need testnet.
//

import XCTest
import stellarsdk

private let server = SorobanServer(endpoint: testnetRpcUrl)

class SorobanDocTest: XCTestCase {

    /// The hello contract has no state, so the tests that only read or call it share one instance.
    private static let helloContract = server.sharedContract("soroban_hello_world_contract")

    /// The auth contract keeps one counter per user, so tests with their own accounts share it.
    private static let authContract = server.sharedContract("soroban_auth_contract")

    // MARK: - Installing and deploying

    /// docs/soroban.md, "Quick Start"
    /// docs/soroban.md, "Installation"
    /// docs/soroban.md, "Deployment"
    func testInstallDeployAndInvoke() async throws {
        let keyPair = try await server.fundedKeyPair()
        let start = try await server.latestAccountState(of: keyPair)

        let wasmData = try newContractWasm("soroban_hello_world_contract")
        let wasmHash = try await SorobanClient.install(
            installRequest: InstallRequest(
                rpcUrl: testnetRpcUrl,
                network: Network.testnet,
                sourceAccountKeyPair: keyPair,
                wasmBytes: wasmData,
                enableServerLogging: false
            )
        )
        XCTAssertEqual(wasmHash, wasmData.sha256Hash.base16EncodedString())
        let installed = try await server.awaitTransaction(of: keyPair, after: start)

        let client = try await SorobanClient.deploy(
            deployRequest: DeployRequest(
                rpcUrl: testnetRpcUrl,
                network: Network.testnet,
                sourceAccountKeyPair: keyPair,
                wasmHash: wasmHash,
                enableServerLogging: false
            )
        )
        try await server.awaitTransaction(of: keyPair, after: installed)

        let result = try await client.invokeMethod(
            name: "hello",
            args: [SCValXDR.symbol("World")]
        )
        XCTAssertEqual(result.vec?.map(\.symbol), ["Hello", "World"])
        let tx = try await client.buildInvokeMethodTx(
            name: "hello",
            args: [SCValXDR.symbol("World")]
        )
        XCTAssertEqual(try tx.getSimulationData().returnedValue.vec?.map(\.symbol), ["Hello", "World"])

        let tokenWasmHash = try await server.installContract("soroban_token_contract", source: keyPair)
        let tokenInstalled = try await server.latestAccountState(of: keyPair)
        let tokenClient = try await SorobanClient.deploy(
            deployRequest: DeployRequest(
                rpcUrl: testnetRpcUrl,
                network: Network.testnet,
                sourceAccountKeyPair: keyPair,
                wasmHash: tokenWasmHash,
                constructorArgs: [
                    SCValXDR.address(try SCAddressXDR(accountId: keyPair.accountId)),
                    SCValXDR.u32(8),
                    SCValXDR.string("TestToken"),
                    SCValXDR.string("TT")
                ],
                enableServerLogging: false
            )
        )
        try await server.awaitTransaction(of: keyPair, after: tokenInstalled)
        let decimals = try await tokenClient.invokeMethod(name: "decimals", args: [])
        XCTAssertEqual(decimals.u32, 8)
        let name = try await tokenClient.invokeMethod(name: "name", args: [])
        XCTAssertEqual(name.string, "TestToken")
        let symbol = try await tokenClient.invokeMethod(name: "symbol", args: [])
        XCTAssertEqual(symbol.string, "TT")
    }

    // MARK: - SorobanServer

    /// docs/soroban.md, "Connecting to RPC"
    /// docs/soroban.md, "Health Check"
    /// docs/soroban.md, "Network Information"
    /// docs/soroban.md, "Latest Ledger"
    /// docs/soroban.md, "Account Data"
    func testServerInformation() async throws {
        let healthResponse = await server.getHealth()
        switch healthResponse {
        case .success(let health):
            XCTAssertEqual(health.status, HealthStatus.HEALTHY)
            XCTAssertGreaterThan(health.oldestLedger, 0)
            XCTAssertLessThanOrEqual(health.oldestLedger, health.latestLedger)
        case .failure(let error):
            throw SorobanTestError.request(error)
        }

        let protocolVersion: Int
        let networkResponse = await server.getNetwork()
        switch networkResponse {
        case .success(let network):
            XCTAssertEqual(network.passphrase, "Test SDF Network ; September 2015")
            protocolVersion = network.protocolVersion
        case .failure(let error):
            throw SorobanTestError.request(error)
        }

        let ledgerResponse = await server.getLatestLedger()
        switch ledgerResponse {
        case .success(let ledger):
            XCTAssertGreaterThan(ledger.sequence, 0)
            XCTAssertEqual(ledger.protocolVersion, protocolVersion)
        case .failure(let error):
            throw SorobanTestError.request(error)
        }

        let keyPair = try await server.fundedKeyPair()
        let creationLedger = try await server.latestAccountState(of: keyPair).lastModifiedLedger
        let accountResponse = await server.getAccount(accountId: keyPair.accountId)
        switch accountResponse {
        case .success(let account):
            XCTAssertEqual(account.accountId, keyPair.accountId)
            // An account starts with the ledger of its creation in the upper 32 bits.
            XCTAssertEqual(account.sequenceNumber, Int64(creationLedger) << 32)
        case .failure(let error):
            throw SorobanTestError.request(error)
        }
    }

    /// docs/soroban.md, "Contract Data"
    /// docs/soroban.md, "Contract Info"
    /// docs/soroban.md, "Get Ledger Entries"
    /// docs/soroban.md, "Load Contract Code"
    /// docs/soroban.md, "Parse from Network"
    func testContractDataInfoAndCode() async throws {
        let contractId = try await Self.helloContract.value.contractId
        let wasm = try contractWasm("soroban_hello_world_contract")
        let wasmId = wasm.sha256Hash.base16EncodedString()

        let contractDataResponse = await server.getContractData(
            contractId: contractId,
            key: SCValXDR.ledgerKeyContractInstance,
            durability: ContractDataDurability.persistent
        )
        let instance: LedgerEntry
        switch contractDataResponse {
        case .success(let entry):
            instance = entry
        case .failure(let error):
            throw SorobanTestError.request(error)
        }
        guard case .wasm(let instanceWasmHash)? = instance.valueXdr?.contractData?.val.contractInstance?.executable else {
            return XCTFail("the entry is not the instance of a contract with wasm code")
        }
        XCTAssertEqual(instanceWasmHash.wrapped, wasm.sha256Hash)

        let contractDataKey = LedgerKeyContractDataXDR(
            contract: try SCAddressXDR(contractId: contractId),
            key: SCValXDR.ledgerKeyContractInstance,
            durability: ContractDataDurability.persistent
        )
        let ledgerKey = LedgerKeyXDR.contractData(contractDataKey)
        let base64Key = ledgerKey.xdrEncoded!
        let entriesResponse = await server.getLedgerEntries(base64EncodedKeys: [base64Key])
        switch entriesResponse {
        case .success(let result):
            XCTAssertEqual(result.entries.map(\.key), [base64Key])
            XCTAssertEqual(result.entries.map(\.xdr), [instance.xdr])
            XCTAssertEqual(result.entries.map(\.lastModifiedLedgerSeq), [instance.lastModifiedLedgerSeq])
        case .failure(let error):
            throw SorobanTestError.request(error)
        }

        let infoResponses = [
            await server.getContractInfoForContractId(contractId: contractId),
            await server.getContractInfoForWasmId(wasmId: wasmId)
        ]
        for infoResponse in infoResponses {
            switch infoResponse {
            case .success(let contractInfo):
                let spec = ContractSpec(entries: contractInfo.specEntries)
                XCTAssertEqual(spec.funcs().map(\.name), ["hello"])
            case .rpcFailure(let error):
                throw SorobanTestError.request(error)
            case .parsingFailure(let error):
                throw SorobanTestError.contractCode(error)
            }
        }

        let codeResponses = [
            await server.getContractCodeForContractId(contractId: contractId),
            await server.getContractCodeForWasmId(wasmId: wasmId)
        ]
        for codeResponse in codeResponses {
            switch codeResponse {
            case .success(let contractCode):
                XCTAssertEqual(contractCode.code.count, wasm.count)
            case .failure(let error):
                throw SorobanTestError.request(error)
            }
        }
    }

    // MARK: - SorobanClient

    /// docs/soroban.md, "Creating a Client"
    /// docs/soroban.md, "Invoking Methods"
    /// docs/soroban.md, "Read-Only vs Write Calls"
    /// docs/soroban.md, "Using ContractSpec"
    /// docs/soroban.md, "Reading Return Values"
    /// docs/soroban.md, "Auto-Restore Expired State"
    func testInvokeMethods() async throws {
        let hello = try await Self.helloContract.value
        let client = try await SorobanClient.forClientOptions(
            options: ClientOptions(
                sourceAccountKeyPair: hello.deployer,
                contractId: hello.contractId,
                network: Network.testnet,
                rpcUrl: testnetRpcUrl
            )
        )
        XCTAssertEqual(client.methodNames, ["hello"])
        let spec = client.getContractSpec()
        XCTAssertEqual(spec.getFunc(name: "hello")?.inputs.map(\.name), ["to"])

        let result = try await client.invokeMethod(name: "hello", args: [SCValXDR.symbol("Maria")])
        var items: [String] = []
        if let vec = result.vec {
            for item in vec {
                items.append(item.symbol ?? "")
            }
        }
        XCTAssertEqual(items, ["Hello", "Maria"])

        let args = try spec.funcArgsToXdrSCValues(name: "hello", args: ["to": "Maria"])
        let resultWithSpec = try await client.invokeMethod(name: "hello", args: args)
        XCTAssertEqual(resultWithSpec.xdrEncoded, result.xdrEncoded)

        let resultWithOptions = try await client.invokeMethod(
            name: "hello",
            args: args,
            methodOptions: MethodOptions(
                fee: 10000,
                timeoutInSeconds: 30,
                restore: true
            )
        )
        XCTAssertEqual(resultWithOptions.xdrEncoded, result.xdrEncoded)

        let tx = try await client.buildInvokeMethodTx(name: "hello", args: args)
        XCTAssertTrue(try tx.isReadCall())
        XCTAssertEqual(try tx.getSimulationData().returnedValue.xdrEncoded, result.xdrEncoded)
    }

    // MARK: - AssembledTransaction

    /// docs/soroban.md, "Building Without Submitting"
    /// docs/soroban.md, "Accessing Simulation Results"
    /// docs/soroban.md, "Modifying Before Submission"
    func testModifyTransactionBeforeSubmission() async throws {
        let contractId = try await Self.authContract.value.contractId
        let keyPair = try await server.fundedKeyPair()
        let client = try await SorobanClient.forClientOptions(options: testnetClientOptions(contractId: contractId, source: keyPair))

        let tx = try await client.buildInvokeMethodTx(
            name: "increment",
            args: [SCValXDR.address(try SCAddressXDR(accountId: keyPair.accountId)), SCValXDR.u32(3)],
            methodOptions: MethodOptions(simulate: false)
        )
        XCTAssertNil(tx.simulationResponse)
        tx.raw?.setFee(fee: 200_000)

        try await tx.simulate()
        let simData = try tx.getSimulationData()
        XCTAssertEqual(simData.returnedValue.u32, 3)
        XCTAssertFalse(try tx.isReadCall())
        let minResourceFee = try XCTUnwrap(tx.simulationResponse?.minResourceFee)

        let response = try await tx.signAndSend()
        try await server.awaitSuccess(response)
        XCTAssertEqual(response.resultValue?.u32, 3)
        XCTAssertEqual(response.transactionEnvelope?.txFee, 200_000 + minResourceFee)
    }

    // MARK: - Stellar Asset Contracts

    /// docs/soroban.md, "Opening a SAC Client"
    func testOpenSACClient() async throws {
        let contractId = try Asset(type: AssetType.ASSET_TYPE_NATIVE)!.contractId(network: Network.testnet)
        XCTAssertEqual(contractId, "CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC")

        let keyPair = try await server.fundedKeyPair()
        let client = try SACClient.forAsset(
            asset: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
            sourceAccountKeyPair: keyPair,
            network: Network.testnet,
            rpcUrl: testnetRpcUrl
        )
        let clientFromId = try SACClient.forContractId(
            contractId: contractId,
            sourceAccountKeyPair: keyPair,
            network: Network.testnet,
            rpcUrl: testnetRpcUrl
        )
        for openedClient in [client, clientFromId] {
            XCTAssertEqual(openedClient.contractId, contractId)
            let decimals = try await openedClient.decimals()
            XCTAssertEqual(decimals, 7)
        }
    }

    /// docs/soroban.md, "Read-Only Client"
    /// docs/soroban.md, "Reading a Balance"
    /// docs/soroban.md, "Deploy Stellar Asset Contract (SAC)"
    func testReadWithSACClient() async throws {
        async let fundedHolder = server.fundedKeyPair()
        async let fundedIssuer = server.fundedKeyPair()
        async let fundedAccount = server.fundedKeyPair()
        let (holder, issuer, accountWithoutTrustline) = try await (fundedHolder, fundedIssuer, fundedAccount)

        let reader = try SACClient.readOnlyForAsset(
            asset: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
            network: Network.testnet,
            rpcUrl: testnetRpcUrl
        )
        let decimals = try await reader.decimals()
        XCTAssertEqual(decimals, 7)
        let name = try await reader.name()
        XCTAssertEqual(name, "native")
        let symbol = try await reader.symbol()
        XCTAssertEqual(symbol, "native")
        let balance = try await reader.balance(holder: try SCAddressXDR(accountId: holder.accountId))
        // Friendbot starts an account with 10,000 XLM.
        XCTAssertEqual(balance, "100000000000")
        let contractHolderId = try Data(KeyPair.generateRandomKeyPair().publicKey.bytes).encodeContractId()
        let contractBalance = try await reader.balance(holder: try SCAddressXDR(contractId: contractHolderId))
        XCTAssertEqual(contractBalance, "0")

        await assertMissingPrivateKey("transferAndSend needs the sending account's keypair, and this SACClient is read-only; open the client with SACClient.forAsset or SACClient.forContractId") {
            _ = try await reader.transferAndSend(to: try SCAddressXDR(accountId: holder.accountId), amount: "1")
        }
        let tx = try await reader.transfer(
            from: try SCAddressXDR(accountId: holder.accountId),
            to: try SCAddressXDR(contractId: contractHolderId),
            amount: "1"
        )
        XCTAssertEqual(try tx.needsNonInvokerSigningBy(), [holder.accountId])
        try await tx.signAuthEntries(signerKeyPair: holder)
        XCTAssertEqual(try tx.needsNonInvokerSigningBy(), [])
        let refusal = "This transaction was built by a read-only client for source account \(SACClient.READ_ONLY_SOURCE_ACCOUNT_ID), which has no keypair to sign with; build it from a client opened with the submitting account's keypair"
        await assertMissingPrivateKey(refusal) { try tx.sign() }
        await assertMissingPrivateKey(refusal) { _ = try await tx.signAndSend() }
        XCTAssertNil(tx.signed)

        let asset = ChangeTrustAsset(type: AssetType.ASSET_TYPE_CREDIT_ALPHANUM4, code: "DOCS", issuer: issuer)!
        let sacOp = try InvokeHostFunctionOperation.forDeploySACWithAsset(asset: asset)
        let deployed = try await simulateSignAndSend(sacOp, keyPair: issuer)
        let assetReader = try SACClient.readOnlyForAsset(
            asset: asset,
            network: Network.testnet,
            rpcUrl: testnetRpcUrl
        )
        XCTAssertEqual(try XCTUnwrap(deployed.createdContractId).encodeContractIdHex(), assetReader.contractId)
        let trust = try await server.buildTransaction(ChangeTrustOperation(sourceAccountId: nil, asset: asset), source: holder)
        _ = try await server.signAndSend(trust, source: holder)

        let balanceWithTrustline = try await assetReader.balance(holder: try SCAddressXDR(accountId: holder.accountId))
        XCTAssertEqual(balanceWithTrustline, "0")
        try await assertBalanceFails(of: accountWithoutTrustline.accountId, reader: assetReader, code: 13)
        let missingAccountId = try KeyPair.generateRandomKeyPair().accountId
        try await assertBalanceFails(of: missingAccountId, reader: reader, code: 6)
    }

    /// docs/soroban.md, "Sending a Transfer"
    func testSendSACTransfer() async throws {
        async let fundedSender = server.fundedKeyPair()
        async let fundedReceiver = server.fundedKeyPair()
        let (sender, receiver) = try await (fundedSender, fundedReceiver)
        let client = try SACClient.forAsset(
            asset: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
            sourceAccountKeyPair: sender,
            network: Network.testnet,
            rpcUrl: testnetRpcUrl
        )

        let amount = try SACClient.toBaseUnits("12.5")
        XCTAssertEqual(amount, "125000000")
        let response = try await client.transferAndSend(
            to: try SCAddressXDR(accountId: receiver.accountId),
            amount: amount
        )
        try await server.awaitSuccess(response)
        let receiverAddress = try SCAddressXDR(accountId: receiver.accountId)
        let balanceAfterSend = try await client.balance(holder: receiverAddress)
        // 10,000 XLM of Friendbot and the 12.5 XLM.
        XCTAssertEqual(balanceAfterSend, "100125000000")

        let muxedReceiver = try MuxedAccount(accountId: receiver.accountId, id: 4242)
        let tx = try await client.transfer(
            from: try SCAddressXDR(accountId: sender.accountId),
            to: try SCAddressXDR(accountId: muxedReceiver.accountId),
            amount: "25000000" // 2.5 XLM
        )
        let muxedResponse = try await tx.signAndSend()
        try await server.awaitSuccess(muxedResponse)

        var muxedIds: [UInt64?] = []
        for encodedEvent in (muxedResponse.events?.contractEventsXdr ?? []).flatMap({ $0 }) {
            let event = try ContractEventXDR(xdr: encodedEvent)
            if case .v0(let body) = event.body, body.topics.first?.symbol == "transfer" {
                let muxedId = body.data.map?.first(where: { $0.key.symbol == "to_muxed_id" })?.val.u64
                muxedIds.append(muxedId)
            }
        }
        XCTAssertEqual(muxedIds, [4242])
        XCTAssertEqual(try eventDataMap(try transferEvent(in: muxedResponse))["amount"]?.i128String, "25000000")
        let balanceAfterMuxed = try await client.balance(holder: receiverAddress)
        XCTAssertEqual(balanceAfterMuxed, "100150000000")
    }

    /// docs/soroban.md, "Transfers Authorized by Another Account"
    func testSACTransferAuthorizedByAnotherAccount() async throws {
        async let fundedSubmitter = server.fundedKeyPair()
        async let fundedSender = server.fundedKeyPair()
        async let fundedReceiver = server.fundedKeyPair()
        let (submitter, sender, receiver) = try await (fundedSubmitter, fundedSender, fundedReceiver)
        let client = try SACClient.forAsset(
            asset: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
            sourceAccountKeyPair: submitter,
            network: Network.testnet,
            rpcUrl: testnetRpcUrl
        )

        let tx = try await client.transfer(
            from: try SCAddressXDR(accountId: sender.accountId),
            to: try SCAddressXDR(accountId: receiver.accountId),
            amount: try SACClient.toBaseUnits("10")
        )
        XCTAssertEqual(try tx.needsNonInvokerSigningBy(), [sender.accountId])
        try await tx.signAuthEntries(signerKeyPair: sender)
        let response = try await tx.signAndSend()
        try await server.awaitSuccess(response)

        // The submitter pays the fee, so 10 of the 10,000 XLM are all the sender loses.
        let senderBalance = try await client.balance(holder: try SCAddressXDR(accountId: sender.accountId))
        XCTAssertEqual(senderBalance, "99900000000")
        let receiverBalance = try await client.balance(holder: try SCAddressXDR(accountId: receiver.accountId))
        XCTAssertEqual(receiverBalance, "100100000000")
    }

    // MARK: - Authorization

    /// docs/soroban.md, "Using ContractSpec"
    /// docs/soroban.md, "Check Who Needs to Sign"
    /// docs/soroban.md, "Local Signing"
    /// docs/soroban.md, "Remote Signing"
    /// docs/soroban.md, "Direct Authorization Signing"
    func testSwapWithLocalAndRemoteSigning() async throws {
        async let fundedSubmitter = server.fundedKeyPair()
        async let fundedAlice = server.fundedKeyPair()
        async let fundedBob = server.fundedKeyPair()
        let (submitter, alice, bob) = try await (fundedSubmitter, fundedAlice, fundedBob)
        let client = try await server.deployContract("soroban_atomic_swap_contract", source: submitter)
        let tokenA = try await server.deployToken("TokenA", admin: submitter)
        let tokenB = try await server.deployToken("TokenB", admin: submitter)
        try await server.mint(1000, of: tokenA, to: alice)
        try await server.mint(5000, of: tokenB, to: bob)

        let args = try client.getContractSpec().funcArgsToXdrSCValues(name: "swap", args: [
            "a": alice.accountId,
            "b": bob.accountId,
            "token_a": tokenA.contractId,
            "token_b": tokenB.contractId,
            "amount_a": 1000,
            "min_b_for_a": 4500,
            "amount_b": 5000,
            "min_a_for_b": 950
        ])
        let tx = try await client.buildInvokeMethodTx(name: "swap", args: args)
        let neededSigners = try tx.needsNonInvokerSigningBy()
        XCTAssertEqual(neededSigners.sorted(), [alice.accountId, bob.accountId].sorted())

        try await tx.signAuthEntries(signerKeyPair: alice)
        XCTAssertEqual(try tx.needsNonInvokerSigningBy(), [bob.accountId])

        let bobPublicKey = try KeyPair(accountId: bob.accountId)
        try await tx.signAuthEntries(
            signerKeyPair: bobPublicKey,
            authorizeEntryCallback: { (entry, network) async throws in
                let base64Entry = try XCTUnwrap(entry.xdrEncoded)
                let signedBase64 = try Self.signRemotely(base64Entry, signer: bob, network: network)
                return try SorobanAuthorizationEntryXDR(fromBase64: signedBase64)
            }
        )
        XCTAssertEqual(try tx.needsNonInvokerSigningBy(), [])
        let response = try await tx.signAndSend()
        try await server.awaitSuccess(response)

        // The contract transfers the minimum amounts: 950 of token A and 4500 of token B.
        try await assertTokenBalance(of: alice, in: tokenA, equals: "50")
        try await assertTokenBalance(of: alice, in: tokenB, equals: "4500")
        try await assertTokenBalance(of: bob, in: tokenA, equals: "950")
        try await assertTokenBalance(of: bob, in: tokenB, equals: "500")
    }

    /// docs/soroban.md, "V2 Entries from Simulation"
    /// docs/soroban.md, "Delegated Authorization"
    func testV2EntriesAndDelegatedAuthorization() async throws {
        let contractId = try await Self.authContract.value.contractId
        async let fundedSource = server.fundedKeyPair()
        async let fundedTopLevel = server.fundedKeyPair()
        async let fundedDelegate = server.fundedKeyPair()
        let (sourceKeyPair, topLevelKeyPair, delegateKeyPair) = try await (fundedSource, fundedTopLevel, fundedDelegate)
        let args = [
            SCValXDR.address(try SCAddressXDR(accountId: topLevelKeyPair.accountId)),
            SCValXDR.u32(1)
        ]

        let client = try await SorobanClient.forClientOptions(options: testnetClientOptions(contractId: contractId, source: sourceKeyPair))
        let tx = try await client.buildInvokeMethodTx(name: "increment", args: args)
        let entries = try tx.getSimulationData().auth ?? []
        XCTAssertEqual(entries.map { $0.credentials.type() }, [SorobanCredentialsType.addressV2.rawValue])

        let invokeOp = try InvokeHostFunctionOperation.forInvokingContract(
            contractId: contractId,
            functionName: "increment",
            functionArguments: args
        )
        let account = try await server.getAccount(accountId: sourceKeyPair.accountId).get()
        let transaction = try Transaction(
            sourceAccount: account,
            operations: [invokeOp],
            memo: nil
        )
        let legacy = try await server.simulateTransaction(
            simulateTxRequest: SimulateTransactionRequest(transaction: transaction, useUpgradedAuth: false)
        ).get()
        XCTAssertEqual(legacy.sorobanAuth?.map { $0.credentials.type() }, [SorobanCredentialsType.address.rawValue])

        let sim = try await server.simulateTransaction(
            simulateTxRequest: SimulateTransactionRequest(transaction: transaction)
        ).get()
        let entry = try XCTUnwrap(sim.sorobanAuth?.first(where: {
            $0.credentials.addressCredentials?.address.accountId == topLevelKeyPair.accountId
        }))
        let latestLedger = try await server.getLatestLedger().get()
        var delegated = try SorobanAuthorizationEntryXDR.withDelegates(
            entry: entry,
            delegates: [
                SorobanDelegateDescriptor(address: delegateKeyPair.accountId)
            ],
            expirationLedger: latestLedger.sequence + 100
        )
        try delegated.sign(signer: topLevelKeyPair, network: Network.testnet)
        try delegated.sign(
            signer: delegateKeyPair,
            network: Network.testnet,
            forAddress: delegateKeyPair.accountId
        )
        transaction.setSorobanAuth(auth: [delegated])

        guard case .addressWithDelegates(let credentials) = delegated.credentials else {
            return XCTFail("the entry has no delegates")
        }
        XCTAssertEqual(credentials.addressCredentials.address.accountId, topLevelKeyPair.accountId)
        XCTAssertEqual(credentials.addressCredentials.signatureExpirationLedger, latestLedger.sequence + 100)
        XCTAssertEqual(credentials.delegates.map(\.address.accountId), [delegateKeyPair.accountId])
        // The network accepts the entry with the signature of the top level alone, so only this
        // check shows that the one of the delegate is right.
        try assertSignature(credentials.addressCredentials.signature, of: topLevelKeyPair, over: delegated)
        try assertSignature(try XCTUnwrap(credentials.delegates.first).signature, of: delegateKeyPair, over: delegated)
        let attachedAuth = try XCTUnwrap(transaction.operations.first as? InvokeHostFunctionOperation).auth
        XCTAssertEqual(attachedAuth.map(\.xdrEncoded), [delegated.xdrEncoded])

        let reSim = try await server.simulateTransaction(
            simulateTxRequest: SimulateTransactionRequest(transaction: transaction, authMode: "enforce")
        ).get()
        XCTAssertNil(reSim.error)
        transaction.setSorobanTransactionData(data: try XCTUnwrap(reSim.transactionData))
        transaction.addResourceFee(resourceFee: try XCTUnwrap(reSim.minResourceFee))
        transaction.setSorobanAuth(auth: [delegated])
        let response = try await server.signAndSend(transaction, source: sourceKeyPair)
        XCTAssertEqual(response.resultValue?.u32, 1)
    }

    // MARK: - Events

    /// docs/soroban.md, "Basic Event Query"
    /// docs/soroban.md, "Filtering by Contract and Topic"
    func testQueryEvents() async throws {
        let keyPair = try await server.fundedKeyPair()
        let client = try await server.deployContract("soroban_events_contract", source: keyPair)
        let contractId = client.contractId
        let response = try await client.buildInvokeMethodTx(name: "increment", args: []).signAndSend()
        let callLedger = try await server.awaitSuccess(response)

        let unfilteredResponse = await server.getEvents(startLedger: callLedger)
        switch unfilteredResponse {
        case .success(let result):
            // Events come in the order of the ledgers, and the call left one in the first ledger.
            XCTAssertEqual(result.events.first?.ledger, callLedger)
        case .failure(let error):
            throw SorobanTestError.request(error)
        }

        func events(secondTopic: String) async throws -> [EventInfo] {
            let topicFilter = TopicFilter(segmentMatchers: [
                "*", // Wildcard for first topic
                SCValXDR.symbol(secondTopic).xdrEncoded!
            ])
            let filter = EventFilter(
                type: "contract",
                contractIds: [contractId],
                topics: [topicFilter]
            )
            let eventsResponse = await server.getEvents(
                startLedger: callLedger,
                eventFilters: [filter]
            )
            switch eventsResponse {
            case .success(let result):
                return result.events
            case .failure(let error):
                throw SorobanTestError.request(error)
            }
        }

        let found = try await events(secondTopic: "increment")
        XCTAssertEqual(found.count, 1)
        let event = try XCTUnwrap(found.first)
        XCTAssertEqual(event.ledger, callLedger)
        XCTAssertEqual(event.contractId, contractId)
        XCTAssertEqual(event.type, "contract")
        XCTAssertEqual(try event.topic.map { try SCValXDR.fromXdr(base64: $0).symbol }, ["COUNTER", "increment"])
        XCTAssertEqual(event.valueXdr.u32, 1)

        let withOtherTopic = try await events(secondTopic: "transfer")
        XCTAssertTrue(withOtherTopic.isEmpty)
    }

    // MARK: - Error handling

    /// docs/soroban.md, "Method Not Found"
    /// docs/soroban.md, "Simulation Errors"
    func testMethodNotFoundAndSimulationErrors() async throws {
        let hello = try await Self.helloContract.value
        let helloClient = try await SorobanClient.forClientOptions(options: testnetClientOptions(contractId: hello.contractId, source: hello.deployer))
        do {
            _ = try await helloClient.buildInvokeMethodTx(
                name: "nonexistent",
                args: []
            )
            XCTFail("a method the contract does not have was accepted")
        } catch SorobanClientError.methodNotFound(let message) {
            XCTAssertEqual(message, "Method 'nonexistent' does not exist.")
        }

        let keyPair = try await server.fundedKeyPair()
        let client = try await server.deployContract("soroban_bindings_spec_test_contract", source: keyPair)
        do {
            _ = try await client.buildInvokeMethodTx(
                name: "u32_fail_on_even",
                args: [SCValXDR.u32(8)]
            )
            XCTFail("the contract accepted an even number")
        } catch let error as AssembledTransactionError {
            guard case .simulationFailed(let message) = error else { throw error }
            XCTAssertEqual(message, "Simulation failed with error: HostError: Error(Contract, #1)")
            XCTAssertEqual(error.reportedContractError, ReportedContractError(code: 1, provenance: .hostError, contractId: nil))
        }
    }

    // MARK: - Low-level operations

    /// docs/soroban.md, "Upload WASM"
    /// docs/soroban.md, "Create Contract with Constructor (Protocol 22+)"
    /// docs/soroban.md, "Invoke Contract (Low-Level)"
    func testLowLevelOperations() async throws {
        let helloContractId = try await Self.helloContract.value.contractId
        let keyPair = try await server.fundedKeyPair()

        let wasmData = try newContractWasm("soroban_token_contract")
        let uploadOp = try InvokeHostFunctionOperation.forUploadingContractWasm(
            contractCode: wasmData
        )
        let uploaded = try await simulateSignAndSend(uploadOp, keyPair: keyPair)
        let wasmHash = try XCTUnwrap(uploaded.wasmId)
        XCTAssertEqual(wasmHash, wasmData.sha256Hash.base16EncodedString())

        let sourceAddress = try SCAddressXDR(accountId: keyPair.accountId)
        let createOp = try InvokeHostFunctionOperation.forCreatingContractWithConstructor(
            wasmId: wasmHash,
            address: sourceAddress,
            constructorArguments: [SCValXDR.address(sourceAddress), SCValXDR.u32(8), SCValXDR.string("TestToken"), SCValXDR.string("TT")]
        )
        let created = try await simulateSignAndSend(createOp, keyPair: keyPair)
        let tokenId = try XCTUnwrap(created.createdContractId).encodeContractIdHex()
        let token = try await SorobanClient.forClientOptions(options: testnetClientOptions(contractId: tokenId, source: keyPair))
        let decimals = try await token.invokeMethod(name: "decimals", args: [])
        XCTAssertEqual(decimals.u32, 8)

        let invokeOp = try InvokeHostFunctionOperation.forInvokingContract(
            contractId: helloContractId,
            functionName: "hello",
            functionArguments: [SCValXDR.symbol("World")]
        )
        let invoked = try await simulateSignAndSend(invokeOp, keyPair: keyPair)
        XCTAssertEqual(invoked.resultValue?.vec?.map(\.symbol), ["Hello", "World"])
    }

    /// The steps that all low-level examples of the page share. The next transaction of `keyPair`
    /// can follow at once.
    private func simulateSignAndSend(_ operation: InvokeHostFunctionOperation, keyPair: KeyPair) async throws -> GetTransactionResponse {
        let account = try await server.getAccount(accountId: keyPair.accountId).get()
        let transaction = try Transaction(
            sourceAccount: account,
            operations: [operation],
            memo: nil
        )
        let sim = try await server.simulateTransaction(
            simulateTxRequest: SimulateTransactionRequest(transaction: transaction)
        ).get()
        if let error = sim.error {
            throw SorobanTestError.simulation(message: error)
        }
        transaction.setSorobanTransactionData(data: try XCTUnwrap(sim.transactionData))
        transaction.setSorobanAuth(auth: sim.sorobanAuth)
        transaction.addResourceFee(resourceFee: try XCTUnwrap(sim.minResourceFee))
        return try await server.signAndSend(transaction, source: keyPair)
    }

    // MARK: - Helpers

    /// The part of a remote signer: it gets the entry with its expiration and returns it signed.
    private static func signRemotely(_ base64Entry: String, signer: KeyPair, network: Network) throws -> String {
        var entry = try SorobanAuthorizationEntryXDR(fromBase64: base64Entry)
        try entry.sign(signer: signer, network: network)
        return try XCTUnwrap(entry.xdrEncoded)
    }

    private func assertBalanceFails(of accountId: String, reader: SACClient, code: UInt32,
                                    file: StaticString = #filePath, line: UInt = #line) async throws {
        do {
            let balance = try await reader.balance(holder: try SCAddressXDR(accountId: accountId))
            XCTFail("the contract reports the balance \(balance)", file: file, line: line)
        } catch let error as AssembledTransactionError {
            guard case .simulationFailed = error else { throw error }
            XCTAssertEqual(error.reportedContractError?.code, code, file: file, line: line)
        }
    }

    private func assertMissingPrivateKey(_ expected: String, file: StaticString = #filePath, line: UInt = #line,
                                         _ call: () async throws -> Void) async {
        do {
            try await call()
            XCTFail("the call was accepted without a private key", file: file, line: line)
        } catch AssembledTransactionError.missingPrivateKey(let message) {
            XCTAssertEqual(message, expected, file: file, line: line)
        } catch {
            XCTFail("unexpected error: \(error)", file: file, line: line)
        }
    }
}
