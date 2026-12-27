//
//  Sep05DocTest.swift
//  stellarsdkUnitTests
//
//  Runs the examples of docs/sep/sep-05.md, with the examples of docs/getting-started.md and
//  docs/sdk-usage.md that show the same.
//

import XCTest
import stellarsdk

class Sep05DocTest: XCTestCase {

    private let twelveWords = "illness spike retreat truth genius clock brain pass fit cave bargain toe"

    /// docs/sep/sep-05.md, "Generating mnemonics" and "Mnemonics in other languages",
    /// docs/getting-started.md, "Mnemonic Phrases (SEP-5)", docs/sdk-usage.md, "HD Wallets (SEP-5)"
    func testGenerateMnemonics() {
        assertMnemonic(WalletUtils.generate12WordMnemonic(), hasWords: 12, from: .english)
        assertMnemonic(WalletUtils.generate24WordMnemonic(), hasWords: 24, from: .english)
        assertMnemonic(WalletUtils.generate12WordMnemonic(language: .french), hasWords: 12, from: .french)
        assertMnemonic(WalletUtils.generate24WordMnemonic(language: .korean), hasWords: 24, from: .korean)
        assertMnemonic(WalletUtils.generate12WordMnemonic(language: .spanish), hasWords: 12, from: .spanish)
    }

    /// docs/sep/sep-05.md, "Quick example" and "Derivation from non-English mnemonic"
    func testDeriveAccountFromGeneratedMnemonic() throws {
        for mnemonic in [WalletUtils.generate24WordMnemonic(), WalletUtils.generate24WordMnemonic(language: .korean)] {
            let keyPair = try WalletUtils.createKeyPair(mnemonic: mnemonic, passphrase: nil, index: 0)

            let masterKey = Ed25519Derivation(seed: Mnemonic.createSeed(mnemonic: mnemonic))
            let accountKey = masterKey.derived(at: 44).derived(at: 148).derived(at: 0)
            let expectedSeed = try Seed(bytes: [UInt8](accountKey.raw))
            XCTAssertEqual(keyPair.secretSeed, expectedSeed.secret)
        }
    }

    /// docs/sep/sep-05.md, "Basic derivation"
    func testDeriveAccounts() throws {
        let words = "shell green recycle learn purchase able oxygen right echo claim hill again "
            + "hidden evidence nice decade panic enemy cake version say furnace garment glue"

        let keyPair0 = try WalletUtils.createKeyPair(mnemonic: words, passphrase: nil, index: 0)
        let keyPair1 = try WalletUtils.createKeyPair(mnemonic: words, passphrase: nil, index: 1)

        XCTAssertEqual(keyPair0.accountId, "GCVSEBHB6CTMEHUHIUY4DDFMWQ7PJTHFZGOK2JUD5EG2ARNVS6S22E3K")
        XCTAssertEqual(keyPair0.secretSeed, "SATLGMF3SP2V47SJLBFVKZZJQARDOBDQ7DNSSPUV7NLQNPN3QB7M74XH")
        XCTAssertEqual(keyPair1.accountId, "GBPHPX7SZKYEDV5CVOA5JOJE2RHJJDCJMRWMV4KBOIE5VSDJ6VAESR2W")
    }

    /// docs/sep/sep-05.md, "Derivation with passphrase", docs/sdk-usage.md, "HD Wallets (SEP-5)"
    func testDeriveAccountsWithPassphrase() throws {
        let words = "cable spray genius state float twenty onion head street palace net private "
            + "method loan turn phrase state blanket interest dry amazing dress blast tube"

        let keyPair0 = try WalletUtils.createKeyPair(mnemonic: words, passphrase: "p4ssphr4se", index: 0)
        let keyPair1 = try WalletUtils.createKeyPair(mnemonic: words, passphrase: "p4ssphr4se", index: 1)

        XCTAssertEqual(keyPair0.accountId, "GDAHPZ2NSYIIHZXM56Y36SBVTV5QKFIZGYMMBHOU53ETUSWTP62B63EQ")
        XCTAssertEqual(keyPair1.accountId, "GDY47CJARRHHL66JH3RJURDYXAMIQ5DMXZLP3TDAUJ6IN2GUOFX4OJOC")
    }

    /// docs/sep/sep-05.md, "Restoring from non-English mnemonic"
    func testRestoreFromJapaneseMnemonic() throws {
        let words = "あいこくしん あいこくしん あいこくしん あいこくしん あいこくしん あいこくしん "
            + "あいこくしん あいこくしん あいこくしん あいこくしん あいこくしん あおぞら"

        let keyPair = try WalletUtils.createKeyPair(mnemonic: words, passphrase: nil, index: 0)

        // Derived outside the SDK with the BIP-39 and SLIP-0010 steps.
        XCTAssertEqual(keyPair.accountId, "GBO2MJUXFVHQICSMWSOGDTPOKYPJSRVVRAGZZHZVMFNP6J654KB73RQR")
    }

    /// docs/sep/sep-05.md, "Multiple account derivation" and "Restoring from words",
    /// docs/getting-started.md, "Mnemonic Phrases (SEP-5)", docs/sdk-usage.md, "HD Wallets (SEP-5)"
    func testDeriveMultipleAccounts() throws {
        let accountIds = try (0..<5).map { index in
            try WalletUtils.createKeyPair(mnemonic: twelveWords, passphrase: nil, index: index).accountId
        }

        XCTAssertEqual(accountIds, [
            "GDRXE2BQUC3AZNPVFSCEZ76NJ3WWL25FYFK6RGZGIEKWE4SOOHSUJUJ6",
            "GBAW5XGWORWVFE2XTJYDTLDHXTY2Q2MO73HYCGB3XMFMQ562Q2W2GJQX",
            "GAY5PRAHJ2HIYBYCLZXTHID6SPVELOOYH2LBPH3LD4RUMXUW3DOYTLXW",
            "GAOD5NRAEORFE34G5D4EOSKIJB6V4Z2FGPBCJNQI6MNICVITE6CSYIAE",
            "GBCUXLFLSL2JE3NWLHAWXQZN6SQC6577YMAU3M3BEMWKYPFWXBSRCWV4",
        ])
    }

    /// docs/sep/sep-05.md, "From a hex seed directly" and "From seed Data"
    func testDeriveAccountsFromSeed() throws {
        let hexSeed = "e4a5a632e70943ae7f07659df1332160937fad82587216a4c64315a0fb39497e"
            + "e4a01f76ddab4cba68147977f3a147b6ad584c41808e8238a07f6cc4b582f186"
        let hexCoinType = Ed25519Derivation(seed: try Data(base16Encoded: hexSeed)).derived(at: 44).derived(at: 148)
        let hexKeyPair0 = KeyPair(seed: try Seed(bytes: [UInt8](hexCoinType.derived(at: 0).raw)))
        let hexKeyPair1 = KeyPair(seed: try Seed(bytes: [UInt8](hexCoinType.derived(at: 1).raw)))

        let seedData = Data(repeating: 0xA1, count: 64)
        let dataCoinType = Ed25519Derivation(seed: seedData).derived(at: 44).derived(at: 148)
        let dataKeyPair = KeyPair(seed: try Seed(bytes: [UInt8](dataCoinType.derived(at: 0).raw)))

        XCTAssertEqual(hexKeyPair0.accountId, "GDRXE2BQUC3AZNPVFSCEZ76NJ3WWL25FYFK6RGZGIEKWE4SOOHSUJUJ6")
        XCTAssertEqual(hexKeyPair1.accountId, "GBAW5XGWORWVFE2XTJYDTLDHXTY2Q2MO73HYCGB3XMFMQ562Q2W2GJQX")
        // Derived outside the SDK with the SLIP-0010 steps.
        XCTAssertEqual(dataKeyPair.accountId, "GC753CAAXMWQ7WIHMUX2NZVAHNHD6IQBXCWUU3SSONR6F7CA2FT3QXJS")
    }

    // MARK: - Helpers

    private func assertMnemonic(_ mnemonic: String, hasWords count: Int, from language: WordList,
                                file: StaticString = #filePath, line: UInt = #line) {
        let words = mnemonic.components(separatedBy: " ")
        XCTAssertEqual(words.count, count, file: file, line: line)
        XCTAssertTrue(Set(words).isSubset(of: Set(language.words)), file: file, line: line)
    }
}
