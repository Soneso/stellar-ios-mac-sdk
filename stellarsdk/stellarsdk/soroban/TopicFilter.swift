//
//  TopicFilter.swift
//  stellarsdk
//
//  Created by Christian Rogobete on 27.02.23.
//  Copyright © 2023 Soneso. All rights reserved.
//

import Foundation

/// Topic-based filter for querying contract events.
///
/// TopicFilter allows filtering events by their topic values. Topics are indexed
/// parameters emitted with contract events, typically including the event name
/// and key parameters.
///
/// Topic matching:
/// - Use exact values to match specific topics (base64-encoded SCVal XDR)
/// - Use "*" as a wildcard to match any value at that position
///
/// Example:
/// ```swift
/// // Match transfer events of an asset contract to a specific recipient
/// let recipient = SCValXDR.address(try SCAddressXDR(accountId: "GADDR..."))
/// let topicFilter = TopicFilter(segmentMatchers: [
///     SCValXDR.symbol("transfer").xdrEncoded!,  // Topic 0: event name
///     "*",                                      // Topic 1: any sender
///     recipient.xdrEncoded!,                    // Topic 2: specific recipient
///     "*"                                       // Topic 3: any asset
/// ])
///
/// let eventFilter = EventFilter(
///     type: "contract",
///     topics: [topicFilter]
/// )
/// ```
///
/// See also:
/// - [EventFilter] for complete event filtering
/// - [SorobanServer.getEvents] for querying events
/// - [Stellar developer docs](https://developers.stellar.org)
public final class TopicFilter: Sendable {

    /// Topic segment matching patterns using exact values or wildcards for event filtering.
    public let segmentMatchers: [String]

    /// Creates a topic filter with segment matchers for filtering contract events by topic values.
    public init(segmentMatchers:[String]) {
        self.segmentMatchers = segmentMatchers
    }
}
