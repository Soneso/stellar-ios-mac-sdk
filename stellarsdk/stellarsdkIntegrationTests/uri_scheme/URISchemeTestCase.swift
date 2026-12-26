//
//  URISchemeTestCase.swift
//  stellarsdkTests
//
//  Created by Soneso on 11/09/2018.
//  Copyright © 2018 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

class URISchemeTestCase: XCTestCase {

    let sdk = StellarSDK.testNet()

    /// A transaction read from a URI, signed and submitted, sets the home domain of a new account.
    func testSignAndSubmitTransaction() async throws {
        let homeDomain = "www.soneso.com"
        let keyPair = try KeyPair.generateRandomKeyPair()
        try await fundTestAccountAndAwaitVisibility(accountId: keyPair.accountId, horizon: sdk)
        let account = try await sdk.accounts.getAccountDetails(accountId: keyPair.accountId).get()

        let setHomeDomain = try SetOptionsOperation(sourceAccountId: nil, homeDomain: homeDomain)
        let transaction = try Transaction(sourceAccount: account, operations: [setHomeDomain], memo: Memo.none)
        let uri = URIScheme().getSignTransactionURI(transactionXDR: transaction.transactionXDR)
        let result = await URIScheme().signAndSubmitTransaction(forURL: uri, signerKeyPair: keyPair, network: .testnet)
        guard case .success = result else {
            return XCTFail("the transaction of the URI was not submitted: \(result)")
        }

        let transactionHash = try transaction.getTransactionHash(network: .testnet)
        let submitted = try await readIngested {
            try await sdk.transactions.getTransactionDetails(transactionHash: transactionHash).get()
        }
        let updatedAccount = try await readIngested(marker: (\.lastModifiedLedger, atLeast: submitted.ledger)) {
            try await sdk.accounts.getAccountDetails(accountId: keyPair.accountId).get()
        }
        XCTAssertEqual(updatedAccount.homeDomain, homeDomain)
    }
}
