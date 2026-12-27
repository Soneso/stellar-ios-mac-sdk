//
//  StreamingHelper.swift
//  stellarsdk
//
//  Created by Razvan Chelemen on 17/02/2018.
//  Copyright © 2018 Soneso. All rights reserved.
//

import Foundation

/// Helper class for managing Server-Sent Events streaming from Horizon endpoints.
///
/// This class wraps the `EventSource` implementation to provide a simplified interface
/// for streaming data from Stellar Horizon servers. It handles the connection lifecycle,
/// error states, and message dispatching through a unified response closure.
///
/// The StreamingHelper is used internally by various SDK service classes to enable
/// real-time streaming of ledgers, transactions, operations, effects, and other
/// Horizon resources.
///
/// ## Usage Example
///
/// ```swift
/// let helper = StreamingHelper()
///
/// helper.streamFrom(requestUrl: "https://horizon.stellar.org/ledgers?cursor=now") { response in
///     switch response {
///     case .open:
///         print("Stream connection opened")
///     case .response(let id, let data):
///         print("Received data: \(data)")
///         // Parse JSON data
///     case .error(let error):
///         print("Stream error: \(error)")
///     }
/// }
///
/// // Close when done
/// helper.close()
/// ```
///
/// ## Response Types
///
/// The `responseClosure` receives three types of responses:
///
/// - `.open`: Horizon answered a connection with a 2xx status
/// - `.response(id, data)`: Message received with event ID and JSON data
/// - `.error(error)`: A connection failed, or Horizon stopped the stream with an error
///
/// ## Thread Safety
///
/// This class is thread-safe. The EventSource callbacks arrive on the main queue
/// while `close()` may be called from any thread. All access to mutable state is
/// protected by an internal lock.
///
/// See also:
/// - [EventSource] for the underlying SSE implementation
/// - [Stellar developer docs](https://developers.stellar.org)
public class StreamingHelper: @unchecked Sendable {
    private let lock = NSLock()
    private var eventSources = [EventSource]()
    private var _closed = false

    /// Thread-safe access to the closed flag.
    private var closed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _closed
    }

    deinit {
        close()
    }

    /// Initiates streaming from a Horizon endpoint URL.
    ///
    /// This method creates an EventSource connection to the specified Horizon streaming
    /// endpoint and routes all events through the provided response closure. The closure
    /// will be called on the main thread for connection open, message receipt, and errors.
    /// Each call opens a connection of its own; after `close()` a call opens none.
    ///
    /// - Parameters:
    ///   - requestUrl: The full URL of the Horizon streaming endpoint. Should include
    ///                any query parameters such as cursor position (e.g., `cursor=now`
    ///                for real-time streaming or `cursor=12345` to resume from a specific point).
    ///   - responseClosure: Closure called for all streaming events. Receives a
    ///                     `StreamResponseEnum<String>` which can be:
    ///     - `.open`: Called each time Horizon answers a connection with a 2xx status, after a
    ///               reconnect too.
    ///     - `.response(id, data)`: Called for each message received. The `id` parameter
    ///                             contains the event ID for tracking, and `data` contains
    ///                             the JSON response string from Horizon.
    ///     - `.error(error)`: Called once for each failed connection, with the
    ///                       `HorizonRequestError` for an error status and the `NSError` of the
    ///                       system for a connection that was not established or broke. Also
    ///                       called when Horizon stops an open stream with an error, with
    ///                       `HorizonRequestError.errorOnStreamReceive` and Horizon's text.
    ///
    /// ## Example
    ///
    /// ```swift
    /// let helper = StreamingHelper()
    ///
    /// helper.streamFrom(
    ///     requestUrl: "https://horizon.stellar.org/transactions?cursor=now"
    /// ) { response in
    ///     switch response {
    ///     case .open:
    ///         print("Streaming transactions...")
    ///     case .response(let id, let data):
    ///         if let jsonData = data.data(using: .utf8),
    ///            let tx = try? JSONDecoder().decode(TransactionResponse.self, from: jsonData) {
    ///             print("Transaction: \(tx.id)")
    ///         }
    ///     case .error(let error):
    ///         print("Error: \(error)")
    ///     }
    /// }
    /// ```
    ///
    /// - Note: The stream goes on until `close()` is called or Horizon answers with status 204:
    ///         the EventSource reconnects after every error.
    func streamFrom(requestUrl:String, responseClosure:@escaping StreamResponseEnum<String>.ResponseClosure) {
        lock.lock()
        guard !_closed else {
            lock.unlock()
            return
        }
        // Stored under the lock that guards the check, so close() on another thread finds every source.
        let source = newEventSource(requestUrl: requestUrl)
        eventSources.append(source)
        lock.unlock()

        let deliver: @Sendable (StreamResponseEnum<String>) -> Void = { [weak self] response in
            if let self = self, !self.closed {
                responseClosure(response)
            }
        }

        source.onOpen { _ in
            deliver(.open)
        }

        source.onError { error in
            let requestError = error?.userInfo[NSUnderlyingErrorKey] as? HorizonRequestError
            deliver(.error(error: requestError ?? error))
        }

        // Horizon sends this event when it stops a stream that it has already answered with status 200.
        source.addEventListener("error") { (_, _, data) in
            deliver(.error(error: HorizonRequestError.errorOnStreamReceive(message: data ?? "")))
        }

        source.onMessage { (id, event, data) in
            deliver(.response(id: id ?? "", data: data ?? ""))
        }

        // Does nothing if close() was called since the source was stored.
        source.connect()
    }

    /// Creates the EventSource for `requestUrl`, not connected yet.
    func newEventSource(requestUrl: String) -> EventSource {
        return EventSource(unconnected: requestUrl, headers: ["Accept" : "text/event-stream"])
    }

    /// Closes every connection of this helper for good, as releasing the helper does.
    ///
    /// Called on the main queue, no call of the response closure follows, also not for a message
    /// or an error that already waits there. Called on another thread, one more call of the closure
    /// can still come after this method returns.
    ///
    /// - Note: This method is safe to call multiple times. Create a new instance to start
    ///         streaming again.
    func close() {
        lock.lock()
        _closed = true
        let sources = eventSources
        eventSources = []
        lock.unlock()

        for source in sources {
            source.close()
        }
    }
}

extension HorizonRequestError {
    /// The error a stream item hands to the app for `error` of its StreamingHelper: a
    /// HorizonRequestError unchanged, an error of the system with the URL of the stream.
    static func onStream(url: String, error: Error?) -> HorizonRequestError {
        if let requestError = error as? HorizonRequestError {
            return requestError
        }
        return .errorOnStreamReceive(message: "Error from Horizon on stream with url \(url): \(error?.localizedDescription ?? "nil")")
    }
}
