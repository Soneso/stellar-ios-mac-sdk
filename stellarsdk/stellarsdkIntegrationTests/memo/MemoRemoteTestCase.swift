//
//  MemoRemoteTestCase.swift
//  stellarsdkTests
//
//  Created by Istvan Elekes on 2/27/18.
//  Copyright © 2018 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

private let sdk = StellarSDK.testNet()

class MemoRemoteTestCase: XCTestCase {

    func testMemoOfEachType() async throws {
        let keyPair = try KeyPair.generateRandomKeyPair()
        try await fundTestAccountAndAwaitVisibility(accountId: keyPair.accountId, horizon: sdk)
        let account = try await sdk.accounts.getAccountDetails(accountId: keyPair.accountId).get()

        let memos: [(memo: Memo, type: String)] = [
            (.none, "none"),
            (.text("Memo text test"), "text"),
            (.hash(Data(0..<32)), "hash"),
            (.returnHash(Data(32..<64)), "return"),
            (.id(UInt64.max), "id")
        ]
        for (memo, type) in memos {
            let bump = BumpSequenceOperation(bumpTo: 0, sourceAccountId: nil)
            let submitted = try await sdk.submit([bump], source: account, memo: memo, signers: [keyPair])
            let transaction = try await readIngested {
                try await sdk.transactions.getTransactionDetails(transactionHash: submitted.transactionHash).get()
            }
            XCTAssertEqual(transaction.memoType, type)
            XCTAssertEqual(transaction.memo, memo)
        }
    }

    func testTextMemoBytesThatAreNotUTF8() async throws {
        let keyPair = try KeyPair.generateRandomKeyPair()
        try await fundTestAccountAndAwaitVisibility(accountId: keyPair.accountId, horizon: sdk)
        let account = try await sdk.accounts.getAccountDetails(accountId: keyPair.accountId).get()

        let memoBytes = Data([0xff, 0xfe, 0x20, 0x61, 0x62, 0x63])
        let transaction = try Transaction(sourceAccount: account,
                                          operations: [BumpSequenceOperation(bumpTo: 0, sourceAccountId: nil)],
                                          memoXDR: .text(memoBytes))
        try transaction.sign(keyPair: keyPair, network: .testnet)
        let envelope = try transaction.encodedEnvelope()
        let hash = try transaction.getTransactionHash(network: .testnet)

        let submitted = try await sdk.transactions.submitTransaction(transaction: transaction).get()
        XCTAssertEqual(submitted.transactionHash, hash)

        let details = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: hash).get()
        }
        XCTAssertEqual(details.transactionHash, hash)
        XCTAssertEqual(details.memoType, "text")
        XCTAssertEqual(details.memoBytes, memoBytes)
        XCTAssertEqual(details.memo, Memo.text("\u{FFFD}\u{FFFD} abc"))
        XCTAssertEqual(details.transactionEnvelope.xdrEncoded, envelope)

        let imported = try Transaction(envelopeXdr: try XCTUnwrap(details.transactionEnvelope.xdrEncoded))
        XCTAssertEqual(try imported.encodedEnvelope(), envelope)
        XCTAssertEqual(try imported.getTransactionHash(network: .testnet), hash)
        guard case .text(let importedBytes) = imported.transactionXDR.memo else {
            return XCTFail("imported memo is not a text memo")
        }
        XCTAssertEqual(importedBytes, memoBytes)
    }
}
