//
//  OZCancellation.swift
//  stellarsdk
//
//  Copyright (c) 2026 Soneso. All rights reserved.
//

import Foundation

/// Ends a cancelled caller's work as `CancellationError`, including SDK error paths.
internal func endingCancelledCallAsCancellation<T: Sendable>(
    _ body: @Sendable () async throws -> T
) async throws -> T {
    try Task.checkCancellation()
    // Shared helpers can turn a cancelled request into their own error or a normal return.
    do {
        let result = try await body()
        try Task.checkCancellation()
        return result
    } catch {
        try Task.checkCancellation()
        throw error
    }
}
