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

enum Token {
    case Identifier(String)
    case Key(String)
    case IntegerNumber(Int)
    case DoubleNumber(Double)
    case Boolean(Bool)
    case DateTime(Date)
    case ArrayBegin
    case ArrayEnd
    case TableArrayBegin
    case TableArrayEnd
    case InlineTableBegin
    case InlineTableEnd
    case TableBegin
    case TableSep
    case TableEnd
    case Comment(String)

    var value : Any? {
        switch self {
        case .Identifier(let val):
            return val
        case .Key(let val):
            return val
        case .IntegerNumber(let val):
            return val
        case .DoubleNumber(let val):
            return val
        case .Boolean(let val):
            return val
        case .DateTime(let val):
            return val
        case .Comment(let val):
            return val
        default:
            return nil
        }
    }
}

typealias TokenGenerator = (String) throws -> Token?
