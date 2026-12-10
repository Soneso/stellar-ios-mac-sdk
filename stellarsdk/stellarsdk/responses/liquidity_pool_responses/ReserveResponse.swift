//
//  ReserveResponse.swift
//  stellarsdk
//
//  Created by Christian Rogobete on 10.09.21.
//  Copyright © 2021 Soneso. All rights reserved.
//

import Foundation

/// Represents a reserve asset in a liquidity pool.
/// Each liquidity pool maintains reserves of two assets that are used for trading.
/// See [Stellar developer docs](https://developers.stellar.org)
public struct ReserveResponse: Decodable, Sendable {

    /// The amount of the asset held in reserve.
    public let amount:String

    /// The reserve asset. Nil for failed deposit or withdrawal operations, where Horizon cannot identify it.
    public let asset:Asset?
   
    
    /// The claimable balance ID Horizon sends for a reserve in a liquidity pool revocation effect.
    public let claimableBalanceId:String?

    // Properties to encode and decode
    private enum CodingKeys: String, CodingKey {
        case claimableBalanceId = "claimable_balance_id"
        case amount
        case asset = "asset"
    }
    
    /**
        Initializer - creates a new instance by decoding from the given decoder.
     
        - Parameter decoder: The decoder containing the data
     */
    public init(from decoder: Decoder) throws {
        
        let values = try decoder.container(keyedBy: CodingKeys.self)
        claimableBalanceId = try values.decodeIfPresent(String.self, forKey: .claimableBalanceId)
        amount = try values.decode(String.self, forKey: .amount)
        if let canonicalAsset = try values.decodeIfPresent(String.self, forKey: .asset) {
            guard let reserveAsset = Asset(canonicalForm: canonicalAsset) else {
                throw StellarSDKError.decodingError(message: "not a valid asset in horizon response")
            }
            asset = reserveAsset
        } else {
            asset = nil
        }
    }
}
