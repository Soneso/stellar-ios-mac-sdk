//
//  PaymentsTestCase.swift
//  stellarsdkTests
//
//  Created by Rogobete Christian on 10.02.18.
//  Copyright © 2018 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

private let sdk = StellarSDK.testNet()

class PaymentsTestCase: XCTestCase {

    func testPaymentsWithMuxedAccounts() async throws {
        let sender = try KeyPair.generateRandomKeyPair()
        let receiver = try KeyPair.generateRandomKeyPair()
        async let senderFunding: Void = fundTestAccountAndAwaitVisibility(accountId: sender.accountId, horizon: sdk)
        async let receiverFunding: Void = fundTestAccountAndAwaitVisibility(accountId: receiver.accountId, horizon: sdk)
        _ = try await (senderFunding, receiverFunding)
        let senderAccount = try await sdk.accounts.getAccountDetails(accountId: sender.accountId).get()
        let receiverBefore = try await sdk.accounts.getAccountDetails(accountId: receiver.accountId).get()

        let senderMuxedId: UInt64 = 1278881
        let receiverMuxedId: UInt64 = 9919191919
        let muxedSender = MuxedAccount(keyPair: sender, sequenceNumber: senderAccount.sequenceNumber, id: senderMuxedId)
        let muxedReceiver = try MuxedAccount(accountId: receiver.accountId, id: receiverMuxedId)
        let native = try XCTUnwrap(Asset(type: AssetType.ASSET_TYPE_NATIVE))
        let iom = try XCTUnwrap(ChangeTrustAsset(canonicalForm: "IOM:" + sender.accountId))
        let transaction = try await sdk.submit([
            ChangeTrustOperation(sourceAccountId: receiver.accountId, asset: iom),
            try PaymentOperation(sourceAccountId: nil, destinationAccountId: muxedReceiver.accountId, asset: native, amount: 1.5),
            try PaymentOperation(sourceAccountId: nil, destinationAccountId: muxedReceiver.accountId, asset: iom, amount: 2.5)
        ], source: muxedSender, signers: [sender, receiver])
        let receiverAfter = try await readIngested(marker: (\.lastModifiedLedger, atLeast: transaction.ledger)) {
            try await sdk.accounts.getAccountDetails(accountId: receiver.accountId).get()
        }

        let byTransaction = try await sdk.payments.getPayments(forTransaction: transaction.transactionHash, order: .ascending).get()
        let payments = byTransaction.records.compactMap { $0 as? PaymentOperationResponse }
        XCTAssertEqual(byTransaction.records.count, 2)
        XCTAssertEqual(payments.map(\.amount), ["1.5000000", "2.5000000"])
        XCTAssertEqual(payments.map(\.assetType), [AssetTypeAsString.NATIVE, AssetTypeAsString.CREDIT_ALPHANUM4])
        XCTAssertEqual(payments.map(\.assetCode), [nil, "IOM"])
        XCTAssertEqual(payments.map(\.assetIssuer), [nil, sender.accountId])
        for payment in payments {
            XCTAssertEqual(payment.from, sender.accountId)
            XCTAssertEqual(payment.fromMuxed, muxedSender.accountId)
            XCTAssertEqual(payment.fromMuxedId, String(senderMuxedId))
            XCTAssertEqual(payment.to, receiver.accountId)
            XCTAssertEqual(payment.toMuxed, muxedReceiver.accountId)
            XCTAssertEqual(payment.toMuxedId, String(receiverMuxedId))
        }

        let byAccount = try await sdk.payments.getPayments(forAccount: receiver.accountId, order: .ascending).get()
        let creation = try XCTUnwrap(byAccount.records.first as? AccountCreatedOperationResponse)
        XCTAssertEqual(creation.account, receiver.accountId)
        XCTAssertEqual(byAccount.records.dropFirst().map(\.id), payments.map(\.id))
        let firstPayment = try XCTUnwrap(payments.first)
        // A page starts after its cursor, so this one starts with the own record.
        let cursor = try XCTUnwrap(Int64(firstPayment.pagingToken)) - 1
        let byLedger = try await sdk.payments.getPayments(forLedger: String(transaction.ledger), from: String(cursor), limit: 1).get()
        XCTAssertEqual(byLedger.records.map(\.id), [firstPayment.id])

        XCTAssertEqual(try receiverAfter.nativeBalance(), try receiverBefore.nativeBalance() + 1.5)
        XCTAssertEqual(receiverAfter.balances.first { $0.assetCode == "IOM" }?.balance, "2.5000000")
    }

    func testDestinationRequiresMemo() async throws {
        let sender = try KeyPair.generateRandomKeyPair()
        let receiver = try KeyPair.generateRandomKeyPair()
        async let senderFunding: Void = fundTestAccountAndAwaitVisibility(accountId: sender.accountId, horizon: sdk)
        async let receiverFunding: Void = fundTestAccountAndAwaitVisibility(accountId: receiver.accountId, horizon: sdk)
        _ = try await (senderFunding, receiverFunding)
        let receiverAccount = try await sdk.accounts.getAccountDetails(accountId: receiver.accountId).get()
        let memoRequired = "config.memo_required"
        _ = try await sdk.submit([ManageDataOperation(sourceAccountId: nil, name: memoRequired, data: Data("1".utf8))], source: receiverAccount, signers: [receiver])
        _ = try await readIngested {
            try await sdk.accounts.getDataForAccount(accountId: receiver.accountId, key: memoRequired).get()
        }

        let native = try XCTUnwrap(Asset(type: AssetType.ASSET_TYPE_NATIVE))
        let toSender = try PaymentOperation(sourceAccountId: nil, destinationAccountId: sender.accountId, asset: native, amount: 1.5)
        let toReceiver = try PaymentOperation(sourceAccountId: nil, destinationAccountId: receiver.accountId, asset: native, amount: 1.5)
        // The SDK refuses before it submits, so the sequence number stays free. Each transaction
        // gets its own account object, because building one raises the number of its object.
        let sequenceNumber = try await sdk.accounts.getAccountDetails(accountId: sender.accountId).get().sequenceNumber
        for operations in [[toReceiver], [toSender, toReceiver]] {
            do {
                _ = try await sdk.submit(operations, source: Account(keyPair: sender, sequenceNumber: sequenceNumber), signers: [sender])
                XCTFail("the payment without a memo was not refused")
            } catch HorizonTestError.destinationRequiresMemo(let accountId) {
                XCTAssertEqual(accountId, receiver.accountId)
            }
        }
        let withMemo = try await sdk.submit([toReceiver], source: Account(keyPair: sender, sequenceNumber: sequenceNumber), memo: .text("test"), signers: [sender])
        XCTAssertTrue(withMemo.successful)
    }

    func testOwnPaymentOnAnEventStream() async throws {
        let keyPair = try KeyPair.generateRandomKeyPair()
        let accountId = keyPair.accountId
        try await fundTestAccountAndAwaitVisibility(accountId: accountId, horizon: sdk)
        let account = try await sdk.accounts.getAccountDetails(accountId: accountId).get()
        let native = try XCTUnwrap(Asset(type: AssetType.ASSET_TYPE_NATIVE))

        let source = EventSource(url: "\(sdk.horizonURL)/accounts/\(accountId)/payments?cursor=now")
        defer { source.close() }
        let opened = XCTestExpectation(description: "the stream is open")
        // The source reports every connection it opens, a renewed one too.
        opened.assertForOverFulfill = false
        source.onOpen { response in
            if let response, (200...299).contains(response.statusCode) {
                opened.fulfill()
            }
        }
        let events = source.eventStream()
        guard await XCTWaiter().fulfillment(of: [opened], timeout: 15) == .completed else {
            return XCTFail("the stream was not open within the limit")
        }

        let payment = try PaymentOperation(sourceAccountId: nil, destinationAccountId: accountId, asset: native, amount: 1.5)
        let transaction = try await sdk.submit([payment], source: account, signers: [keyPair])
        // Closing the source does not end the event stream while the source waits for its reconnect.
        // Cancelling the task that reads it does.
        let firstEvent = Task { await events.first { _ in true } }
        let limit = DispatchWorkItem { firstEvent.cancel() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 30, execute: limit)
        defer { limit.cancel() }
        let event = await firstEvent.value
        let data = try XCTUnwrap(XCTUnwrap(event, "no event within the limit").data)
        let received = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(data.utf8)) as? [String: Any])

        _ = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: transaction.transactionHash).get()
        }
        let payments = try await sdk.payments.getPayments(forTransaction: transaction.transactionHash).get()
        XCTAssertEqual(payments.records.map(\.id), [received["id"] as? String])
        XCTAssertEqual(received["amount"] as? String, "1.5000000")
    }
}
