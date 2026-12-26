//
//  GettingStartedDocOfflineTest.swift
//  stellarsdkUnitTests
//
//  Runs the examples of docs/getting-started.md that need no network, with the examples of
//  docs/quick-start.md, docs/sdk-usage.md and docs/error-handling.md that show the same.
//

import XCTest
import stellarsdk

class GettingStartedDocOfflineTest: XCTestCase {

    /// docs/getting-started.md, "Networks" and "Connecting to Networks", docs/sdk-usage.md,
    /// "Connecting to Networks"
    func testConnectToNetworks() {
        XCTAssertEqual(Network.testnet.passphrase, "Test SDF Network ; September 2015")
        XCTAssertEqual(Network.public.passphrase, "Public Global Stellar Network ; September 2015")
        XCTAssertEqual(Network.futurenet.passphrase, "Test SDF Future Network ; October 2022")

        XCTAssertEqual(StellarSDK.testNet().horizonURL, "https://horizon-testnet.stellar.org")
        XCTAssertEqual(StellarSDK.publicNet().horizonURL, "https://horizon.stellar.org")
        XCTAssertEqual(StellarSDK.futureNet().horizonURL, "https://horizon-futurenet.stellar.org")
        XCTAssertEqual(StellarSDK(withHorizonUrl: "https://horizon.your-company.com").horizonURL,
                       "https://horizon.your-company.com")
    }

    /// docs/getting-started.md, "Generate a Random KeyPair", docs/quick-start.md, "Your First KeyPair",
    /// docs/sdk-usage.md, "Creating Keypairs"
    func testGenerateRandomKeyPair() throws {
        let keyPair = try KeyPair.generateRandomKeyPair()

        let secretSeed = try XCTUnwrap(keyPair.secretSeed)
        XCTAssertTrue(keyPair.accountId.hasPrefix("G"))
        XCTAssertTrue(secretSeed.hasPrefix("S"))
        XCTAssertEqual(try KeyPair(secretSeed: secretSeed).accountId, keyPair.accountId)
        XCTAssertNotEqual(try KeyPair.generateRandomKeyPair().accountId, keyPair.accountId)
    }

    /// docs/getting-started.md, "Import from Secret Seed", docs/sdk-usage.md, "Creating Keypairs",
    /// docs/error-handling.md, "Key Validation Errors"
    func testImportFromSecretSeed() throws {
        let userInput = "SDJHRQF4GCMIIKAAAQ6IHY42X73FQFLHUULAPSKKD4DFDM7UXWWCRHBE"

        let keyPair = try KeyPair(secretSeed: userInput)

        XCTAssertEqual(keyPair.accountId, "GCZHXL5HXQX5ABDM26LHYRCQZ5OJFHLOPLZX47WEBP3V2PF5AVFK2A5D")
        XCTAssertThrowsError(try KeyPair(secretSeed: String(userInput.dropLast()))) { error in
            guard case Ed25519Error.invalidSeed = error else { return XCTFail("\(error)") }
        }
    }

    /// docs/getting-started.md, "Import from Account ID", docs/sdk-usage.md, "Creating Keypairs",
    /// docs/error-handling.md, "Key Validation Errors"
    func testImportFromAccountId() throws {
        let destination = "GCZHXL5HXQX5ABDM26LHYRCQZ5OJFHLOPLZX47WEBP3V2PF5AVFK2A5D"

        let keyPair = try KeyPair(accountId: destination)

        XCTAssertEqual(keyPair.accountId, destination)
        XCTAssertNil(keyPair.privateKey)
        XCTAssertThrowsError(try KeyPair(accountId: String(destination.dropLast()))) { error in
            guard case Ed25519Error.invalidPublicKey = error else { return XCTFail("\(error)") }
        }
    }
}
