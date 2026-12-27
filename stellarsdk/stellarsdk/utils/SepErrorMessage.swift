//
//  SepErrorMessage.swift
//  stellarsdk
//
//  Copyright © Soneso. All rights reserved.
//

import Foundation

/// Reads the error answer of a SEP server.
internal enum SepErrorMessage {

    /// The text of the `error` field when `body` is a JSON object with such a text, `body` itself otherwise.
    static func text(ofBody body: String) -> String {
        guard let json = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
              let error = json["error"] as? String else {
            return body
        }
        return error
    }
}
