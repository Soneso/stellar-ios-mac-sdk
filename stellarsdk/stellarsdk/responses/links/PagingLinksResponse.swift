//
//  LinksResponse.swift
//  stellarsdk
//
//  Created by Istvan Elekes on 2/10/18.
//  Copyright © 2018 Soneso. All rights reserved.
//

import Foundation

/// Navigation links for paginated result sets from Horizon.
///
/// Horizon uses cursor-based pagination for large result sets. This response provides
/// links to navigate between pages: the current page (self), next page, and previous page.
///
/// Pagination links preserve all query parameters from the original request (filters,
/// ordering, etc.) and include cursor parameters to fetch the adjacent pages.
///
/// Example usage:
/// ```swift
/// let page: PageResponse<TransactionResponse> = // ... get page
///
/// let nextURL = page.links.next.href
/// // Fetch next page using the URL
///
/// let prevURL = page.links.prev.href
/// if !prevURL.isEmpty {
///     // Fetch previous page using the URL
/// }
///
/// // Self link to current page
/// let currentPageURL = page.links.selflink.href
/// ```
///
/// See also:
/// - [Stellar developer docs](https://developers.stellar.org)
/// - PageResponse for paginated results
/// - LinkResponse for individual link details
public struct PagingLinksResponse: Decodable, Sendable {

    /// Link to the current page with all original query parameters.
    public let selflink:LinkResponse

    /// Link with an always-set href to a possibly empty next page of results.
    public let next:LinkResponse

    /// Link to the previous page of results. Trade aggregation pages supply an empty href.
    public let prev:LinkResponse
    
    
    // Properties to encode and decode.
    enum CodingKeys: String, CodingKey {
        case selflink = "self"
        case next
        case prev
    }
    
    /**
     Initializer - creates a new instance by decoding from the given decoder.
     
     - Parameter decoder: The decoder containing the data
     */
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        selflink = try values.decode(LinkResponse.self, forKey: .selflink)
        next = try values.decode(LinkResponse.self, forKey: .next)
        prev = try values.decode(LinkResponse.self, forKey: .prev)
    }
}
