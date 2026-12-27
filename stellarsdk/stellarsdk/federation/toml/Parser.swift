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

// MARK: Parse

class Parser {
    var keyPath: [String] = []
    var currentKey = "."
    var declaredTables = Set<String>()
    var toml: Toml = Toml()

    // MARK: Initializers

    convenience init(toml: Toml) {
        self.init()
        self.toml = toml
    }

    // MARK: Parsing

    public func parse(string: String) throws {
        // Convert input into tokens
        let lexer = Lexer(input: string, grammar: Grammar().grammar)
        let tokens = try lexer.tokenize()
        try parse(tokens: tokens)
    }

    /**
        Parse a TOML token stream construct a dictionary.

        - Parameter tokens: Token stream describing a TOML data structure
    */
    private func parse(tokens: [Token]) throws {
        // Convert tokens to values in the Toml
        var myTokens = tokens

        while !myTokens.isEmpty {
            let token = myTokens.remove(at: 0)
            switch token {
                case .Key(let val):
                    currentKey = val
                case .TableBegin:
                    try setTable(tokens: &myTokens)
                case .ArrayBegin:
                    try setArray(tokens: &myTokens)
                case .TableArrayBegin:
                    try setTableArray(tokens: &myTokens)
                case .InlineTableBegin:
                    try setInlineTable(tokens: &myTokens)
                default:
                    // The functions above take the tokens up to the end of what they read,
                    // so only a value remains.
                    try setValue(currToken: token)
            }
        }
    }

    /**
        Given a TOML token stream construct an array.

        - Parameter tokens: Token stream describing array

        - Throws: `TomlError.SyntaxError` if the closing bracket is missing

        - Returns: Array populated with values from token stream
    */
    private func parse(tokens: inout [Token]) throws -> [Any] {
        var array: [Any] = [Any]()

        while !tokens.isEmpty {
            let token = tokens.remove(at: 0)
            switch token {
                case .Identifier(let val):
                    array.append(val)
                case .IntegerNumber(let val):
                    array.append(val)
                case .DoubleNumber(let val):
                    array.append(val)
                case .Boolean(let val):
                    array.append(val)
                case .DateTime(let val):
                    array.append(val)
                case .InlineTableBegin:
                    array.append(try processInlineTable(tokens: &tokens))
                case .ArrayBegin:
                    var wrap = ArrayWrapper(array: array)
                    try checkAndSetArray(check: parse(tokens: &tokens), key: [""], out: &wrap)
                    array = wrap.array
                default:
                    return array
            }
        }

        throw TomlError.SyntaxError("Array must contain a closing bracket")
    }

    private func processInlineTable(tokens: inout [Token]) throws -> Toml {
        let tableTokens = extractTableTokens(tokens: &tokens, inline: true)
        let tableParser = Parser()
        try tableParser.parse(tokens: tableTokens)
        return tableParser.toml
    }

    /**
        Given a value token set its value in the `table`

        - Parameter currToken: A value token that is currently being parsed
    */
    private func setValue(currToken: Token) throws {
        var key = keyPath
        key.append(currentKey)

        if toml.hasKey(key: key) {
            throw TomlError.DuplicateKey(String(describing: key))
        }

        toml.set(value: currToken.value as Any, for: key)
    }

    /**
        Given a table extract all associated tokens from the stream and create
        a new dictionary.

        - Parameter tokens: The tokens after the `Token.TableBegin`
    */
    private func setTable(tokens: inout [Token]) throws {
        var tableExists = false
        // clear out the keyPath
        keyPath.removeAll()

        while !tokens.isEmpty {
            let subToken = tokens.remove(at: 0)
            if case .TableEnd = subToken {
                if keyPath.count < 1 {
                    throw TomlError.SyntaxError("Table name must not be blank")
                }

                let keyPathStr = String(describing: keyPath)
                if toml.hasKey(key: keyPath, includeTables: false) || declaredTables.contains(keyPathStr) {
                    throw TomlError.DuplicateKey(String(describing: keyPath))
                }

                declaredTables.insert(keyPathStr)
                let tableTokens = extractTableTokens(tokens: &tokens)
                try parse(tokens: tableTokens)
                tableExists = true
                break
            } else if case .Identifier(let val) = subToken {
                keyPath.append(val)
                toml.setTable(key: keyPath)
            }
        }

        if !tableExists {
            throw TomlError.SyntaxError("Table must contain at least a closing bracket")
        }
    }

    private func setTableArray(tokens: inout [Token]) throws {
        // clear out the keyPath
        keyPath.removeAll()

        tableLoop: while !tokens.isEmpty {
            let subToken = tokens.remove(at: 0)
            if case .TableArrayEnd = subToken {
                if keyPath.count < 1 {
                    throw TomlError.SyntaxError("Table array name must not be blank")
                }

                let tableTokens = getTableTokens(keyPath: keyPath, tokens: &tokens)

                if toml.hasKey(key: keyPath) {
                    // An array of tables made by headers has at least one entry.
                    guard var arr: [Toml] = toml.array(keyPath), !arr.isEmpty else {
                        throw TomlError.DuplicateKey(String(describing: keyPath))
                    }
                    let tableParser = Parser()
                    try tableParser.parse(tokens: tableTokens)
                    arr.append(tableParser.toml)
                    toml.set(value: arr, for: keyPath)
                } else {
                    let tableParser = Parser()
                    try tableParser.parse(tokens: tableTokens)
                    toml.set(value: [tableParser.toml], for: keyPath)
                }
                break tableLoop
            } else if case .Identifier(let val) = subToken {
                keyPath.append(val)
            }
        }
    }

    /**
        Given an inline table extract all associated tokens from the stream
        and create a new dictionary.

        - Parameter tokens: The tokens after the `Token.InlineTableBegin`
    */
    private func setInlineTable(tokens: inout [Token]) throws {
        keyPath.append(currentKey)

        let tableTokens = extractTableTokens(tokens: &tokens, inline: true)
        try parse(tokens: tableTokens)

        toml.setTable(key: keyPath)

        // This was an inline table so remove from keyPath
        keyPath.removeLast()
    }

    /**
        Given an array save it to the parent table

        - Parameter tokens: The tokens after the `Token.ArrayBegin`
    */
    private func setArray(tokens: inout [Token]) throws {
        let arr: [Any] = try parse(tokens: &tokens)

        var myKeyPath = keyPath
        myKeyPath.append(currentKey)

        // allow empty arrays
        if arr.isEmpty {
            toml.set(value: arr, for: myKeyPath)
            return
        }

        try checkAndSetArray(check: arr, key: myKeyPath, out: &toml)
    }
}
