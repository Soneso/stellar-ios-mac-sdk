//
//  OZAuthDigestLiveIntegrationTests.swift
//  stellarsdkIntegrationTests
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import XCTest
@testable import stellarsdk

private let server = SorobanServer(endpoint: testnetRpcUrl)

/// Signing, deploying and connecting OpenZeppelin stellar-accounts wallets on testnet.
///
/// The signing cases deploy a wallet with one signer on the Default rule and fund it with the native
/// asset. The network accepts a transfer only when the signer signed the digest that the code of the
/// wallet checks.
///
/// - Case A: a passkey signer from `createWallet`, a transfer through `transfer`.
/// - Case B: an Ed25519 External signer, a transfer through `multiSignerTransfer`.
/// - Case C: a Delegated signer, a transfer through `multiSignerTransfer`.
/// - Case D: as B. The signer adds a `CallContract` rule for the native asset contract with a second
///   Ed25519 signer and a spending limit. The second signer transfers under the limit with this rule
///   selected explicitly, and a transfer over the limit is rejected.
/// - Case E: as B. The signer adds a `CreateContractExternalRef` rule with a second Ed25519 signer,
///   which deploys a contract by that reference. The kit resolves the rule.
/// - Case F: the `auth_digest` view of the wallet returns the digest that case B signed.
///
/// Cases E and F need stellar-accounts 0.8.0. The other cases also run on wallets of 0.7.0.
///
/// Further tests cover the accepted account code, admin calls, deployments with the shared deployer
/// and with a `deployerSigner`, the relayer, the indexer, the creation history, and connecting with
/// passkeys that a device holds no approval for.
final class OZAuthDigestLiveIntegrationTests: XCTestCase {

    /// A wallet with the auth entry its Ed25519 signer signed in a confirmed transaction.
    private struct SignedWalletEntry {
        let walletId: String
        let source: KeyPair
        let entry: SorobanAuthorizationEntryXDR
        let ed25519PublicKey: Data
    }

    /// A 0.8.0 wallet, the device that created it, and the second passkey this device added.
    private struct AddedPasskeyWallet {
        let deployer: KeyPair
        let provider: SoftwareP256WebAuthnProvider
        let storage: OZInMemoryStorageAdapter
        let created: OZCreateWalletResult
        let creationLedger: Int
        let added: OZAddPasskeySignerResult
    }

    /// A 0.7.0 wallet that was created with `policies`.
    private struct PolicySetWallet {
        let deployer: KeyPair
        let provider: SoftwareP256WebAuthnProvider
        let policies: [String: SCValXDR]
        let created: OZCreateWalletResult
        let creationLedger: Int
    }

    /// The wallets that tests connect to by prompt, once the indexer lists both as complete. The
    /// tests share them and the one long wait, and change neither wallet.
    private static let indexedWallets = Task {
        async let addedPasskeyWallet = createAddedPasskeyWallet()
        async let policySetWallet = createPolicySetWallet()
        let (addedPasskey, policySet) = try await (addedPasskeyWallet, policySetWallet)

        async let addedPasskeyIndexed: Void = awaitIndexed(
            wallet: addedPasskey.created.contractId,
            credentialId: addedPasskey.created.credentialId,
            createdIn: addedPasskey.creationLedger
        )
        async let policySetIndexed: Void = awaitIndexed(
            wallet: policySet.created.contractId,
            credentialId: policySet.created.credentialId,
            createdIn: policySet.creationLedger
        )
        _ = try await (addedPasskeyIndexed, policySetIndexed)
        return (addedPasskey: addedPasskey, policySet: policySet)
    }

    /// Spending limit of case D: 10 XLM in stroops per day.
    private let spendingLimitStroops = "100000000"
    private let spendingPeriodLedgers: UInt32 = 17_280

    // ========================================================================
    // MARK: - 0.8.0 cases
    // ========================================================================

    func testV080CaseA_passkeyTransfer() async throws {
        try await caseA(OZTestnet.v080)
    }

    func testSharedDefaultDeployer_createsWalletThroughRelayer() async throws {
        try await withKit(OZTestnet.v080, webauthnProvider: SoftwareP256WebAuthnProvider(), relayerUrl: OZTestnet.relayerUrl) { kit in
            let created = try await kit.walletOperations.createWallet(userName: "Shared deployer", autoSubmit: true)
            XCTAssertNil(created.signedTransactionXdr)
            XCTAssertNotNil(created.relayerPayload)
            _ = try await server.successfulTransaction(try XCTUnwrap(created.transactionHash))
            let connected = try await kit.walletOperations.connectToContract(contractId: created.contractId)
            XCTAssertEqual(connected.contractId, created.contractId)
        }
    }

    func testDeployerSigner_refusesOneSignature_thenRetryWithTwoDeploys() async throws {
        let (deployer, signers) = try await multiSignatureDeployer()
        let signer = LocalDeployerSigner(address: deployer.accountId, keyPairs: [signers[0]])
        try await withKit(OZTestnet.v080, deployerSigner: signer, webauthnProvider: SoftwareP256WebAuthnProvider(),
                          relayerUrl: OZTestnet.relayerUrl) { kit in
            do {
                _ = try await kit.walletOperations.createWallet(userName: "Deployer signer", autoSubmit: true)
                XCTFail("The network accepted one signature below the medium threshold")
            } catch let error as SmartAccountTransactionException.SubmissionFailed {
                XCTAssertEqual(error.message, "Transaction submission failed: Deployment relayer error: Submission simulation failed")
            }
            let pending = try await kit.credentialManager.getPendingCredentials()
            let refused = try XCTUnwrap(pending.first)
            XCTAssertEqual(refused.deploymentStatus, .failed)
            XCTAssertFalse(kit.isConnected)

            // The network checks the signatures in ascending order of the raw public keys.
            signer.keyPairs = signers.sorted { $0.publicKey.bytes.lexicographicallyPrecedes($1.publicKey.bytes) }
            let deployed = try await kit.walletOperations.deployPendingCredential(credentialId: refused.credentialId)
            XCTAssertEqual(deployed.contractId, refused.contractId)
            XCTAssertFalse(try XCTUnwrap(deployed.transactionHash).isEmpty)
            XCTAssertEqual(kit.contractId, deployed.contractId)
        }
    }

    func testV080CaseB_ed25519Transfer_thenCaseF_authDigestView() async throws {
        let signed = try await caseB(OZTestnet.v080)
        try await caseF(signed)
    }

    func testV080CaseC_delegatedTransfer() async throws {
        try await caseC(OZTestnet.v080)
    }

    func testV080CaseD_ruleWithSpendingLimit() async throws {
        try await caseD(OZTestnet.v080)
    }

    func testV080CaseE_externalRefRuleDeploysByReference() async throws {
        try await caseE(OZTestnet.v080)
    }

    // ========================================================================
    // MARK: - 0.7 regression
    // ========================================================================

    func testV070CaseA_passkeyTransfer() async throws {
        try await caseA(OZTestnet.v070)
    }

    func testV070CaseB_ed25519Transfer() async throws {
        _ = try await caseB(OZTestnet.v070)
    }

    func testV070CaseC_delegatedTransfer() async throws {
        try await caseC(OZTestnet.v070)
    }

    func testV070CaseD_ruleWithSpendingLimit() async throws {
        try await caseD(OZTestnet.v070)
    }

    func testV070CaseD_ruleWithV080SpendingLimit() async throws {
        try await caseD(OZAccountBuild(wasmHash: OZTestnet.v070.wasmHash, spendingLimitPolicy: OZTestnet.v080.spendingLimitPolicy))
    }

    func testCodeIdentity_refusesUnacceptedBuild_thenAcceptsListedBuild() async throws {
        let deployer = try await server.fundedKeyPair()
        let owner = try KeyPair.generateRandomKeyPair()
        let walletId = try await server.deployWallet(
            OZTestnet.v070,
            source: deployer,
            signers: [try ed25519Signer(Data(owner.publicKey.bytes))]
        )

        try await withKit(OZTestnet.v080, deployer: deployer) { kit in
            do {
                _ = try await kit.walletOperations.connectToContract(contractId: walletId)
                XCTFail("expected SmartAccountWalletException.CodeNotAccepted")
            } catch let error as SmartAccountWalletException.CodeNotAccepted {
                XCTAssertEqual(error.code, .walletCodeNotAccepted)
                XCTAssertEqual(error.contractId, walletId)
                XCTAssertEqual(error.actualWasmHash, OZTestnet.v070.wasmHash)
                XCTAssertEqual(error.acceptedWasmHashes, [OZTestnet.v080.wasmHash])
            }
            XCTAssertFalse(kit.isConnected)
        }

        try await withKit(
            OZTestnet.v080,
            deployer: deployer,
            acceptedWasmHashes: [OZTestnet.v080.wasmHash, OZTestnet.v070.wasmHash]
        ) { kit in
            let connected = try await kit.walletOperations.connectToContract(contractId: walletId)
            XCTAssertEqual(connected.contractId, walletId)
            XCTAssertTrue(kit.isConnected)
            XCTAssertEqual(kit.contractId, walletId)
        }
    }

    func testAdminCall_refusesGenericMutation_thenRenamesRuleOnAdminPath() async throws {
        let deployer = try await server.fundedKeyPair()
        try await withKit(OZTestnet.v080, deployer: deployer) { kit in
            let (walletId, publicKey) = try await self.connectEd25519Wallet(OZTestnet.v080, kit: kit, deployer: deployer)

            let rules = try await kit.contextRuleManager.listContextRules()
            let firstRule = try XCTUnwrap(rules.first, "deployed wallet must hold at least one context rule")
            let args: [SCValXDR] = [.u32(firstRule.id), .string("Renamed")]
            let selected = [self.selectedEd25519(publicKey)]

            do {
                _ = try await kit.multiSignerManager.multiSignerContractCall(
                    target: walletId,
                    targetFn: "update_context_rule_name",
                    targetArgs: args,
                    selectedSigners: selected
                )
                XCTFail("expected SmartAccountValidationException.InvalidInput")
            } catch let error as SmartAccountValidationException.InvalidInput {
                XCTAssertEqual(error.code, .invalidInput)
                XCTAssertEqual(error.code.code, 7003)
                XCTAssertEqual(
                    error.message,
                    "Refusing a smart-account mutation on a generic signing path. Use the dedicated admin signing method."
                )
            }

            let outcome = try await kit.multiSignerManager.multiSignerAdminContractCall(
                target: walletId,
                targetFn: "update_context_rule_name",
                targetArgs: args,
                selectedSigners: selected
            )
            try await Self.requireSuccess(outcome, of: "renaming the rule", wallet: walletId)

            let updatedRules = try await kit.contextRuleManager.listContextRules()
            let updated = try XCTUnwrap(
                updatedRules.first(where: { $0.id == firstRule.id }),
                "renamed context rule \(firstRule.id) must still be listed"
            )
            XCTAssertEqual(updated.name, "Renamed")
        }
    }

    // ========================================================================
    // MARK: - Relayer proxy and indexer
    // ========================================================================

    /// The kit sends the deployment with an own deployer as a signed envelope, whose fee the relayer
    /// pays. It sends the transfer as a host function with its authorization, and the relayer builds
    /// the transaction.
    func testRelayer_paysDeploymentAndSendsTransferOfPasskeyWallet() async throws {
        let deployer = try await server.fundedKeyPair()
        try await withKit(OZTestnet.v080, deployer: deployer, webauthnProvider: SoftwareP256WebAuthnProvider(),
                          relayerUrl: OZTestnet.relayerUrl) { kit in
            let created = try await kit.walletOperations.createWallet(userName: "Relayer", autoSubmit: true)
            XCTAssertNotNil(created.signedTransactionXdr)
            XCTAssertNil(created.relayerPayload)
            let creation = try await server.successfulTransaction(try XCTUnwrap(created.transactionHash))
            let deployment = try XCTUnwrap(creation.transactionEnvelope)
            XCTAssertEqual(deployment.txSourceAccountId, deployer.accountId)
            XCTAssertNotEqual(deployment.feeSourceAccountId, deployer.accountId)

            try await self.fund(kit, wallet: created.contractId)
            let transfer = try await kit.transactionOperations.transfer(
                tokenContract: try self.nativeToken(),
                recipient: deployer.accountId,
                amount: "1"
            )
            let confirmed = try await Self.requireSuccess(transfer, of: "the transfer through the relayer", wallet: created.contractId)
            let envelope = try XCTUnwrap(confirmed.transactionEnvelope)
            XCTAssertNotEqual(envelope.txSourceAccountId, deployer.accountId)
        }
    }

    func testIndexer_findsAWalletByVerifierAndByDelegatedSigner() async throws {
        let deployer = try await server.fundedKeyPair()
        let owner = try KeyPair.generateRandomKeyPair()
        let delegate = try KeyPair.generateRandomKeyPair()
        let walletId = try await server.deployWallet(
            OZTestnet.v080,
            source: deployer,
            signers: [try ed25519Signer(Data(owner.publicKey.bytes)), try OZDelegatedSigner(address: delegate.accountId)]
        )

        _ = try await awaitIndexed(wallet: walletId, signerAddress: OZTestnet.ed25519Verifier)
        let ofDelegate = try await awaitIndexed(wallet: walletId, signerAddress: delegate.accountId)
        XCTAssertEqual(ofDelegate.contracts.map(\.contractId), [walletId])
    }

    // ========================================================================
    // MARK: - Creation history
    // ========================================================================

    func testCreationHistory_readsTheCreationFromRpcAndFromHorizon() async throws {
        let deployer = try await server.fundedKeyPair()
        let created = try await withKit(OZTestnet.v080, deployer: deployer, webauthnProvider: SoftwareP256WebAuthnProvider()) { kit in
            try await kit.walletOperations.createWallet(userName: "Creation history", autoSubmit: true)
        }
        let creationHash = try XCTUnwrap(created.transactionHash)
        let sentEnvelope = try XCTUnwrap(created.signedTransactionXdr)
        let ledger = try await Self.creationLedger(of: created)

        let fromRpc = try await OZCreationHistory.transaction(
            hash: creationHash, contractId: created.contractId, sorobanServer: server, horizon: nil)
        XCTAssertEqual(fromRpc?.ledger, ledger)
        XCTAssertEqual(fromRpc?.successful, true)
        XCTAssertEqual(fromRpc?.envelope.xdrEncoded, sentEnvelope)

        let horizon = StellarSDK.testNet().transactions
        _ = try await readIngested { try await horizon.getTransactionDetails(transactionHash: creationHash).get() }
        let withoutRpc = RpcWithoutHistory(endpoint: testnetRpcUrl)
        let fromHorizon = try await OZCreationHistory.transaction(
            hash: creationHash, contractId: created.contractId, sorobanServer: withoutRpc, horizon: horizon)
        XCTAssertEqual(fromHorizon?.ledger, ledger)
        XCTAssertEqual(fromHorizon?.successful, true)
        XCTAssertEqual(fromHorizon?.envelope.xdrEncoded, sentEnvelope)
        let unknown = try await OZCreationHistory.transaction(
            hash: randomBytes32().base16EncodedString(), contractId: created.contractId,
            sorobanServer: withoutRpc, horizon: horizon)
        XCTAssertNil(unknown, "Horizon answers 404 for a hash it does not know")
    }

    // ========================================================================
    // MARK: - Passkey connect on a device without the approval
    // ========================================================================

    /// A wallet created on one device connects by prompt on a device with empty storage:
    /// indexer claim, creation history and a verified assertion. That device stores the
    /// approval, and its restore asks for no passkey. A tampered assertion is refused.
    func testPasskeyConnect_verifiesTheWalletOnADeviceWithoutApproval() async throws {
        let wallet = try await Self.indexedWallets.value.addedPasskey
        let (deployer, provider, created) = (wallet.deployer, wallet.provider, wallet.created)
        let record = try await wallet.storage.get(credentialId: created.credentialId)
        XCTAssertEqual(record?.deploymentStatus, .deployed)
        XCTAssertEqual(record?.birthWasmHash, OZTestnet.v080.wasmHash)

        let storage = OZInMemoryStorageAdapter()
        let connected = try await withKit(OZTestnet.v080, deployer: deployer, webauthnProvider: provider, storage: storage) { kit in
            try await kit.walletOperations.connectWallet(options: OZConnectWalletOptions(prompt: true))
        }
        XCTAssertEqual(connected, .connected(credentialId: created.credentialId, contractId: created.contractId,
                                             restoredFromSession: false))
        let approved = try await storage.get(credentialId: created.credentialId)
        XCTAssertEqual(approved?.deploymentStatus, .deployed)
        XCTAssertEqual(approved?.birthWasmHash, OZTestnet.v080.wasmHash)

        let assertions = provider.authentications
        let restored = try await withKit(OZTestnet.v080, deployer: deployer, webauthnProvider: provider, storage: storage) { kit in
            try await kit.walletOperations.connectWallet()
        }
        XCTAssertEqual(restored, .connected(credentialId: created.credentialId, contractId: created.contractId,
                                            restoredFromSession: true))
        XCTAssertEqual(provider.authentications, assertions, "a restore with the approval asks for no passkey")

        do {
            _ = try await withKit(OZTestnet.v080, deployer: deployer, webauthnProvider: TamperingWebAuthnProvider(provider)) { kit in
                try await kit.walletOperations.connectWallet(options: OZConnectWalletOptions(prompt: true))
            }
            XCTFail("a tampered assertion must be refused")
        } catch let error as SmartAccountWalletException.OwnershipUnverified {
            XCTAssertEqual(error.contractId, created.contractId)
            XCTAssertEqual(error.credentialId, created.credentialId)
            XCTAssertTrue(error.message.contains("the WebAuthn verifier refused the passkey assertion"), error.message)
        }
    }

    /// A wallet created with a policy set the app accepts connects by prompt on a device with
    /// empty storage.
    func testPasskeyConnect_acceptsAWalletOfAnAcceptedPolicySet() async throws {
        let wallet = try await Self.indexedWallets.value.policySet
        let connected = try await withKit(OZTestnet.v070, deployer: wallet.deployer, webauthnProvider: wallet.provider,
                                          acceptedPolicySets: [wallet.policies]) { kit in
            try await kit.walletOperations.connectWallet(options: OZConnectWalletOptions(prompt: true))
        }

        XCTAssertEqual(connected, .connected(credentialId: wallet.created.credentialId, contractId: wallet.created.contractId,
                                             restoredFromSession: false))
    }

    // ========================================================================
    // MARK: - Sync, adding and confirming passkeys
    // ========================================================================

    /// An added passkey's record becomes approved and connects on the same storage without a
    /// prompt; sync answers for the approved and for an unapproved record of the creating passkey;
    /// a device with empty storage connects by prompt, confirms the added passkey and connects with
    /// it without a prompt.
    func testAddedPasskey_isApprovedAndConfirmedOnASecondDevice_andSyncChecksBothRecordKinds() async throws {
        let wallet = try await Self.indexedWallets.value.addedPasskey
        let (deployer, provider, storage) = (wallet.deployer, wallet.provider, wallet.storage)
        let (created, added) = (wallet.created, wallet.added)
        let addedRecord = try await storage.get(credentialId: added.credentialId)
        XCTAssertEqual(addedRecord?.deploymentStatus, .deployed)
        XCTAssertEqual(addedRecord?.contractId, created.contractId)
        XCTAssertEqual(addedRecord?.contextRuleId, 0)
        XCTAssertEqual(addedRecord?.birthWasmHash, OZTestnet.v080.wasmHash)
        XCTAssertEqual(addedRecord?.deploymentTransactionHash, added.transactionResult.hash)

        let prompts = provider.authentications
        let addedConnect = try await withKit(OZTestnet.v080, deployer: deployer, webauthnProvider: provider, storage: storage) { kit in
            try await kit.walletOperations.connectWallet(options: OZConnectWalletOptions(credentialId: added.credentialId))
        }
        XCTAssertEqual(addedConnect, .connected(credentialId: added.credentialId, contractId: created.contractId,
                                                restoredFromSession: false))
        XCTAssertEqual(provider.authentications, prompts, "an approved added passkey connects without a prompt")

        let storedCreator = try await storage.get(credentialId: created.credentialId)
        let creatorRecord = try XCTUnwrap(storedCreator)
        let unapproved = OZInMemoryStorageAdapter()
        try await unapproved.save(credential: OZStoredCredential(
            credentialId: created.credentialId, publicKey: creatorRecord.publicKey, contractId: created.contractId,
            deploymentStatus: .failed, deploymentError: "an earlier failure"))
        let verified = try await withKit(OZTestnet.v080, deployer: deployer, webauthnProvider: provider, storage: unapproved) { kit in
            try await kit.credentialManager.sync(credentialId: created.credentialId)
        }
        XCTAssertTrue(verified, "the verified creation of an unapproved record")
        let reset = try await unapproved.get(credentialId: created.credentialId)
        XCTAssertEqual(reset?.deploymentStatus, .pending, "a verified failed record returns to pending")
        XCTAssertNil(reset?.deploymentError)
        XCTAssertNil(reset?.birthWasmHash, "sync writes no approval")
        let approvedSyncs = try await withKit(OZTestnet.v080, deployer: deployer, webauthnProvider: provider, storage: storage) { kit in
            (try await kit.credentialManager.sync(credentialId: created.credentialId),
             try await kit.credentialManager.sync(credentialId: added.credentialId))
        }
        XCTAssertTrue(approvedSyncs.0, "rule 0 holds the creating passkey")
        XCTAssertTrue(approvedSyncs.1, "rule 0 holds the added passkey")

        let secondDevice = OZInMemoryStorageAdapter()
        let confirmation = try await withKit(OZTestnet.v080, deployer: deployer, webauthnProvider: provider, storage: secondDevice) { kit in
            _ = try await kit.walletOperations.connectWallet(options: OZConnectWalletOptions(prompt: true))
            return try await kit.signerManager.confirmPasskeySigner(credentialId: added.credentialId)
        }
        XCTAssertEqual(confirmation.deploymentStatus, .deployed)
        XCTAssertEqual(confirmation.contractId, created.contractId)
        XCTAssertEqual(confirmation.contextRuleId, 0)
        XCTAssertEqual(confirmation.publicKey, addedRecord?.publicKey)
        let stored = try await secondDevice.get(credentialId: added.credentialId)
        XCTAssertEqual(stored, confirmation)
        let confirmedPrompts = provider.authentications
        let secondConnect = try await withKit(OZTestnet.v080, deployer: deployer, webauthnProvider: provider, storage: secondDevice) { kit in
            try await kit.walletOperations.connectWallet(options: OZConnectWalletOptions(credentialId: added.credentialId))
        }
        XCTAssertEqual(secondConnect, .connected(credentialId: added.credentialId, contractId: created.contractId,
                                                 restoredFromSession: false))
        XCTAssertEqual(provider.authentications, confirmedPrompts, "a confirmed passkey connects without a prompt")
    }

    // ========================================================================
    // MARK: - Cases
    // ========================================================================

    private func caseA(_ build: OZAccountBuild) async throws {
        let deployer = try await server.fundedKeyPair()
        try await withKit(build, deployer: deployer, webauthnProvider: SoftwareP256WebAuthnProvider()) { kit in
            let created = try await kit.walletOperations.createWallet(
                userName: "Case A",
                autoSubmit: true,
                autoFund: true,
                nativeTokenContract: try self.nativeToken()
            )
            try await self.requireFunding(try XCTUnwrap(created.fundResult), of: created.contractId)
            let transfer = try await kit.transactionOperations.transfer(
                tokenContract: try self.nativeToken(),
                recipient: deployer.accountId,
                amount: "1"
            )
            let confirmed = try await Self.requireSuccess(transfer, of: "the passkey transfer", wallet: created.contractId)
            try self.assertOneXlmTransfer(in: confirmed, from: created.contractId, to: deployer.accountId)
        }
    }

    /// Runs case B and returns the wallet with the auth entry its signer signed.
    private func caseB(_ build: OZAccountBuild) async throws -> SignedWalletEntry {
        let deployer = try await server.fundedKeyPair()
        return try await withKit(build, deployer: deployer) { kit in
            let (walletId, publicKey) = try await self.connectEd25519Wallet(build, kit: kit, deployer: deployer)
            try await self.fund(kit, wallet: walletId)
            let transfer = try await kit.multiSignerManager.multiSignerTransfer(
                tokenContract: try self.nativeToken(),
                recipient: deployer.accountId,
                amount: "1",
                selectedSigners: [self.selectedEd25519(publicKey)]
            )
            let confirmed = try await Self.requireSuccess(transfer, of: "the Ed25519 transfer", wallet: walletId)
            try self.assertOneXlmTransfer(in: confirmed, from: walletId, to: deployer.accountId)
            return SignedWalletEntry(
                walletId: walletId,
                source: deployer,
                entry: try self.walletEntry(in: confirmed, walletId: walletId),
                ed25519PublicKey: publicKey
            )
        }
    }

    private func caseC(_ build: OZAccountBuild) async throws {
        let deployer = try await server.fundedKeyPair()
        let delegate = try await server.fundedKeyPair()
        try await withKit(build, deployer: deployer) { kit in
            _ = try await kit.externalSigners.addFromSecret(secretKey: try XCTUnwrap(delegate.secretSeed))
            let walletId = try await server.deployWallet(
                build,
                source: deployer,
                signers: [try OZDelegatedSigner(address: delegate.accountId)]
            )
            _ = try await kit.walletOperations.connectToContract(contractId: walletId)
            try await self.fund(kit, wallet: walletId)
            let transfer = try await kit.multiSignerManager.multiSignerTransfer(
                tokenContract: try self.nativeToken(),
                recipient: deployer.accountId,
                amount: "1",
                selectedSigners: [.wallet(accountId: delegate.accountId)]
            )
            try await Self.requireSuccess(transfer, of: "the transfer of the delegated signer", wallet: walletId)
        }
    }

    private func caseD(_ build: OZAccountBuild) async throws {
        let deployer = try await server.fundedKeyPair()
        try await withKit(build, deployer: deployer) { kit in
            let (walletId, firstKey) = try await self.connectEd25519Wallet(build, kit: kit, deployer: deployer)
            let secondKey = try await self.newEd25519Key(in: kit)
            try await self.fund(kit, wallet: walletId)

            let ruleName = "Case D spending"
            let added = try await kit.contextRuleManager.addContextRule(
                contextType: .callContract(contractAddress: try self.nativeToken()),
                name: ruleName,
                signers: [try self.ed25519Signer(secondKey)],
                policies: [
                    build.spendingLimitPolicy: try OZPolicyInstallParams.spendingLimit(
                        spendingLimit: self.spendingLimitStroops,
                        periodLedgers: self.spendingPeriodLedgers
                    ).toScVal()
                ],
                selectedSigners: [self.selectedEd25519(firstKey)]
            )
            try await Self.requireSuccess(added, of: "adding the spending rule", wallet: walletId)

            let rules = try await kit.contextRuleManager.listContextRules().filter { $0.name == ruleName }
            XCTAssertEqual(rules.count, 1, "exactly one rule must carry the name \(ruleName)")
            let rule = try XCTUnwrap(rules.first)
            XCTAssertEqual(rule.policies, [build.spendingLimitPolicy], "the rule must carry the spending limit")
            let ruleId = rule.id
            let secondSigner = [self.selectedEd25519(secondKey)]

            let underLimit = try await kit.multiSignerManager.multiSignerTransfer(
                tokenContract: try self.nativeToken(),
                recipient: deployer.accountId,
                amount: "1",
                selectedSigners: secondSigner,
                resolveContextRuleIds: { _, _ in [ruleId] }
            )
            try await Self.requireSuccess(underLimit, of: "the transfer under the limit", wallet: walletId)

            do {
                let overLimit = try await kit.multiSignerManager.multiSignerTransfer(
                    tokenContract: try self.nativeToken(),
                    recipient: deployer.accountId,
                    amount: "20",
                    selectedSigners: secondSigner,
                    resolveContextRuleIds: { _, _ in [ruleId] }
                )
                XCTFail("The transfer over the limit must fail in its simulation, got: \(overLimit)")
            } catch let error as SmartAccountTransactionException.SimulationFailed {
                XCTAssertEqual(OZContractErrorCodes.decodeFromMessage(error.message)?.code, 3221,
                               "The rejection must be SpendingLimitExceeded, got: \(error.message)")
            }
        }
    }

    private func caseE(_ build: OZAccountBuild) async throws {
        let deployer = try await server.fundedKeyPair()
        try await withKit(build, deployer: deployer) { kit in
            let (walletId, firstKey) = try await self.connectEd25519Wallet(build, kit: kit, deployer: deployer)
            let secondKey = try await self.newEd25519Key(in: kit)

            // The owner fixture holds the tag for the hello world contract's code.
            let owner = try await server.deployContract("p28_owner_fixture", source: deployer)
            let helloWasmHash = try await server.installContract("soroban_hello_world_contract", source: deployer)
            let tag = "sa08-live-\(randomBytes32().prefix(4).base16EncodedString())"
            let tagged = try await owner.buildInvokeMethodTx(name: "set_executable", args: [
                .string(tag),
                .bytes(try Data(base16Encoded: helloWasmHash))
            ]).signAndSend()
            try await server.awaitSuccess(tagged)

            let ruleName = "Case E reference"
            let added = try await kit.contextRuleManager.addContextRule(
                contextType: try OZBuilders.createCreateContractExternalRefContextType(owner: owner.contractId, tag: tag),
                name: ruleName,
                signers: [try self.ed25519Signer(secondKey)],
                selectedSigners: [self.selectedEd25519(firstKey)]
            )
            try await Self.requireSuccess(added, of: "adding the reference rule", wallet: walletId)

            let rules = try await kit.contextRuleManager.listContextRules().filter { $0.name == ruleName }
            XCTAssertEqual(rules.count, 1, "exactly one rule must carry the name \(ruleName)")
            let rule = try XCTUnwrap(rules.first)
            guard case .createContractExternalRef(let listedOwner, let listedTag) = rule.contextType else {
                return XCTFail("the listed rule must be a CreateContractExternalRef rule, got: \(rule.contextType)")
            }
            XCTAssertEqual(listedOwner, owner.contractId, "the listed rule must name the owner")
            XCTAssertEqual(listedTag, tag, "the listed rule must name the tag")

            let salt = randomBytes32()
            let deployment = try InvokeHostFunctionOperation.forCreatingContractFromExternalRef(
                executableOwner: try SCAddressXDR(contractId: owner.contractId),
                tag: tag,
                address: try SCAddressXDR(contractId: walletId),
                salt: WrappedData32(salt)
            )
            let deployed = try await kit.multiSignerManager.submitWithMultipleSigners(
                hostFunction: deployment.hostFunction,
                selectedSigners: [self.selectedEd25519(secondKey)]
            )
            try await Self.requireSuccess(deployed, of: "the deployment by reference", wallet: walletId)

            let createdId = try ContractIdUtils.deriveContractId(
                deployer: try SCAddressXDR(contractId: walletId),
                salt: salt,
                network: .testnet
            )
            let hello = try await SorobanClient.forClientOptions(options: testnetClientOptions(contractId: createdId, source: deployer))
            let answer = try await hello.invokeMethod(name: "hello", args: [.symbol("friend")])
            XCTAssertEqual(answer.vec?.map(\.symbol), ["Hello", "friend"], "the contract deployed by reference must answer")
        }
    }

    /// Case F: the wallet's `auth_digest` view, simulated for the preimage of the entry case B
    /// signed, returns the digest the SDK computes for that entry, the digest built from the
    /// stellar-accounts definition, and the digest the entry's Ed25519 signature verifies over.
    private func caseF(_ signed: SignedWalletEntry) async throws {
        let credentials = try XCTUnwrap(
            signed.entry.credentials.addressCredentials,
            "the wallet entry must carry address credentials"
        )
        let payload = try OZSmartAccountAuthPayloadCodec.read(credentials.signature)
        let local = try await OZSmartAccountAuth.computeEntryAuthDigest(
            entry: signed.entry,
            expirationLedger: credentials.signatureExpirationLedger,
            networkPassphrase: Network.testnet.passphrase,
            contextRuleIds: payload.contextRuleIds,
            scheme: .preimageV1
        )
        let preimage = try independentPreimage(
            account: signed.walletId,
            signaturePayload: local.signaturePayload,
            contextRuleIds: payload.contextRuleIds
        )
        let independent = Data(try XDREncoder.encode(preimage)).sha256Hash

        let operation = try InvokeHostFunctionOperation.forInvokingContract(
            contractId: signed.walletId,
            functionName: "auth_digest",
            functionArguments: [preimage]
        )
        let transaction = try await server.buildTransaction(operation, source: signed.source)
        let simulation = try await server.simulate(SimulateTransactionRequest(transaction: transaction))
        let contractDigest = try XCTUnwrap(simulation.results?.first?.value?.bytes)

        XCTAssertEqual(payload.signers.count, 1, "the entry carries the one Ed25519 signature")
        let signature = try XCTUnwrap(payload.signers.first).signatureBytes
        let verifier = KeyPair(publicKey: try PublicKey([UInt8](signed.ed25519PublicKey)), privateKey: nil)
        let signatureVerifies = try verifier.verify(signature: [UInt8](signature), message: [UInt8](contractDigest))
        XCTAssertEqual(contractDigest, local.authDigest, "the SDK digest must equal the contract's")
        XCTAssertEqual(contractDigest, independent, "the definition's digest must equal the contract's")
        XCTAssertEqual(
            try local.delegatedAuthArgs.map { Data(try XDREncoder.encode($0)) },
            [Data(try XDREncoder.encode(preimage))],
            "a Delegated signer authorizes the preimage"
        )
        XCTAssertTrue(signatureVerifies, "the signer's signature must verify over the contract's digest")
    }

    // ========================================================================
    // MARK: - Helpers
    // ========================================================================

    /// `AuthDigestPreimage` of stellar-accounts 0.8.0, built from its definition: a Map with the
    /// Symbol keys in name order.
    private func independentPreimage(account: String, signaturePayload: Data, contextRuleIds: [UInt32]) throws -> SCValXDR {
        return .map([
            SCMapEntryXDR(key: .symbol("account"), val: .address(try SCAddressXDR(contractId: account))),
            SCMapEntryXDR(key: .symbol("context_rule_ids"), val: .vec(contextRuleIds.map { SCValXDR.u32($0) })),
            SCMapEntryXDR(key: .symbol("signature_payload"), val: .bytes(signaturePayload))
        ])
    }

    /// A deployer signer that signs the entry with the keypairs held in the test process, in
    /// their order.
    private final class LocalDeployerSigner: OZDeployerSigner, @unchecked Sendable {
        let address: String
        private let lock = NSLock()
        private var _keyPairs: [KeyPair]

        init(address: String, keyPairs: [KeyPair]) {
            self.address = address
            self._keyPairs = keyPairs
        }

        var keyPairs: [KeyPair] {
            get { lock.lock(); defer { lock.unlock() }; return _keyPairs }
            set { lock.lock(); defer { lock.unlock() }; _keyPairs = newValue }
        }

        func signAuthEntry(entryXdr: String) async throws -> String {
            var entry = try SorobanAuthorizationEntryXDR(fromBase64: entryXdr)
            for keyPair in keyPairs {
                try entry.sign(signer: keyPair, network: .testnet)
            }
            return try XCTUnwrap(entry.xdrEncoded)
        }
    }

    /// The fixed testnet deployer, which the relayer proxy accepts, and its two signers. The
    /// deployer is funded when missing and set once to master key weight 0, both signers weight 1
    /// and all thresholds 2.
    private func multiSignatureDeployer() async throws -> (deployer: KeyPair, signers: [KeyPair]) {
        func seeded(_ text: String) throws -> KeyPair {
            try KeyPair(seed: Seed(bytes: [UInt8](Data(text.utf8).sha256Hash)))
        }
        let deployer = try seeded("soneso-smart-account-deployer-signer-test")
        XCTAssertEqual(deployer.accountId, "GDQPJLYUUOATPPYMSLTSTVVW4N3XV73CDY3YH4EPFC34I5EISQYWT5PS")
        let signers = [try seeded("soneso-smart-account-deployer-signer-test-signer-1"),
                       try seeded("soneso-smart-account-deployer-signer-test-signer-2")]
        let horizon = StellarSDK.testNet()
        func account() async -> AccountResponse? {
            guard case .success(let details) = await horizon.accounts.getAccountDetails(accountId: deployer.accountId) else {
                return nil
            }
            return details
        }
        func isMultiSignature(_ account: AccountResponse) -> Bool {
            func weight(_ key: String) -> Int? { account.signers.first { $0.key == key }?.weight }
            return (weight(deployer.accountId) ?? 0) == 0 && signers.allSatisfy { weight($0.accountId) == 1 }
                && [account.thresholds.lowThreshold, account.thresholds.medThreshold, account.thresholds.highThreshold] == ([2, 2, 2] as [Int])
        }
        if await account() == nil {
            try await fundTestAccountAndAwaitVisibility(accountId: deployer.accountId, horizon: horizon)
        }
        guard let current = await account() else {
            throw OZTestnetError(description: "The deployer \(deployer.accountId) is not visible on Horizon")
        }
        if isMultiSignature(current) {
            return (deployer, signers)
        }
        let transaction = try Transaction(sourceAccount: current, operations: [
            try SetOptionsOperation(sourceAccountId: nil, signer: Signer.ed25519PublicKey(keyPair: signers[0]), signerWeight: 1),
            try SetOptionsOperation(sourceAccountId: nil, masterKeyWeight: 0, lowThreshold: 2, mediumThreshold: 2, highThreshold: 2,
                                    signer: Signer.ed25519PublicKey(keyPair: signers[1]), signerWeight: 1)
        ], memo: Memo.none)
        try transaction.sign(keyPair: deployer, network: .testnet)
        // The answer decides nothing: another run may have set the same state in the meantime.
        _ = await horizon.transactions.submitTransaction(transaction: transaction)
        let updated = try await readIngested(marker: (\.lastModifiedLedger, atLeast: current.lastModifiedLedger + 1)) {
            try await horizon.accounts.getAccountDetails(accountId: deployer.accountId).get()
        }
        try await server.awaitLedger(updated.lastModifiedLedger)
        guard isMultiSignature(updated) else {
            throw OZTestnetError(description: "The deployer \(deployer.accountId) did not reach master key weight 0, two signers of weight 1 and thresholds 2")
        }
        return (deployer, signers)
    }

    /// The address of the native asset's contract.
    private func nativeToken() throws -> String {
        return try XCTUnwrap(Asset(type: AssetType.ASSET_TYPE_NATIVE)).contractId(network: .testnet)
    }

    /// Deploys a wallet whose only signer is a new Ed25519 key that `kit` holds, and connects `kit`
    /// to it.
    private func connectEd25519Wallet(
        _ build: OZAccountBuild,
        kit: OZSmartAccountKit,
        deployer: KeyPair
    ) async throws -> (walletId: String, publicKey: Data) {
        let publicKey = try await newEd25519Key(in: kit)
        let walletId = try await server.deployWallet(build, source: deployer, signers: [try ed25519Signer(publicKey)])
        _ = try await kit.walletOperations.connectToContract(contractId: walletId)
        return (walletId, publicKey)
    }

    /// Gives `kit` a new Ed25519 key to sign with and returns the public key.
    private func newEd25519Key(in kit: OZSmartAccountKit) async throws -> Data {
        return try await kit.externalSigners.addEd25519FromRawKey(
            secretKeyBytes: randomBytes32(),
            verifierAddress: OZTestnet.ed25519Verifier
        )
    }

    private func ed25519Signer(_ publicKey: Data) throws -> OZExternalSigner {
        return try OZExternalSigner.ed25519(verifierAddress: OZTestnet.ed25519Verifier, publicKey: publicKey)
    }

    private func selectedEd25519(_ publicKey: Data) -> OZSelectedSigner {
        return .ed25519(verifierAddress: OZTestnet.ed25519Verifier, publicKey: publicKey)
    }

    private static func createAddedPasskeyWallet() async throws -> AddedPasskeyWallet {
        let deployer = try await server.fundedKeyPair()
        let provider = SoftwareP256WebAuthnProvider()
        let storage = OZInMemoryStorageAdapter()
        return try await withKit(OZTestnet.v080, deployer: deployer, webauthnProvider: provider, storage: storage) { kit in
            let created = try await kit.walletOperations.createWallet(userName: "Adding device", autoSubmit: true)
            let ledger = try await creationLedger(of: created)
            let added = try await kit.signerManager.addNewPasskeySigner(contextRuleId: 0, userName: "Added passkey")
            try await requireSuccess(added.transactionResult, of: "adding the passkey", wallet: created.contractId)
            return AddedPasskeyWallet(deployer: deployer, provider: provider, storage: storage,
                                      created: created, creationLedger: ledger, added: added)
        }
    }

    private static func createPolicySetWallet() async throws -> PolicySetWallet {
        let deployer = try await server.fundedKeyPair()
        let provider = SoftwareP256WebAuthnProvider()
        let policies = [OZTestnet.thresholdPolicy: try OZPolicyInstallParams.simpleThreshold(threshold: 1).toScVal()]
        return try await withKit(OZTestnet.v070, deployer: deployer, webauthnProvider: provider, acceptedPolicySets: [policies]) { kit in
            let created = try await kit.walletOperations.createWallet(userName: "Policy set", autoSubmit: true, policies: policies)
            return PolicySetWallet(deployer: deployer, provider: provider, policies: policies,
                                   created: created, creationLedger: try await creationLedger(of: created))
        }
    }

    private static func creationLedger(of created: OZCreateWalletResult) async throws -> Int {
        let creation = try await server.successfulTransaction(try XCTUnwrap(created.transactionHash))
        return try XCTUnwrap(creation.ledger)
    }

    /// Checks that `transaction` holds a single transfer event, over 1 XLM from the wallet to the
    /// account `recipient`.
    private func assertOneXlmTransfer(in transaction: GetTransactionResponse, from walletId: String, to recipient: String) throws {
        let event = try transferEvent(in: transaction)
        let body = switch event.body {
        case .v0(let body): body
        }
        XCTAssertEqual(try event.hash?.wrapped.encodeContractId(), try nativeToken())
        let expectedTopics: [SCValXDR] = [
            .symbol("transfer"),
            .address(try SCAddressXDR(contractId: walletId)),
            .address(try SCAddressXDR(accountId: recipient)),
            .string("native")
        ]
        XCTAssertEqual(body.topics.map(\.xdrEncoded), expectedTopics.map(\.xdrEncoded))
        XCTAssertEqual(body.data.i128String, "10000000")
    }

    /// The entry of `walletId` in a confirmed transaction, as the network received it.
    private func walletEntry(in transaction: GetTransactionResponse, walletId: String) throws -> SorobanAuthorizationEntryXDR {
        let envelope = try XCTUnwrap(transaction.transactionEnvelope)
        XCTAssertEqual(envelope.txOperations.count, 1, "the transaction of \(walletId) carries one operation")
        guard case .invokeHostFunctionOp(let invocation) = envelope.txOperations.first?.body else {
            throw OZTestnetError(description: "The transaction of \(walletId) carries no host function invocation")
        }
        let entries = invocation.auth.filter { entry in
            guard let address = entry.credentials.addressCredentials?.address else { return false }
            return OZAddressStrKey.fromXdr(address) == walletId
        }
        XCTAssertEqual(entries.count, 1, "the transaction carries one entry of \(walletId)")
        return try XCTUnwrap(entries.first)
    }

    /// Funds the wallet of `kit` with the native asset. `fundWallet` returns no transaction hash to
    /// wait for.
    private func fund(_ kit: OZSmartAccountKit, wallet walletId: String) async throws {
        let funding = try await kit.transactionOperations.fundWalletResult(nativeTokenContract: try nativeToken())
        try await requireFunding(funding, of: walletId)
    }

    /// Checks that a funding is successful and waits until the RPC serves it.
    private func requireFunding(_ funding: OZFundWalletResult, of walletId: String) async throws {
        guard funding.success, let hash = funding.transactionHash else {
            throw OZTestnetError(description: "The kit reports a failure of funding the wallet \(walletId), transaction \(funding.transactionHash ?? "without a hash"): \(funding.error?.message ?? "no error")")
        }
        _ = try await server.successfulTransaction(hash)
    }

    /// The successful transaction that the kit sent, once the RPC serves it.
    ///
    /// - Throws: `OZTestnetError` that names the step and the wallet when the kit reports a failure.
    @discardableResult
    private static func requireSuccess(_ result: OZTransactionResult, of step: String, wallet walletId: String) async throws -> GetTransactionResponse {
        guard result.success, let hash = result.hash else {
            throw OZTestnetError(description: "The kit reports a failure of \(step), wallet \(walletId), transaction \(result.hash ?? "without a hash"): \(result.error ?? "no error")")
        }
        return try await server.successfulTransaction(hash)
    }
}

private extension TransactionEnvelopeXDR {

    /// The account that pays the fee: for a fee bump, the source of the outer transaction.
    var feeSourceAccountId: String {
        guard case .feeBump(let feeBump) = self else { return txSourceAccountId }
        return feeBump.tx.sourceAccount.accountId
    }
}

/// Passes the assertions of `base` with a changed client data, so the signature no longer
/// covers what the verifier checks.
private final class TamperingWebAuthnProvider: WebAuthnProvider {
    private let base: WebAuthnProvider

    init(_ base: WebAuthnProvider) {
        self.base = base
    }

    func register(challenge: Data, userId: Data, userName: String) async throws -> WebAuthnRegistrationResult {
        return try await base.register(challenge: challenge, userId: userId, userName: userName)
    }

    func authenticate(challenge: Data, allowCredentials: [WebAuthnAllowCredential]?) async throws -> WebAuthnAuthenticationResult {
        let genuine = try await base.authenticate(challenge: challenge, allowCredentials: allowCredentials)
        return WebAuthnAuthenticationResult(
            credentialId: genuine.credentialId,
            authenticatorData: genuine.authenticatorData,
            clientDataJSON: genuine.clientDataJSON + Data(" ".utf8),
            signature: genuine.signature
        )
    }
}

/// An RPC that holds no transaction history, so a creation read falls through to Horizon.
private final class RpcWithoutHistory: SorobanServer, @unchecked Sendable {
    override func getTransaction(transactionHash: String) async -> GetTransactionResponseEnum {
        let notFound = #"{"status": "NOT_FOUND", "latestLedger": 1, "latestLedgerCloseTime": "0", "oldestLedger": 1, "oldestLedgerCloseTime": "0"}"#
        do {
            return .success(response: try JSONDecoder().decode(GetTransactionResponse.self, from: Data(notFound.utf8)))
        } catch {
            return .failure(error: .parsingResponseFailed(message: "\(error)", responseData: Data()))
        }
    }
}
