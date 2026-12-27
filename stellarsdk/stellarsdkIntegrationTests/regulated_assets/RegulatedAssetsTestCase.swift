//
//  RegulatedAssetsTestCase.swift
//  stellarsdk
//
//  Created by Christian Rogobete on 28.04.24.
//  Copyright © 2024 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

class RegulatedAssetsTestCase: XCTestCase {

    let sdk = StellarSDK.testNet()

    /// Authorization is required for the asset of an issuer with the auth required and auth
    /// revocable flags, and not for the asset of an issuer without flags.
    func testAuthorizationRequired() async throws {
        let flaggedIssuer = try KeyPair.generateRandomKeyPair()
        let plainIssuer = try KeyPair.generateRandomKeyPair()
        try await fundTestAccountAndAwaitVisibility(accountId: flaggedIssuer.accountId, horizon: sdk)
        try await fundTestAccountAndAwaitVisibility(accountId: plainIssuer.accountId, horizon: sdk)

        let issuerAccount = try await sdk.accounts.getAccountDetails(accountId: flaggedIssuer.accountId).get()
        let setFlags = try SetOptionsOperation(sourceAccountId: nil,
                                               setFlags: AccountFlags.AUTH_REQUIRED_FLAG | AccountFlags.AUTH_REVOCABLE_FLAG)
        let transaction = try await sdk.submit([setFlags], source: issuerAccount, signers: [flaggedIssuer])
        _ = try await readIngested(marker: (\.lastModifiedLedger, atLeast: transaction.ledger)) {
            try await sdk.accounts.getAccountDetails(accountId: flaggedIssuer.accountId).get()
        }

        let service = try RegulatedAssetsService(tomlData: StellarToml(fromString: """
            NETWORK_PASSPHRASE="\(Network.testnet.passphrase)"

            [[CURRENCIES]]
            code="GOAT"
            issuer="\(flaggedIssuer.accountId)"
            regulated=true
            approval_server="https://goat.io/tx_approve"

            [[CURRENCIES]]
            code="JACK"
            issuer="\(plainIssuer.accountId)"
            regulated=true
            approval_server="https://jack.io/tx_approve"
            """))
        XCTAssertEqual(service.regulatedAssets.map(\.issuerId), [flaggedIssuer.accountId, plainIssuer.accountId])

        for (asset, expected) in zip(service.regulatedAssets, [true, false]) {
            let result = await service.authorizationRequired(asset: asset)
            guard case .success(let required) = result else {
                return XCTFail("the issuer of \(asset.assetCode) did not load: \(result)")
            }
            XCTAssertEqual(required, expected, asset.assetCode)
        }
    }
}
