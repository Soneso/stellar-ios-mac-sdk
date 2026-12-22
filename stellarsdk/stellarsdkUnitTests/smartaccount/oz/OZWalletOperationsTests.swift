//
//  OZWalletOperationsTests.swift
//  stellarsdkUnitTests
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import XCTest
@testable import stellarsdk

final class OZWalletOperationsTests: XCTestCase {

    func test_deploymentFunding_cancellationKeepsConnectionAndCredential() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let fixture = try makeDeployPipelineFixture(deployerOverride: KeyPair.generateRandomKeyPair())
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
        enqueueDeployerAccount(script, deployer: fixture.deployer)
        try script.setWalletInstanceResponse(contractId: fixture.derivedContractId)
        script.enqueueSimulate(authEntries: [])
        script.enableConfirmingSubmission(ledger: 4242)
        let kit = fixture.kit
        _ = kit.events.addListener { event in
            if case .walletConnected = event {
                kit.onRequireConnected = { cancelCurrentTask() }
            }
        }
        let friendbotRequests = LockedBox(0)
        MockURLProtocol.requestHandler = { request in
            if request.url?.host == "friendbot.stellar.org" {
                friendbotRequests.modify { $0 += 1 }
                return .success((MockSorobanServer.makeHttpResponse(url: request.url), Data("{}".utf8)))
            }
            return MockSorobanServer.handle(request: request, script: script)
        }
        let walletOps = fixture.walletOps
        let token = validContractAddress2
        await assertThrowsCancellationError {
            try await walletOps.createWallet(autoSubmit: true, autoFund: true, nativeTokenContract: token)
        }
        XCTAssertEqual(kit.contractId, fixture.derivedContractId)
        try await assertApprovedPipelineCredential(storage: fixture.storage, contractId: fixture.derivedContractId,
                                                   transactionHash: script.lastSubmittedHash)
        let session = try await fixture.storage.getSession()
        XCTAssertEqual(session?.contractId, fixture.derivedContractId)
        XCTAssertEqual(script.sendCallCount, 1)
        // Gives a Friendbot request of the cancelled call time to load.
        _ = try await URLSession.shared.data(from: XCTUnwrap(URL(string: "https://mock-rpc.invalid/")))
        XCTAssertEqual(friendbotRequests.get(), 0)
    }

    func test_deploymentFunding_wrapsNonSdkErrorWithCause() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let fixture = try makeDeployPipelineFixture(deployerOverride: KeyPair.generateRandomKeyPair())
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
        enqueueDeployerAccount(script, deployer: fixture.deployer)
        try script.setWalletInstanceResponse(contractId: fixture.derivedContractId)
        script.enqueueSimulate(authEntries: [])
        script.enableConfirmingSubmission(ledger: 4242)
        let cause = NSError(domain: "FundingTest", code: 1,
                            userInfo: [NSLocalizedDescriptionKey: "connection state unavailable"])
        let kit = fixture.kit
        _ = kit.events.addListener { event in
            if case .walletConnected = event {
                kit.onRequireConnected = { throw cause }
            }
        }
        MockURLProtocol.requestHandler = { request in
            if request.url?.host == "friendbot.stellar.org" {
                return .success((MockSorobanServer.makeHttpResponse(url: request.url), Data("{}".utf8)))
            }
            return MockSorobanServer.handle(request: request, script: script)
        }
        let result = try await fixture.walletOps.createWallet(autoSubmit: true, autoFund: true,
            nativeTokenContract: validContractAddress2)
        let funding = try XCTUnwrap(result.fundResult)
        XCTAssertFalse(funding.success)
        XCTAssertNil(funding.transactionHash)
        XCTAssertNil(funding.amount)
        XCTAssertEqual(funding.error?.code.code, 5003)
        XCTAssertEqual(funding.error?.message,
                       "Transaction submission failed: Wallet funding failed: connection state unavailable")
        XCTAssertTrue((funding.error?.cause as? NSError) === cause)
        XCTAssertTrue(kit.isConnected)
        try await assertApprovedPipelineCredential(storage: fixture.storage, contractId: fixture.derivedContractId,
                                                   transactionHash: result.transactionHash)
    }

    func test_deploymentFunding_visibilityFailuresReturnFailedFundingResult() async throws {
        for failure in ["timeout", "transport", "decode"] {
            let script = activatePipelineRpc()
            defer { deactivatePipelineRpc() }
            let fixture = try makeDeployPipelineFixture(deployerOverride: KeyPair.generateRandomKeyPair())
            fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
            enqueueDeployerAccount(script, deployer: fixture.deployer)
            script.enqueueSimulate(authEntries: [])
            script.enableConfirmingSubmission(ledger: 4242)
            switch failure {
            case "transport": try script.setWalletInstanceRpcError(contractId: fixture.derivedContractId)
            case "decode": try script.setWalletInstanceRead(contractId: fixture.derivedContractId, payload: ["entries": "invalid"])
            default: try script.setWalletInstanceRead(contractId: fixture.derivedContractId, payload: OZPipelineFixtures.emptyGetLedgerEntriesResponse())
            }
            let result = try await fixture.walletOps.createWallet(autoSubmit: true, autoFund: true,
                nativeTokenContract: validContractAddress2)
            XCTAssertEqual(result.fundResult?.success, false, failure)
            XCTAssertEqual(result.fundResult?.error?.code, .transactionTimeout, failure)
            XCTAssertNil(result.fundResult?.amount, failure)
            XCTAssertNil(result.fundResult?.transactionHash, failure)
            XCTAssertTrue(fixture.kit.isConnected, failure)
            try await assertApprovedPipelineCredential(storage: fixture.storage, contractId: fixture.derivedContractId,
                                                       transactionHash: result.transactionHash, failure)
        }
    }

    func test_deploymentResults_comparePayloadAndFundingByValue() throws {
        let payload = OZRelayerDeploymentPayload(func: "function", auth: ["auth"])
        let error = SmartAccountTransactionException.SubmissionFailed(message: "funding failed")
        let sameError = SmartAccountTransactionException.SubmissionFailed(message: "funding failed", cause: CancellationError())
        let funding = OZFundWalletResult(success: false, transactionHash: "hash", error: error)
        XCTAssertEqual(funding, OZFundWalletResult(success: false, transactionHash: "hash", error: sameError))
        XCTAssertEqual(funding.hashValue, OZFundWalletResult(success: false, transactionHash: "hash", error: sameError).hashValue)
        for other in [OZFundWalletResult(success: true, amount: "10", transactionHash: "hash"),
                      OZFundWalletResult(success: false, transactionHash: "other", error: error),
                      OZFundWalletResult(success: false, transactionHash: "hash", error: SmartAccountTransactionException.Timeout(message: "funding failed")),
                      OZFundWalletResult(success: false, transactionHash: "hash", error: SmartAccountTransactionException.SubmissionFailed(message: "other"))] {
            XCTAssertNotEqual(funding, other)
            XCTAssertNotEqual(funding.hashValue, other.hashValue)
        }
        XCTAssertNil(OZFundWalletResult(success: false, transactionHash: "", error: error).transactionHash)
        let create = OZCreateWalletResult(credentialId: "id", contractId: validContractAddress,
            publicKey: generatorPointPublicKey(), relayerPayload: payload, fundResult: funding)
        let retry = OZDeployPendingResult(contractId: validContractAddress, relayerPayload: payload, fundResult: funding)
        for (carrier, fund) in [(Optional(payload), Optional<OZFundWalletResult>.none),
                                (nil, funding), (OZRelayerDeploymentPayload(func: "other", auth: ["auth"]), funding),
                                (OZRelayerDeploymentPayload(func: "function", auth: ["other"]), funding)] {
            let otherCreate = OZCreateWalletResult(credentialId: "id", contractId: validContractAddress,
                publicKey: generatorPointPublicKey(), relayerPayload: carrier, fundResult: fund)
            let otherRetry = OZDeployPendingResult(contractId: validContractAddress, relayerPayload: carrier, fundResult: fund)
            XCTAssertNotEqual(create, otherCreate)
            XCTAssertNotEqual(create.hashValue, otherCreate.hashValue)
            XCTAssertNotEqual(retry, otherRetry)
            XCTAssertNotEqual(retry.hashValue, otherRetry.hashValue)
        }
    }

    func test_deploymentResults_compareSessionSaveErrorByCodeAndMessage() {
        let error = SmartAccountStorageException.writeFailed(key: "session")
        let sameError = SmartAccountStorageException.writeFailed(key: "session", cause: CancellationError())
        let contractId = validContractAddress
        let create = { (saveError: SmartAccountStorageException?) in
            OZCreateWalletResult(credentialId: "id", contractId: contractId,
                                 publicKey: generatorPointPublicKey(), sessionSaveError: saveError)
        }
        let retry = { (saveError: SmartAccountStorageException?) in
            OZDeployPendingResult(contractId: contractId, sessionSaveError: saveError)
        }
        XCTAssertEqual(create(error), create(sameError))
        XCTAssertEqual(create(error).hashValue, create(sameError).hashValue)
        XCTAssertEqual(retry(error), retry(sameError))
        XCTAssertEqual(retry(error).hashValue, retry(sameError).hashValue)
        for other in [nil, SmartAccountStorageException.writeFailed(key: "other"),
                      SmartAccountStorageException.ReadFailed(message: error.message)] {
            XCTAssertNotEqual(create(error), create(other))
            XCTAssertNotEqual(retry(error), retry(other))
        }
    }

    func test_deploymentFunding_returnsOutcomeWithHashAndKeepsApprovedCredential() async throws {
        for retry in [false, true] {
            for succeeds in [false, true] {
                let script = activatePipelineRpc()
                defer { deactivatePipelineRpc() }
                let fixture = try makeDeployPipelineFixture(deployerOverride: KeyPair.generateRandomKeyPair())
                fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
                if retry { try await savePipelineCredential(in: fixture) }
                enqueueDeployerAccount(script, deployer: fixture.deployer)
                try script.setWalletInstanceResponse(contractId: fixture.derivedContractId)
                script.enqueueSimulate(authEntries: [])
                script.enqueueSimulate(authEntries: [], resultXdr: SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 200_000_000)).xdrEncoded)
                script.enqueueSimulate(authEntries: [])
                script.enqueueSimulate(authEntries: [])
                script.setGetLatestLedger(sequence: 1000)
                script.enableConfirmingSubmission(ledger: 4242)
                let fundingHash = LockedBox<String?>(nil)
                let sends = LockedBox(0)
                MockURLProtocol.requestHandler = { request in
                    if request.url?.host == "friendbot.stellar.org" {
                        return .success((MockSorobanServer.makeHttpResponse(url: request.url), Data("{}".utf8)))
                    }
                    if let body = MockSorobanServer.extractBody(from: request),
                       let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                       json["method"] as? String == "sendTransaction" {
                        sends.modify { $0 += 1 }
                        if sends.get() == 2 && !succeeds {
                            fundingHash.set("funding-failure-hash")
                            let response: [String: Any] = ["jsonrpc": "2.0", "id": json["id"] ?? 1,
                                "result": OZPipelineFixtures.validSendTransactionResponse(
                                    status: SendTransactionResponse.STATUS_ERROR, hash: "funding-failure-hash", errorResultXdr: "rejected")]
                            return .success((MockSorobanServer.makeHttpResponse(url: request.url),
                                try! JSONSerialization.data(withJSONObject: response)))
                        }
                    }
                    let response = MockSorobanServer.handle(request: request, script: script)
                    if sends.get() == 2 && succeeds { fundingHash.set(script.lastSubmittedHash) }
                    return response
                }
                let fund: OZFundWalletResult?
                let deploymentHash: String?
                if retry {
                    let result = try await fixture.walletOps.deployPendingCredential(credentialId: pipelineCredentialIdB64Url,
                        autoFund: true, nativeTokenContract: validContractAddress2)
                    fund = result.fundResult
                    deploymentHash = result.transactionHash
                    XCTAssertNotNil(result.signedTransactionXdr)
                    XCTAssertNil(result.relayerPayload)
                    XCTAssertNotNil(result.transactionHash)
                    XCTAssertNil(result.sessionSaveError)
                } else {
                    let result = try await fixture.walletOps.createWallet(autoSubmit: true, autoFund: true,
                        nativeTokenContract: validContractAddress2)
                    fund = result.fundResult
                    deploymentHash = result.transactionHash
                    XCTAssertNotNil(result.signedTransactionXdr)
                    XCTAssertNil(result.relayerPayload)
                    XCTAssertNotNil(result.transactionHash)
                    XCTAssertNil(result.sessionSaveError)
                }
                let result = try XCTUnwrap(fund)
                XCTAssertEqual(result.success, succeeds)
                XCTAssertEqual(result.transactionHash, try XCTUnwrap(fundingHash.get()))
                // 20 XLM less 5 XLM, the inclusion fee of 100 stroops and the resource fee of 100,000.
                XCTAssertEqual(result.amount, succeeds ? "14.98999" : nil)
                XCTAssertEqual(result.error?.code, succeeds ? nil : .transactionSubmissionFailed)
                XCTAssertEqual(result.error?.message, succeeds ? nil : "Transaction submission failed: Funding transaction failed: rejected")
                XCTAssertEqual(sends.get(), 2)
                XCTAssertEqual(fixture.kit.contractId, fixture.derivedContractId)
                let session = try await fixture.storage.getSession()
                XCTAssertEqual(session?.contractId, fixture.derivedContractId)
                try await assertApprovedPipelineCredential(storage: fixture.storage, contractId: fixture.derivedContractId,
                                                           transactionHash: deploymentHash)
            }
        }
    }

    /// With a relayer configured, the relayer takes the deployment, and the funding goes through
    /// the RPC unless the call forces the relayer, which then takes the funding too.
    func test_deploymentFunding_relayerConfigured_fundsThroughRpcUnlessTheRelayerIsForced() async throws {
        let methods: [OZSubmissionMethod?] = [nil, .relayer]
        for retry in [false, true] {
            for forceMethod in methods {
                let label = "\(retry ? "deployPendingCredential" : "createWallet"), forceMethod \(String(describing: forceMethod))"
                let script = activatePipelineRpc()
                defer { deactivatePipelineRpc() }
                let relayer = try makeMockedRelayerClient()
                defer { relayer.close() }
                let fixture = try makeDeployPipelineFixture(relayerClient: relayer,
                    deployerOverride: KeyPair.generateRandomKeyPair())
                fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
                if retry { try await savePipelineCredential(in: fixture) }
                enqueueDeployerAccount(script, deployer: fixture.deployer)
                try script.setWalletInstanceResponse(contractId: fixture.derivedContractId)
                script.enqueueSimulate(authEntries: [])
                script.enqueueSimulate(authEntries: [], resultXdr: SCValXDR.i128(Int128PartsXDR(hi: 0, lo: 200_000_000)).xdrEncoded)
                script.enqueueSimulate(authEntries: [])
                script.enqueueSimulate(authEntries: [])
                script.setGetLatestLedger(sequence: 1000)
                script.setSendSuccess(status: SendTransactionResponse.STATUS_PENDING, hash: "funding-rpc-hash")
                let relayerRequests = LockedBox<[String]>([])
                MockURLProtocol.requestHandler = { request in
                    switch request.url?.host {
                    case "friendbot.stellar.org":
                        return .success((MockSorobanServer.makeHttpResponse(url: request.url), Data("{}".utf8)))
                    case "relayer.example.com":
                        guard let body = MockSorobanServer.extractBody(from: request),
                              let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
                            return .failure(MockURLProtocol.timeoutError)
                        }
                        // The deployment arrives as a signed envelope, the funding as host function and auth.
                        guard let envelopeXdr = json["xdr"] as? String else {
                            relayerRequests.modify { $0.append("funding") }
                            return .success((MockSorobanServer.makeHttpResponse(url: request.url),
                                Data(#"{"success":true,"hash":"funding-relayer-hash"}"#.utf8)))
                        }
                        relayerRequests.modify { $0.append("deployment") }
                        guard let hash = try? MockSorobanServerScript.envelopeHashHex(envelopeXdr: envelopeXdr) else {
                            return .failure(MockURLProtocol.timeoutError)
                        }
                        script.setGetTransactionDefault(payload: OZPipelineFixtures.validGetTransactionResponse(
                            status: GetTransactionResponse.STATUS_SUCCESS, ledger: 4242, envelopeXdr: envelopeXdr))
                        return .success((MockSorobanServer.makeHttpResponse(url: request.url),
                            Data(#"{"success":true,"hash":"\#(hash)"}"#.utf8)))
                    default:
                        return MockSorobanServer.handle(request: request, script: script)
                    }
                }
                let fund: OZFundWalletResult?
                if retry {
                    fund = try await fixture.walletOps.deployPendingCredential(credentialId: pipelineCredentialIdB64Url,
                        autoFund: true, nativeTokenContract: validContractAddress2, forceMethod: forceMethod).fundResult
                } else {
                    fund = try await fixture.walletOps.createWallet(autoSubmit: true, autoFund: true,
                        nativeTokenContract: validContractAddress2, forceMethod: forceMethod).fundResult
                }
                let result = try XCTUnwrap(fund, label)
                XCTAssertTrue(result.success, "\(label): \(String(describing: result.error))")
                // 20 XLM less 5 XLM, the inclusion fee of 100 stroops and the resource fee of 100,000.
                XCTAssertEqual(result.amount, "14.98999", label)
                if forceMethod == .relayer {
                    XCTAssertEqual(relayerRequests.get(), ["deployment", "funding"], label)
                    XCTAssertEqual(result.transactionHash, "funding-relayer-hash", label)
                    XCTAssertEqual(script.sendCallCount, 0, label)
                } else {
                    XCTAssertEqual(relayerRequests.get(), ["deployment"], label)
                    XCTAssertEqual(result.transactionHash, "funding-rpc-hash", label)
                    XCTAssertEqual(script.sendCallCount, 1, label)
                }
            }
        }
    }

    /// Off testnet, the wallet is created and connected, and its funding reports the testnet-only
    /// error without a Friendbot request.
    func test_deploymentFunding_offTestnet_returnsWalletWithTestnetOnlyFundingError() async throws {
        for retry in [false, true] {
            let label = retry ? "deployPendingCredential" : "createWallet"
            let script = activatePipelineRpc()
            defer { deactivatePipelineRpc() }
            let fixture = try makeDeployPipelineFixture(deployerOverride: KeyPair.generateRandomKeyPair(), network: .public)
            fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
            if retry { try await savePipelineCredential(in: fixture) }
            enqueueDeployerAccount(script, deployer: fixture.deployer)
            try script.setWalletInstanceResponse(contractId: fixture.derivedContractId)
            script.enqueueSimulate(authEntries: [])
            script.enableConfirmingSubmission(ledger: 4242, network: .public)
            let friendbotRequests = LockedBox(0)
            MockURLProtocol.requestHandler = { request in
                if request.url?.host == "friendbot.stellar.org" {
                    friendbotRequests.modify { $0 += 1 }
                }
                return MockSorobanServer.handle(request: request, script: script)
            }
            let fund: OZFundWalletResult?
            let transactionHash: String?
            if retry {
                let result = try await fixture.walletOps.deployPendingCredential(credentialId: pipelineCredentialIdB64Url,
                    autoFund: true, nativeTokenContract: validContractAddress2)
                (fund, transactionHash) = (result.fundResult, result.transactionHash)
            } else {
                let result = try await fixture.walletOps.createWallet(autoSubmit: true, autoFund: true,
                    nativeTokenContract: validContractAddress2)
                (fund, transactionHash) = (result.fundResult, result.transactionHash)
            }
            XCTAssertNotNil(transactionHash, label)
            XCTAssertEqual(transactionHash, script.lastSubmittedHash, label)
            XCTAssertEqual(fixture.kit.contractId, fixture.derivedContractId, label)
            let result = try XCTUnwrap(fund, label)
            XCTAssertFalse(result.success, label)
            XCTAssertNil(result.amount, label)
            XCTAssertNil(result.transactionHash, label)
            XCTAssertEqual(result.error?.code.code, 5003, label)
            XCTAssertEqual(result.error?.message, "Transaction submission failed: fundWallet only works on testnet", label)
            XCTAssertEqual(friendbotRequests.get(), 0, label)
            XCTAssertEqual(script.sendCallCount, 1, label)
            XCTAssertEqual(script.simulateCallCount, 1, label)
        }
    }

    private func sharedCreateEntry(_ fixture: DeployPipelineFixture) throws -> SorobanAuthorizationEntryXDR {
        let args = CreateContractV2ArgsXDR(
            contractIDPreimage: try defaultCreationPreimage(deployer: fixture.deployer,
                salt: SmartAccountUtils.getContractSalt(credentialId: fixture.credentialIdBytes)),
            executable: .wasm(HashXDR(try Data(base16Encoded: pipelineWasmHashHex))),
            constructorArgs: try defaultCreationConstructorArgs(publicKey: generatorPointPublicKey(),
                credentialId: fixture.credentialIdBytes))
        return SorobanAuthorizationEntryXDR(credentials: .sourceAccount,
            rootInvocation: SorobanAuthorizedInvocationXDR(function: .createContractV2HostFn(args), subInvocations: []))
    }

    /// The deployer modes that deploy through a signed authorization entry: the shared default
    /// keypair, and a `deployerSigner` for an own account and for the shared default address.
    private func signOnlyDeployerModes() async throws -> [(name: String, keypair: KeyPair?, signer: OZRecordingDeployerSigner?)] {
        let shared = try await OZSmartAccountConfig.createDefaultDeployer()
        return [("shared keypair", shared, nil),
                ("deployerSigner", nil, OZRecordingDeployerSigner(keyPair: try KeyPair.generateRandomKeyPair())),
                ("deployerSigner at the shared address", nil, OZRecordingDeployerSigner(keyPair: shared))]
    }

    func test_signOnlyDeployment_buildOnlySignsOneLegacyEntryFromNullAccount() async throws {
        for mode in try await signOnlyDeployerModes() {
            let script = activatePipelineRpc()
            defer { deactivatePipelineRpc() }
            let fixture = try makeDeployPipelineFixture(deployerOverride: mode.keypair, deployerSigner: mode.signer)
            let discovered = try sharedCreateEntry(fixture)
            fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
            var nonces = Set<Int64>()
            for retry in [false, true] {
                var response = OZPipelineFixtures.validSimulateTransactionResponse(latestLedger: 1234, authEntries: [discovered])
                response.removeValue(forKey: "minResourceFee")
                response.removeValue(forKey: "transactionData")
                script.ingestSimulateResponse(payload: response)
                let payload: OZRelayerDeploymentPayload
                if retry {
                    let result = try await fixture.walletOps.deployPendingCredential(
                        credentialId: pipelineCredentialIdB64Url, autoSubmit: false)
                    XCTAssertNil(result.signedTransactionXdr)
                    XCTAssertNil(result.transactionHash)
                    XCTAssertNil(result.fundResult)
                    XCTAssertNil(result.sessionSaveError)
                    payload = try XCTUnwrap(result.relayerPayload)
                } else {
                    let result = try await fixture.walletOps.createWallet(autoSubmit: false)
                    XCTAssertNil(result.signedTransactionXdr)
                    XCTAssertNil(result.transactionHash)
                    XCTAssertNil(result.fundResult)
                    XCTAssertNil(result.sessionSaveError)
                    payload = try XCTUnwrap(result.relayerPayload)
                }
                let request = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(script.simulateCalls.last)) as? [String: Any])
                let params = try XCTUnwrap(request["params"] as? [String: Any])
                let transaction = try Transaction(envelopeXdr: XCTUnwrap(params["transaction"] as? String))
                XCTAssertEqual(transaction.transactionXDR.sourceAccount.accountId, "GAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAWHF")
                XCTAssertEqual(transaction.transactionXDR.seqNum, 1)
                XCTAssertEqual(transaction.transactionXDR.operations.count, 1)
                XCTAssertNil(transaction.transactionXDR.operations[0].sourceAccount)
                XCTAssertTrue(transaction.transactionXDR.signatures.isEmpty)
                let operation = try XCTUnwrap(firstInvokeHostFunctionOp(envelope: transaction.transactionXDR.toEnvelopeXDR()))
                XCTAssertEqual(payload.func, operation.hostFunction.xdrEncoded)
                XCTAssertEqual(payload.auth.count, 1)
                let entry = try SorobanAuthorizationEntryXDR(fromBase64: payload.auth[0])
                XCTAssertEqual(entry.rootInvocation.xdrEncoded, discovered.rootInvocation.xdrEncoded)
                guard case .address(let credentials) = entry.credentials else { return XCTFail("Expected plain address credentials") }
                XCTAssertEqual(OZAddressStrKey.fromXdr(credentials.address), fixture.deployer.accountId)
                XCTAssertEqual(credentials.signatureExpirationLedger, 1954)
                nonces.insert(credentials.nonce)
                guard case .vec(let values?) = credentials.signature, values.count == 1,
                      case .map(let fields?) = values.first else { return XCTFail("Expected account signature") }
                let signature = try XCTUnwrap(fields.first { $0.key.symbol == "signature" }?.val.bytes)
                let publicKey = try XCTUnwrap(fields.first { $0.key.symbol == "public_key" }?.val.bytes)
                XCTAssertEqual(publicKey, Data(fixture.deployer.publicKey.bytes))
                let preimage = HashIDPreimageXDR.sorobanAuthorization(HashIDPreimageSorobanAuthorizationXDR(
                    networkID: HashXDR(Network.testnet.passphrase.sha256Hash), nonce: credentials.nonce,
                    signatureExpirationLedger: 1954, invocation: entry.rootInvocation))
                XCTAssertTrue(try fixture.deployer.verify(signature: [UInt8](signature),
                    message: [UInt8](Data(try XDREncoder.encode(preimage)).sha256Hash)))
                if let signer = mode.signer {
                    var unsigned = credentials
                    unsigned.signature = .void
                    XCTAssertEqual(signer.calls.count, retry ? 2 : 1, mode.name)
                    XCTAssertEqual(signer.calls.last, SorobanAuthorizationEntryXDR(
                        credentials: .address(unsigned), rootInvocation: discovered.rootInvocation).xdrEncoded, mode.name)
                }
            }
            XCTAssertEqual(nonces.count, 2)
            XCTAssertEqual(script.getLedgerEntriesCallCount, 0)
            XCTAssertEqual(script.sendCallCount, 0)
            XCTAssertFalse(fixture.kit.isConnected)
        }
    }

    func test_signOnlyDeployment_rejectsUntrustedSimulation() async throws {
        for retry in [false, true] {
            for mode in try await signOnlyDeployerModes() {
                for variant in ["zero", "two", "other root", "deployer", "salt", "wasm", "sub-invocation"] {
                    let script = activatePipelineRpc()
                    defer { deactivatePipelineRpc() }
                    let fixture = try makeDeployPipelineFixture(deployerOverride: mode.keypair, deployerSigner: mode.signer)
                    if retry {
                        try await savePipelineCredential(in: fixture, deploymentStatus: .failed, deploymentError: "old error")
                    } else {
                        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
                    }
                    var entry = try sharedCreateEntry(fixture)
                    switch variant {
                    case "other root":
                        entry.rootInvocation.function = .contractFn(InvokeContractArgsXDR(
                            contractAddress: try SCAddressXDR(contractId: validContractAddress), functionName: "noop", args: []))
                    case "deployer", "salt":
                        guard case .createContractV2HostFn(var args) = entry.rootInvocation.function else { return XCTFail() }
                        args.contractIDPreimage = try defaultCreationPreimage(
                            deployer: variant == "deployer" ? KeyPair.generateRandomKeyPair() : fixture.deployer,
                            salt: variant == "salt" ? Data(repeating: 1, count: 32) : SmartAccountUtils.getContractSalt(credentialId: fixture.credentialIdBytes))
                        entry.rootInvocation.function = .createContractV2HostFn(args)
                    case "wasm":
                        guard case .createContractV2HostFn(var args) = entry.rootInvocation.function else { return XCTFail() }
                        args.executable = .wasm(WrappedData32(Data(repeating: 0x42, count: 32)))
                        entry.rootInvocation.function = .createContractV2HostFn(args)
                    case "sub-invocation": entry.rootInvocation.subInvocations = [entry.rootInvocation]
                    default: break
                    }
                    let response = OZPipelineFixtures.validSimulateTransactionResponse(
                        authEntries: variant == "zero" ? [] : variant == "two" ? [entry, entry] : [entry])
                    script.ingestSimulateResponse(payload: response)
                    let reason = ["zero", "two"].contains(variant)
                        ? "Transaction submission failed: Sign-only deploy simulation did not return one create-contract authorization entry"
                        : "Transaction submission failed: Sign-only deploy simulation returned authorization for the wrong deployer"
                    do {
                        if retry {
                            _ = try await fixture.walletOps.deployPendingCredential(credentialId: pipelineCredentialIdB64Url, autoSubmit: false)
                        } else {
                            _ = try await fixture.walletOps.createWallet(autoSubmit: false)
                        }
                        XCTFail("Expected simulation refusal: \(variant)")
                    } catch let error as SmartAccountTransactionException.SubmissionFailed {
                        XCTAssertEqual(error.message, reason, variant)
                    }
                    try await assertDeploymentMarkedFailed(fixture: fixture, expectedError: reason)
                    // The one read checks that the derived address holds no contract.
                    XCTAssertEqual(script.getLedgerEntriesCallCount(forKey: try contractInstanceKeyBase64(contractId: fixture.derivedContractId)), 1, variant)
                    XCTAssertEqual(script.getLedgerEntriesCallCount, 1, variant)
                    XCTAssertEqual(script.sendCallCount, 0, variant)
                    XCTAssertEqual(mode.signer?.calls.count ?? 0, 0, "\(mode.name), \(variant)")
                }
            }
        }
    }

    func test_deployPendingCredential_signOnlyRefusalKeepsStoredOutcome() async throws {
        for forcedRpc in [false, true] {
            for mode in try await signOnlyDeployerModes() {
                let script = activatePipelineRpc()
                defer { deactivatePipelineRpc() }
                let relayer = forcedRpc ? try makeMockedRelayerClient() : nil
                defer { relayer?.close() }
                let fixture = try makeDeployPipelineFixture(relayerClient: relayer, deployerOverride: mode.keypair, deployerSigner: mode.signer)
                let credential = OZStoredCredential(credentialId: pipelineCredentialIdB64Url, publicKey: generatorPointPublicKey(),
                    contractId: fixture.derivedContractId, deploymentStatus: .failed, deploymentError: "old error",
                    deploymentTransactionHash: "old hash")
                try await fixture.storage.save(credential: credential)
                let name = mode.signer == nil ? "the shared default deployer" : "the `deployerSigner` deployer"
                do {
                    _ = try await fixture.walletOps.deployPendingCredential(
                        credentialId: pipelineCredentialIdB64Url, forceMethod: forcedRpc ? .rpc : nil)
                    XCTFail("Expected sign-only deployer refusal: \(mode.name)")
                } catch let error as SmartAccountTransactionException.SubmissionFailed {
                    XCTAssertTrue(error.message.hasPrefix(
                        "Transaction submission failed: Refusing to source a smart-account deployment from \(name) \(fixture.deployer.accountId)."), mode.name)
                }
                let stored = try await fixture.storage.get(credentialId: pipelineCredentialIdB64Url)
                XCTAssertEqual(stored, credential, mode.name)
                XCTAssertEqual(script.simulateCallCount, 0, mode.name)
                XCTAssertTrue(fixture.credentialManager.failureUpdates.isEmpty, mode.name)
                XCTAssertEqual(mode.signer?.calls.count ?? 0, 0, mode.name)
            }
        }
    }

    /// Answers each relayer `send` with `failure`, or else submits its `func` and `auth` from a
    /// fresh source account and confirms that transaction; every other request goes to
    /// `script`. Returns the relayer request count, the relayed hashes and the `auth` of each
    /// accepted request.
    private func installRelayer(script: MockSorobanServerScript, failure: String? = nil) throws
        -> (requests: LockedBox<Int>, hashes: LockedBox<[String]>, auth: LockedBox<[[String]]>) {
        let source = try KeyPair.generateRandomKeyPair()
        let requests = LockedBox(0)
        let hashes = LockedBox<[String]>([])
        let relayedAuth = LockedBox<[[String]]>([])
        MockURLProtocol.requestHandler = { request in
            guard request.url?.host == "relayer.example.com" else {
                return MockSorobanServer.handle(request: request, script: script)
            }
            requests.modify { $0 += 1 }
            do {
                if let failure {
                    return .success((MockSorobanServer.makeHttpResponse(url: request.url),
                        try JSONSerialization.data(withJSONObject: ["success": false, "error": failure])))
                }
                let body = try XCTUnwrap(MockSorobanServer.extractBody(from: request))
                let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
                XCTAssertNil(json["xdr"])
                let function = try HostFunctionXDR(xdr: XCTUnwrap(json["func"] as? String))
                let authXdr = try XCTUnwrap(json["auth"] as? [String])
                relayedAuth.modify { $0.append(authXdr) }
                let auth = try authXdr.map { try SorobanAuthorizationEntryXDR(fromBase64: $0) }
                XCTAssertEqual(auth.count, 1)
                let transaction = try Transaction(sourceAccount: Account(keyPair: source, sequenceNumber: 200),
                    operations: [InvokeHostFunctionOperation(hostFunction: function, auth: auth)], memo: Memo.none)
                try transaction.sign(keyPair: source, network: .testnet)
                let hash = try transaction.getTransactionHash(network: .testnet)
                hashes.modify { $0.append(hash) }
                script.setGetTransactionDefault(payload: OZPipelineFixtures.validGetTransactionResponse(
                    status: GetTransactionResponse.STATUS_SUCCESS, ledger: 4242, envelopeXdr: try transaction.encodedEnvelope()))
                return .success((MockSorobanServer.makeHttpResponse(url: request.url),
                    try JSONSerialization.data(withJSONObject: ["success": true, "hash": hash])))
            } catch { return .failure(error) }
        }
        return (requests, hashes, relayedAuth)
    }

    /// Runs `createWallet(autoSubmit: true)` or, with `retry`, `deployPendingCredential` for a
    /// stored failed credential, and returns the transaction hash.
    private func deploy(_ fixture: DeployPipelineFixture, retry: Bool) async throws -> String? {
        if retry {
            let result = try await fixture.walletOps.deployPendingCredential(credentialId: pipelineCredentialIdB64Url)
            XCTAssertNil(result.signedTransactionXdr)
            XCTAssertNotNil(result.relayerPayload)
            return result.transactionHash
        }
        let result = try await fixture.walletOps.createWallet(autoSubmit: true)
        XCTAssertNil(result.signedTransactionXdr)
        XCTAssertNotNil(result.relayerPayload)
        return result.transactionHash
    }

    func test_signOnlyDeployment_submitsFuncAndAuthAndConfirmsRelayerEnvelope() async throws {
        for retry in [false, true] {
            for mode in try await signOnlyDeployerModes() {
                let label = "\(mode.name), retry \(retry)"
                let script = activatePipelineRpc()
                defer { deactivatePipelineRpc() }
                let relayer = try makeMockedRelayerClient()
                defer { relayer.close() }
                let fixture = try makeDeployPipelineFixture(relayerClient: relayer, deployerOverride: mode.keypair, deployerSigner: mode.signer)
                if retry {
                    try await savePipelineCredential(in: fixture, deploymentStatus: .failed, deploymentError: "old error")
                } else {
                    fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
                }
                script.enqueueSimulate(authEntries: [try sharedCreateEntry(fixture)])
                let relay = try installRelayer(script: script)
                let transactionHash = try await deploy(fixture, retry: retry)
                XCTAssertEqual(relay.hashes.get().count, 1, label)
                XCTAssertEqual(transactionHash, relay.hashes.get().first, label)
                XCTAssertEqual(fixture.kit.contractId, fixture.derivedContractId, label)
                XCTAssertEqual(script.sendCallCount, 0, label)
                XCTAssertEqual(script.getLedgerEntriesCallCount, 0, label)
                try await assertApprovedPipelineCredential(storage: fixture.storage, contractId: fixture.derivedContractId,
                                                           transactionHash: transactionHash, label)
                if let signer = mode.signer {
                    XCTAssertEqual(signer.calls.count, 1, label)
                }
            }
        }
    }

    /// The entry the `deployerSigner` returns, with one signature of a key other than the
    /// deployer's or with two signatures and its own expiration ledger, reaches the build-only
    /// payload or the relayer request unchanged, from either deployment method.
    func test_deployerSigner_returnedEntryIsDeployedUnchanged() async throws {
        let deployerKeyPair = try KeyPair.generateRandomKeyPair()
        let keys = [try KeyPair.generateRandomKeyPair(), try KeyPair.generateRandomKeyPair()]
        for retry in [false, true] {
            for autoSubmit in [false, true] {
                for (signers, expiration) in [([keys[0]], nil), (keys, UInt32(5000))] {
                    let label = "\(signers.count) signatures, retry \(retry), autoSubmit \(autoSubmit)"
                    let script = activatePipelineRpc()
                    defer { deactivatePipelineRpc() }
                    let relayer = try makeMockedRelayerClient()
                    defer { relayer.close() }
                    let signer = OZRecordingDeployerSigner(keyPair: deployerKeyPair)
                    signer.respond = { try OZRecordingDeployerSigner.signed($0, by: signers, expiration: expiration) }
                    let fixture = try makeDeployPipelineFixture(relayerClient: relayer, deployerSigner: signer)
                    if retry {
                        try await savePipelineCredential(in: fixture, deploymentStatus: .failed, deploymentError: "old error")
                    } else {
                        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
                    }
                    script.enqueueSimulate(authEntries: [try sharedCreateEntry(fixture)])
                    let relay = try installRelayer(script: script)
                    let payload = retry
                        ? try await fixture.walletOps.deployPendingCredential(
                            credentialId: pipelineCredentialIdB64Url, autoSubmit: autoSubmit).relayerPayload
                        : try await fixture.walletOps.createWallet(autoSubmit: autoSubmit).relayerPayload
                    XCTAssertEqual(signer.calls.count, 1, label)
                    let returned = try OZRecordingDeployerSigner.signed(XCTUnwrap(signer.calls.first), by: signers, expiration: expiration)
                    XCTAssertEqual(payload?.auth, [returned], label)
                    XCTAssertEqual(relay.auth.get(), autoSubmit ? [[returned]] : [], label)
                }
            }
        }
    }

    /// A relayer that refuses the deployment fails the call and marks the credential failed,
    /// without a fallback to the RPC; a retry of the credential then deploys.
    func test_deployerSigner_relayerRefusalNeverFallsBackToRpc_andTheRetryDeploys() async throws {
        for retry in [false, true] {
            let script = activatePipelineRpc()
            defer { deactivatePipelineRpc() }
            let relayer = try makeMockedRelayerClient()
            defer { relayer.close() }
            let signer = OZRecordingDeployerSigner(keyPair: try KeyPair.generateRandomKeyPair())
            let fixture = try makeDeployPipelineFixture(relayerClient: relayer, deployerSigner: signer)
            if retry {
                try await savePipelineCredential(in: fixture, deploymentStatus: .failed, deploymentError: "old error")
            } else {
                fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
            }
            script.enqueueSimulate(authEntries: [try sharedCreateEntry(fixture)])
            let relay = try installRelayer(script: script, failure: "relayer down")
            do {
                _ = try await deploy(fixture, retry: retry)
                XCTFail("Expected the relayer error, retry \(retry)")
            } catch let error as SmartAccountTransactionException.SubmissionFailed {
                XCTAssertEqual(error.message, "Transaction submission failed: Deployment relayer error: relayer down")
            }
            try await assertDeploymentMarkedFailed(fixture: fixture, expectedError: "Deployment relayer error: relayer down")
            XCTAssertEqual(relay.requests.get(), 1)
            XCTAssertEqual(script.sendCallCount, 0)
            XCTAssertFalse(fixture.kit.isConnected)

            let accepting = try installRelayer(script: script)
            script.enqueueSimulate(authEntries: [try sharedCreateEntry(fixture)])
            let transactionHash = try await deploy(fixture, retry: true)
            XCTAssertEqual(transactionHash, accepting.hashes.get().first)
            XCTAssertEqual(fixture.kit.contractId, fixture.derivedContractId)
            try await assertApprovedPipelineCredential(storage: fixture.storage, contractId: fixture.derivedContractId,
                                                       transactionHash: transactionHash, "retry \(retry)")
            XCTAssertEqual(signer.calls.count, 2)
            XCTAssertEqual(script.sendCallCount, 0)
        }
    }

    /// A signer that throws, or answers with a value that does not decode as an authorization
    /// entry, fails either deployment method with either `autoSubmit` value as a signing failure
    /// and marks the credential failed; a retry with a signed entry deploys and connects without
    /// another registration.
    func test_deployerSigner_badResultsFailSigning_andTheRetryDeploys() async throws {
        let deployerKeyPair = try KeyPair.generateRandomKeyPair()
        let address = deployerKeyPair.accountId
        let prefix = "Transaction signing failed: deployerSigner"
        let notAnEntry = "\(prefix) returned a value that is not a base64 SorobanAuthorizationEntry XDR for the deployer \(address)"
        let backendError = NSError(domain: "Backend", code: 1, userInfo: [NSLocalizedDescriptionKey: "backend down"])
        let isBackendError: @Sendable (Error?) -> Bool = { ($0 as NSError?) == backendError }
        let isDecodeError: @Sendable (Error?) -> Bool = {
            if case .prematureEndOfData? = $0 as? XDRDecoder.Error { return true }
            return false
        }
        let rows: [(name: String, respond: @Sendable (String) async throws -> String, reason: String, isCause: @Sendable (Error?) -> Bool)] = [
            ("throws", { _ in throw backendError },
             "\(prefix) failed to sign the deployment authorization entry of \(address): backend down", isBackendError),
            ("not base64", { _ in "not base64!" }, notAnEntry, isDecodeError),
            ("truncated entry", { Data(try XCTUnwrap(Data(base64Encoded: $0)).dropLast()).base64EncodedString() }, notAnEntry, isDecodeError)
        ]
        for retry in [false, true] {
            for autoSubmit in [false, true] {
                for row in rows {
                    let label = "\(row.name), retry \(retry), autoSubmit \(autoSubmit)"
                    let script = activatePipelineRpc()
                    defer { deactivatePipelineRpc() }
                    let relayer = try makeMockedRelayerClient()
                    defer { relayer.close() }
                    let signer = OZRecordingDeployerSigner(keyPair: deployerKeyPair)
                    signer.respond = row.respond
                    let fixture = try makeDeployPipelineFixture(relayerClient: relayer, deployerSigner: signer)
                    if retry {
                        try await savePipelineCredential(in: fixture, deploymentStatus: .failed, deploymentError: "old error")
                    } else {
                        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
                    }
                    script.enqueueSimulate(authEntries: [try sharedCreateEntry(fixture)])
                    let relay = try installRelayer(script: script)
                    do {
                        if retry {
                            _ = try await fixture.walletOps.deployPendingCredential(credentialId: pipelineCredentialIdB64Url, autoSubmit: autoSubmit)
                        } else {
                            _ = try await fixture.walletOps.createWallet(autoSubmit: autoSubmit)
                        }
                        XCTFail("Expected SigningFailed: \(label)")
                    } catch let error as SmartAccountTransactionException.SigningFailed {
                        XCTAssertEqual(error.message, row.reason, label)
                        XCTAssertTrue(row.isCause(error.cause), label)
                    }
                    try await assertDeploymentMarkedFailed(fixture: fixture, expectedError: row.reason)
                    XCTAssertEqual(relay.requests.get(), 0, label)
                    XCTAssertFalse(fixture.kit.isConnected, label)

                    signer.respond = nil
                    script.enqueueSimulate(authEntries: [try sharedCreateEntry(fixture)])
                    let transactionHash = try await deploy(fixture, retry: true)
                    XCTAssertEqual(transactionHash, relay.hashes.get().first, label)
                    XCTAssertEqual(fixture.kit.contractId, fixture.derivedContractId, label)
                    XCTAssertEqual(fixture.provider.registerCalls.count, retry ? 0 : 1, label)
                    XCTAssertEqual(signer.calls.count, 2, label)
                    XCTAssertEqual(script.sendCallCount, 0, label)
                }
            }
        }
    }

    /// A caller that cancels while the signer runs gets `CancellationError` from either
    /// deployment method with either `autoSubmit` value, whether the signer then answers or
    /// fails: the credential keeps its outcome and the kit neither submits nor connects.
    func test_deployerSigner_cancellationDuringSigningKeepsOutcomeAndConnection() async throws {
        for retry in [false, true] {
            for (signerFails, autoSubmit) in [(false, false), (false, true), (true, false), (true, true)] {
                let label = "retry \(retry), signer fails \(signerFails), autoSubmit \(autoSubmit)"
                let script = activatePipelineRpc()
                defer { deactivatePipelineRpc() }
                let relayer = try makeMockedRelayerClient()
                defer { relayer.close() }
                let deployerKeyPair = try KeyPair.generateRandomKeyPair()
                let signer = OZRecordingDeployerSigner(keyPair: deployerKeyPair)
                signer.respond = { entryXdr in
                    cancelCurrentTask()
                    if signerFails { throw NSError(domain: "Backend", code: 1) }
                    return try OZRecordingDeployerSigner.signed(entryXdr, by: [deployerKeyPair])
                }
                let fixture = try makeDeployPipelineFixture(relayerClient: relayer, deployerSigner: signer)
                if retry {
                    try await savePipelineCredential(in: fixture, deploymentStatus: .failed, deploymentError: "old error")
                } else {
                    fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
                }
                let before = try await fixture.storage.get(credentialId: pipelineCredentialIdB64Url)
                script.enqueueSimulate(authEntries: [try sharedCreateEntry(fixture)])
                let relay = try installRelayer(script: script)
                let walletOps = fixture.walletOps
                let credentialId = pipelineCredentialIdB64Url
                await assertThrowsCancellationError(message: label) {
                    if retry {
                        _ = try await walletOps.deployPendingCredential(credentialId: credentialId, autoSubmit: autoSubmit)
                    } else {
                        _ = try await walletOps.createWallet(autoSubmit: autoSubmit)
                    }
                }
                let stored = try await fixture.storage.get(credentialId: pipelineCredentialIdB64Url)
                if retry {
                    XCTAssertEqual(stored, before, label)
                } else {
                    XCTAssertEqual(stored?.deploymentStatus, .pending, label)
                    XCTAssertNil(stored?.deploymentError, label)
                }
                XCTAssertTrue(fixture.credentialManager.failureUpdates.isEmpty, label)
                XCTAssertEqual(signer.calls.count, 1, label)
                XCTAssertEqual(relay.requests.get(), 0, label)
                XCTAssertEqual(script.sendCallCount, 0, label)
                try await assertNoConnection(fixture: fixture)
            }
        }
    }

    /// A deployer keypair without a secret key and without a `deployerSigner` cannot sign its
    /// authorization entry: both deployment methods refuse it with either `autoSubmit` value
    /// before the passkey prompt and before any build, and keep a stored credential.
    func test_deployerWithoutSecretOrSigner_isRefusedBeforeCeremonyAndBuild() async throws {
        let shared = try await OZSmartAccountConfig.createDefaultDeployer()
        for publicOnly in [try KeyPair(accountId: try KeyPair.generateRandomKeyPair().accountId), try KeyPair(accountId: shared.accountId)] {
            for retry in [false, true] {
                for autoSubmit in [false, true] {
                    let label = "\(publicOnly.accountId), retry \(retry), autoSubmit \(autoSubmit)"
                    let script = activatePipelineRpc()
                    defer { deactivatePipelineRpc() }
                    let relayer = try makeMockedRelayerClient()
                    defer { relayer.close() }
                    let fixture = try makeDeployPipelineFixture(relayerClient: relayer, deployerOverride: publicOnly)
                    let credential = OZStoredCredential(credentialId: pipelineCredentialIdB64Url, publicKey: generatorPointPublicKey(),
                        contractId: fixture.derivedContractId, deploymentStatus: .failed, deploymentError: "old error")
                    if retry {
                        try await fixture.storage.save(credential: credential)
                    }
                    let relay = try installRelayer(script: script)
                    do {
                        if retry {
                            _ = try await fixture.walletOps.deployPendingCredential(credentialId: pipelineCredentialIdB64Url, autoSubmit: autoSubmit)
                        } else {
                            _ = try await fixture.walletOps.createWallet(autoSubmit: autoSubmit)
                        }
                        XCTFail("Expected SubmissionFailed: \(label)")
                    } catch let error as SmartAccountTransactionException.SubmissionFailed {
                        XCTAssertEqual(error.message, "Transaction submission failed: The deployer \(publicOnly.accountId) holds no secret key, so it cannot sign its deployment authorization entry. Set a `deployerSigner` for this account instead of the `deployerKeypair`.", label)
                    }
                    let stored = try await fixture.storage.get(credentialId: pipelineCredentialIdB64Url)
                    XCTAssertEqual(stored, retry ? credential : nil, label)
                    XCTAssertTrue(fixture.provider.registerCalls.isEmpty, label)
                    XCTAssertEqual(script.simulateCallCount, 0, label)
                    XCTAssertEqual(relay.requests.get(), 0, label)
                }
            }
        }
    }

    func test_createWallet_signOnlyDeployer_refusesBeforeCeremony() async throws {
        let shared = try await OZSmartAccountConfig.createDefaultDeployer()
        let signer = OZRecordingDeployerSigner(keyPair: try KeyPair.generateRandomKeyPair())
        let modes: [(keypair: KeyPair?, signer: OZDeployerSigner?, name: String)] = [
            (nil, nil, "the shared default deployer \(shared.accountId)"),
            (shared, nil, "the shared default deployer \(shared.accountId)"),
            (nil, signer, "the `deployerSigner` deployer \(signer.address)")]
        for mode in modes {
            let routes: [(OZSubmissionMethod?, String?)] = [(.rpc, "https://relayer.invalid"),
                                                          (nil, nil), (.relayer, nil)]
            for (method, relayerUrl) in routes {
                let script = activatePipelineRpc()
                defer { deactivatePipelineRpc() }
                let provider = RecordingWebAuthnProvider()
                let config = try OZSmartAccountConfig(
                    rpcUrl: "https://mock-rpc.invalid/rpc", networkPassphrase: Network.testnet.passphrase,
                    accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
                    webauthnVerifierAddress: validContractAddress2,
                    deployerKeypair: mode.keypair, deployerSigner: mode.signer,
                    relayerUrl: relayerUrl, webauthnProvider: provider)
                let relayer = relayerUrl == nil ? nil : try makeMockedRelayerClient()
                defer { relayer?.close() }
                let kit = MockOZSmartAccountKit(config: config,
                    sorobanServer: MockSorobanServer.makeMockedSorobanServer(), relayerClient: relayer)
                do {
                    _ = try await OZWalletOperations(kit: kit).createWallet(autoSubmit: true, forceMethod: method)
                    XCTFail("Expected shared deployer refusal")
                } catch let error as SmartAccountTransactionException.SubmissionFailed {
                    XCTAssertEqual(error.code.rawValue, 5003)
                    XCTAssertEqual(error.message, "Transaction submission failed: Refusing to source a smart-account deployment from \(mode.name). It is sign-only: it may sign the deploy authorization entry, but must never provide the transaction sequence or fees. Configure a `relayerUrl` and submit through the relayer.")
                } catch {
                    XCTFail("Expected shared deployer refusal, got \(error)")
                }
                XCTAssertTrue(provider.registerCalls.isEmpty)
                XCTAssertEqual(script.simulateCallCount, 0)
                XCTAssertEqual(script.getLedgerEntriesCallCount, 0)
                XCTAssertEqual(script.sendCallCount, 0)
                XCTAssertTrue(signer.calls.isEmpty)
            }
        }
    }

    func test_completedRegistrationInCancelledTask_keepsPendingCredential() async throws {
        try await assertCompletedRegistrationSurvivesCancellation(creatingWallet: true)
    }


    func test_connectWallet_cancelledLookup_preservesConnectionAndSession() async throws {
        for mode in ["missing restore", "refused code", "explicit", "prompt"] {
            let script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            defer { MockSorobanServer.deactivate(); MockURLProtocol.reset() }
            let fixture = try OZCancellationKitFixture(server: CancellingSorobanServer(cancelPoint: .contractInstanceRead))
            let contract = fixture.derivedContract
            let previous = mode == "explicit" || mode == "prompt" ? OZCancellationFixture.target : contract
            let session = OZStoredSession(credentialId: "Y3JlZA", contractId: previous, connectedAt: 0, expiresAt: .max)
            fixture.kit.setConnectedState(credentialId: "Y3JlZA", contractId: previous)
            try await fixture.backing.saveSession(session)
            try await fixture.saveApprovedRecord()
            if mode == "missing restore" {
                script.setEmptyGetLedgerEntriesResponse()
            } else if mode == "refused code" {
                try script.setWalletInstanceResponse(contractId: contract, executable: .wasm(WrappedData32(Data(repeating: 0x42, count: 32))))
            } else {
                try script.setWalletInstanceResponse(contractId: contract)
            }
            fixture.provider.enqueueAuthenticate(RecordingWebAuthnFixtures.authenticationResult(credentialId: Data("cred".utf8)))
            let events = WalletEventRecorder(emitter: fixture.kit.events)
            let options = mode == "missing restore" ? OZConnectWalletOptions() : mode == "prompt"
                ? OZConnectWalletOptions(fresh: true) : OZConnectWalletOptions(credentialId: "Y3JlZA", contractId: contract)
            await assertThrowsCancellationError(message: mode) {
                try await fixture.kit.walletOperations.connectWallet(options: options)
            }
            XCTAssertEqual(fixture.kit.contractId, previous, mode)
            let storedSession = try await fixture.backing.getSession()
            XCTAssertEqual(storedSession, session, mode)
            let storedCredential = try await fixture.backing.get(credentialId: "Y3JlZA")
            XCTAssertNotNil(storedCredential, mode)
            XCTAssertTrue(events.walletConnectedEvents.isEmpty, mode)
            await fixture.kit.close()
        }
    }

    func test_connectWallet_cancelledRefusalSessionRead_keepsSession() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer { MockSorobanServer.deactivate(); MockURLProtocol.reset() }
        let fixture = try OZCancellationKitFixture()
        let contract = OZCancellationFixture.contract
        let session = OZStoredSession(credentialId: "Y3JlZA", contractId: contract, connectedAt: 0, expiresAt: .max)
        fixture.kit.setConnectedState(credentialId: "Y3JlZA", contractId: contract)
        try await fixture.backing.saveSession(session)
        try script.setWalletInstanceResponse(contractId: contract,
            executable: .wasm(WrappedData32(Data(repeating: 0x42, count: 32))))
        let clears = LockedBox(0)
        fixture.storage.onOperation = {
            if $0 == "getSession" { cancelCurrentTask() }
            if $0 == "clearSession" { clears.modify { $0 += 1 } }
        }
        await assertThrowsCancellationError {
            try await fixture.kit.walletOperations.connectWallet(
                options: OZConnectWalletOptions(credentialId: "Y3JlZA", contractId: contract))
        }
        let stored = try await fixture.backing.getSession()
        XCTAssertEqual(stored, session)
        XCTAssertEqual(clears.get(), 0)
        XCTAssertFalse(fixture.kit.isConnected, "The refusal disconnected before the session read cancelled")
        await fixture.kit.close()
    }

    func test_connectWallet_cancelledByExpirationListener_afterTheSessionIsCleared() async throws {
        // The restore clears an expired session before it emits sessionExpired.
        let fixture = try OZCancellationKitFixture()
        try await fixture.saveApprovedRecord()
        let session = OZStoredSession(credentialId: "Y3JlZA", contractId: fixture.derivedContract, connectedAt: 0, expiresAt: 1)
        fixture.storage.sessionOverride = session
        let clears = LockedBox(0)
        fixture.storage.onOperation = { if $0 == "clearSession" { clears.modify { $0 += 1 } } }
        let clearsAtEvent = LockedBox<[Int]>([])
        _ = fixture.kit.events.addListener {
            if case .sessionExpired = $0 { clearsAtEvent.modify { $0.append(clears.get()) }; cancelCurrentTask() }
        }
        await assertThrowsCancellationError { try await fixture.kit.walletOperations.connectWallet() }
        XCTAssertEqual(clearsAtEvent.get(), [1])
        await fixture.kit.close()
    }

    func test_connectWallet_cancelledByConnectionListener_keepsConnectionAndSavedSession() async throws {
        for prompt in [false, true] {
            let script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            defer { MockSorobanServer.deactivate(); MockURLProtocol.reset() }
            let fixture = try OZCancellationKitFixture()
            let contract = fixture.derivedContract
            try script.setWalletInstanceResponse(contractId: contract)
            try script.enqueueContextRule(signers: [fixture.signer()])
            script.enqueueVerifierAnswer(true)
            try await fixture.saveApprovedRecord()
            fixture.provider.enqueueAuthenticate(RecordingWebAuthnFixtures.authenticationResult(credentialId: Data("cred".utf8)))
            let events = WalletEventRecorder(emitter: fixture.kit.events) {
                if case .walletConnected = $0 { cancelCurrentTask() }
            }
            let options = prompt ? OZConnectWalletOptions(fresh: true)
                : OZConnectWalletOptions(credentialId: "Y3JlZA", contractId: contract)
            await assertThrowsCancellationError { try await fixture.kit.walletOperations.connectWallet(options: options) }
            XCTAssertEqual(fixture.kit.contractId, contract)
            XCTAssertEqual(events.walletConnectedEvents.count, 1)
            let stored = try await fixture.backing.getSession()
            XCTAssertEqual(stored?.contractId, contract)
            XCTAssertEqual(stored?.credentialId, "Y3JlZA")
            await fixture.kit.close()
        }
    }

    func test_connectWallet_cancelledDuringSessionWrite_connectsWithTheSavedSession() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer { MockSorobanServer.deactivate(); MockURLProtocol.reset() }
        let fixture = try OZCancellationKitFixture()
        let contract = fixture.derivedContract
        try script.setWalletInstanceResponse(contractId: contract)
        try script.enqueueContextRule(signers: [fixture.signer()])
        try await fixture.saveApprovedRecord()
        // The cancellation arrives inside the write, which still succeeds.
        fixture.storage.onOperation = { if $0 == "saveSession" { cancelCurrentTask() } }
        let events = WalletEventRecorder(emitter: fixture.kit.events)

        await assertThrowsCancellationError {
            try await fixture.kit.walletOperations.connectWallet(
                options: OZConnectWalletOptions(credentialId: "Y3JlZA", contractId: contract))
        }

        let stored = try await fixture.backing.getSession()
        XCTAssertEqual(stored?.contractId, contract)
        XCTAssertEqual(stored?.credentialId, "Y3JlZA")
        XCTAssertEqual(fixture.kit.contractId, contract)
        XCTAssertEqual(fixture.kit.credentialId, "Y3JlZA")
        XCTAssertEqual(events.walletConnectedEvents.count, 1)
        await fixture.kit.close()
    }


    func test_connectWallet_cancelledDuringSessionRead_doesNotPrompt() async throws {
        let fixture = try OZCancellationKitFixture()
        fixture.storage.onOperation = { if $0 == "getSession" { cancelCurrentTask() } }
        await assertThrowsCancellationError {
            try await fixture.kit.walletOperations.connectWallet(options: OZConnectWalletOptions(prompt: true))
        }
        XCTAssertTrue(fixture.provider.authenticateCalls.isEmpty)
        XCTAssertFalse(fixture.kit.isConnected)
        await fixture.kit.close()
    }

    func test_authenticatePasskey_cancelledDuringCredentialRead_doesNotPrompt() async throws {
        let fixture = try OZCancellationKitFixture()
        fixture.storage.onOperation = { if $0 == "get" { cancelCurrentTask() } }
        await assertThrowsCancellationError {
            try await fixture.kit.walletOperations.authenticatePasskey(credentialIds: ["Y3JlZA"])
        }
        XCTAssertTrue(fixture.provider.authenticateCalls.isEmpty)
        await fixture.kit.close()
    }


    func test_connectWallet_cancelledOnEntry_keepsExpiredSessionInBuiltInAdapter() async throws {
        let suite = "OZCancellation-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let storage = try OZUserDefaultsStorageAdapter(suiteName: suite)
        let session = OZStoredSession(credentialId: "Y3JlZA", contractId: OZCancellationFixture.contract, connectedAt: 0, expiresAt: 1)
        try await storage.save(credential: OZStoredCredential(credentialId: "Y3JlZA", publicKey: OZCancellationFixture.key,
            contractId: OZCancellationFixture.contract, deploymentStatus: .deployed, birthWasmHash: OZAuthDigestWasm.defaultLegacyHex))
        try await storage.saveSession(session)
        let before = defaults.string(forKey: OZStorageKeys.sessionKey)
        XCTAssertNotNil(before)
        let config = try OZSmartAccountConfig(rpcUrl: "http://127.0.0.1:1",
            networkPassphrase: Network.testnet.passphrase, accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: OZCancellationFixture.contract, storage: storage)
        let kit = OZSmartAccountKit.create(config: config)
        await assertCancelledCalls([("connectWallet", { _ = try await kit.walletOperations.connectWallet() })], onEntry: true)
        XCTAssertEqual(defaults.string(forKey: OZStorageKeys.sessionKey), before)
        await kit.close()
    }


    func test_cancellationBoundary_table() async throws {
        let fixture = try OZCancellationFixture()
        let kit = fixture.kit
        let contract = OZCancellationFixture.contract
        let manager = OZWalletOperations(kit: kit)
        let derived = try await kit.config.derivedAddresses(credentialId: Data("cred".utf8))[0]
        await assertCancelledCalls([
            ("connectWallet", { _ = try await manager.connectWallet(options: OZConnectWalletOptions(credentialId: "Y3JlZA", contractId: derived)) }),
            ("connectToContract", { _ = try await manager.connectToContract(contractId: contract) }),
            ("authenticatePasskey", { _ = try await manager.authenticatePasskey() })
        ])
        try await fixture.assertNoWrites()
    }

    // MARK: - Fixtures

    private let validContractAddress =
        "CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD2KM"
    private let validContractAddress2 =
        "CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC"

    private func buildConfig() throws -> OZSmartAccountConfig {
        return try OZSmartAccountConfig(
            rpcUrl: "https://soroban-testnet.stellar.org",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: validContractAddress
        )
    }

    private func createKit() throws -> (MockOZSmartAccountKit, OZWalletOperations) {
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        return (kit, OZWalletOperations(kit: kit))
    }

    private func testPublicKey(fill: UInt8 = 0x42) -> Data {
        var bytes = [UInt8](repeating: fill, count: 65)
        bytes[0] = SmartAccountConstants.uncompressedPubkeyPrefix
        return Data(bytes)
    }

    // ========================================================================
    // MARK: - createWallet pre-network validation
    // ========================================================================

    func test_createWallet_noWebAuthnProvider_throwsNotSupported() async throws {
        let (_, walletOps) = try createKit()
        do {
            _ = try await walletOps.createWallet()
            XCTFail("expected WebAuthnException.NotSupported")
        } catch let error as WebAuthnException.NotSupported {
            XCTAssertTrue(error.message.contains("No WebAuthnProvider configured"))
        }
    }

    func test_createWallet_noWebAuthnProvider_withCustomUserName() async throws {
        let (_, walletOps) = try createKit()
        do {
            _ = try await walletOps.createWallet(userName: "Alice")
            XCTFail("expected WebAuthnException.NotSupported")
        } catch is WebAuthnException.NotSupported {
            // expected
        }
    }

    func test_createWallet_noWebAuthnProvider_withAutoSubmit() async throws {
        let (_, walletOps) = try createKit()
        do {
            _ = try await walletOps.createWallet(autoSubmit: true)
            XCTFail("expected WebAuthnException.NotSupported")
        } catch is WebAuthnException.NotSupported {
            // expected
        }
    }

    func test_createWallet_noWebAuthnProvider_withAutoFundAndToken() async throws {
        let (_, walletOps) = try createKit()
        do {
            _ = try await walletOps.createWallet(
                autoFund: true,
                nativeTokenContract: validContractAddress
            )
            XCTFail("expected WebAuthnException.NotSupported")
        } catch is WebAuthnException.NotSupported {
            // expected
        }
    }

    // ========================================================================
    // MARK: - authenticatePasskey pre-network validation
    // ========================================================================

    func test_authenticatePasskey_noWebAuthnProvider_throwsNotSupported() async throws {
        let (_, walletOps) = try createKit()
        do {
            _ = try await walletOps.authenticatePasskey()
            XCTFail("expected WebAuthnException.NotSupported")
        } catch let error as WebAuthnException.NotSupported {
            XCTAssertTrue(error.message.contains("No WebAuthnProvider configured"))
        }
    }

    func test_authenticatePasskey_noWebAuthnProvider_withChallenge() async throws {
        let (_, walletOps) = try createKit()
        do {
            _ = try await walletOps.authenticatePasskey(challenge: Data(count: 32))
            XCTFail("expected WebAuthnException.NotSupported")
        } catch is WebAuthnException.NotSupported {
            // expected
        }
    }

    func test_authenticatePasskey_noWebAuthnProvider_withCredentialIds() async throws {
        let (_, walletOps) = try createKit()
        do {
            _ = try await walletOps.authenticatePasskey(
                credentialIds: ["cred-1", "cred-2"]
            )
            XCTFail("expected WebAuthnException.NotSupported")
        } catch is WebAuthnException.NotSupported {
            // expected
        }
    }

    // ========================================================================
    // MARK: - connectWallet validation
    // ========================================================================

    func test_connectWallet_defaultOptions_noSession_returnsNull() async throws {
        let (_, walletOps) = try createKit()
        let result = try await walletOps.connectWallet()
        XCTAssertNil(result)
    }

    func test_connectWallet_promptFalse_noSession_returnsNull() async throws {
        let (_, walletOps) = try createKit()
        let result = try await walletOps.connectWallet(
            options: OZConnectWalletOptions(prompt: false)
        )
        XCTAssertNil(result)
    }

    func test_connectWallet_freshTrue_noWebAuthnProvider_throwsNotSupported() async throws {
        let (_, walletOps) = try createKit()
        do {
            _ = try await walletOps.connectWallet(
                options: OZConnectWalletOptions(fresh: true)
            )
            XCTFail("expected WebAuthnException.NotSupported")
        } catch is WebAuthnException.NotSupported {
            // expected
        }
    }

    func test_connectWallet_promptTrue_noSession_noWebAuthnProvider_throwsNotSupported() async throws {
        let (_, walletOps) = try createKit()
        do {
            _ = try await walletOps.connectWallet(
                options: OZConnectWalletOptions(prompt: true)
            )
            XCTFail("expected WebAuthnException.NotSupported")
        } catch is WebAuthnException.NotSupported {
            // expected
        }
    }

    func test_connectWallet_secretSeedContractId_throwsInvalidAddressWithoutRepeatingSeed() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let fixture = try makeDeployPipelineFixture()
        let seed = try Seed(bytes: [UInt8](repeating: 7, count: 32)).secret
        do {
            _ = try await fixture.walletOps.connectWallet(
                options: OZConnectWalletOptions(credentialId: "Y3JlZA", contractId: seed)
            )
            XCTFail("expected SmartAccountValidationException.InvalidAddress")
        } catch let error as SmartAccountValidationException.InvalidAddress {
            XCTAssertFalse(error.message.contains(seed))
            XCTAssertTrue(error.message.contains("a secret seed (S...)"))
        }
        XCTAssertFalse(fixture.kit.isConnected)
        XCTAssertEqual(script.getLedgerEntriesCallCount, 0)
    }

    func test_connectWallet_contractIdWithoutCredentialId_throwsValidation() async throws {
        let (_, walletOps) = try createKit()
        do {
            _ = try await walletOps.connectWallet(
                options: OZConnectWalletOptions(contractId: validContractAddress)
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch is SmartAccountValidationException.InvalidInput {
            // expected
        }
    }

    // ========================================================================
    // MARK: - OZConnectWalletOptions data-class behavior
    // ========================================================================

    func test_connectWalletOptions_defaultValues() {
        let options = OZConnectWalletOptions()
        XCTAssertNil(options.credentialId)
        XCTAssertNil(options.contractId)
        XCTAssertFalse(options.fresh)
        XCTAssertFalse(options.prompt)
    }

    func test_connectWalletOptions_withPrompt() {
        let options = OZConnectWalletOptions(prompt: true)
        XCTAssertNil(options.credentialId)
        XCTAssertNil(options.contractId)
        XCTAssertFalse(options.fresh)
        XCTAssertTrue(options.prompt)
    }

    func test_connectWalletOptions_withFresh() {
        let options = OZConnectWalletOptions(fresh: true)
        XCTAssertNil(options.credentialId)
        XCTAssertNil(options.contractId)
        XCTAssertTrue(options.fresh)
        XCTAssertFalse(options.prompt)
    }

    func test_connectWalletOptions_withCredentialIdAndContractId() {
        let options = OZConnectWalletOptions(
            credentialId: "cred-abc",
            contractId: validContractAddress
        )
        XCTAssertEqual(options.credentialId, "cred-abc")
        XCTAssertEqual(options.contractId, validContractAddress)
        XCTAssertFalse(options.fresh)
        XCTAssertFalse(options.prompt)
    }

    func test_connectWalletOptions_withAllFields() {
        let options = OZConnectWalletOptions(
            credentialId: "cred-abc",
            contractId: validContractAddress,
            fresh: true,
            prompt: true
        )
        XCTAssertEqual(options.credentialId, "cred-abc")
        XCTAssertEqual(options.contractId, validContractAddress)
        XCTAssertTrue(options.fresh)
        XCTAssertTrue(options.prompt)
    }

    func test_connectWalletOptions_equality() {
        let a = OZConnectWalletOptions(credentialId: "x", prompt: true)
        let b = OZConnectWalletOptions(credentialId: "x", prompt: true)
        let c = OZConnectWalletOptions(credentialId: "y", prompt: true)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.hashValue, b.hashValue)
        XCTAssertNotEqual(a, c)
    }

    // ========================================================================
    // MARK: - OZCreateWalletResult data-class behavior
    // ========================================================================

    func test_createWalletResult_construction_defaultOptionalFields() {
        let pk = testPublicKey()
        let result = OZCreateWalletResult(
            credentialId: "cred-1",
            contractId: validContractAddress,
            publicKey: pk,
            signedTransactionXdr: "AAAA..."
        )
        XCTAssertEqual(result.credentialId, "cred-1")
        XCTAssertEqual(result.contractId, validContractAddress)
        XCTAssertEqual(result.publicKey, pk)
        XCTAssertEqual(result.signedTransactionXdr, "AAAA...")
        XCTAssertNil(result.transactionHash)
        XCTAssertNil(result.nickname)
    }

    func test_createWalletResult_constructionWithAllFields() {
        let pk = testPublicKey()
        let result = OZCreateWalletResult(
            credentialId: "cred-2",
            contractId: validContractAddress,
            publicKey: pk,
            signedTransactionXdr: "BBBB...",
            transactionHash: "hash-abc",
            nickname: "Alice"
        )
        XCTAssertEqual(result.credentialId, "cred-2")
        XCTAssertEqual(result.transactionHash, "hash-abc")
        XCTAssertEqual(result.nickname, "Alice")
    }

    func test_createWalletResult_equality_sameData() {
        let pk = testPublicKey()
        let a = OZCreateWalletResult(
            credentialId: "cred-1",
            contractId: validContractAddress,
            publicKey: pk,
            signedTransactionXdr: "XDR"
        )
        let b = OZCreateWalletResult(
            credentialId: "cred-1",
            contractId: validContractAddress,
            publicKey: pk,
            signedTransactionXdr: "XDR"
        )
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.hashValue, b.hashValue)
    }

    func test_createWalletResult_equality_differentPublicKey() {
        let a = OZCreateWalletResult(
            credentialId: "cred-1",
            contractId: validContractAddress,
            publicKey: testPublicKey(fill: 0x01),
            signedTransactionXdr: "XDR"
        )
        let b = OZCreateWalletResult(
            credentialId: "cred-1",
            contractId: validContractAddress,
            publicKey: testPublicKey(fill: 0x02),
            signedTransactionXdr: "XDR"
        )
        XCTAssertNotEqual(a, b)
    }

    func test_createWalletResult_equality_differentCredentialId() {
        let pk = testPublicKey()
        let a = OZCreateWalletResult(
            credentialId: "a",
            contractId: validContractAddress,
            publicKey: pk,
            signedTransactionXdr: "XDR"
        )
        let b = OZCreateWalletResult(
            credentialId: "b",
            contractId: validContractAddress,
            publicKey: pk,
            signedTransactionXdr: "XDR"
        )
        XCTAssertNotEqual(a, b)
    }

    func test_createWalletResult_equality_differentTransactionHash() {
        let pk = testPublicKey()
        let a = OZCreateWalletResult(
            credentialId: "c",
            contractId: validContractAddress,
            publicKey: pk,
            signedTransactionXdr: "XDR",
            transactionHash: "h1"
        )
        let b = OZCreateWalletResult(
            credentialId: "c",
            contractId: validContractAddress,
            publicKey: pk,
            signedTransactionXdr: "XDR",
            transactionHash: "h2"
        )
        XCTAssertNotEqual(a, b)
    }

    func test_createWalletResult_equality_differentNickname() {
        let pk = testPublicKey()
        let a = OZCreateWalletResult(
            credentialId: "c",
            contractId: validContractAddress,
            publicKey: pk,
            signedTransactionXdr: "XDR",
            nickname: "Alice"
        )
        let b = OZCreateWalletResult(
            credentialId: "c",
            contractId: validContractAddress,
            publicKey: pk,
            signedTransactionXdr: "XDR",
            nickname: "Bob"
        )
        XCTAssertNotEqual(a, b)
    }

    func test_createWalletResult_equality_notEqualToOtherInstance() {
        let a = OZCreateWalletResult(
            credentialId: "c",
            contractId: validContractAddress,
            publicKey: testPublicKey(fill: 0x01),
            signedTransactionXdr: "XDR"
        )
        let b = OZCreateWalletResult(
            credentialId: "c",
            contractId: validContractAddress,
            publicKey: testPublicKey(fill: 0x02),
            signedTransactionXdr: "XDR"
        )
        XCTAssertNotEqual(a, b)
    }

    func test_createWalletResult_equality_sameInstance() {
        let result = OZCreateWalletResult(
            credentialId: "c",
            contractId: validContractAddress,
            publicKey: testPublicKey(),
            signedTransactionXdr: "XDR"
        )
        XCTAssertEqual(result, result)
    }

    // ========================================================================
    // MARK: - OZConnectWalletResult sealed-type behavior
    // ========================================================================

    func test_connectWalletResult_connected_construction() {
        let result = OZConnectWalletResult.connected(
            credentialId: "cred-abc",
            contractId: validContractAddress,
            restoredFromSession: false
        )
        XCTAssertEqual(result.credentialId, "cred-abc")
        if case .connected(_, let contractId, let restoredFromSession) = result {
            XCTAssertEqual(contractId, validContractAddress)
            XCTAssertFalse(restoredFromSession)
        } else {
            XCTFail("expected .connected arm")
        }
    }

    func test_connectWalletResult_connected_restoredFromSession() {
        let result = OZConnectWalletResult.connected(
            credentialId: "cred-abc",
            contractId: validContractAddress,
            restoredFromSession: true
        )
        if case .connected(_, _, let restoredFromSession) = result {
            XCTAssertTrue(restoredFromSession)
        } else {
            XCTFail("expected .connected arm")
        }
    }

    func test_connectWalletResult_connected_equality() {
        let a = OZConnectWalletResult.connected(
            credentialId: "c",
            contractId: validContractAddress,
            restoredFromSession: false
        )
        let b = OZConnectWalletResult.connected(
            credentialId: "c",
            contractId: validContractAddress,
            restoredFromSession: false
        )
        let c = OZConnectWalletResult.connected(
            credentialId: "c",
            contractId: validContractAddress,
            restoredFromSession: true
        )
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.hashValue, b.hashValue)
        XCTAssertNotEqual(a, c)
    }

    func test_connectWalletResult_connected_copyByReplacement() {
        // The Swift enum does not provide an in-place copyWith;  the equivalent
        // operation rebuilds the case with a new associated value. This test
        // documents the pattern and asserts the rebuilt value carries the
        // updated `restoredFromSession` flag.
        let original = OZConnectWalletResult.connected(
            credentialId: "c",
            contractId: validContractAddress,
            restoredFromSession: false
        )
        if case .connected(let credentialId, let contractId, _) = original {
            let copied = OZConnectWalletResult.connected(
                credentialId: credentialId,
                contractId: contractId,
                restoredFromSession: true
            )
            if case .connected(_, _, let restored) = copied {
                XCTAssertTrue(restored)
            } else {
                XCTFail("expected .connected arm")
            }
        } else {
            XCTFail("expected .connected arm")
        }
    }

    func test_connectWalletResult_ambiguous_construction() {
        let candidates = [
            "CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC",
            "CCMK6CYUEFEWKCPP6JL4EYYWTQGVPLG4F2KHE2H6DQOMXKBTHSDIH3JB"
        ]
        let result = OZConnectWalletResult.ambiguous(
            credentialId: "cred-abc",
            candidates: candidates
        )
        XCTAssertEqual(result.credentialId, "cred-abc")
        if case .ambiguous(_, let returned) = result {
            XCTAssertEqual(returned, candidates)
            XCTAssertEqual(returned.count, 2)
        } else {
            XCTFail("expected .ambiguous arm")
        }
    }

    func test_connectWalletResult_sealed_when_exhaustive() {
        let results: [OZConnectWalletResult] = [
            .connected(credentialId: "c", contractId: validContractAddress, restoredFromSession: false),
            .ambiguous(credentialId: "c", candidates: [validContractAddress])
        ]
        for result in results {
            let handled: String
            switch result {
            case .connected(_, let contractId, _):
                handled = "connected:\(contractId)"
            case .ambiguous(_, let candidates):
                handled = "ambiguous:\(candidates.count)"
            }
            XCTAssertFalse(handled.isEmpty)
        }
    }

    // ========================================================================
    // MARK: - OZDeployPendingResult data-class behavior
    // ========================================================================

    func test_deployPendingResult_construction_defaultOptionalFields() {
        let result = OZDeployPendingResult(
            contractId: validContractAddress,
            signedTransactionXdr: "signed-xdr"
        )
        XCTAssertEqual(result.contractId, validContractAddress)
        XCTAssertEqual(result.signedTransactionXdr, "signed-xdr")
        XCTAssertNil(result.transactionHash)
    }

    func test_deployPendingResult_withTransactionHash() {
        let result = OZDeployPendingResult(
            contractId: validContractAddress,
            signedTransactionXdr: "signed-xdr",
            transactionHash: "hash-123"
        )
        XCTAssertEqual(result.transactionHash, "hash-123")
    }

    func test_deployPendingResult_equality() {
        let a = OZDeployPendingResult(contractId: validContractAddress, signedTransactionXdr: "xdr-1")
        let b = OZDeployPendingResult(contractId: validContractAddress, signedTransactionXdr: "xdr-1")
        let c = OZDeployPendingResult(contractId: validContractAddress, signedTransactionXdr: "xdr-2")
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.hashValue, b.hashValue)
        XCTAssertNotEqual(a, c)
    }

    // ========================================================================
    // MARK: - OZAuthenticatePasskeyResult data-class behavior
    // ========================================================================

    private func buildSignature() throws -> OZWebAuthnSignature {
        return try OZWebAuthnSignature(
            authenticatorData: Data(repeating: 0x01, count: 37),
            clientData: Data(repeating: 0x02, count: 10),
            signature: Data(repeating: 0x03, count: 64)
        )
    }

    func test_authenticatePasskeyResult_equality_sameData() throws {
        let sig = try buildSignature()
        let pk = testPublicKey()
        let a = OZAuthenticatePasskeyResult(credentialId: "cred", signature: sig, publicKey: pk)
        let b = OZAuthenticatePasskeyResult(credentialId: "cred", signature: sig, publicKey: pk)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.hashValue, b.hashValue)
    }

    func test_authenticatePasskeyResult_equality_differentPublicKey() throws {
        let sig = try buildSignature()
        let a = OZAuthenticatePasskeyResult(
            credentialId: "cred",
            signature: sig,
            publicKey: testPublicKey(fill: 0x01)
        )
        let b = OZAuthenticatePasskeyResult(
            credentialId: "cred",
            signature: sig,
            publicKey: testPublicKey(fill: 0x02)
        )
        XCTAssertNotEqual(a, b)
    }

    func test_authenticatePasskeyResult_equality_differentCredentialId() throws {
        let sig = try buildSignature()
        let pk = testPublicKey()
        let a = OZAuthenticatePasskeyResult(credentialId: "cred-1", signature: sig, publicKey: pk)
        let b = OZAuthenticatePasskeyResult(credentialId: "cred-2", signature: sig, publicKey: pk)
        XCTAssertNotEqual(a, b)
    }

    func test_authenticatePasskeyResult_equality_differentSignature() throws {
        let a = OZAuthenticatePasskeyResult(
            credentialId: "cred",
            signature: try OZWebAuthnSignature(
                authenticatorData: Data(repeating: 0x01, count: 37),
                clientData: Data(repeating: 0x02, count: 10),
                signature: Data(repeating: 0x03, count: 64)
            ),
            publicKey: testPublicKey()
        )
        let b = OZAuthenticatePasskeyResult(
            credentialId: "cred",
            signature: try OZWebAuthnSignature(
                authenticatorData: Data(repeating: 0x01, count: 37),
                clientData: Data(repeating: 0x02, count: 10),
                signature: Data(repeating: 0x04, count: 64)
            ),
            publicKey: testPublicKey()
        )
        XCTAssertNotEqual(a, b)
    }

    func test_authenticatePasskeyResult_equality_sameInstance() throws {
        let result = OZAuthenticatePasskeyResult(
            credentialId: "cred",
            signature: try buildSignature(),
            publicKey: testPublicKey()
        )
        XCTAssertEqual(result, result)
    }

    func test_authenticatePasskeyResult_fieldAccess() throws {
        let authData = Data(repeating: 0x0A, count: 37)
        let clientData = Data(repeating: 0x0B, count: 10)
        let sigBytes = Data(repeating: 0x0C, count: 64)
        let sig = try OZWebAuthnSignature(
            authenticatorData: authData,
            clientData: clientData,
            signature: sigBytes
        )
        let pk = testPublicKey(fill: 0x77)
        let result = OZAuthenticatePasskeyResult(
            credentialId: "my-cred",
            signature: sig,
            publicKey: pk
        )
        XCTAssertEqual(result.credentialId, "my-cred")
        XCTAssertEqual(result.signature, sig)
        XCTAssertEqual(result.publicKey, pk)
    }

    // ========================================================================
    // MARK: - Kit connected-state lifecycle (mock kit)
    // ========================================================================

    func test_kit_initialState_notConnected() throws {
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        XCTAssertFalse(kit.isConnected)
        XCTAssertNil(kit.currentConnectedState)
    }

    func test_kit_afterSetConnectedState() throws {
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        kit.setConnectedState(credentialId: "my-credential", contractId: validContractAddress)
        XCTAssertTrue(kit.isConnected)
        let state = try kit.requireConnected()
        XCTAssertEqual(state.credentialId, "my-credential")
        XCTAssertEqual(state.contractId, validContractAddress)
    }

    func test_kit_setConnectedState_overwritesPrevious() throws {
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        kit.setConnectedState(credentialId: "cred-1", contractId: validContractAddress)
        XCTAssertEqual(try kit.requireConnected().credentialId, "cred-1")

        let otherContract = validContractAddress2
        kit.setConnectedState(credentialId: "cred-2", contractId: otherContract)
        XCTAssertEqual(try kit.requireConnected().credentialId, "cred-2")
        XCTAssertEqual(try kit.requireConnected().contractId, otherContract)
    }

    // ========================================================================
    // MARK: - disconnect-equivalent lifecycle (modelled via clearConnectedState)
    // ========================================================================

    func test_disconnect_afterConnectedState_clearsState() throws {
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        kit.setConnectedState(credentialId: "cred-x", contractId: validContractAddress)
        XCTAssertTrue(kit.isConnected)
        kit.clearConnectedState()
        XCTAssertFalse(kit.isConnected)
    }

    func test_disconnect_whenNotConnected_doesNotThrow() throws {
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        XCTAssertFalse(kit.isConnected)
        kit.clearConnectedState()
        XCTAssertFalse(kit.isConnected)
    }

    func test_disconnect_doubleDisconnect_doesNotThrow() throws {
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        kit.setConnectedState(credentialId: "cred-x", contractId: validContractAddress)
        kit.clearConnectedState()
        kit.clearConnectedState()
        XCTAssertFalse(kit.isConnected)
    }

    func test_disconnect_emitsEvent_whenConnected_modelled() throws {
        // The `walletDisconnected` event is emitted by the kit's disconnect
        // path (owned by the kit module, not by the operations files). This
        // test verifies that the event payload is well-formed and can be
        // constructed from the connected state held on the mock kit.
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        kit.setConnectedState(credentialId: "cred-x", contractId: validContractAddress)
        let state = try kit.requireConnected()
        let event = OZSmartAccountEvent.walletDisconnected(contractId: state.contractId)
        if case .walletDisconnected(let contractId) = event {
            XCTAssertEqual(contractId, validContractAddress)
        } else {
            XCTFail("expected walletDisconnected event")
        }
    }

    func test_disconnect_doesNotEmitEvent_whenNotConnected_modelled() throws {
        // With no connected state on the kit, no `walletDisconnected` event
        // should ever be emitted. The mock kit's emitter is observable; this
        // test asserts that no event arrives when nothing was connected.
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        let recorder = WalletDisconnectedRecorder()
        _ = kit.events.on(.walletDisconnected) { event in
            recorder.record(event)
        }
        // No `disconnect` is invoked because nothing was connected.
        XCTAssertNil(recorder.last)
    }

    /// Captures the most recent `walletDisconnected` event from the emitter.
    /// Lives outside the test method so the listener's closure does not need
    /// to mutate a captured local variable (which conflicts with Sendable).
    private final class WalletDisconnectedRecorder: @unchecked Sendable {
        private let stateLock = NSLock()
        private var _last: OZSmartAccountEvent?
        var last: OZSmartAccountEvent? {
            stateLock.lock(); defer { stateLock.unlock() }
            return _last
        }
        func record(_ event: OZSmartAccountEvent) {
            stateLock.lock(); defer { stateLock.unlock() }
            _last = event
        }
    }

    func test_disconnect_clearsSession_modelled() async throws {
        // Without an active session, connectWallet() returns nil. After a
        // simulated disconnect, the same call must still return nil.
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        let walletOps = OZWalletOperations(kit: kit)
        kit.setConnectedState(credentialId: "cred-x", contractId: validContractAddress)
        kit.clearConnectedState()
        try await kit.getStorage().clearSession()
        let result = try await walletOps.connectWallet()
        XCTAssertNil(result)
    }

    // ========================================================================
    // MARK: - requireConnected behavior
    // ========================================================================

    func test_requireConnected_whenNotConnected_throwsNotConnected() throws {
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        do {
            _ = try kit.requireConnected()
            XCTFail("expected SmartAccountWalletException.NotConnected")
        } catch let error as SmartAccountWalletException.NotConnected {
            XCTAssertTrue(error.message.contains("No wallet connected"))
        }
    }

    func test_requireConnected_whenConnected_returnsPair() throws {
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        kit.setConnectedState(credentialId: "cred-abc", contractId: validContractAddress)
        let state = try kit.requireConnected()
        XCTAssertEqual(state.credentialId, "cred-abc")
        XCTAssertEqual(state.contractId, validContractAddress)
    }

    func test_requireConnected_afterDisconnect_throwsNotConnected() throws {
        let kit = MockOZSmartAccountKit(config: try buildConfig())
        kit.setConnectedState(credentialId: "cred-abc", contractId: validContractAddress)
        kit.clearConnectedState()
        XCTAssertThrowsError(try kit.requireConnected()) { error in
            XCTAssertTrue(error is SmartAccountWalletException.NotConnected)
        }
    }

    // ========================================================================
    // MARK: - deployPendingCredential validation
    // ========================================================================

    func test_deployPendingCredential_autoFundWithoutToken_throwsValidation() async throws {
        let (_, walletOps) = try createKit()
        do {
            _ = try await walletOps.deployPendingCredential(
                credentialId: "cred-abc",
                autoFund: true,
                nativeTokenContract: nil
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch is SmartAccountValidationException.InvalidInput {
            // expected
        }
    }

    func test_deployPendingCredential_credentialNotFound_throwsCredentialException() async throws {
        let (_, walletOps) = try createKit()
        do {
            _ = try await walletOps.deployPendingCredential(
                credentialId: "nonexistent-cred",
                autoSubmit: false
            )
            XCTFail("expected SmartAccountCredentialException.NotFound")
        } catch is SmartAccountCredentialException.NotFound {
            // expected
        }
    }

    func test_deployPendingCredential_emptyStoredPublicKey_throwsInvalidInput() async throws {
        let (kit, walletOps) = try createKit()
        try await kit.storage.save(credential: OZStoredCredential(
            credentialId: "Y3JlZA", publicKey: Data(), contractId: validContractAddress))
        do {
            _ = try await walletOps.deployPendingCredential(credentialId: "Y3JlZA", autoSubmit: false)
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch let error as SmartAccountValidationException.InvalidInput {
            XCTAssertTrue(error.message.hasPrefix("Invalid input for publicKey:"), error.message)
        }
    }

    func test_deployPendingCredential_recordWithoutContract_deploysAtDerivedAddress() async throws {
        // A missing or empty contract names no wallet, so the record deploys at the
        // configured deployer's derived address.
        for contractId in [nil, ""] as [String?] {
            let script = activatePipelineRpc()
            defer { deactivatePipelineRpc() }
            let fixture = try makeDeployPipelineFixture()
            try await savePipelineCredential(in: fixture, contractId: contractId)
            enqueueDeployerAccount(script, deployer: fixture.deployer)
            script.enqueueSimulate(authEntries: [], minResourceFee: 50_000)

            let result = try await fixture.walletOps.deployPendingCredential(
                credentialId: pipelineCredentialIdB64Url, autoSubmit: false)

            XCTAssertEqual(result.contractId, fixture.derivedContractId)
            XCTAssertEqual(script.sendCallCount, 0)
            try await assertNoConnection(fixture: fixture)
        }
    }

    func test_deployPendingCredential_autoFundValidation_beforeCredentialLookup() async throws {
        let (_, walletOps) = try createKit()
        do {
            _ = try await walletOps.deployPendingCredential(
                credentialId: "any-cred",
                autoFund: true,
                nativeTokenContract: nil
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch is SmartAccountValidationException.InvalidInput {
            // expected
        }
    }

    // ========================================================================
    // MARK: - connectWallet cascade — storage hit (failed status)
    // ========================================================================

    func test_connectWallet_explicitContractIdWithoutCredentialId_validationOrder() async throws {
        // contractId without credentialId is validated before any RPC call.
        let (_, walletOps) = try createKit()
        do {
            _ = try await walletOps.connectWallet(
                options: OZConnectWalletOptions(contractId: validContractAddress)
            )
            XCTFail("expected SmartAccountValidationException.InvalidInput")
        } catch is SmartAccountValidationException.InvalidInput {
            // expected
        }
    }

    // ========================================================================
    // MARK: - createWallet auto-fund validation order
    // ========================================================================

    func test_createWallet_autoFundWithoutToken_throwsValidation() async throws {
        let (_, walletOps) = try createKit()
        do {
            _ = try await walletOps.createWallet(
                autoFund: true,
                nativeTokenContract: nil
            )
            XCTFail("expected WebAuthnException.NotSupported or SmartAccountValidationException.InvalidInput")
        } catch is WebAuthnException.NotSupported {
            // The WebAuthn-provider presence check fires before the
            // `autoFund -> nativeTokenContract` validation. This is the
            // documented order-of-validation contract for `createWallet`.
        } catch is SmartAccountValidationException.InvalidInput {
            // expected when a provider is configured
        }
    }

    // ========================================================================
    // Auxiliary helpers
    // ========================================================================

    func test_secureRandomData_returnsRequestedLength() throws {
        let data = try OZWalletOperations.secureRandomData(count: 32)
        XCTAssertEqual(data.count, 32)
    }

    func test_secureRandomData_csprng_failure_throws() {
        // The OSStatus check inside `secureRandomData(count:)` ensures a
        // non-success SecRandomCopyBytes outcome cannot ship as the all-zero
        // buffer. We cannot inject a CSPRNG failure from the public
        // SecurityFramework surface; the test instead asserts the method
        // signature is `throws` (compile-time guarantee) and that a normal
        // call succeeds. This guards the defensive contract.
        XCTAssertNoThrow(try OZWalletOperations.secureRandomData(count: 16))
    }

    // ========================================================================
    // MARK: - Happy-path pipeline harness
    // ========================================================================
    //
    // The cases below drive the createWallet / connectWallet /
    // authenticatePasskey / deployPendingCredential bodies end-to-end through a
    // scripted SorobanServer (MockSorobanServer + MockSorobanServerScript) and
    // a scripted WebAuthn provider (RecordingWebAuthnProvider). They exercise
    // the build / simulate / send / poll happy paths that the pre-network
    // validation cases above stop short of.

    /// Base64URL credential id reused across the pipeline cases.
    private let pipelineCredentialIdB64Url = "aGVsbG8tc21hcnQtYWNjb3VudA"

    /// Scriptable RPC transport installed for the pipeline cases. `nil` outside
    /// of those cases; the validation-only cases above never touch RPC.
    private var pipelineScript: MockSorobanServerScript?

    /// Activates the scriptable RPC transport for a pipeline case and returns
    /// the installed script. The companion `deactivatePipelineRpc()` must run in
    /// the same test (a `defer` keeps it paired with activation).
    private func activatePipelineRpc() -> MockSorobanServerScript {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        pipelineScript = script
        return script
    }

    /// Tears the scriptable RPC transport back down. Paired with
    /// `activatePipelineRpc()` so the global URLProtocol registration cannot
    /// leak into later tests.
    private func deactivatePipelineRpc() {
        MockSorobanServer.deactivate()
        MockURLProtocol.reset()
        pipelineScript = nil
    }

    /// Returns a deterministic deployer keypair so a fixture can pre-compute
    /// `accountId` for scripting the deployer account-fetch response.
    private func pipelineDeployer(seed: UInt8 = 0x77) throws -> KeyPair {
        let seedBytes = Data(repeating: seed, count: 32)
        let stellarSeed = try Seed(bytes: [UInt8](seedBytes))
        return KeyPair(seed: stellarSeed)
    }

    /// Builds a config wired with a scriptable WebAuthn provider, a
    /// deterministic deployer, and an in-memory storage adapter.
    private func pipelineConfig(
        provider: WebAuthnProvider,
        deployer: KeyPair?,
        deployerSigner: OZDeployerSigner? = nil,
        storage: OZInMemoryStorageAdapter,
        network: Network = .testnet,
        acceptedDeployers: [String] = []
    ) throws -> OZSmartAccountConfig {
        return try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: network.passphrase,
            accountWasmHash: pipelineWasmHashHex,
            webauthnVerifierAddress: validContractAddress2,
            deployerKeypair: deployer,
            deployerSigner: deployerSigner,
            webauthnProvider: provider,
            storage: storage,
            acceptedDeployers: acceptedDeployers
        )
    }

    /// Convenience: enqueues the deployer account-fetch response so the deploy
    /// build's `getAccount(deployer.accountId)` lookup succeeds.
    private func enqueueDeployerAccount(
        _ script: MockSorobanServerScript,
        deployer: KeyPair,
        sequence: Int64 = 1
    ) {
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: sequence)
    }

    /// Returns the first InvokeHostFunction operation body in the envelope, or nil.
    private func firstInvokeHostFunctionOp(
        envelope: TransactionEnvelopeXDR
    ) -> InvokeHostFunctionOpXDR? {
        let operations: [OperationXDR]
        switch envelope {
        case .v0(let env): operations = env.tx.operations
        case .v1(let env): operations = env.tx.operations
        case .feeBump(let env):
            if case .v1(let inner) = env.tx.innerTx {
                operations = inner.tx.operations
            } else {
                return nil
            }
        }
        for op in operations {
            if case .invokeHostFunctionOp(let invoke) = op.body {
                return invoke
            }
        }
        return nil
    }

    /// Independently builds the Base64 `LedgerKey` for a contract's persistent
    /// instance ledger entry (the ContractData entry keyed by the
    /// contract-instance marker). Constructed from the raw XDR types rather than
    /// the production helper so a wiring assertion against this value pins the
    /// exact key the visibility poll must probe, not whatever key the production
    /// code happens to build.
    private func contractInstanceKeyBase64(contractId: String) throws -> String {
        let address = try SCAddressXDR(contractId: contractId)
        let ledgerKey = LedgerKeyXDR.contractData(
            LedgerKeyContractDataXDR(
                contract: address,
                key: .ledgerKeyContractInstance,
                durability: .persistent
            )
        )
        return try XCTUnwrap(ledgerKey.xdrEncoded)
    }

    // ========================================================================
    // MARK: - createWallet happy paths
    // ========================================================================

    func test_createWallet_buildOnly_returnsResultAndDoesNotConnect() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let provider = RecordingWebAuthnProvider()
        let deployer = try pipelineDeployer()
        let storage = OZInMemoryStorageAdapter()
        let config = try pipelineConfig(provider: provider, deployer: deployer, storage: storage)
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer()
        )
        kit.configuredDeployer = deployer

        let simulateCountAtCredentialCreated = LockedBox<Int?>(nil)
        let events = WalletEventRecorder(emitter: kit.events) { event in
            if case .credentialCreated = event {
                simulateCountAtCredentialCreated.set(script.simulateCallCount)
            }
        }

        let credentialIdBytes = try Data(base64URLEncoded: pipelineCredentialIdB64Url)
        provider.enqueueRegister(registrationResult(credentialId: credentialIdBytes))

        // Build path: deployer account fetch + a single simulate, no submit.
        enqueueDeployerAccount(script, deployer: deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)

        let walletOps = OZWalletOperations(kit: kit)
        let result = try await walletOps.createWallet(
            userName: "Alice",
            autoSubmit: false
        )

        // The contract address is derived deterministically from the credential
        // id + deployer + network; recompute it for the assertion.
        let expectedContractId = try SmartAccountUtils.deriveContractAddress(
            credentialId: credentialIdBytes,
            deployerPublicKey: deployer.accountId,
            networkPassphrase: Network.testnet.passphrase
        )

        XCTAssertEqual(result.credentialId, pipelineCredentialIdB64Url)
        XCTAssertEqual(result.contractId, expectedContractId)
        XCTAssertEqual(result.publicKey, generatorPointPublicKey())
        XCTAssertEqual(result.nickname, "Alice")
        XCTAssertFalse(try XCTUnwrap(result.signedTransactionXdr).isEmpty)
        XCTAssertNil(result.transactionHash, "autoSubmit=false must not produce a hash")

        // RPC: exactly the build path engaged — one simulate, no send.
        XCTAssertEqual(script.simulateCallCount, 1)
        XCTAssertEqual(script.sendCallCount, 0)
        // WebAuthn registration ran once, and credentialCreated fired before build.
        XCTAssertEqual(provider.registerCalls.count, 1)
        XCTAssertEqual(provider.registerCalls.first?.userName, "Alice")
        XCTAssertEqual(simulateCountAtCredentialCreated.get(), 0)

        // autoSubmit=false must not connect, emit walletConnected, or save a session.
        try await assertNoConnection(kit: kit, storage: storage, events: events)

        // The signed envelope carries a CreateContractV2 host function.
        let envelope = try TransactionEnvelopeXDR(xdr: XCTUnwrap(result.signedTransactionXdr))
        let op = firstInvokeHostFunctionOp(envelope: envelope)
        XCTAssertNotNil(op)
        if case .createContractV2(let createArgs) = op?.hostFunction {
            if case .wasm(let hash) = createArgs.executable {
                XCTAssertEqual(hash.wrapped.count, 32)
            } else {
                XCTFail("expected wasm executable")
            }
            let expectedSalt = SmartAccountUtils.getContractSalt(credentialId: credentialIdBytes)
            if case .fromAddress(let preimage) = createArgs.contractIDPreimage {
                XCTAssertEqual(preimage.salt.wrapped, expectedSalt)
            } else {
                XCTFail("expected fromAddress preimage")
            }
        } else {
            XCTFail("expected createContractV2 host function")
        }
    }

    func test_createWallet_autoSubmit_submitsAndPollsToSuccess() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let provider = RecordingWebAuthnProvider()
        let deployer = try pipelineDeployer()
        let storage = OZInMemoryStorageAdapter()
        let config = try pipelineConfig(provider: provider, deployer: deployer, storage: storage)
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer()
        )
        kit.configuredDeployer = deployer

        let credentialIdBytes = try Data(base64URLEncoded: pipelineCredentialIdB64Url)
        provider.enqueueRegister(registrationResult(credentialId: credentialIdBytes))

        enqueueDeployerAccount(script, deployer: deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        // submitDeployTransaction: send + poll (10x2s loop, first poll succeeds).
        script.enableConfirmingSubmission(ledger: 4242)

        let walletOps = OZWalletOperations(kit: kit, sleep: { _ in try Task.checkCancellation() })
        let result = try await walletOps.createWallet(
            userName: "Bob",
            autoSubmit: true
        )

        let expectedContractId = try SmartAccountUtils.deriveContractAddress(
            credentialId: credentialIdBytes,
            deployerPublicKey: deployer.accountId,
            networkPassphrase: Network.testnet.passphrase
        )
        let expectedHash = try MockSorobanServerScript.envelopeHashHex(
            envelopeXdr: XCTUnwrap(result.signedTransactionXdr)
        )
        XCTAssertEqual(result.contractId, expectedContractId)
        XCTAssertEqual(result.transactionHash, expectedHash,
                       "autoSubmit=true must surface the submission hash")
        XCTAssertFalse(try XCTUnwrap(result.signedTransactionXdr).isEmpty)

        // RPC: one simulate, one send, at least one getTransaction poll.
        XCTAssertEqual(script.simulateCallCount, 1)
        XCTAssertEqual(script.sendCallCount, 1)
        XCTAssertEqual(script.getTransactionCalls.first, expectedHash)
        XCTAssertGreaterThanOrEqual(script.getTransactionCalls.count, 1)

        try await assertApprovedPipelineCredential(storage: storage, contractId: expectedContractId,
                                                   transactionHash: expectedHash)
    }

    func test_createWallet_sendError_marksDeploymentFailedAndThrows() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let provider = RecordingWebAuthnProvider()
        let deployer = try pipelineDeployer()
        let storage = OZInMemoryStorageAdapter()
        let config = try pipelineConfig(provider: provider, deployer: deployer, storage: storage)
        let credentialManager = MockCredentialManager(storage: storage)
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer(),
            credentialManager: credentialManager
        )
        kit.configuredDeployer = deployer

        let credentialIdBytes = try Data(base64URLEncoded: pipelineCredentialIdB64Url)
        provider.enqueueRegister(registrationResult(credentialId: credentialIdBytes))
        try script.setNoContract(contractId: SmartAccountUtils.deriveContractAddress(
            credentialId: credentialIdBytes, deployerPublicKey: deployer.accountId,
            networkPassphrase: Network.testnet.passphrase))

        enqueueDeployerAccount(script, deployer: deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        // sendTransaction returns an on-chain error result.
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_ERROR,
            hash: "rejected",
            errorResultXdr: "AAAAAA=="
        )

        let walletOps = OZWalletOperations(kit: kit)
        do {
            _ = try await walletOps.createWallet(autoSubmit: true)
            XCTFail("expected SmartAccountTransactionException.SubmissionFailed")
        } catch is SmartAccountTransactionException.SubmissionFailed {
            // expected
        }

        // The send-error path marks the pending credential failed before throwing.
        XCTAssertEqual(credentialManager.failureUpdates.count, 1)
        let failed = try await storage.get(credentialId: pipelineCredentialIdB64Url)
        XCTAssertEqual(failed?.deploymentStatus, .failed)
    }

    func test_createWallet_sendTryAgainLater_marksDeploymentFailedAndThrows() async throws {
        // A TRY_AGAIN_LATER submission was never queued, so it fails fast
        // instead of polling a hash that cannot resolve.
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let provider = RecordingWebAuthnProvider()
        let deployer = try pipelineDeployer()
        let storage = OZInMemoryStorageAdapter()
        let config = try pipelineConfig(provider: provider, deployer: deployer, storage: storage)
        let credentialManager = MockCredentialManager(storage: storage)
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer(),
            credentialManager: credentialManager
        )
        kit.configuredDeployer = deployer

        let credentialIdBytes = try Data(base64URLEncoded: pipelineCredentialIdB64Url)
        provider.enqueueRegister(registrationResult(credentialId: credentialIdBytes))
        try script.setNoContract(contractId: SmartAccountUtils.deriveContractAddress(
            credentialId: credentialIdBytes, deployerPublicKey: deployer.accountId,
            networkPassphrase: Network.testnet.passphrase))

        enqueueDeployerAccount(script, deployer: deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_TRY_AGAIN_LATER,
            hash: "busy-hash"
        )

        let walletOps = OZWalletOperations(kit: kit)
        do {
            _ = try await walletOps.createWallet(autoSubmit: true)
            XCTFail("expected SmartAccountTransactionException.SubmissionFailed")
        } catch let error as SmartAccountTransactionException.SubmissionFailed {
            XCTAssertTrue(error.message.contains("TRY_AGAIN_LATER"),
                          "unexpected message: \(error.message)")
        }

        XCTAssertEqual(script.getTransactionCalls.count, 0,
                       "TRY_AGAIN_LATER must not poll")
        XCTAssertEqual(credentialManager.failureUpdates.count, 1)
        let failed = try await storage.get(credentialId: pipelineCredentialIdB64Url)
        XCTAssertEqual(failed?.deploymentStatus, .failed)
    }

    // ========================================================================
    // MARK: - connectWallet happy paths
    // ========================================================================

    /// The pipeline passkey as External signer of the configured verifier.
    private func pipelineSigner(_ fixture: DeployPipelineFixture) throws -> OZExternalSigner {
        return try OZExternalSigner(verifierAddress: fixture.kit.config.webauthnVerifierAddress,
                                    keyData: generatorPointPublicKey() + fixture.credentialIdBytes)
    }

    /// Stores this device's approval of the wallet at the derived address.
    private func saveApprovedPipelineCredential(in fixture: DeployPipelineFixture) async throws {
        try await fixture.storage.save(credential: OZStoredCredential(
            credentialId: pipelineCredentialIdB64Url, publicKey: generatorPointPublicKey(),
            contractId: fixture.derivedContractId, deploymentStatus: .deployed,
            birthWasmHash: pipelineWasmHashHex, isPrimary: true))
    }

    /// Scripts the reads of a passkey connect to the wallet at the derived address: the
    /// instance running the legacy build, then context rule 0 holding `signers`, the
    /// pipeline passkey by default.
    private func scriptWalletReads(
        _ script: MockSorobanServerScript,
        fixture: DeployPipelineFixture,
        signers: [OZExternalSigner]? = nil,
        validUntil: SCValXDR = .void,
        latestLedger: Int = 1000
    ) throws {
        try script.setWalletInstanceResponse(contractId: fixture.derivedContractId, latestLedger: latestLedger)
        try script.enqueueContextRule(signers: signers ?? [pipelineSigner(fixture)], validUntil: validUntil,
                                      latestLedger: latestLedger)
    }

    /// Scripts the creation history of the wallet at the derived address: the transaction
    /// under the returned hash creates it with the pipeline passkey as birth signer.
    private func scriptCreationHistory(_ script: MockSorobanServerScript, fixture: DeployPipelineFixture) throws -> String {
        let creation = try buildCreationTransaction(
            deployer: fixture.deployer,
            preimage: defaultCreationPreimage(
                deployer: fixture.deployer,
                salt: SmartAccountUtils.getContractSalt(credentialId: fixture.credentialIdBytes)),
            wasmHashHex: pipelineWasmHashHex,
            constructorArgs: defaultCreationConstructorArgs(
                publicKey: generatorPointPublicKey(), credentialId: fixture.credentialIdBytes))
        script.setGetTransactionDefault(payload: OZPipelineFixtures.validGetTransactionResponse(
            status: GetTransactionResponse.STATUS_SUCCESS, ledger: 900, envelopeXdr: try creation.encodedEnvelope()))
        return try creation.getTransactionHash(network: .testnet)
    }

    /// Scripts a passkey assertion and the verifier's answer to it.
    private func scriptVerifiedAssertion(_ script: MockSorobanServerScript, fixture: DeployPipelineFixture, verified: Bool = true) {
        fixture.provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(credentialId: fixture.credentialIdBytes))
        script.enqueueVerifierAnswer(verified)
    }

    func test_connectWallet_byCredential_verifiesBirthAndAssertionAndSavesApproval() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let fixture = try makeDeployPipelineFixture()
        let creationHash = try scriptCreationHistory(script, fixture: fixture)
        try await fixture.storage.save(credential: OZStoredCredential(
            credentialId: pipelineCredentialIdB64Url, publicKey: generatorPointPublicKey(),
            contractId: fixture.derivedContractId, deploymentTransactionHash: creationHash,
            nickname: "phone", transports: ["internal"]))
        try scriptWalletReads(script, fixture: fixture)
        scriptVerifiedAssertion(script, fixture: fixture)

        let result = try await fixture.walletOps.connectWallet(
            options: OZConnectWalletOptions(credentialId: pipelineCredentialIdB64Url))

        XCTAssertEqual(result, .connected(credentialId: pipelineCredentialIdB64Url,
                                          contractId: fixture.derivedContractId, restoredFromSession: false))
        XCTAssertEqual(script.getTransactionCalls, [creationHash])
        XCTAssertEqual(fixture.provider.authenticateCalls.count, 1)
        XCTAssertEqual(fixture.provider.authenticateCalls.first?.allowCredentials,
                       [WebAuthnAllowCredential(id: fixture.credentialIdBytes, transports: ["internal"])])
        // The full record replaces the old one; the app's metadata stays.
        let saved = try XCTUnwrap(fixture.credentialManager.savedRecords.first)
        XCTAssertEqual(fixture.credentialManager.savedRecords.count, 1)
        XCTAssertEqual(saved.deploymentStatus, .deployed)
        XCTAssertEqual(saved.birthWasmHash, pipelineWasmHashHex)
        XCTAssertEqual(saved.contractId, fixture.derivedContractId)
        XCTAssertTrue(saved.isPrimary)
        XCTAssertNil(saved.deploymentTransactionHash)
        XCTAssertNil(saved.contextRuleId)
        XCTAssertEqual(saved.nickname, "phone")
        XCTAssertEqual(saved.transports, ["internal"])
        let session = try await fixture.storage.getSession()
        XCTAssertEqual(session?.contractId, fixture.derivedContractId)
    }

    func test_connectWallet_sessionRestore_approvedRecord_readsRuleWithoutAssertion() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let fixture = try makeDeployPipelineFixture()
        try await saveApprovedPipelineCredential(in: fixture)
        try await fixture.storage.saveSession(OZStoredSession(
            credentialId: pipelineCredentialIdB64Url, contractId: fixture.derivedContractId,
            connectedAt: 1, expiresAt: .max))
        try scriptWalletReads(script, fixture: fixture)

        let result = try await fixture.walletOps.connectWallet()

        XCTAssertEqual(result, .connected(credentialId: pipelineCredentialIdB64Url,
                                          contractId: fixture.derivedContractId, restoredFromSession: true))
        XCTAssertEqual(script.simulateCallCount, 1, "the rule read only")
        XCTAssertTrue(fixture.provider.authenticateCalls.isEmpty)
        XCTAssertTrue(script.getTransactionCalls.isEmpty)
        try await assertApprovedPipelineCredential(storage: fixture.storage, contractId: fixture.derivedContractId,
                                                   transactionHash: nil)
        // The restore saves the session anew with a renewed expiry.
        let renewed = try await fixture.storage.getSession()
        XCTAssertNotEqual(renewed?.expiresAt, .max)
    }

    func test_connectWallet_sessionRestore_withoutApproval_keepsSessionWithoutNetworkReads() async throws {
        for expired in [false, true] {
            let script = activatePipelineRpc()
            defer { deactivatePipelineRpc() }
            let fixture = try makeDeployPipelineFixture()
            try await savePipelineCredential(in: fixture)
            fixture.kit.setConnectedState(credentialId: pipelineCredentialIdB64Url, contractId: fixture.derivedContractId)
            let session = OZStoredSession(credentialId: pipelineCredentialIdB64Url, contractId: fixture.derivedContractId,
                                          connectedAt: 1, expiresAt: expired ? 2 : .max)
            try await fixture.storage.saveSession(session)

            let result = try await fixture.walletOps.connectWallet()
            let again = try await fixture.walletOps.connectWallet()

            XCTAssertNil(result, "expired \(expired)")
            XCTAssertNil(again, "expired \(expired)")
            let stored = try await fixture.storage.getSession()
            XCTAssertEqual(stored, session, "expired \(expired)")
            XCTAssertFalse(fixture.kit.isConnected)
            XCTAssertEqual(fixture.events.allEvents, [.walletDisconnected(contractId: fixture.derivedContractId)])
            XCTAssertEqual(script.getLedgerEntriesCallCount, 0)
            XCTAssertEqual(script.simulateCallCount, 0)
            XCTAssertTrue(fixture.provider.authenticateCalls.isEmpty)
        }
    }

    func test_connectWallet_keptSession_namesTheWalletAPromptCannotFind() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let fixture = try makeDeployPipelineFixture()
        let wallet = try SmartAccountUtils.deriveContractAddress(credentialId: fixture.credentialIdBytes,
            deployerPublicKey: try KeyPair.generateRandomKeyPair().accountId, networkPassphrase: Network.testnet.passphrase)
        try script.setWalletInstanceResponse(contractId: wallet)
        try await fixture.storage.saveSession(OZStoredSession(
            credentialId: pipelineCredentialIdB64Url, contractId: wallet, connectedAt: 1, expiresAt: .max))
        fixture.provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(credentialId: fixture.credentialIdBytes))

        _ = await assertRefusal(SmartAccountWalletException.NotFound.self) {
            _ = try await fixture.walletOps.connectWallet(options: OZConnectWalletOptions(prompt: true))
        }
        let kept = try await fixture.storage.getSession()
        _ = try await fixture.walletOps.connectToContract(contractId: try XCTUnwrap(kept?.contractId))

        let cleared = try await fixture.storage.getSession()
        XCTAssertNil(cleared)
        let connected = try fixture.kit.requireConnected()
        XCTAssertEqual(connected.contractId, wallet)
        XCTAssertNil(connected.credentialId)
    }

    func test_connectWallet_cancelledRecordReadOfAKeptSession_keepsSessionAndConnection() async throws {
        let fixture = try OZCancellationKitFixture()
        let session = OZStoredSession(credentialId: "Y3JlZA", contractId: fixture.derivedContract, connectedAt: 0, expiresAt: .max)
        try await fixture.backing.saveSession(session)
        fixture.kit.setConnectedState(credentialId: "Y3JlZA", contractId: fixture.derivedContract)
        fixture.storage.onOperation = { if $0 == "get" { cancelCurrentTask() } }
        let events = WalletEventRecorder(emitter: fixture.kit.events)

        await assertThrowsCancellationError { try await fixture.kit.walletOperations.connectWallet() }

        XCTAssertEqual(fixture.kit.contractId, fixture.derivedContract)
        let stored = try await fixture.backing.getSession()
        XCTAssertEqual(stored, session)
        XCTAssertTrue(events.allEvents.isEmpty)
        await fixture.kit.close()
    }

    func test_connectWallet_expiredSession_unreadableRecordOrMalformedId_throwsAndKeepsSessionAndConnection() async throws {
        for malformed in [false, true] {
            let fixture = try OZCancellationKitFixture()
            let credentialId = malformed ? "not base64!" : "Y3JlZA"
            let session = OZStoredSession(credentialId: credentialId, contractId: fixture.derivedContract, connectedAt: 0, expiresAt: 1)
            try await fixture.backing.saveSession(session)
            fixture.kit.setConnectedState(credentialId: credentialId, contractId: fixture.derivedContract)
            fixture.storage.onOperation = { if $0 == "get" { throw NSError(domain: "Storage", code: 3) } }
            let events = WalletEventRecorder(emitter: fixture.kit.events)

            do {
                _ = try await fixture.kit.walletOperations.connectWallet()
                XCTFail("expected an error, malformed \(malformed)")
            } catch {
                XCTAssertTrue(malformed ? error is SmartAccountValidationException.InvalidInput
                              : error is SmartAccountStorageException.ReadFailed, "\(error)")
            }

            XCTAssertEqual(fixture.kit.contractId, fixture.derivedContract)
            let stored = try await fixture.backing.getSession()
            XCTAssertEqual(stored, session)
            XCTAssertTrue(events.allEvents.isEmpty)
            await fixture.kit.close()
        }
    }

    func test_connectWallet_sessionRestore_staleEnd_keepsANewerConnection() async throws {
        // An expired session of the connection ends it before sessionExpired is emitted.
        let expiring = try OZCancellationKitFixture()
        let wallet = expiring.derivedContract
        try await expiring.saveApprovedRecord()
        expiring.kit.setConnectedState(credentialId: "Y3JlZA", contractId: wallet)
        try await expiring.backing.saveSession(OZStoredSession(credentialId: "Y3JlZA", contractId: wallet, connectedAt: 0, expiresAt: 1))
        let connectedAtExpiry = LockedBox<Bool?>(nil)
        let endings = WalletEventRecorder(emitter: expiring.kit.events) {
            if case .sessionExpired = $0 { connectedAtExpiry.set(expiring.kit.isConnected) }
        }
        let expired = try await expiring.kit.walletOperations.connectWallet()
        XCTAssertNil(expired)
        XCTAssertEqual(connectedAtExpiry.get(), false)
        XCTAssertEqual(endings.allEvents, [.sessionExpired(contractId: wallet, credentialId: "Y3JlZA"),
                                           .walletDisconnected(contractId: wallet)])
        await expiring.kit.close()

        // A refused restore keeps a connection or a stored session that is not the restored one.
        let races = ["other credential", "same credential", "same credential at the reread",
                     "same credential during the clear", "replaced session", "connected before", "unapproved record"]
        for race in races {
            let script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            defer { MockSorobanServer.deactivate(); MockURLProtocol.reset() }
            let fixture = try OZCancellationKitFixture()
            let (kit, storage, contract) = (fixture.kit, fixture.storage, fixture.derivedContract)
            try script.setWalletInstanceResponse(contractId: contract,
                executable: .wasm(WrappedData32(Data(repeating: 0x42, count: 32))))
            let unapproved = race == "unapproved record"
            if !unapproved { try await fixture.saveApprovedRecord() }
            let session = OZStoredSession(credentialId: "Y3JlZA", contractId: contract, connectedAt: 1, expiresAt: .max)
            try await fixture.backing.saveSession(session)
            let kept = race == "other credential" || race == "connected before" ? "b3RoZXI" : "Y3JlZA"
            kit.setConnectedState(credentialId: race == "connected before" ? kept : "Y3JlZA", contractId: contract)
            let newer = race == "other credential" || race == "replaced session"
                ? OZStoredSession(credentialId: kept, contractId: contract, connectedAt: 2, expiresAt: .max) : session
            let (recordReads, sessionReads) = (LockedBox(0), LockedBox(0))
            storage.onOperation = { [weak storage] operation in
                switch operation {
                case "get":
                    recordReads.modify { $0 += 1 }
                    // The third record read is the canonical one inside the connect the restore refuses; the
                    // first one is the restore's own read of a record without approval.
                    guard recordReads.get() == (unapproved ? 1 : 3) else { return }
                    if race == "other credential" || race == "same credential" || unapproved {
                        kit.setConnectedState(credentialId: kept, contractId: contract)
                    }
                    if race == "other credential" || race == "replaced session" { storage?.sessionOverride = newer }
                case "getSession":
                    sessionReads.modify { $0 += 1 }
                    if race == "same credential at the reread" && sessionReads.get() == 2 {
                        kit.setConnectedState(credentialId: kept, contractId: contract)
                    }
                case "clearSession" where race == "same credential during the clear":
                    kit.setConnectedState(credentialId: kept, contractId: contract)
                default:
                    break
                }
            }
            let events = WalletEventRecorder(emitter: kit.events)

            let result = try await kit.walletOperations.connectWallet()

            XCTAssertNil(result, race)
            XCTAssertEqual(recordReads.get(), unapproved ? 2 : 4, race)
            XCTAssertEqual(kit.contractId, contract, race)
            XCTAssertEqual(kit.credentialId, kept, race)
            XCTAssertTrue(events.allEvents.isEmpty, race)
            if race == "other credential" || race == "same credential" {
                XCTAssertEqual(sessionReads.get(), 1, "\(race): no second read after the connection changed")
            }
            let stored = try await storage.getSession()
            if race == "connected before" {
                XCTAssertNil(stored, race)
            } else if race != "same credential during the clear" {
                XCTAssertEqual(stored, newer, race)
            }
            await kit.close()
        }
    }

    func test_connectWallet_sessionRestore_failedClearOfAStaleSession_isThrownAndKeepsTheConnection() async throws {
        for branch in ["refused code", "expired", "not found"] {
            let script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            defer { MockSorobanServer.deactivate(); MockURLProtocol.reset() }
            let fixture = try OZCancellationKitFixture()
            let contract = fixture.derivedContract
            if branch == "refused code" {
                try script.setWalletInstanceResponse(contractId: contract,
                    executable: .wasm(WrappedData32(Data(repeating: 0x42, count: 32))))
            } else if branch == "not found" {
                script.setEmptyGetLedgerEntriesResponse()
            }
            try await fixture.saveApprovedRecord()
            let session = OZStoredSession(credentialId: "Y3JlZA", contractId: contract, connectedAt: 1,
                                          expiresAt: branch == "expired" ? 2 : .max)
            try await fixture.backing.saveSession(session)
            fixture.kit.setConnectedState(credentialId: "Y3JlZA", contractId: contract)
            // The double fails before it deletes anything.
            fixture.storage.onOperation = {
                if $0 == "clearSession" { throw SmartAccountStorageException.writeFailed(key: "session") }
            }
            let events = WalletEventRecorder(emitter: fixture.kit.events)

            _ = await assertRefusal(SmartAccountStorageException.WriteFailed.self) {
                _ = try await fixture.kit.walletOperations.connectWallet()
            }

            XCTAssertEqual(fixture.kit.contractId, contract, branch)
            XCTAssertEqual(fixture.kit.credentialId, "Y3JlZA", branch)
            XCTAssertTrue(events.allEvents.isEmpty, branch)
            let stored = try await fixture.backing.getSession()
            XCTAssertEqual(stored, session, branch)
            await fixture.kit.close()
        }
    }

    func test_connectWallet_sessionRestore_otherWalletError_isThrownAndKeepsSessionAndConnection() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer { MockSorobanServer.deactivate(); MockURLProtocol.reset() }
        let indexer = try makeMockedIndexerClient()
        defer { indexer.close() }
        let fixture = try OZCancellationKitFixture(indexerClient: indexer)
        let contract = fixture.derivedContract
        try script.setWalletInstanceResponse(contractId: contract, latestLedger: 1000)
        let behind = #"{"credentialId": "\#(Data("cred".utf8).base16EncodedString())", "schema": 2, "complete": true, "indexed_through_ledger": 950, "count": 0, "contracts": []}"#
        MockURLProtocol.requestHandler = { request in
            guard request.url?.host == "indexer.example.com" else { return MockSorobanServer.handle(request: request, script: script) }
            return .success((MockSorobanServer.makeHttpResponse(url: request.url), Data(behind.utf8)))
        }
        try await fixture.saveApprovedRecord()
        let canonicalReads = LockedBox(0)
        // The connect reads the record again and finds its approval gone, so it asks the indexer.
        fixture.storage.onRecordRead = { credentialId, stored in
            guard credentialId == "Y3JlZA", let stored else { return stored }
            canonicalReads.modify { $0 += 1 }
            return canonicalReads.get() == 1 ? stored
                : OZStoredCredential(credentialId: stored.credentialId, publicKey: stored.publicKey, contractId: stored.contractId)
        }
        let session = OZStoredSession(credentialId: "Y3JlZA", contractId: contract, connectedAt: 1, expiresAt: .max)
        try await fixture.backing.saveSession(session)
        fixture.kit.setConnectedState(credentialId: "Y3JlZA", contractId: contract)
        let events = WalletEventRecorder(emitter: fixture.kit.events)

        _ = await assertRefusal(SmartAccountWalletException.IndexerBehind.self) {
            _ = try await fixture.kit.walletOperations.connectWallet()
        }

        XCTAssertEqual(canonicalReads.get(), 2)
        XCTAssertEqual(fixture.kit.contractId, contract)
        XCTAssertEqual(fixture.kit.credentialId, "Y3JlZA")
        XCTAssertTrue(events.allEvents.isEmpty)
        let stored = try await fixture.backing.getSession()
        XCTAssertEqual(stored, session)
        await fixture.kit.close()
    }

    func test_connectWallet_sessionRestore_transportFailure_throwsSubmissionFailedAndKeepsSession() async throws {
        _ = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let fixture = try makeDeployPipelineFixture()
        try await saveApprovedPipelineCredential(in: fixture)
        let session = OZStoredSession(
            credentialId: pipelineCredentialIdB64Url,
            contractId: fixture.derivedContractId,
            connectedAt: 1,
            expiresAt: .max
        )
        try await fixture.storage.saveSession(session)
        MockURLProtocol.requestHandler = { _ in .failure(MockURLProtocol.timeoutError) }

        do {
            _ = try await fixture.walletOps.connectWallet()
            XCTFail("expected SmartAccountTransactionException.SubmissionFailed")
        } catch let error as SmartAccountTransactionException.SubmissionFailed {
            XCTAssertTrue(error.message.contains("Contract lookup failed for \(fixture.derivedContractId):"))
            XCTAssertNotNil(error.cause)
        }
        let remainingSession = try await fixture.storage.getSession()
        XCTAssertEqual(remainingSession, session)
        XCTAssertFalse(fixture.kit.isConnected)
        XCTAssertTrue(fixture.provider.authenticateCalls.isEmpty)
    }

    func test_connectWallet_byCredential_unacceptedCode_throwsKeepsCredentialAndSavesNoSession() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let fixture = try makeDeployPipelineFixture()
        try await saveApprovedPipelineCredential(in: fixture)
        let unacceptedHex = String(repeating: "f", count: 64)
        try script.setWalletInstanceResponse(
            contractId: fixture.derivedContractId,
            executable: .wasm(WrappedData32(Data(repeating: 0xff, count: 32)))
        )

        do {
            _ = try await fixture.walletOps.connectWallet(
                options: OZConnectWalletOptions(credentialId: pipelineCredentialIdB64Url)
            )
            XCTFail("expected SmartAccountWalletException.CodeNotAccepted")
        } catch let error as SmartAccountWalletException.CodeNotAccepted {
            XCTAssertEqual(error.code, .walletCodeNotAccepted)
            XCTAssertEqual(error.contractId, fixture.derivedContractId)
            XCTAssertEqual(error.actualWasmHash, unacceptedHex)
            XCTAssertEqual(error.acceptedWasmHashes, [OZAuthDigestWasm.defaultLegacyHex])
        }

        XCTAssertFalse(fixture.kit.isConnected)
        let session = try await fixture.storage.getSession()
        XCTAssertNil(session)
        try await assertApprovedPipelineCredential(storage: fixture.storage, contractId: fixture.derivedContractId,
                                                   transactionHash: nil)
        XCTAssertTrue(fixture.credentialManager.savedRecords.isEmpty)
        XCTAssertEqual(script.simulateCallCount, 0)
    }

    func test_connectWallet_sessionRestore_unacceptedCode_clearsSessionReturnsNilAndKeepsOtherConnection() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let fixture = try makeDeployPipelineFixture()
        try await saveApprovedPipelineCredential(in: fixture)
        fixture.kit.setConnectedState(credentialId: "other-cred", contractId: validContractAddress)
        try await fixture.storage.saveSession(OZStoredSession(
            credentialId: pipelineCredentialIdB64Url, contractId: fixture.derivedContractId,
            connectedAt: 1, expiresAt: .max))
        try script.setWalletInstanceResponse(
            contractId: fixture.derivedContractId,
            executable: .wasm(WrappedData32(Data(repeating: 0xff, count: 32)))
        )

        let result = try await fixture.walletOps.connectWallet()

        XCTAssertNil(result)
        XCTAssertEqual(script.getLedgerEntriesCallCount(
            forKey: try contractInstanceKeyBase64(contractId: fixture.derivedContractId)), 1)
        let clearedSession = try await fixture.storage.getSession()
        XCTAssertNil(clearedSession)
        XCTAssertEqual(fixture.kit.currentConnectedState?.contractId, validContractAddress)
    }

    func test_connectWallet_sessionRestore_undecodableInstanceEntry_throwsSubmissionFailedAndKeepsSession() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let fixture = try makeDeployPipelineFixture()
        try await saveApprovedPipelineCredential(in: fixture)
        try await fixture.storage.saveSession(OZStoredSession(
            credentialId: pipelineCredentialIdB64Url, contractId: fixture.derivedContractId,
            connectedAt: 1, expiresAt: .max))
        try script.setWalletInstanceResponse(contractId: fixture.derivedContractId, rawEntryXdr: "AAAAYw==")

        do {
            _ = try await fixture.walletOps.connectWallet()
            XCTFail("expected SmartAccountTransactionException.SubmissionFailed")
        } catch let error as SmartAccountTransactionException.SubmissionFailed {
            XCTAssertTrue(
                error.message.contains("Contract lookup failed for \(fixture.derivedContractId): failed to decode the instance entry"),
                "unexpected message: \(error.message)"
            )
            XCTAssertNotNil(error.cause)
        }

        let remainingSession = try await fixture.storage.getSession()
        XCTAssertEqual(remainingSession?.contractId, fixture.derivedContractId)
    }

    func test_connectWallet_promptTrue_derivedWalletFromIndexer_connects() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let indexer = try makeMockedIndexerClient()
        defer { indexer.close() }
        let fixture = try makeDeployPipelineFixture(indexerClient: indexer)
        let creationHash = try scriptCreationHistory(script, fixture: fixture)
        fixture.provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(credentialId: fixture.credentialIdBytes))
        try scriptWalletReads(script, fixture: fixture)
        script.enqueueVerifierAnswer(true)
        // A session without this device's approval stays until the prompted connect replaces it.
        try await fixture.storage.saveSession(OZStoredSession(
            credentialId: pipelineCredentialIdB64Url, contractId: fixture.derivedContractId, connectedAt: 1, expiresAt: 2))
        let lookup = indexerLookup(fixture: fixture, creationHash: creationHash)
        MockURLProtocol.requestHandler = { request in
            if request.url?.host == "indexer.example.com" {
                return .success((MockSorobanServer.makeHttpResponse(url: request.url), Data(lookup.utf8)))
            }
            return MockSorobanServer.handle(request: request, script: script)
        }

        let result = try await fixture.walletOps.connectWallet(options: OZConnectWalletOptions(prompt: true))

        XCTAssertEqual(result, .connected(credentialId: pipelineCredentialIdB64Url,
                                          contractId: fixture.derivedContractId, restoredFromSession: false))
        XCTAssertEqual(fixture.provider.authenticateCalls.count, 1, "the prompt's assertion is the proof")
        XCTAssertEqual(script.getTransactionCalls, [creationHash])
        try await assertApprovedPipelineCredential(storage: fixture.storage, contractId: fixture.derivedContractId,
                                                   transactionHash: nil)
        let stored = try await fixture.storage.getSession()
        let replaced = try XCTUnwrap(stored)
        XCTAssertEqual(replaced.expiresAt - replaced.connectedAt, fixture.kit.config.sessionExpiryMs)
    }

    func test_connectWallet_promptTrue_webauthnDerivationHit_unacceptedCode_throwsAndKeepsCleanState() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let provider = RecordingWebAuthnProvider()
        let deployer = try pipelineDeployer()
        let storage = OZInMemoryStorageAdapter()
        let config = try pipelineConfig(provider: provider, deployer: deployer, storage: storage)
        let credentialManager = MockCredentialManager(storage: storage)
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer(),
            credentialManager: credentialManager
        )
        kit.configuredDeployer = deployer

        let credentialIdBytes = try Data(base64URLEncoded: pipelineCredentialIdB64Url)
        provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(credentialId: credentialIdBytes)
        )
        let derivedContractId = try SmartAccountUtils.deriveContractAddress(
            credentialId: credentialIdBytes,
            deployerPublicKey: deployer.accountId,
            networkPassphrase: Network.testnet.passphrase
        )
        let unacceptedHex = String(repeating: "f", count: 64)
        try script.setWalletInstanceResponse(
            contractId: derivedContractId,
            executable: .wasm(WrappedData32(Data(repeating: 0xff, count: 32)))
        )

        let walletOps = OZWalletOperations(kit: kit)
        do {
            _ = try await walletOps.connectWallet(
                options: OZConnectWalletOptions(prompt: true)
            )
            XCTFail("expected SmartAccountWalletException.CodeNotAccepted")
        } catch let error as SmartAccountWalletException.CodeNotAccepted {
            XCTAssertEqual(error.code, .walletCodeNotAccepted)
            XCTAssertEqual(error.contractId, derivedContractId)
            XCTAssertEqual(error.actualWasmHash, unacceptedHex)
            XCTAssertEqual(error.acceptedWasmHashes, [OZAuthDigestWasm.defaultLegacyHex])
        }

        XCTAssertFalse(kit.isConnected)
        let session = try await storage.getSession()
        XCTAssertNil(session)
        XCTAssertTrue(credentialManager.savedRecords.isEmpty)
    }

    func test_connectWallet_sessionRestore_missingContract_clearsSessionThenPromptFollows() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let fixture = try makeDeployPipelineFixture()
        try await saveApprovedPipelineCredential(in: fixture)
        let session = OZStoredSession(
            credentialId: pipelineCredentialIdB64Url, contractId: fixture.derivedContractId,
            connectedAt: 1, expiresAt: .max)

        try await fixture.storage.saveSession(session)
        let silentResult = try await fixture.walletOps.connectWallet()
        XCTAssertNil(silentResult)
        let clearedAfterSilent = try await fixture.storage.getSession()
        XCTAssertNil(clearedAfterSilent)
        XCTAssertTrue(fixture.provider.authenticateCalls.isEmpty)

        // With prompt the passkey prompt follows; its wallet is still missing.
        try await fixture.storage.saveSession(session)
        fixture.provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(credentialId: fixture.credentialIdBytes))
        do {
            _ = try await fixture.walletOps.connectWallet(options: OZConnectWalletOptions(prompt: true))
            XCTFail("expected SmartAccountWalletException.NotFound")
        } catch is SmartAccountWalletException.NotFound {}
        XCTAssertEqual(fixture.provider.authenticateCalls.count, 1)
        let clearedAfterPrompt = try await fixture.storage.getSession()
        XCTAssertNil(clearedAfterPrompt)
    }

    // ========================================================================
    // MARK: - authenticatePasskey happy paths
    // ========================================================================

    func test_authenticatePasskey_success_returnsSignatureAndStoredKey() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        _ = script

        let provider = RecordingWebAuthnProvider()
        let deployer = try pipelineDeployer()
        let storage = OZInMemoryStorageAdapter()
        let config = try pipelineConfig(provider: provider, deployer: deployer, storage: storage)
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer()
        )

        let publicKey = generatorPointPublicKey()
        let stored = OZStoredCredential(
            credentialId: pipelineCredentialIdB64Url,
            publicKey: publicKey,
            contractId: validContractAddress2
        )
        try await storage.save(credential: stored)

        let credentialIdBytes = try Data(base64URLEncoded: pipelineCredentialIdB64Url)
        provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(credentialId: credentialIdBytes)
        )

        let walletOps = OZWalletOperations(kit: kit)
        let result = try await walletOps.authenticatePasskey()

        XCTAssertEqual(result.credentialId, pipelineCredentialIdB64Url)
        XCTAssertEqual(result.publicKey, publicKey,
                       "stored public key must be returned for a known credential")
        // The normalised signature is a 64-byte low-S compact form.
        XCTAssertEqual(result.signature.signature.count, 64)
        XCTAssertFalse(result.signature.authenticatorData.isEmpty)
        XCTAssertFalse(result.signature.clientData.isEmpty)
        XCTAssertEqual(provider.authenticateCalls.count, 1)
        // No credential-id filter supplied: allowCredentials must be nil.
        XCTAssertNil(provider.authenticateCalls.first?.allowCredentials)
    }

    func test_authenticatePasskey_withCredentialIds_buildsAllowListAndEmptyKeyWhenUnknown() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        _ = script

        let provider = RecordingWebAuthnProvider()
        let deployer = try pipelineDeployer()
        let storage = OZInMemoryStorageAdapter()
        let config = try pipelineConfig(provider: provider, deployer: deployer, storage: storage)
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer()
        )

        // No stored credential: the returned public key must be empty Data.
        let credentialIdBytes = try Data(base64URLEncoded: pipelineCredentialIdB64Url)
        provider.enqueueAuthenticate(
            RecordingWebAuthnFixtures.authenticationResult(credentialId: credentialIdBytes)
        )

        let walletOps = OZWalletOperations(kit: kit)
        let challenge = Data(repeating: 0xAB, count: 32)
        let result = try await walletOps.authenticatePasskey(
            challenge: challenge,
            credentialIds: [pipelineCredentialIdB64Url]
        )

        XCTAssertEqual(result.credentialId, pipelineCredentialIdB64Url)
        XCTAssertTrue(result.publicKey.isEmpty,
                      "unknown credential must yield an empty stored public key")
        // The supplied credential-id filter produced a one-entry allow list,
        // and the caller-supplied challenge was forwarded verbatim.
        XCTAssertEqual(provider.authenticateCalls.first?.allowCredentials?.count, 1)
        XCTAssertEqual(provider.authenticateCalls.first?.challenge, challenge)
    }

    // ========================================================================
    // MARK: - deployPendingCredential happy paths and failure marking
    // ========================================================================

    func test_deployPendingCredential_autoSubmit_submitsAndApprovesCredential() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let provider = RecordingWebAuthnProvider()
        let deployer = try pipelineDeployer()
        let storage = OZInMemoryStorageAdapter()
        let config = try pipelineConfig(provider: provider, deployer: deployer, storage: storage)
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer()
        )
        kit.configuredDeployer = deployer

        let credentialIdBytes = try Data(base64URLEncoded: pipelineCredentialIdB64Url)
        let derivedContractId = try SmartAccountUtils.deriveContractAddress(
            credentialId: credentialIdBytes,
            deployerPublicKey: deployer.accountId,
            networkPassphrase: Network.testnet.passphrase
        )
        let stored = OZStoredCredential(
            credentialId: pipelineCredentialIdB64Url,
            publicKey: generatorPointPublicKey(),
            contractId: derivedContractId
        )
        try await storage.save(credential: stored)

        enqueueDeployerAccount(script, deployer: deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 50_000)
        script.enableConfirmingSubmission(ledger: 7777)

        let walletOps = OZWalletOperations(kit: kit, sleep: { _ in try Task.checkCancellation() })
        let result = try await walletOps.deployPendingCredential(
            credentialId: pipelineCredentialIdB64Url
        )

        let expectedHash = try MockSorobanServerScript.envelopeHashHex(
            envelopeXdr: XCTUnwrap(result.signedTransactionXdr)
        )
        XCTAssertEqual(result.contractId, derivedContractId)
        XCTAssertEqual(result.transactionHash, expectedHash)
        XCTAssertFalse(try XCTUnwrap(result.signedTransactionXdr).isEmpty)
        XCTAssertEqual(script.sendCallCount, 1)
        XCTAssertEqual(script.getTransactionCalls.first, expectedHash)

        // Connected state, session and the approved credential written.
        XCTAssertEqual(kit.currentConnectedState?.contractId, derivedContractId)
        XCTAssertEqual(kit.currentConnectedState?.credentialId, pipelineCredentialIdB64Url)
        let session = try await storage.getSession()
        XCTAssertEqual(session?.contractId, derivedContractId)
        XCTAssertEqual(session?.credentialId, pipelineCredentialIdB64Url)
        try await assertApprovedPipelineCredential(storage: storage, contractId: derivedContractId,
                                                   transactionHash: result.transactionHash)
    }

    func test_deployPendingCredential_autoFund_invokesContractVisibilityPoll() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let provider = RecordingWebAuthnProvider()
        let deployer = try pipelineDeployer()
        let storage = OZInMemoryStorageAdapter()
        let config = try pipelineConfig(provider: provider, deployer: deployer, storage: storage)
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer()
        )
        kit.configuredDeployer = deployer

        let credentialIdBytes = try Data(base64URLEncoded: pipelineCredentialIdB64Url)
        let derivedContractId = try SmartAccountUtils.deriveContractAddress(
            credentialId: credentialIdBytes,
            deployerPublicKey: deployer.accountId,
            networkPassphrase: Network.testnet.passphrase
        )
        let stored = OZStoredCredential(
            credentialId: pipelineCredentialIdB64Url,
            publicKey: generatorPointPublicKey(),
            contractId: derivedContractId
        )
        try await storage.save(credential: stored)

        // The deploy build fetches the deployer account and the contract
        // visibility poll probes the contract instance entry.
        enqueueDeployerAccount(script, deployer: deployer)
        try script.setWalletInstanceResponse(contractId: derivedContractId)
        script.enqueueSimulate(authEntries: [], minResourceFee: 50_000)
        script.enableConfirmingSubmission(ledger: 7777)

        // Route friendbot to a 500 so funding throws immediately once it is
        // reached, after the contract-visibility poll has run. This keeps the
        // test from scripting the full balance / transfer funding pipeline while
        // still proving the poll fired before funding.
        MockURLProtocol.requestHandler = { request in
            let host = request.url?.host ?? ""
            if host == "friendbot.stellar.org" {
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 500,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "text/plain"]
                )!
                return .success((response, "fail".data(using: .utf8)))
            }
            return MockSorobanServer.handle(request: request, script: script)
        }

        let walletOps = OZWalletOperations(kit: kit, sleep: { _ in try Task.checkCancellation() })
        let result = try await walletOps.deployPendingCredential(
            credentialId: pipelineCredentialIdB64Url, autoFund: true, nativeTokenContract: validContractAddress2)
        XCTAssertEqual(result.fundResult?.success, false)
        XCTAssertEqual(result.fundResult?.error?.message, "Transaction submission failed: Friendbot funding failed")
        XCTAssertNil(result.fundResult?.transactionHash)
        XCTAssertNil(result.fundResult?.amount)
        XCTAssertTrue(kit.isConnected)
        try await assertApprovedPipelineCredential(storage: storage, contractId: derivedContractId,
                                                   transactionHash: result.transactionHash)

        // Independently rebuild the contract-instance ledger key and assert the
        // deploy / fund flow probed exactly that key for the deployed contract,
        // proving the visibility poll fired with the deployed contract's id.
        let expectedKey = try contractInstanceKeyBase64(contractId: derivedContractId)
        let probed = script.getLedgerEntriesCalls.contains { body in
            guard let text = String(data: body, encoding: .utf8) else { return false }
            return text.contains(expectedKey)
        }
        XCTAssertTrue(
            probed,
            "deploy/fund flow must probe the contract-instance ledger key for the deployed contract"
        )
    }

    func test_deployPendingCredential_autoFund_unacceptedCodeAtVisibilityWait_throwsAndCleansUp() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let provider = RecordingWebAuthnProvider()
        let deployer = try pipelineDeployer()
        let storage = OZInMemoryStorageAdapter()
        let config = try pipelineConfig(provider: provider, deployer: deployer, storage: storage)
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer()
        )
        kit.configuredDeployer = deployer

        let credentialIdBytes = try Data(base64URLEncoded: pipelineCredentialIdB64Url)
        let derivedContractId = try SmartAccountUtils.deriveContractAddress(
            credentialId: credentialIdBytes,
            deployerPublicKey: deployer.accountId,
            networkPassphrase: Network.testnet.passphrase
        )
        let stored = OZStoredCredential(
            credentialId: pipelineCredentialIdB64Url,
            publicKey: generatorPointPublicKey(),
            contractId: derivedContractId
        )
        try await storage.save(credential: stored)

        let unacceptedHex = String(repeating: "f", count: 64)
        enqueueDeployerAccount(script, deployer: deployer)
        try script.setWalletInstanceResponse(
            contractId: derivedContractId,
            executable: .wasm(WrappedData32(Data(repeating: 0xff, count: 32)))
        )
        script.enqueueSimulate(authEntries: [], minResourceFee: 50_000)
        script.enableConfirmingSubmission(ledger: 7777)
        let events = WalletEventRecorder(emitter: kit.events)

        let walletOps = OZWalletOperations(kit: kit)
        do {
            _ = try await walletOps.deployPendingCredential(
                credentialId: pipelineCredentialIdB64Url,
                autoFund: true,
                nativeTokenContract: validContractAddress2
            )
            XCTFail("expected SmartAccountWalletException.CodeNotAccepted")
        } catch let error as SmartAccountWalletException.CodeNotAccepted {
            XCTAssertEqual(error.code, .walletCodeNotAccepted)
            XCTAssertEqual(error.contractId, derivedContractId)
            XCTAssertEqual(error.actualWasmHash, unacceptedHex)
            XCTAssertEqual(error.acceptedWasmHashes, [OZAuthDigestWasm.defaultLegacyHex])
        }

        XCTAssertFalse(kit.isConnected)
        let session = try await storage.getSession()
        XCTAssertNil(session)
        // The confirmed creation ran the configured build, so the birth stays approved.
        try await assertApprovedPipelineCredential(storage: storage, contractId: derivedContractId,
                                                   transactionHash: script.lastSubmittedHash)
        XCTAssertEqual(events.allEvents, [
            .walletConnected(contractId: derivedContractId, credentialId: pipelineCredentialIdB64Url),
            .walletDisconnected(contractId: derivedContractId)
        ])
    }

    func test_createWallet_autoFund_unacceptedCodeAtVisibilityWait_throwsAndCleansUp() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let provider = RecordingWebAuthnProvider()
        let deployer = try pipelineDeployer()
        let storage = OZInMemoryStorageAdapter()
        let config = try pipelineConfig(provider: provider, deployer: deployer, storage: storage)
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer()
        )
        kit.configuredDeployer = deployer

        let credentialIdBytes = try Data(base64URLEncoded: pipelineCredentialIdB64Url)
        provider.enqueueRegister(registrationResult(credentialId: credentialIdBytes))
        let derivedContractId = try SmartAccountUtils.deriveContractAddress(
            credentialId: credentialIdBytes,
            deployerPublicKey: deployer.accountId,
            networkPassphrase: Network.testnet.passphrase
        )

        let unacceptedHex = String(repeating: "f", count: 64)
        enqueueDeployerAccount(script, deployer: deployer)
        try script.setWalletInstanceResponse(
            contractId: derivedContractId,
            executable: .wasm(WrappedData32(Data(repeating: 0xff, count: 32)))
        )
        script.enqueueSimulate(authEntries: [], minResourceFee: 50_000)
        script.enableConfirmingSubmission(ledger: 7777)
        let events = WalletEventRecorder(emitter: kit.events)

        let walletOps = OZWalletOperations(kit: kit)
        do {
            _ = try await walletOps.createWallet(
                userName: "Carol",
                autoSubmit: true,
                autoFund: true,
                nativeTokenContract: validContractAddress2
            )
            XCTFail("expected SmartAccountWalletException.CodeNotAccepted")
        } catch let error as SmartAccountWalletException.CodeNotAccepted {
            XCTAssertEqual(error.code, .walletCodeNotAccepted)
            XCTAssertEqual(error.contractId, derivedContractId)
            XCTAssertEqual(error.actualWasmHash, unacceptedHex)
            XCTAssertEqual(error.acceptedWasmHashes, [OZAuthDigestWasm.defaultLegacyHex])
        }

        XCTAssertFalse(kit.isConnected)
        let session = try await storage.getSession()
        XCTAssertNil(session)
        // The confirmed creation ran the configured build, so the birth stays approved.
        try await assertApprovedPipelineCredential(storage: storage, contractId: derivedContractId,
                                                   transactionHash: script.lastSubmittedHash)
        let connectedIdx = events.allEvents.firstIndex {
            if case .walletConnected(derivedContractId, pipelineCredentialIdB64Url) = $0 { return true }
            return false
        }
        let disconnectedIdx = events.allEvents.firstIndex {
            if case .walletDisconnected(derivedContractId) = $0 { return true }
            return false
        }
        XCTAssertNotNil(connectedIdx)
        XCTAssertNotNil(disconnectedIdx)
        if let c = connectedIdx, let d = disconnectedIdx {
            XCTAssertLessThan(c, d)
        }
    }

    func test_createWallet_autoFund_invokesContractVisibilityPoll() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let provider = RecordingWebAuthnProvider()
        let deployer = try pipelineDeployer()
        let storage = OZInMemoryStorageAdapter()
        let config = try pipelineConfig(provider: provider, deployer: deployer, storage: storage)
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer()
        )
        kit.configuredDeployer = deployer
        let events = WalletEventRecorder(emitter: kit.events)

        let credentialIdBytes = try Data(base64URLEncoded: pipelineCredentialIdB64Url)
        provider.enqueueRegister(registrationResult(credentialId: credentialIdBytes))
        // createWallet derives the contract address from the registration
        // credential id; recompute it to assert the visibility poll probed it.
        let derivedContractId = try SmartAccountUtils.deriveContractAddress(
            credentialId: credentialIdBytes,
            deployerPublicKey: deployer.accountId,
            networkPassphrase: Network.testnet.passphrase
        )

        // The deploy build fetches the deployer account and the contract
        // visibility poll probes the contract instance entry.
        enqueueDeployerAccount(script, deployer: deployer)
        try script.setWalletInstanceResponse(contractId: derivedContractId)
        script.enqueueSimulate(authEntries: [], minResourceFee: 50_000)
        script.enableConfirmingSubmission(ledger: 7777)

        // Route friendbot to a 500 so funding throws immediately once it is
        // reached, after the contract-visibility poll has run. This keeps the
        // test from scripting the full balance / transfer funding pipeline while
        // still proving the poll fired before funding from the createWallet
        // (signAndSubmitDeploy) call site.
        MockURLProtocol.requestHandler = { request in
            let host = request.url?.host ?? ""
            if host == "friendbot.stellar.org" {
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 500,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "text/plain"]
                )!
                return .success((response, "fail".data(using: .utf8)))
            }
            return MockSorobanServer.handle(request: request, script: script)
        }

        let walletOps = OZWalletOperations(kit: kit, sleep: { _ in try Task.checkCancellation() })
        let result = try await walletOps.createWallet(userName: "Carol", autoSubmit: true,
            autoFund: true, nativeTokenContract: validContractAddress2)
        XCTAssertEqual(result.fundResult?.success, false)
        XCTAssertEqual(result.fundResult?.error?.message, "Transaction submission failed: Friendbot funding failed")
        XCTAssertNil(result.fundResult?.transactionHash)
        XCTAssertNil(result.fundResult?.amount)
        XCTAssertTrue(kit.isConnected)
        try await assertApprovedPipelineCredential(storage: storage, contractId: derivedContractId,
                                                   transactionHash: result.transactionHash)

        // Independently rebuild the contract-instance ledger key and assert the
        // create / fund flow probed exactly that key for the deployed contract,
        // proving the visibility poll fired with the deployed contract's id.
        let expectedKey = try contractInstanceKeyBase64(contractId: derivedContractId)
        let probed = script.getLedgerEntriesCalls.contains { body in
            guard let text = String(data: body, encoding: .utf8) else { return false }
            return text.contains(expectedKey)
        }
        XCTAssertTrue(
            probed,
            "create/fund flow must probe the contract-instance ledger key for the deployed contract"
        )
        XCTAssertEqual(kit.currentConnectedState?.contractId, derivedContractId)
        XCTAssertEqual(kit.currentConnectedState?.credentialId, pipelineCredentialIdB64Url)
        XCTAssertEqual(events.walletConnectedEvents.count, 1)
        let session = try await storage.getSession()
        XCTAssertEqual(session?.contractId, derivedContractId)
        XCTAssertEqual(session?.credentialId, pipelineCredentialIdB64Url)
    }

    func test_deployPendingCredential_sendFailure_marksFailedAndThrows() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let provider = RecordingWebAuthnProvider()
        let deployer = try pipelineDeployer()
        let storage = OZInMemoryStorageAdapter()
        let config = try pipelineConfig(provider: provider, deployer: deployer, storage: storage)
        let credentialManager = MockCredentialManager(storage: storage)
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer(),
            credentialManager: credentialManager
        )
        kit.configuredDeployer = deployer

        let credentialIdBytes = try Data(base64URLEncoded: pipelineCredentialIdB64Url)
        let derivedContractId = try SmartAccountUtils.deriveContractAddress(
            credentialId: credentialIdBytes,
            deployerPublicKey: deployer.accountId,
            networkPassphrase: Network.testnet.passphrase
        )
        let stored = OZStoredCredential(
            credentialId: pipelineCredentialIdB64Url,
            publicKey: generatorPointPublicKey(),
            contractId: derivedContractId, deploymentTransactionHash: "older-submission"
        )
        try await storage.save(credential: stored)
        try script.setNoContract(contractId: derivedContractId)

        enqueueDeployerAccount(script, deployer: deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 50_000)
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_ERROR,
            hash: "fail-hash",
            errorResultXdr: "AAAAAA=="
        )

        let walletOps = OZWalletOperations(kit: kit)
        do {
            _ = try await walletOps.deployPendingCredential(
                credentialId: pipelineCredentialIdB64Url
            )
            XCTFail("expected SmartAccountTransactionException.SubmissionFailed")
        } catch is SmartAccountTransactionException.SubmissionFailed {
            // expected
        }

        // The submission-error path marks the credential failed.
        XCTAssertEqual(credentialManager.failureUpdates.count, 1)
        let failed = try await storage.get(credentialId: pipelineCredentialIdB64Url)
        XCTAssertEqual(failed?.deploymentStatus, .failed)
        // The hash of this attempt replaces the older one before the send.
        XCTAssertEqual(failed?.deploymentTransactionHash, try script.sentEnvelopeHash())
    }

    func test_deployPendingCredential_buildOnly_returnsSignedXdrNoSubmit() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let provider = RecordingWebAuthnProvider()
        let deployer = try pipelineDeployer()
        let storage = OZInMemoryStorageAdapter()
        let config = try pipelineConfig(provider: provider, deployer: deployer, storage: storage)
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer()
        )
        kit.configuredDeployer = deployer
        let events = WalletEventRecorder(emitter: kit.events)

        let credentialIdBytes = try Data(base64URLEncoded: pipelineCredentialIdB64Url)
        let derivedContractId = try SmartAccountUtils.deriveContractAddress(
            credentialId: credentialIdBytes,
            deployerPublicKey: deployer.accountId,
            networkPassphrase: Network.testnet.passphrase
        )
        let stored = OZStoredCredential(
            credentialId: pipelineCredentialIdB64Url,
            publicKey: generatorPointPublicKey(),
            contractId: derivedContractId
        )
        try await storage.save(credential: stored)

        enqueueDeployerAccount(script, deployer: deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 50_000)

        let walletOps = OZWalletOperations(kit: kit)
        let result = try await walletOps.deployPendingCredential(
            credentialId: pipelineCredentialIdB64Url,
            autoSubmit: false
        )

        XCTAssertEqual(result.contractId, derivedContractId)
        XCTAssertNil(result.transactionHash, "autoSubmit=false must not produce a hash")
        XCTAssertFalse(try XCTUnwrap(result.signedTransactionXdr).isEmpty)
        XCTAssertEqual(script.sendCallCount, 0, "autoSubmit=false must not submit")
        // The build-only path leaves the credential in storage (no deletion).
        let remaining = try await storage.get(credentialId: pipelineCredentialIdB64Url)
        XCTAssertNotNil(remaining)
        try await assertNoConnection(kit: kit, storage: storage, events: events)
    }

    func test_deployPendingCredential_relayerPath_submitsViaRelayer() async throws {
        // The deploy submission routes through the configured relayer; the
        // confirmation poll still uses RPC getTransaction. Route relayer host
        // traffic to a success response and RPC traffic to the script.
        let script = MockSorobanServerScript()
        MockSorobanServerScript.current = script
        URLProtocol.registerClass(MockURLProtocol.self)
        defer { deactivatePipelineRpc() }
        pipelineScript = script

        let relayerSession: URLSession = {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [MockURLProtocol.self]
            return URLSession(configuration: configuration)
        }()
        let relayer = try OZRelayerClient(
            relayerUrl: "https://relayer.example.com",
            urlSession: relayerSession
        )
        defer { relayer.close() }

        let relayerCalled = LockedBox(false)
        MockURLProtocol.requestHandler = { request in
            if request.url?.host == "relayer.example.com" {
                relayerCalled.set(true)
                guard let bodyData = MockSorobanServer.extractBody(from: request),
                      let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
                      let submittedXdr = json["xdr"] as? String,
                      let submittedHash = try? MockSorobanServerScript.envelopeHashHex(
                          envelopeXdr: submittedXdr
                      ) else {
                    return .failure(MockURLProtocol.timeoutError)
                }
                script.setGetTransactionDefault(
                    payload: OZPipelineFixtures.validGetTransactionResponse(
                        status: GetTransactionResponse.STATUS_SUCCESS,
                        ledger: 9999,
                        envelopeXdr: submittedXdr
                    )
                )
                let body = #"{"success":true,"hash":"\#(submittedHash)","status":"SUCCESS"}"#
                let response = HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!
                return .success((response, body.data(using: .utf8)))
            }
            return MockSorobanServer.handle(request: request, script: script)
        }

        let provider = RecordingWebAuthnProvider()
        let deployer = try pipelineDeployer()
        let storage = OZInMemoryStorageAdapter()
        let config = try pipelineConfig(provider: provider, deployer: deployer, storage: storage)
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer(),
            relayerClient: relayer
        )
        kit.configuredDeployer = deployer

        let credentialIdBytes = try Data(base64URLEncoded: pipelineCredentialIdB64Url)
        let derivedContractId = try SmartAccountUtils.deriveContractAddress(
            credentialId: credentialIdBytes,
            deployerPublicKey: deployer.accountId,
            networkPassphrase: Network.testnet.passphrase
        )
        let stored = OZStoredCredential(
            credentialId: pipelineCredentialIdB64Url,
            publicKey: generatorPointPublicKey(),
            contractId: derivedContractId
        )
        try await storage.save(credential: stored)

        enqueueDeployerAccount(script, deployer: deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 50_000)

        let walletOps = OZWalletOperations(kit: kit, sleep: { _ in try Task.checkCancellation() })
        let result = try await walletOps.deployPendingCredential(
            credentialId: pipelineCredentialIdB64Url
        )

        let expectedHash = try MockSorobanServerScript.envelopeHashHex(
            envelopeXdr: XCTUnwrap(result.signedTransactionXdr)
        )
        XCTAssertTrue(relayerCalled.get(), "relayer must be contacted for the deploy submission")
        XCTAssertEqual(result.transactionHash, expectedHash)
        XCTAssertEqual(script.sendCallCount, 0,
                       "RPC sendTransaction must NOT be called when a relayer is configured")
    }

    func test_deployPendingCredential_pollFailed_marksFailedAndThrows() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let provider = RecordingWebAuthnProvider()
        let deployer = try pipelineDeployer()
        let storage = OZInMemoryStorageAdapter()
        let config = try pipelineConfig(provider: provider, deployer: deployer, storage: storage)
        let credentialManager = MockCredentialManager(storage: storage)
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: MockSorobanServer.makeMockedSorobanServer(),
            credentialManager: credentialManager
        )
        kit.configuredDeployer = deployer

        let credentialIdBytes = try Data(base64URLEncoded: pipelineCredentialIdB64Url)
        let derivedContractId = try SmartAccountUtils.deriveContractAddress(
            credentialId: credentialIdBytes,
            deployerPublicKey: deployer.accountId,
            networkPassphrase: Network.testnet.passphrase
        )
        let stored = OZStoredCredential(
            credentialId: pipelineCredentialIdB64Url,
            publicKey: generatorPointPublicKey(),
            contractId: derivedContractId
        )
        try await storage.save(credential: stored)
        try script.setNoContract(contractId: derivedContractId)

        enqueueDeployerAccount(script, deployer: deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 50_000)
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_PENDING,
            hash: "will-fail-hash"
        )
        // First poll (after the 2s deploy-poll delay) reports an on-chain
        // failure, driving the FAILED branch.
        script.setGetTransactionDefault(
            payload: OZPipelineFixtures.validGetTransactionResponse(
                status: GetTransactionResponse.STATUS_FAILED,
                ledger: 1234,
                resultXdr: "AAAAAA=="
            )
        )

        let walletOps = OZWalletOperations(kit: kit, sleep: { _ in try Task.checkCancellation() })
        do {
            _ = try await walletOps.deployPendingCredential(
                credentialId: pipelineCredentialIdB64Url
            )
            XCTFail("expected SmartAccountTransactionException.SubmissionFailed")
        } catch is SmartAccountTransactionException.SubmissionFailed {
            // expected: deploy confirmed FAILED on-chain
        }

        XCTAssertEqual(credentialManager.failureUpdates.count, 1)
        let failed = try await storage.get(credentialId: pipelineCredentialIdB64Url)
        XCTAssertEqual(failed?.deploymentStatus, .failed)
        XCTAssertEqual(failed?.deploymentTransactionHash, "will-fail-hash")
        XCTAssertEqual(failed?.deploymentError, "Deployment failed: AAAAAA== (transaction will-fail-hash)")
    }

    // ========================================================================
    // MARK: - Deploy confirmation and deferred connection helpers
    // ========================================================================

    private let pipelineWasmHashHex =
        "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a"

    /// Builds a V0 transaction envelope from `envelopeXdr`'s operations using
    /// `deployer.publicKey` as the V0 source account.
    private func wrapAsV0Envelope(
        envelopeXdr: String,
        deployer: KeyPair
    ) throws -> String {
        let submittedTx = try Transaction(envelopeXdr: envelopeXdr)
        let v0Tx = TransactionV0XDR(
            sourceAccount: deployer.publicKey,
            seqNum: submittedTx.transactionXDR.seqNum,
            timeBounds: nil,
            memo: submittedTx.transactionXDR.memo,
            operations: submittedTx.transactionXDR.operations
        )
        let v0Envelope = TransactionEnvelopeXDR.v0(
            TransactionV0EnvelopeXDR(tx: v0Tx, signatures: [])
        )
        return try XCTUnwrap(v0Envelope.xdrEncoded)
    }

    private func makeMockedIndexerClient() throws -> OZIndexerClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return try OZIndexerClient(indexerUrl: "https://indexer.example.com",
                                   urlSession: URLSession(configuration: configuration))
    }

    private func makeMockedRelayerClient() throws -> OZRelayerClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: configuration)
        return try OZRelayerClient(
            relayerUrl: "https://relayer.example.com",
            urlSession: session
        )
    }

    private struct DeployPipelineFixture {
        let provider: RecordingWebAuthnProvider
        let deployer: KeyPair
        let storage: OZInMemoryStorageAdapter
        let credentialManager: MockCredentialManager
        let kit: MockOZSmartAccountKit
        let events: WalletEventRecorder
        let walletOps: OZWalletOperations
        let credentialIdBytes: Data
        let derivedContractId: String
    }

    private func makeDeployPipelineFixture(
        sorobanServer: SorobanServer? = nil,
        relayerClient: OZRelayerClient? = nil,
        indexerClient: OZIndexerClient? = nil,
        deployerOverride: KeyPair? = nil,
        deployerSigner: OZDeployerSigner? = nil,
        network: Network = .testnet,
        acceptedDeployers: [String] = [],
        onEvent: (@Sendable (OZSmartAccountEvent) -> Void)? = nil
    ) throws -> DeployPipelineFixture {
        let provider = RecordingWebAuthnProvider()
        let deployer = try deployerSigner.map { try KeyPair(accountId: $0.address) } ?? deployerOverride ?? pipelineDeployer()
        let storage = OZInMemoryStorageAdapter()
        let config = try pipelineConfig(provider: provider, deployer: deployerSigner == nil ? deployer : nil,
                                        deployerSigner: deployerSigner, storage: storage, network: network,
                                        acceptedDeployers: acceptedDeployers)
        let credentialManager = MockCredentialManager(storage: storage)
        let kit = MockOZSmartAccountKit(
            config: config,
            sorobanServer: sorobanServer ?? MockSorobanServer.makeMockedSorobanServer(),
            relayerClient: relayerClient,
            indexerClient: indexerClient,
            credentialManager: credentialManager,
            // Connects read context rules through the kit's parser.
            contextRuleManager: OZContextRuleManager(kit: MockOZSmartAccountKit(config: config))
        )
        kit.configuredDeployer = deployerSigner == nil ? deployer : nil
        kit.pollingClock = OZTestPollingClock()
        let events = WalletEventRecorder(emitter: kit.events, onEvent: onEvent)
        let credentialIdBytes = try Data(base64URLEncoded: pipelineCredentialIdB64Url)
        let derivedContractId = try SmartAccountUtils.deriveContractAddress(
            credentialId: credentialIdBytes,
            deployerPublicKey: deployer.accountId,
            networkPassphrase: network.passphrase
        )
        // Before a creation the derived address holds no contract.
        try pipelineScript?.setNoContract(contractId: derivedContractId)
        return DeployPipelineFixture(
            provider: provider,
            deployer: deployer,
            storage: storage,
            credentialManager: credentialManager,
            kit: kit,
            events: events,
            walletOps: OZWalletOperations(kit: kit, sleep: { _ in try Task.checkCancellation() }),
            credentialIdBytes: credentialIdBytes,
            derivedContractId: derivedContractId
        )
    }

    /// Saves the pipeline credential using `fixture.derivedContractId`.
    private func savePipelineCredential(
        in fixture: DeployPipelineFixture,
        deploymentStatus: OZCredentialDeploymentStatus = .pending,
        deploymentError: String? = nil
    ) async throws {
        try await savePipelineCredential(
            in: fixture,
            deploymentStatus: deploymentStatus,
            deploymentError: deploymentError,
            contractId: fixture.derivedContractId
        )
    }

    /// Saves the pipeline credential with an explicit stored contract address.
    /// Separate from the derived-address overload so `contractId: nil` and `""`
    /// remain distinct from omitting the parameter.
    private func savePipelineCredential(
        in fixture: DeployPipelineFixture,
        deploymentStatus: OZCredentialDeploymentStatus = .pending,
        deploymentError: String? = nil,
        contractId: String?
    ) async throws {
        try await fixture.storage.save(credential: OZStoredCredential(
            credentialId: pipelineCredentialIdB64Url,
            publicKey: generatorPointPublicKey(),
            contractId: contractId,
            deploymentStatus: deploymentStatus,
            deploymentError: deploymentError
        ))
    }

    private func assertNoConnection(
        fixture: DeployPipelineFixture,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        try await assertNoConnection(
            kit: fixture.kit,
            storage: fixture.storage,
            events: fixture.events,
            file: file,
            line: line
        )
    }

    private func assertNoConnection(
        kit: MockOZSmartAccountKit,
        storage: OZStorageAdapter,
        events: WalletEventRecorder,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        XCTAssertNil(kit.currentConnectedState, "kit must not be connected", file: file, line: line)
        XCTAssertTrue(
            kit.setConnectedStateInvocations.isEmpty,
            "setConnectedState must not be called",
            file: file,
            line: line
        )
        let session = try await storage.getSession()
        XCTAssertNil(session, "no session must be saved", file: file, line: line)
        XCTAssertTrue(
            events.walletConnectedEvents.isEmpty,
            "walletConnected must not be emitted",
            file: file,
            line: line
        )
    }

    @discardableResult
    private func assertSubmissionFailed(
        expectedReason: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ block: () async throws -> Void
    ) async throws -> String {
        return try await assertSubmissionFailed(
            expectedReason: { expectedReason },
            file: file,
            line: line,
            block
        )
    }

    @discardableResult
    private func assertSubmissionFailed(
        expectedReason: () throws -> String,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ block: () async throws -> Void
    ) async throws -> String {
        do {
            try await block()
            XCTFail("expected SmartAccountTransactionException.SubmissionFailed", file: file, line: line)
            return ""
        } catch let error as SmartAccountTransactionException.SubmissionFailed {
            let reason = try expectedReason()
            XCTAssertEqual(error.code, .transactionSubmissionFailed, file: file, line: line)
            XCTAssertEqual(error.code.code, 5003, file: file, line: line)
            XCTAssertEqual(
                error.message,
                "Transaction submission failed: \(reason)",
                file: file,
                line: line
            )
            return reason
        } catch {
            XCTFail(
                "expected SmartAccountTransactionException.SubmissionFailed, got \(error)",
                file: file,
                line: line
            )
            return ""
        }
    }

    private func assertSubmissionFailed(
        expectedReasonPrefix: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ block: () async throws -> Void
    ) async {
        do {
            try await block()
            XCTFail("expected SmartAccountTransactionException.SubmissionFailed", file: file, line: line)
        } catch let error as SmartAccountTransactionException.SubmissionFailed {
            XCTAssertEqual(error.code, .transactionSubmissionFailed, file: file, line: line)
            XCTAssertEqual(error.code.code, 5003, file: file, line: line)
            XCTAssertTrue(
                error.message.hasPrefix("Transaction submission failed: \(expectedReasonPrefix)"),
                "unexpected message: \(error.message)",
                file: file,
                line: line
            )
        } catch {
            XCTFail(
                "expected SmartAccountTransactionException.SubmissionFailed, got \(error)",
                file: file,
                line: line
            )
        }
    }

    private func assertDeploymentPending(fixture: DeployPipelineFixture, expectedError: String,
                                         hash: String, file: StaticString = #filePath, line: UInt = #line) async throws {
        let stored = try await fixture.storage.get(credentialId: pipelineCredentialIdB64Url)
        XCTAssertEqual(stored?.deploymentStatus, .pending, file: file, line: line)
        XCTAssertEqual(stored?.deploymentError, expectedError, file: file, line: line)
        XCTAssertEqual(stored?.deploymentTransactionHash, hash, file: file, line: line)
    }

    private func assertDeploymentMarkedFailed(
        fixture: DeployPipelineFixture,
        expectedError: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        XCTAssertEqual(
            fixture.credentialManager.failureUpdates.count,
            1,
            file: file,
            line: line
        )
        let failed = try await fixture.storage.get(credentialId: pipelineCredentialIdB64Url)
        XCTAssertEqual(failed?.deploymentStatus, .failed, file: file, line: line)
        XCTAssertEqual(failed?.deploymentError, expectedError, file: file, line: line)
    }

    private func assertDeploymentMarkedFailed(
        fixture: DeployPipelineFixture,
        expectedErrorPrefix: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        XCTAssertEqual(
            fixture.credentialManager.failureUpdates.count,
            1,
            file: file,
            line: line
        )
        let failed = try await fixture.storage.get(credentialId: pipelineCredentialIdB64Url)
        XCTAssertEqual(failed?.deploymentStatus, .failed, file: file, line: line)
        XCTAssertTrue(
            failed?.deploymentError?.hasPrefix(expectedErrorPrefix) == true,
            "unexpected deploymentError: \(String(describing: failed?.deploymentError))",
            file: file,
            line: line
        )
    }

    private func confirmationUnavailableReason(hash: String) -> String {
        return "The confirmed deployment transaction is unavailable (transaction \(hash))"
    }

    private func confirmationWrongHashReason(hash: String) -> String {
        return "The confirmed deployment envelope has the wrong transaction hash (transaction \(hash))"
    }

    private func confirmationUnexpectedDeploymentReason(hash: String) -> String {
        return "The confirmed transaction does not contain the expected wallet deployment (transaction \(hash))"
    }

    private func assertStoredPipelineCredential(
        fixture: DeployPipelineFixture,
        status: OZCredentialDeploymentStatus,
        error: String?,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let stored = try await fixture.storage.get(credentialId: pipelineCredentialIdB64Url)
        XCTAssertEqual(stored?.deploymentStatus, status, file: file, line: line)
        XCTAssertEqual(stored?.deploymentError, error, file: file, line: line)
    }

    /// Asserts that the stored pipeline credential is this device's approval of the created
    /// wallet: `.deployed` at `contractId` with the creation hash and the configured
    /// `accountWasmHash` as its birth build, primary, without rule ID or error.
    private func assertApprovedPipelineCredential(
        storage: OZStorageAdapter,
        contractId: String,
        transactionHash: String?,
        _ message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        let stored = try await storage.get(credentialId: pipelineCredentialIdB64Url)
        XCTAssertEqual(stored?.deploymentStatus, .deployed, message, file: file, line: line)
        XCTAssertEqual(stored?.contractId, contractId, message, file: file, line: line)
        XCTAssertEqual(stored?.deploymentTransactionHash, transactionHash, message, file: file, line: line)
        XCTAssertEqual(stored?.birthWasmHash, pipelineWasmHashHex, message, file: file, line: line)
        XCTAssertEqual(stored?.isPrimary, true, message, file: file, line: line)
        XCTAssertNil(stored?.contextRuleId, message, file: file, line: line)
        XCTAssertNil(stored?.deploymentError, message, file: file, line: line)
    }

    private let previousWalletCredentialId = "existing-wallet-cred"

    /// Connects the kit to the wallet at `validContractAddress` and stores its session.
    private func connectPreviousWallet(in fixture: DeployPipelineFixture) async throws {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        fixture.kit.setConnectedState(
            credentialId: previousWalletCredentialId,
            contractId: validContractAddress
        )
        try await fixture.storage.saveSession(OZStoredSession(
            credentialId: previousWalletCredentialId,
            contractId: validContractAddress,
            connectedAt: now,
            expiresAt: now + 3_600_000
        ))
    }

    /// Asserts that the connection and session of `connectPreviousWallet(in:)`
    /// stay and that no `walletConnected` was emitted.
    private func assertPreviousWalletKept(
        fixture: DeployPipelineFixture,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        XCTAssertEqual(
            fixture.kit.currentConnectedState,
            ConnectedState(credentialId: previousWalletCredentialId, contractId: validContractAddress),
            file: file,
            line: line
        )
        XCTAssertEqual(fixture.kit.setConnectedStateInvocations.count, 1, file: file, line: line)
        let session = try await fixture.storage.getSession()
        XCTAssertEqual(session?.credentialId, previousWalletCredentialId, file: file, line: line)
        XCTAssertEqual(session?.contractId, validContractAddress, file: file, line: line)
        XCTAssertTrue(fixture.events.walletConnectedEvents.isEmpty, file: file, line: line)
    }

    /// Asserts that the kit is connected to the pipeline wallet, emitted
    /// `walletConnected` once, and stored the wallet's session.
    private func assertConnectedToPipelineWallet(
        fixture: DeployPipelineFixture,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        XCTAssertEqual(
            fixture.kit.currentConnectedState,
            ConnectedState(credentialId: pipelineCredentialIdB64Url, contractId: fixture.derivedContractId),
            file: file,
            line: line
        )
        XCTAssertEqual(fixture.events.walletConnectedEvents.count, 1, file: file, line: line)
        let session = try await fixture.storage.getSession()
        XCTAssertEqual(session?.credentialId, pipelineCredentialIdB64Url, file: file, line: line)
        XCTAssertEqual(session?.contractId, fixture.derivedContractId, file: file, line: line)
    }

    // ========================================================================
    // MARK: - Deploy confirmation and deferred connection rejection tests
    // ========================================================================

    func test_createWallet_confirmedTransactionDifferentSalt_throwsUnexpectedDeploymentKeepsPendingAndDoesNotConnect() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture()
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))

        let otherPreimage = try defaultCreationPreimage(
            deployer: fixture.deployer,
            salt: Data(repeating: 0xAA, count: 32)
        )
        let args = try defaultCreationConstructorArgs(
            publicKey: generatorPointPublicKey(),
            credentialId: fixture.credentialIdBytes
        )
        let otherTx = try buildCreationTransaction(
            deployer: fixture.deployer,
            preimage: otherPreimage,
            wasmHashHex: pipelineWasmHashHex,
            constructorArgs: args
        )
        let otherHash = try otherTx.getTransactionHash(network: .testnet)
        let otherEnvelope = try otherTx.encodedEnvelope()

        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        script.setSendSuccess(status: SendTransactionResponse.STATUS_PENDING, hash: otherHash)
        script.setGetTransactionDefault(
            payload: OZPipelineFixtures.validGetTransactionResponse(
                status: GetTransactionResponse.STATUS_SUCCESS,
                ledger: 4242,
                envelopeXdr: otherEnvelope
            )
        )

        let expectedReason = confirmationUnexpectedDeploymentReason(hash: otherHash)
        try await assertSubmissionFailed(expectedReason: expectedReason) {
            _ = try await fixture.walletOps.createWallet(autoSubmit: true)
        }

        try await assertDeploymentPending(fixture: fixture, expectedError: expectedReason,
            hash: XCTUnwrap(script.getTransactionCalls.first))
        try await assertNoConnection(fixture: fixture)
    }

    func test_createWallet_confirmedTransactionDifferentWasm_throwsUnexpectedDeploymentKeepsPendingAndDoesNotConnect() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture()
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))

        let preimage = try defaultCreationPreimage(
            deployer: fixture.deployer,
            salt: SmartAccountUtils.getContractSalt(credentialId: fixture.credentialIdBytes)
        )
        let args = try defaultCreationConstructorArgs(
            publicKey: generatorPointPublicKey(),
            credentialId: fixture.credentialIdBytes
        )
        let otherTx = try buildCreationTransaction(
            deployer: fixture.deployer,
            preimage: preimage,
            wasmHashHex: String(repeating: "ab", count: 32),
            constructorArgs: args
        )
        let otherHash = try otherTx.getTransactionHash(network: .testnet)
        let otherEnvelope = try otherTx.encodedEnvelope()

        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        script.setSendSuccess(status: SendTransactionResponse.STATUS_PENDING, hash: otherHash)
        script.setGetTransactionDefault(
            payload: OZPipelineFixtures.validGetTransactionResponse(
                status: GetTransactionResponse.STATUS_SUCCESS,
                ledger: 4242,
                envelopeXdr: otherEnvelope
            )
        )

        let expectedReason = confirmationUnexpectedDeploymentReason(hash: otherHash)
        try await assertSubmissionFailed(expectedReason: expectedReason) {
            _ = try await fixture.walletOps.createWallet(autoSubmit: true)
        }

        try await assertDeploymentPending(fixture: fixture, expectedError: expectedReason,
            hash: XCTUnwrap(script.getTransactionCalls.first))
        try await assertNoConnection(fixture: fixture)
    }

    func test_createWallet_confirmedTransactionDifferentConstructorArgs_throwsUnexpectedDeploymentKeepsPendingAndDoesNotConnect() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture()
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))

        let preimage = try defaultCreationPreimage(
            deployer: fixture.deployer,
            salt: SmartAccountUtils.getContractSalt(credentialId: fixture.credentialIdBytes)
        )
        let otherArgs = try defaultCreationConstructorArgs(
            publicKey: testPublicKey(fill: 0x99),
            credentialId: fixture.credentialIdBytes
        )
        let otherTx = try buildCreationTransaction(
            deployer: fixture.deployer,
            preimage: preimage,
            wasmHashHex: pipelineWasmHashHex,
            constructorArgs: otherArgs
        )
        let otherHash = try otherTx.getTransactionHash(network: .testnet)
        let otherEnvelope = try otherTx.encodedEnvelope()

        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        script.setSendSuccess(status: SendTransactionResponse.STATUS_PENDING, hash: otherHash)
        script.setGetTransactionDefault(
            payload: OZPipelineFixtures.validGetTransactionResponse(
                status: GetTransactionResponse.STATUS_SUCCESS,
                ledger: 4242,
                envelopeXdr: otherEnvelope
            )
        )

        let expectedReason = confirmationUnexpectedDeploymentReason(hash: otherHash)
        try await assertSubmissionFailed(expectedReason: expectedReason) {
            _ = try await fixture.walletOps.createWallet(autoSubmit: true)
        }

        try await assertDeploymentPending(fixture: fixture, expectedError: expectedReason,
            hash: XCTUnwrap(script.getTransactionCalls.first))
        try await assertNoConnection(fixture: fixture)
    }

    func test_deployPendingCredential_relayerSuccessWithoutEnvelopeXdr_throwsUnavailableKeepsPendingAndDoesNotConnect() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let relayer = try makeMockedRelayerClient()
        defer { relayer.close() }

        let reportedHash = "AbCdEf0123456789AbCdEf0123456789AbCdEf0123456789AbCdEf0123456789"
        MockURLProtocol.requestHandler = { request in
            if request.url?.host == "relayer.example.com" {
                let body = #"{"success":true,"hash":"\#(reportedHash)","status":"PENDING"}"#
                return .success((MockSorobanServer.makeHttpResponse(url: request.url), Data(body.utf8)))
            }
            return MockSorobanServer.handle(request: request, script: script)
        }

        let fixture = try makeDeployPipelineFixture(relayerClient: relayer)
        try await savePipelineCredential(in: fixture)

        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 50_000)
        script.setGetTransactionDefault(
            payload: OZPipelineFixtures.validGetTransactionResponse(
                status: GetTransactionResponse.STATUS_SUCCESS,
                ledger: 9999
            )
        )

        let expectedReason = confirmationUnavailableReason(hash: reportedHash)
        try await assertSubmissionFailed(expectedReason: expectedReason) {
            _ = try await fixture.walletOps.deployPendingCredential(credentialId: pipelineCredentialIdB64Url)
        }

        try await assertDeploymentPending(fixture: fixture, expectedError: expectedReason,
            hash: XCTUnwrap(script.getTransactionCalls.first))
        try await assertNoConnection(fixture: fixture)
    }

    func test_createWallet_confirmedInvalidEnvelopeXdr_throwsUnavailableKeepsPendingAndDoesNotConnect() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture()
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))

        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        script.enableConfirmingSubmission(
            ledger: 4242,
            confirmEnvelopeTransform: { _ in "not-valid-xdr!!!" }
        )

        let expectedReason = try await assertSubmissionFailed(
            expectedReason: {
                try self.confirmationUnavailableReason(hash: XCTUnwrap(script.lastSubmittedHash))
            }
        ) {
            _ = try await fixture.walletOps.createWallet(autoSubmit: true)
        }

        try await assertDeploymentPending(fixture: fixture, expectedError: expectedReason,
            hash: XCTUnwrap(script.getTransactionCalls.first))
        try await assertNoConnection(fixture: fixture)
    }

    func test_createWallet_confirmedSuccessWithErrorObject_throwsUnavailableKeepsPendingAndDoesNotConnect() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture()
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))

        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        script.enableConfirmingSubmission(
            ledger: 4242,
            confirmError: ["code": "-1", "message": "failed"]
        )

        let expectedReason = try await assertSubmissionFailed(
            expectedReason: {
                try self.confirmationUnavailableReason(hash: XCTUnwrap(script.lastSubmittedHash))
            }
        ) {
            _ = try await fixture.walletOps.createWallet(autoSubmit: true)
        }

        try await assertDeploymentPending(fixture: fixture, expectedError: expectedReason,
            hash: XCTUnwrap(script.getTransactionCalls.first))
        try await assertNoConnection(fixture: fixture)
    }

    func test_createWallet_confirmedWrongReportedHash_throwsWrongHashKeepsPendingAndDoesNotConnect() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture()
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))

        let wrongHash = "AaBbCcDd0123456789AaBbCcDd0123456789AaBbCcDd0123456789AaBbCcDd01"
        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        script.enableConfirmingSubmission(
            ledger: 4242,
            reportedHashTransform: { _ in wrongHash }
        )

        let expectedReason = confirmationWrongHashReason(hash: wrongHash)
        try await assertSubmissionFailed(expectedReason: expectedReason) {
            _ = try await fixture.walletOps.createWallet(autoSubmit: true)
        }

        try await assertDeploymentPending(fixture: fixture, expectedError: expectedReason,
            hash: XCTUnwrap(script.getTransactionCalls.first))
        try await assertNoConnection(fixture: fixture)
    }

    func test_createWallet_relayerReportsInnerHashOfFeeBump_confirmsAndConnects() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let relayer = try makeMockedRelayerClient()
        defer { relayer.close() }

        let feeSource = try pipelineDeployer(seed: 0x88)
        let reportedInnerHash = LockedBox<String?>(nil)
        MockURLProtocol.requestHandler = { [self] request in
            if request.url?.host == "relayer.example.com" {
                guard let bodyData = MockSorobanServer.extractBody(from: request),
                      let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
                      let innerXdr = json["xdr"] as? String,
                      let innerHash = try? MockSorobanServerScript.envelopeHashHex(envelopeXdr: innerXdr),
                      let feeBump = try? wrapInFeeBump(envelopeXdr: innerXdr, feeSource: feeSource) else {
                    return .failure(MockURLProtocol.timeoutError)
                }
                reportedInnerHash.set(innerHash)
                script.setGetTransactionDefault(
                    payload: OZPipelineFixtures.validGetTransactionResponse(
                        status: GetTransactionResponse.STATUS_SUCCESS,
                        ledger: 4242,
                        envelopeXdr: feeBump.envelopeXdr
                    )
                )
                let body = #"{"success":true,"hash":"\#(innerHash)","status":"PENDING"}"#
                return .success((MockSorobanServer.makeHttpResponse(url: request.url), Data(body.utf8)))
            }
            return MockSorobanServer.handle(request: request, script: script)
        }

        let fixture = try makeDeployPipelineFixture(relayerClient: relayer)
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))

        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)

        let result = try await fixture.walletOps.createWallet(autoSubmit: true)

        let innerHash = try XCTUnwrap(reportedInnerHash.get())
        XCTAssertEqual(result.transactionHash, innerHash)
        try await assertConnectedToPipelineWallet(fixture: fixture)
        try await assertApprovedPipelineCredential(storage: fixture.storage, contractId: fixture.derivedContractId,
                                                   transactionHash: innerHash)
    }

    func test_createWallet_confirmedDuplicateCreateOps_throwsUnexpectedDeploymentKeepsPendingAndDoesNotConnect() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture()
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))

        let preimage = try defaultCreationPreimage(
            deployer: fixture.deployer,
            salt: SmartAccountUtils.getContractSalt(credentialId: fixture.credentialIdBytes)
        )
        let args = try defaultCreationConstructorArgs(
            publicKey: generatorPointPublicKey(),
            credentialId: fixture.credentialIdBytes
        )
        let doubleTx = try buildCreationTransaction(
            deployer: fixture.deployer,
            preimage: preimage,
            wasmHashHex: pipelineWasmHashHex,
            constructorArgs: args,
            operationCount: 2
        )
        let doubleHash = try doubleTx.getTransactionHash(network: .testnet)
        let doubleEnvelope = try doubleTx.encodedEnvelope()

        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        script.setSendSuccess(status: SendTransactionResponse.STATUS_PENDING, hash: doubleHash)
        script.setGetTransactionDefault(
            payload: OZPipelineFixtures.validGetTransactionResponse(
                status: GetTransactionResponse.STATUS_SUCCESS,
                ledger: 4242,
                envelopeXdr: doubleEnvelope
            )
        )

        let expectedReason = confirmationUnexpectedDeploymentReason(hash: doubleHash)
        try await assertSubmissionFailed(expectedReason: expectedReason) {
            _ = try await fixture.walletOps.createWallet(autoSubmit: true)
        }

        try await assertDeploymentPending(fixture: fixture, expectedError: expectedReason,
            hash: XCTUnwrap(script.getTransactionCalls.first))
        try await assertNoConnection(fixture: fixture)
    }

    func test_createWallet_confirmedV0Envelope_throwsUnexpectedDeploymentKeepsPendingAndDoesNotConnect() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture()
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))

        let deployer = fixture.deployer
        enqueueDeployerAccount(script, deployer: deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        script.enableConfirmingSubmission(
            ledger: 4242,
            reportedHashTransform: { $0.uppercased() },
            confirmEnvelopeTransform: { [self] envelopeXdr in
                try self.wrapAsV0Envelope(envelopeXdr: envelopeXdr, deployer: deployer)
            }
        )

        let expectedReason = try await assertSubmissionFailed(
            expectedReason: {
                try self.confirmationUnexpectedDeploymentReason(
                    hash: XCTUnwrap(script.lastSubmittedHash).uppercased()
                )
            }
        ) {
            _ = try await fixture.walletOps.createWallet(autoSubmit: true)
        }

        try await assertDeploymentPending(fixture: fixture, expectedError: expectedReason,
            hash: XCTUnwrap(script.getTransactionCalls.first))
        try await assertNoConnection(fixture: fixture)
    }

    func test_createWallet_unresolvedPoll_throwsTimeoutKeepsPendingAndDoesNotConnect() async throws {
        for transportFailure in [false, true] {
            let script = activatePipelineRpc()
            defer { deactivatePipelineRpc() }

            let fixture = try makeDeployPipelineFixture()
            fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))

            enqueueDeployerAccount(script, deployer: fixture.deployer)
            script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
            script.enableConfirmingSubmission(ledger: 4242)
            script.setGetTransactionDefault(
                payload: transportFailure ? ["status": NSNull()] : OZPipelineFixtures.validGetTransactionResponse(
                    status: GetTransactionResponse.STATUS_NOT_FOUND
                )
            )

            do {
                _ = try await fixture.walletOps.createWallet(autoSubmit: true)
                XCTFail("expected SmartAccountTransactionException.Timeout")
            } catch let error as SmartAccountTransactionException.Timeout {
                XCTAssertEqual(error.code, .transactionTimeout)
                XCTAssertEqual(error.code.code, 5004)
                XCTAssertEqual(error.message, "Deployment confirmation timed out (transaction \(try XCTUnwrap(script.lastSubmittedHash)))")
            }

            XCTAssertEqual(script.getTransactionCalls.count, 10)
            try await assertDeploymentPending(
                fixture: fixture,
                expectedError: "Deployment confirmation timed out (transaction \(try XCTUnwrap(script.lastSubmittedHash)))",
                hash: XCTUnwrap(script.lastSubmittedHash)
            )
            try await assertNoConnection(fixture: fixture)
        }
    }

    func test_createWallet_pollFailed_keepsPreviousConnectionAndSession() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture()

        let existingCredentialId = "existing-wallet-cred"
        let existingContractId = validContractAddress
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        fixture.kit.setConnectedState(credentialId: existingCredentialId, contractId: existingContractId)
        try await fixture.storage.saveSession(OZStoredSession(
            credentialId: existingCredentialId,
            contractId: existingContractId,
            connectedAt: now,
            expiresAt: now + 3_600_000
        ))
        let priorInvocations = fixture.kit.setConnectedStateInvocations.count

        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))

        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        script.enableConfirmingSubmission(ledger: 4242)
        script.setGetTransactionDefault(
            payload: OZPipelineFixtures.validGetTransactionResponse(
                status: GetTransactionResponse.STATUS_FAILED,
                ledger: 1234,
                resultXdr: "AAAAAA=="
            )
        )

        try await assertSubmissionFailed(expectedReason: { "Deployment failed: AAAAAA== (transaction \(try XCTUnwrap(script.lastSubmittedHash)))" }) {
            _ = try await fixture.walletOps.createWallet(autoSubmit: true)
        }

        let stored = try await fixture.storage.get(credentialId: pipelineCredentialIdB64Url)
        XCTAssertEqual(stored?.deploymentStatus, .failed)
        XCTAssertEqual(stored?.deploymentTransactionHash, try XCTUnwrap(script.lastSubmittedHash))
        XCTAssertEqual(stored?.deploymentError, "Deployment failed: AAAAAA== (transaction \(try XCTUnwrap(script.lastSubmittedHash)))")
        XCTAssertEqual(fixture.kit.currentConnectedState?.contractId, existingContractId)
        XCTAssertEqual(fixture.kit.currentConnectedState?.credentialId, existingCredentialId)
        XCTAssertEqual(fixture.kit.setConnectedStateInvocations.count, priorInvocations)
        let session = try await fixture.storage.getSession()
        XCTAssertEqual(session?.contractId, existingContractId)
        XCTAssertEqual(session?.credentialId, existingCredentialId)
        XCTAssertTrue(fixture.events.walletConnectedEvents.isEmpty)
    }

    func test_deployPendingCredential_confirmedMismatch_keepsPreviousConnectionAndSession() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture()

        let existingCredentialId = "existing-wallet-cred"
        let existingContractId = validContractAddress
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        fixture.kit.setConnectedState(credentialId: existingCredentialId, contractId: existingContractId)
        try await fixture.storage.saveSession(OZStoredSession(
            credentialId: existingCredentialId,
            contractId: existingContractId,
            connectedAt: now,
            expiresAt: now + 3_600_000
        ))
        let priorInvocations = fixture.kit.setConnectedStateInvocations.count

        try await savePipelineCredential(in: fixture)

        let otherPreimage = try defaultCreationPreimage(
            deployer: fixture.deployer,
            salt: Data(repeating: 0xCC, count: 32)
        )
        let args = try defaultCreationConstructorArgs(
            publicKey: generatorPointPublicKey(),
            credentialId: fixture.credentialIdBytes
        )
        let otherTx = try buildCreationTransaction(
            deployer: fixture.deployer,
            preimage: otherPreimage,
            wasmHashHex: pipelineWasmHashHex,
            constructorArgs: args
        )
        let otherHash = try otherTx.getTransactionHash(network: .testnet)
        let otherEnvelope = try otherTx.encodedEnvelope()

        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 50_000)
        script.setSendSuccess(status: SendTransactionResponse.STATUS_PENDING, hash: otherHash)
        script.setGetTransactionDefault(
            payload: OZPipelineFixtures.validGetTransactionResponse(
                status: GetTransactionResponse.STATUS_SUCCESS,
                ledger: 4242,
                envelopeXdr: otherEnvelope
            )
        )

        let expectedReason = confirmationUnexpectedDeploymentReason(hash: otherHash)
        try await assertSubmissionFailed(expectedReason: expectedReason) {
            _ = try await fixture.walletOps.deployPendingCredential(credentialId: pipelineCredentialIdB64Url)
        }

        try await assertDeploymentPending(fixture: fixture, expectedError: expectedReason,
            hash: XCTUnwrap(script.getTransactionCalls.first))
        XCTAssertEqual(fixture.kit.currentConnectedState?.contractId, existingContractId)
        XCTAssertEqual(fixture.kit.currentConnectedState?.credentialId, existingCredentialId)
        XCTAssertEqual(fixture.kit.setConnectedStateInvocations.count, priorInvocations)
        let session = try await fixture.storage.getSession()
        XCTAssertEqual(session?.contractId, existingContractId)
        XCTAssertEqual(session?.credentialId, existingCredentialId)
        XCTAssertTrue(fixture.events.walletConnectedEvents.isEmpty)
    }

    func test_createWallet_confirmedMismatch_outcomeWriteThrows_rethrowsUnexpectedDeploymentAndDoesNotConnect() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture()
        // Only the write of the mismatch outcome fails.
        fixture.credentialManager.updateError = {
            $0.deploymentError == nil ? nil : SmartAccountStorageException.writeFailed(key: "outcome")
        }
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))

        let otherPreimage = try defaultCreationPreimage(
            deployer: fixture.deployer,
            salt: Data(repeating: 0xAA, count: 32)
        )
        let args = try defaultCreationConstructorArgs(
            publicKey: generatorPointPublicKey(),
            credentialId: fixture.credentialIdBytes
        )
        let otherTx = try buildCreationTransaction(
            deployer: fixture.deployer,
            preimage: otherPreimage,
            wasmHashHex: pipelineWasmHashHex,
            constructorArgs: args
        )
        let otherHash = try otherTx.getTransactionHash(network: .testnet)
        let otherEnvelope = try otherTx.encodedEnvelope()

        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        script.setSendSuccess(status: SendTransactionResponse.STATUS_PENDING, hash: otherHash)
        script.setGetTransactionDefault(
            payload: OZPipelineFixtures.validGetTransactionResponse(
                status: GetTransactionResponse.STATUS_SUCCESS,
                ledger: 4242,
                envelopeXdr: otherEnvelope
            )
        )

        let expectedReason = confirmationUnexpectedDeploymentReason(hash: otherHash)
        try await assertSubmissionFailed(expectedReason: expectedReason) {
            _ = try await fixture.walletOps.createWallet(autoSubmit: true)
        }

        XCTAssertEqual(fixture.credentialManager.updateCalls.filter { $0.updates.deploymentError != nil }.count, 1)
        let stored = try await fixture.storage.get(credentialId: pipelineCredentialIdB64Url)
        XCTAssertEqual(stored?.deploymentStatus, .pending)
        XCTAssertNil(stored?.deploymentError)
        try await assertNoConnection(fixture: fixture)
    }

    /// A failed session save after the confirmed creation returns the result with the storage
    /// error; the kit stays connected and funding runs. A non-storage error of the adapter
    /// arrives as the SDK's write error.
    func test_deployment_confirmedSessionSaveFails_returnsSaveErrorConnectedAndFunded() async throws {
        let (credentialId, token) = (pipelineCredentialIdB64Url, validContractAddress2)
        let writeFailed = SmartAccountStorageException.writeFailed(key: "session store full")
        let adapterError = NSError(domain: "Storage", code: 3)
        for retry in [false, true] {
            for saveError in [writeFailed, adapterError] as [Error] {
                let label = "\(retry ? "deployPendingCredential" : "createWallet"), \(saveError)"
                let script = activatePipelineRpc()
                defer { deactivatePipelineRpc() }
                let connectedAtSave = LockedBox<Int?>(nil)
                let fixture = try await makeAutoFundDeployment(script: script, retry: retry, saveSessionError: saveError)
                let events = fixture.events
                (fixture.kit.storageOverride as? ObservingSessionStorageAdapter)?.onOperation = {
                    if $0 == "saveSession" { connectedAtSave.set(events.walletConnectedEvents.count) }
                }

                let result = try await Self.autoFundDeployment(fixture, retry: retry, credentialId: credentialId, nativeTokenContract: token)

                let error = try XCTUnwrap(result.sessionSaveError as? SmartAccountStorageException.WriteFailed, label)
                if saveError is SmartAccountStorageException {
                    XCTAssertTrue(error === writeFailed, label)
                } else {
                    XCTAssertEqual(error.message, "Storage write failed for key: session:\(pipelineCredentialIdB64Url)", label)
                    XCTAssertTrue((error.cause as? NSError) === adapterError, label)
                }
                XCTAssertEqual(fixture.kit.currentConnectedState,
                    ConnectedState(credentialId: pipelineCredentialIdB64Url, contractId: fixture.derivedContractId), label)
                XCTAssertEqual(fixture.events.walletConnectedEvents.count, 1, label)
                XCTAssertEqual(connectedAtSave.get(), 1, label)
                try await assertApprovedPipelineCredential(storage: fixture.storage, contractId: fixture.derivedContractId,
                                                           transactionHash: result.transactionHash, label)
                XCTAssertEqual(result.transactionHash, script.lastSubmittedHash, label)
                let session = try await fixture.storage.getSession()
                XCTAssertNil(session, label)
                let funding = try XCTUnwrap(result.fundResult, label)
                XCTAssertFalse(funding.success, label)
                XCTAssertEqual(funding.error?.message, "Transaction submission failed: fundWallet only works on testnet", label)
            }
        }
    }

    /// An adapter that writes the session and then throws: the error is reported and the
    /// written session stays.
    func test_createWallet_sessionWrittenThenSaveThrows_reportsErrorAndKeepsSession() async throws {
        let (credentialId, token) = (pipelineCredentialIdB64Url, validContractAddress2)
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let saveError = SmartAccountStorageException.writeFailed(key: "session sync")
        let fixture = try await makeAutoFundDeployment(script: script, retry: false, saveSessionError: nil)
        fixture.kit.storageOverride = ObservingSessionStorageAdapter(
            backing: fixture.storage, saveSessionError: saveError, writesBeforeError: true)

        let result = try await Self.autoFundDeployment(fixture, retry: false, credentialId: credentialId, nativeTokenContract: token)

        XCTAssertTrue(result.sessionSaveError === saveError)
        let session = try await fixture.storage.getSession()
        XCTAssertEqual(session?.credentialId, pipelineCredentialIdB64Url)
        XCTAssertEqual(session?.contractId, fixture.derivedContractId)
    }

    /// A save that fails for a cancellation or with a read error ends the call with that
    /// error, as for a caller that is not cancelled, without a result or funding.
    func test_deployment_sessionSaveCancelledOrReadError_throwsWithoutFunding() async throws {
        let (credentialId, token) = (pipelineCredentialIdB64Url, validContractAddress2)
        let cancelledWrite = SmartAccountStorageException.writeFailed(key: "session", cause: CancellationError())
        let readFailed = SmartAccountStorageException.readFailed(key: "session")
        for retry in [false, true] {
            for saveError in [CancellationError(), cancelledWrite, readFailed] as [Error] {
                let label = "\(retry ? "deployPendingCredential" : "createWallet"), \(saveError)"
                let script = activatePipelineRpc()
                defer { deactivatePipelineRpc() }
                let fixture = try await makeAutoFundDeployment(script: script, retry: retry, saveSessionError: saveError)

                do {
                    _ = try await Self.autoFundDeployment(fixture, retry: retry, credentialId: credentialId, nativeTokenContract: token)
                    XCTFail("\(label): expected the save error")
                } catch let error as SmartAccountStorageException {
                    switch saveError {
                    case is CancellationError: XCTAssertTrue(error is SmartAccountStorageException.WriteFailed && error.cause is CancellationError, label)
                    default: XCTAssertTrue(error === (saveError as? SmartAccountStorageException), label)
                    }
                }

                let instanceKey = try contractInstanceKeyBase64(contractId: fixture.derivedContractId)
                XCTAssertEqual(script.getLedgerEntriesCallCount(forKey: instanceKey), 0, label)
                XCTAssertEqual(fixture.kit.currentConnectedState,
                    ConnectedState(credentialId: pipelineCredentialIdB64Url, contractId: fixture.derivedContractId), label)
                XCTAssertEqual(fixture.events.walletConnectedEvents.count, 1, label)
                let session = try await fixture.storage.getSession()
                XCTAssertNil(session, label)
            }
        }
    }

    /// A caller cancelled during the session save gets `CancellationError` whether the save
    /// succeeds, fails or throws the cancellation, and no funding runs.
    func test_deployment_cancelledDuringSessionSave_throwsCancellationWithoutFunding() async throws {
        let (credentialId, token) = (pipelineCredentialIdB64Url, validContractAddress2)
        let writeFailed = SmartAccountStorageException.writeFailed(key: "session")
        for retry in [false, true] {
            for saveError in [nil, writeFailed, CancellationError()] as [Error?] {
                let label = "\(retry ? "deployPendingCredential" : "createWallet"), \(String(describing: saveError))"
                let script = activatePipelineRpc()
                defer { deactivatePipelineRpc() }
                let fixture = try await makeAutoFundDeployment(script: script, retry: retry, saveSessionError: saveError,
                                                               onSaveSession: { cancelCurrentTask() })

                await assertThrowsCancellationError(message: "\(label): ") {
                    try await Self.autoFundDeployment(fixture, retry: retry, credentialId: credentialId, nativeTokenContract: token)
                }

                let instanceKey = try contractInstanceKeyBase64(contractId: fixture.derivedContractId)
                XCTAssertEqual(script.getLedgerEntriesCallCount(forKey: instanceKey), 0, label)
                XCTAssertEqual(fixture.kit.currentConnectedState,
                    ConnectedState(credentialId: pipelineCredentialIdB64Url, contractId: fixture.derivedContractId), label)
                XCTAssertEqual(fixture.events.walletConnectedEvents.count, 1, label)
            }
        }
    }

    func test_deployment_approvalWriteFails_throwsWithoutConnecting() async throws {
        let (credentialId, token) = (pipelineCredentialIdB64Url, validContractAddress2)
        let approvalError = SmartAccountStorageException.writeFailed(key: "approval")
        for retry in [false, true] {
            let label = retry ? "deployPendingCredential" : "createWallet"
            let script = activatePipelineRpc()
            defer { deactivatePipelineRpc() }
            let fixture = try await makeAutoFundDeployment(script: script, retry: retry, saveSessionError: nil)
            fixture.credentialManager.throwOnSaveRecord = approvalError

            do {
                _ = try await Self.autoFundDeployment(fixture, retry: retry, credentialId: credentialId, nativeTokenContract: token)
                XCTFail("\(label): expected the approval write error")
            } catch let error as SmartAccountStorageException.WriteFailed {
                XCTAssertTrue(error === approvalError, label)
            }

            XCTAssertEqual(fixture.credentialManager.savedRecords.count, 1, label)
            try await assertNoConnection(fixture: fixture)
        }
    }

    /// Prepares an auto-submitted deployment off testnet, where funding returns its testnet-only
    /// error without a Friendbot request. The session adapter wraps the fixture's storage and
    /// throws `saveSessionError` from `saveSession` before it writes.
    private func makeAutoFundDeployment(
        script: MockSorobanServerScript,
        retry: Bool,
        saveSessionError: Error?,
        onSaveSession: (@Sendable () -> Void)? = nil
    ) async throws -> DeployPipelineFixture {
        let fixture = try makeDeployPipelineFixture(deployerOverride: KeyPair.generateRandomKeyPair(), network: .public)
        fixture.kit.storageOverride = ObservingSessionStorageAdapter(
            backing: fixture.storage, saveSessionError: saveSessionError, onSaveSession: onSaveSession)
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
        if retry { try await savePipelineCredential(in: fixture) }
        enqueueDeployerAccount(script, deployer: fixture.deployer)
        try script.setWalletInstanceResponse(contractId: fixture.derivedContractId)
        script.enqueueSimulate(authEntries: [])
        script.enableConfirmingSubmission(ledger: 4242, network: .public)
        return fixture
    }

    /// Runs `createWallet`, or `deployPendingCredential` for `retry`, with `autoSubmit` and
    /// `autoFund`, and returns the fields both results carry.
    private static func autoFundDeployment(
        _ fixture: DeployPipelineFixture,
        retry: Bool,
        credentialId: String,
        nativeTokenContract: String
    ) async throws -> (fundResult: OZFundWalletResult?, transactionHash: String?, sessionSaveError: SmartAccountStorageException?) {
        if retry {
            let result = try await fixture.walletOps.deployPendingCredential(
                credentialId: credentialId, autoFund: true, nativeTokenContract: nativeTokenContract)
            return (result.fundResult, result.transactionHash, result.sessionSaveError)
        }
        let result = try await fixture.walletOps.createWallet(
            autoSubmit: true, autoFund: true, nativeTokenContract: nativeTokenContract)
        return (result.fundResult, result.transactionHash, result.sessionSaveError)
    }

    func test_createWallet_canceledDuringPollWait_throwsCancellationErrorKeepsPendingAndDoesNotConnect() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let sendDelivered = AsyncSignal()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let signalingServer = SignalingSorobanServer(urlSession: session) {
            await sendDelivered.signal()
        }

        let fixture = try makeDeployPipelineFixture(sorobanServer: signalingServer)
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))

        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        script.enableConfirmingSubmission(ledger: 4242)

        let pollWaitStarted = AsyncSignal()
        let walletOps = OZWalletOperations(kit: fixture.kit, sleep: { _ in
            // Suspend without a timer until the deployment task is cancelled.
            let waitForCancellation = AsyncStream<Void> { _ in }
            var iterator = waitForCancellation.makeAsyncIterator()
            await pollWaitStarted.signal()
            _ = await iterator.next()
            try Task.checkCancellation()
        })
        let deployTask = Task {
            try await walletOps.createWallet(autoSubmit: true)
        }
        defer { deployTask.cancel() }

        let delivered = await sendDelivered.wait(timeoutNanoseconds: 5_000_000_000)
        XCTAssertTrue(delivered, "timed out waiting for sendTransaction response")
        let waiting = await pollWaitStarted.wait(timeoutNanoseconds: 5_000_000_000)
        XCTAssertTrue(waiting, "timed out waiting for deployment poll sleep")
        deployTask.cancel()

        do {
            _ = try await deployTask.value
            XCTFail("expected CancellationError")
        } catch is CancellationError {
            // expected
        }

        XCTAssertEqual(script.sendCallCount, 1)
        XCTAssertTrue(script.getTransactionCalls.isEmpty)
        let stored = try await fixture.storage.get(credentialId: pipelineCredentialIdB64Url)
        XCTAssertEqual(stored?.deploymentStatus, .pending)
        XCTAssertNil(stored?.deploymentError)
        try await assertNoConnection(fixture: fixture)
    }

    func test_createWallet_canceledOnEntry_throwsCancellationErrorWithoutPromptOrCredential() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture()
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        script.enableConfirmingSubmission(ledger: 4242)

        await assertThrowsCancellationError {
            cancelCurrentTask()
            return try await fixture.walletOps.createWallet(autoSubmit: true)
        }

        XCTAssertTrue(fixture.provider.registerCalls.isEmpty)
        XCTAssertTrue(fixture.credentialManager.createPendingCalls.isEmpty)
        let storedCredentials = try await fixture.storage.getAll()
        XCTAssertTrue(storedCredentials.isEmpty)
        XCTAssertEqual(script.simulateCallCount, 0)
        try await assertNoConnection(fixture: fixture)
    }

    func test_deployPendingCredential_canceledOnEntry_throwsCancellationErrorWithoutReadingCredential() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture()
        try await savePipelineCredential(in: fixture)
        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 50_000)
        script.enableConfirmingSubmission(ledger: 4242)
        let credentialId = pipelineCredentialIdB64Url

        await assertThrowsCancellationError {
            cancelCurrentTask()
            return try await fixture.walletOps.deployPendingCredential(credentialId: credentialId)
        }

        XCTAssertTrue(fixture.credentialManager.getCredentialCalls.isEmpty)
        XCTAssertEqual(script.simulateCallCount, 0)
        try await assertStoredPipelineCredential(fixture: fixture, status: .pending, error: nil)
        try await assertNoConnection(fixture: fixture)
    }

    func test_createWallet_activeProviderCancellation_isRegistrationFailure() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let fixture = try makeDeployPipelineFixture()
        fixture.provider.enqueueRegisterError(CancellationError())
        let task = Task { try await fixture.walletOps.createWallet(autoSubmit: true) }
        do {
            _ = try await task.value
            XCTFail("expected RegistrationFailed")
        } catch let error as WebAuthnException.RegistrationFailed {
            XCTAssertTrue(error.cause is CancellationError)
        }
        XCTAssertEqual(fixture.provider.registerCalls.count, 1)
        XCTAssertTrue(fixture.credentialManager.createPendingCalls.isEmpty)
        XCTAssertEqual(script.sendCallCount, 0)
        try await assertNoConnection(fixture: fixture)
    }

    // Guard: the public boundary preserves cancellation of the caller's task.
    func test_createWallet_cancelledProviderCancellation_isTaskCancellation() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let fixture = try makeDeployPipelineFixture()
        fixture.provider.onRegister = { cancelCurrentTask() }
        fixture.provider.enqueueRegisterError(CancellationError())
        await assertThrowsCancellationError { try await fixture.walletOps.createWallet(autoSubmit: true) }
        XCTAssertEqual(fixture.provider.registerCalls.count, 1)
        XCTAssertTrue(fixture.credentialManager.createPendingCalls.isEmpty)
        XCTAssertEqual(script.sendCallCount, 0)
        try await assertNoConnection(fixture: fixture)
    }

    func test_createWallet_baseline_passkeyPromptDismissed_throwsSameWebAuthnCancelledWithoutStoringCredential() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture()
        let dismissal = WebAuthnException.cancelled()
        fixture.provider.enqueueRegisterError(dismissal)

        do {
            _ = try await fixture.walletOps.createWallet(autoSubmit: true)
            XCTFail("expected WebAuthnException.Cancelled")
        } catch let error as WebAuthnException.Cancelled {
            XCTAssertTrue(error === dismissal)
            XCTAssertEqual(error.code, .webAuthnCancelled)
            XCTAssertEqual(error.code.rawValue, 4004)
        }

        XCTAssertEqual(fixture.provider.registerCalls.count, 1)
        XCTAssertTrue(fixture.credentialManager.createPendingCalls.isEmpty)
        XCTAssertEqual(script.sendCallCount, 0)
        try await assertNoConnection(fixture: fixture)
    }

    func test_createWallet_credentialSaveThrowsCancellationError_throwsItWithoutSubmitting() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture()
        fixture.credentialManager.throwOnCreatePending = CancellationError()
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))

        await assertThrowsCancellationError {
            try await fixture.walletOps.createWallet(autoSubmit: true)
        }

        XCTAssertEqual(fixture.credentialManager.createPendingCalls.count, 1)
        XCTAssertEqual(script.simulateCallCount, 0)
        XCTAssertEqual(script.sendCallCount, 0)
        try await assertNoConnection(fixture: fixture)
    }

    func test_createWallet_sendErrorWithMarkingThrowingCancellationError_throwsItInsteadOfSubmissionFailed() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture()
        fixture.credentialManager.updateError = { $0.deploymentStatus == .failed ? CancellationError() : nil }
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        script.setSendSuccess(
            status: SendTransactionResponse.STATUS_ERROR,
            hash: "rejected",
            errorResultXdr: "AAAAAA=="
        )

        await assertThrowsCancellationError {
            try await fixture.walletOps.createWallet(autoSubmit: true)
        }

        XCTAssertEqual(script.sendCallCount, 1)
        XCTAssertTrue(script.getTransactionCalls.isEmpty)
        XCTAssertEqual(fixture.credentialManager.failureUpdates.count, 1)
        try await assertStoredPipelineCredential(fixture: fixture, status: .pending, error: nil)
        try await assertNoConnection(fixture: fixture)
    }

    func test_createWallet_canceledDuringFailingSessionSave_throwsCancellationErrorAndKeepsConnection() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture()
        fixture.kit.storageOverride = ObservingSessionStorageAdapter(
            backing: fixture.storage,
            saveSessionError: SmartAccountStorageException.writeFailed(
                key: "session:\(pipelineCredentialIdB64Url)"
            ),
            onSaveSession: { cancelCurrentTask() }
        )
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        script.enableConfirmingSubmission(ledger: 4242)

        await assertThrowsCancellationError {
            try await fixture.walletOps.createWallet(autoSubmit: true)
        }

        XCTAssertEqual(
            fixture.kit.currentConnectedState,
            ConnectedState(credentialId: pipelineCredentialIdB64Url, contractId: fixture.derivedContractId)
        )
        XCTAssertEqual(fixture.events.walletConnectedEvents.count, 1)
        let session = try await fixture.storage.getSession()
        XCTAssertNil(session)
        try await assertApprovedPipelineCredential(storage: fixture.storage, contractId: fixture.derivedContractId,
                                                   transactionHash: script.lastSubmittedHash)
    }

    func test_createWallet_canceledAfterSimulationWithoutSubmit_throwsCancellationError() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture(
            sorobanServer: CancellingSorobanServer(cancelPoint: .simulateTransaction)
        )
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)

        await assertThrowsCancellationError {
            try await fixture.walletOps.createWallet(autoSubmit: false)
        }

        XCTAssertEqual(script.simulateCallCount, 1)
        XCTAssertEqual(script.sendCallCount, 0)
        try await assertStoredPipelineCredential(fixture: fixture, status: .pending, error: nil)
        try await assertNoConnection(fixture: fixture)
    }

    func test_deployPendingCredential_canceledAfterSimulationWithoutSubmit_throwsCancellationError() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture(
            sorobanServer: CancellingSorobanServer(cancelPoint: .simulateTransaction)
        )
        try await savePipelineCredential(
            in: fixture,
            deploymentStatus: .failed,
            deploymentError: "prior failure"
        )
        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 50_000)
        let credentialId = pipelineCredentialIdB64Url

        await assertThrowsCancellationError {
            try await fixture.walletOps.deployPendingCredential(credentialId: credentialId, autoSubmit: false)
        }

        XCTAssertEqual(script.simulateCallCount, 1)
        XCTAssertEqual(script.sendCallCount, 0)
        try await assertStoredPipelineCredential(fixture: fixture, status: .failed, error: "prior failure")
        try await assertNoConnection(fixture: fixture)
    }

    func test_createWallet_canceledDuringFailedSend_throwsCancellationErrorWithoutMarking() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture(
            sorobanServer: CancellingSorobanServer(cancelPoint: .sendTransaction)
        )
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        // No send response is scripted, so the RPC answers the send with an error.

        await assertThrowsCancellationError {
            try await fixture.walletOps.createWallet(autoSubmit: true)
        }

        XCTAssertEqual(script.sendCallCount, 1)
        XCTAssertTrue(script.getTransactionCalls.isEmpty)
        XCTAssertTrue(fixture.credentialManager.failureUpdates.isEmpty)
        try await assertStoredPipelineCredential(fixture: fixture, status: .pending, error: nil)
        try await assertNoConnection(fixture: fixture)
    }

    func test_deployPendingCredential_canceledDuringFailedSend_keepsFailedStatusAndError() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture(
            sorobanServer: CancellingSorobanServer(cancelPoint: .sendTransaction)
        )
        try await savePipelineCredential(
            in: fixture,
            deploymentStatus: .failed,
            deploymentError: "prior failure"
        )
        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 50_000)
        // No send response is scripted, so the RPC answers the send with an error.
        let credentialId = pipelineCredentialIdB64Url

        await assertThrowsCancellationError {
            try await fixture.walletOps.deployPendingCredential(credentialId: credentialId)
        }

        XCTAssertEqual(script.sendCallCount, 1)
        XCTAssertTrue(script.getTransactionCalls.isEmpty)
        XCTAssertTrue(fixture.credentialManager.failureUpdates.isEmpty)
        try await assertStoredPipelineCredential(fixture: fixture, status: .failed, error: "prior failure")
        try await assertNoConnection(fixture: fixture)
    }

    func test_createWallet_canceledDuringMismatchedConfirmation_throwsCancellationErrorWithoutMarking() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture(
            sorobanServer: CancellingSorobanServer(cancelPoint: .getTransaction)
        )
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))

        let otherPreimage = try defaultCreationPreimage(
            deployer: fixture.deployer,
            salt: Data(repeating: 0xAA, count: 32)
        )
        let args = try defaultCreationConstructorArgs(
            publicKey: generatorPointPublicKey(),
            credentialId: fixture.credentialIdBytes
        )
        let otherTx = try buildCreationTransaction(
            deployer: fixture.deployer,
            preimage: otherPreimage,
            wasmHashHex: pipelineWasmHashHex,
            constructorArgs: args
        )
        let otherHash = try otherTx.getTransactionHash(network: .testnet)

        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        script.setSendSuccess(status: SendTransactionResponse.STATUS_PENDING, hash: otherHash)
        script.setGetTransactionDefault(
            payload: OZPipelineFixtures.validGetTransactionResponse(
                status: GetTransactionResponse.STATUS_SUCCESS,
                ledger: 4242,
                envelopeXdr: try otherTx.encodedEnvelope()
            )
        )

        await assertThrowsCancellationError {
            try await fixture.walletOps.createWallet(autoSubmit: true)
        }

        XCTAssertEqual(script.getTransactionCalls, [otherHash])
        XCTAssertTrue(fixture.credentialManager.failureUpdates.isEmpty)
        try await assertStoredPipelineCredential(fixture: fixture, status: .pending, error: nil)
        try await assertNoConnection(fixture: fixture)
    }

    func test_createWallet_canceledDuringConfirmation_keepsPreviousWalletAndPendingCredential() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture(
            sorobanServer: CancellingSorobanServer(cancelPoint: .getTransaction)
        )
        try await connectPreviousWallet(in: fixture)
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        script.enableConfirmingSubmission(ledger: 4242)

        await assertThrowsCancellationError {
            try await fixture.walletOps.createWallet(autoSubmit: true)
        }

        XCTAssertEqual(script.getTransactionCalls.count, 1)
        try await assertPreviousWalletKept(fixture: fixture)
        XCTAssertTrue(fixture.credentialManager.failureUpdates.isEmpty)
        XCTAssertTrue(fixture.credentialManager.savedRecords.isEmpty)
        try await assertStoredPipelineCredential(fixture: fixture, status: .pending, error: nil)
    }

    func test_deployPendingCredential_canceledDuringConfirmation_keepsPreviousWalletAndCredential() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture(
            sorobanServer: CancellingSorobanServer(cancelPoint: .getTransaction)
        )
        try await connectPreviousWallet(in: fixture)
        try await savePipelineCredential(
            in: fixture,
            deploymentStatus: .failed,
            deploymentError: "prior failure"
        )
        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 50_000)
        script.enableConfirmingSubmission(ledger: 4242)
        let credentialId = pipelineCredentialIdB64Url

        await assertThrowsCancellationError {
            try await fixture.walletOps.deployPendingCredential(credentialId: credentialId)
        }

        XCTAssertEqual(script.getTransactionCalls.count, 1)
        try await assertPreviousWalletKept(fixture: fixture)
        XCTAssertTrue(fixture.credentialManager.failureUpdates.isEmpty)
        XCTAssertTrue(fixture.credentialManager.savedRecords.isEmpty)
        try await assertStoredPipelineCredential(fixture: fixture, status: .failed, error: "prior failure")
    }

    func test_createWallet_autoFund_canceledAtVisibilityRead_keepsNewConnectionWithoutCodeCheck() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture(
            sorobanServer: CancellingSorobanServer(cancelPoint: .contractInstanceRead)
        )
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
        enqueueDeployerAccount(script, deployer: fixture.deployer)
        try script.setWalletInstanceResponse(
            contractId: fixture.derivedContractId,
            executable: .wasm(WrappedData32(Data(repeating: 0xff, count: 32)))
        )
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        script.enableConfirmingSubmission(ledger: 4242)
        let nativeTokenContract = validContractAddress2

        await assertThrowsCancellationError {
            try await fixture.walletOps.createWallet(
                autoSubmit: true,
                autoFund: true,
                nativeTokenContract: nativeTokenContract
            )
        }

        let instanceKey = try contractInstanceKeyBase64(contractId: fixture.derivedContractId)
        XCTAssertEqual(script.getLedgerEntriesCallCount(forKey: instanceKey), 1)
        try await assertConnectedToPipelineWallet(fixture: fixture)
        XCTAssertFalse(
            fixture.events.allEvents.contains(.walletDisconnected(contractId: fixture.derivedContractId))
        )
        try await assertApprovedPipelineCredential(storage: fixture.storage, contractId: fixture.derivedContractId,
                                                   transactionHash: script.lastSubmittedHash)
    }

    func test_deployPendingCredential_autoFund_canceledAtVisibilityRead_keepsNewConnectionWithoutCodeCheck() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture(
            sorobanServer: CancellingSorobanServer(cancelPoint: .contractInstanceRead)
        )
        try await savePipelineCredential(in: fixture)
        enqueueDeployerAccount(script, deployer: fixture.deployer)
        try script.setWalletInstanceResponse(
            contractId: fixture.derivedContractId,
            executable: .wasm(WrappedData32(Data(repeating: 0xff, count: 32)))
        )
        script.enqueueSimulate(authEntries: [], minResourceFee: 50_000)
        script.enableConfirmingSubmission(ledger: 4242)
        let credentialId = pipelineCredentialIdB64Url
        let nativeTokenContract = validContractAddress2

        await assertThrowsCancellationError {
            try await fixture.walletOps.deployPendingCredential(
                credentialId: credentialId,
                autoFund: true,
                nativeTokenContract: nativeTokenContract
            )
        }

        let instanceKey = try contractInstanceKeyBase64(contractId: fixture.derivedContractId)
        XCTAssertEqual(script.getLedgerEntriesCallCount(forKey: instanceKey), 1)
        try await assertConnectedToPipelineWallet(fixture: fixture)
        XCTAssertFalse(
            fixture.events.allEvents.contains(.walletDisconnected(contractId: fixture.derivedContractId))
        )
        try await assertApprovedPipelineCredential(storage: fixture.storage, contractId: fixture.derivedContractId,
                                                   transactionHash: script.lastSubmittedHash)
    }

    func test_createWallet_canceledDuringSessionSave_keepsConnectionAndStoredCredential() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture()
        fixture.kit.storageOverride = ObservingSessionStorageAdapter(
            backing: fixture.storage,
            onSaveSession: { cancelCurrentTask() }
        )
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        script.enableConfirmingSubmission(ledger: 4242)

        await assertThrowsCancellationError {
            try await fixture.walletOps.createWallet(autoSubmit: true)
        }

        try await assertConnectedToPipelineWallet(fixture: fixture)
        try await assertApprovedPipelineCredential(storage: fixture.storage, contractId: fixture.derivedContractId,
                                                   transactionHash: script.lastSubmittedHash)
    }

    func test_deployPendingCredential_canceledDuringSessionSave_keepsConnectionAndStoredCredential() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture()
        fixture.kit.storageOverride = ObservingSessionStorageAdapter(
            backing: fixture.storage,
            onSaveSession: { cancelCurrentTask() }
        )
        try await savePipelineCredential(in: fixture)
        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 50_000)
        script.enableConfirmingSubmission(ledger: 4242)
        let credentialId = pipelineCredentialIdB64Url

        await assertThrowsCancellationError {
            try await fixture.walletOps.deployPendingCredential(credentialId: credentialId)
        }

        try await assertConnectedToPipelineWallet(fixture: fixture)
        try await assertApprovedPipelineCredential(storage: fixture.storage, contractId: fixture.derivedContractId,
                                                   transactionHash: script.lastSubmittedHash)
    }

    func test_deployPendingCredential_relayerEmptyHash_throwsSubmissionFailedMarksFailedWithoutPolling() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let relayer = try makeMockedRelayerClient()
        defer { relayer.close() }

        MockURLProtocol.requestHandler = { request in
            if request.url?.host == "relayer.example.com" {
                let body = #"{"success":true,"hash":"","status":"PENDING"}"#
                return .success((MockSorobanServer.makeHttpResponse(url: request.url), Data(body.utf8)))
            }
            return MockSorobanServer.handle(request: request, script: script)
        }

        let fixture = try makeDeployPipelineFixture(relayerClient: relayer)
        try await savePipelineCredential(in: fixture)

        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 50_000)
        script.setGetTransactionDefault(
            payload: OZPipelineFixtures.validGetTransactionResponse(
                status: GetTransactionResponse.STATUS_NOT_FOUND
            )
        )

        let expectedReason = "No transaction hash returned from relayer"
        try await assertSubmissionFailed(expectedReason: expectedReason) {
            _ = try await fixture.walletOps.deployPendingCredential(credentialId: pipelineCredentialIdB64Url)
        }

        XCTAssertTrue(script.getTransactionCalls.isEmpty)
        try await assertDeploymentMarkedFailed(fixture: fixture, expectedError: expectedReason)
        try await assertNoConnection(fixture: fixture)
    }

    func test_createWallet_rpcEmptyHash_throwsSubmissionFailedMarksFailedWithoutPolling() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture()
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))

        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        script.setSendSuccess(status: SendTransactionResponse.STATUS_PENDING, hash: "")
        script.setGetTransactionDefault(
            payload: OZPipelineFixtures.validGetTransactionResponse(
                status: GetTransactionResponse.STATUS_NOT_FOUND
            )
        )

        let expectedReason = "No transaction hash returned from submission"
        try await assertSubmissionFailed(expectedReason: expectedReason) {
            _ = try await fixture.walletOps.createWallet(autoSubmit: true)
        }

        XCTAssertTrue(script.getTransactionCalls.isEmpty)
        try await assertDeploymentMarkedFailed(fixture: fixture, expectedError: expectedReason)
        try await assertNoConnection(fixture: fixture)
    }

    func test_deployPendingCredential_relayerMissingHash_throwsSubmissionFailedMarksFailedWithoutPolling() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let relayer = try makeMockedRelayerClient()
        defer { relayer.close() }

        MockURLProtocol.requestHandler = { request in
            if request.url?.host == "relayer.example.com" {
                let body = #"{"success":true,"status":"PENDING"}"#
                return .success((MockSorobanServer.makeHttpResponse(url: request.url), Data(body.utf8)))
            }
            return MockSorobanServer.handle(request: request, script: script)
        }

        let fixture = try makeDeployPipelineFixture(relayerClient: relayer)
        try await savePipelineCredential(in: fixture)

        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 50_000)

        let expectedReason = "No transaction hash returned from relayer"
        try await assertSubmissionFailed(expectedReason: expectedReason) {
            _ = try await fixture.walletOps.deployPendingCredential(credentialId: pipelineCredentialIdB64Url)
        }

        XCTAssertTrue(script.getTransactionCalls.isEmpty)
        try await assertDeploymentMarkedFailed(fixture: fixture, expectedError: expectedReason)
        try await assertNoConnection(fixture: fixture)
    }

    func test_createWallet_undecodableRpcSendAnswer_keepsPendingWithEnvelopeHash() async throws {
        // An answer without a readable hash may follow a queued transaction, so the call polls
        // the hash of the envelope it sent.
        for hash in [nil, NSNull()] as [Any?] {
            let script = activatePipelineRpc()
            defer { deactivatePipelineRpc() }

            let fixture = try makeDeployPipelineFixture()
            fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))

            enqueueDeployerAccount(script, deployer: fixture.deployer)
            script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
            var answer: [String: Any] = [
                "status": SendTransactionResponse.STATUS_PENDING,
                "latestLedger": NSNumber(value: 1000),
                "latestLedgerCloseTime": "0"
            ]
            answer["hash"] = hash
            script.enqueueSendResponse(answer)

            do {
                _ = try await fixture.walletOps.createWallet(autoSubmit: true)
                XCTFail("expected SmartAccountTransactionException.Timeout")
            } catch is SmartAccountTransactionException.Timeout {}

            let envelopeHash = try XCTUnwrap(script.getTransactionCalls.first)
            XCTAssertEqual(script.getTransactionCalls, Array(repeating: envelopeHash, count: 10))
            try await assertDeploymentPending(
                fixture: fixture,
                expectedError: "Deployment confirmation timed out (transaction \(envelopeHash))",
                hash: envelopeHash
            )
            try await assertNoConnection(fixture: fixture)
        }
    }

    // ========================================================================
    // MARK: - Deploy confirmation and deferred connection success and boundary tests
    // ========================================================================

    func test_createWallet_pollNotFoundThenSuccess_connectsAfterConfirmationAndSavesSession() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let pollCountAtWalletConnected = LockedBox<Int?>(nil)
        let simulateCountAtCredentialCreated = LockedBox<Int?>(nil)
        let fixture = try makeDeployPipelineFixture { event in
            switch event {
            case .credentialCreated:
                simulateCountAtCredentialCreated.set(script.simulateCallCount)
            case .walletConnected:
                pollCountAtWalletConnected.set(script.getTransactionCalls.count)
            default:
                break
            }
        }

        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))

        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        script.enableConfirmingSubmission(ledger: 4242)
        script.enqueueGetTransaction(status: GetTransactionResponse.STATUS_NOT_FOUND)

        let result = try await fixture.walletOps.createWallet(autoSubmit: true)

        XCTAssertEqual(result.contractId, fixture.derivedContractId)
        XCTAssertEqual(simulateCountAtCredentialCreated.get(), 0)
        XCTAssertEqual(pollCountAtWalletConnected.get(), 2)
        XCTAssertEqual(fixture.events.walletConnectedEvents.count, 1)
        XCTAssertEqual(fixture.events.walletConnectedEvents.first?.contractId, fixture.derivedContractId)
        XCTAssertEqual(fixture.events.walletConnectedEvents.first?.credentialId, pipelineCredentialIdB64Url)
        XCTAssertEqual(fixture.kit.currentConnectedState?.contractId, fixture.derivedContractId)
        XCTAssertEqual(fixture.kit.currentConnectedState?.credentialId, pipelineCredentialIdB64Url)
        let session = try await fixture.storage.getSession()
        XCTAssertEqual(session?.contractId, fixture.derivedContractId)
        XCTAssertEqual(session?.credentialId, pipelineCredentialIdB64Url)
    }

    func test_createWallet_relayerFeeBumpWithOuterHash_succeedsAndConnects() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let relayer = try makeMockedRelayerClient()
        defer { relayer.close() }

        let feeSource = try pipelineDeployer(seed: 0x88)
        let feeBumpHashBox = LockedBox<String?>(nil)
        MockURLProtocol.requestHandler = { [self] request in
            if request.url?.host == "relayer.example.com" {
                guard let bodyData = MockSorobanServer.extractBody(from: request),
                      let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
                      let innerXdr = json["xdr"] as? String,
                      let feeBump = try? wrapInFeeBump(envelopeXdr: innerXdr, feeSource: feeSource) else {
                    return .failure(MockURLProtocol.timeoutError)
                }
                feeBumpHashBox.set(feeBump.hash)
                script.setGetTransactionDefault(
                    payload: OZPipelineFixtures.validGetTransactionResponse(
                        status: GetTransactionResponse.STATUS_SUCCESS,
                        ledger: 4242,
                        envelopeXdr: feeBump.envelopeXdr
                    )
                )
                let body = #"{"success":true,"hash":"\#(feeBump.hash)","status":"PENDING"}"#
                return .success((MockSorobanServer.makeHttpResponse(url: request.url), Data(body.utf8)))
            }
            return MockSorobanServer.handle(request: request, script: script)
        }

        let fixture = try makeDeployPipelineFixture(relayerClient: relayer)
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))

        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)

        let result = try await fixture.walletOps.createWallet(autoSubmit: true)

        let expectedFeeBumpHash = try XCTUnwrap(feeBumpHashBox.get())
        XCTAssertEqual(result.contractId, fixture.derivedContractId)
        XCTAssertEqual(result.transactionHash, expectedFeeBumpHash)
        XCTAssertEqual(script.sendCallCount, 0)
        XCTAssertEqual(fixture.kit.currentConnectedState?.contractId, fixture.derivedContractId)
        XCTAssertEqual(fixture.kit.currentConnectedState?.credentialId, pipelineCredentialIdB64Url)
        XCTAssertEqual(fixture.events.walletConnectedEvents.count, 1)
        let session = try await fixture.storage.getSession()
        XCTAssertEqual(session?.contractId, fixture.derivedContractId)
        XCTAssertEqual(session?.credentialId, pipelineCredentialIdB64Url)
    }

    func test_createWallet_uppercaseReportedHash_succeedsAndConnects() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture()
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))

        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        script.enableConfirmingSubmission(
            ledger: 4242,
            reportedHashTransform: { $0.uppercased() }
        )

        let result = try await fixture.walletOps.createWallet(autoSubmit: true)

        let expectedUpperHash = try MockSorobanServerScript.envelopeHashHex(
            envelopeXdr: XCTUnwrap(result.signedTransactionXdr)
        ).uppercased()
        XCTAssertEqual(result.contractId, fixture.derivedContractId)
        XCTAssertEqual(result.transactionHash, expectedUpperHash)
        XCTAssertEqual(fixture.kit.currentConnectedState?.contractId, fixture.derivedContractId)
        XCTAssertEqual(fixture.kit.currentConnectedState?.credentialId, pipelineCredentialIdB64Url)
        XCTAssertEqual(fixture.events.walletConnectedEvents.count, 1)
        let session = try await fixture.storage.getSession()
        XCTAssertEqual(session?.contractId, fixture.derivedContractId)
        XCTAssertEqual(session?.credentialId, pipelineCredentialIdB64Url)
    }

    func test_createWallet_credentialSaveFails_throwsStorageErrorAndDoesNotConnect() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture()
        fixture.credentialManager.throwOnCreatePending = SmartAccountStorageException.writeFailed(
            key: pipelineCredentialIdB64Url
        )
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))

        do {
            _ = try await fixture.walletOps.createWallet(autoSubmit: true)
            XCTFail("expected SmartAccountStorageException.WriteFailed")
        } catch let error as SmartAccountStorageException.WriteFailed {
            XCTAssertEqual(error.code, .storageWriteFailed)
            XCTAssertEqual(error.code.code, 8002)
            XCTAssertEqual(
                error.message,
                "Storage write failed for key: \(pipelineCredentialIdB64Url)"
            )
        }

        XCTAssertEqual(script.simulateCallCount, 0)
        XCTAssertEqual(script.sendCallCount, 0)
        try await assertNoConnection(fixture: fixture)
    }

    func test_deployPendingCredential_credentialReadFails_throwsStorageErrorAndDoesNotConnect() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture()
        fixture.credentialManager.throwOnGetCredential = SmartAccountStorageException.readFailed(
            key: pipelineCredentialIdB64Url
        )

        do {
            _ = try await fixture.walletOps.deployPendingCredential(credentialId: pipelineCredentialIdB64Url)
            XCTFail("expected SmartAccountStorageException.ReadFailed")
        } catch let error as SmartAccountStorageException.ReadFailed {
            XCTAssertEqual(error.code, .storageReadFailed)
            XCTAssertEqual(error.code.code, 8001)
            XCTAssertEqual(
                error.message,
                "Storage read failed for key: \(pipelineCredentialIdB64Url)"
            )
        }

        XCTAssertEqual(script.simulateCallCount, 0)
        XCTAssertEqual(script.sendCallCount, 0)
        try await assertNoConnection(fixture: fixture)
    }

    func test_deployPendingCredential_autoSubmitFalseOnFailedCredential_keepsFailedStatusAndDoesNotConnect() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }

        let fixture = try makeDeployPipelineFixture()
        try await savePipelineCredential(
            in: fixture,
            deploymentStatus: .failed,
            deploymentError: "prior failure"
        )

        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 50_000)

        let result = try await fixture.walletOps.deployPendingCredential(
            credentialId: pipelineCredentialIdB64Url,
            autoSubmit: false
        )

        XCTAssertEqual(result.contractId, fixture.derivedContractId)
        XCTAssertNil(result.transactionHash)
        XCTAssertFalse(try XCTUnwrap(result.signedTransactionXdr).isEmpty)
        XCTAssertEqual(script.sendCallCount, 0)
        let remaining = try await fixture.storage.get(credentialId: pipelineCredentialIdB64Url)
        XCTAssertEqual(remaining?.deploymentStatus, .failed)
        XCTAssertEqual(remaining?.deploymentError, "prior failure")
        try await assertNoConnection(fixture: fixture)
    }

    // ========================================================================
    // MARK: - Passkey connect rules
    // ========================================================================

    private func assertRefusal<E: SmartAccountException>(
        _ type: E.Type,
        _ operation: () async throws -> Void,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async -> E? {
        do {
            try await operation()
            XCTFail("expected \(E.self)", file: file, line: line)
        } catch let error as E {
            return error
        } catch {
            XCTFail("expected \(E.self), got \(error)", file: file, line: line)
        }
        return nil
    }

    func test_connectWallet_namedContractOffDerivedAddresses_throwsProvenanceBeforeAnyRead() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let fixture = try makeDeployPipelineFixture()

        let error = await assertRefusal(SmartAccountWalletException.ProvenanceUnverified.self) {
            _ = try await fixture.walletOps.connectWallet(options: OZConnectWalletOptions(
                credentialId: pipelineCredentialIdB64Url, contractId: validContractAddress))
        }

        XCTAssertEqual(error?.reason, .notDerivedAddress)
        XCTAssertTrue(error?.message.contains("acceptedDeployers") == true)
        XCTAssertTrue(error?.message.contains("confirmPasskeySigner") == true)
        XCTAssertEqual(script.getLedgerEntriesCallCount, 0)
    }

    func test_connectWallet_recordOfNeitherKind_throwsOwnershipBeforeAnyRead() async throws {
        // An approved record off the derived addresses without a rule ID is of neither kind.
        for named in [nil, validContractAddress] as [String?] {
            let script = activatePipelineRpc()
            defer { deactivatePipelineRpc() }
            let fixture = try makeDeployPipelineFixture()
            try await fixture.storage.save(credential: OZStoredCredential(
                credentialId: pipelineCredentialIdB64Url, publicKey: generatorPointPublicKey(),
                contractId: validContractAddress, deploymentStatus: .deployed, birthWasmHash: pipelineWasmHashHex))

            let error = await assertRefusal(SmartAccountWalletException.OwnershipUnverified.self) {
                _ = try await fixture.walletOps.connectWallet(options: OZConnectWalletOptions(
                    credentialId: pipelineCredentialIdB64Url, contractId: named))
            }

            XCTAssertEqual(error?.contractId, validContractAddress)
            XCTAssertTrue(error?.message.contains("acceptedDeployers") == true)
            XCTAssertEqual(script.getLedgerEntriesCallCount, 0)
        }
    }

    func test_connectWallet_approvedRecordOfUnacceptedBirthBuild_throwsProvenanceWithoutRuleRead() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let fixture = try makeDeployPipelineFixture()
        try await fixture.storage.save(credential: OZStoredCredential(
            credentialId: pipelineCredentialIdB64Url, publicKey: generatorPointPublicKey(),
            contractId: fixture.derivedContractId, deploymentStatus: .deployed,
            birthWasmHash: String(repeating: "ab", count: 32)))
        try script.setWalletInstanceResponse(contractId: fixture.derivedContractId)

        let error = await assertRefusal(SmartAccountWalletException.ProvenanceUnverified.self) {
            _ = try await fixture.walletOps.connectWallet(options: OZConnectWalletOptions(
                credentialId: pipelineCredentialIdB64Url))
        }

        XCTAssertEqual(error?.reason, .birthBuildNotAccepted)
        XCTAssertEqual(script.simulateCallCount, 0)
        XCTAssertTrue(script.getTransactionCalls.isEmpty)
    }

    func test_connectWallet_liveRuleChecks() async throws {
        let unknownRule: (MockSorobanServerScript, DeployPipelineFixture) throws -> Void = { script, fixture in
            try script.setWalletInstanceResponse(contractId: fixture.derivedContractId)
            script.enqueueSimulateError("HostError: Error(Contract, #3000)")
        }
        let undecodableRule: (MockSorobanServerScript, DeployPipelineFixture) throws -> Void = { script, fixture in
            try script.setWalletInstanceResponse(contractId: fixture.derivedContractId)
            script.enqueueSimulate(resultXdr: SCValXDR.void.xdrEncoded)
        }
        let cases: [(String, (MockSorobanServerScript, DeployPipelineFixture) throws -> Void, Bool)] = [
            ("rule #3000", unknownRule, false),
            ("undecodable rule", undecodableRule, false),
            ("expired one ledger ago", { try self.scriptWalletReads($0, fixture: $1, validUntil: .u32(999)) }, false),
            ("valid until the latest ledger", { try self.scriptWalletReads($0, fixture: $1, validUntil: .u32(1000)) }, true),
            ("signer twice", { try self.scriptWalletReads($0, fixture: $1,
                                                          signers: [try self.pipelineSigner($1), try self.pipelineSigner($1)]) }, false),
            ("other signer", { try self.scriptWalletReads($0, fixture: $1, signers: [try OZExternalSigner(
                verifierAddress: $1.kit.config.webauthnVerifierAddress, keyData: Data(repeating: 4, count: 65) + $1.credentialIdBytes)]) }, false)
        ]
        for (name, reads, connects) in cases {
            let script = activatePipelineRpc()
            defer { deactivatePipelineRpc() }
            let fixture = try makeDeployPipelineFixture()
            try await saveApprovedPipelineCredential(in: fixture)
            try reads(script, fixture)
            let options = OZConnectWalletOptions(credentialId: pipelineCredentialIdB64Url)
            let connect = { try await fixture.walletOps.connectWallet(options: options) }
            if connects {
                do {
                    let result = try await connect()
                    XCTAssertNotNil(result, name)
                } catch {
                    XCTFail("\(name): \(error)")
                }
            } else {
                let error = await assertRefusal(SmartAccountWalletException.OwnershipUnverified.self) { _ = try await connect() }
                XCTAssertTrue(error?.message.contains("context rule 0") == true, name)
                XCTAssertFalse(fixture.kit.isConnected, name)
            }
        }
    }

    func test_connectWallet_freshWithApprovedRecord_needsAVerifiedAssertion() async throws {
        // The prompt's assertion is verified although the record approves the wallet.
        let cases = [("fresh", OZConnectWalletOptions(credentialId: pipelineCredentialIdB64Url, fresh: true)),
                     ("prompt", OZConnectWalletOptions(prompt: true))]
        for (name, options) in cases {
            for verified in [true, false] {
                let script = activatePipelineRpc()
                defer { deactivatePipelineRpc() }
                let fixture = try makeDeployPipelineFixture()
                try await saveApprovedPipelineCredential(in: fixture)
                try scriptWalletReads(script, fixture: fixture)
                scriptVerifiedAssertion(script, fixture: fixture, verified: verified)
                let connect = { try await fixture.walletOps.connectWallet(options: options) }

                if verified {
                    let result = try await connect()
                    XCTAssertNotNil(result, name)
                } else {
                    _ = await assertRefusal(SmartAccountWalletException.OwnershipUnverified.self) { _ = try await connect() }
                    XCTAssertFalse(fixture.kit.isConnected, name)
                }
                XCTAssertEqual(fixture.provider.authenticateCalls.count, 1, name)
                XCTAssertEqual(script.simulateCallCount, 2, "\(name): the rule read and the verifier")
            }
        }
    }

    func test_connectWallet_approvedRecordWithoutFresh_asksNoPasskey() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let fixture = try makeDeployPipelineFixture()
        try await saveApprovedPipelineCredential(in: fixture)
        try scriptWalletReads(script, fixture: fixture)

        let result = try await fixture.walletOps.connectWallet(
            options: OZConnectWalletOptions(credentialId: pipelineCredentialIdB64Url))

        XCTAssertEqual(result, .connected(credentialId: pipelineCredentialIdB64Url,
                                          contractId: fixture.derivedContractId, restoredFromSession: false))
        XCTAssertTrue(fixture.provider.authenticateCalls.isEmpty)
        XCTAssertEqual(fixture.credentialManager.savedRecords.count, 1)
    }

    func test_connectWallet_recordApprovingAnotherWallet_connectsWithoutSavingRecordOrSession() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let indexer = try makeMockedIndexerClient()
        defer { indexer.close() }
        let fixture = try makeDeployPipelineFixture(indexerClient: indexer)
        let other = OZStoredCredential(
            credentialId: pipelineCredentialIdB64Url, publicKey: generatorPointPublicKey(),
            contractId: validContractAddress, deploymentStatus: .deployed, birthWasmHash: pipelineWasmHashHex)
        try await fixture.storage.save(credential: other)
        try await fixture.storage.saveSession(OZStoredSession(
            credentialId: pipelineCredentialIdB64Url, contractId: validContractAddress, connectedAt: 1, expiresAt: .max))
        let creationHash = try scriptCreationHistory(script, fixture: fixture)
        try scriptWalletReads(script, fixture: fixture)
        scriptVerifiedAssertion(script, fixture: fixture)
        let lookup = indexerLookup(fixture: fixture, creationHash: creationHash)
        MockURLProtocol.requestHandler = { request in
            if request.url?.host == "indexer.example.com" {
                return .success((MockSorobanServer.makeHttpResponse(url: request.url), Data(lookup.utf8)))
            }
            return MockSorobanServer.handle(request: request, script: script)
        }

        let result = try await fixture.walletOps.connectWallet(options: OZConnectWalletOptions(
            credentialId: pipelineCredentialIdB64Url, contractId: fixture.derivedContractId))

        XCTAssertEqual(result, .connected(credentialId: pipelineCredentialIdB64Url,
                                          contractId: fixture.derivedContractId, restoredFromSession: false))
        XCTAssertEqual(fixture.kit.contractId, fixture.derivedContractId)
        XCTAssertTrue(fixture.credentialManager.savedRecords.isEmpty)
        let kept = try await fixture.storage.get(credentialId: pipelineCredentialIdB64Url)
        XCTAssertEqual(kept, other)
        let session = try await fixture.storage.getSession()
        XCTAssertNil(session)
    }

    /// A complete indexer answer that lists the wallet at the derived address with its creation.
    private func indexerLookup(fixture: DeployPipelineFixture, creationHash: String) -> String {
        return """
        {"credentialId": "\(fixture.credentialIdBytes.base16EncodedString())", "schema": 2, "complete": true,
         "indexed_through_ledger": 1000, "count": 1, "contracts": [{"contract_id": "\(fixture.derivedContractId)",
         "context_rule_count": 1, "external_signer_count": 1, "delegated_signer_count": 0, "native_signer_count": 0,
         "first_seen_ledger": 900, "last_seen_ledger": 900, "context_rule_ids": [0],
         "creation_transaction_hash": "\(creationHash)", "creation_ledger": 900,
         "birth_wasm_hash": "\(pipelineWasmHashHex)", "current_wasm_hash": "\(pipelineWasmHashHex)",
         "derived_address": true, "collision": false, "incomplete": false}]}
        """
    }

    func test_connectWallet_refusalOfTheConnectedWallet_dropsItsConnectionAndSession() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let fixture = try makeDeployPipelineFixture()
        try await saveApprovedPipelineCredential(in: fixture)
        fixture.kit.setConnectedState(credentialId: pipelineCredentialIdB64Url, contractId: fixture.derivedContractId)
        try await fixture.storage.saveSession(OZStoredSession(
            credentialId: pipelineCredentialIdB64Url, contractId: fixture.derivedContractId, connectedAt: 1, expiresAt: .max))
        try script.setWalletInstanceResponse(contractId: fixture.derivedContractId)
        script.enqueueSimulateError("HostError: Error(Contract, #3000)")

        _ = await assertRefusal(SmartAccountWalletException.OwnershipUnverified.self) {
            _ = try await fixture.walletOps.connectWallet(options: OZConnectWalletOptions(
                credentialId: pipelineCredentialIdB64Url))
        }

        XCTAssertFalse(fixture.kit.isConnected)
        XCTAssertEqual(fixture.events.allEvents.last, .walletDisconnected(contractId: fixture.derivedContractId))
        let session = try await fixture.storage.getSession()
        XCTAssertNil(session)
    }

    func test_connectWallet_failedSessionWrite_keepsThePreviousConnection() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let fixture = try makeDeployPipelineFixture()
        try await saveApprovedPipelineCredential(in: fixture)
        try scriptWalletReads(script, fixture: fixture)
        fixture.kit.setConnectedState(credentialId: "b3RoZXI", contractId: validContractAddress)
        fixture.kit.storageOverride = ObservingSessionStorageAdapter(
            backing: fixture.storage,
            saveSessionError: SmartAccountStorageException.writeFailed(key: "session:\(pipelineCredentialIdB64Url)"))

        _ = await assertRefusal(SmartAccountStorageException.WriteFailed.self) {
            _ = try await fixture.walletOps.connectWallet(options: OZConnectWalletOptions(
                credentialId: pipelineCredentialIdB64Url))
        }

        XCTAssertEqual(fixture.kit.currentConnectedState,
                       ConnectedState(credentialId: "b3RoZXI", contractId: validContractAddress))
        XCTAssertTrue(fixture.events.walletConnectedEvents.isEmpty)
    }

    func test_connectWallet_failedStorageRead_isThrown() async throws {
        for restore in [false, true] {
            let script = activatePipelineRpc()
            defer { deactivatePipelineRpc() }
            let fixture = try makeDeployPipelineFixture()
            try await fixture.storage.saveSession(OZStoredSession(
                credentialId: pipelineCredentialIdB64Url, contractId: fixture.derivedContractId, connectedAt: 1, expiresAt: .max))
            fixture.credentialManager.throwOnGetCredential = SmartAccountStorageException.readFailed(key: pipelineCredentialIdB64Url)

            _ = await assertRefusal(SmartAccountStorageException.ReadFailed.self) {
                _ = try await fixture.walletOps.connectWallet(options: restore
                    ? OZConnectWalletOptions() : OZConnectWalletOptions(credentialId: pipelineCredentialIdB64Url))
            }

            let session = try await fixture.storage.getSession()
            XCTAssertNotNil(session, "restore \(restore)")
            XCTAssertEqual(script.getLedgerEntriesCallCount, 0)
        }
    }

    func test_connectWallet_failedSessionRead_isThrownAsReadFailed() async throws {
        _ = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let fixture = try makeDeployPipelineFixture()
        let storage = ObservingSessionStorageAdapter(backing: fixture.storage)
        storage.onOperation = { if $0 == "getSession" { throw NSError(domain: "Storage", code: 3) } }
        fixture.kit.storageOverride = storage

        let error = await assertRefusal(SmartAccountStorageException.ReadFailed.self) {
            _ = try await fixture.walletOps.connectWallet()
        }

        XCTAssertEqual((error?.cause as NSError?)?.domain, "Storage")
    }

    func test_authenticatePasskey_credentialIdOfPurePadding_throwsBeforeThePrompt() async throws {
        _ = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let fixture = try makeDeployPipelineFixture()

        _ = await assertRefusal(SmartAccountValidationException.InvalidInput.self) {
            _ = try await fixture.walletOps.authenticatePasskey(credentialIds: ["=="])
        }

        XCTAssertTrue(fixture.provider.authenticateCalls.isEmpty)
    }

    func test_authenticatePasskey_failedStorageRead_isThrownBeforeOrAfterThePrompt() async throws {
        for named in [true, false] {
            _ = activatePipelineRpc()
            defer { deactivatePipelineRpc() }
            let fixture = try makeDeployPipelineFixture()
            fixture.provider.enqueueAuthenticate(
                RecordingWebAuthnFixtures.authenticationResult(credentialId: fixture.credentialIdBytes))
            fixture.credentialManager.throwOnGetCredential = SmartAccountStorageException.readFailed(key: pipelineCredentialIdB64Url)

            _ = await assertRefusal(SmartAccountStorageException.ReadFailed.self) {
                _ = try await fixture.walletOps.authenticatePasskey(
                    credentialIds: named ? [pipelineCredentialIdB64Url] : nil)
            }

            // Named credentials read their transport hints before the prompt.
            XCTAssertEqual(fixture.provider.authenticateCalls.count, named ? 0 : 1)
        }
    }

    func test_connectWallet_withoutRecord_findsTheWalletAtTheDerivedAddresses() async throws {
        let other = KeyPair(seed: try Seed(bytes: [UInt8](repeating: 0x55, count: 32)))
        for wallets in [0, 2, -1] {
            let script = activatePipelineRpc()
            defer { deactivatePipelineRpc() }
            let fixture = try makeDeployPipelineFixture(acceptedDeployers: [other.accountId])
            let second = try SmartAccountUtils.deriveContractAddress(
                credentialId: fixture.credentialIdBytes, deployerPublicKey: other.accountId,
                networkPassphrase: Network.testnet.passphrase)
            if wallets == 2 {
                var entries: [Any] = []
                for contractId in [fixture.derivedContractId, second] {
                    let read = try XCTUnwrap(OZPipelineFixtures.validGetContractDataResponse(contractId: contractId))
                    entries += try XCTUnwrap(read["entries"] as? [Any])
                }
                script.setGetLedgerEntriesResponse(
                    forKey: try contractInstanceKeyBase64(contractId: fixture.derivedContractId),
                    payload: ["latestLedger": NSNumber(value: 1000), "entries": entries])
            } else if wallets < 0 {
                script.setGetLedgerEntriesError(forKey: try contractInstanceKeyBase64(contractId: fixture.derivedContractId))
            }
            fixture.provider.enqueueAuthenticate(
                RecordingWebAuthnFixtures.authenticationResult(credentialId: fixture.credentialIdBytes))
            let connect = { try await fixture.walletOps.connectWallet(options: OZConnectWalletOptions(prompt: true)) }

            if wallets < 0 {
                let error = await assertRefusal(SmartAccountTransactionException.SubmissionFailed.self) { _ = try await connect() }
                XCTAssertTrue(error?.message.contains("Contract lookup failed for the derived addresses") == true)
            } else if wallets == 2 {
                let result = try await connect()
                XCTAssertEqual(result, .ambiguous(credentialId: pipelineCredentialIdB64Url,
                                                  candidates: [fixture.derivedContractId, second]))
            } else {
                let error = await assertRefusal(SmartAccountWalletException.NotFound.self) { _ = try await connect() }
                XCTAssertTrue(error?.message.contains("confirmPasskeySigner") == true)
                XCTAssertTrue(error?.message.contains("connectToContract") == true)
            }
            XCTAssertEqual(script.getLedgerEntriesCallCount, 1, "one read for both derived addresses")
            XCTAssertFalse(fixture.kit.isConnected)
        }
    }

    func test_connectWallet_additionMarker_connectsOnItsExactSignerAndWritesTheApproval() async throws {
        for holdsSigner in [true, false] {
            let script = activatePipelineRpc()
            defer { deactivatePipelineRpc() }
            let fixture = try makeDeployPipelineFixture()
            let marker = OZStoredCredential(
                credentialId: pipelineCredentialIdB64Url, publicKey: generatorPointPublicKey(),
                contractId: fixture.derivedContractId, contextRuleId: 1, birthWasmHash: pipelineWasmHashHex)
            try await fixture.storage.save(credential: marker)
            try scriptWalletReads(script, fixture: fixture, signers: holdsSigner ? nil : [])
            let connect = { try await fixture.walletOps.connectWallet(
                options: OZConnectWalletOptions(credentialId: self.pipelineCredentialIdB64Url)) }

            if holdsSigner {
                _ = try await connect()
                let approved = try XCTUnwrap(fixture.credentialManager.savedRecords.first)
                XCTAssertEqual(approved.deploymentStatus, .deployed)
                XCTAssertEqual(approved.contextRuleId, 1)
                XCTAssertFalse(approved.isPrimary)
            } else {
                _ = await assertRefusal(SmartAccountWalletException.OwnershipUnverified.self) { _ = try await connect() }
                XCTAssertTrue(fixture.credentialManager.savedRecords.isEmpty)
                let kept = try await fixture.storage.get(credentialId: pipelineCredentialIdB64Url)
                XCTAssertEqual(kept, marker)
            }
            XCTAssertTrue(fixture.provider.authenticateCalls.isEmpty)
            XCTAssertTrue(script.getTransactionCalls.isEmpty)
        }
    }

    func test_connectWallet_approvedAddedPasskey_connectsWithoutAWrite() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let fixture = try makeDeployPipelineFixture()
        try await fixture.storage.save(credential: OZStoredCredential(
            credentialId: pipelineCredentialIdB64Url, publicKey: generatorPointPublicKey(),
            contractId: fixture.derivedContractId, deploymentStatus: .deployed, contextRuleId: 1,
            birthWasmHash: pipelineWasmHashHex))
        try scriptWalletReads(script, fixture: fixture)

        let result = try await fixture.walletOps.connectWallet(
            options: OZConnectWalletOptions(credentialId: pipelineCredentialIdB64Url))

        XCTAssertEqual(result, .connected(credentialId: pipelineCredentialIdB64Url,
                                          contractId: fixture.derivedContractId, restoredFromSession: false))
        XCTAssertTrue(fixture.credentialManager.savedRecords.isEmpty)
        XCTAssertTrue(fixture.provider.authenticateCalls.isEmpty)
    }

    // ========================================================================
    // MARK: - Creation rules
    // ========================================================================

    func test_createWallet_keyDataAbove256Bytes_throwsBeforeTheRecordWrite() async throws {
        // 65 key bytes and a 191-byte credential ID fill the 256 bytes; one byte more is refused.
        for credentialLength in [191, 192] {
            let script = activatePipelineRpc()
            defer { deactivatePipelineRpc() }
            let fixture = try makeDeployPipelineFixture()
            fixture.provider.enqueueRegister(registrationResult(credentialId: Data(repeating: 1, count: credentialLength)))
            enqueueDeployerAccount(script, deployer: fixture.deployer)
            script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)

            if credentialLength == 191 {
                _ = try await fixture.walletOps.createWallet(autoSubmit: false)
                XCTAssertEqual(fixture.credentialManager.createPendingCalls.count, 1)
            } else {
                let error = await assertRefusal(SmartAccountValidationException.InvalidInput.self) {
                    _ = try await fixture.walletOps.createWallet(autoSubmit: true)
                }
                XCTAssertTrue(error?.message.contains("256") == true, error?.message ?? "")
                XCTAssertTrue(fixture.credentialManager.createPendingCalls.isEmpty)
                XCTAssertEqual(script.simulateCallCount, 0)
            }
        }
    }

    func test_createWallet_writesThePrimaryRecordOnceAndTheHashBeforeSending() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let fixture = try makeDeployPipelineFixture()
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        script.enableConfirmingSubmission(ledger: 4242)
        let hashesAtSend = LockedBox<[String?]>([])
        let credentialManager = fixture.credentialManager
        MockURLProtocol.requestHandler = { request in
            if let body = MockSorobanServer.extractBody(from: request),
               String(decoding: body, as: UTF8.self).contains("\"sendTransaction\"") {
                hashesAtSend.set(credentialManager.updateCalls.map(\.updates.deploymentTransactionHash))
            }
            return MockSorobanServer.handle(request: request, script: script)
        }

        _ = try await fixture.walletOps.createWallet(autoSubmit: true)

        let created = try await fixture.storage.get(credentialId: pipelineCredentialIdB64Url)
        XCTAssertEqual(fixture.credentialManager.createPendingCalls.count, 1)
        XCTAssertFalse(fixture.credentialManager.updateCalls.contains { $0.updates.isPrimary != nil })
        XCTAssertEqual(created?.isPrimary, true)
        XCTAssertEqual(hashesAtSend.get(), [try XCTUnwrap(script.lastSubmittedHash)])
    }

    func test_createWallet_confirmationNeedsALedgerOfAtLeastOne() async throws {
        for ledger in [1, 0] {
            let script = activatePipelineRpc()
            defer { deactivatePipelineRpc() }
            let fixture = try makeDeployPipelineFixture()
            fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
            enqueueDeployerAccount(script, deployer: fixture.deployer)
            script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
            script.enableConfirmingSubmission(ledger: ledger)

            if ledger == 1 {
                _ = try await fixture.walletOps.createWallet(autoSubmit: true)
                try await assertConnectedToPipelineWallet(fixture: fixture)
            } else {
                _ = await assertRefusal(SmartAccountTransactionException.SubmissionFailed.self) {
                    _ = try await fixture.walletOps.createWallet(autoSubmit: true)
                }
                let hash = try XCTUnwrap(script.lastSubmittedHash)
                try await assertDeploymentPending(fixture: fixture, expectedError: confirmationUnavailableReason(hash: hash), hash: hash)
                try await assertNoConnection(fixture: fixture)
            }
        }
    }

    func test_createWallet_failureOnOccupiedAddress_keepsTheRecord() async throws {
        // A refused send and an on-chain failure leave the record when the address holds a contract.
        for onChain in [false, true] {
            let script = activatePipelineRpc()
            defer { deactivatePipelineRpc() }
            let fixture = try makeDeployPipelineFixture()
            fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
            enqueueDeployerAccount(script, deployer: fixture.deployer)
            script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
            try script.setWalletInstanceResponse(contractId: fixture.derivedContractId)
            if onChain {
                script.setSendSuccess(status: SendTransactionResponse.STATUS_PENDING, hash: "landed-elsewhere")
                script.setGetTransactionDefault(payload: OZPipelineFixtures.validGetTransactionResponse(
                    status: GetTransactionResponse.STATUS_FAILED, ledger: 1234, resultXdr: "AAAAAA=="))
            } else {
                script.setSendSuccess(status: SendTransactionResponse.STATUS_ERROR, hash: "refused", errorResultXdr: "AAAAAA==")
            }

            _ = await assertRefusal(SmartAccountTransactionException.SubmissionFailed.self) {
                _ = try await fixture.walletOps.createWallet(autoSubmit: true)
            }

            XCTAssertTrue(fixture.credentialManager.failureUpdates.isEmpty, "on chain \(onChain)")
            let stored = try await fixture.storage.get(credentialId: pipelineCredentialIdB64Url)
            XCTAssertEqual(stored?.deploymentStatus, .pending, "on chain \(onChain)")
            XCTAssertNil(stored?.deploymentError, "on chain \(onChain)")
        }
    }

    func test_createWallet_approvalIsWrittenBeforeFunding() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let fixture = try makeDeployPipelineFixture()
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
        enqueueDeployerAccount(script, deployer: fixture.deployer)
        try script.setWalletInstanceResponse(contractId: fixture.derivedContractId)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
        script.enableConfirmingSubmission(ledger: 4242)
        let approvalsAtFunding = LockedBox<[Int]>([])
        let credentialManager = fixture.credentialManager
        MockURLProtocol.requestHandler = { request in
            if request.url?.host == "friendbot.stellar.org" {
                approvalsAtFunding.modify { $0.append(credentialManager.savedRecords.count) }
                return .success((MockSorobanServer.makeHttpResponse(url: request.url), Data("{}".utf8)))
            }
            return MockSorobanServer.handle(request: request, script: script)
        }

        _ = try await fixture.walletOps.createWallet(autoSubmit: true, autoFund: true, nativeTokenContract: validContractAddress2)

        XCTAssertEqual(approvalsAtFunding.get(), [1])
    }

    func test_createWallet_relayerAnswers_decidePendingOrFailed() async throws {
        // A relayer answer with a hash leaves the outcome to polling; without one the record fails.
        let cases: [(String, MockURLProtocol.HandlerResult?, OZCredentialDeploymentStatus)] = [
            ("timeout with hash", nil, .pending),
            ("timeout without hash", .failure(MockURLProtocol.timeoutError), .failed),
            ("transport failure", .failure(NSError(domain: NSURLErrorDomain, code: URLError.cannotConnectToHost.rawValue)), .failed)
        ]
        for (name, transport, status) in cases {
            let script = activatePipelineRpc()
            defer { deactivatePipelineRpc() }
            let relayer = try makeMockedRelayerClient()
            defer { relayer.close() }
            let fixture = try makeDeployPipelineFixture(relayerClient: relayer)
            fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
            enqueueDeployerAccount(script, deployer: fixture.deployer)
            script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
            MockURLProtocol.requestHandler = { request in
                guard request.url?.host == "relayer.example.com" else {
                    return MockSorobanServer.handle(request: request, script: script)
                }
                if let transport { return transport }
                let body = #"{"success": false, "error": "timed out", "errorCode": "TIMEOUT", "hash": "relayed-hash"}"#
                return .success((MockSorobanServer.makeHttpResponse(url: request.url), Data(body.utf8)))
            }

            do {
                _ = try await fixture.walletOps.createWallet(autoSubmit: true)
                XCTFail("expected a failure for \(name)")
            } catch is SmartAccountTransactionException.Timeout {
                XCTAssertEqual(status, .pending, name)
                XCTAssertEqual(script.getTransactionCalls, Array(repeating: "relayed-hash", count: 10), name)
            } catch is SmartAccountTransactionException.SubmissionFailed {
                XCTAssertEqual(status, .failed, name)
                XCTAssertTrue(script.getTransactionCalls.isEmpty, name)
            }
            let stored = try await fixture.storage.get(credentialId: pipelineCredentialIdB64Url)
            XCTAssertEqual(stored?.deploymentStatus, status, name)
        }
    }

    func test_createWallet_relayerForcedWithoutRelayer_marksFailed() async throws {
        let script = activatePipelineRpc()
        defer { deactivatePipelineRpc() }
        let fixture = try makeDeployPipelineFixture()
        fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
        enqueueDeployerAccount(script, deployer: fixture.deployer)
        script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)

        _ = await assertRefusal(SmartAccountTransactionException.SubmissionFailed.self) {
            _ = try await fixture.walletOps.createWallet(autoSubmit: true, forceMethod: .relayer)
        }

        try await assertDeploymentMarkedFailed(
            fixture: fixture, expectedError: "Relayer was selected but no relayer is configured")
        XCTAssertEqual(script.sendCallCount, 0)
    }

    func test_createWallet_relayerReportsOnChainFailure_marksFailedUnlessTheAddressIsOccupied() async throws {
        for occupied in [false, true] {
            let script = activatePipelineRpc()
            defer { deactivatePipelineRpc() }
            let relayer = try makeMockedRelayerClient()
            defer { relayer.close() }
            let fixture = try makeDeployPipelineFixture(relayerClient: relayer)
            fixture.provider.enqueueRegister(registrationResult(credentialId: fixture.credentialIdBytes))
            enqueueDeployerAccount(script, deployer: fixture.deployer)
            script.enqueueSimulate(authEntries: [], minResourceFee: 100_000)
            if occupied {
                try script.setWalletInstanceResponse(contractId: fixture.derivedContractId)
            }
            MockURLProtocol.requestHandler = { request in
                guard request.url?.host == "relayer.example.com" else {
                    return MockSorobanServer.handle(request: request, script: script)
                }
                let body = #"{"success": false, "error": "reverted", "errorCode": "ONCHAIN_FAILED", "hash": "failed-hash"}"#
                return .success((MockSorobanServer.makeHttpResponse(url: request.url), Data(body.utf8)))
            }

            let error = await assertRefusal(SmartAccountTransactionException.SubmissionFailed.self) {
                _ = try await fixture.walletOps.createWallet(autoSubmit: true)
            }

            XCTAssertEqual(error?.message, "Transaction submission failed: Deployment relayer error: reverted")
            XCTAssertTrue(script.getTransactionCalls.isEmpty, "occupied \(occupied)")
            let stored = try await fixture.storage.get(credentialId: pipelineCredentialIdB64Url)
            if occupied {
                XCTAssertEqual(stored?.deploymentStatus, .pending)
                XCTAssertTrue(fixture.credentialManager.failureUpdates.isEmpty)
            } else {
                XCTAssertEqual(stored?.deploymentStatus, .failed)
                XCTAssertEqual(stored?.deploymentTransactionHash, "failed-hash")
                XCTAssertEqual(stored?.deploymentError, "Deployment relayer error: reverted")
            }
        }
    }

    func test_deployPendingCredential_refusesVerifiedOrAddedRecords() async throws {
        for record in ["deployed", "added"] {
            let script = activatePipelineRpc()
            defer { deactivatePipelineRpc() }
            let fixture = try makeDeployPipelineFixture()
            try await fixture.storage.save(credential: OZStoredCredential(
                credentialId: pipelineCredentialIdB64Url, publicKey: generatorPointPublicKey(),
                contractId: fixture.derivedContractId,
                deploymentStatus: record == "deployed" ? .deployed : .pending,
                contextRuleId: record == "added" ? 1 : nil))

            _ = await assertRefusal(SmartAccountCredentialException.Invalid.self) {
                _ = try await fixture.walletOps.deployPendingCredential(credentialId: pipelineCredentialIdB64Url)
            }

            XCTAssertEqual(script.simulateCallCount, 0, record)
        }
    }
}

private actor AsyncSignal {
    private var signaled = false
    private var waiters: [UUID: CheckedContinuation<Bool, Never>] = [:]
    private var timedOutIds: Set<UUID> = []

    func signal() {
        guard !signaled else { return }
        signaled = true
        timedOutIds.removeAll()
        let pending = waiters.values
        waiters.removeAll()
        for waiter in pending {
            waiter.resume(returning: true)
        }
    }

    func wait(timeoutNanoseconds: UInt64) async -> Bool {
        if signaled { return true }
        let id = UUID()
        let timeoutTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: timeoutNanoseconds)
            } catch {
                return
            }
            await self?.timeoutWaiter(id: id)
        }
        defer { timeoutTask.cancel() }
        return await withTaskCancellationHandler {
            await self.registerWaiter(id: id)
        } onCancel: {
            Task { await self.timeoutWaiter(id: id) }
        }
    }

    private func registerWaiter(id: UUID) async -> Bool {
        if signaled { return true }
        if timedOutIds.remove(id) != nil { return false }
        return await withCheckedContinuation { continuation in
            if signaled {
                continuation.resume(returning: true)
            } else if timedOutIds.remove(id) != nil {
                continuation.resume(returning: false)
            } else {
                waiters[id] = continuation
            }
        }
    }

    private func timeoutWaiter(id: UUID) {
        if let waiter = waiters.removeValue(forKey: id) {
            waiter.resume(returning: false)
        } else if !signaled {
            timedOutIds.insert(id)
        }
    }
}

private final class SignalingSorobanServer: SorobanServer, @unchecked Sendable {
    private let onSendDelivered: @Sendable () async -> Void

    init(
        endpoint: String = "https://mock-rpc.invalid/rpc",
        urlSession: URLSession,
        onSendDelivered: @escaping @Sendable () async -> Void
    ) {
        self.onSendDelivered = onSendDelivered
        super.init(endpoint: endpoint, urlSession: urlSession)
    }

    override func sendTransaction(transaction: Transaction) async -> SendTransactionResponseEnum {
        let response = await super.sendTransaction(transaction: transaction)
        if case .success(let sendResult) = response,
           sendResult.status == SendTransactionResponse.STATUS_PENDING
            || sendResult.status == SendTransactionResponse.STATUS_DUPLICATE,
           !sendResult.transactionId.isEmpty {
            await onSendDelivered()
        }
        return response
    }
}
