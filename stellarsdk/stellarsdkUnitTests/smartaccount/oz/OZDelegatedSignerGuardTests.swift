//
//  OZDelegatedSignerGuardTests.swift
//  stellarsdkUnitTests
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import XCTest
@testable import stellarsdk

/// The delegated signer guard (GHSA-jpg9-m7w4-c7wc): a delegated signer the SDK adds, or signs
/// an addition of, must be a Stellar account other than the shared default deployer, and never
/// the wallet itself. Signers that are already on chain are read without a check.
final class OZDelegatedSignerGuardTests: XCTestCase {

    private let wallet = "CDLZFC3SYJYDZT7K67VZ75HPJVIEUVNIXF47ZG2FB2RMQQVU2HHGCYSC"
    private let otherContract = "CAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD2KM"
    private let verifier = "CB26VN37RCVNTHJZDEPK6IRO2MMTS3Z2IEO5JD5BINY2OOJ5KKJG7NKY"
    private let account = "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ"

    /// The SEP-23 muxed account of `account` with id 0.
    private let muxedAccount = "MA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVAAAAAAAAAAAAAJLK"

    /// A SEP-23 muxed contract address (`W…`).
    private let muxedContract = "WA3D5KRYM6CB7OWQ6TWYRR3Z4T7GNZLKERYNZGGA5SOAOPIFY6YQGAAAAAAAAAPCIA6IG"

    private let claimableBalance = "BAAD6DBUX6J22DMZOHIEZTEQ64CVCHEDRKWZONFEUL5Q26QD7R76RGR4TU"
    private let liquidityPool = "LA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJUPJN"

    private var passkeyKey: Data {
        var bytes = [UInt8](repeating: 0x42, count: 65)
        bytes[0] = SmartAccountConstants.uncompressedPubkeyPrefix
        return Data(bytes)
    }

    // MARK: - Raw signer values and calls

    private func address(_ strKey: String) throws -> SCAddressXDR {
        return try SCAddressXDR.fromXdrJsonValue(.string(strKey))
    }

    private func delegated(_ strKey: String) throws -> SCValXDR {
        return OZPipelineFixtures.rawDelegatedSigner(try address(strKey))
    }

    private func external(_ keyData: Data, verifierAddress: String? = nil) throws -> SCValXDR {
        return OZPipelineFixtures.rawExternalSigner(try address(verifierAddress ?? verifier), keyData: keyData)
    }

    private func call(_ target: String, _ functionName: String, _ args: [SCValXDR]) throws -> SorobanAuthorizedFunctionXDR {
        return .contractFn(
            InvokeContractArgsXDR(contractAddress: try SCAddressXDR(contractId: target), functionName: functionName, args: args)
        )
    }

    private func addSigner(_ signer: SCValXDR, target: String? = nil) throws -> SorobanAuthorizedFunctionXDR {
        return try call(target ?? wallet, "add_signer", [.u32(0), signer])
    }

    private func batchAddSigner(_ signers: [SCValXDR]) throws -> SorobanAuthorizedFunctionXDR {
        return try call(wallet, "batch_add_signer", [.u32(0), .vec(signers)])
    }

    private func addContextRule(_ signers: SCValXDR) throws -> SorobanAuthorizedFunctionXDR {
        return try call(wallet, "add_context_rule", [.vec([.symbol("Default")]), .string("rule"), .void, signers, .map([])])
    }

    private func entry(
        _ function: SorobanAuthorizedFunctionXDR,
        subInvocations: [SorobanAuthorizedInvocationXDR] = []
    ) throws -> SorobanAuthorizationEntryXDR {
        let credentials = SorobanAddressCredentialsXDR(
            address: try SCAddressXDR(contractId: wallet),
            nonce: 1,
            signatureExpirationLedger: 0,
            signature: .void
        )
        return SorobanAuthorizationEntryXDR(
            credentials: .address(credentials),
            rootInvocation: SorobanAuthorizedInvocationXDR(function: function, subInvocations: subInvocations)
        )
    }

    private func check(_ function: SorobanAuthorizedFunctionXDR) async throws {
        try await requireValidAddedSigners(entry: try entry(function), walletContractId: wallet)
    }

    private func defaultDeployer() async throws -> String {
        return try await OZSmartAccountConfig.createDefaultDeployer().accountId
    }

    private func contractDelegateMessage(_ strKey: String) -> String {
        return "A delegated signer must be a Stellar account (G-address), got: \(strKey). Delegating to a contract can let anyone authorize the account."
    }

    private func ownDelegateMessage() -> String {
        return "The smart account \(wallet) cannot be its own delegated signer"
    }

    private func deployerMessage(_ deployer: String) -> String {
        return "The shared default deployer \(deployer) cannot be a delegated signer: its secret derives from a public string, so anyone could authorize the account through it"
    }

    /// Runs `block` and asserts it throws an error of type `E` whose message contains `expected`.
    private func assertThrows<E: SmartAccountException>(
        _ type: E.Type,
        containing expected: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ block: () async throws -> Void
    ) async {
        do {
            try await block()
            XCTFail("expected \(E.self) containing \"\(expected)\"", file: file, line: line)
        } catch let error as E {
            XCTAssertTrue(error.message.contains(expected), "unexpected message: \(error.message)", file: file, line: line)
        } catch {
            XCTFail("expected \(E.self), got \(error)", file: file, line: line)
        }
    }

    // MARK: - requireValidAddedSigners

    func test_rawAddSigner_contractDelegate_isRefusedNamingIt() async {
        await assertThrows(SmartAccountValidationException.InvalidAddress.self, containing: contractDelegateMessage(otherContract)) {
            try await self.check(try self.addSigner(try self.delegated(self.otherContract)))
        }
    }

    func test_rawAddSigner_walletAsItsOwnDelegate_isRefused() async {
        await assertThrows(SmartAccountValidationException.InvalidInput.self, containing: ownDelegateMessage()) {
            try await self.check(try self.addSigner(try self.delegated(self.wallet)))
        }
    }

    func test_rawAddSigner_defaultDeployer_isRefused() async throws {
        let deployer = try await defaultDeployer()
        await assertThrows(SmartAccountValidationException.InvalidInput.self, containing: deployerMessage(deployer)) {
            try await self.check(try self.addSigner(try self.delegated(deployer)))
        }
    }

    func test_rawAddSigner_accountDelegateAndExternalSigner_pass() async throws {
        try await check(try addSigner(try delegated(account)))
        try await check(try addSigner(try external(passkeyKey)))
    }

    func test_rawAddSigner_externalSignerWithOversizedKey_isRefused() async {
        await assertThrows(
            SmartAccountValidationException.InvalidInput.self,
            containing: "External signer key data cannot exceed \(OZConstants.maxExternalKeySize) bytes, got: 257"
        ) {
            try await self.check(try self.addSigner(try self.external(Data(count: 257))))
        }
    }

    func test_rawAddSigner_externalSignerAtTheKeySizeLimit_passes() async throws {
        try await check(try addSigner(try external(Data(count: OZConstants.maxExternalKeySize))))
    }

    func test_rawBatchAddSigner_oneContractDelegateAmongAccounts_isRefused() async throws {
        await assertThrows(SmartAccountValidationException.InvalidAddress.self, containing: contractDelegateMessage(otherContract)) {
            try await self.check(try self.batchAddSigner([try self.delegated(self.account), try self.delegated(self.otherContract)]))
        }
        try await check(try batchAddSigner([try delegated(account), try external(passkeyKey)]))
    }

    func test_rawAddContextRule_signersArgument_isChecked() async throws {
        await assertThrows(SmartAccountValidationException.InvalidAddress.self, containing: contractDelegateMessage(otherContract)) {
            try await self.check(try self.addContextRule(.vec([try self.delegated(self.otherContract)])))
        }
        try await check(try addContextRule(.vec([try delegated(account)])))
    }

    // The raw path applies the contract's and the kit's rules to the signer fields, not the
    // checks of the typed signers.

    func test_rawExternalSignerWithEmptyKeyData_passesInEverySignerAddingCall() async throws {
        let empty = try external(Data())
        try await check(try addSigner(empty))
        try await check(try batchAddSigner([empty]))
        try await check(try addContextRule(.vec([empty])))
    }

    func test_rawExternalSignerWithAnAccountVerifier_passes() async throws {
        try await check(try addSigner(try external(passkeyKey, verifierAddress: account)))
    }

    func test_rawDelegatedMuxedAccount_isRefusedByTheAccountRule() async {
        await assertThrows(SmartAccountValidationException.InvalidAddress.self, containing: contractDelegateMessage(muxedAccount)) {
            try await self.check(try self.addSigner(try self.delegated(self.muxedAccount)))
        }
    }

    func test_rawDelegatedMuxedContract_isRefusedAsAnUnsupportedAddressType() async {
        await assertThrows(
            SmartAccountValidationException.InvalidInput.self,
            containing: "Delegated signer address has an unsupported address type: SC_ADDRESS_TYPE_MUXED_CONTRACT, got: \(muxedContract)"
        ) {
            try await self.check(try self.addSigner(try self.delegated(self.muxedContract)))
        }
    }

    func test_rawExternalVerifierMuxedContract_isRefusedAsAnUnsupportedAddressType() async throws {
        let signer = try external(passkeyKey, verifierAddress: muxedContract)
        for function in [try addSigner(signer), try batchAddSigner([signer]), try addContextRule(.vec([signer]))] {
            await assertThrows(
                SmartAccountValidationException.InvalidInput.self,
                containing: "External signer verifier address has an unsupported address type: SC_ADDRESS_TYPE_MUXED_CONTRACT, got: \(muxedContract)"
            ) {
                try await self.check(function)
            }
        }
    }

    func test_rawSignerAddressTypesTheKitConverts_pass() async throws {
        for verifierAddress in [account, verifier, muxedAccount, claimableBalance, liquidityPool] {
            try await check(try addSigner(try external(passkeyKey, verifierAddress: verifierAddress)))
        }
        try await check(try addSigner(try delegated(account)))
    }

    func test_rawAddSigner_nestedInASubInvocation_isRefusedOnGenericPath() async throws {
        let nested = SorobanAuthorizedInvocationXDR(
            function: try call(otherContract, "route", []),
            subInvocations: [
                SorobanAuthorizedInvocationXDR(function: try addSigner(try delegated(otherContract)), subInvocations: [])
            ]
        )
        await assertInvalidInput(OZPipelineFixtures.genericMutationMessage) {
            try self.checkGuard(try self.entry(try self.call(self.otherContract, "execute", []), subInvocations: [nested]))
        }
    }

    func test_rawAddSigner_underACreateContractInvocation_isRefusedOnGenericPath() async throws {
        let deploy = SorobanAuthorizedFunctionXDR.createContractV2HostFn(try createContractV2Args())
        let nested = SorobanAuthorizedInvocationXDR(function: try addSigner(try delegated(otherContract)), subInvocations: [])
        try await requireValidAddedSigners(entry: try entry(deploy), walletContractId: wallet)
        await assertInvalidInput(OZPipelineFixtures.genericMutationMessage) {
            try self.checkGuard(try self.entry(deploy, subInvocations: [nested]))
        }
    }

    func test_rawAddSigner_onAnotherContract_isIgnored() async throws {
        try await check(try addSigner(try delegated(otherContract), target: otherContract))
    }

    func test_otherWalletFunctions_areIgnored() async throws {
        try await check(try call(wallet, "remove_signer", [.u32(0), try delegated(otherContract)]))
    }

    func test_rawCallWithAFunctionNameThatIsNotUTF8_isIgnored() async throws {
        let args: [SCValXDR] = [.u32(0), try delegated(otherContract)]
        await assertThrows(SmartAccountValidationException.InvalidAddress.self, containing: contractDelegateMessage(otherContract)) {
            try await self.check(try self.call(self.wallet, "add_signer", args))
        }
        let name = Data("add_signer".utf8) + Data([0xFF])
        try await check(.contractFn(
            InvokeContractArgsXDR(contractAddress: try SCAddressXDR(contractId: wallet), functionName: name, args: args)
        ))
    }

    func test_rawListArgumentThatIsNoVec_isRefusedNamingTheCall() async throws {
        await assertThrows(
            SmartAccountValidationException.InvalidInput.self,
            containing: "batch_add_signer on \(wallet) carries SCV_U32 at argument 1, where a Vec of signers is expected"
        ) {
            try await self.check(try self.call(self.wallet, "batch_add_signer", [.u32(0), .u32(5)]))
        }
        await assertThrows(
            SmartAccountValidationException.InvalidInput.self,
            containing: "add_context_rule on \(wallet) carries SCV_STRING at argument 3, where a Vec of signers is expected"
        ) {
            try await self.check(try self.addContextRule(.string("signers")))
        }
    }

    func test_rawCallWithoutTheSignerArgument_isLeftToTheContract() async throws {
        try await check(try call(wallet, "add_signer", [.u32(0)]))
        try await check(try call(wallet, "add_context_rule", [.vec([.symbol("Default")])]))
    }

    func test_rawVecWithoutValue_countsAsEmpty() async throws {
        try await check(try call(wallet, "batch_add_signer", [.u32(0), .vec(nil)]))
    }

    func test_rawMalformedSigner_isRefused() async {
        await assertThrows(
            SmartAccountTransactionException.SigningFailed.self,
            containing: "Delegated signer second element is not an Address"
        ) {
            try await self.check(try self.addSigner(.vec([.symbol("Delegated")])))
        }
        await assertThrows(SmartAccountTransactionException.SigningFailed.self, containing: "Signer ScVal is not a non-empty Vec") {
            try await self.check(try self.addSigner(.u32(1)))
        }
        await assertThrows(SmartAccountTransactionException.SigningFailed.self, containing: "Signer ScVal is not a non-empty Vec") {
            try await self.check(try self.addSigner(.vec([])))
        }
        await assertThrows(SmartAccountTransactionException.SigningFailed.self, containing: "First element of signer Vec is not a Symbol") {
            try await self.check(try self.addSigner(.vec([.u32(0)])))
        }
        await assertThrows(SmartAccountTransactionException.SigningFailed.self, containing: "External signer Vec must hold an Address and Bytes") {
            try await self.check(try self.addSigner(.vec([.symbol("External"), .address(try SCAddressXDR(contractId: self.verifier))])))
        }
        await assertThrows(SmartAccountTransactionException.SigningFailed.self, containing: "Unknown signer type tag: 'Native'") {
            try await self.check(try self.addSigner(.vec([.symbol("Native")])))
        }
    }

    func test_rawSignerThatIsNoVec_isRefusedShowingTheValue() async throws {
        let cases: [(SCValXDR, String)] = [
            (.string("say \"hi\"\né"), #"string("say \"hi\"\né")"#),
            (.string(Data([0xFF, 0xFE]) + Data(" abc".utf8)), #"string("\xff\xfe abc")"#),
            (.u32(7), "u32(7)"),
        ]
        for (signer, shown) in cases {
            do {
                try await check(try addSigner(signer))
                XCTFail("expected SigningFailed for \(shown)")
            } catch let error as SmartAccountTransactionException.SigningFailed {
                XCTAssertEqual(error.message, "Transaction signing failed: Signer ScVal is not a non-empty Vec, got: \(shown)")
            }
        }
    }

    func test_rawSignerWithANestedString_isRefusedShowingTheString() async throws {
        let delegatedReason = "Transaction signing failed: Delegated signer second element is not an Address, got: "
        let externalReason = "Transaction signing failed: External signer Vec must hold an Address and Bytes, got: "
        let cases: [(signer: SCValXDR, message: String)] = [
            (.vec([.symbol("Delegated"), .string("x")]),
             delegatedReason + #"vec(Optional([stellarsdk.SCValXDR.symbol("Delegated"), stellarsdk.SCValXDR.string("x")]))"#),
            (.vec([.symbol("Delegated"), .string(Data([0xff]))]),
             delegatedReason + #"vec(Optional([stellarsdk.SCValXDR.symbol("Delegated"), stellarsdk.SCValXDR.string("\xff")]))"#),
            (.vec([.symbol("External"), .string("x")]),
             externalReason + #"vec(Optional([stellarsdk.SCValXDR.symbol("External"), stellarsdk.SCValXDR.string("x")]))"#),
            (.vec([.symbol("External"), .string(Data([0xff]))]),
             externalReason + #"vec(Optional([stellarsdk.SCValXDR.symbol("External"), stellarsdk.SCValXDR.string("\xff")]))"#),
        ]
        for testCase in cases {
            do {
                try await check(try addSigner(testCase.signer))
                XCTFail("expected SigningFailed for \(testCase.message)")
            } catch let error as SmartAccountTransactionException.SigningFailed {
                XCTAssertEqual(error.message, testCase.message)
            }
        }
    }

    // MARK: - requireValidSigners (typed signers)

    func test_typedSigners_contractWalletOrDefaultDeployer_areRefused() async throws {
        let deployer = try await defaultDeployer()
        await assertThrows(SmartAccountValidationException.InvalidAddress.self, containing: contractDelegateMessage(otherContract)) {
            try await requireValidSigners([try OZDelegatedSigner(address: self.otherContract)], walletContractId: self.wallet)
        }
        await assertThrows(SmartAccountValidationException.InvalidInput.self, containing: ownDelegateMessage()) {
            try await requireValidSigners([try OZDelegatedSigner(address: self.wallet)], walletContractId: self.wallet)
        }
        await assertThrows(SmartAccountValidationException.InvalidInput.self, containing: deployerMessage(deployer)) {
            try await requireValidSigners([try OZDelegatedSigner(address: deployer)], walletContractId: self.wallet)
        }
    }

    func test_typedSigners_accountDelegateAndExternalSigner_pass() async throws {
        try await requireValidSigners(
            [try OZDelegatedSigner(address: account), try OZExternalSigner(verifierAddress: verifier, keyData: passkeyKey)],
            walletContractId: wallet
        )
    }

    // MARK: - Manager entry points

    /// A connected kit on the mock RPC whose deployer account resolves and whose first
    /// simulation fails with `simulation reached`.
    private func kitReachingSimulation(script: MockSorobanServerScript) throws -> MockOZSmartAccountKit {
        let deployer = try KeyPair.generateRandomKeyPair()
        let kit = MockOZSmartAccountKit(config: try config(deployer: deployer), sorobanServer: MockSorobanServer.makeMockedSorobanServer())
        kit.configuredDeployer = deployer
        kit.setConnectedState(credentialId: "test-credential-id", contractId: wallet)
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 1)
        script.enqueueSimulateError("simulation reached")
        return kit
    }

    private func config(
        deployer: KeyPair? = nil,
        webauthnProvider: WebAuthnProvider? = nil,
        storage: OZStorageAdapter = OZInMemoryStorageAdapter()
    ) throws -> OZSmartAccountConfig {
        return try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: "1b5f4534a76322da2ad7c745f6900857a6802b0ca79850c35a03561df997785a",
            webauthnVerifierAddress: verifier,
            deployerKeypair: deployer,
            webauthnProvider: webauthnProvider,
            storage: storage
        )
    }

    private func assertNoRequest(_ script: MockSorobanServerScript, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(script.getLedgerEntriesCallCount, 0, "no account or ledger read", file: file, line: line)
        XCTAssertEqual(script.simulateCallCount, 0, "no simulation", file: file, line: line)
        XCTAssertEqual(script.getLatestLedgerCallCount, 0, "no latest ledger read", file: file, line: line)
        XCTAssertEqual(script.sendCallCount, 0, "no submission", file: file, line: line)
    }

    func test_addDelegated_contractWalletOrDefaultDeployer_isRefusedBeforeAnyRequest() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        let kit = try kitReachingSimulation(script: script)
        let deployer = try await defaultDeployer()

        await assertThrows(SmartAccountValidationException.InvalidAddress.self, containing: contractDelegateMessage(otherContract)) {
            _ = try await kit.signerManager.addDelegated(contextRuleId: 0, address: self.otherContract)
        }
        await assertThrows(SmartAccountValidationException.InvalidInput.self, containing: ownDelegateMessage()) {
            _ = try await kit.signerManager.addDelegated(contextRuleId: 0, address: self.wallet)
        }
        await assertThrows(SmartAccountValidationException.InvalidInput.self, containing: deployerMessage(deployer)) {
            _ = try await kit.signerManager.addDelegated(contextRuleId: 0, address: deployer)
        }
        assertNoRequest(script)
    }

    func test_addDelegated_accountAddress_reachesSimulation() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        let kit = try kitReachingSimulation(script: script)

        await assertThrows(SmartAccountTransactionException.SimulationFailed.self, containing: "simulation reached") {
            _ = try await kit.signerManager.addDelegated(contextRuleId: 0, address: self.account)
        }
        XCTAssertEqual(script.simulateCallCount, 1)
    }

    func test_addContextRule_refusedDelegates_areRefusedBeforeAnyRequest() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        let manager = OZContextRuleManager(kit: try kitReachingSimulation(script: script))
        let passkey = try OZExternalSigner(verifierAddress: verifier, keyData: passkeyKey)
        let deployer = try await defaultDeployer()
        let refusals: [(OZDelegatedSigner, String)] = [
            (try OZDelegatedSigner(address: otherContract), contractDelegateMessage(otherContract)),
            (try OZDelegatedSigner(address: wallet), ownDelegateMessage()),
            (try OZDelegatedSigner(address: deployer), deployerMessage(deployer))
        ]
        for (refused, expected) in refusals {
            do {
                _ = try await manager.addContextRule(contextType: .defaultRule, name: "rule", signers: [passkey, refused])
                XCTFail("expected a refusal of \(refused.address)")
            } catch let error as SmartAccountValidationException {
                XCTAssertTrue(error.message.contains(expected), "unexpected message: \(error.message)")
                XCTAssertEqual(
                    error is SmartAccountValidationException.InvalidAddress,
                    refused.address == otherContract,
                    "a contract delegate is an InvalidAddress, the wallet and the deployer an InvalidInput"
                )
            }
        }
        assertNoRequest(script)
    }

    func test_addContextRule_accountDelegate_reachesSimulation() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        let manager = OZContextRuleManager(kit: try kitReachingSimulation(script: script))

        await assertThrows(SmartAccountTransactionException.SimulationFailed.self, containing: "simulation reached") {
            _ = try await manager.addContextRule(
                contextType: .defaultRule,
                name: "rule",
                signers: [try OZDelegatedSigner(address: self.account)]
            )
        }
        XCTAssertEqual(script.simulateCallCount, 1)
    }

    // MARK: - Signing pipelines refuse before any signer

    private let target = "CDCYWK73YTYFJZZSJ5V7EDFNHYBG4QN3VUNG2IGD27KJDDPNCZKBCBXK"

    private var noopHostFunction: HostFunctionXDR {
        get throws {
            return .invokeContract(InvokeContractArgsXDR(contractAddress: try SCAddressXDR(contractId: target), functionName: "noop", args: []))
        }
    }

    private func benignWalletEntry() throws -> SorobanAuthorizationEntryXDR {
        return try OZPipelineFixtures.addressCredentialsAuthEntry(contractAddress: wallet, targetContract: target)
    }

    /// Root wallet mutation calls that add a contract delegate: `add_signer` and `batch_add_signer`.
    private func refusedRootWalletCalls() throws -> [(functionName: String, args: [SCValXDR], entry: SorobanAuthorizationEntryXDR)] {
        let contractDelegate = try delegated(otherContract)
        let calls: [(String, [SCValXDR])] = [
            ("add_signer", [.u32(0), contractDelegate]),
            ("batch_add_signer", [.u32(0), .vec([try delegated(account), contractDelegate])])
        ]
        return try calls.map { functionName, args in
            (functionName, args, try OZPipelineFixtures.walletCallAuthEntry(wallet: wallet, functionName: functionName, args: args))
        }
    }

    /// An `add_context_rule` adding a contract delegate, nested under a call to another contract.
    private func refusedNestedWalletEntry() throws -> SorobanAuthorizationEntryXDR {
        return try OZPipelineFixtures.walletCallAuthEntry(
            wallet: wallet,
            target: target,
            functionName: "execute",
            args: [],
            subInvocations: [
                SorobanAuthorizedInvocationXDR(function: try addContextRule(.vec([try delegated(otherContract)])), subInvocations: [])
            ]
        )
    }

    /// `refused` alone, after a benign wallet entry, and after a foreign account entry.
    private func entryOrders(for refused: SorobanAuthorizationEntryXDR, foreignAccount: String) throws -> [[SorobanAuthorizationEntryXDR]] {
        return [
            [refused],
            [try benignWalletEntry(), refused],
            [try OZPipelineFixtures.accountAuthEntry(accountId: foreignAccount, target: target), refused]
        ]
    }

    /// Scripts the deployer account, a first simulation returning `entries` and the wallet's code.
    private func enqueueSimulation(_ entries: [SorobanAuthorizationEntryXDR], deployer: KeyPair, script: MockSorobanServerScript) throws {
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 1)
        script.enqueueSimulate(authEntries: entries)
        try script.setWalletInstanceResponse(contractId: wallet, executable: OZAuthDigestWasm.v080)
    }

    /// A kit connected to `wallet` through a stored passkey whose first simulation returns `entries`.
    private func passkeyKit(
        script: MockSorobanServerScript,
        simulating entries: [SorobanAuthorizationEntryXDR]
    ) async throws -> (kit: MockOZSmartAccountKit, provider: RecordingWebAuthnProvider) {
        let provider = RecordingWebAuthnProvider()
        let storage = OZInMemoryStorageAdapter()
        let credentialId = "aGVsbG8tc21hcnQtYWNjb3VudA"
        try await storage.save(credential: OZStoredCredential(credentialId: credentialId, publicKey: passkeyKey, contractId: wallet))
        let deployer = try KeyPair.generateRandomKeyPair()
        let kit = MockOZSmartAccountKit(
            config: try config(deployer: deployer, webauthnProvider: provider, storage: storage),
            sorobanServer: MockSorobanServer.makeMockedSorobanServer()
        )
        kit.configuredDeployer = deployer
        kit.setConnectedState(credentialId: credentialId, contractId: wallet)
        try enqueueSimulation(entries, deployer: deployer, script: script)
        return (kit, provider)
    }

    /// A kit connected to `wallet` with `walletAdapter` and `ed25519Adapter` as external signers
    /// whose first simulation returns `entries`.
    private func externalSignerKit(
        script: MockSorobanServerScript,
        walletAdapter: OZRecordingWalletAdapter,
        ed25519Adapter: OZRecordingEd25519Adapter,
        simulating entries: [SorobanAuthorizationEntryXDR]
    ) throws -> MockOZSmartAccountKit {
        let deployer = try KeyPair.generateRandomKeyPair()
        let kit = MockOZSmartAccountKit(config: try config(deployer: deployer), sorobanServer: MockSorobanServer.makeMockedSorobanServer())
        kit.configuredDeployer = deployer
        kit.setConnectedState(credentialId: "test-cred", contractId: wallet)
        kit.externalSignersOverride = OZExternalSignerManager(
            networkPassphrase: Network.testnet.passphrase,
            walletAdapter: walletAdapter,
            ed25519Adapter: ed25519Adapter
        )
        try enqueueSimulation(entries, deployer: deployer, script: script)
        return kit
    }

    func test_adminContractCall_rawContractDelegate_isRefusedBeforeAnyPasskey() async throws {
        for rootCall in try refusedRootWalletCalls() {
            for (index, entries) in try entryOrders(for: rootCall.entry, foreignAccount: account).enumerated() {
                let script = MockSorobanServerScript()
                MockSorobanServer.activate(script: script)
                defer {
                    MockSorobanServer.deactivate()
                    MockURLProtocol.reset()
                }
                let (kit, provider) = try await passkeyKit(script: script, simulating: entries)

                await assertThrows(SmartAccountValidationException.InvalidAddress.self, containing: contractDelegateMessage(otherContract)) {
                    _ = try await OZTransactionOperations(kit: kit).adminContractCall(
                        target: self.wallet,
                        targetFn: rootCall.functionName,
                        targetArgs: rootCall.args
                    )
                }
                let label = "\(rootCall.functionName) order \(index)"
                XCTAssertEqual(provider.authenticateCalls.count, 0, "no passkey for \(label)")
                XCTAssertEqual(try script.walletInstanceReadCount(contractId: wallet), 0, "no instance read for \(label)")
                XCTAssertEqual(script.simulateCallCount, 1, "no re-simulation for \(label)")
            }
        }
    }

    func test_submit_nestedAddContextRule_isRefusedOnGenericPathBeforeAnyPasskey() async throws {
        for (index, entries) in try entryOrders(for: try refusedNestedWalletEntry(), foreignAccount: account).enumerated() {
            let script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            defer {
                MockSorobanServer.deactivate()
                MockURLProtocol.reset()
            }
            let (kit, provider) = try await passkeyKit(script: script, simulating: entries)

            await assertInvalidInput(OZPipelineFixtures.genericMutationMessage) {
                _ = try await OZTransactionOperations(kit: kit).submit(hostFunction: try self.noopHostFunction, auth: [])
            }
            XCTAssertEqual(provider.authenticateCalls.count, 0, "no passkey for nested order \(index)")
            XCTAssertEqual(try script.walletInstanceReadCount(contractId: wallet), 0, "no instance read for nested order \(index)")
            XCTAssertEqual(script.simulateCallCount, 1, "no re-simulation for nested order \(index)")
        }
    }

    func test_multiSignerAdminContractCall_rawContractDelegate_isRefusedBeforeAnySigner() async throws {
        let ed25519Adapter = try OZRecordingEd25519Adapter()
        let walletAdapter = try OZRecordingWalletAdapter()
        for rootCall in try refusedRootWalletCalls() {
            for (index, entries) in try entryOrders(for: rootCall.entry, foreignAccount: walletAdapter.address).enumerated() {
                let script = MockSorobanServerScript()
                MockSorobanServer.activate(script: script)
                defer {
                    MockSorobanServer.deactivate()
                    MockURLProtocol.reset()
                }
                let kit = try externalSignerKit(
                    script: script,
                    walletAdapter: walletAdapter,
                    ed25519Adapter: ed25519Adapter,
                    simulating: entries
                )

                await assertThrows(SmartAccountValidationException.InvalidAddress.self, containing: contractDelegateMessage(otherContract)) {
                    _ = try await OZMultiSignerManager(kit: kit).multiSignerAdminContractCall(
                        target: self.wallet,
                        targetFn: rootCall.functionName,
                        targetArgs: rootCall.args,
                        selectedSigners: [
                            .wallet(accountId: walletAdapter.address),
                            .ed25519(verifierAddress: self.verifier, publicKey: ed25519Adapter.publicKey)
                        ]
                    )
                }
                let label = "\(rootCall.functionName) order \(index)"
                XCTAssertEqual(walletAdapter.preimages.count, 0, "no wallet signature for \(label)")
                XCTAssertEqual(ed25519Adapter.digests.count, 0, "no Ed25519 signature for \(label)")
                XCTAssertEqual(try script.walletInstanceReadCount(contractId: wallet), 0, "no instance read for \(label)")
                XCTAssertEqual(script.simulateCallCount, 1, "no re-simulation for \(label)")
            }
        }
    }

    func test_submitWithMultipleSigners_nestedAddContextRule_isRefusedOnGenericPathBeforeAnySigner() async throws {
        let ed25519Adapter = try OZRecordingEd25519Adapter()
        let walletAdapter = try OZRecordingWalletAdapter()
        for (index, entries) in try entryOrders(for: try refusedNestedWalletEntry(), foreignAccount: walletAdapter.address).enumerated() {
            let script = MockSorobanServerScript()
            MockSorobanServer.activate(script: script)
            defer {
                MockSorobanServer.deactivate()
                MockURLProtocol.reset()
            }
            let kit = try externalSignerKit(
                script: script,
                walletAdapter: walletAdapter,
                ed25519Adapter: ed25519Adapter,
                simulating: entries
            )

            await assertInvalidInput(OZPipelineFixtures.genericMutationMessage) {
                _ = try await OZMultiSignerManager(kit: kit).submitWithMultipleSigners(
                    hostFunction: try self.noopHostFunction,
                    selectedSigners: [
                        .wallet(accountId: walletAdapter.address),
                        .ed25519(verifierAddress: self.verifier, publicKey: ed25519Adapter.publicKey)
                    ]
                )
            }
            XCTAssertEqual(walletAdapter.preimages.count, 0, "no wallet signature for nested order \(index)")
            XCTAssertEqual(ed25519Adapter.digests.count, 0, "no Ed25519 signature for nested order \(index)")
            XCTAssertEqual(try script.walletInstanceReadCount(contractId: wallet), 0, "no instance read for nested order \(index)")
            XCTAssertEqual(script.simulateCallCount, 1, "no re-simulation for nested order \(index)")
        }
    }

    // MARK: - Reads stay open

    func test_listContextRules_ruleWithAContractDelegate_parses() async throws {
        let script = MockSorobanServerScript()
        MockSorobanServer.activate(script: script)
        defer {
            MockSorobanServer.deactivate()
            MockURLProtocol.reset()
        }
        let deployer = try KeyPair.generateRandomKeyPair()
        let kit = MockOZSmartAccountKit(config: try config(deployer: deployer), sorobanServer: MockSorobanServer.makeMockedSorobanServer())
        kit.configuredDeployer = deployer
        kit.setConnectedState(credentialId: "test-credential-id", contractId: wallet)
        script.setGetAccountResponse(accountId: deployer.accountId, sequence: 1)
        let rule: SCValXDR = .map([
            SCMapEntryXDR(key: .symbol("context_type"), val: .vec([.symbol("Default")])),
            SCMapEntryXDR(key: .symbol("id"), val: .u32(0)),
            SCMapEntryXDR(key: .symbol("name"), val: .string("legacy")),
            SCMapEntryXDR(key: .symbol("policies"), val: .vec([])),
            SCMapEntryXDR(key: .symbol("policy_ids"), val: .vec([])),
            SCMapEntryXDR(key: .symbol("signer_ids"), val: .vec([.u32(0)])),
            SCMapEntryXDR(key: .symbol("signers"), val: .vec([try delegated(otherContract)])),
            SCMapEntryXDR(key: .symbol("valid_until"), val: .void)
        ])
        script.enqueueSimulate(resultXdr: SCValXDR.u32(1).xdrEncoded ?? "")
        script.enqueueSimulate(resultXdr: rule.xdrEncoded ?? "")

        let rules = try await OZContextRuleManager(kit: kit).listContextRules()
        XCTAssertEqual(rules.count, 1)
        XCTAssertEqual(rules.first?.signers.count, 1)
        XCTAssertEqual((rules.first?.signers.first as? OZDelegatedSigner)?.address, otherContract)
    }

    func test_delegatedSignerType_holdsAContractAddress() throws {
        XCTAssertEqual(try OZDelegatedSigner(address: otherContract).address, otherContract)
    }

    // MARK: - Address rule and wallet mutation guard

    private static let allWalletMutationNames: [String] = [
        "execute",
        "upgrade",
        "add_policy",
        "remove_policy",
        "add_signer",
        "remove_signer",
        "add_context_rule",
        "remove_context_rule",
        "batch_add_signer",
        "update_context_rule_name",
        "update_context_rule_valid_until"
    ]

    /// Runs the wallet mutation guard over `authEntry` of `wallet`; a `nil` host function is the
    /// generic path.
    private func checkGuard(_ authEntry: SorobanAuthorizationEntryXDR, host: HostFunctionXDR? = nil, accepted: [String] = []) throws {
        try requireWalletMutationIntent(entry: authEntry, walletContractId: wallet, adminHostFunction: host, acceptedWasmHashes: accepted)
    }

    private func invokeHostFunction(_ target: String, _ functionName: String, _ args: [SCValXDR] = []) throws -> HostFunctionXDR {
        return .invokeContract(
            InvokeContractArgsXDR(contractAddress: try SCAddressXDR(contractId: target), functionName: functionName, args: args)
        )
    }

    private func walletContractIdPreimage() throws -> ContractIDPreimageXDR {
        return .fromAddress(
            ContractIDPreimageFromAddressXDR(address: try SCAddressXDR(contractId: wallet), salt: WrappedData32(Data(count: 32)))
        )
    }

    /// The arguments of a deployment from `wallet`.
    private func createContractV2Args(constructorArgs: [SCValXDR] = []) throws -> CreateContractV2ArgsXDR {
        return CreateContractV2ArgsXDR(
            contractIDPreimage: try walletContractIdPreimage(),
            executable: .wasm(WrappedData32(Data(repeating: 1, count: 32))),
            constructorArgs: constructorArgs
        )
    }

    private func createContractV1Function() throws -> SorobanAuthorizedFunctionXDR {
        return .createContractHostFn(
            CreateContractArgsXDR(
                contractIDPreimage: try walletContractIdPreimage(),
                executable: .wasm(WrappedData32(Data(repeating: 1, count: 32)))
            )
        )
    }

    /// An `upgrade` entry of `wallet` with `args` and the matching host function.
    private func upgradeCall(_ args: [SCValXDR]) throws -> (entry: SorobanAuthorizationEntryXDR, host: HostFunctionXDR) {
        return (try entry(try call(wallet, "upgrade", args)), try invokeHostFunction(wallet, "upgrade", args))
    }

    func test_requireAccountOrContractAddress_acceptsAccountAndContract_refusesOtherArms() async throws {
        XCTAssertEqual(try requireAccountOrContractAddress(try address(account), field: "Test field"), account)
        XCTAssertEqual(try requireAccountOrContractAddress(try address(wallet), field: "Test field"), wallet)

        let refused: [(SCAddressXDR, String)] = [
            (try address(muxedAccount), "scAddressTypeMuxedAccount"),
            (try address(claimableBalance), "scAddressTypeClaimableBalance"),
            (try address(liquidityPool), "scAddressTypeLiquidityPool"),
            (try address(muxedContract), "scAddressTypeMuxedContract")
        ]
        for (addr, typeName) in refused {
            await assertInvalidInput("Auth entry credential address has an unsupported address type: \(typeName)") {
                _ = try requireAccountOrContractAddress(addr, field: "Auth entry credential address")
            }
        }
    }

    func test_guard_genericPath_everyMutationNameAsRoot_isRefused() async throws {
        for name in Self.allWalletMutationNames {
            let authEntry = try entry(try call(wallet, name, []))
            await assertInvalidInput(OZPipelineFixtures.genericMutationMessage) {
                try self.checkGuard(authEntry)
            }
        }
    }

    func test_guard_genericPath_nestedMutations_areRefused() async throws {
        let depthTwo = try entry(
            try call(otherContract, "outer", []),
            subInvocations: [
                SorobanAuthorizedInvocationXDR(
                    function: try call(otherContract, "middle", []),
                    subInvocations: [
                        SorobanAuthorizedInvocationXDR(function: try call(wallet, "add_policy", []), subInvocations: [])
                    ]
                )
            ]
        )
        let underCreateV1 = try entry(
            try createContractV1Function(),
            subInvocations: [
                SorobanAuthorizedInvocationXDR(function: try call(wallet, "remove_policy", []), subInvocations: [])
            ]
        )
        let underCreateV2 = try entry(
            .createContractV2HostFn(try createContractV2Args()),
            subInvocations: [
                SorobanAuthorizedInvocationXDR(function: try call(wallet, "remove_signer", []), subInvocations: [])
            ]
        )
        for authEntry in [depthTwo, underCreateV1, underCreateV2] {
            await assertInvalidInput(OZPipelineFixtures.genericMutationMessage) {
                try self.checkGuard(authEntry)
            }
        }
    }

    func test_guard_genericPath_nonMutations_pass() throws {
        for name in Self.allWalletMutationNames {
            try checkGuard(try entry(try call(otherContract, name, [])))
        }
        try checkGuard(try entry(try call(wallet, "get_context_rule", [.u32(0)])))
        try checkGuard(try entry(try call(wallet, "Add_signer", [])))
        try checkGuard(
            try entry(
                .createContractV2HostFn(
                    try createContractV2Args(constructorArgs: [
                        .symbol("add_signer"),
                        .string("upgrade"),
                        .address(try SCAddressXDR(contractId: wallet))
                    ])
                )
            )
        )
    }

    func test_guard_adminPath_matchingRootMutation_passesWithNonMutationSubInvocations() throws {
        let args: [SCValXDR] = [.u32(0), .string("Ops")]
        let hostFn = try invokeHostFunction(wallet, "update_context_rule_name", args)
        try checkGuard(try entry(try call(wallet, "update_context_rule_name", args)), host: hostFn)

        let withBenignChildren = try entry(
            try call(wallet, "update_context_rule_name", args),
            subInvocations: [
                SorobanAuthorizedInvocationXDR(function: try call(otherContract, "add_signer", []), subInvocations: []),
                SorobanAuthorizedInvocationXDR(function: try call(wallet, "get_context_rule", [.u32(0)]), subInvocations: []),
                SorobanAuthorizedInvocationXDR(function: .createContractV2HostFn(try createContractV2Args()), subInvocations: [])
            ]
        )
        try checkGuard(withBenignChildren, host: hostFn)
    }

    func test_guard_adminPath_nestedOrMultipleMutations_areRefused() async throws {
        let nestedUnderOther = try entry(
            try call(otherContract, "route", []),
            subInvocations: [
                SorobanAuthorizedInvocationXDR(function: try call(wallet, "add_signer", []), subInvocations: [])
            ]
        )
        let executeWithChildUpgrade = try entry(
            try call(wallet, "execute", []),
            subInvocations: [
                SorobanAuthorizedInvocationXDR(function: try call(wallet, "upgrade", []), subInvocations: [])
            ]
        )
        let cases = [
            (nestedUnderOther, try invokeHostFunction(otherContract, "route")),
            (executeWithChildUpgrade, try invokeHostFunction(wallet, "execute"))
        ]
        for (authEntry, hostFn) in cases {
            await assertInvalidInput(OZPipelineFixtures.nestedOrMultipleMutationMessage) {
                try self.checkGuard(authEntry, host: hostFn)
            }
        }
    }

    func test_guard_adminPath_createContractHostFunction_isRefused() async throws {
        let rootMutation = try entry(try call(wallet, "remove_signer", [.u32(0), .u32(1)]))
        let createHostFn = HostFunctionXDR.createContractV2(try createContractV2Args())
        await assertInvalidInput(OZPipelineFixtures.nonInvokeAdminHostFunctionMessage) {
            try self.checkGuard(rootMutation, host: createHostFn)
        }
    }

    func test_guard_adminPath_mismatchedHostFunction_isRefusedInAllFourCases() async throws {
        let rootArgs: [SCValXDR] = [.u32(0), .u32(1)]
        let rootMutation = try entry(try call(wallet, "remove_signer", rootArgs))
        let mismatchedHostFunctions: [HostFunctionXDR] = [
            try invokeHostFunction(otherContract, "remove_signer", rootArgs),
            try invokeHostFunction(wallet, "remove_policy", rootArgs),
            try invokeHostFunction(wallet, "remove_signer", [.u32(0), .u32(2)]),
            try invokeHostFunction(wallet, "remove_signer", [.u32(0)])
        ]
        for hostFn in mismatchedHostFunctions {
            await assertInvalidInput(OZPipelineFixtures.mismatchedAdminHostFunctionMessage) {
                try self.checkGuard(rootMutation, host: hostFn)
            }
        }
    }

    func test_guard_adminPath_withoutMutation_passesWithAnyHostFunction() throws {
        let benign = try entry(try call(otherContract, "transfer", [.u32(1)]))
        let hostFunctions: [HostFunctionXDR] = [
            .createContractV2(try createContractV2Args()),
            .uploadContractWasm(Data([0x00, 0x61, 0x73, 0x6d])),
            try invokeHostFunction(wallet, "remove_signer", [.u32(0), .u32(1)])
        ]
        for hostFn in hostFunctions {
            try checkGuard(benign, host: hostFn)
        }
    }

    func test_guard_unsupportedInvocationTargetAddress_isRefusedOnBothPaths() async throws {
        let adminHostFn = try invokeHostFunction(otherContract, "noop")
        let targets: [(SCAddressXDR, String)] = [
            (try address(muxedContract), "scAddressTypeMuxedContract"),
            (try address(claimableBalance), "scAddressTypeClaimableBalance")
        ]
        for (targetAddr, typeName) in targets {
            let authEntry = try entry(.contractFn(InvokeContractArgsXDR(contractAddress: targetAddr, functionName: "noop", args: [])))
            for hostFn in [nil, adminHostFn] {
                await assertInvalidInput("Authorized invocation target has an unsupported address type: \(typeName)") {
                    try self.checkGuard(authEntry, host: hostFn)
                }
            }
        }

        // Depth-first order: a grandchild of the first child is visited before the second child.
        let deepUnsupported = SorobanAuthorizedInvocationXDR(
            function: try call(otherContract, "first", []),
            subInvocations: [
                SorobanAuthorizedInvocationXDR(
                    function: .contractFn(InvokeContractArgsXDR(contractAddress: try address(liquidityPool), functionName: "deep", args: [])),
                    subInvocations: []
                )
            ]
        )
        let siblingUnsupported = SorobanAuthorizedInvocationXDR(
            function: .contractFn(InvokeContractArgsXDR(contractAddress: try address(muxedAccount), functionName: "second", args: [])),
            subInvocations: []
        )
        let tree = try entry(try call(otherContract, "root", []), subInvocations: [deepUnsupported, siblingUnsupported])
        await assertInvalidInput("Authorized invocation target has an unsupported address type: scAddressTypeLiquidityPool") {
            try self.checkGuard(tree)
        }
    }

    func test_guard_upgrade_missingOrNonBytesHash_isRefused() async throws {
        let walletAddr = try SCAddressXDR(contractId: wallet)
        for args: [SCValXDR] in [[], [.string(OZAuthDigestWasm.v080Hex), .address(walletAddr)]] {
            let upgrade = try upgradeCall(args)
            await assertInvalidInput("The upgrade target must be a 32-byte WASM hash.") {
                try self.checkGuard(upgrade.entry, host: upgrade.host, accepted: [OZAuthDigestWasm.v080Hex])
            }
        }
    }

    func test_guard_upgrade_wrongHashLength_isRefused() async throws {
        let walletAddr = try SCAddressXDR(contractId: wallet)
        for length in [31, 33] {
            let upgrade = try upgradeCall([.bytes(Data(repeating: 0x11, count: length)), .address(walletAddr)])
            await assertInvalidInput("newWasmHash must be a 32-byte hash (got \(length) bytes)") {
                try self.checkGuard(upgrade.entry, host: upgrade.host, accepted: [OZAuthDigestWasm.v080Hex])
            }
        }
    }

    func test_guard_upgrade_unacceptedHash_isRefusedWithLowercaseHex() async throws {
        let unknownHex = String(repeating: "ab", count: 32)
        let upgrade = try upgradeCall([.bytes(Data(repeating: 0xAB, count: 32)), .address(try SCAddressXDR(contractId: wallet))])
        await assertInvalidInput(
            "newWasmHash \(unknownHex) is not in `acceptedWasmHashes`, so the SDK would refuse to connect to the wallet after the upgrade"
        ) {
            try self.checkGuard(upgrade.entry, host: upgrade.host, accepted: [OZAuthDigestWasm.v080Hex])
        }
    }

    func test_guard_upgrade_acceptedHashAndWalletOperator_passesIncludingUppercaseConfigHash() throws {
        let acceptedBytes = try Data(base16Encoded: OZAuthDigestWasm.v080Hex)
        let upgrade = try upgradeCall([.bytes(acceptedBytes), .address(try SCAddressXDR(contractId: wallet))])
        try checkGuard(upgrade.entry, host: upgrade.host, accepted: [OZAuthDigestWasm.v080Hex])

        let upperConfig = try OZSmartAccountConfig(
            rpcUrl: "https://mock-rpc.invalid/rpc",
            networkPassphrase: Network.testnet.passphrase,
            accountWasmHash: OZAuthDigestWasm.v080Hex.uppercased(),
            webauthnVerifierAddress: verifier,
            acceptedWasmHashes: [OZAuthDigestWasm.v080Hex.uppercased()]
        )
        try checkGuard(upgrade.entry, host: upgrade.host, accepted: upperConfig.acceptedWasmHashes)
    }

    func test_guard_upgrade_invalidOperator_isRefused() async throws {
        let acceptedBytes = try Data(base16Encoded: OZAuthDigestWasm.v080Hex)
        let argCases: [[SCValXDR]] = [
            [.bytes(acceptedBytes)],
            [.bytes(acceptedBytes), .string(wallet)],
            [.bytes(acceptedBytes), .address(try SCAddressXDR(contractId: otherContract))],
            [.bytes(acceptedBytes), .address(try SCAddressXDR(accountId: account))]
        ]
        for args in argCases {
            let upgrade = try upgradeCall(args)
            await assertInvalidInput("The upgrade operator must be the wallet itself.") {
                try self.checkGuard(upgrade.entry, host: upgrade.host, accepted: [OZAuthDigestWasm.v080Hex])
            }
        }
    }

    func test_guard_upgrade_muxedContractOperator_isRefusedWithAddressTypeMessage() async throws {
        let acceptedBytes = try Data(base16Encoded: OZAuthDigestWasm.v080Hex)
        let upgrade = try upgradeCall([.bytes(acceptedBytes), .address(try address(muxedContract))])
        await assertInvalidInput("Upgrade operator has an unsupported address type: scAddressTypeMuxedContract") {
            try self.checkGuard(upgrade.entry, host: upgrade.host, accepted: [OZAuthDigestWasm.v080Hex])
        }
    }
}
