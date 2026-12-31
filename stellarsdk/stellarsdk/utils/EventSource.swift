//
//  EventSource.swift
//  stellarsdk
//
//  Created by Andres on 2/13/15.
//  Copyright (c) 2015 Inaka. All rights reserved.
//
//  Adapted from https://github.com/inaka/EventSource by Razvan Chelemen on 17/02/2018
//  and modified since.
//  Copyright © 2018 Soneso. All rights reserved.
//  Licensed under the Apache License, Version 2.0; see LICENSE in the root of the repository.
//

import Foundation

/// The connection state of an EventSource instance.
///
/// Tracks the lifecycle of the Server-Sent Events connection from initial connection
/// through active streaming to final closure.
public enum EventSourceState: Sendable {
    /// Initial state when establishing connection to the server.
    case connecting
    /// Connection is established and ready to receive events.
    case open
    /// Connection is closed and no longer receiving events.
    case closed
}

/// Implementation of the W3C Server-Sent Events (SSE) protocol for streaming data from Horizon.
///
/// This class implements a client for the Server-Sent Events protocol, which enables
/// servers to push real-time updates to clients over HTTP. The implementation is used
/// throughout the SDK to stream live data from Stellar Horizon servers, including
/// ledgers, transactions, operations, effects, and account changes.
///
/// ## Protocol Overview
///
/// Server-Sent Events provide a unidirectional channel from server to client over HTTP.
/// The connection remains open, and the server pushes updates as formatted text messages.
/// Key features include:
///
/// - Automatic reconnection with configurable retry intervals
/// - Event identification for resuming from last received message
/// - Named events for routing different message types
/// - Long-lived connections with appropriate timeouts
///
/// ## Usage Example
///
/// ```swift
/// // Stream ledger updates from Horizon
/// let url = "https://horizon.stellar.org/ledgers?cursor=now"
/// let eventSource = EventSource(url: url)
///
/// eventSource.onOpen { response in
///     print("Connection opened, status: \(response?.statusCode ?? 0)")
/// }
///
/// eventSource.onMessage { id, event, data in
///     print("Received message - ID: \(id ?? "none"), Event: \(event ?? "none")")
///     // Parse data as JSON ledger response
///     if let ledgerData = data?.data(using: .utf8) {
///         // Process ledger data
///     }
/// }
///
/// eventSource.onError { error in
///     print("Connection error: \(error?.localizedDescription ?? "unknown")")
/// }
///
/// // Keep eventSource in a property: releasing it does not end the connection.
/// // Call eventSource.close() when your app no longer needs the updates.
/// ```
///
/// ## Event Handlers
///
/// The EventSource supports three types of callbacks:
///
/// - `onOpen`: Called when the server answers a connection with a 2xx status
/// - `onMessage`: Called for each message received
/// - `onError`: Called once for each connection that fails
///
/// Additionally, named event listeners can be registered for specific event types:
///
/// ```swift
/// eventSource.addEventListener("ledger-update") { id, event, data in
///     // Handle ledger-specific events
/// }
/// ```
///
/// ## Automatic Reconnection
///
/// Until `close()` is called or the server answers with status 204, the EventSource reconnects
/// whenever a connection ends.
/// Before each reconnect it waits the delay that the server sent with its last `retry:`
/// field, or 3,000 milliseconds when the server has sent none. After a failed connection,
/// one that ended with an error or without a 2xx response, it waits at least 1 second. The
/// orderly end of a connection after a 2xx response is the normal course of a stream and is
/// not reported.
///
/// ## Last Event ID
///
/// To support reliable streaming, the last received event ID is persisted and
/// sent with reconnection requests using the `Last-Event-Id` header. This allows
/// the server to resume streaming from where it left off.
///
/// See also:
/// - [W3C Server-Sent Events Specification](https://html.spec.whatwg.org/multipage/server-sent-events.html)
/// - [Stellar developer docs](https://developers.stellar.org)
/// - [StreamingHelper] for simplified Horizon streaming integration
open class EventSource: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let DefaultsKey = "com.soneso.eventSource.lastEventId"
    
    let url: URL
    fileprivate var lastEventIDKey: String {
        let port = String(url.port ?? 80)
        return "\(EventSource.DefaultsKey).\(url.scheme ?? "").\(url.host ?? "").\(port).\(url.relativePath)"
    }
    fileprivate var onOpenCallback: ((HTTPURLResponse?) -> Void)?
    fileprivate var onErrorCallback: ((NSError?) -> Void)?
    fileprivate var onMessageCallback: (@Sendable (_ id: String?, _ event: String?, _ data: String?) -> Void)?

    /// Current connection state (connecting, open, or closed) of the Server-Sent Events stream.
    open internal(set) var readyState: EventSourceState = .closed
    /// The reconnect delay in milliseconds that the server sent with its last `retry` field, 3000 before it sent one.
    /// After a failed connection the wait is at least 1 second (`minimumRetryTimeAfterFailure`).
    open fileprivate(set) var retryTime = 3000
    /// Shortest wait in milliseconds before the reconnect after a failed connection.
    fileprivate static let minimumRetryTimeAfterFailure = 1000
    // Whether the server refused the current connection with its status, which is reported when it
    // arrives; connect() clears it.
    fileprivate var connectionRefused = false
    /// The delay in milliseconds scheduled for the last reconnect, nil before the first.
    internal private(set) var lastScheduledReconnectDelay: Int?
    fileprivate var eventListeners = Dictionary<String, @Sendable (_ id: String?, _ event: String?, _ data: String?) -> Void>()
    fileprivate var headers: Dictionary<String, String>
    internal var urlSession: Foundation.URLSession?
    internal var task: URLSessionDataTask?
    fileprivate let operationQueue: OperationQueue = {
        let queue = OperationQueue()
        // A serial delegate queue keeps the parser's delegate calls in order.
        queue.maxConcurrentOperationCount = 1
        return queue
    }()
    fileprivate var errorBeforeSetErrorCallBack: NSError?
    internal var receivedDataBuffer = Data()
    fileprivate let stateLock = NSLock()
    fileprivate var closedByCaller = false
    // The streams of eventStream() that close() has to end.
    fileprivate var eventStreamContinuations = [AsyncStream<(id: String?, event: String?, data: String?)>.Continuation]()
    // Parser state of the record being read. The last event ID buffer lives as long as the
    // EventSource, so a record without an id after a reconnect keeps the resume position.
    fileprivate var pendingEventType = ""
    fileprivate var pendingData = [String]()
    fileprivate var lastEventIdBuffer: String?
    // The id the last dispatched record committed; a connection that ends restores the buffer to it.
    fileprivate var lastDispatchedEventId: String?
    fileprivate var lastLineEndedWithCarriageReturn = false
    
    var event = Dictionary<String, String>()
    var defaults = Dictionary<String, String>()

    /// Creates a new EventSource instance and establishes connection to the specified URL.
    ///
    /// The initializer creates an EventSource that immediately begins connecting to the
    /// server. Custom headers can be provided for authentication or other purposes.
    ///
    /// - Parameters:
    ///   - url: The URL string of the Server-Sent Events endpoint. Must be a valid URL.
    ///   - headers: Optional dictionary of HTTP headers to include in the request.
    ///                Useful for adding authentication tokens or custom headers.
    ///
    /// - Note: The connection starts automatically after initialization. Use `onOpen`,
    ///         `onMessage`, and `onError` callbacks to handle connection lifecycle events.
    public init(url: String, headers: [String : String] = [:]) {
        self.url = URL(string: url)!
        self.headers = headers
        super.init()
        self.connect()
    }

    /// Creates an EventSource that opens no connection before `connect()` is called, so that no
    /// answer can arrive before the callbacks are set.
    init(unconnected url: String, headers: [String : String]) {
        self.url = URL(string: url)!
        self.headers = headers
        super.init()
    }
    
    /// Establishes connection to the Server-Sent Events endpoint, replacing the session of a
    /// finished connection. Does nothing once `close()` was called.
    func connect() {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard !closedByCaller else {
            return
        }
        self.urlSession?.invalidateAndCancel()

        var additionalHeaders = self.headers
        if let eventID = self.lastEventID, !eventID.isEmpty {
            additionalHeaders["Last-Event-Id"] = eventID
        }
        
        additionalHeaders["Accept"] = "text/event-stream"
        additionalHeaders["Cache-Control"] = "no-cache"
        
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = TimeInterval(INT_MAX)
        configuration.timeoutIntervalForResource = TimeInterval(INT_MAX)
        configuration.httpAdditionalHeaders = additionalHeaders
        
        self.readyState = EventSourceState.connecting
        self.connectionRefused = false
        self.urlSession = newSession(configuration)
        self.task = urlSession?.dataTask(with: self.url)

        self.resumeSession()
    }

    internal func resumeSession() {
        self.task?.resume()
    }
    
    internal func newSession(_ configuration: URLSessionConfiguration) -> Foundation.URLSession {
        return Foundation.URLSession(configuration: configuration,
                                     delegate: self,
                                     delegateQueue: operationQueue)
    }
    
    /// Closes the Server-Sent Events connection and prevents automatic reconnection. A closed
    /// EventSource stays closed: a reconnect scheduled before the call does not open it again.
    /// The streams of `eventStream()` end. When the call cancels a connection, `onError` gets the
    /// cancellation, an error with the code `NSURLErrorCancelled`.
    open func close() {
        stateLock.lock()
        closedByCaller = true
        self.readyState = EventSourceState.closed
        self.urlSession?.invalidateAndCancel()
        self.urlSession = nil
        let continuations = eventStreamContinuations
        eventStreamContinuations = []
        stateLock.unlock()

        for continuation in continuations {
            continuation.finish()
        }
    }

    /// Registers a callback to be invoked when the connection opens.
    ///
    /// The callback is called on the main thread each time the server answers a connection with a
    /// 2xx status other than 204, after a reconnect too. 204 closes the EventSource without a
    /// callback. URLSession follows redirects, so the callback gets the response they lead to. Any
    /// other status goes to `onError`.
    ///
    /// - Parameter onOpenCallback: Closure called when connection opens.
    ///   - Parameter response: The HTTP response received from the server, or nil if unavailable.
    ///                        Contains status code and headers from the initial connection.
    ///
    /// ## Example
    ///
    /// ```swift
    /// eventSource.onOpen { response in
    ///     if let statusCode = response?.statusCode {
    ///         print("Connected with status: \(statusCode)")
    ///     }
    /// }
    /// ```
    open func onOpen(_ onOpenCallback: @escaping (HTTPURLResponse?) -> Void) {
        stateLock.lock()
        defer { stateLock.unlock() }
        self.onOpenCallback = onOpenCallback
    }

    /// Registers a callback to be invoked when an error occurs.
    ///
    /// The callback is called on the main thread once for each connection that fails: the server
    /// is not reachable, the connection breaks, or the server answers with a status that is not
    /// 2xx. If connections failed before a callback was registered, the callback gets the error of
    /// the last one.
    ///
    /// - Parameter onErrorCallback: Closure called when a connection fails.
    ///   - Parameter error: The error of the system for a connection that could not be established
    ///                     or broke. For an error status, an error of the domain `NSURLErrorDomain`
    ///                     with the code `NSURLErrorBadServerResponse`: its description names the
    ///                     status, and `userInfo[NSUnderlyingErrorKey]` holds the
    ///                     `HorizonRequestError` for the status. `NSURLErrorCancelled` after
    ///                     `close()` cancelled a connection.
    ///
    /// ## Example
    ///
    /// ```swift
    /// eventSource.onError { error in
    ///     print("Not connected: \(error?.localizedDescription ?? "unknown")")
    /// }
    /// ```
    ///
    /// - Note: The EventSource reconnects by itself after an error until it is closed.
    open func onError(_ onErrorCallback: @escaping (NSError?) -> Void) {
        stateLock.lock()
        self.onErrorCallback = onErrorCallback
        let errorBeforeSet = self.errorBeforeSetErrorCallBack
        self.errorBeforeSetErrorCallBack = nil
        stateLock.unlock()

        if let errorBeforeSet = errorBeforeSet {
            report(errorBeforeSet)
        }
    }

    /// Hands `error` to the `onError` callback on the main queue, or keeps it for the callback that
    /// is registered next.
    fileprivate func report(_ error: NSError) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.stateLock.lock()
            let callback = self.onErrorCallback
            if callback == nil {
                self.errorBeforeSetErrorCallBack = error
            }
            self.stateLock.unlock()
            callback?(error)
        }
    }

    /// Registers a callback to be invoked when a message is received.
    ///
    /// The callback is called on the main thread for each Server-Sent Event message
    /// received from the server. Messages without an explicit event type are dispatched
    /// to this handler with event type "message".
    ///
    /// - Parameter onMessageCallback: Closure called when messages are received.
    ///   - Parameter id: The event ID from the message, or nil if not specified.
    ///                  Used for tracking and resuming streams.
    ///   - Parameter event: The event type, typically "message" for default events.
    ///   - Parameter data: The message payload as a string. Usually contains JSON data
    ///                    from Horizon that should be parsed by the caller.
    ///
    /// ## Example
    ///
    /// ```swift
    /// eventSource.onMessage { id, event, data in
    ///     let decoder = JSONDecoder()
    ///     decoder.dateDecodingStrategy = .formatted(DateFormatter.iso8601)
    ///     guard let jsonData = data?.data(using: .utf8),
    ///           let ledger = try? decoder.decode(LedgerResponse.self, from: jsonData) else {
    ///         return
    ///     }
    ///     print("Received ledger: \(ledger.sequenceNumber)")
    /// }
    /// ```
    open func onMessage(_ onMessageCallback: @escaping @Sendable (_ id: String?, _ event: String?, _ data: String?) -> Void) {
        stateLock.lock()
        defer { stateLock.unlock() }
        self.onMessageCallback = onMessageCallback
    }

    /// Registers a handler for messages with a specific event type.
    ///
    /// Allows routing of different event types to specific handlers. The Server-Sent Events
    /// protocol supports named events, enabling the server to send different types of messages
    /// that can be handled separately.
    ///
    /// - Parameters:
    ///   - event: The event type name to listen for. Must match the `event:` field in the
    ///           server's message stream.
    ///   - handler: Closure called when a message with the specified event type is received.
    ///     - Parameter id: The event ID from the message, or nil if not specified.
    ///     - Parameter event: The event type name that was matched.
    ///     - Parameter data: The message payload as a string.
    ///
    /// ## Example
    ///
    /// ```swift
    /// // Register handler for specific event types
    /// eventSource.addEventListener("create") { id, event, data in
    ///     print("Create event received")
    /// }
    ///
    /// eventSource.addEventListener("update") { id, event, data in
    ///     print("Update event received")
    /// }
    /// ```
    ///
    /// - Note: Only one handler can be registered per event type. Registering a new handler
    ///         for an event type will replace any existing handler for that type.
    open func addEventListener(_ event: String, handler: @escaping @Sendable (_ id: String?, _ event: String?, _ data: String?) -> Void) {
        stateLock.lock()
        defer { stateLock.unlock() }
        self.eventListeners[event] = handler
    }

    /// Removes the handler for a specific event type.
    ///
    /// After removal, messages with the specified event type will no longer be dispatched
    /// to a handler.
    ///
    /// - Parameter event: The event type name to stop listening for.
    open func removeEventListener(_ event: String) -> Void {
        stateLock.lock()
        defer { stateLock.unlock() }
        self.eventListeners.removeValue(forKey: event)
    }

    /// Returns an array of all registered event type names.
    ///
    /// - Returns: Array of event type names that currently have registered handlers.
    ///           Does not include the default "message" event type handled by `onMessage`.
    open func events() -> Array<String> {
        stateLock.lock()
        defer { stateLock.unlock() }
        return Array(self.eventListeners.keys)
    }

    /// URLSessionDataDelegate method called when data is received from the stream.
    open func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        stateLock.lock()
        let isOpen = dataTask === self.task && self.readyState == EventSourceState.open
        stateLock.unlock()
        guard isOpen else {
            return
        }
        
        self.receivedDataBuffer.append(data)
        for line in extractLinesFromBuffer() {
            processLine(line)
        }
    }

    /// URLSessionDataDelegate method called when the initial response is received from the server.
    open func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        stateLock.lock()
        guard dataTask === self.task, !closedByCaller else {
            stateLock.unlock()
            completionHandler(.cancel)
            return
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 204:
            // Without a current task, the end of this connection is not reported.
            self.task = nil
            stateLock.unlock()
            completionHandler(.cancel)
            self.close()
        case 200...299:
            self.readyState = EventSourceState.open
            stateLock.unlock()
            completionHandler(.allow)
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.stateLock.lock()
                let callback = self.onOpenCallback
                self.stateLock.unlock()
                callback?(response as? HTTPURLResponse)
            }
        default:
            self.connectionRefused = true
            stateLock.unlock()
            report(EventSource.refusalError(status: status))
            // The cancelled task completes, which schedules the reconnect.
            completionHandler(.cancel)
        }
    }

    /// The error that `onError` gets for a connection the server refused with `status`.
    fileprivate static func refusalError(status: Int) -> NSError {
        let message = ServiceHelper.statusMessage(status)
        let requestError = ServiceHelper.requestError(status: status, message: message, document: nil)
        return NSError(domain: NSURLErrorDomain,
                       code: NSURLErrorBadServerResponse,
                       userInfo: [NSLocalizedDescriptionKey: message, NSUnderlyingErrorKey: requestError as NSError])
    }

    /// URLSessionDelegate method called when the connection completes or encounters an error.
    open func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let error = error as NSError?
        stateLock.lock()
        guard task === self.task else {
            stateLock.unlock()
            return
        }
        self.task = nil
        self.readyState = EventSourceState.closed
        let closed = self.closedByCaller
        let refused = self.connectionRefused
        stateLock.unlock()

        // A record that the stream ended in the middle of is discarded, its id included.
        self.receivedDataBuffer.removeAll()
        self.lastEventIdBuffer = self.lastDispatchedEventId
        self.lastLineEndedWithCarriageReturn = false
        self.pendingEventType = ""
        self.pendingData = []

        // Of a connection that close() ended, only the cancellation is reported.
        let cancelled = error?.domain == NSURLErrorDomain && error?.code == NSURLErrorCancelled
        if let error = error, !refused, !closed || cancelled {
            report(error)
        }
        if !closed {
            scheduleReconnect(afterFailure: error != nil || refused)
        }
    }

    /// Connects again after the delay the server asked for, after a failed connection at least 1 second.
    fileprivate func scheduleReconnect(afterFailure failed: Bool) {
        let delay = failed ? max(self.retryTime, EventSource.minimumRetryTimeAfterFailure) : self.retryTime
        self.lastScheduledReconnectDelay = delay
        let nanoseconds = Double(delay) / 1000.0 * Double(NSEC_PER_SEC)
        let delayTime = DispatchTime.now() + Double(Int64(nanoseconds)) / Double(NSEC_PER_SEC)
        DispatchQueue.main.asyncAfter(deadline: delayTime) { [weak self] in
            // connect() checks whether close() was called during the delay.
            self?.connect()
        }
    }
    
    /// Removes every complete line from the buffer and returns it without its terminator. A line
    /// ends at CRLF, LF or CR. When a chunk ends with CR, an LF that starts the next chunk belongs
    /// to that CRLF and is skipped.
    fileprivate func extractLinesFromBuffer() -> [String] {
        if lastLineEndedWithCarriageReturn, let first = receivedDataBuffer.first {
            if first == 0x0A {
                receivedDataBuffer.removeFirst()
            }
            lastLineEndedWithCarriageReturn = false
        }
        var lines = [String]()
        var lineStart = receivedDataBuffer.startIndex
        while let end = receivedDataBuffer[lineStart...].firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
            var next = receivedDataBuffer.index(after: end)
            if receivedDataBuffer[end] == 0x0D {
                if next == receivedDataBuffer.endIndex {
                    lastLineEndedWithCarriageReturn = true
                } else if receivedDataBuffer[next] == 0x0A {
                    next = receivedDataBuffer.index(after: next)
                }
            }
            lines.append(String(decoding: receivedDataBuffer[lineStart..<end], as: UTF8.self))
            lineStart = next
        }
        receivedDataBuffer.removeSubrange(receivedDataBuffer.startIndex..<lineStart)
        return lines
    }

    /// Applies one line of the stream as the SSE specification says: a blank line dispatches the
    /// record, a line starting with a colon is a comment, the `event`, `data`, `id` and `retry`
    /// fields fill the record, and other fields are ignored.
    fileprivate func processLine(_ line: String) {
        if line.isEmpty {
            dispatchPendingEvent()
            return
        }
        if line.hasPrefix(":") {
            return
        }
        let field: Substring
        var value: Substring = ""
        if let colon = line.firstIndex(of: ":") {
            field = line[..<colon]
            value = line[line.index(after: colon)...]
            if value.hasPrefix(" ") {
                value = value.dropFirst()
            }
        } else {
            field = line[...]
        }
        switch field {
        case "event":
            pendingEventType = String(value)
        case "data":
            pendingData.append(String(value))
        case "id":
            if !value.contains("\0") {
                lastEventIdBuffer = String(value)
            }
        case "retry":
            if !value.isEmpty, value.unicodeScalars.allSatisfy({ ("0"..."9").contains($0) }), let milliseconds = Int(value) {
                retryTime = milliseconds
            }
        default:
            break
        }
    }

    /// Dispatches the record read so far: a record without a `data` field only updates the last
    /// event ID; the type `message`, or no type, goes to `onMessage`, and a type with a registered
    /// listener goes to that listener.
    fileprivate func dispatchPendingEvent() {
        let eventType = pendingEventType.isEmpty ? "message" : pendingEventType
        let data = pendingData.joined(separator: "\n")
        let hasData = !pendingData.isEmpty
        pendingEventType = ""
        pendingData = []

        let id = lastEventIdBuffer
        lastDispatchedEventId = id
        if let id = id {
            DispatchQueue.main.async { [weak self] in
                self?.lastEventID = id
            }
        }
        guard hasData else {
            return
        }
        // The callbacks are read on the main queue, so one that is registered there right after the
        // initializer gets the first record too.
        DispatchQueue.main.async {
            self.stateLock.lock()
            let onMessage = eventType == "message" ? self.onMessageCallback : nil
            let handler = self.eventListeners[eventType]
            self.stateLock.unlock()
            onMessage?(id, eventType, data)
            handler?(id, eventType, data)
        }
    }
    
    internal var lastEventID: String? {
        set {
            if let lastEventID = newValue {
                defaults[lastEventIDKey] = lastEventID
            }
        }
        
        get {
            
            if let lastEventID = defaults[lastEventIDKey] {
                return lastEventID
            }
            return nil
        }
    }
    
    /// Creates an AsyncStream for receiving Server-Sent Events.
    ///
    /// This method provides a modern async/await alternative to the callback-based API.
    /// Use this when you prefer structured concurrency over callbacks.
    ///
    /// - Returns: An AsyncStream that yields tuples of (id, event, data) for each message
    ///
    /// Example:
    /// ```swift
    /// let eventSource = EventSource(url: "https://horizon.stellar.org/ledgers?cursor=now")
    /// let stream = eventSource.eventStream()
    ///
    /// for await (id, event, data) in stream {
    ///     print("Event: \(event ?? "message")")
    ///     if let ledgerData = data?.data(using: .utf8) {
    ///         // Process ledger data
    ///     }
    /// }
    /// ```
    ///
    /// - Note: The stream ends when the EventSource is closed, by `close()` or by a 204 answer of
    ///         the server. It goes on after a failed connection, which `onError` reports. Ending
    ///         the iteration closes the EventSource.
    ///         Only one AsyncStream should be active per EventSource instance.
    open func eventStream() -> AsyncStream<(id: String?, event: String?, data: String?)> {
        AsyncStream { continuation in
            self.onMessage { id, event, data in
                continuation.yield((id: id, event: event, data: data))
            }

            continuation.onTermination = { @Sendable [weak self] _ in
                DispatchQueue.main.async {
                    self?.close()
                }
            }

            stateLock.lock()
            let isClosed = closedByCaller
            if !isClosed {
                eventStreamContinuations.append(continuation)
            }
            stateLock.unlock()
            if isClosed {
                continuation.finish()
            }
        }
    }

    /// Generates a Basic Authentication header value from username and password.
    ///
    /// - Parameter username: The username for authentication
    /// - Parameter password: The password for authentication
    /// - Returns: A properly formatted "Basic {base64}" authentication header value
    class open func basicAuth(_ username: String, password: String) -> String {
        let authString = "\(username):\(password)"
        guard let authData = authString.data(using: String.Encoding.utf8) else {
            return "Basic "
        }
        let base64String = authData.base64EncodedString(options: [])

        return "Basic \(base64String)"
    }
}
