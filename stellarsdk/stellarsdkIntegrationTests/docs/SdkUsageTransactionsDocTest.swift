//
//  SdkUsageTransactionsDocTest.swift
//  stellarsdk
//
//  Created for documentation testing.
//  Copyright © 2024 Soneso. All rights reserved.
//

import Foundation
import XCTest
import stellarsdk

class SdkUsageTransactionsDocTest: XCTestCase {
    let sdk = StellarSDK.testNet()

    // MARK: - Helper

    private func fundAccount(_ keyPair: KeyPair) async {
        let response = await sdk.accounts.createTestAccount(accountId: keyPair.accountId)
        switch response {
        case .success(_):
            break
        case .failure(let error):
            XCTFail("Failed to fund \(keyPair.accountId): \(error)")
        }
    }

    // MARK: - Simple Payments

    func testSimplePayment() async {
        // Snippet: Simple Payments
        let senderKeyPair = try! KeyPair.generateRandomKeyPair()
        let receiverKeyPair = try! KeyPair.generateRandomKeyPair()

        await fundAccount(senderKeyPair)
        await fundAccount(receiverKeyPair)

        let accResponse = await sdk.accounts.getAccountDetails(accountId: senderKeyPair.accountId)
        switch accResponse {
        case .success(let sender):
            let paymentOp = try! PaymentOperation(
                sourceAccountId: nil,
                destinationAccountId: receiverKeyPair.accountId,
                asset: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
                amount: 100.50
            )

            let transaction = try! Transaction(
                sourceAccount: sender,
                operations: [paymentOp],
                memo: Memo.none
            )

            try! transaction.sign(keyPair: senderKeyPair, network: Network.testnet)

            let submitResponse = await sdk.transactions.submitTransaction(transaction: transaction)
            switch submitResponse {
            case .success(let details):
                XCTAssertFalse(details.transactionHash.isEmpty)
                XCTAssertTrue(details.operationCount > 0)
            case .destinationRequiresMemo(let destinationAccountId):
                XCTFail("Destination \(destinationAccountId) requires memo")
            case .failure(let error):
                XCTFail("Submit error: \(error)")
            }
        case .failure(let error):
            XCTFail("Error loading account: \(error)")
        }
    }

    // MARK: - Multi-Operation Transactions

    func testMultiOperationTransaction() async {
        // Snippet: Multi-Operation Transactions
        let funderKeyPair = try! KeyPair.generateRandomKeyPair()
        let newAccountKeyPair = try! KeyPair.generateRandomKeyPair()
        let newAccountId = newAccountKeyPair.accountId

        await fundAccount(funderKeyPair)

        let accResponse = await sdk.accounts.getAccountDetails(accountId: funderKeyPair.accountId)
        switch accResponse {
        case .success(let funder):
            // 1. Create the new account
            let createAccountOp = try! CreateAccountOperation(
                sourceAccountId: nil,
                destinationAccountId: newAccountId,
                startBalance: 5
            )

            let transaction = try! Transaction(
                sourceAccount: funder,
                operations: [createAccountOp],
                memo: Memo.none
            )

            try! transaction.sign(keyPair: funderKeyPair, network: Network.testnet)

            let submitResponse = await sdk.transactions.submitTransaction(transaction: transaction)
            switch submitResponse {
            case .success(let details):
                XCTAssertTrue(details.operationCount > 0)
            case .destinationRequiresMemo(let destinationAccountId):
                XCTFail("Destination \(destinationAccountId) requires memo")
            case .failure(let error):
                XCTFail("Submit error: \(error)")
            }
        case .failure(let error):
            XCTFail("Error loading account: \(error)")
        }
    }

    // MARK: - Memos, Time Bounds, and Fees

    func testMemosTimeBoundsFees() async {
        // Snippet: Memos, Time Bounds, and Fees
        let senderKeyPair = try! KeyPair.generateRandomKeyPair()
        let receiverKeyPair = try! KeyPair.generateRandomKeyPair()

        await fundAccount(senderKeyPair)
        await fundAccount(receiverKeyPair)

        let accResponse = await sdk.accounts.getAccountDetails(accountId: senderKeyPair.accountId)
        switch accResponse {
        case .success(let account):
            let paymentOp = try! PaymentOperation(
                sourceAccountId: nil,
                destinationAccountId: receiverKeyPair.accountId,
                asset: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
                amount: 10
            )

            // Transaction with text memo
            let transaction = try! Transaction(
                sourceAccount: account,
                operations: [paymentOp],
                memo: Memo.text("Payment for invoice #1234")
            )

            try! transaction.sign(keyPair: senderKeyPair, network: Network.testnet)

            let submitResponse = await sdk.transactions.submitTransaction(transaction: transaction)
            switch submitResponse {
            case .success(let details):
                XCTAssertTrue(details.operationCount > 0)
            case .destinationRequiresMemo(let destinationAccountId):
                XCTFail("Destination \(destinationAccountId) requires memo")
            case .failure(let error):
                XCTFail("Submit error: \(error)")
            }
        case .failure(let error):
            XCTFail("Error loading account: \(error)")
        }
    }

    func testTimeBounds() async {
        // Snippet: Time Bounds
        let senderKeyPair = try! KeyPair.generateRandomKeyPair()
        let receiverKeyPair = try! KeyPair.generateRandomKeyPair()

        await fundAccount(senderKeyPair)
        await fundAccount(receiverKeyPair)

        let accResponse = await sdk.accounts.getAccountDetails(accountId: senderKeyPair.accountId)
        switch accResponse {
        case .success(let account):
            let paymentOp = try! PaymentOperation(
                sourceAccountId: nil,
                destinationAccountId: receiverKeyPair.accountId,
                asset: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
                amount: 5
            )

            // Time bounds (valid for next 5 minutes)
            let now = UInt64(Date().timeIntervalSince1970)
            let timeBounds = TimeBounds(minTime: 0, maxTime: now + 300)
            let preconditions = TransactionPreconditions(timeBounds: timeBounds)
            let transaction = try! Transaction(
                sourceAccount: account,
                operations: [paymentOp],
                memo: Memo.none,
                preconditions: preconditions
            )

            try! transaction.sign(keyPair: senderKeyPair, network: Network.testnet)

            let submitResponse = await sdk.transactions.submitTransaction(transaction: transaction)
            switch submitResponse {
            case .success(let details):
                XCTAssertTrue(details.operationCount > 0)
            case .destinationRequiresMemo(let destinationAccountId):
                XCTFail("Destination \(destinationAccountId) requires memo")
            case .failure(let error):
                XCTFail("Submit error: \(error)")
            }
        case .failure(let error):
            XCTFail("Error loading account: \(error)")
        }
    }

    // MARK: - Bump Sequence

    func testBumpSequence() async {
        // Snippet: Bump Sequence
        let keyPair = try! KeyPair.generateRandomKeyPair()
        await fundAccount(keyPair)

        let accResponse = await sdk.accounts.getAccountDetails(accountId: keyPair.accountId)
        switch accResponse {
        case .success(let account):
            let currentSequence = account.sequenceNumber

            let bumpOp = BumpSequenceOperation(
                bumpTo: currentSequence + 100,
                sourceAccountId: nil
            )

            let transaction = try! Transaction(
                sourceAccount: account,
                operations: [bumpOp],
                memo: Memo.none
            )

            try! transaction.sign(keyPair: keyPair, network: Network.testnet)

            let submitResponse = await sdk.transactions.submitTransaction(transaction: transaction)
            switch submitResponse {
            case .success(let details):
                XCTAssertTrue(details.operationCount > 0)
            case .destinationRequiresMemo(let destinationAccountId):
                XCTFail("Destination \(destinationAccountId) requires memo")
            case .failure(let error):
                XCTFail("Submit error: \(error)")
            }
        case .failure(let error):
            XCTFail("Error: \(error)")
        }
    }

    // MARK: - Sponsorship Operations

    func testSponsorAccountCreation() async {
        // Snippet: Sponsor Account Creation
        let sponsorKeyPair = try! KeyPair.generateRandomKeyPair()
        await fundAccount(sponsorKeyPair)

        let newAccountKeyPair = try! KeyPair.generateRandomKeyPair()
        let newAccountId = newAccountKeyPair.accountId

        let accResponse = await sdk.accounts.getAccountDetails(accountId: sponsorKeyPair.accountId)
        switch accResponse {
        case .success(let sponsorAccount):
            let transaction = try! Transaction(
                sourceAccount: sponsorAccount,
                operations: [
                    BeginSponsoringFutureReservesOperation(sponsoredAccountId: newAccountId),
                    CreateAccountOperation(sourceAccountId: nil, destination: newAccountKeyPair, startBalance: 0),
                    EndSponsoringFutureReservesOperation(sponsoredAccountId: newAccountId)
                ],
                memo: Memo.none
            )

            try! transaction.sign(keyPair: sponsorKeyPair, network: Network.testnet)
            try! transaction.sign(keyPair: newAccountKeyPair, network: Network.testnet)

            let submitResponse = await sdk.transactions.submitTransaction(transaction: transaction)
            switch submitResponse {
            case .success(let details):
                XCTAssertTrue(details.operationCount > 0)
            case .destinationRequiresMemo(let destinationAccountId):
                XCTFail("Destination \(destinationAccountId) requires memo")
            case .failure(let error):
                XCTFail("Submit error: \(error)")
            }
        case .failure(let error):
            XCTFail("Error: \(error)")
        }
    }
}
