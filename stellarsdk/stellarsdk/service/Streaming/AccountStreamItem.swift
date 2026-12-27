//
//  AccountStreamItem.swift
//  stellarsdk
//
//  Created by Christian Rogobete on 07.01.2026.
//  Copyright © 2026 Soneso. All rights reserved.
//

import Foundation

/// Streams the state of a single account from the Horizon API using Server-Sent Events (SSE).
///
/// Horizon sends the complete current state of the account, including balances, signers, thresholds,
/// and other account properties, when a connection starts and again after each reconnect, about once a
/// minute with Horizon's default connection timeout. Changes in between are not delivered one by one.
/// An app that needs them at once streams the payments or the effects of the account with
/// `PaymentsService.stream(for:)` or `EffectsService.stream(for:)`.
///
/// Example usage:
/// ```swift
/// let sdk = StellarSDK()
/// let accountStream = sdk.accounts.streamAccount(accountId: "GACCOUNT...")
///
/// accountStream.onReceive { response in
///     switch response {
///     case .open:
///         print("Stream connection established")
///     case .response(id: let id, data: let account):
///         print("Account update received - Sequence: \(account.sequenceNumber)")
///         for balance in account.balances {
///             print("\(balance.assetCode ?? "XLM"): \(balance.balance)")
///         }
///     case .error(let error):
///         print("Stream error: \(error)")
///     }
/// }
///
/// // Keep accountStream in a property: events arrive only as long as your app holds it.
/// // Call accountStream.closeStream() when your app no longer needs the updates.
/// ```
///
/// See also:
/// - [Stellar developer docs](https://developers.stellar.org)
/// - AccountResponse for the account data structure
public final class AccountStreamItem: Sendable {
    private let streamingHelper: StreamingHelper
    private let requestUrl: String
    /// The error every receiver is given instead of a connection. Nil on a stream that has
    /// an endpoint to connect to.
    private let failure: HorizonRequestError?

    /// Creates a new account stream for the specified Horizon API endpoint.
    ///
    /// - Parameter requestUrl: The complete Horizon API URL for streaming the account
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

    /// Establishes the SSE connection and delivers account responses as they arrive from Horizon.
    ///
    /// The response closure is called multiple times:
    /// - With .open each time a connection is established, after a reconnect too
    /// - With .response each time Horizon sends the state of the account
    /// - With .error for each failed connection and each record that cannot be decoded; the stream
    ///   goes on afterwards, see `StreamResponseEnum`
    ///
    /// - Parameter response: Closure called with stream events. Called on the main queue.
    public func onReceive(response:@escaping StreamResponseEnum<AccountResponse>.ResponseClosure) {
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
                    let account = try jsonDecoder.decode(AccountResponse.self, from: jsonData)
                    response(.response(id: id, data: account))
                } catch {
                    response(.error(error: HorizonRequestError.parsingResponseFailed(message: error.localizedDescription)))
                }
            case .error(let error):
                let accountUrl = self?.requestUrl ?? "unknown"
                response(.error(error: HorizonRequestError.onStream(url: accountUrl, error: error)))
            }
        }
    }

    /// Closes every connection that `onReceive` opened, as releasing the stream item does; a later
    /// `onReceive` opens none.
    ///
    /// Call this method when you no longer need to receive updates for the account.
    /// After closing, the stream cannot be reopened - create a new AccountStreamItem instead.
    public func closeStream() {
        streamingHelper.close()
    }

}
