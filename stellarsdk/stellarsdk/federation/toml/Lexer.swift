/*
 * Copyright 2016-2018 JD Fergason
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *     http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

import Foundation

/// The most lists and inline tables that may be open at once, and the most parts of a table header.
///
/// The parser calls itself once per level, and the stack of a thread that runs a `Task` has only
/// 512 KB.
private let maxNestingDepth = 64

/// Follows the tokens of a document and refuses it when it nests deeper than `maxNestingDepth`, or
/// when a table header has an empty part.
///
/// The parser takes one name and one separator off a header per level, so an empty part would let a
/// header go deeper than the number of its names.
private struct StructureCheck {
    private var openValues = 0
    /// The parts of the table header that is being read, nil outside of a header.
    private var headerParts: Int?
    private var headerNeedsName = false

    mutating func check(_ token: Token) throws {
        switch token {
            case .ArrayBegin, .InlineTableBegin:
                openValues += 1
                if openValues > maxNestingDepth {
                    throw TomlError.SyntaxError("More than \(maxNestingDepth) nested arrays and inline tables")
                }
            case .ArrayEnd, .InlineTableEnd:
                openValues -= 1
            case .TableBegin, .TableArrayBegin:
                headerParts = 0
                headerNeedsName = true
            case .TableSep:
                try checkPartHasName()
                headerNeedsName = true
            case .TableEnd, .TableArrayEnd:
                try checkPartHasName()
                headerParts = nil
            case .Identifier:
                guard let parts = headerParts else { return }
                if parts == maxNestingDepth {
                    throw TomlError.SyntaxError("More than \(maxNestingDepth) parts in a table name")
                }
                headerParts = parts + 1
                headerNeedsName = false
            default:
                break
        }
    }

    private func checkPartHasName() throws {
        if headerNeedsName {
            throw TomlError.SyntaxError("A table name must not have an empty part")
        }
    }
}

/**
    Convert an input string of TOML to a stream of tokens
*/
class Lexer {
    let input: String
    var grammar: [String: [Evaluator]]

    init(input: String, grammar: [String: [Evaluator]]) {
        self.input = input
        self.grammar = grammar
    }

    func tokenize() throws -> [Token] {
        var tokens = [Token]()
        var content = input
        var stack = [String]()
        var structureCheck = StructureCheck()

        stack.append("root")

        while content.count > 0 {
            var matched = false

            // check content against evaluators to produce tokens
            for evaluator in grammar[stack.last!]! {
                if let e = try evaluator.evaluate(content) {
                    if let t = e.token {
                        try structureCheck.check(t)
                        tokens.append(t)
                    }

                    // should we pop the stack?
                    if evaluator.pop {
                        stack.removeLast()
                    }

                    // should we push onto the stack?
                    if let pushItmes = evaluator.push {
                        stack = stack + pushItmes
                    }
                    
                    content = String(content[e.index...])
                    matched = true
                    break
                }
            }

            if !matched {
                throw TomlError.SyntaxError(content)
            }
        }
        return tokens
    }
    
}
