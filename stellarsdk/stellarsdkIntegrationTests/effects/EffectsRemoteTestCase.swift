//
//  EffectsRemoteTestCase.swift
//  stellarsdkTests
//
//  Created by Razvan Chelemen on 05/02/2018.
//  Copyright © 2018 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

private let sdk = StellarSDK.testNet()

class EffectsRemoteTestCase: XCTestCase {

    func testEffectsOfOneTransaction() async throws {
        let keyPair = try KeyPair.generateRandomKeyPair()
        let accountId = keyPair.accountId
        try await fundTestAccountAndAwaitVisibility(accountId: accountId, horizon: sdk)
        let account = try await sdk.accounts.getAccountDetails(accountId: accountId).get()
        let value = Data("is super".utf8)
        let transaction = try await sdk.submit([ManageDataOperation(sourceAccountId: accountId, name: "soneso", data: value)], source: account, signers: [keyPair])
        _ = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: transaction.transactionHash).get()
        }

        let byAccount = try await sdk.effects.getEffects(forAccount: accountId, order: .descending).get()
        XCTAssertEqual(byAccount.records.map(\.effectTypeString), ["data_created", "signer_created", "account_created"])
        let dataCreated = try XCTUnwrap(byAccount.records.first as? DataCreatedEffectResponse)
        XCTAssertEqual(dataCreated.name, "soneso")
        XCTAssertEqual(dataCreated.value, value.base64EncodedString())
        let signerCreated = try XCTUnwrap(byAccount.records.dropFirst().first as? SignerCreatedEffectResponse)
        XCTAssertEqual(signerCreated.publicKey, accountId)
        XCTAssertEqual(signerCreated.weight, 1)
        XCTAssertTrue(byAccount.records.last is AccountCreatedEffectResponse)

        let operations = try await sdk.operations.getOperations(forTransaction: transaction.transactionHash).get()
        let operationId = try XCTUnwrap(operations.records.first).id
        let byOperation = try await sdk.effects.getEffects(forOperation: operationId).get()
        XCTAssertEqual(byOperation.records.map(\.id), [dataCreated.id])
        let byTransaction = try await sdk.effects.getEffects(forTransaction: transaction.transactionHash).get()
        XCTAssertEqual(byTransaction.records.map(\.id), [dataCreated.id])
        // The cursor stands before the first effect of the operation, so foreign effects of the ledger do not matter.
        let byLedger = try await sdk.effects.getEffects(forLedger: String(transaction.ledger), from: operationId + "-0", limit: 1).get()
        XCTAssertEqual(byLedger.records.map(\.id), [dataCreated.id])
    }

    func testPagesOfNetworkEffects() async throws {
        let limit = 200
        let cursor = try await sdk.settledLedgerCursor()
        let firstPage = try await sdk.effects.getEffects(from: "\(cursor)-0", order: .descending, limit: limit).get()
        let secondPage = try await firstPage.getNextPage().get()
        XCTAssertEqual(firstPage.records.count, limit)
        XCTAssertEqual(secondPage.records.count, limit)
        // Effect IDs are padded with zeros, so their text order is their order in the history.
        let ids = (firstPage.records + secondPage.records).map(\.id)
        XCTAssertTrue(zip(ids, ids.dropFirst()).allSatisfy { $0 > $1 }, "IDs do not fall: \(ids)")

        // The records of a previous page are in ascending order.
        let previousPage = try await secondPage.getPreviousPage().get()
        XCTAssertEqual(previousPage.records.reversed().map(\.id), firstPage.records.map(\.id))
    }
}
