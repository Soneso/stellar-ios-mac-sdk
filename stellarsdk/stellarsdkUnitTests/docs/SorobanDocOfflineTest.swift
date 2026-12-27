//
//  SorobanDocOfflineTest.swift
//  stellarsdkUnitTests
//
//  Runs the examples of docs/soroban.md that need no network.
//

import XCTest
import stellarsdk

final class SorobanDocOfflineTest: XCTestCase {

    private let accountId = "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ"
    private let otherAccountId = "GCZHXL5HXQX5ABDM26LHYRCQZ5OJFHLOPLZX47WEBP3V2PF5AVFK2A5D"
    private let spec = ContractSpec(entries: [])

    /// docs/soroban.md, "Primitives"
    func testCreatePrimitives() {
        assertJson(.bool(true), #"{"bool":true}"#)
        assertJson(.u32(42), #"{"u32":42}"#)
        assertJson(.i32(-42), #"{"i32":-42}"#)
        assertJson(.u64(1_000_000), #"{"u64":"1000000"}"#)
        assertJson(.i64(-1_000_000), #"{"i64":"-1000000"}"#)
        assertJson(.string("Hello"), #"{"string":"Hello"}"#)
        assertJson(.symbol("transfer"), #"{"symbol":"transfer"}"#)
        assertJson(.bytes(Data([0xDE, 0xAD, 0xBE, 0xEF])), #"{"bytes":"deadbeef"}"#)
        assertJson(.void, #""void""#)
    }

    /// docs/soroban.md, "Big Integers (128/256-bit)"
    func testCreateBigIntegers() throws {
        assertJson(.u128(UInt128PartsXDR(hi: 0, lo: 1000)), #"{"u128":"1000"}"#)
        assertJson(.i128(Int128PartsXDR(hi: 0, lo: 1000)), #"{"i128":"1000"}"#)
        assertJson(.u256(UInt256PartsXDR(hiHi: 0, hiLo: 0, loHi: 0, loLo: 1000)), #"{"u256":"1000"}"#)
        assertJson(.i256(Int256PartsXDR(hiHi: 0, hiLo: 0, loHi: 0, loLo: 1000)), #"{"i256":"1000"}"#)

        let largeU128 = "340282366920938463463374607431768211455"
        assertJson(try spec.nativeToXdrSCVal(val: largeU128, ty: .u128), #"{"u128":"\#(largeU128)"}"#)
    }

    /// docs/soroban.md, "Addresses"
    func testCreateAddresses() throws {
        let contractId = "CB3FU6M3TOAGRBLN5WDLXL6A7VR5SSRGULMXQQOABNMPS25YRJ4CN5VV"
        let muxedContractId = "WA3D5KRYM6CB7OWQ6TWYRR3Z4T7GNZLKERYNZGGA5SOAOPIFY6YQGAAAAAAAAAPCIA6IG"
        let baseContractId = "CA3D5KRYM6CB7OWQ6TWYRR3Z4T7GNZLKERYNZGGA5SOAOPIFY6YQGAXE"

        assertJson(.address(try SCAddressXDR(accountId: accountId)), #"{"address":"\#(accountId)"}"#)
        assertJson(.address(try SCAddressXDR(contractId: contractId)), #"{"address":"\#(contractId)"}"#)
        assertJson(.address(try SCAddressXDR(muxedContractId: muxedContractId)), #"{"address":"\#(muxedContractId)"}"#)
        assertJson(.address(try SCAddressXDR(contractId: baseContractId, id: 123456)),
                   #"{"address":"\#(muxedContractId)"}"#)
    }

    /// docs/soroban.md, "Collections"
    func testCreateCollections() throws {
        let entries = [
            SCMapEntryXDR(key: .symbol("age"), val: .u32(30)),
            SCMapEntryXDR(key: .symbol("name"), val: .string("Alice")),
        ]
        let mapJson = #"{"map":[{"key":{"symbol":"age"},"val":{"u32":30}},"#
            + #"{"key":{"symbol":"name"},"val":{"string":"Alice"}}]}"#

        assertJson(.vec([.symbol("a"), .symbol("b")]), #"{"vec":[{"symbol":"a"},{"symbol":"b"}]}"#)
        assertJson(.map(entries), mapJson)
        assertJson(try SCValXDR.sortedMap(entries.reversed()), mapJson)
    }

    /// docs/soroban.md, "Void and Option (Nullable)", "Vectors with Element Type", "Maps with Key/Value
    /// Types", "Tuples" and "Bytes and BytesN"
    func testConvertWithExplicitTypes() throws {
        let optionType = SCSpecTypeDefXDR.option(SCSpecTypeOptionXDR(valueType: .string))
        let vecType = SCSpecTypeDefXDR.vec(SCSpecTypeVecXDR(elementType: .symbol))
        let mapType = SCSpecTypeDefXDR.map(SCSpecTypeMapXDR(keyType: .string, valueType: .address))
        let tupleType = SCSpecTypeDefXDR.tuple(SCSpecTypeTupleXDR(valueTypes: [.string, .bool, .u32]))
        let fixedType = SCSpecTypeDefXDR.bytesN(SCSpecTypeBytesNXDR(n: 32))
        let bytesJson = #"{"bytes":"\#(String(repeating: "00", count: 32))"}"#

        assertJson(try spec.nativeToXdrSCVal(val: nil, ty: .void), #""void""#)
        assertJson(try spec.nativeToXdrSCVal(val: "a string", ty: optionType), #"{"string":"a string"}"#)
        assertJson(try spec.nativeToXdrSCVal(val: nil, ty: optionType), #""void""#)
        assertJson(try spec.nativeToXdrSCVal(val: ["a", "b", "c"], ty: vecType),
                   #"{"vec":[{"symbol":"a"},{"symbol":"b"},{"symbol":"c"}]}"#)
        assertJson(try spec.nativeToXdrSCVal(val: ["alice": accountId, "bob": otherAccountId], ty: mapType),
                   #"{"map":[{"key":{"string":"alice"},"val":{"address":"\#(accountId)"}},"#
                    + #"{"key":{"string":"bob"},"val":{"address":"\#(otherAccountId)"}}]}"#)
        assertJson(try spec.nativeToXdrSCVal(val: ["hello", true, 42], ty: tupleType),
                   #"{"vec":[{"string":"hello"},{"bool":true},{"u32":42}]}"#)
        assertJson(try spec.nativeToXdrSCVal(val: Data(count: 32), ty: .bytes), bytesJson)
        assertJson(try spec.nativeToXdrSCVal(val: Data(count: 32), ty: fixedType), bytesJson)
    }

    /// docs/soroban.md, "User-Defined Types (Enum, Struct, Union)"
    func testConvertUserDefinedTypes() throws {
        let myEnum = SCSpecUDTEnumV0XDR(doc: "", lib: "", name: "MyEnum", cases: [
            SCSpecUDTEnumCaseV0XDR(doc: "", name: "second", value: 2),
        ])
        let myStruct = SCSpecUDTStructV0XDR(doc: "", lib: "", name: "MyStruct", fields: [
            SCSpecUDTStructFieldV0XDR(doc: "", name: "field1", type: .u32),
            SCSpecUDTStructFieldV0XDR(doc: "", name: "field2", type: .string),
            SCSpecUDTStructFieldV0XDR(doc: "", name: "field3", type: .bool),
        ])
        let myUnion = SCSpecUDTUnionV0XDR(doc: "", lib: "", name: "MyUnion", cases: [
            .voidV0(SCSpecUDTUnionCaseVoidV0XDR(doc: "", name: "voidCase")),
            .tupleV0(SCSpecUDTUnionCaseTupleV0XDR(doc: "", name: "tupleCase", type: [.string, .u32])),
        ])
        let spec = ContractSpec(entries: [.enumV0(myEnum), .structV0(myStruct), .unionV0(myUnion)])
        let enumType = SCSpecTypeDefXDR.udt(SCSpecTypeUDTXDR(name: "MyEnum"))
        let structType = SCSpecTypeDefXDR.udt(SCSpecTypeUDTXDR(name: "MyStruct"))
        let unionType = SCSpecTypeDefXDR.udt(SCSpecTypeUDTXDR(name: "MyUnion"))

        assertJson(try spec.nativeToXdrSCVal(val: 2, ty: enumType), #"{"u32":2}"#)
        let fields: [String: Any] = ["field1": 100, "field2": "hello", "field3": true]
        assertJson(try spec.nativeToXdrSCVal(val: fields, ty: structType),
                   #"{"map":[{"key":{"symbol":"field1"},"val":{"u32":100}},"#
                    + #"{"key":{"symbol":"field2"},"val":{"string":"hello"}},"#
                    + #"{"key":{"symbol":"field3"},"val":{"bool":true}}]}"#)
        assertJson(try spec.nativeToXdrSCVal(val: NativeUnionVal(tag: "voidCase"), ty: unionType),
                   #"{"vec":[{"symbol":"voidCase"}]}"#)
        assertJson(try spec.nativeToXdrSCVal(val: NativeUnionVal(tag: "tupleCase", values: ["hello", 42]), ty: unionType),
                   #"{"vec":[{"symbol":"tupleCase"},{"string":"hello"},{"u32":42}]}"#)
    }

    /// docs/soroban.md, "Converting to Native Swift Values"
    func testConvertToNativeValues() throws {
        XCTAssertEqual(SCValXDR.u64(18446744073709551615).toNative() as? UInt64, 18446744073709551615)

        let amount = "170141183460469231731687303715884105727"
        let record = SCValXDR.map([
            SCMapEntryXDR(key: .symbol("age"), val: .u32(30)),
            SCMapEntryXDR(key: .symbol("amount"), val: try SCValXDR.i128(stringValue: amount)),
            SCMapEntryXDR(key: .symbol("name"), val: .string("Alice")),
        ])
        let fields = try XCTUnwrap(record.toNative() as? [AnyHashable: Any?])
        XCTAssertEqual(fields.count, 3)
        XCTAssertEqual(fields["name"] as? String, "Alice")
        XCTAssertEqual(fields["age"] as? UInt32, 30)
        XCTAssertEqual(fields["amount"] as? String, amount)

        let byVecKey = SCValXDR.map([SCMapEntryXDR(key: .vec([.u32(1)]), val: .u32(2))])
        XCTAssertTrue(byVecKey.toNative() is SCValXDR)
    }

    /// docs/soroban.md, "Create Contract with Constructor (Protocol 22+)"
    func testBuildCreateContractWithConstructor() throws {
        let wasmHash = String(repeating: "0b", count: 32)

        let createOp = try InvokeHostFunctionOperation.forCreatingContractWithConstructor(
            wasmId: wasmHash,
            address: try SCAddressXDR(accountId: accountId),
            constructorArguments: [.symbol("MyToken"), .u32(8)])

        guard case .createContractV2(let args) = createOp.hostFunction,
              case .fromAddress(let preimage) = args.contractIDPreimage else {
            return XCTFail("\(createOp.hostFunction)")
        }
        // The SDK picks a random salt.
        let salt = preimage.salt.wrapped.base16EncodedString()
        XCTAssertEqual(try createOp.hostFunction.toXdrJson(),
                       #"{"create_contract_v2":{"contract_id_preimage":{"address":"#
                        + #"{"address":"\#(accountId)","salt":"\#(salt)"}},"executable":{"wasm":"\#(wasmHash)"},"#
                        + #""constructor_args":[{"symbol":"MyToken"},{"u32":8}]}}"#)
    }

    /// docs/soroban.md, "Deploy Stellar Asset Contract (SAC)"
    func testBuildDeployStellarAssetContract() throws {
        let usdcAsset = try XCTUnwrap(Asset(type: AssetType.ASSET_TYPE_CREDIT_ALPHANUM4,
                                            code: "USDC",
                                            issuer: try KeyPair(accountId: accountId)))

        let sacOp = try InvokeHostFunctionOperation.forDeploySACWithAsset(asset: usdcAsset)

        XCTAssertEqual(try sacOp.hostFunction.toXdrJson(),
                       #"{"create_contract":{"contract_id_preimage":{"asset":{"credit_alphanum4":"#
                        + #"{"asset_code":"USDC","issuer":"\#(accountId)"}}},"executable":"stellar_asset"}}"#)
    }

    /// docs/soroban.md, "Parse from Bytecode"
    func testParseContractByteCode() throws {
        let contractUrl = try XCTUnwrap(Bundle.module.url(forResource: "soroban_token_contract", withExtension: "wasm"))

        let contractInfo = try SorobanContractParser.parseContractByteCode(byteCode: try Data(contentsOf: contractUrl))

        XCTAssertEqual(contractInfo.specEntries.count, 25)
        XCTAssertEqual(contractInfo.funcs.map(\.name), [
            "__constructor", "mint", "set_admin", "allowance", "approve", "balance", "transfer", "transfer_from",
            "burn", "burn_from", "decimals", "name", "symbol",
        ])
        XCTAssertEqual(contractInfo.metaEntries,
                       ["rsver": "1.89.0", "rssdkver": "23.0.1#510d3feb724c2b01d7e7ab7652f03b9f8efc3f35"])
        XCTAssertEqual(contractInfo.supportedSeps, [])
    }

    // MARK: - Helpers

    /// Checks `value` in its JSON form of SEP-51.
    private func assertJson(_ value: @autoclosure () throws -> SCValXDR, _ expected: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(try value().toXdrJson(), expected, file: file, line: line)
    }
}
