//
//  Sep23DocTest.swift
//  stellarsdkUnitTests
//
//  Runs the examples of docs/sep/sep-23.md, with the example of docs/sdk-usage.md that shows the same.
//

import XCTest
import stellarsdk

class Sep23DocTest: XCTestCase {

    private let accountId = "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ"
    private let muxedAccountId = "MA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVAAAAAAAAAAAAAJLK"
    private let contractId = "CA3D5KRYM6CB7OWQ6TWYRR3Z4T7GNZLKERYNZGGA5SOAOPIFY6YQGAXE"
    private let muxedContractId = "WA3D5KRYM6CB7OWQ6TWYRR3Z4T7GNZLKERYNZGGA5SOAOPIFY6YQGAAAAAAAAAPCIA6IG"
    /// The 32 bytes that `accountId` encodes.
    private let keyHex = "3f0c34bf93ad0d9971d04ccc90f705511c838aad9734a4a2fb0d7a03fc7fe89a"
    private lazy var keyBytes = try! Data(base16Encoded: keyHex)

    /// docs/sep/sep-23.md, "Quick example" and "Account IDs and secret seeds"
    func testConvertAccountIdAndSecretSeed() throws {
        XCTAssertTrue(accountId.isValidEd25519PublicKey())
        let rawPublicKey: Data = try accountId.decodeEd25519PublicKey()
        XCTAssertEqual(rawPublicKey, keyBytes)
        XCTAssertEqual(try rawPublicKey.encodeEd25519PublicKey(), accountId)

        let keyPair = try KeyPair.generateRandomKeyPair()
        let secretSeed = try XCTUnwrap(keyPair.secretSeed)
        XCTAssertTrue(secretSeed.isValidEd25519SecretSeed())
        let rawPrivateKey: Data = try secretSeed.decodeEd25519SecretSeed()
        XCTAssertEqual([UInt8](rawPrivateKey), keyPair.seed?.bytes)
        XCTAssertEqual(try rawPrivateKey.encodeEd25519SecretSeed(), secretSeed)
        XCTAssertEqual(try KeyPair(secretSeed: secretSeed).accountId, keyPair.accountId)
    }

    /// docs/sep/sep-23.md, "Creating muxed accounts", docs/sdk-usage.md, "Muxed Accounts"
    func testCreateMuxedAccount() throws {
        let muxedAccount = try MuxedAccount(accountId: accountId, id: 1234567890)
        XCTAssertEqual(muxedAccount.accountId, "MA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJUAAAAAAETFQC2K6JE")
    }

    /// docs/sep/sep-23.md, "Creating muxed accounts" and "Extracting muxed account components",
    /// docs/sdk-usage.md, "Muxed Accounts"
    func testParseMuxedAccount() throws {
        let muxedAccount = try MuxedAccount(accountId: muxedAccountId)
        XCTAssertEqual(muxedAccount.ed25519AccountId, accountId)
        XCTAssertEqual(muxedAccount.id, 1 << 63)
        XCTAssertEqual(muxedAccount.accountId, muxedAccountId)
    }

    /// docs/sep/sep-23.md, "Using muxed accounts in transactions", docs/sdk-usage.md, "Muxed Accounts"
    func testPayToMuxedAccount() throws {
        let senderKeyPair = try KeyPair.generateRandomKeyPair()
        let muxedDestination = try MuxedAccount(accountId: accountId, id: 200)
        let paymentOp = try PaymentOperation(
            sourceAccountId: nil,
            destinationAccountId: muxedDestination.accountId,
            asset: Asset(type: AssetType.ASSET_TYPE_NATIVE)!,
            amount: 10.0
        )
        let transaction = try Transaction(
            sourceAccount: Account(keyPair: senderKeyPair, sequenceNumber: 1),
            operations: [paymentOp],
            memo: Memo.none,
            maxOperationFee: 100
        )
        try transaction.sign(keyPair: senderKeyPair, network: Network.testnet)

        let decoded = try Transaction(envelopeXdr: transaction.encodedEnvelope())
        let payment = try XCTUnwrap(decoded.operations.first as? PaymentOperation)
        XCTAssertEqual(payment.destinationAccountId,
                       "MA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJUAAAAAAAAAAAZDLRA")
    }

    /// docs/sep/sep-23.md, "Low-level muxed account encoding"
    func testConvertMuxedAccountBytes() throws {
        XCTAssertTrue(muxedAccountId.isValidMed25519PublicKey())

        let muxedXdr: MuxedAccountXDR = try muxedAccountId.decodeMuxedAccount()
        XCTAssertEqual(muxedXdr.ed25519AccountId, accountId)
        XCTAssertEqual(muxedXdr.id, 1 << 63)

        let rawData: Data = try muxedAccountId.decodeMed25519PublicKey()
        XCTAssertEqual(rawData, keyBytes + Data([0x80, 0, 0, 0, 0, 0, 0, 0]))
        XCTAssertEqual(try rawData.encodeMEd25519AccountId(), muxedAccountId)
    }

    /// docs/sep/sep-23.md, "Pre-auth TX and SHA-256 hashes"
    func testConvertHashSigners() throws {
        let preAuthTx: String = try keyBytes.encodePreAuthTx()
        XCTAssertEqual(preAuthTx, "TA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJUPUI")
        XCTAssertTrue(preAuthTx.isValidPreAuthTx())
        XCTAssertEqual(try preAuthTx.decodePreAuthTx(), keyBytes)

        let hashSigner: String = try keyBytes.encodeSha256Hash()
        XCTAssertEqual(hashSigner, "XA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVLRR")
        XCTAssertTrue(hashSigner.isValidSha256Hash())
        XCTAssertEqual(try hashSigner.decodeSha256Hash(), keyBytes)
    }

    /// docs/sep/sep-23.md, "Contract IDs (C...)"
    func testConvertContractId() throws {
        let contractId: String = try keyBytes.encodeContractId()
        XCTAssertEqual(contractId, "CA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJUWDA")
        XCTAssertTrue(contractId.isValidContractId())
        XCTAssertEqual(try contractId.decodeContractId(), keyBytes)
        XCTAssertEqual(try contractId.decodeContractIdToHex(), keyHex)
        XCTAssertEqual(try keyHex.encodeContractIdHex(), contractId)
    }

    /// docs/sep/sep-23.md, "Signed payloads (P...)"
    func testConvertSignedPayload() throws {
        let payload = Data([0x01, 0x02, 0x03, 0x04])
        let publicKey = try PublicKey(accountId: accountId)
        let signedPayload = Ed25519SignedPayload(ed25519: publicKey.wrappedData32(), payload: payload)
        let signedPayloadStr: String = try signedPayload.encodeSignedPayload()
        XCTAssertEqual(signedPayloadStr, "PA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJUAAAAACACAQDARMGI")

        let decoded: Ed25519SignedPayload = try signedPayloadStr.decodeSignedPayload()
        XCTAssertEqual(try decoded.publicKey().accountId, accountId)
        XCTAssertEqual(decoded.payload, payload)
    }

    /// docs/sep/sep-23.md, "Liquidity pool and claimable balance IDs"
    func testConvertLiquidityPoolId() throws {
        let poolHex = "dd7b1ab831c273310ddbec6f97870aa83c2fbd78ce22aded37ecbf4f3380fac7"
        let poolId: String = try poolHex.encodeLiquidityPoolIdHex()
        XCTAssertEqual(poolId, "LDOXWGVYGHBHGMIN3PWG7F4HBKUDYL55PDHCFLPNG7WL6TZTQD5MP4GN")
        XCTAssertTrue(poolId.isValidLiquidityPoolId())
        XCTAssertEqual(try poolId.decodeLiquidityPoolId(), try Data(base16Encoded: poolHex))
    }

    /// docs/sep/sep-23.md, "Liquidity pool and claimable balance IDs"
    func testConvertClaimableBalanceId() throws {
        let balanceHex = "929b20b72e5890ab51c24f1cc46fa01c4f318d8d33367d24dd614cfd00000000"
        let balanceId: String = try balanceHex.encodeClaimableBalanceIdHex()
        XCTAssertEqual(balanceId, "BAAJFGZAW4XFREFLKHBE6HGEN6QBYTZRRWGTGNT5ETOWCTH5AAAAAAGVJA")
        XCTAssertTrue(balanceId.isValidClaimableBalanceId())
        XCTAssertEqual(try balanceId.decodeClaimableBalanceId(), try Data(base16Encoded: "00" + balanceHex))

        let balanceBodyHex: String = try balanceId.decodeClaimableBalanceIdToHex()
        XCTAssertEqual(balanceBodyHex, "00" + balanceHex)
        XCTAssertEqual(try balanceBodyHex.encodeClaimableBalanceIdHex(), balanceId)
        XCTAssertEqual(try ("00000000" + balanceHex).encodeClaimableBalanceIdHex(), balanceId)

        for spelling in [balanceId, balanceHex, "00" + balanceHex, "00000000" + balanceHex] {
            let cbXdr = try ClaimableBalanceIDXDR(claimableBalanceId: spelling)
            XCTAssertEqual(cbXdr.claimableBalanceIdString, "00" + balanceHex)
            XCTAssertEqual(cbXdr.paddedBalanceIdHex, "00000000" + balanceHex)
        }
    }

    /// docs/sep/sep-23.md, "Creating muxed contracts"
    func testCreateMuxedContract() throws {
        let muxedContract = try MuxedContract(contractId: contractId, id: 123456)
        XCTAssertEqual(muxedContract.address, muxedContractId)

        let parsedMuxed = try MuxedContract(
            address: "WA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJUAAAAAAAAAAAAAWWC"
        )
        XCTAssertEqual(parsedMuxed.contractId, "CA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJUWDA")
        XCTAssertEqual(parsedMuxed.id, 0)
    }

    /// docs/sep/sep-23.md, "Extracting muxed contract components"
    func testParseMuxedContract() throws {
        let muxedContract = try MuxedContract(address: muxedContractId)
        XCTAssertEqual(muxedContract.contractId, contractId)
        XCTAssertEqual(muxedContract.id, 123456)

        let plainContract = try MuxedContract(address: muxedContract.contractId)
        XCTAssertNil(plainContract.id)
        XCTAssertEqual(plainContract.address, contractId)
    }

    /// docs/sep/sep-23.md, "Low-level muxed contract encoding"
    func testConvertMuxedContractBytes() throws {
        XCTAssertTrue(muxedContractId.isValidMuxedContractId())
        let rawData: Data = try muxedContractId.decodeMuxedContractId()
        XCTAssertEqual(rawData, try contractId.decodeContractId() + Data([0, 0, 0, 0, 0, 0x01, 0xe2, 0x40]))
        XCTAssertEqual(try rawData.encodeMuxedContractId(), muxedContractId)
    }

    /// docs/sep/sep-23.md, "Error handling"
    func testRejectMistypedAddresses() {
        XCTAssertThrowsError(try "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGA".decodeEd25519PublicKey()) { error in
            guard case KeyUtilsError.invalidChecksum = error else { return XCTFail("\(error)") }
        }

        let mistypedAccountId = "GCZHXL5HXQX5ABDM26LHYRCQZ5OJFHLOPLZX47WEBP3V2PF5AVFK2A5E"
        XCTAssertThrowsError(try mistypedAccountId.decodeMuxedAccount()) { error in
            guard case Ed25519Error.invalidPublicKey = error else { return XCTFail("\(error)") }
        }
        XCTAssertThrowsError(try String(accountId.dropLast()).decodeMuxedAccount()) { error in
            guard case KeyUtilsError.invalidEncodedString = error else { return XCTFail("\(error)") }
        }
        let mistypedMuxedAccountId = String(muxedAccountId.dropLast()) + "A"
        XCTAssertThrowsError(try mistypedMuxedAccountId.decodeMuxedAccount()) { error in
            guard case KeyUtilsError.invalidChecksum = error else { return XCTFail("\(error)") }
        }

        let input = "user-provided-address"
        XCTAssertFalse(input.isValidEd25519PublicKey())
        XCTAssertFalse(input.isValidMed25519PublicKey())

        XCTAssertThrowsError(try MuxedAccount(accountId: "INVALID", id: 123)) { error in
            guard case KeyUtilsError.invalidEncodedString = error else { return XCTFail("\(error)") }
        }
        XCTAssertThrowsError(
            try KeyPair(secretSeed: "SAKEEHNTJXQTHU64TYNKP3ET56RSCB4ZHXYZRPEULNHUBDN4L2TWAECB")
        ) { error in
            guard case Ed25519Error.invalidSeed = error else { return XCTFail("\(error)") }
        }
    }

    /// docs/sep/sep-23.md, "Common validation errors"
    func testRejectKeyOfWrongLength() {
        XCTAssertThrowsError(try Data(repeating: 0, count: 31).encodeEd25519PublicKey()) { error in
            guard case StellarSDKError.invalidArgument(let message) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(message, "invalid ed25519 public key length 31, must be 32 bytes")
        }
    }
}
