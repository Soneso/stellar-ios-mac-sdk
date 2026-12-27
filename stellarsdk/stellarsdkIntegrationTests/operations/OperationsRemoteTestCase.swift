//
//  OperationsRemoteTestCase.swift
//  stellarsdkTests
//
//  Created by Razvan Chelemen on 06/02/2018.
//  Copyright © 2018 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

private let sdk = StellarSDK.testNet()

class OperationsRemoteTestCase: XCTestCase {

    func testOperationsOfAnAccount() async throws {
        let keyPair = try KeyPair.generateRandomKeyPair()
        let issuer = try KeyPair.generateRandomKeyPair()
        let merged = try KeyPair.generateRandomKeyPair()
        let accountId = keyPair.accountId
        async let funding: Void = fundTestAccountAndAwaitVisibility(accountId: accountId, horizon: sdk)
        async let issuerFunding: Void = fundTestAccountAndAwaitVisibility(accountId: issuer.accountId, horizon: sdk)
        _ = try await (funding, issuerFunding)

        let account = try await sdk.accounts.getAccountDetails(accountId: accountId).get()
        let bumpTo = account.sequenceNumber + 100
        let native = try XCTUnwrap(Asset(type: AssetType.ASSET_TYPE_NATIVE))
        let iom = try XCTUnwrap(ChangeTrustAsset(canonicalForm: "IOM:" + issuer.accountId))
        let transaction = try await sdk.submit([
            try CreateAccountOperation(sourceAccountId: nil, destinationAccountId: merged.accountId, startBalance: 100),
            try SetOptionsOperation(sourceAccountId: nil, masterKeyWeight: 5, lowThreshold: 1, mediumThreshold: 2, highThreshold: 3, homeDomain: "www.soneso.com"),
            ChangeTrustOperation(sourceAccountId: nil, asset: iom, limit: 1000),
            ManageSellOfferOperation(sourceAccountId: nil, selling: native, buying: iom, amount: 10, price: Price(numerator: 2, denominator: 1), offerId: 0),
            CreatePassiveSellOfferOperation(sourceAccountId: nil, selling: native, buying: iom, amount: 20, price: Price(numerator: 5, denominator: 2)),
            BumpSequenceOperation(bumpTo: bumpTo, sourceAccountId: nil)
        ], source: account, signers: [keyPair])

        let mergedAccount = try await readIngested {
            try await sdk.accounts.getAccountDetails(accountId: merged.accountId).get()
        }
        let muxedId: UInt64 = 9919191919
        let muxedDestination = try MuxedAccount(accountId: accountId, id: muxedId)
        let mergeTransaction = try await sdk.submit([
            try AccountMergeOperation(destinationAccountId: muxedDestination.accountId, sourceAccountId: nil)
        ], source: mergedAccount, signers: [merged])
        _ = try await readIngested {
            try await sdk.ledgers.getLedger(sequenceNumber: String(mergeTransaction.ledger)).get()
        }

        let operations = try await sdk.operations.getOperations(forTransaction: transaction.transactionHash, order: .ascending).get().records
        XCTAssertEqual(operations.map(\.operationTypeString),
                       ["create_account", "set_options", "change_trust", "manage_sell_offer", "create_passive_sell_offer", "bump_sequence"])

        let creation = try XCTUnwrap(operations.compactMap { $0 as? AccountCreatedOperationResponse }.first)
        XCTAssertEqual(creation.funder, accountId)
        XCTAssertEqual(creation.account, merged.accountId)
        XCTAssertEqual(creation.startingBalance, 100)

        let options = try XCTUnwrap(operations.compactMap { $0 as? SetOptionsOperationResponse }.first)
        XCTAssertEqual(options.homeDomain, "www.soneso.com")
        XCTAssertEqual(options.masterKeyWeight, 5)
        XCTAssertEqual(options.lowThreshold, 1)
        XCTAssertEqual(options.medThreshold, 2)
        XCTAssertEqual(options.highThreshold, 3)

        let trust = try XCTUnwrap(operations.compactMap { $0 as? ChangeTrustOperationResponse }.first)
        XCTAssertEqual(trust.trustor, accountId)
        XCTAssertEqual(trust.trustee, issuer.accountId)
        XCTAssertEqual(trust.assetCode, "IOM")
        XCTAssertEqual(trust.assetIssuer, issuer.accountId)
        XCTAssertEqual(trust.limit, "1000.0000000")

        let offer = try XCTUnwrap(operations.compactMap { $0 as? ManageSellOfferOperationResponse }.first)
        XCTAssertEqual(offer.offerId, "0")
        XCTAssertEqual(offer.sellingAssetType, AssetTypeAsString.NATIVE)
        XCTAssertEqual(offer.buyingAssetCode, "IOM")
        XCTAssertEqual(offer.buyingAssetIssuer, issuer.accountId)
        XCTAssertEqual(offer.amount, "10.0000000")
        XCTAssertEqual(offer.price, "2.0000000")
        XCTAssertEqual(offer.priceR.numerator, 2)
        XCTAssertEqual(offer.priceR.denominator, 1)

        let passiveOffer = try XCTUnwrap(operations.compactMap { $0 as? CreatePassiveSellOfferOperationResponse }.first)
        XCTAssertEqual(passiveOffer.sellingAssetType, AssetTypeAsString.NATIVE)
        XCTAssertEqual(passiveOffer.buyingAssetCode, "IOM")
        XCTAssertEqual(passiveOffer.buyingAssetIssuer, issuer.accountId)
        XCTAssertEqual(passiveOffer.amount, "20.0000000")
        XCTAssertEqual(passiveOffer.price, "2.5000000")
        XCTAssertEqual(passiveOffer.priceR.numerator, 5)
        XCTAssertEqual(passiveOffer.priceR.denominator, 2)

        let bump = try XCTUnwrap(operations.compactMap { $0 as? BumpSequenceOperationResponse }.first)
        XCTAssertEqual(bump.bumpTo, String(bumpTo))

        let mergeOperations = try await sdk.operations.getOperations(forTransaction: mergeTransaction.transactionHash).get().records
        XCTAssertEqual(mergeOperations.map(\.operationTypeString), ["account_merge"])
        let merge = try XCTUnwrap(mergeOperations.first as? AccountMergeOperationResponse)
        XCTAssertEqual(merge.account, merged.accountId)
        XCTAssertEqual(merge.into, accountId)
        XCTAssertEqual(merge.intoMuxed, muxedDestination.accountId)
        XCTAssertEqual(merge.intoMuxedId, String(muxedId))

        let firstPage = try await sdk.operations.getOperations(forAccount: accountId, order: .descending, limit: 4, join: "transactions").get()
        let secondPage = try await firstPage.getNextPage().get()
        XCTAssertEqual(firstPage.records.count, 4)
        let accountOperations = firstPage.records + secondPage.records
        XCTAssertEqual(accountOperations.count, 8)
        XCTAssertEqual(accountOperations.dropLast().map(\.id), [merge.id] + operations.reversed().map(\.id))
        let ownCreation = try XCTUnwrap(accountOperations.last as? AccountCreatedOperationResponse)
        XCTAssertEqual(ownCreation.account, accountId)
        XCTAssertEqual(accountOperations.map { $0.transaction?.transactionHash }, accountOperations.map(\.transactionHash))

        // A page starts after its cursor, so this one starts with the own record.
        let cursor = try XCTUnwrap(Int64(merge.pagingToken)) - 1
        let byLedger = try await sdk.operations.getOperations(forLedger: String(mergeTransaction.ledger), from: String(cursor), limit: 1).get()
        XCTAssertEqual(byLedger.records.map(\.id), [merge.id])
        let byId = try await sdk.operations.getOperationDetails(operationId: merge.id).get()
        XCTAssertEqual(byId.id, merge.id)
        XCTAssertEqual(byId.transactionHash, mergeTransaction.transactionHash)
        XCTAssertTrue(byId is AccountMergeOperationResponse)

        let accountAfter = try await sdk.accounts.getAccountDetails(accountId: accountId).get()
        XCTAssertEqual(accountAfter.homeDomain, "www.soneso.com")
        XCTAssertEqual(accountAfter.thresholds.lowThreshold, 1)
        XCTAssertEqual(accountAfter.thresholds.medThreshold, 2)
        XCTAssertEqual(accountAfter.thresholds.highThreshold, 3)
        let mergedAfter = await sdk.accounts.getAccountDetails(accountId: merged.accountId)
        guard case .failure(.notFound) = mergedAfter else {
            return XCTFail("the merged account still exists: \(mergedAfter)")
        }
    }

    func testSponsorshipAndItsEnd() async throws {
        let sponsor = try KeyPair.generateRandomKeyPair()
        let sponsored = try KeyPair.generateRandomKeyPair()
        let claimant = try KeyPair.generateRandomKeyPair()
        let cosigner = try KeyPair.generateRandomKeyPair()
        let sponsorId = sponsor.accountId
        let sponsoredId = sponsored.accountId
        try await fundTestAccountAndAwaitVisibility(accountId: sponsorId, horizon: sdk)

        let account = try await sdk.accounts.getAccountDetails(accountId: sponsorId).get()
        let native = try XCTUnwrap(Asset(type: AssetType.ASSET_TYPE_NATIVE))
        let token = try XCTUnwrap(ChangeTrustAsset(canonicalForm: "TOKEN:" + sponsorId))
        let signerHash = Data(0..<32)
        let hashSigner = Signer.sha256Hash(hash: signerHash)
        let keySigner = Signer.ed25519PublicKey(keyPair: cosigner)
        let operations = [
            BeginSponsoringFutureReservesOperation(sponsoredAccountId: sponsoredId),
            try CreateAccountOperation(sourceAccountId: nil, destinationAccountId: sponsoredId, startBalance: 10),
            ManageDataOperation(sourceAccountId: sponsoredId, name: "soneso", data: Data("is super".utf8)),
            ChangeTrustOperation(sourceAccountId: sponsoredId, asset: token),
            try PaymentOperation(sourceAccountId: nil, destinationAccountId: sponsoredId, asset: token, amount: 100),
            ManageSellOfferOperation(sourceAccountId: sponsoredId, selling: token, buying: native, amount: 10, price: Price(numerator: 1, denominator: 1), offerId: 0),
            CreateClaimableBalanceOperation(asset: native, amount: 2, claimants: [Claimant(destination: claimant.accountId)], sourceAccountId: sponsoredId),
            try SetOptionsOperation(sourceAccountId: sponsoredId, signer: hashSigner, signerWeight: 1),
            try SetOptionsOperation(sourceAccountId: sponsoredId, signer: keySigner, signerWeight: 1),
            EndSponsoringFutureReservesOperation(sponsoredAccountId: sponsoredId)
        ]
        let sponsorship = try await sdk.submit(operations, source: account, signers: [sponsor, sponsored])
        let balanceIndex = try XCTUnwrap(operations.firstIndex { $0 is CreateClaimableBalanceOperation })
        let balanceId = try XCTUnwrap(sponsorship.getCreatedClaimableBalanceId(operationIndex: balanceIndex))
        let addedSigners = [try signerHash.encodeSha256Hash(), cosigner.accountId]

        /// Checks who carries the reserves after a transaction. The offer and the claimable balance
        /// name the sponsor in each case, the account, its trustline and its signers `entrySponsor`.
        func assertSponsors(after transaction: TransactionResponse, entrySponsor: String?, numSponsored: Int, numSponsoring: Int, line: UInt = #line) async throws {
            let sponsoredAccount = try await readIngested(marker: (\.lastModifiedLedger, atLeast: transaction.ledger)) {
                try await sdk.accounts.getAccountDetails(accountId: sponsoredId).get()
            }
            XCTAssertEqual(sponsoredAccount.sponsor, entrySponsor, line: line)
            XCTAssertEqual(sponsoredAccount.numSponsored, numSponsored, line: line)
            XCTAssertEqual(sponsoredAccount.numSponsoring, 0, line: line)
            let trustline = try XCTUnwrap(sponsoredAccount.balances.first { $0.assetCode == "TOKEN" }, line: line)
            XCTAssertEqual(trustline.sponsor, entrySponsor, line: line)
            let signers = sponsoredAccount.signers.filter { $0.key != sponsoredId }
            XCTAssertEqual(signers.map(\.key).sorted(), addedSigners.sorted(), line: line)
            XCTAssertTrue(signers.allSatisfy { $0.sponsor == entrySponsor }, line: line)

            let sponsorAccount = try await sdk.accounts.getAccountDetails(accountId: sponsorId).get()
            XCTAssertEqual(sponsorAccount.numSponsoring, numSponsoring, line: line)
            XCTAssertEqual(sponsorAccount.numSponsored, 0, line: line)
            let offers = try await sdk.offers.getOffers(forAccount: sponsoredId).get()
            XCTAssertEqual(offers.records.map(\.sponsor), [sponsorId], line: line)
            let balance = try await sdk.claimableBalances.getClaimableBalance(balanceId: balanceId).get()
            XCTAssertEqual(balance.sponsor, sponsorId, line: line)
        }

        // Two entries for the account, one each for data, trustline, offer and both signers. The
        // claimable balance counts one for its claimant, only at the sponsor.
        try await assertSponsors(after: sponsorship, entrySponsor: sponsorId, numSponsored: 7, numSponsoring: 8)

        let revocation = try await sdk.submit([
            RevokeSponsorshipOperation(ledgerKey: try RevokeSponsorshipOperation.revokeAccountSponsorshipLedgerKey(accountId: sponsoredId)),
            RevokeSponsorshipOperation(ledgerKey: try RevokeSponsorshipOperation.revokeDataSponsorshipLedgerKey(accountId: sponsoredId, dataName: "soneso")),
            RevokeSponsorshipOperation(ledgerKey: try RevokeSponsorshipOperation.revokeTrustlineSponsorshipLedgerKey(accountId: sponsoredId, asset: token)),
            RevokeSponsorshipOperation(signerAccountId: sponsoredId, signerKey: hashSigner),
            RevokeSponsorshipOperation(signerAccountId: sponsoredId, signerKey: keySigner)
        ], source: account, signers: [sponsor])
        // The offer and the claimant of the balance remain.
        try await assertSponsors(after: revocation, entrySponsor: nil, numSponsored: 1, numSponsoring: 2)
    }
}
