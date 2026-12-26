//
//  SdkUsageAccountsDocTest.swift
//  stellarsdkIntegrationTests
//
//  Runs the examples of the chapter "Keypairs & Accounts" of docs/sdk-usage.md that need testnet,
//  with the examples of the page and of docs/getting-started.md that show the same.
//

import XCTest
import stellarsdk

private let sdk = StellarSDK.testNet()

class SdkUsageAccountsDocTest: XCTestCase {

    /// docs/sdk-usage.md, "Check if Account Exists"
    /// docs/sdk-usage.md, "Funding Testnet Accounts"
    /// docs/sdk-usage.md, "Loading an Account"
    /// docs/getting-started.md, "Fund on Testnet"
    func testFundAndLoadAccount() async throws {
        let keyPair = try KeyPair.generateRandomKeyPair()
        let existsBeforeFunding = try await accountExists(keyPair.accountId)
        XCTAssertFalse(existsBeforeFunding)

        let fundingResponse = await sdk.accounts.createTestAccount(accountId: keyPair.accountId)
        switch fundingResponse {
        case .success:
            break
        case .failure(let error):
            throw HorizonTestError.request(error)
        }
        _ = try await readIngested {
            try await sdk.accounts.getAccountDetails(accountId: keyPair.accountId).get()
        }
        let existsAfterFunding = try await accountExists(keyPair.accountId)
        XCTAssertTrue(existsAfterFunding)

        let response = await sdk.accounts.getAccountDetails(accountId: keyPair.accountId)
        switch response {
        case .success(let account):
            // An account starts with the ledger of its creation in the upper 32 bits.
            XCTAssertEqual(account.sequenceNumber, Int64(account.lastModifiedLedger) << 32)
            XCTAssertEqual(account.balances.map(\.assetType), [AssetTypeAsString.NATIVE])
            XCTAssertEqual(account.balances.map(\.balance), ["10000.0000000"])
        case .failure(let error):
            throw HorizonTestError.request(error)
        }
    }

    private func accountExists(_ accountId: String) async throws -> Bool {
        let response = await sdk.accounts.getAccountDetails(accountId: accountId)
        switch response {
        case .success:
            return true
        case .failure(let error):
            if case .notFound = error {
                return false
            } else {
                throw HorizonTestError.request(error)
            }
        }
    }
}
