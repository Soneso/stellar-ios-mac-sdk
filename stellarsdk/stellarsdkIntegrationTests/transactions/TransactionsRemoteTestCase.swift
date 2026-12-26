//
//  TransactionsRemoteTestCase.swift
//  stellarsdkTests
//
//  Created by Razvan Chelemen on 08/02/2018.
//  Copyright © 2018 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

private let sdk = StellarSDK.testNet()

class TransactionsRemoteTestCase: XCTestCase {

    /// The signature of a key pair over a transaction hash, in the form Horizon returns it.
    private func signature(of keyPair: KeyPair, over hash: Data) -> String {
        return Data(keyPair.sign([UInt8](hash))).base64EncodedString()
    }

    func testHorizonResponseFields() async throws {
        let keyPair = try KeyPair.generateRandomKeyPair()
        let sponsor = try KeyPair.generateRandomKeyPair()
        let accountId = keyPair.accountId
        async let funding: Void = fundTestAccountAndAwaitVisibility(accountId: accountId, horizon: sdk)
        async let sponsorFunding: Void = fundTestAccountAndAwaitVisibility(accountId: sponsor.accountId, horizon: sdk)
        _ = try await (funding, sponsorFunding)

        let account = try await sdk.accounts.getAccountDetails(accountId: accountId).get()
        let muxedId: UInt64 = 123
        let muxed = MuxedAccount(keyPair: keyPair, sequenceNumber: account.sequenceNumber, id: muxedId)
        let asset = try XCTUnwrap(Asset(type: AssetType.ASSET_TYPE_CREDIT_ALPHANUM4, code: "FLDS", issuer: keyPair))
        let flags = AccountFlags.AUTH_REQUIRED_FLAG | AccountFlags.AUTH_REVOCABLE_FLAG | AccountFlags.AUTH_CLAWBACK_ENABLED_FLAG
        let claimant = Claimant(destination: sponsor.accountId, predicate: Claimant.predicateUnconditional())
        let submitted = try await sdk.submit([
            try SetOptionsOperation(sourceAccountId: nil, setFlags: flags),
            CreateClaimableBalanceOperation(asset: asset, amount: 1, claimants: [claimant]),
            BeginSponsoringFutureReservesOperation(sponsoredAccountId: accountId, sponsoringAccountId: sponsor.accountId),
            ManageDataOperation(sourceAccountId: accountId, name: "response-fields", data: Data("value".utf8)),
            EndSponsoringFutureReservesOperation(sponsoredAccountId: accountId)
        ], source: muxed, signers: [keyPair, sponsor])
        XCTAssertEqual(submitted.successful, true)
        XCTAssertEqual(submitted.sourceAccountMuxed, muxed.accountId)
        XCTAssertEqual(submitted.sourceAccountMuxedId, String(muxedId))
        let fetched = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: submitted.transactionHash).get()
        }
        XCTAssertEqual(fetched.successful, true)
        XCTAssertEqual(fetched.sourceAccountMuxed, muxed.accountId)
        XCTAssertEqual(fetched.sourceAccountMuxedId, String(muxedId))

        let balanceId = try XCTUnwrap(submitted.getCreatedClaimableBalanceId(operationIndex: 1))
        let balance = try await sdk.claimableBalances.getClaimableBalance(balanceId: balanceId).get()
        XCTAssertEqual(balance.flags.clawbackEnabled, true)
        XCTAssertEqual(balance.sponsor, accountId)
        let transactionsLink = balance.links.transactions
        let operationsLink = balance.links.operations
        XCTAssertTrue(transactionsLink.href.contains("/transactions"))
        XCTAssertEqual(transactionsLink.templated, true)
        XCTAssertTrue(operationsLink.href.contains("/operations"))
        XCTAssertEqual(operationsLink.templated, true)

        let operations = try await sdk.operations.getOperations(forTransaction: submitted.transactionHash, join: "transactions").get()
        let sponsoredData = try XCTUnwrap(operations.records.compactMap { $0 as? ManageDataOperationResponse }.first)
        XCTAssertEqual(sponsoredData.sponsor, sponsor.accountId)
        XCTAssertEqual(sponsoredData.transaction?.sourceAccountMuxedId, String(muxedId))
        XCTAssertEqual(sponsoredData.transaction?.successful, true)
        let created = try XCTUnwrap(operations.records.compactMap { $0 as? CreateClaimableBalanceOperationResponse }.first)
        XCTAssertEqual(created.sponsor, accountId)

        let effects = try await sdk.effects.getEffects(forTransaction: submitted.transactionHash).get()
        let enabled = try XCTUnwrap(effects.records.compactMap { $0 as? AccountFlagsUpdatedEffectResponse }.first)
        XCTAssertEqual(enabled.authRequired, true)
        XCTAssertNil(enabled.authImmutable)

        let clear = try SetOptionsOperation(sourceAccountId: nil, clearFlags: AccountFlags.AUTH_REQUIRED_FLAG)
        let cleared = try await sdk.submit([clear], source: muxed, signers: [keyPair])
        _ = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: cleared.transactionHash).get()
        }
        let clearedEffects = try await sdk.effects.getEffects(forTransaction: cleared.transactionHash).get()
        let disabled = try XCTUnwrap(clearedEffects.records.compactMap { $0 as? AccountFlagsUpdatedEffectResponse }.first)
        XCTAssertEqual(disabled.authRequired, false)
        XCTAssertNil(disabled.authRevocable)
        XCTAssertNil(disabled.authImmutable)
    }

    func testTwoSignersSentAsAnEnvelope() async throws {
        let first = try KeyPair.generateRandomKeyPair()
        let second = try KeyPair.generateRandomKeyPair()
        async let firstFunding: Void = fundTestAccountAndAwaitVisibility(accountId: first.accountId, horizon: sdk)
        async let secondFunding: Void = fundTestAccountAndAwaitVisibility(accountId: second.accountId, horizon: sdk)
        _ = try await (firstFunding, secondFunding)

        let account = try await sdk.accounts.getAccountDetails(accountId: first.accountId).get()
        let sequenceBefore = account.sequenceNumber
        let native = try XCTUnwrap(Asset(type: AssetType.ASSET_TYPE_NATIVE))
        let transaction = try Transaction(sourceAccount: account, operations: [
            try PaymentOperation(sourceAccountId: nil, destinationAccountId: second.accountId, asset: native, amount: 1.5),
            try PaymentOperation(sourceAccountId: second.accountId, destinationAccountId: first.accountId, asset: native, amount: 3.5)
        ], memo: .text("two signers"))
        try transaction.sign(keyPair: first, network: .testnet)
        try transaction.sign(keyPair: second, network: .testnet)
        let envelope = try transaction.encodedEnvelope()
        let hash = try transaction.getTransactionHash(network: .testnet)
        let hashData = try transaction.getTransactionHashData(network: .testnet)

        _ = try await sdk.transactions.postTransaction(transactionEnvelope: envelope).get()
        let details = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: hash).get()
        }
        XCTAssertEqual(details.transactionHash, hash)
        XCTAssertTrue(details.successful)
        XCTAssertEqual(details.sourceAccount, first.accountId)
        XCTAssertEqual(details.sourceAccountSequence, String(sequenceBefore + 1))
        XCTAssertEqual(details.operationCount, 2)
        XCTAssertEqual(details.feeAccount, first.accountId)
        // The SDK offers the base fee for each of the two operations. The network never takes less,
        // so it charges exactly the offer.
        let fee = String(2 * Transaction.minBaseFee)
        XCTAssertEqual(details.feeCharged, fee)
        XCTAssertEqual(details.maxFee, fee)
        XCTAssertEqual(details.signatures, [signature(of: first, over: hashData), signature(of: second, over: hashData)])
        XCTAssertEqual(details.memo, .text("two signers"))
        XCTAssertEqual(details.transactionEnvelope.xdrEncoded, envelope)

        // A page starts after its cursor, so this one starts with the own record.
        let cursor = try XCTUnwrap(Int64(details.pagingToken)) - 1
        let byLedger = try await sdk.transactions.getTransactions(forLedger: String(details.ledger), from: String(cursor), limit: 1).get()
        XCTAssertEqual(byLedger.records.map(\.transactionHash), [hash])

        // The account has two transactions, the one that created it and this one.
        let firstPage = try await sdk.transactions.getTransactions(forAccount: first.accountId, order: .descending, limit: 1).get()
        XCTAssertEqual(firstPage.records.map(\.transactionHash), [hash])
        let secondPage = try await firstPage.getNextPage().get()
        XCTAssertEqual(secondPage.records.count, 1)
        XCTAssertLessThan(try XCTUnwrap(secondPage.records.first).ledger, details.ledger)
        let thirdPage = try await secondPage.getNextPage().get()
        XCTAssertTrue(thirdPage.records.isEmpty)
        let previousPage = try await secondPage.getPreviousPage().get()
        XCTAssertEqual(previousPage.records.map(\.transactionHash), [hash])
    }

    func testPreconditions() async throws {
        let keyPair = try KeyPair.generateRandomKeyPair()
        let extraSigner = try KeyPair.generateRandomKeyPair()
        try await fundTestAccountAndAwaitVisibility(accountId: keyPair.accountId, horizon: sdk)
        let account = try await sdk.accounts.getAccountDetails(accountId: keyPair.accountId).get()
        let operation = BumpSequenceOperation(bumpTo: 0, sourceAccountId: nil)
        let previous = try await sdk.submit([operation], source: account, signers: [keyPair])
        let previousSequence = account.sequenceNumber
        // The network compares age and ledger gap with the last change of the sequence number.
        _ = try await readIngested {
            try await sdk.ledgers.getLedger(sequenceNumber: String(previous.ledger + 1)).get()
        }

        let now = UInt64(Date().timeIntervalSince1970)
        let timeBounds = TimeBounds(minTime: now - 3600, maxTime: now + 3600)
        let ledgerBounds = LedgerBounds(minLedger: UInt32(previous.ledger), maxLedger: UInt32(previous.ledger) + 100_000)
        let preconditions = TransactionPreconditions(ledgerBounds: ledgerBounds,
                                                     timeBounds: timeBounds,
                                                     minSeqNumber: previousSequence,
                                                     minSeqAge: 1,
                                                     minSeqLedgerGap: 1,
                                                     extraSigners: [Signer.ed25519PublicKey(keyPair: extraSigner)])
        let transaction = try Transaction(sourceAccount: account, operations: [operation], memo: Memo.none, preconditions: preconditions)
        try transaction.sign(keyPair: keyPair, network: .testnet)
        try transaction.sign(keyPair: extraSigner, network: .testnet)
        let submitted = try await sdk.transactions.submitTransaction(transaction: transaction).get()

        let details = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: submitted.transactionHash).get()
        }
        let returned = try XCTUnwrap(details.preconditions)
        XCTAssertEqual(returned.timeBounds?.minTime, String(timeBounds.minTime))
        XCTAssertEqual(returned.timeBounds?.maxTime, String(timeBounds.maxTime))
        XCTAssertEqual(returned.ledgerBounds?.minLedger, Int(ledgerBounds.minLedger))
        XCTAssertEqual(returned.ledgerBounds?.maxLedger, Int(ledgerBounds.maxLedger))
        XCTAssertEqual(returned.minAccountSequence, String(previousSequence))
        XCTAssertEqual(returned.minAccountSequenceAge, "1")
        XCTAssertEqual(returned.minAccountSequenceLedgerGap, 1)
        XCTAssertEqual(returned.extraSigners, [extraSigner.accountId])
    }

    func testFeeBump() async throws {
        let sender = try KeyPair.generateRandomKeyPair()
        let receiver = try KeyPair.generateRandomKeyPair()
        let payer = try KeyPair.generateRandomKeyPair()
        async let senderFunding: Void = fundTestAccountAndAwaitVisibility(accountId: sender.accountId, horizon: sdk)
        async let receiverFunding: Void = fundTestAccountAndAwaitVisibility(accountId: receiver.accountId, horizon: sdk)
        async let payerFunding: Void = fundTestAccountAndAwaitVisibility(accountId: payer.accountId, horizon: sdk)
        _ = try await (senderFunding, receiverFunding, payerFunding)
        let senderAccount = try await sdk.accounts.getAccountDetails(accountId: sender.accountId).get()
        let payerBefore = try await sdk.accounts.getAccountDetails(accountId: payer.accountId).get()

        let native = try XCTUnwrap(Asset(type: AssetType.ASSET_TYPE_NATIVE))
        let payment = try PaymentOperation(sourceAccountId: nil, destinationAccountId: receiver.accountId, asset: native, amount: 1.5)
        let inner = try Transaction(sourceAccount: senderAccount, operations: [payment], memo: Memo.none)
        try inner.sign(keyPair: sender, network: .testnet)
        let muxedId: UInt64 = 9919191919
        // A fee bump does not use the sequence number of the account that pays.
        let muxedPayer = MuxedAccount(keyPair: payer, sequenceNumber: 0, id: muxedId)
        let feeBump = try FeeBumpTransaction(sourceAccount: muxedPayer, fee: 400, innerTransaction: inner)
        try feeBump.sign(keyPair: payer, network: .testnet)
        let submitted = try await sdk.transactions.submitFeeBumpTransaction(transaction: feeBump).get()

        let outerHash = try feeBump.getTransactionHash(network: .testnet)
        let innerHash = try inner.getTransactionHash(network: .testnet)
        let outerSignature = signature(of: payer, over: try feeBump.getTransactionHashData(network: .testnet))
        let innerSignature = signature(of: sender, over: try inner.getTransactionHashData(network: .testnet))
        for (hash, ownSignature) in [(outerHash, outerSignature), (innerHash, innerSignature)] {
            let details = try await readIngested {
                try await sdk.transactions.getTransactionDetails(transactionHash: hash).get()
            }
            XCTAssertEqual(details.id, hash)
            XCTAssertEqual(details.transactionHash, hash)
            XCTAssertEqual(details.signatures, [ownSignature])
            XCTAssertEqual(details.feeAccount, payer.accountId)
            XCTAssertEqual(details.feeAccountMuxed, muxedPayer.accountId)
            XCTAssertEqual(details.feeAccountMuxedId, String(muxedId))
            XCTAssertEqual(details.maxFee, "400")
            XCTAssertEqual(details.feeCharged, submitted.feeCharged)
            XCTAssertEqual(details.feeBumpTransactionResponse?.transactionHash, outerHash)
            XCTAssertEqual(details.feeBumpTransactionResponse?.signatures, [outerSignature])
            XCTAssertEqual(details.innerTransactionResponse?.transactionHash, innerHash)
            XCTAssertEqual(details.innerTransactionResponse?.maxFee, "100")
            XCTAssertEqual(details.innerTransactionResponse?.signatures, [innerSignature])
        }

        let fee = try XCTUnwrap(Decimal(string: submitted.feeCharged)) / Decimal(StellarProtocolConstants.stroopsPerXlm)
        let senderAfter = try await sdk.accounts.getAccountDetails(accountId: sender.accountId).get()
        let payerAfter = try await sdk.accounts.getAccountDetails(accountId: payer.accountId).get()
        XCTAssertEqual(try senderAfter.nativeBalance(), try senderAccount.nativeBalance() - 1.5)
        XCTAssertEqual(try payerAfter.nativeBalance(), try payerBefore.nativeBalance() - fee)
    }
}
