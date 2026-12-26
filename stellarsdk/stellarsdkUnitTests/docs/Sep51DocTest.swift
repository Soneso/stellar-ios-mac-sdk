//
//  Sep51DocTest.swift
//  stellarsdkUnitTests
//
//  Runs the examples of docs/sep/sep-51.md.
//

import XCTest
import stellarsdk

class Sep51DocTest: XCTestCase {

    private let issuerAccountId = "GAZFEVBSEGJJ63WPVVIWXLZLWN2JYZECECGT6GUNP4FJDVZVNXWQWMYI"

    /// docs/sep/sep-51.md, "Quick example"
    func testConvertEnvelopeToJsonAndBack() throws {
        let xdrBase64 = "AAAAAgAAAAArFkuQQ4QuQY6SkLc5xxSdwpFOvl7VqKVvrfkPSqB+0AAAAGQApSmNAAAAAQAAAAEAAAAAW4nJgAAAAABdav0AAAAAAQAAABZFbmpveSB0aGlzIHRyYW5zYWN0aW9uAAAAAAABAAAAAAAAAAEAAAAAQF827djPIu+/gHK5hbakwBVRw03TjBN6yNQNQCzR97QAAAABVVNEAAAAAAAyUlQyIZKfbs+tUWuvK7N0nGSCII0/Go1/CpHXNW3tCwAAAAAX15OgAAAAAAAAAAFKoH7QAAAAQN77Tx+tHCeTJ7Va8YT9zd9z9Peoy0Dn5TSnHXOgUSS6Np23ptMbR8r9EYWSJGqFdebCSauU7Ddo3ttikiIc5Qw="

        let envelope = try XDRDecoder.decode(TransactionEnvelopeXDR.self,
                                             data: Data(base64Encoded: xdrBase64)!)
        let json = try envelope.toXdrJson()
        let restored = try TransactionEnvelopeXDR.fromXdrJson(json)
        let restoredBase64 = Data(try XDREncoder.encode(restored)).base64EncodedString()

        // The page wraps this line.
        XCTAssertEqual(json, #"{"tx":{"tx":{"source_account":"GAVRMS4QIOCC4QMOSKILOOOHCSO4FEKOXZPNLKFFN6W7SD2KUB7NBPLN","#
            + #""fee":100,"seq_num":"46489056724385793","cond":{"time":{"min_time":"1535756672","#
            + #""max_time":"1567292672"}},"memo":{"text":"Enjoy this transaction"},"operations":["#
            + #"{"source_account":null,"body":{"payment":{"#
            + #""destination":"GBAF6NXN3DHSF357QBZLTBNWUTABKUODJXJYYE32ZDKA2QBM2H33IK6O","#
            + #""asset":{"credit_alphanum4":{"asset_code":"USD","#
            + #""issuer":"GAZFEVBSEGJJ63WPVVIWXLZLWN2JYZECECGT6GUNP4FJDVZVNXWQWMYI"}},"#
            + #""amount":"400004000"}}}],"ext":"v0"},"signatures":[{"hint":"4aa07ed0","#
            + #""signature":"defb4f1fad1c279327b55af184fdcddf73f4f7a8cb40e7e534a71d73a05124ba369db7a6d3"#
            + #"1b47cafd118592246a8575e6c249ab94ec3768dedb6292221ce50c"}]}}"#)
        XCTAssertEqual(restoredBase64, xdrBase64)
    }

    /// docs/sep/sep-51.md, "Converting a value to JSON"
    func testConvertValuesToJson() throws {
        let bounds = TimeBoundsXDR(minTime: 1700000000, maxTime: 1700003600)
        let asset = try AssetXDR(assetCode: "USD", issuer: try KeyPair(accountId: issuerAccountId))

        XCTAssertEqual(try bounds.toXdrJson(), #"{"min_time":"1700000000","max_time":"1700003600"}"#)
        XCTAssertEqual(try asset.toXdrJson(),
                       #"{"credit_alphanum4":{"asset_code":"USD","issuer":"\#(issuerAccountId)"}}"#)
        XCTAssertEqual(try AssetXDR.native.toXdrJson(), #""native""#)
    }

    /// docs/sep/sep-51.md, "Working with the tree"
    func testReadOneFieldFromTree() throws {
        let bounds = TimeBoundsXDR(minTime: 1700000000, maxTime: 1700003600)
        let tree = try bounds.toXdrJsonValue()

        guard case .string(let minTime)? = tree.member("min_time") else { return XCTFail("\(tree)") }
        XCTAssertEqual(minTime, "1700000000")
    }

    /// docs/sep/sep-51.md, "Working with the tree"
    func testReadValueFromHandBuiltTree() throws {
        let tree = XdrJsonValue.object([
            XdrJsonMember(key: "min_time", value: .string("0")),
            XdrJsonMember(key: "max_time", value: .string("1"))
        ])

        let bounds = try TimeBoundsXDR.fromXdrJsonTree(tree)

        XCTAssertEqual(bounds.minTime, 0)
        XCTAssertEqual(bounds.maxTime, 1)
    }

    /// docs/sep/sep-51.md, "Types that share one Swift type"
    func testConvertSharedSwiftTypeWithCodecs() throws {
        let raw = WrappedData32(Data(repeating: 0x0b, count: 32))

        XCTAssertEqual(try HashXDRJsonCodec.toXdrJson(raw),
                       #""0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b""#)
        XCTAssertEqual(try ContractIDXDRJsonCodec.toXdrJson(raw),
                       #""CAFQWCYLBMFQWCYLBMFQWCYLBMFQWCYLBMFQWCYLBMFQWCYLBMFQX4KO""#)
        XCTAssertEqual(try PoolIDXDRJsonCodec.toXdrJson(raw),
                       #""LAFQWCYLBMFQWCYLBMFQWCYLBMFQWCYLBMFQWCYLBMFQWCYLBMFQXFAD""#)
    }

    /// docs/sep/sep-51.md, "Types that share one Swift type"
    func testConvertEnclosingOperation() throws {
        let json = #"""
        {"source_account":null,"body":{"manage_sell_offer":{"selling":"native","buying":{"credit_alphanum4":{"asset_code":"USD","issuer":"GAZFEVBSEGJJ63WPVVIWXLZLWN2JYZECECGT6GUNP4FJDVZVNXWQWMYI"}},"amount":"7","price":{"n":1,"d":2},"offer_id":"0"}}}
        """#

        let operation = try OperationXDR.fromXdrJson(json)

        XCTAssertEqual(try operation.toXdrJson(), json)
    }

    /// docs/sep/sep-51.md, "Booleans" and "64-bit integers are strings"
    func testConvertBooleansAndIntegers() throws {
        let iterator = EvictionIteratorXDR(bucketListLevel: 3,
                                           isCurrBucket: true,
                                           bucketFileOffset: 4096)

        XCTAssertEqual(try iterator.toXdrJson(),
                       #"{"bucket_list_level":3,"is_curr_bucket":true,"bucket_file_offset":"4096"}"#)
        XCTAssertEqual(try LiabilitiesXDR(buying: -1, selling: 5).toXdrJson(), #"{"buying":"-1","selling":"5"}"#)
    }

    /// docs/sep/sep-51.md, "Optional fields and void union arms"
    func testConvertUnionArms() throws {
        XCTAssertEqual(try MemoXDR.none.toXdrJson(), #""none""#)
        XCTAssertEqual(try AssetXDR.native.toXdrJson(), #""native""#)
        XCTAssertEqual(try MemoXDR.text("tag\ttest").toXdrJson(), #"{"text":"tag\\ttest"}"#)
    }

    /// docs/sep/sep-51.md, "Byte equality and structural equality"
    func testCompareForeignJsonByValue() throws {
        let canonical = #"{"min_time":"0","max_time":"1"}"#
        let foreign   = #"{ "max_time" : "1", "min_time" : "0" }"#

        let a = try TimeBoundsXDR.fromXdrJson(canonical)
        let b = try TimeBoundsXDR.fromXdrJson(foreign)

        XCTAssertEqual(try a.toXdrJson(), canonical)
        XCTAssertEqual(try b.toXdrJson(), canonical)
    }

    /// docs/sep/sep-51.md, "The $schema property"
    func testStripSchemaProperty() throws {
        let withSchema = #"{"$schema":"https://example.com/xdr.json","min_time":"0","max_time":"1"}"#

        let bounds = try TimeBoundsXDR.fromXdrJson(withSchema)

        XCTAssertEqual(try bounds.toXdrJson(), #"{"min_time":"0","max_time":"1"}"#)
    }

    /// docs/sep/sep-51.md, "Error handling", with the messages quoted there, under "Limitations",
    /// "Optional fields and void union arms" and "Asset codes"
    func testReportConversionErrors() {
        assertThrows(.unknownField(type: "TimeBoundsXDR", keys: ["foo"], declared: ["min_time", "max_time"]),
                     "TimeBoundsXDR: unknown key \"foo\"; declared keys are min_time, max_time",
                     try TimeBoundsXDR.fromXdrJson(#"{"min_time":"0","max_time":"1","foo":1}"#))
        assertThrows(.missingField(type: "TimeBoundsXDR", key: "max_time"),
                     "TimeBoundsXDR: missing key \"max_time\"",
                     try TimeBoundsXDR.fromXdrJson(#"{"min_time":"0"}"#))
        assertThrows(.unexpectedType(type: "TimeBoundsXDR", key: "min_time",
                                     expected: "string or number", got: "boolean"),
                     "TimeBoundsXDR.min_time: expected string or number, got boolean",
                     try TimeBoundsXDR.fromXdrJson(#"{"min_time":true,"max_time":"1"}"#))
        assertThrows(.invalidValue(type: "TimeBoundsXDR", key: "min_time", message: "not a base-10 integer: 1e10"),
                     "TimeBoundsXDR.min_time: not a base-10 integer: 1e10",
                     try TimeBoundsXDR.fromXdrJson(#"{"min_time":"1e10","max_time":"1"}"#))
        assertThrows(.unknownEnumValue(type: "AssetType", value: "bogus"),
                     "AssetType: unknown value \"bogus\"", try AssetType.fromXdrJson(#""bogus""#))
        assertThrows(.unknownUnionArm(type: "MemoXDR", key: "bogus"),
                     "MemoXDR: unknown union arm \"bogus\"", try MemoXDR.fromXdrJson(#"{"bogus":1}"#))

        let emptyPayload = Ed25519SignedPayload(ed25519: WrappedData32(Data(repeating: 0x01, count: 32)),
                                                payload: Data())
        assertThrows(.unrepresentable(type: "Ed25519SignedPayload",
                                      message: "a signed payload of zero length has no strkey the ecosystem accepts"),
                     "Ed25519SignedPayload: a signed payload of zero length has no strkey the ecosystem accepts",
                     try SignerKeyXDR.signedPayload(emptyPayload).toXdrJson())
        let emptyPayloadStrKey = "PAAQCAIBAEAQCAIBAEAQCAIBAEAQCAIBAEAQCAIBAEAQCAIBAEAQCAAAAAAOPVY"
        assertThrows(.invalidValue(type: "Ed25519SignedPayload", key: nil,
                                   message: "not a signed payload strkey: \(emptyPayloadStrKey)"),
                     "Ed25519SignedPayload: not a signed payload strkey: \(emptyPayloadStrKey)",
                     try SignerKeyXDR.fromXdrJson("\"\(emptyPayloadStrKey)\""))

        assertThrows(.invalidValue(type: "OperationBodyXDR", key: "inflation",
                                   message: "this arm carries no value, so it is written as a bare string"),
                     "OperationBodyXDR.inflation: this arm carries no value, so it is written as a bare string",
                     try OperationXDR.fromXdrJson(#"{"source_account":null,"body":{"inflation":null}}"#))
        assertThrows(.invalidValue(type: "Alpha12XDR", key: "asset_code", message: "expected 5 to 12 bytes, got 3"),
                     "Alpha12XDR.asset_code: expected 5 to 12 bytes, got 3",
                     try AssetXDR.fromXdrJson(
                        #"{"credit_alphanum12":{"asset_code":"ABC","issuer":"\#(issuerAccountId)"}}"#))
    }

    /// docs/sep/sep-51.md, "Duplicate keys depend on the entry point"
    func testReportDuplicateKeyInTextAndInTree() {
        let tree = XdrJsonValue.object([
            XdrJsonMember(key: "min_time", value: .string("0")),
            XdrJsonMember(key: "min_time", value: .string("1")),
            XdrJsonMember(key: "max_time", value: .string("1"))
        ])

        assertThrows(.malformedJson(message: "duplicate object key \"min_time\""),
                     "malformed JSON: duplicate object key \"min_time\"",
                     try TimeBoundsXDR.fromXdrJson(#"{"min_time":"0","min_time":"1","max_time":"1"}"#))
        assertThrows(.duplicateKey(type: "TimeBoundsXDR", key: "min_time"),
                     "TimeBoundsXDR: duplicate key \"min_time\"", try TimeBoundsXDR.fromXdrJsonTree(tree))
    }

    // MARK: - Helpers

    /// Checks that `conversion` throws `expected` with this message.
    private func assertThrows<Value>(_ expected: XdrJsonError, _ message: String,
                                     _ conversion: @autoclosure () throws -> Value,
                                     file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try conversion(), file: file, line: line) { error in
            XCTAssertEqual("\(error)", "\(expected)", file: file, line: line)
            XCTAssertEqual((error as? XdrJsonError)?.message, message, file: file, line: line)
        }
    }
}
