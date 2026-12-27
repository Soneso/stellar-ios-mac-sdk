//
//  TomlTestCase.swift
//  stellarsdk
//
//  Created by Razvan Chelemen on 09/11/2018.
//  Copyright © 2018 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

class TomlTestCase: XCTestCase {

    /// Loads the stellar.toml of soneso.com and the currency it links to.
    func testStellarTomlWithLinkedCurrency() async throws {
        // The files allow caching, so an earlier run would answer in place of the server.
        URLCache.shared.removeAllCachedResponses()
        let currencyUrl = "https://soneso.com/.well-known/TESTC.toml"

        let tomlResult = await StellarToml.from(domain: "soneso.com")
        guard case .success(let stellarToml) = tomlResult else {
            return XCTFail("the stellar.toml did not load: \(tomlResult)")
        }
        let linkedCurrency = try XCTUnwrap(stellarToml.currenciesDocumentation.first { $0.toml == currencyUrl })
        XCTAssertNil(linkedCurrency.code)

        let currencyResult = await StellarToml.currencyFrom(url: currencyUrl)
        guard case .success(let currency) = currencyResult else {
            return XCTFail("the linked currency did not load: \(currencyResult)")
        }
        XCTAssertEqual(currency.code, "TESTC")
        XCTAssertEqual(currency.issuer, "GCPWPTAX6QVJQIQARN2WESISHVLN65D4HAGQECHLCAV22UST3W2Q6QTA")
    }
}
