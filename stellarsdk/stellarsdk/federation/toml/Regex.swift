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

private let expressionsLock = NSLock()
nonisolated(unsafe) private var expressions = [String: NSRegularExpression]()

/// Thread-safe access to the compiled expressions, which all documents share.
private func cachedExpression(_ regex: String, options: NSRegularExpression.Options) -> NSRegularExpression {
    expressionsLock.lock()
    defer { expressionsLock.unlock() }

    if let expression = expressions[regex] {
        return expression
    }

    let expression = try! NSRegularExpression(pattern: "^\(regex)", options: options)
    expressions[regex] = expression
    return expression
}

extension String {
    func match(_ regex: String, options: NSRegularExpression.Options = []) -> String? {
        let range = cachedExpression(regex, options: options).rangeOfFirstMatch(in: self, options: [],
            range: NSMakeRange(0, self.utf16.count))
        if range.location != NSNotFound {
            return NSString(string: self).substring(with: range)
        }
        return nil
    }
}
