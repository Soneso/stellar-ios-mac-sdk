//
//  AssetsTestCase.swift
//  stellarsdkTests
//
//  Created by Rogobete Christian on 03.02.18.
//  Copyright © 2018 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

private let sdk = StellarSDK.testNet()

class AssetsRemoteTestCase: XCTestCase {

    func testGetAssetByCodeAndIssuer() async throws {
        let holder = try KeyPair.generateRandomKeyPair()
        let issuer = try KeyPair.generateRandomKeyPair()
        async let holderFunding: Void = fundTestAccountAndAwaitVisibility(accountId: holder.accountId, horizon: sdk)
        async let issuerFunding: Void = fundTestAccountAndAwaitVisibility(accountId: issuer.accountId, horizon: sdk)
        _ = try await (holderFunding, issuerFunding)

        let iom = try XCTUnwrap(ChangeTrustAsset(canonicalForm: "IOM:" + issuer.accountId))
        let trust = ChangeTrustOperation(sourceAccountId: holder.accountId, asset: iom)
        let payment = try PaymentOperation(sourceAccountId: issuer.accountId, destinationAccountId: holder.accountId, asset: iom, amount: 20000)
        let account = try await sdk.accounts.getAccountDetails(accountId: holder.accountId).get()
        let transaction = try await sdk.submit([trust, payment], source: account, signers: [holder, issuer])
        _ = try await readIngested(marker: (\.lastModifiedLedger, atLeast: transaction.ledger)) {
            try await sdk.accounts.getAccountDetails(accountId: holder.accountId).get()
        }

        let page = try await sdk.assets.getAssets(for: "IOM", assetIssuer: issuer.accountId).get()
        XCTAssertEqual(page.records.count, 1)
        let asset = try XCTUnwrap(page.records.first)
        XCTAssertEqual(asset.assetType, AssetTypeAsString.CREDIT_ALPHANUM4)
        XCTAssertEqual(asset.assetCode, "IOM")
        XCTAssertEqual(asset.assetIssuer, issuer.accountId)
        XCTAssertFalse(asset.flags.authRequired)
        XCTAssertFalse(asset.flags.authRevocable)
        XCTAssertFalse(asset.flags.authImmutable)
        XCTAssertFalse(asset.flags.authClawbackEnabled)
        XCTAssertEqual(asset.accounts.authorized, 1)
        XCTAssertEqual(asset.accounts.authorizedToMaintainLiabilities, 0)
        XCTAssertEqual(asset.accounts.unauthorized, 0)
        XCTAssertEqual(asset.balances.authorized, 20000)
        XCTAssertEqual(asset.balances.authorizedToMaintainLiabilities, 0)
        XCTAssertEqual(asset.balances.unauthorized, 0)
        XCTAssertEqual(asset.numClaimableBalances, 0)
        XCTAssertEqual(asset.claimableBalancesAmount, 0)
        XCTAssertEqual(asset.numLiquidityPools, 0)
        XCTAssertEqual(asset.liquidityPoolsAmount, "0.0000000")
        XCTAssertEqual(asset.numContracts, 0)
        XCTAssertEqual(asset.contractsAmount, "0.0000000")

        let nextPage = try await page.getNextPage().get()
        XCTAssertTrue(nextPage.records.isEmpty)
    }
}
