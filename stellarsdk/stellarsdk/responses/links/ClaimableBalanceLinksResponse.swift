//
//  ClaimableBalanceLinksResponse.swift
//  stellarsdk
//
//  Created by Christian Rogobete on 03.10.20.
//  Copyright © 2020 Soneso. All rights reserved.
//

import Foundation

/// Navigation links for claimable balance-related resources.
///
/// Provides hypermedia links to resources associated with a claimable balance.
/// Includes the resource itself and its related navigation links.
///
/// See also:
/// - [Stellar developer docs](https://developers.stellar.org)
/// - ClaimableBalanceResponse for complete details
public struct ClaimableBalanceLinksResponse: Decodable, Sendable {

    /// Link to this claimable balance resource (self reference).
    public let selflink:LinkResponse
    
    /// Link to transactions, sent by Horizon with this resource.
    public let transactions:LinkResponse

    /// Link to operations, sent by Horizon with this resource.
    public let operations:LinkResponse

    // Properties to encode and decode.
    enum CodingKeys: String, CodingKey {
        case operations
        case transactions
        case selflink = "self"
    }
    
    /**
        Initializer - creates a new instance by decoding from the given decoder.
     
        - Parameter decoder: The decoder containing the data
     */
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        operations = try values.decode(LinkResponse.self, forKey: .operations)
        transactions = try values.decode(LinkResponse.self, forKey: .transactions)
        selflink = try values.decode(LinkResponse.self, forKey: .selflink)
    }
}
