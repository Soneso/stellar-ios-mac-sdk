//
//  TomlParserTestCase.swift
//  stellarsdk
//
//  Created by Christian Rogobete on 2026-02-03.
//  Copyright © 2026 Soneso. All rights reserved.
//

import XCTest
@testable import stellarsdk

final class TomlParserTestCase: XCTestCase {

    override func setUp() {
        super.setUp()
    }

    override func tearDown() {
        super.tearDown()
    }

    /// Asserts that the reader refuses the document with an error that `isExpected` accepts.
    private func assertRefused(_ document: String, isExpected: (TomlError) -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try Toml(withString: document), "Should refuse \(document.debugDescription)", file: file, line: line) { error in
            guard let tomlError = error as? TomlError, isExpected(tomlError) else {
                return XCTFail("Unexpected error for \(document.debugDescription): \(error)", file: file, line: line)
            }
        }
    }

    /// Asserts that the reader refuses the document with `TomlError.SyntaxError`.
    private func assertSyntaxError(_ document: String, file: StaticString = #filePath, line: UInt = #line) {
        assertRefused(document, isExpected: { if case .SyntaxError = $0 { return true } else { return false } }, file: file, line: line)
    }

    // MARK: - Basic TOML Parsing Tests

    func testParseBasicToml() throws {
        let tomlString = """
        title = "TOML Example"
        name = "Stellar"
        version = "1.0"
        """

        let toml = try Toml(withString: tomlString)

        XCTAssertEqual(toml.string("title"), "TOML Example", "Should parse simple string")
        XCTAssertEqual(toml.string("name"), "Stellar", "Should parse simple string")
        XCTAssertEqual(toml.string("version"), "1.0", "Should parse simple string")
    }

    func testParseNestedTables() throws {
        let tomlString = """
        [database]
        server = "192.168.1.1"
        port = 5000

        [database.connection]
        max_retries = 3
        timeout = 30
        """

        let toml = try Toml(withString: tomlString)

        // Test top-level table
        let database = toml.table("database")
        XCTAssertNotNil(database, "Should parse database table")
        XCTAssertEqual(database?.string("server"), "192.168.1.1", "Should parse server value")
        XCTAssertEqual(database?.int("port"), 5000, "Should parse port value")

        // Test nested table
        let connection = database?.table("connection")
        XCTAssertNotNil(connection, "Should parse nested connection table")
        XCTAssertEqual(connection?.int("max_retries"), 3, "Should parse max_retries value")
        XCTAssertEqual(connection?.int("timeout"), 30, "Should parse timeout value")
    }

    func testParseArrays() throws {
        let tomlString = """
        ports = [8001, 8002, 8003]
        hosts = ["alpha", "beta", "gamma"]
        data = [1, 2, 3]
        """

        let toml = try Toml(withString: tomlString)

        let ports: [Int]? = toml.array("ports")
        XCTAssertNotNil(ports, "Should parse integer array")
        XCTAssertEqual(ports?.count, 3, "Array should have 3 elements")
        XCTAssertEqual(ports?[0], 8001, "First element should be 8001")
        XCTAssertEqual(ports?[2], 8003, "Last element should be 8003")

        let hosts: [String]? = toml.array("hosts")
        XCTAssertNotNil(hosts, "Should parse string array")
        XCTAssertEqual(hosts?.count, 3, "Array should have 3 elements")
        XCTAssertEqual(hosts?[0], "alpha", "First element should be alpha")
        XCTAssertEqual(hosts?[2], "gamma", "Last element should be gamma")

        let data: [Int]? = toml.array("data")
        XCTAssertNotNil(data, "Should parse data array")
        XCTAssertEqual(data?.count, 3, "Array should have 3 elements")
    }

    func testParseInlineTables() throws {
        let tomlString = """
        name = { first = "Tom", last = "Preston-Werner" }
        point = { x = 1, y = 2 }
        """

        let toml = try Toml(withString: tomlString)

        let name = toml.table("name")
        XCTAssertNotNil(name, "Should parse inline table")
        XCTAssertEqual(name?.string("first"), "Tom", "Should parse first name")
        XCTAssertEqual(name?.string("last"), "Preston-Werner", "Should parse last name")

        let point = toml.table("point")
        XCTAssertNotNil(point, "Should parse inline table")
        XCTAssertEqual(point?.int("x"), 1, "Should parse x coordinate")
        XCTAssertEqual(point?.int("y"), 2, "Should parse y coordinate")
    }

    func testParseMultilineStrings() throws {
        let tomlString = """
        description = \"\"\"
        This is a multiline string.
        It can span multiple lines.
        \"\"\"
        """

        let toml = try Toml(withString: tomlString)

        let description = toml.string("description")
        XCTAssertNotNil(description, "Should parse multiline string")
        XCTAssertTrue(description!.contains("multiline string"), "Should contain multiline text")
        XCTAssertTrue(description!.contains("multiple lines"), "Should contain full text")
    }

    func testParseLiteralStrings() throws {
        let tomlString = """
        path = 'C:\\\\Users\\\\name'
        """

        let toml = try Toml(withString: tomlString)

        let path = toml.string("path")
        XCTAssertNotNil(path, "Should parse literal string")
    }

    func testParseDateTimes() throws {
        let tomlString = """
        date1 = 1979-05-27T07:32:00Z
        date2 = 1979-05-27T00:32:00-07:00
        """

        let toml = try Toml(withString: tomlString)

        let date1 = toml.date("date1")
        XCTAssertNotNil(date1, "Should parse datetime with Z timezone")

        let date2 = toml.date("date2")
        XCTAssertNotNil(date2, "Should parse datetime with offset timezone")
    }

    func testParseNumbers() throws {
        let tomlString = """
        integer = 42
        negative = -17
        float = 3.14
        negative_float = -0.01
        exponent = 5e+22
        """

        let toml = try Toml(withString: tomlString)

        XCTAssertEqual(toml.int("integer"), 42, "Should parse positive integer")
        XCTAssertEqual(toml.int("negative"), -17, "Should parse negative integer")

        let float = toml.double("float")
        XCTAssertNotNil(float, "Should parse float")
        XCTAssertEqual(float!, 3.14, accuracy: 0.001, "Should parse float value")

        let negFloat = toml.double("negative_float")
        XCTAssertNotNil(negFloat, "Should parse negative float")
        XCTAssertEqual(negFloat!, -0.01, accuracy: 0.001, "Should parse negative float value")

        let exp = toml.double("exponent")
        XCTAssertNotNil(exp, "Should parse exponent notation")
    }

    func testParseBooleans() throws {
        let tomlString = """
        enabled = true
        disabled = false
        """

        let toml = try Toml(withString: tomlString)

        XCTAssertEqual(toml.bool("enabled"), true, "Should parse true boolean")
        XCTAssertEqual(toml.bool("disabled"), false, "Should parse false boolean")
    }

    // MARK: - Error Handling Tests

    func testInvalidTomlThrows() {
        let invalidToml = """
        [invalid
        key = value
        """

        XCTAssertThrowsError(try Toml(withString: invalidToml), "Invalid TOML should throw error") { error in
            XCTAssertTrue(error is TomlError, "Should throw TomlError")
        }
    }

    func testMissingKeyReturnsNil() throws {
        let tomlString = """
        name = "test"
        """

        let toml = try Toml(withString: tomlString)

        XCTAssertNil(toml.string("nonexistent"), "Missing key should return nil")
        XCTAssertNil(toml.int("nonexistent"), "Missing key should return nil")
        XCTAssertNil(toml.bool("nonexistent"), "Missing key should return nil")
    }

    func testTypeMismatchReturnsNil() throws {
        let tomlString = """
        name = "test"
        count = 42
        enabled = true
        """

        let toml = try Toml(withString: tomlString)

        // Try to get string as int
        XCTAssertNil(toml.int("name"), "Type mismatch should return nil")

        // Try to get int as string
        XCTAssertNil(toml.string("count"), "Type mismatch should return nil")

        // Try to get bool as string
        XCTAssertNil(toml.string("enabled"), "Type mismatch should return nil")
    }

    // MARK: - Advanced TOML Features Tests

    func testParseComplexNestedStructure() throws {
        let tomlString = """
        [owner]
        name = "Stellar Development Foundation"

        [database]
        server = "192.168.1.1"
        ports = [8001, 8002, 8003]
        connection_max = 5000
        enabled = true

        [servers.alpha]
        ip = "10.0.0.1"
        dc = "eqdc10"

        [servers.beta]
        ip = "10.0.0.2"
        dc = "eqdc10"
        """

        let toml = try Toml(withString: tomlString)

        // Test owner table
        let owner = toml.table("owner")
        XCTAssertNotNil(owner, "Should parse owner table")
        XCTAssertEqual(owner?.string("name"), "Stellar Development Foundation", "Should parse owner name")

        // Test database table with mixed types
        let database = toml.table("database")
        XCTAssertNotNil(database, "Should parse database table")
        XCTAssertEqual(database?.string("server"), "192.168.1.1", "Should parse server")
        XCTAssertEqual(database?.int("connection_max"), 5000, "Should parse connection_max")
        XCTAssertEqual(database?.bool("enabled"), true, "Should parse enabled")

        let ports: [Int]? = database?.array("ports")
        XCTAssertNotNil(ports, "Should parse ports array")
        XCTAssertEqual(ports?.count, 3, "Ports array should have 3 elements")

        // Test nested servers tables
        let servers = toml.table("servers")
        XCTAssertNotNil(servers, "Should parse servers table")

        let alpha = servers?.table("alpha")
        XCTAssertNotNil(alpha, "Should parse alpha server")
        XCTAssertEqual(alpha?.string("ip"), "10.0.0.1", "Should parse alpha IP")

        let beta = servers?.table("beta")
        XCTAssertNotNil(beta, "Should parse beta server")
        XCTAssertEqual(beta?.string("ip"), "10.0.0.2", "Should parse beta IP")
    }

    func testParseEmptyToml() throws {
        let emptyToml = ""

        let toml = try Toml(withString: emptyToml)

        XCTAssertNotNil(toml, "Empty TOML should parse successfully")
        XCTAssertNil(toml.string("anything"), "Empty TOML should have no keys")
    }

    func testParseCommentsIgnored() throws {
        let tomlWithComments = """
        # This is a comment
        name = "test" # inline comment
        # Another comment
        count = 42
        """

        let toml = try Toml(withString: tomlWithComments)

        XCTAssertEqual(toml.string("name"), "test", "Should parse value with inline comment")
        XCTAssertEqual(toml.int("count"), 42, "Should parse value after comment lines")
    }

    func testParseEscapeSequences() throws {
        let tomlString = """
        basic = "I'm a string. \\"You can quote me\\". Name\\tJos\\u00E9\\nLocation\\tSF."
        """

        let toml = try Toml(withString: tomlString)

        let basic = toml.string("basic")
        XCTAssertNotNil(basic, "Should parse string with escape sequences")
        XCTAssertTrue(basic!.contains("\"You can quote me\""), "Should handle escaped quotes")
    }

    func testHasKeyMethod() throws {
        let tomlString = """
        [section]
        key = "value"
        """

        let toml = try Toml(withString: tomlString)

        XCTAssertTrue(toml.hasKey("section", "key"), "Should find existing key")
        XCTAssertFalse(toml.hasKey("section", "nonexistent"), "Should not find nonexistent key")
        XCTAssertTrue(toml.hasTable("section"), "Should find existing table")
        XCTAssertFalse(toml.hasTable("nonexistent"), "Should not find nonexistent table")
    }

    func testParseNumberVariations() throws {
        // This TOML parser doesn't support:
        // - Numbers with underscores (1_000_000)
        // - Hex/octal/binary integers (0xDEAD, 0o755, 0b1010)
        // - Special float values (inf, nan)
        // Test standard number formats only

        let tomlString = """
        large_number = 1000000
        decimal = 3.141592653
        """

        let toml = try Toml(withString: tomlString)

        XCTAssertEqual(toml.int("large_number"), 1000000, "Should parse large integer")

        let decimal = toml.double("decimal")
        XCTAssertNotNil(decimal, "Should parse decimal")
        XCTAssertEqual(decimal!, 3.141592653, accuracy: 0.000000001, "Should parse decimal value accurately")
    }

    func testParseEmptyArrays() throws {
        let tomlString = """
        empty_array = []
        """

        let toml = try Toml(withString: tomlString)

        let emptyArray: [String]? = toml.array("empty_array")
        XCTAssertNotNil(emptyArray, "Should parse empty array")
        XCTAssertEqual(emptyArray?.count, 0, "Empty array should have zero elements")

        for array in ["[]", "[ ]", "[\t]", "[\n]", "[\r\n]", "[ # nothing here\n]", "[\r\n # nothing here\r\n]"] {
            let followed = try Toml(withString: "a = \(array)\nb = 2\n[t]\nc = 3")
            XCTAssertEqual(followed.array("a"), [String](), "Should parse \(array.debugDescription)")
            XCTAssertEqual(followed.int("b"), 2, "Should parse the key after \(array.debugDescription)")
            XCTAssertEqual(followed.int("t", "c"), 3, "Should parse the table after \(array.debugDescription)")
            XCTAssertEqual(followed.keyNames.count, 3)
        }

        let numericTable = try Toml(withString: "a = []\n[1]\nb = 2")
        XCTAssertEqual(numericTable.array("a"), [Int](), "The table header should not become the array")
        XCTAssertEqual(numericTable.int("1", "b"), 2, "The key should belong to the table")
        XCTAssertNil(numericTable.int("b"), "The key should not belong to the root")

        let nested = try Toml(withString: "a = [[], [1], []]\nb = 2")
        XCTAssertEqual(nested.array("a"), [[], [1], []])
        XCTAssertEqual(nested.int("b"), 2)
    }

    func testParseArraysWithTrailingComma() throws {
        let toml = try Toml(withString: """
        numbers = [1, 2,]
        texts = [
            "x", # first
            # between the entries
            "y", # last

            # before the bracket
        ]
        nested = [[1,], [2, 3,],]
        tables = [
            { code = "A", tags = ["p", "q",] },
            { code = "B" },
        ]
        after = 4
        [t]
        inner = [true,]
        """)

        XCTAssertEqual(toml.array("numbers"), [1, 2])
        XCTAssertEqual(toml.array("texts"), ["x", "y"])
        XCTAssertEqual(toml.array("nested"), [[1], [2, 3]])
        let tables: [Toml] = try XCTUnwrap(toml.array("tables"))
        XCTAssertEqual(tables.map { $0.string("code") }, ["A", "B"])
        XCTAssertEqual(tables.first?.array("tags"), ["p", "q"])
        XCTAssertEqual(toml.int("after"), 4)
        XCTAssertEqual(toml.array("t", "inner"), [true])

        let table = try Toml(withString: "a = [1,]\n[t]\nb = 2")
        XCTAssertEqual(table.array("a"), [1])
        XCTAssertEqual(table.int("t", "b"), 2)

        XCTAssertEqual(try Toml(withString: "a = [1,]").array("a"), [1], "Should parse at the end of the file")
    }

    func testParseArraysWithWindowsLineEndings() throws {
        let toml = try Toml(withString: [
            "texts = [",
            "  \"x\", # first",
            "  #",
            "",
            "  \"y\"",
            "]",
            "nested = [",
            "  [",
            "    1",
            "  ],",
            "  [ 2,",
            "    3,",
            "  ],",
            "]",
            "tables = [",
            "  { code = \"A\" },",
            "  { code = \"B\" }",
            "]",
            "after = 4",
            "last = [",
            "  5",
            "]",
            "[t]",
            "inner = [",
            "  6",
            "]"
        ].joined(separator: "\r\n"))

        XCTAssertEqual(toml.array("texts"), ["x", "y"])
        XCTAssertEqual(toml.array("nested"), [[1], [2, 3]])
        let tables: [Toml] = try XCTUnwrap(toml.array("tables"))
        XCTAssertEqual(tables.map { $0.string("code") }, ["A", "B"])
        XCTAssertEqual(toml.int("after"), 4)
        XCTAssertEqual(toml.array("last"), [5])
        XCTAssertEqual(toml.array("t", "inner"), [6])
    }

    func testParseMultilineStringsWithWindowsLineEndings() throws {
        let toml = try Toml(withString: [
            "basic = \"\"\"",
            "one",
            "a \"quoted\" two\"\"\"",
            "literal = '''",
            "three",
            "a 'quoted' four'''",
            "continued = \"\"\"five \\",
            "",
            "    six\"\"\"",
            "after = 7",
            "[t]",
            "inner = 8"
        ].joined(separator: "\r\n"))

        XCTAssertEqual(toml.string("basic"), "one\r\na \"quoted\" two")
        XCTAssertEqual(toml.string("literal"), "three\r\na 'quoted' four")
        XCTAssertEqual(toml.string("continued"), "five six")
        XCTAssertEqual(toml.int("after"), 7)
        XCTAssertEqual(toml.int("t", "inner"), 8)

        for text in ["\"\"\"x\ry\"\"\"", "'''x\ry'''"] {
            assertSyntaxError("a = \(text)\nb = 2")
        }
    }

    func testParseCharactersAboveBasicMultilingualPlane() throws {
        let emoji = "\u{1F680}"
        // Seven code points joined to one visible character.
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}"

        let toml = try Toml(withString: """
        basic = "to the moon \(emoji)"
        literal = '\(emoji) launch'
        multiline = \"""
        \(emoji)
        \(family)\"""
        multilineLiteral = '''
        \(family)
        \(emoji)'''
        "\(emoji) basic" = 1
        '\(emoji) literal' = 2
        after = 3
        list = ["\(emoji)", '\(family)', "x"]
        [t."\(emoji)"]
        inner = 4
        last = "\(emoji)\(emoji)\(family) end"
        """)

        XCTAssertEqual(toml.string("basic"), "to the moon \(emoji)")
        XCTAssertEqual(toml.string("literal"), "\(emoji) launch")
        XCTAssertEqual(toml.string("multiline"), "\(emoji)\n\(family)")
        XCTAssertEqual(toml.string("multilineLiteral"), "\(family)\n\(emoji)")
        XCTAssertEqual(toml.array("list"), [emoji, family, "x"])
        XCTAssertEqual(toml.int("\(emoji) basic"), 1)
        XCTAssertEqual(toml.int("\(emoji) literal"), 2)
        XCTAssertEqual(toml.int("after"), 3)
        XCTAssertEqual(toml.int("t", emoji, "inner"), 4)
        XCTAssertEqual(toml.string("t", emoji, "last"), "\(emoji)\(emoji)\(family) end")
        XCTAssertEqual(toml.keyNames.count, 10)
    }

    func testDescriptionQuotesKeyAboveBasicMultilingualPlane() throws {
        let toml = try Toml(withString: "\"\\U0001F680\" = 1")

        XCTAssertEqual(toml.description, "\"\u{1F680}\" = 1")
        XCTAssertEqual(try Toml(withString: toml.description).int("\u{1F680}"), 1, "The output should parse again")
    }

    /// Compares code points, because `String` equality ignores a difference in composition.
    func testParseCombiningMarks() throws {
        let accent = "\u{0301}"
        let decomposed = String(repeating: "e\(accent)", count: 5)

        let toml = try Toml(withString: """
        basic = "\(accent)x"
        literal = '\(accent)x'
        multiline = \"""\(accent)x\"""
        list = ["\(accent)x", "y"]
        "\(accent)k" = 1
        last = "\(decomposed)"
        """)

        let marked = Array("\(accent)x".unicodeScalars)
        XCTAssertEqual(toml.string("basic").map { Array($0.unicodeScalars) }, marked)
        XCTAssertEqual(toml.string("literal").map { Array($0.unicodeScalars) }, marked)
        XCTAssertEqual(toml.string("multiline").map { Array($0.unicodeScalars) }, marked)
        let list: [String] = try XCTUnwrap(toml.array("list"))
        XCTAssertEqual(list.map { Array($0.unicodeScalars) }, [marked, ["y"]])
        XCTAssertEqual(toml.int("\(accent)k"), 1)
        XCTAssertEqual(toml.string("last").map { Array($0.unicodeScalars) }, Array(decomposed.unicodeScalars))
    }

    func testMalformedArraysThrow() {
        let malformedArrays = [
            "[,]", "[,\"x\"]", "[\"x\",,\"y\"]", "[\"x\",,]", "[\"x\" \"y\"]", "[[1] [2]]", "[[,]]", "[1,\r2]",
            "[", "[1", "[1,", "[[1]", "[\"x\", # open", "[{ x = 1 }"
        ]

        for array in malformedArrays {
            for document in ["a = \(array)", "a = \(array)\n", "a = \(array)\nb = 2", "a = \(array)\r\n[t]\r\nb = 2"] {
                assertSyntaxError(document)
            }
        }
    }

    func testLineBreaksInSingleLineStrings() throws {
        let escaped = try Toml(withString: "a = \"x\\r\\ny\"\r\nb = 2")
        XCTAssertEqual(escaped.string("a"), "x\r\ny", "Should keep the escaped line break")
        XCTAssertEqual(escaped.int("b"), 2)

        for lineBreak in ["\n", "\r\n"] {
            for text in ["\"x\(lineBreak)y\"", "'x\(lineBreak)y'", "[\"x\(lineBreak)y\"]"] {
                for document in ["a = \(text)", "a = \(text)\nb = 2"] {
                    assertSyntaxError(document)
                }
            }
        }
    }

    func testParseNestedInlineTables() throws {
        let toml = try Toml(withString: """
        a = {b = {c = 1}, d = 2}
        e = {f = {g = {h = "x"}}}
        i = [{j = {k = 1}, l = 2}, {m = [{n = {o = 3}}]}]
        after = 4
        [t]
        p = {q = {r = 5}}
        s = 6
        [[CURRENCIES]]
        u = {v = {w = 7}, x = 8}
        y = 9
        [[CURRENCIES]]
        y = 10
        """)

        XCTAssertEqual(toml.int("a", "b", "c"), 1)
        XCTAssertEqual(toml.int("a", "d"), 2)
        XCTAssertEqual(toml.string("e", "f", "g", "h"), "x")
        let list: [Toml] = try XCTUnwrap(toml.array("i"))
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list.first?.int("j", "k"), 1)
        XCTAssertEqual(list.first?.int("l"), 2)
        let inner: [Toml] = try XCTUnwrap(list.last?.array("m"))
        XCTAssertEqual(inner.map { $0.int("n", "o") }, [3])
        XCTAssertEqual(toml.int("after"), 4)
        XCTAssertEqual(toml.int("t", "p", "q", "r"), 5)
        XCTAssertEqual(toml.int("t", "s"), 6)
        let currencies: [Toml] = try XCTUnwrap(toml.array("CURRENCIES"))
        XCTAssertEqual(currencies.first?.int("u", "v", "w"), 7)
        XCTAssertEqual(currencies.first?.int("u", "x"), 8)
        XCTAssertEqual(currencies.map { $0.int("y") }, [9, 10])
        XCTAssertEqual(toml.keyNames.count, 8)
    }

    func testIntegerRange() throws {
        let toml = try Toml(withString: "max = 9223372036854775807\nmin = -9223372036854775808")
        XCTAssertEqual(toml.int("max"), Int.max)
        XCTAssertEqual(toml.int("min"), Int.min)

        assertSyntaxError("a = 9223372036854775808")
        assertSyntaxError("a = -9223372036854775809")
    }

    func testTableArrayAfterOtherValueThrows() {
        for value in ["a = 1", "a = []", "a = [1]", "a = {b = 1}", "[a]", "[a.b]"] {
            assertRefused("\(value)\n[[a]]", isExpected: { if case .DuplicateKey = $0 { return true } else { return false } })
        }
    }

    func testMalformedUnicodeEscapesThrow() throws {
        for escape in ["\\u-001", "\\u+001", "\\u 001", "\\u0x12", "\\u12G4", "\\U-0000001"] {
            assertRefused("a = \"\(escape)\"", isExpected: { if case .InvalidEscapeSequence = $0 { return true } else { return false } })
        }

        let accented = try Toml(withString: "a = \"\\u0065\u{0301}\"")
        XCTAssertEqual(accented.string("a").map { Array($0.unicodeScalars) }, ["e", "\u{0301}"], "Should keep the mark after the escape")
    }

    func testParseKeysWithLineSeparators() throws {
        let toml = try Toml(withString: "\"a\u{2028}b\" = 1\n'c\u{2028}d' = 2\n\"\u{2029}\" = 3\n'\u{0085}' = 4")

        XCTAssertEqual(toml.int("a\u{2028}b"), 1)
        XCTAssertEqual(toml.int("c\u{2028}d"), 2)
        XCTAssertEqual(toml.int("\u{2029}"), 3)
        XCTAssertEqual(toml.int("\u{0085}"), 4)
    }

    func testMalformedTableHeadersThrow() {
        for header in ["[]", "[", "[[]]", "[\"\"]", "[.]", "[b]]"] {
            assertSyntaxError("[[a]]\n\(header)")
            assertSyntaxError(header)
        }
        assertSyntaxError("[a]]\nb = 1\n[c]\nd = 2")

        for name in [".a", "a..b", "a."] {
            assertSyntaxError("[\(name)]\nc = 1")
            assertSyntaxError("[[\(name)]]\nc = 1")
        }
        let deeperByEmptyParts = (0..<70).map { "[[" + String(repeating: ".", count: 2 * $0) + "a.a]]" }
        assertSyntaxError("[[a]]\n" + deeperByEmptyParts.joined(separator: "\n"))
    }

    func testNestingLimit() throws {
        let limit = 64

        func arrays(_ depth: Int) -> String {
            return "a = " + String(repeating: "[", count: depth) + String(repeating: "]", count: depth)
        }
        var array: [Any] = try XCTUnwrap(try Toml(withString: arrays(limit)).array("a"))
        for _ in 1..<limit {
            array = try XCTUnwrap(array.first as? [Any])
        }
        XCTAssertTrue(array.isEmpty)
        assertSyntaxError(arrays(limit + 1))

        func inlineTables(_ depth: Int) -> String {
            return "a = " + String(repeating: "{a = ", count: depth) + "1" + String(repeating: "}", count: depth)
        }
        XCTAssertEqual(try Toml(withString: inlineTables(limit)).int(Array(repeating: "a", count: limit + 1)), 1)
        assertSyntaxError(inlineTables(limit + 1))

        let mixed = "a = " + String(repeating: "[{a = ", count: limit / 2) + "1" + String(repeating: "}]", count: limit / 2)
        XCTAssertNoThrow(try Toml(withString: mixed))
        assertSyntaxError(mixed.replacingOccurrences(of: "1", with: "[]"))
        XCTAssertNoThrow(try Toml(withString: "a = [" + String(repeating: "[],{},", count: limit) + "]"), "Closed values should not count")

        func name(_ parts: Int) -> String {
            return Array(repeating: "a", count: parts).joined(separator: ".")
        }
        let table = try Toml(withString: "[\(name(limit))]\nb = \"x\"\n[c]\nd = \(Array(repeating: "y", count: limit + 1))")
        XCTAssertEqual(table.string(Array(repeating: "a", count: limit) + ["b"]), "x")
        XCTAssertEqual(table.array("c", "d"), Array(repeating: "y", count: limit + 1))
        let tableArray = try Toml(withString: "[[\(name(limit))]]\nb = \"x\"")
        let tableArrayEntries: [Toml] = try XCTUnwrap(tableArray.array(Array(repeating: "a", count: limit)))
        XCTAssertEqual(tableArrayEntries.map { $0.string("b") }, ["x"])
        assertSyntaxError("[\(name(limit + 1))]")
        assertSyntaxError("[[\(name(limit + 1))]]")

        func quotedName(_ parts: Int) -> String {
            return Array(repeating: "\"a b\"", count: parts).joined(separator: ".")
        }
        let quotedTable = try Toml(withString: "[\(quotedName(limit))]\nb = 1")
        XCTAssertEqual(quotedTable.int(Array(repeating: "a b", count: limit) + ["b"]), 1)
        assertSyntaxError("[\(quotedName(limit + 1))]")

        func tableArrays(_ depth: Int) -> String {
            return (1...depth).map { "[[\(name($0))]]" }.joined(separator: "\n") + "\nb = 1"
        }
        var toml = try Toml(withString: tableArrays(limit))
        for _ in 1...limit {
            let entries: [Toml] = try XCTUnwrap(toml.array("a"))
            toml = try XCTUnwrap(entries.first)
        }
        XCTAssertEqual(toml.int("b"), 1)
        assertSyntaxError(tableArrays(limit + 1))
    }

    func testParseInConcurrentTasks() async throws {
        let document = "a = {b = {c = 1}}\nlist = [\"x\",]\n'k' = 1979-05-27T07:32:00Z\n[[t]]\ntext = \"\"\"y\"\"\""

        try await withThrowingTaskGroup(of: (Int?, [String]?, String?).self) { group in
            for _ in 0..<50 {
                group.addTask {
                    let toml = try Toml(withString: document)
                    let entries: [Toml]? = toml.array("t")
                    return (toml.int("a", "b", "c"), toml.array("list"), entries?.first?.string("text"))
                }
            }
            for try await (number, list, text) in group {
                XCTAssertEqual(number, 1)
                XCTAssertEqual(list, ["x"])
                XCTAssertEqual(text, "y")
            }
        }
    }

    func testStellarTomlWithNestedInlineTable() throws {
        let stellarToml = try StellarToml(fromString: """
        [DOCUMENTATION]
        ORG_NAME = "Org"
        [[CURRENCIES]]
        code = "A"
        extra = {links = {web = "x"}, rank = 1}
        display_decimals = 2
        [[CURRENCIES]]
        code = "B"
        """)

        XCTAssertEqual(stellarToml.issuerDocumentation.orgName, "Org")
        XCTAssertEqual(stellarToml.currenciesDocumentation.map(\.code), ["A", "B"])
        XCTAssertEqual(stellarToml.currenciesDocumentation.first?.displayDecimals, 2)
    }

    func testStellarTomlRefusesInvalidDocuments() {
        let documents = [
            "a = 9223372036854775808", "a = 1\n[[a]]", "a = " + String(repeating: "[", count: 65) + String(repeating: "]", count: 65),
            "a = \"\\u-001\"", "[[a]]\n[]", "[" + String(repeating: "a.", count: 64) + "a]"
        ]

        for document in documents {
            XCTAssertThrowsError(try StellarToml(fromString: document + "\n[DOCUMENTATION]"), "Should refuse \(document)") { error in
                guard case TomlFileError.invalidToml = error else {
                    return XCTFail("Expected invalidToml for \(document), got \(error)")
                }
            }
        }
    }

    func testStellarTomlWithEveryArrayAndTextForm() throws {
        let stellarToml = try StellarToml(fromString: [
            "ACCOUNTS = [",
            "  \"GD5DJQDDBKGAYNEAXU562HYGOOSYAEOO6AS53PZXBOZGCP5M2OPGMZV3\", # distribution",
            "  \"GAENZLGHJGJRCMX5VCHOLHQXU3EMCU5XWDNU4BGGJFNLI2EL354IVBK7\",",
            "]",
            "PRINCIPALS = [ ]",
            "SIGNING_KEY = \"GBBHQ7H4V6RRORKYLHTCAWP6MOHNORRFJSDPXDFYDGJB2LPZUFPXUEW3\"",
            "[DOCUMENTATION]",
            "ORG_NAME = \"Moon \u{1F680} Org\"",
            "ORG_URL = \"https://example.com\"",
            "[[CURRENCIES]]",
            "code = \"MOON\"",
            "desc = \"To the moon \u{1F680}\"",
            "collateral_addresses = [",
            "  \"first\",",
            "  \"second\"",
            "]",
            "display_decimals = 2",
            "[[CURRENCIES]]",
            "code = \"SUN\""
        ].joined(separator: "\r\n"))

        XCTAssertEqual(stellarToml.accountInformation.accounts, [
            "GD5DJQDDBKGAYNEAXU562HYGOOSYAEOO6AS53PZXBOZGCP5M2OPGMZV3",
            "GAENZLGHJGJRCMX5VCHOLHQXU3EMCU5XWDNU4BGGJFNLI2EL354IVBK7"
        ])
        XCTAssertTrue(stellarToml.pointsOfContact.isEmpty)
        XCTAssertEqual(stellarToml.accountInformation.signingKey, "GBBHQ7H4V6RRORKYLHTCAWP6MOHNORRFJSDPXDFYDGJB2LPZUFPXUEW3")
        XCTAssertEqual(stellarToml.issuerDocumentation.orgName, "Moon \u{1F680} Org")
        XCTAssertEqual(stellarToml.issuerDocumentation.orgURL, "https://example.com")
        XCTAssertEqual(stellarToml.currenciesDocumentation.map(\.code), ["MOON", "SUN"])
        let currency = try XCTUnwrap(stellarToml.currenciesDocumentation.first)
        XCTAssertEqual(currency.desc, "To the moon \u{1F680}")
        XCTAssertEqual(currency.collateralAddresses, ["first", "second"])
        XCTAssertEqual(currency.displayDecimals, 2)
    }

    func testParseMixedArrayThrows() {
        let mixedArrayToml = """
        mixed = [1, "two", 3.0]
        """

        XCTAssertThrowsError(try Toml(withString: mixedArrayToml), "Mixed type array should throw error") { error in
            if let tomlError = error as? TomlError {
                if case .MixedArrayType = tomlError {
                    // Expected error
                } else {
                    XCTFail("Expected MixedArrayType error, got \(tomlError)")
                }
            }
        }
    }

    func testParseDuplicateKeyThrows() {
        let duplicateKeyToml = """
        name = "first"
        name = "second"
        """

        XCTAssertThrowsError(try Toml(withString: duplicateKeyToml), "Duplicate key should throw error") { error in
            if let tomlError = error as? TomlError {
                if case .DuplicateKey = tomlError {
                    // Expected error
                } else {
                    XCTFail("Expected DuplicateKey error, got \(tomlError)")
                }
            }
        }
    }

    func testParseFromFile() throws {
        // Create temporary TOML file
        let tomlContent = """
        title = "Test File"
        count = 123
        """

        let tempDir = FileManager.default.temporaryDirectory
        let tempFile = tempDir.appendingPathComponent("test_\(UUID().uuidString).toml")

        try tomlContent.write(to: tempFile, atomically: true, encoding: .utf8)

        // Test parsing from file
        let toml = try Toml(contentsOfFile: tempFile.path)

        XCTAssertEqual(toml.string("title"), "Test File", "Should parse from file")
        XCTAssertEqual(toml.int("count"), 123, "Should parse integer from file")

        // Cleanup
        try? FileManager.default.removeItem(at: tempFile)
    }

    func testTomlDescription() throws {
        let tomlString = """
        name = "test"
        count = 42
        """

        let toml = try Toml(withString: tomlString)

        let description = toml.description
        XCTAssertNotNil(description, "Should generate description")
        XCTAssertFalse(description.isEmpty, "Description should not be empty")
    }
}
