//
//  SdkUsageAccountsDocTest.swift
//  stellarsdk
//
//  Created for documentation testing.
//  Copyright © 2024 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

class SdkUsageAccountsDocTest: XCTestCase {
    let sdk = StellarSDK.testNet()

    // MARK: - Loading an Account

    func testLoadAccount() async {
        // Snippet: Loading an Account
        let keyPair = try! KeyPair.generateRandomKeyPair()

        // Fund via friendbot first
        let fundResponse = await sdk.accounts.createTestAccount(accountId: keyPair.accountId)
        switch fundResponse {
        case .success(_):
            break
        case .failure(let error):
            XCTFail("Failed to fund: \(error)")
            return
        }

        // Load account data from network
        let response = await sdk.accounts.getAccountDetails(accountId: keyPair.accountId)
        switch response {
        case .success(let account):
            XCTAssertEqual(account.accountId, keyPair.accountId)
            XCTAssertTrue(account.sequenceNumber > 0)

            // Check balances
            var foundNative = false
            for balance in account.balances {
                switch balance.assetType {
                case AssetTypeAsString.NATIVE:
                    XCTAssertFalse(balance.balance.isEmpty)
                    foundNative = true
                default:
                    break
                }
            }
            XCTAssertTrue(foundNative)
        case .failure(let error):
            XCTFail("Error loading account: \(error)")
        }
    }

    // MARK: - Funding Testnet Accounts

    func testFundTestnetAccount() async {
        // Snippet: Funding Testnet Accounts
        let keyPair = try! KeyPair.generateRandomKeyPair()

        let response = await sdk.accounts.createTestAccount(accountId: keyPair.accountId)
        switch response {
        case .success(_):
            // Verify account exists
            let accResponse = await sdk.accounts.getAccountDetails(accountId: keyPair.accountId)
            switch accResponse {
            case .success(let account):
                XCTAssertEqual(account.accountId, keyPair.accountId)
            case .failure(let error):
                XCTFail("Account not found after funding: \(error)")
            }
        case .failure(let error):
            XCTFail("Failed to fund: \(error)")
        }
    }

    // MARK: - Check Account Exists

    func testCheckAccountExists() async {
        // Snippet: Check if Account Exists
        let keyPair = try! KeyPair.generateRandomKeyPair()

        // Account does not exist yet
        let response1 = await sdk.accounts.getAccountDetails(accountId: keyPair.accountId)
        switch response1 {
        case .success(_):
            XCTFail("Account should not exist yet")
        case .failure(let error):
            if case .notFound = error {
                // Expected
            } else {
                XCTFail("Unexpected error: \(error)")
            }
        }

        // Fund and check again
        let fundResponse = await sdk.accounts.createTestAccount(accountId: keyPair.accountId)
        switch fundResponse {
        case .success(_):
            break
        case .failure(let error):
            XCTFail("Failed to fund: \(error)")
            return
        }

        let response2 = await sdk.accounts.getAccountDetails(accountId: keyPair.accountId)
        switch response2 {
        case .success(let account):
            XCTAssertEqual(account.accountId, keyPair.accountId)
        case .failure(let error):
            XCTFail("Account should exist now: \(error)")
        }
    }
}
