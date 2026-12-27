//
//  ClawbackTestCase.swift
//  stellarsdk
//
//  Created by Christian Rogobete on 30.04.21.
//  Copyright © 2021 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

private let sdk = StellarSDK.testNet()

class ClawbackTestCase: XCTestCase {

    /// An issuer that can claw back IOM and a holder of 122.5 IOM. The account objects are ready
    /// for the next transaction.
    private struct ClawbackEnabledAsset {
        let issuer: KeyPair
        let holder: KeyPair
        let issuerAccount: AccountResponse
        let holderAccount: AccountResponse
        let iom: ChangeTrustAsset
        let transaction: TransactionResponse
    }

    /// The issuer sets its flags before the trustline exists, because a trustline takes over the
    /// clawback flag of the issuer when it is created. The network accepts the clawback flag only
    /// together with the revocable flag.
    private func issueClawbackEnabledAsset() async throws -> ClawbackEnabledAsset {
        let issuer = try KeyPair.generateRandomKeyPair()
        let holder = try KeyPair.generateRandomKeyPair()
        async let issuerFunding: Void = fundTestAccountAndAwaitVisibility(accountId: issuer.accountId, horizon: sdk)
        async let holderFunding: Void = fundTestAccountAndAwaitVisibility(accountId: holder.accountId, horizon: sdk)
        _ = try await (issuerFunding, holderFunding)
        let issuerAccount = try await sdk.accounts.getAccountDetails(accountId: issuer.accountId).get()
        let holderAccount = try await sdk.accounts.getAccountDetails(accountId: holder.accountId).get()

        let iom = try XCTUnwrap(ChangeTrustAsset(canonicalForm: "IOM:" + issuer.accountId))
        let transaction = try await sdk.submit([
            try SetOptionsOperation(sourceAccountId: nil, setFlags: AccountFlags.AUTH_REVOCABLE_FLAG | AccountFlags.AUTH_CLAWBACK_ENABLED_FLAG),
            ChangeTrustOperation(sourceAccountId: holder.accountId, asset: iom),
            try PaymentOperation(sourceAccountId: nil, destinationAccountId: holder.accountId, asset: iom, amount: 122.5)
        ], source: issuerAccount, signers: [issuer, holder])
        return ClawbackEnabledAsset(issuer: issuer, holder: holder, issuerAccount: issuerAccount, holderAccount: holderAccount, iom: iom, transaction: transaction)
    }

    /// The IOM trustline of the holder once Horizon serves the state after `transaction`.
    private func trustline(of holder: KeyPair, after transaction: TransactionResponse) async throws -> AccountBalanceResponse {
        _ = try await readIngested {
            try await sdk.ledgers.getLedger(sequenceNumber: String(transaction.ledger)).get()
        }
        let account = try await sdk.accounts.getAccountDetails(accountId: holder.accountId).get()
        return try XCTUnwrap(account.balances.first { $0.assetCode == "IOM" })
    }

    func testClawbackFromAnAccount() async throws {
        let issued = try await issueClawbackEnabledAsset()
        let issuer = issued.issuer
        let holder = issued.holder
        let muxedId: UInt64 = 9919191919
        let muxedHolder = try MuxedAccount(accountId: holder.accountId, id: muxedId)
        let clawback = ClawbackOperation(sourceAccountId: nil, asset: issued.iom, fromAccountId: muxedHolder.accountId, amount: 2.5)
        let clawbackTransaction = try await sdk.submit([clawback], source: issued.issuerAccount, signers: [issuer])

        let trustlineAfterClawback = try await trustline(of: holder, after: clawbackTransaction)
        XCTAssertEqual(trustlineAfterClawback.balance, "120.0000000")
        XCTAssertEqual(trustlineAfterClawback.isClawbackEnabled, true)

        let issuance = try await sdk.operations.getOperations(forTransaction: issued.transaction.transactionHash).get()
        let options = try XCTUnwrap(issuance.records.compactMap { $0 as? SetOptionsOperationResponse }.first)
        XCTAssertEqual(options.setFlagsS?.sorted(), ["auth_clawback_enabled", "auth_revocable"])

        let operations = try await sdk.operations.getOperations(forTransaction: clawbackTransaction.transactionHash).get()
        XCTAssertEqual(operations.records.count, 1)
        let clawedBack = try XCTUnwrap(operations.records.first as? ClawbackOperationResponse)
        XCTAssertEqual(clawedBack.assetCode, "IOM")
        XCTAssertEqual(clawedBack.assetIssuer, issuer.accountId)
        XCTAssertEqual(clawedBack.amount, "2.5000000")
        XCTAssertEqual(clawedBack.from, holder.accountId)
        XCTAssertEqual(clawedBack.fromMuxed, muxedHolder.accountId)
        XCTAssertEqual(clawedBack.fromMuxedId, String(muxedId))

        let clearFlag = SetTrustlineFlagsOperation(sourceAccountId: nil, asset: issued.iom, trustorAccountId: holder.accountId,
                                                   setFlags: 0, clearFlags: TrustLineFlags.TRUSTLINE_CLAWBACK_ENABLED_FLAG)
        let clearTransaction = try await sdk.submit([clearFlag], source: issued.issuerAccount, signers: [issuer])
        // Horizon leaves the flag out when it is false.
        let trustlineAfterClear = try await trustline(of: holder, after: clearTransaction)
        XCTAssertNil(trustlineAfterClear.isClawbackEnabled)
        let effects = try await sdk.effects.getEffects(forTransaction: clearTransaction.transactionHash).get()
        let flagsUpdated = try XCTUnwrap(effects.records.compactMap { $0 as? TrustLineFlagsUpdatedEffectResponse }.first)
        XCTAssertEqual(flagsUpdated.trustor, holder.accountId)
        XCTAssertEqual(flagsUpdated.clawbackEnabledFlag, false)

        do {
            _ = try await sdk.submit([clawback], source: issued.issuerAccount, signers: [issuer])
            XCTFail("the network clawed back from a trustline without the clawback flag")
        } catch HorizonTestError.request(.badRequest(_, let answer)) {
            XCTAssertEqual(answer?.extras?.resultCodes?.operations, ["op_not_clawback_enabled"])
        }
    }

    func testClawbackOfAClaimableBalance() async throws {
        let issued = try await issueClawbackEnabledAsset()
        let claimant = Claimant(destination: try KeyPair.generateRandomKeyPair().accountId)
        let creation = try await sdk.submit([CreateClaimableBalanceOperation(asset: issued.iom, amount: 1, claimants: [claimant])],
                                            source: issued.holderAccount, signers: [issued.holder])
        let balanceId = try XCTUnwrap(creation.getCreatedClaimableBalanceId())
        let balance = try await readIngested {
            try await sdk.claimableBalances.getClaimableBalance(balanceId: balanceId).get()
        }
        let hexBalanceId = try balanceId.horizonClaimableBalanceId()
        XCTAssertEqual(balance.balanceId, hexBalanceId)
        XCTAssertTrue(balance.flags.clawbackEnabled)

        let clawback = try await sdk.submit([ClawbackClaimableBalanceOperation(claimableBalanceID: balanceId)],
                                            source: issued.issuerAccount, signers: [issued.issuer])
        _ = try await readIngested {
            try await sdk.ledgers.getLedger(sequenceNumber: String(clawback.ledger)).get()
        }
        let effects = try await sdk.effects.getEffects(forTransaction: clawback.transactionHash).get()
        let clawedBack = try XCTUnwrap(effects.records.compactMap { $0 as? ClaimableBalanceClawedBackEffectResponse }.first)
        XCTAssertEqual(clawedBack.balanceId, hexBalanceId)
        let clawedBackBalance = await sdk.claimableBalances.getClaimableBalance(balanceId: balanceId)
        guard case .failure(.notFound) = clawedBackBalance else {
            return XCTFail("the clawed back balance still exists: \(clawedBackBalance)")
        }
    }
}
