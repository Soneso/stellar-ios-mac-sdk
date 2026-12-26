//
//  Sep53DocTest.swift
//  stellarsdkUnitTests
//
//  Runs the examples of docs/sep/sep-53.md, with the examples of docs/sdk-usage.md that show the same.
//

import XCTest
import stellarsdk

class Sep53DocTest: XCTestCase {

    // The key pair of the test vectors in the SEP-53 specification.
    private let seed = "SAKICEVQLYWGSOJS4WW7HZJWAHZVEEBS527LHK5V4MLJALYKICQCJXMW"
    private let accountId = "GBXFXNDLV4LSWA4VB7YIL5GBD7BVNR22SGBTDKMO2SBZZHDXSKZYCP7L"

    // The signatures of `seed` for the messages of the page, calculated without the SDK.
    private let consentMessage = "User consent granted at 2025-01-15T12:00:00Z"
    private let consentBase64 = "LHpmwH3V38Vk9o5P/XHBbtlsoWHUylsnJ1E7P3M39Jf2HozM+lo2WMQAol6OSZuvWhV4JsSQl5b1YyvjaYsgBg=="
    private let consentHex = "2c7a66c07dd5dfc564f68e4ffd71c16ed96ca161d4ca5b2727513b3f7337f497f61e8cccfa5a3658c400a25e8e499baf5a157826c4909796f5632be3698b2006"
    private let crossPlatformMessage = "Cross-platform message"
    private let crossPlatformBase64 = "k6fLzn9jY+wISdMuBJQOT7iEApiPL4E+JLq8pxJMXP/Sp4P18TgHijhvCyb9KwgHY5hmfwqBpn+lGZnrR5vCAw=="
    private let crossPlatformHex = "93a7cbce7f6363ec0849d32e04940e4fb88402988f2f813e24babca7124c5cffd2a783f5f138078a386f0b26fd2b08076398667f0a81a67fa51999eb479bc203"

    /// docs/sep/sep-53.md, "Quick example" and "Authentication flow example", docs/sdk-usage.md,
    /// "Verify a Message"
    func testSignAndVerifyMessage() throws {
        let keyPair = try KeyPair.generateRandomKeyPair()

        let signature = try keyPair.signMessage("I agree to the terms of service")

        XCTAssertTrue(try keyPair.verifyMessage("I agree to the terms of service", signature: signature))
        let publicKey = try KeyPair(accountId: keyPair.accountId)
        XCTAssertTrue(try publicKey.verifyMessage("I agree to the terms of service", signature: signature))
    }

    /// docs/sep/sep-53.md, "Signing messages", docs/sdk-usage.md, "Sign a Message"
    func testEncodeSignature() throws {
        let keyPair = try KeyPair(secretSeed: seed)

        let signature = try keyPair.signMessage(consentMessage)

        XCTAssertEqual(Data(signature).base64EncodedString(), consentBase64)
        XCTAssertEqual(Data(signature).base16EncodedString(), consentHex)
    }

    /// docs/sep/sep-53.md, "Verifying messages", "Verifying hex-encoded signatures" and
    /// "Cross-platform compatibility", docs/sdk-usage.md, "Verify with Public Key Only"
    func testVerifyReceivedSignatures() throws {
        let publicKey = try KeyPair(accountId: accountId)

        let consentSignature = [UInt8](Data(base64Encoded: consentBase64)!)
        XCTAssertTrue(try publicKey.verifyMessage(consentMessage, signature: consentSignature))
        let hexSignature = [UInt8](try Data(base16Encoded: crossPlatformHex))
        XCTAssertTrue(try publicKey.verifyMessage(crossPlatformMessage, signature: hexSignature))
        let base64Signature = [UInt8](Data(base64Encoded: crossPlatformBase64)!)
        XCTAssertTrue(try publicKey.verifyMessage(crossPlatformMessage, signature: base64Signature))
    }

    /// docs/sep/sep-53.md, "Signing without a private key" and "Checking before signing"
    func testRefuseSigningWithoutPrivateKey() throws {
        let publicKeyOnly = try KeyPair(accountId: accountId)

        XCTAssertNil(publicKeyOnly.privateKey)
        XCTAssertNotNil(try KeyPair(secretSeed: seed).privateKey)
        XCTAssertThrowsError(try publicKeyOnly.signMessage("test")) { error in
            guard case Ed25519Error.missingPrivateKey = error else { return XCTFail("\(error)") }
        }
    }

    /// docs/sep/sep-53.md, "Common verification failures"
    func testDetectInvalidSignatures() throws {
        let publicKey = try KeyPair(accountId: accountId)
        let signature = [UInt8](Data(base64Encoded: consentBase64)!)
        var corruptedSignature = signature
        corruptedSignature[0] ^= 1

        XCTAssertFalse(try publicKey.verifyMessage("Modified message", signature: signature))
        XCTAssertFalse(try publicKey.verifyMessage(consentMessage, signature: corruptedSignature))
        let otherPublicKey = try KeyPair.generateRandomKeyPair()
        XCTAssertFalse(try otherPublicKey.verifyMessage(consentMessage, signature: signature))
        XCTAssertFalse(try publicKey.verifyMessage("Hello", signature: [UInt8](repeating: 0, count: 64)))
    }

    /// docs/sep/sep-53.md, "ASCII message" and "Japanese (UTF-8) message"
    func testSignTextTestVectors() throws {
        let keyPair = try KeyPair(secretSeed: seed)
        XCTAssertEqual(keyPair.accountId, accountId)

        let asciiSignature = Data(try keyPair.signMessage("Hello, World!"))
        XCTAssertEqual(asciiSignature.base64EncodedString(),
                       "fO5dbYhXUhBMhe6kId/cuVq/AfEnHRHEvsP8vXh03M1uLpi5e46yO2Q8rEBzu3feXQewcQE5GArp88u6ePK6BA==")
        XCTAssertEqual(asciiSignature.base16EncodedString(),
                       "7cee5d6d885752104c85eea421dfdcb95abf01f1271d11c4bec3fcbd7874dccd6e2e98b97b8eb23b643cac4073bb77de5d07b0710139180ae9f3cbba78f2ba04")

        let japaneseSignature = Data(try keyPair.signMessage("こんにちは、世界！"))
        XCTAssertEqual(japaneseSignature.base64EncodedString(),
                       "CDU265Xs8y3OWbB/56H9jPgUss5G9A0qFuTqH2zs2YDgTm+++dIfmAEceFqB7bhfN3am59lCtDXrCtwH2k1GBA==")
        XCTAssertEqual(japaneseSignature.base16EncodedString(),
                       "083536eb95ecf32dce59b07fe7a1fd8cf814b2ce46f40d2a16e4ea1f6cecd980e04e6fbef9d21f98011c785a81edb85f3776a6e7d942b435eb0adc07da4d4604")
    }

    /// docs/sep/sep-53.md, "Binary data message" and "Signing binary data"
    func testSignBinaryTestVector() throws {
        let message = [UInt8](Data(base64Encoded: "2zZDP1sa1BVBfLP7TeeMk3sUbaxAkUhBhDiNdrksaFo=")!)

        let keyPair = try KeyPair(secretSeed: seed)
        let signature = Data(try keyPair.signMessage(message))

        XCTAssertEqual(signature.base64EncodedString(),
                       "VA1+7hefNwv2NKScH6n+Sljj15kLAge+M2wE7fzFOf+L0MMbssA1mwfJZRyyrhBORQRle10X1Dxpx+UOI4EbDQ==")
        XCTAssertEqual(signature.base16EncodedString(),
                       "540d7eee179f370bf634a49c1fa9fe4a58e3d7990b0207be336c04edfcc539ff8bd0c31bb2c0359b07c9651cb2ae104e4504657b5d17d43c69c7e50e23811b0d")
    }
}
