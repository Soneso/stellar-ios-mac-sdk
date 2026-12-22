"""Backtick-escaped names in the generated API reference."""

import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import generate_api_reference as gen  # noqa: E402


def members(body: str, kind: str = "struct") -> gen.MemberInfo:
    return gen.extract_type_members(body, "T", kind, "public")


class BacktickNameTest(unittest.TestCase):

    def test_property(self):
        info = members("public let `func`: String\npublic var auth: [String]")
        self.assertEqual(info.properties, ["var `func`: String", "var auth: [String]"])

    def test_static_constant(self):
        info = members("public static let `default`: T = T()")
        self.assertEqual(info.constants, ["static let `default`: T"])

    def test_method(self):
        info = members("public func `repeat`(count: Int) -> Int { count }")
        self.assertEqual(info.methods, ["func `repeat`(count: Int) -> Int"])

    def test_typealias(self):
        info = members("public typealias `Type` = Int")
        self.assertEqual(info.typealiases, ["typealias `Type` = Int"])

    def test_nested_type(self):
        info = members("public struct `Protocol` {}")
        self.assertEqual(info.nested_types, ["struct `Protocol`"])

    def test_top_level_type(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "T.swift"
            path.write_text("public struct `Self` {\n    public let id: Int\n}\n", encoding="utf-8")
            [info] = gen.parse_swift_file(path)
        self.assertEqual(info.name, "`Self`")
        self.assertEqual(info.properties, ["var id: Int"])

    def test_enum_case(self):
        info = members("case `public`\ncase testnet", kind="enum")
        self.assertEqual(info.cases, ["case `public`", "case testnet"])

    def test_internal_member_named_after_access_keyword(self):
        info = members("let `public`: Bool = true\nfunc `open`() {}")
        self.assertEqual(info.properties, [])
        self.assertEqual(info.methods, [])

    def test_public_member_named_after_nonpublic_keyword(self):
        info = members("public let `private`: Int")
        self.assertEqual(info.properties, ["var `private`: Int"])

    def test_modifier_before_public(self):
        modifiers = (
            "static", "class", "final", "override", "lazy", "weak", "unowned", "unowned(unsafe)",
            "convenience", "required", "mutating", "nonmutating", "indirect", "dynamic",
            "optional", "prefix", "postfix", "infix", "nonisolated", "nonisolated(unsafe)",
            "isolated", "borrowing", "consuming", "distributed",
        )
        for modifier in modifiers:
            with self.subTest(modifier=modifier):
                self.assertTrue(gen.member_is_public(f"{modifier} public func f()", "struct", "public"))

    def test_parameter(self):
        info = members("public init(`protocol`: UInt32, preRelease: UInt32) {}")
        self.assertEqual(info.initializers, ["init(`protocol`: UInt32, preRelease: UInt32)"])


if __name__ == "__main__":
    unittest.main()
