//
//  LiquidityPoolTradesLinksResponse.swift
//  stellarsdk
//
//  Created by Christian Rogobete on 13.09.21.
//  Copyright © 2021 Soneso. All rights reserved.
//

import Foundation

/// Navigation links for liquidity pool trade-related resources.
///
/// Provides hypermedia links to resources associated with liquidity pool trades.
/// Includes the resource itself and its related navigation links.
///
/// See also:
/// - [Stellar developer docs](https://developers.stellar.org)
/// - LiquidityPoolResponse for complete details
public struct LiquidityPoolTradesLinksResponse: Decodable, Sendable {

    /// Link to this liquidity pool trades resource (self reference).
    public let selflink:LinkResponse
    
    /// Link to next page, sent by Horizon with this resource.
    public let next:LinkResponse

    /// Link to previous page, sent by Horizon with this resource.
    public let prev:LinkResponse

    // Properties to encode and decode.
    enum CodingKeys: String, CodingKey {
        case prev
        case next
        case selflink = "self"
    }
    
    /**
        Initializer - creates a new instance by decoding from the given decoder.
     
        - Parameter decoder: The decoder containing the data
     */
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        prev = try values.decode(LinkResponse.self, forKey: .prev)
        next = try values.decode(LinkResponse.self, forKey: .next)
        selflink = try values.decode(LinkResponse.self, forKey: .selflink)
    }
}
