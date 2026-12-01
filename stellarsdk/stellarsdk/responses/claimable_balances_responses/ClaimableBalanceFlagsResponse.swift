//
//  ClaimableBalanceFlagsResponse.swift
//  stellarsdk
//
//  Copyright © 2026 Soneso. All rights reserved.
//

import Foundation

/// Flags Horizon sends with a claimable balance.
public struct ClaimableBalanceFlagsResponse: Decodable, Sendable {
    /// Whether the issuer may claw back the balance, sent by Horizon in the balance's flags object.
    public let clawbackEnabled:Bool

    private enum CodingKeys: String, CodingKey {
        case clawbackEnabled = "clawback_enabled"
    }

    /// Decodes the flags supplied by Horizon.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        clawbackEnabled = try values.decode(Bool.self, forKey: .clawbackEnabled)
    }
}
