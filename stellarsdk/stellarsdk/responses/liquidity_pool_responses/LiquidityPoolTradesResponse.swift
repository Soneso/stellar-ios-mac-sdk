//
//  LiquidityPoolTradesResponse.swift
//  stellarsdk
//
//  Created by Christian Rogobete on 13.09.21.
//  Copyright © 2021 Soneso. All rights reserved.
//

import Foundation

/// Represents a paginated collection of trades for a liquidity pool.
/// This response contains trade records and navigation links for pagination.
/// See [Stellar developer docs](https://developers.stellar.org)
public struct LiquidityPoolTradesResponse: Decodable, Sendable {

    /// Navigation links for this page of trades.
    public let links:LiquidityPoolTradesLinksResponse

    /// Array of trade records for this liquidity pool.
    public let records:[TradeResponse]
    
    private var embeddedRecords:EmbeddedResponseService
    struct EmbeddedResponseService: Decodable {
        let records: [TradeResponse]
        
        init(records:[TradeResponse]) {
            self.records = records
        }
    }
    
    // Properties to encode and decode
    private enum CodingKeys: String, CodingKey {
        case links = "_links"
        case embeddedRecords = "_embedded"
    }
    
    /**
        Initializer - creates a new instance by decoding from the given decoder.
     
        - Parameter decoder: The decoder containing the data
     */
    public init(from decoder: Decoder) throws {
        
        let values = try decoder.container(keyedBy: CodingKeys.self)
        links = try values.decode(LiquidityPoolTradesLinksResponse.self, forKey: .links)
        self.embeddedRecords = try values.decode(EmbeddedResponseService.self, forKey: .embeddedRecords)
        self.records = self.embeddedRecords.records
    }

    /// Checks the current page's previous link without making a request, as `PageResponse.hasPreviousPage()` does.
    ///
    /// - Returns: false when the current page's previous href is empty; true otherwise.
    public func hasPreviousPage() -> Bool {
        return !links.prev.href.isEmpty
    }

    /// Checks whether the current page contains records without making a request, as `PageResponse.hasNextPage()` does.
    ///
    /// - Returns: false when the current page contains no records; true otherwise.
    public func hasNextPage() -> Bool {
        return !records.isEmpty
    }

    /// Fetches the next page from Horizon's link.
    ///
    /// - Returns: LiquidityPoolTradesResponseEnum with the next page of trades, or an error
    public func getNextPage() async -> LiquidityPoolTradesResponseEnum {
        return await LiquidityPoolsService(baseURL: "").getLiquidityPoolTradesFromUrl(url: links.next.href)
    }

    /// Fetches the previous page from Horizon's link, including an empty href.
    ///
    /// - Returns: LiquidityPoolTradesResponseEnum with the previous page of trades, or an error
    public func getPreviousPage() async -> LiquidityPoolTradesResponseEnum {
        return await LiquidityPoolsService(baseURL: "").getLiquidityPoolTradesFromUrl(url: links.prev.href)
    }
}
