//
//  LiquidityPoolTradesStreamItem.swift
//  stellarsdk
//
//  Created by Christian Rogobete on 07.01.2026.
//  Copyright © 2026 Soneso. All rights reserved.
//

import Foundation

/// Streams liquidity pool trade data from the Horizon API using Server-Sent Events (SSE) for real-time updates.
///
/// This stream provides live updates for trades involving a specific liquidity pool, delivering new trade
/// events as they occur on the Stellar network. Each update contains complete trade details including
/// traded assets, amounts, prices, and participating accounts or liquidity pools.
///
/// Example usage:
/// ```swift
/// let sdk = StellarSDK()
/// let poolId = "L..." // Liquidity pool ID (L-address or hex format)
/// let tradesStream = sdk.liquidityPools.streamTrades(forPoolId: poolId)
///
/// tradesStream.onReceive { response in
///     switch response {
///     case .open:
///         print("Stream connection established")
///     case .response(id: let id, data: let trade):
///         print("Trade received - Type: \(trade.tradeType)")
///         print("Base: \(trade.baseAmount) \(trade.baseAssetCode ?? "XLM")")
///         print("Counter: \(trade.counterAmount) \(trade.counterAssetCode ?? "XLM")")
///         print("Price: \(trade.price.n)/\(trade.price.d)")
///     case .error(let error):
///         print("Stream error: \(error)")
///     }
/// }
///
/// // Keep tradesStream in a property: events arrive only as long as your app holds it.
/// // Call tradesStream.closeStream() when your app no longer needs the updates.
/// ```
///
/// See also:
/// - [Stellar developer docs](https://developers.stellar.org)
/// - TradeResponse for the trade data structure
/// - LiquidityPoolsService for related liquidity pool operations
public final class LiquidityPoolTradesStreamItem: Sendable {
    private let streamingHelper: StreamingHelper
    private let requestUrl: String
    /// The error every receiver is given instead of a connection. Nil on a stream that has
    /// an endpoint to connect to.
    private let failure: HorizonRequestError?

    /// Creates a new liquidity pool trades stream for the specified Horizon API endpoint.
    ///
    /// - Parameter requestUrl: The complete Horizon API URL for streaming liquidity pool trades
    public init(requestUrl:String) {
        streamingHelper = StreamingHelper()
        self.requestUrl = requestUrl
        self.failure = nil
    }

    init(requestUrl: String, streamingHelper: StreamingHelper) {
        self.streamingHelper = streamingHelper
        self.requestUrl = requestUrl
        self.failure = nil
    }

    /// Creates a stream that opens no connection and hands `failure` to every receiver,
    /// for a request the SDK refuses before it is sent.
    init(failure: HorizonRequestError) {
        self.streamingHelper = StreamingHelper()
        self.requestUrl = ""
        self.failure = failure
    }

    /// Establishes the SSE connection and delivers trade responses as they arrive from Horizon.
    ///
    /// The response closure is called multiple times:
    /// - With .open each time a connection is established, after a reconnect too
    /// - Each time with .response when a new trade is received
    /// - With .error for each failed connection and each record that cannot be decoded; the stream
    ///   goes on afterwards, see `StreamResponseEnum`
    ///
    /// - Parameter response: Closure called with stream events. Called on the main queue.
    public func onReceive(response:@escaping StreamResponseEnum<TradeResponse>.ResponseClosure) {
        if let failure = failure {
            // The SSE callbacks reach a receiver on the main queue. Handing the stored error
            // over the same way keeps a receiver that answers an error by opening another
            // stream from recursing into this call.
            DispatchQueue.main.async {
                response(.error(error: failure))
            }
            return
        }
        streamingHelper.streamFrom(requestUrl:requestUrl) { [weak self] (helperResponse) -> (Void) in
            switch helperResponse {
            case .open:
                response(.open)
            case .response(let id, let data):
                do {
                    guard let jsonData = data.data(using: .utf8) else {
                        response(.error(error: HorizonRequestError.parsingResponseFailed(message: "Failed to convert response data to UTF8")))
                        return
                    }
                    let jsonDecoder = JSONDecoder()
                    jsonDecoder.dateDecodingStrategy = .formatted(DateFormatter.iso8601)
                    let trade = try jsonDecoder.decode(TradeResponse.self, from: jsonData)
                    response(.response(id: id, data: trade))
                } catch {
                    response(.error(error: HorizonRequestError.parsingResponseFailed(message: error.localizedDescription)))
                }
            case .error(let error):
                let tradesUrl = self?.requestUrl ?? "unknown"
                response(.error(error: HorizonRequestError.onStream(url: tradesUrl, error: error)))
            }
        }
    }

    /// Closes every connection that `onReceive` opened, as releasing the stream item does; a later
    /// `onReceive` opens none.
    ///
    /// Call this method when you no longer need to receive trade updates for the liquidity pool.
    /// After closing, the stream cannot be reopened - create a new LiquidityPoolTradesStreamItem instead.
    public func closeStream() {
        streamingHelper.close()
    }

}
