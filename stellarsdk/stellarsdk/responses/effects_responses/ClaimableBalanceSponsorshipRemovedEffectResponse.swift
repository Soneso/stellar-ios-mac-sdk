//
//  ClaimableBalanceSponsorshipRemovedEffectResponse.swift
//  stellarsdk
//
//  Created by Christian Rogobete on 04.10.20.
//  Copyright © 2020 Soneso. All rights reserved.
//

import Foundation

/// Represents a claimable balance sponsorship removal effect.
/// This effect occurs when sponsorship for a claimable balance's base reserve is revoked.
/// The claimable balance creator becomes responsible for paying the base reserve.
/// Triggered by the Revoke Sponsorship operation.
/// See [Stellar developer docs](https://developers.stellar.org)
public class ClaimableBalanceSponsorshipRemovedEffectResponse: EffectResponse, @unchecked Sendable {

    /// The account ID of the former sponsor.
    public let formerSponsor:String
    
    /// The claimable balance ID Horizon sends for this sponsorship effect.
    public let balanceId:String

    // Properties to encode and decode
    private enum CodingKeys: String, CodingKey {
        case balanceId = "balance_id"
        case formerSponsor = "former_sponsor"
    }
    
    /// Decodes the fields supplied by Horizon.
    public required init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        balanceId = try values.decode(String.self, forKey: .balanceId)
        formerSponsor = try values.decode(String.self, forKey: .formerSponsor)
        try super.init(from: decoder)
    }
}
