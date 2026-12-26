//
//  AccountRemoteTestCase.swift
//  stellarsdkTests
//
//  Created by Rogobete Christian on 19.02.18.
//  Copyright © 2018 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

private let sdk = StellarSDK.testNet()

class AccountRemoteTestCase: XCTestCase {

    /// A funded account that sponsored the creation and the trustline of a second one, with the
    /// state it had before.
    private struct Sponsorship {
        let sponsor: KeyPair
        let sponsored: KeyPair
        let issuer: KeyPair
        let sponsorBalanceBefore: String
        let sponsorSequenceBefore: Int64
        let transaction: TransactionResponse
    }

    /// In one transaction the sponsor trusts IOM, begins to sponsor a new account, creates it with
    /// 10 XLM and lets it trust IOM. After the end of the sponsorship it becomes a signer of the
    /// new account with weight 2.
    private func makeSponsorship() async throws -> Sponsorship {
        let sponsor = try KeyPair.generateRandomKeyPair()
        let sponsored = try KeyPair.generateRandomKeyPair()
        let issuer = try KeyPair.generateRandomKeyPair()
        async let sponsorFunding: Void = fundTestAccountAndAwaitVisibility(accountId: sponsor.accountId, horizon: sdk)
        async let issuerFunding: Void = fundTestAccountAndAwaitVisibility(accountId: issuer.accountId, horizon: sdk)
        _ = try await (sponsorFunding, issuerFunding)

        let iom = try XCTUnwrap(ChangeTrustAsset(canonicalForm: "IOM:" + issuer.accountId))
        let operations = [
            ChangeTrustOperation(sourceAccountId: sponsor.accountId, asset: iom, limit: 100000000),
            BeginSponsoringFutureReservesOperation(sponsoredAccountId: sponsored.accountId),
            try CreateAccountOperation(sourceAccountId: sponsor.accountId, destinationAccountId: sponsored.accountId, startBalance: 10),
            ChangeTrustOperation(sourceAccountId: sponsored.accountId, asset: iom, limit: 100000000),
            EndSponsoringFutureReservesOperation(sponsoredAccountId: sponsored.accountId),
            try SetOptionsOperation(sourceAccountId: sponsored.accountId, signer: Signer.ed25519PublicKey(accountId: sponsor.accountId), signerWeight: 2)
        ]
        let account = try await sdk.accounts.getAccountDetails(accountId: sponsor.accountId).get()
        let sequenceBefore = account.sequenceNumber
        let transaction = try await sdk.submit(operations, source: account, signers: [sponsor, sponsored])
        return Sponsorship(sponsor: sponsor,
                           sponsored: sponsored,
                           issuer: issuer,
                           sponsorBalanceBefore: try nativeBalance(of: account),
                           sponsorSequenceBefore: sequenceBefore,
                           transaction: transaction)
    }

    private func nativeBalance(of account: AccountResponse) throws -> String {
        return try XCTUnwrap(account.balances.first { $0.assetType == AssetTypeAsString.NATIVE }).balance
    }

    private func amount(_ balance: String) throws -> Decimal {
        return try XCTUnwrap(Decimal(string: balance))
    }

    func testAccountDetails() async throws {
        let sponsorship = try await makeSponsorship()
        let transaction = sponsorship.transaction
        let sponsorId = sponsorship.sponsor.accountId
        let sponsoredId = sponsorship.sponsored.accountId
        let sponsor = try await readIngested(marker: (\.lastModifiedLedger, atLeast: transaction.ledger)) {
            try await sdk.accounts.getAccountDetails(accountId: sponsorId).get()
        }
        let sponsored = try await readIngested {
            try await sdk.accounts.getAccountDetails(accountId: sponsoredId).get()
        }

        let fee = try amount(transaction.feeCharged) / Decimal(StellarProtocolConstants.stroopsPerXlm)
        XCTAssertEqual(try amount(nativeBalance(of: sponsor)), try amount(sponsorship.sponsorBalanceBefore) - 10 - fee)
        XCTAssertEqual(sponsor.subentryCount, 1)
        XCTAssertEqual(sponsor.numSponsoring, 3)
        XCTAssertEqual(sponsor.numSponsored, 0)
        XCTAssertNil(sponsor.sponsor)
        XCTAssertEqual(sponsor.signers.map { "\($0.key) \($0.weight)" }, ["\(sponsorId) 1"])
        XCTAssertEqual(sponsor.sequenceNumber, sponsorship.sponsorSequenceBefore + 1)
        XCTAssertEqual(sponsor.sequenceLedger, transaction.ledger)
        XCTAssertEqual(sponsor.sequenceTime, String(Int(transaction.createdAt.timeIntervalSince1970)))

        XCTAssertEqual(try nativeBalance(of: sponsored), "10.0000000")
        XCTAssertEqual(sponsored.subentryCount, 2)
        XCTAssertEqual(sponsored.numSponsoring, 0)
        XCTAssertEqual(sponsored.numSponsored, 3)
        XCTAssertEqual(sponsored.sponsor, sponsorId)
        XCTAssertEqual(sponsored.signers.map { "\($0.key) \($0.weight)" }.sorted(), ["\(sponsoredId) 1", "\(sponsorId) 2"].sorted())
        // An account starts with the ledger of its creation in the upper 32 bits.
        XCTAssertEqual(sponsored.sequenceNumber, Int64(transaction.ledger) << 32)

        for (account, trustlineSponsor) in [(sponsor, nil), (sponsored, sponsorId)] {
            XCTAssertEqual(account.balances.count, 2)
            let trustline = try XCTUnwrap(account.balances.first { $0.assetCode == "IOM" })
            XCTAssertEqual(trustline.assetIssuer, sponsorship.issuer.accountId)
            XCTAssertEqual(trustline.balance, "0.0000000")
            XCTAssertEqual(trustline.limit, "100000000.0000000")
            XCTAssertEqual(trustline.sponsor, trustlineSponsor)
            XCTAssertTrue(account.signers.allSatisfy { $0.sponsor == nil })
            XCTAssertEqual(account.thresholds.lowThreshold, 0)
            XCTAssertEqual(account.thresholds.medThreshold, 0)
            XCTAssertEqual(account.thresholds.highThreshold, 0)
            XCTAssertFalse(account.flags.authRequired)
            XCTAssertFalse(account.flags.authRevocable)
            XCTAssertFalse(account.flags.authImmutable)
            XCTAssertFalse(account.flags.authClawbackEnabled)
        }
    }

    func testAccountQueries() async throws {
        let sponsorship = try await makeSponsorship()
        let sponsorId = sponsorship.sponsor.accountId
        let sponsoredId = sponsorship.sponsored.accountId
        let bothIds = [sponsorId, sponsoredId].sorted()
        _ = try await readIngested {
            try await sdk.accounts.getAccountDetails(accountId: sponsoredId).get()
        }

        let byAsset = try await sdk.accounts.getAccounts(asset: "IOM:" + sponsorship.issuer.accountId).get()
        XCTAssertEqual(byAsset.records.map(\.accountId).sorted(), bothIds)
        let bySigner = try await sdk.accounts.getAccounts(signer: sponsorId).get()
        XCTAssertEqual(bySigner.records.map(\.accountId).sorted(), bothIds)
        let bySponsor = try await sdk.accounts.getAccounts(sponsor: sponsorId).get()
        XCTAssertEqual(bySponsor.records.map(\.accountId), [sponsoredId])

        let firstPage = try await sdk.accounts.getAccounts(signer: sponsorId, limit: 1).get()
        let secondPage = try await firstPage.getNextPage().get()
        XCTAssertEqual(firstPage.records.count, 1)
        XCTAssertEqual((firstPage.records + secondPage.records).map(\.accountId).sorted(), bothIds)
        let thirdPage = try await secondPage.getNextPage().get()
        XCTAssertTrue(thirdPage.records.isEmpty)
        let previousPage = try await secondPage.getPreviousPage().get()
        XCTAssertEqual(previousPage.records.map(\.accountId), firstPage.records.map(\.accountId))
    }

    func testDataEntry() async throws {
        let keyPair = try KeyPair.generateRandomKeyPair()
        let accountId = keyPair.accountId
        try await fundTestAccountAndAwaitVisibility(accountId: accountId, horizon: sdk)
        let account = try await sdk.accounts.getAccountDetails(accountId: accountId).get()
        let name = "soneso"
        let initialValue = Data("is super".utf8)
        let changedValue = Data("is still super".utf8)

        _ = try await sdk.submit([ManageDataOperation(sourceAccountId: accountId, name: name, data: initialValue)], source: account, signers: [keyPair])
        let entry = try await readIngested {
            try await sdk.accounts.getDataForAccount(accountId: accountId, key: name).get()
        }
        XCTAssertEqual(entry.value, initialValue.base64EncodedString())

        let stream = sdk.accounts.streamAccountData(accountId: accountId, key: name)
        try await withStream(stream.onReceive, close: stream.closeStream) { events in
            try await events.waitForOpen()
            let current = try await events.next()
            XCTAssertEqual(current.value, initialValue.base64EncodedString())
            _ = try await sdk.submit([ManageDataOperation(sourceAccountId: accountId, name: name, data: changedValue)], source: account, signers: [keyPair])
            let changed = try await events.next()
            XCTAssertEqual(changed.value, changedValue.base64EncodedString())
        }
    }

    func testAccountStream() async throws {
        let payer = try KeyPair.generateRandomKeyPair()
        let receiver = try KeyPair.generateRandomKeyPair()
        async let payerFunding: Void = fundTestAccountAndAwaitVisibility(accountId: payer.accountId, horizon: sdk)
        async let receiverFunding: Void = fundTestAccountAndAwaitVisibility(accountId: receiver.accountId, horizon: sdk)
        _ = try await (payerFunding, receiverFunding)

        let receiverBefore = try await sdk.accounts.getAccountDetails(accountId: receiver.accountId).get()
        let paid = try XCTUnwrap(Decimal(string: "1.2345678"))
        let native = try XCTUnwrap(Asset(type: AssetType.ASSET_TYPE_NATIVE))
        let payment = try PaymentOperation(sourceAccountId: nil, destinationAccountId: receiver.accountId, asset: native, amount: paid)
        let account = try await sdk.accounts.getAccountDetails(accountId: payer.accountId).get()
        let transaction = try await sdk.submit([payment], source: account, signers: [payer])
        _ = try await readIngested(marker: (\.lastModifiedLedger, atLeast: transaction.ledger)) {
            try await sdk.accounts.getAccountDetails(accountId: receiver.accountId).get()
        }

        let stream = sdk.accounts.streamAccount(accountId: receiver.accountId)
        try await withStream(stream.onReceive, close: stream.closeStream) { events in
            try await events.waitForOpen()
            let received = try await events.next()
            XCTAssertEqual(received.accountId, receiver.accountId)
            XCTAssertEqual(try amount(nativeBalance(of: received)), try amount(nativeBalance(of: receiverBefore)) + paid)
        }
    }
}
