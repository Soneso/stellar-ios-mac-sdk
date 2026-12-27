//
//  SubmitTransactionAsyncTestCase.swift
//  stellarsdk
//
//  Created by Christian Rogobete on 24.07.24.
//  Copyright © 2024 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

private let sdk = StellarSDK.testNet()

final class SubmitTransactionAsyncTestCase: XCTestCase {

    func testAsynchronousSubmission() async throws {
        let keyPair = try KeyPair.generateRandomKeyPair()
        try await fundTestAccountAndAwaitVisibility(accountId: keyPair.accountId, horizon: sdk)
        let account = try await sdk.accounts.getAccountDetails(accountId: keyPair.accountId).get()
        let operation = BumpSequenceOperation(bumpTo: 0, sourceAccountId: nil)

        let transaction = try Transaction(sourceAccount: account, operations: [operation], memo: Memo.none)
        try transaction.sign(keyPair: keyPair, network: .testnet)
        let hash = try transaction.getTransactionHash(network: .testnet)
        let submitted = try await sdk.transactions.submitAsyncTransaction(transaction: transaction).get()
        XCTAssertEqual(submitted.txStatus, "PENDING")
        XCTAssertEqual(submitted.txHash, hash)
        let details = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: hash).get()
        }
        XCTAssertTrue(details.successful)

        let inner = try Transaction(sourceAccount: account, operations: [operation], memo: Memo.none)
        try inner.sign(keyPair: keyPair, network: .testnet)
        // A fee bump does not use the sequence number of the account that pays.
        let feeBump = try FeeBumpTransaction(sourceAccount: MuxedAccount(keyPair: keyPair, sequenceNumber: 0), fee: 400, innerTransaction: inner)
        try feeBump.sign(keyPair: keyPair, network: .testnet)
        let feeBumpHash = try feeBump.getTransactionHash(network: .testnet)
        let submittedFeeBump = try await sdk.transactions.submitFeeBumpAsyncTransaction(transaction: feeBump).get()
        XCTAssertEqual(submittedFeeBump.txStatus, "PENDING")
        XCTAssertEqual(submittedFeeBump.txHash, feeBumpHash)
        let feeBumpDetails = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: feeBumpHash).get()
        }
        XCTAssertTrue(feeBumpDetails.successful)
    }

    func testRefusals() async throws {
        let keyPair = try KeyPair.generateRandomKeyPair()
        try await fundTestAccountAndAwaitVisibility(accountId: keyPair.accountId, horizon: sdk)

        // The sequence number of an account starts with its creation ledger times 2^32.
        let wrongSequence = Account(keyPair: keyPair, sequenceNumber: 1)
        let transaction = try Transaction(sourceAccount: wrongSequence, operations: [BumpSequenceOperation(bumpTo: 0, sourceAccountId: nil)], memo: Memo.none)
        try transaction.sign(keyPair: keyPair, network: .testnet)
        let refused = try await sdk.transactions.submitAsyncTransaction(transaction: transaction).get()
        XCTAssertEqual(refused.txStatus, "ERROR")
        let resultData = try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(refused.errorResultXdr)))
        let result = try XDRDecoder.decode(TransactionResultXDR.self, data: resultData).result
        guard case .badSeq = result else {
            return XCTFail("the result is not a bad sequence number: \(result)")
        }

        let malformed = await sdk.transactions.postTransactionAsync(transactionEnvelope: "Hello my friend!")
        guard case .failure(.badRequest) = malformed else {
            return XCTFail("the envelope was not refused as a bad request: \(malformed)")
        }
    }
}
