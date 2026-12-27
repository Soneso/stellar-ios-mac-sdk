//
//  ClaimableBalancesRemoteTestCase.swift
//  stellarsdkIntegrationTests
//
//  Created by Soneso on 26.12.26.
//  Copyright © 2026 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

private let sdk = StellarSDK.testNet()

class ClaimableBalancesRemoteTestCase: XCTestCase {

    func testClaimableBalanceFromCreationToClaim() async throws {
        let issuer = try KeyPair.generateRandomKeyPair()
        let claimer = try KeyPair.generateRandomKeyPair()
        let conditionalClaimantId = try KeyPair.generateRandomKeyPair().accountId
        async let issuerFunding: Void = fundTestAccountAndAwaitVisibility(accountId: issuer.accountId, horizon: sdk)
        async let claimerFunding: Void = fundTestAccountAndAwaitVisibility(accountId: claimer.accountId, horizon: sdk)
        _ = try await (issuerFunding, claimerFunding)
        let issuerAccount = try await sdk.accounts.getAccountDetails(accountId: issuer.accountId).get()
        let claimerAccount = try await sdk.accounts.getAccountDetails(accountId: claimer.accountId).get()

        let now = Int64(Date().timeIntervalSince1970)
        let relativeSeconds: Int64 = 600
        let firstDeadline = now + 3600
        let secondDeadline = now + 7200
        let afterRelativeTime = Claimant.predicateNot(predicate: Claimant.predicateBeforeRelativeTime(seconds: relativeSeconds))
        let condition = Claimant.predicateOr(
            left: Claimant.predicateAnd(left: afterRelativeTime, right: Claimant.predicateBeforeAbsoluteTime(unixEpoch: firstDeadline)),
            right: Claimant.predicateBeforeAbsoluteTime(unixEpoch: secondDeadline))
        let iom = try XCTUnwrap(ChangeTrustAsset(canonicalForm: "IOM:" + issuer.accountId))
        let creation = try await sdk.submit([
            ChangeTrustOperation(sourceAccountId: claimer.accountId, asset: iom),
            CreateClaimableBalanceOperation(asset: iom, amount: 2, claimants: [
                Claimant(destination: claimer.accountId),
                Claimant(destination: conditionalClaimantId, predicate: condition)
            ])
        ], source: issuerAccount, signers: [issuer, claimer])

        let balanceId = try XCTUnwrap(creation.getCreatedClaimableBalanceId(operationIndex: 1))
        let hexBalanceId = try balanceId.horizonClaimableBalanceId()
        let balance = try await readIngested {
            try await sdk.claimableBalances.getClaimableBalance(balanceId: hexBalanceId).get()
        }
        XCTAssertEqual(balance.balanceId, hexBalanceId)
        XCTAssertEqual(balance.asset.toCanonicalForm(), iom.toCanonicalForm())
        XCTAssertEqual(balance.amount, "2.0000000")
        XCTAssertEqual(balance.sponsor, issuer.accountId)
        XCTAssertFalse(balance.flags.clawbackEnabled)
        XCTAssertEqual(balance.lastModifiedLedger, creation.ledger)
        let byStrKey = try await sdk.claimableBalances.getClaimableBalance(balanceId: balanceId).get()
        XCTAssertEqual(byStrKey.balanceId, hexBalanceId)

        XCTAssertEqual(balance.claimants.count, 2)
        let claimant = try XCTUnwrap(balance.claimants.first { $0.destination == claimer.accountId })
        XCTAssertEqual(claimant.predicate.unconditional, true)
        let conditionalClaimant = try XCTUnwrap(balance.claimants.first { $0.destination == conditionalClaimantId })
        let either = try XCTUnwrap(conditionalClaimant.predicate.or)
        let both = try XCTUnwrap(either.first?.and)
        XCTAssertEqual(either.count, 2)
        XCTAssertEqual(both.count, 2)
        // The network adds a relative time to the close time of the creating ledger.
        let dateFormatter = ISO8601DateFormatter()
        XCTAssertEqual(both.first?.not?.beforeAbsoluteTime, dateFormatter.string(from: creation.createdAt.addingTimeInterval(TimeInterval(relativeSeconds))))
        XCTAssertEqual(both.last?.beforeAbsoluteTime, dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(firstDeadline))))
        XCTAssertEqual(either.last?.beforeAbsoluteTime, dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(secondDeadline))))

        let bySponsor = try await sdk.claimableBalances.getClaimableBalances(sponsorAccountId: issuer.accountId).get()
        XCTAssertEqual(bySponsor.records.map(\.balanceId), [hexBalanceId])
        let byClaimant = try await sdk.claimableBalances.getClaimableBalances(claimantAccountId: conditionalClaimantId).get()
        XCTAssertEqual(byClaimant.records.map(\.balanceId), [hexBalanceId])
        let byAsset = try await sdk.claimableBalances.getClaimableBalances(asset: iom).get()
        XCTAssertEqual(byAsset.records.map(\.balanceId), [hexBalanceId])
        let operations = try await sdk.operations.getOperations(forClaimableBalance: balanceId).get()
        XCTAssertEqual(operations.records.map(\.transactionHash), [creation.transactionHash])
        XCTAssertTrue(operations.records.first is CreateClaimableBalanceOperationResponse)
        let transactions = try await sdk.transactions.getTransactions(forClaimableBalance: balanceId).get()
        XCTAssertEqual(transactions.records.map(\.transactionHash), [creation.transactionHash])

        let claim = try await sdk.submit([ClaimClaimableBalanceOperation(balanceId: balanceId)], source: claimerAccount, signers: [claimer])
        _ = try await readIngested {
            try await sdk.ledgers.getLedger(sequenceNumber: String(claim.ledger)).get()
        }
        let claimerAfter = try await sdk.accounts.getAccountDetails(accountId: claimer.accountId).get()
        XCTAssertEqual(claimerAfter.balances.first { $0.assetCode == "IOM" }?.balance, "2.0000000")
        let effects = try await sdk.effects.getEffects(forTransaction: claim.transactionHash).get()
        let claimed = try XCTUnwrap(effects.records.compactMap { $0 as? ClaimableBalanceClaimedEffectResponse }.first)
        XCTAssertEqual(claimed.balanceId, hexBalanceId)
        XCTAssertEqual(claimed.account, claimer.accountId)
        let claimedBalance = await sdk.claimableBalances.getClaimableBalance(balanceId: balanceId)
        guard case .failure(.notFound) = claimedBalance else {
            return XCTFail("the claimed balance still exists: \(claimedBalance)")
        }
    }

    func testPagesOfClaimableBalances() async throws {
        let creator = try KeyPair.generateRandomKeyPair()
        try await fundTestAccountAndAwaitVisibility(accountId: creator.accountId, horizon: sdk)
        let creatorAccount = try await sdk.accounts.getAccountDetails(accountId: creator.accountId).get()
        let native = try XCTUnwrap(Asset(type: AssetType.ASSET_TYPE_NATIVE))
        let claimantId = try KeyPair.generateRandomKeyPair().accountId
        let operation = CreateClaimableBalanceOperation(asset: native, amount: 1, claimants: [Claimant(destination: claimantId)])
        let creation = try await sdk.submit([operation, operation, operation], source: creatorAccount, signers: [creator])
        _ = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: creation.transactionHash).get()
        }

        // Horizon orders the balances of one ledger by their ID.
        let balanceIds = try (0..<3).map { index in
            try XCTUnwrap(creation.getCreatedClaimableBalanceId(operationIndex: index)).horizonClaimableBalanceId()
        }.sorted()
        let first = try await sdk.claimableBalances.getClaimableBalances(claimantAccountId: claimantId, limit: 1).get()
        XCTAssertEqual(first.records.map(\.balanceId), [balanceIds[0]])
        let second = try await first.getNextPage().get()
        XCTAssertEqual(second.records.map(\.balanceId), [balanceIds[1]])
        let third = try await second.getNextPage().get()
        XCTAssertEqual(third.records.map(\.balanceId), [balanceIds[2]])
        let previous = try await third.getPreviousPage().get()
        XCTAssertEqual(previous.records.map(\.balanceId), [balanceIds[1]])
    }
}
