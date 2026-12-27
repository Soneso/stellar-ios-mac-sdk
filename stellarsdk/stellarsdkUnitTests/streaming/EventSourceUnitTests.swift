//
//  EventSourceUnitTests.swift
//  stellarsdkUnitTests
//
//  Copyright © 2026 Soneso. All rights reserved.
//

import XCTest
@testable import stellarsdk

/// How `SSEStubProtocol` answers one request.
enum SSEReply {
    /// A response with the status code, then the body chunks, 20 ms apart, then the end of the response.
    case stream(status: Int, chunks: [String])
    /// A response with the status code, then the body chunks, 20 ms apart, then a lost connection.
    case connectionLost(status: Int = 200, afterChunks: [String])
    /// A connection error before any response.
    case connectionError
    /// A response with the status code, then the body chunks, 20 ms apart, then a connection that stays open.
    case unfinished(status: Int, chunks: [String])
    /// A 307 redirect to the URL.
    case redirect(to: String)
}

/// Serves scripted Server-Sent Events bytes in chunks, 20 ms apart, then ends the response.
/// Request n gets reply n, the last reply repeats; each request's Last-Event-Id and start time
/// are recorded.
final class SSEStubProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var replies = [SSEReply]()
    nonisolated(unsafe) private static var requests = 0
    nonisolated(unsafe) private static var lastEventIds = [String?]()
    nonisolated(unsafe) private static var requestUptimes = [UInt64]()
    nonisolated(unsafe) private static var onRequest: (@Sendable (Int) -> Void)?
    private static let heldReplies = DispatchGroup()

    /// Runs `body`, which opens a connection and registers its callbacks, and answers no request
    /// before it returns.
    static func holdingReplies<T>(_ body: () -> T) -> T {
        heldReplies.enter()
        defer { heldReplies.leave() }
        return body()
    }

    static func serve(_ chunks: [String], then later: [[String]] = [], onRequest: (@Sendable (Int) -> Void)? = nil) {
        serve(replies: ([chunks] + later).map { .stream(status: 200, chunks: $0) }, onRequest: onRequest)
    }

    static func serve(replies: [SSEReply], onRequest: (@Sendable (Int) -> Void)? = nil) {
        lock.lock()
        defer { lock.unlock() }
        self.replies = replies
        self.requests = 0
        self.lastEventIds = []
        self.requestUptimes = []
        self.onRequest = onRequest
    }

    static var recordedLastEventIds: [String?] {
        lock.lock()
        defer { lock.unlock() }
        return lastEventIds
    }

    static var requestCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return requests
    }

    /// The `DispatchTime` uptime in nanoseconds at which each request started.
    static var recordedRequestUptimes: [UInt64] {
        lock.lock()
        defer { lock.unlock() }
        return requestUptimes
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        SSEStubProtocol.heldReplies.wait()
        SSEStubProtocol.lock.lock()
        SSEStubProtocol.requests += 1
        SSEStubProtocol.lastEventIds.append(request.value(forHTTPHeaderField: "Last-Event-Id"))
        SSEStubProtocol.requestUptimes.append(DispatchTime.now().uptimeNanoseconds)
        let count = SSEStubProtocol.requests
        let reply = SSEStubProtocol.replies[min(count, SSEStubProtocol.replies.count) - 1]
        let onRequest = SSEStubProtocol.onRequest
        SSEStubProtocol.lock.unlock()
        onRequest?(count)
        switch reply {
        case let .stream(status, chunks):
            respond(status: status, chunks: chunks)
            client?.urlProtocolDidFinishLoading(self)
        case let .connectionLost(status, chunks):
            respond(status: status, chunks: chunks)
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
        case .connectionError:
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
        case let .unfinished(status, chunks):
            respond(status: status, chunks: chunks)
        case let .redirect(target):
            let response = HTTPURLResponse(url: request.url!, statusCode: 307, httpVersion: "HTTP/1.1",
                                           headerFields: ["Location": target])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: target)!), redirectResponse: response)
        }
    }

    private func respond(status: Int, chunks: [String]) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for chunk in chunks {
            Thread.sleep(forTimeInterval: 0.02)
            client?.urlProtocol(self, didLoad: Data(chunk.utf8))
        }
    }

    override func stopLoading() {}
}

/// An EventSource that loads through `SSEStubProtocol` and reports each finished connection.
final class StubbedEventSource: EventSource, @unchecked Sendable {
    var onComplete: (() -> Void)?
    /// Runs when a connection has ended, before the EventSource learns it.
    var beforeComplete: (() -> Void)?
    /// Runs each time a callback or a listener was set, with its name.
    var whenCallbackSet: ((String) -> Void)?
    private let completionLock = NSLock()
    private var completionUptimes = [UInt64]()
    private var scheduledDelays = [Int?]()

    /// The `DispatchTime` uptime in nanoseconds at which each connection ended, taken before the
    /// EventSource schedules the reconnect.
    var recordedCompletionUptimes: [UInt64] {
        completionLock.lock()
        defer { completionLock.unlock() }
        return completionUptimes
    }

    /// The reconnect delay in milliseconds that the EventSource scheduled after each connection.
    var recordedScheduledDelays: [Int?] {
        completionLock.lock()
        defer { completionLock.unlock() }
        return scheduledDelays
    }

    override func onOpen(_ onOpenCallback: @escaping (HTTPURLResponse?) -> Void) {
        super.onOpen(onOpenCallback)
        whenCallbackSet?("onOpen")
    }

    override func onError(_ onErrorCallback: @escaping (NSError?) -> Void) {
        super.onError(onErrorCallback)
        whenCallbackSet?("onError")
    }

    override func onMessage(_ onMessageCallback: @escaping @Sendable (_ id: String?, _ event: String?, _ data: String?) -> Void) {
        super.onMessage(onMessageCallback)
        whenCallbackSet?("onMessage")
    }

    override func addEventListener(_ event: String, handler: @escaping @Sendable (_ id: String?, _ event: String?, _ data: String?) -> Void) {
        super.addEventListener(event, handler: handler)
        whenCallbackSet?(event)
    }

    override func newSession(_ configuration: URLSessionConfiguration) -> URLSession {
        configuration.protocolClasses = [SSEStubProtocol.self]
        return super.newSession(configuration)
    }

    override func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        beforeComplete?()
        // The lock spans `super`, so a reader that sees the next request also sees both records.
        completionLock.lock()
        completionUptimes.append(DispatchTime.now().uptimeNanoseconds)
        super.urlSession(session, task: task, didCompleteWithError: error)
        scheduledDelays.append(lastScheduledReconnectDelay)
        completionLock.unlock()
        onComplete?()
    }
}

final class EventSourceUnitTests: XCTestCase {

    private var source: StubbedEventSource?

    override func tearDown() {
        source?.close()
        source = nil
        super.tearDown()
    }

    func testRecordWhoseJsonHoldsRetryTextIsDelivered() {
        let received = callbacks(from: ["retry: 1000\nevent: open\ndata: \"hello\"\n\n",
                                        "id: 7\ndata: {\"memo\":\"ret", "ry: later\"}\n\n"])
        XCTAssertEqual(received, [Callback("onMessage", "7", "message", "{\"memo\":\"retry: later\"}")])
    }

    func testStandaloneRetryLineSetsReconnectDelay() {
        let received = callbacks(from: ["retry: 10", "00\n\n", "data: x\n\n"])
        XCTAssertEqual(received, [Callback("onMessage", nil, "message", "x")])
        XCTAssertEqual(source?.retryTime, 1000)
    }

    func testMultiLineDataJoinsWithNewline() {
        let received = callbacks(from: ["data: first\r", "\ndata: second\r\n\r\n", "data: third\rdata\r\r"])
        XCTAssertEqual(received, [Callback("onMessage", nil, "message", "first\nsecond"),
                                  Callback("onMessage", nil, "message", "third\n")])
    }

    func testCommentLineUnknownFieldAndNulIdAreIgnored() {
        let received = callbacks(from: [": keep-alive\nx-unknown: 1\nid: 5\ndata: x\n\n", ":\n\n",
                                        "id: 6\u{0}\ndata: y\n\n"])
        XCTAssertEqual(received, [Callback("onMessage", "5", "message", "x"),
                                  Callback("onMessage", "5", "message", "y")])
    }

    func testNamedEventReachesItsListener() {
        // All first-connection callbacks are recorded for exact comparison.
        let received = callbacks(from: ["retry: 1000\nevent: open\ndata: \"hello\"\n\n",
                                        "data: a\n\nevent: message\ndata: b\n\nevent:\ndata: c\n\n"],
                                 listeners: ["open", "message"])
        XCTAssertEqual(received, [Callback("open", nil, "open", "\"hello\""),
                                  Callback("onMessage", nil, "message", "a"), Callback("message", nil, "message", "a"),
                                  Callback("onMessage", nil, "message", "b"), Callback("message", nil, "message", "b"),
                                  Callback("onMessage", nil, "message", "c"), Callback("message", nil, "message", "c")])
    }

    func testCutOffRecordIdDoesNotBecomeTheResumePosition() {
        let thirdRequest = expectation(description: "third request")
        SSEStubProtocol.serve(["retry: 50\n\n", "id: 7\ndata: a\n\n", "id: 8\n"],
                              then: [["data: hello\n\n"], []]) { count in
            if count == 3 { thirdRequest.fulfill() }
        }
        let source = StubbedEventSource(url: "https://horizon.example.com/ledgers?cursor=now")
        self.source = source
        wait(for: [thirdRequest], timeout: 5)
        XCTAssertEqual(Array(SSEStubProtocol.recordedLastEventIds.prefix(3)), [nil, "7", "7"])
    }

    func testCloseDuringReconnectDelayCreatesNoNewTask() {
        let finished = expectation(description: "first connection finished, reconnect scheduled")
        finished.assertForOverFulfill = false
        let reconnected = expectation(description: "second request")
        reconnected.isInverted = true
        SSEStubProtocol.serve(["retry: 300\n\n", "data: x\n\n"]) { count in
            if count == 2 { reconnected.fulfill() }
        }
        let source = StubbedEventSource(url: "https://horizon.example.com/ledgers?cursor=now")
        self.source = source
        source.onComplete = { finished.fulfill() }
        wait(for: [finished], timeout: 5)

        source.close()
        wait(for: [reconnected], timeout: 1)
        XCTAssertEqual(SSEStubProtocol.requestCount, 1)
        XCTAssertNil(source.urlSession)
    }

    func testConnectionErrorAfterShortRetryWaitsAtLeastOneSecond() throws {
        let reconnects = try observeReconnects([.stream(status: 200, chunks: ["retry: 10\n\n"]), .connectionError])
        XCTAssertEqual(reconnects[1].scheduled, 1000)
        XCTAssertGreaterThanOrEqual(reconnects[1].measured, 1.0)
        XCTAssertEqual(source?.retryTime, 10)
    }

    func testOrderlyEndAfterSuccessResponseWaitsServerRetry() throws {
        let reconnects = try observeReconnects([.stream(status: 200, chunks: ["retry: 10\n\n"])])
        XCTAssertEqual(reconnects[0].scheduled, 10)
        XCTAssertGreaterThanOrEqual(reconnects[0].measured, 0.01)
    }

    func testErrorStatusAfterShortRetryWaitsAtLeastOneSecond() throws {
        let reconnects = try observeReconnects([.stream(status: 200, chunks: ["retry: 10\n\n"]),
                                         .stream(status: 503, chunks: [])])
        XCTAssertEqual(reconnects[1].scheduled, 1000)
        XCTAssertGreaterThanOrEqual(reconnects[1].measured, 1.0)
        XCTAssertEqual(source?.retryTime, 10)
    }

    func testServerRetryAppliesAgainAfterFailedConnection() throws {
        let reconnects = try observeReconnects([.connectionLost(afterChunks: ["retry: 10\n\n"]),
                                         .stream(status: 200, chunks: ["data: x\n\n"])])
        XCTAssertEqual(reconnects[0].scheduled, 1000)
        XCTAssertGreaterThanOrEqual(reconnects[0].measured, 1.0)
        XCTAssertEqual(reconnects[1].scheduled, 10)
        XCTAssertGreaterThanOrEqual(reconnects[1].measured, 0.01)
        XCTAssertEqual(source?.retryTime, 10)
    }

    func testFailedConnectionAfterLongRetryWaitsServerRetry() {
        let ended = expectation(description: "first connection ended")
        ended.assertForOverFulfill = false
        SSEStubProtocol.serve(replies: [.connectionLost(afterChunks: ["retry: 1500\n\n"])])
        let source = StubbedEventSource(url: "https://horizon.example.com/ledgers?cursor=now")
        self.source = source
        source.onComplete = { ended.fulfill() }
        wait(for: [ended], timeout: 5)
        source.close()
        XCTAssertEqual(source.lastScheduledReconnectDelay, 1500)
        XCTAssertEqual(source.retryTime, 1500)
    }

    // MARK: - Failed connections

    func testErrorStatusIsReportedWhenTheHeadersArrive() throws {
        SSEStubProtocol.serve(replies: [.stream(status: 200, chunks: ["retry: 10\n\n"]),
                                        .unfinished(status: 503, chunks: []),
                                        .unfinished(status: 200, chunks: [])])
        let errors = SynchronizedLog<NSError>()
        let (source, log) = observedSource { source, log in
            source.onError { error in
                log.append("error")
                if let error = error { errors.append(error) }
            }
        }
        waitForEvents(["open 200", "error", "open 200"], in: log)

        let error = try XCTUnwrap(errors.items.first)
        XCTAssertEqual(error.domain, NSURLErrorDomain)
        XCTAssertEqual(error.code, NSURLErrorBadServerResponse)
        XCTAssertEqual(error.localizedDescription, "The server answered with HTTP status 503")
        let requestError = try XCTUnwrap(error.userInfo[NSUnderlyingErrorKey] as? HorizonRequestError)
        XCTAssertEqual(String(describing: requestError),
                       "staleHistory(message: \"The server answered with HTTP status 503\", horizonErrorResponse: nil)")
        XCTAssertEqual(source.recordedScheduledDelays, [10, 1000])
        XCTAssertEqual(SSEStubProtocol.requestCount, 3)
    }

    func testBodyOfAnErrorStatusIsNotParsed() {
        SSEStubProtocol.serve(replies: [.stream(status: 200, chunks: ["retry: 10\nid: 7\ndata: a\n\n"]),
                                        .stream(status: 503, chunks: ["retry: 7000\nid: 9\ndata: b\n\n"]),
                                        .unfinished(status: 200, chunks: ["data: c\n\n"])])
        let (source, log) = observedSource()
        waitForEvents(["open 200", "message a", "error \(NSURLErrorBadServerResponse)", "open 200", "message c"], in: log)
        XCTAssertEqual(SSEStubProtocol.recordedLastEventIds, [nil, "7", "7"])
        XCTAssertEqual(source.retryTime, 10)
    }

    func testErrorStatusWhoseBodyBreaksOffIsReportedOnce() {
        SSEStubProtocol.serve(replies: [.stream(status: 200, chunks: ["retry: 10\n\n"]),
                                        .connectionLost(status: 429, afterChunks: ["{\"status\": "]),
                                        .unfinished(status: 200, chunks: [])])
        let (source, log) = observedSource()
        waitForEvents(["open 200", "error \(NSURLErrorBadServerResponse)", "open 200"], in: log)
        XCTAssertEqual(source.recordedScheduledDelays, [10, 1000])
    }

    func testCloseInsideOnErrorAfterAnErrorStatusReportsNoSecondError() {
        SSEStubProtocol.serve(replies: [.unfinished(status: 429, chunks: [])])
        let connectionEnded = expectation(description: "connection ended")
        let closed = DispatchSemaphore(value: 0)
        let (source, log) = observedSource { source, log in
            source.beforeComplete = { closed.wait() }
            source.onComplete = { connectionEnded.fulfill() }
            source.onError { [weak source] error in
                log.append("error \(error?.code ?? 0)")
                source?.close()
                closed.signal()
            }
        }
        wait(for: [connectionEnded], timeout: 10)
        waitForEvents(["error \(NSURLErrorBadServerResponse)"], in: log)
        XCTAssertNil(source.lastScheduledReconnectDelay)
    }

    func testCancellationTheAppDidNotCauseIsReportedAndReconnects() throws {
        SSEStubProtocol.serve(replies: [.unfinished(status: 200, chunks: ["retry: 10\ndata: a\n\n"]),
                                        .unfinished(status: 200, chunks: [])])
        let (source, log) = observedSource()
        let task = try XCTUnwrap(source.task)
        waitForEvents(["open 200", "message a"], in: log)
        task.cancel()
        waitForEvents(["open 200", "message a", "error \(NSURLErrorCancelled)", "open 200"], in: log)
        XCTAssertEqual(source.recordedScheduledDelays, [1000])
        XCTAssertEqual(SSEStubProtocol.requestCount, 2)
    }

    func testCallbacksRegisteredAfterTheFirstRecordsArrivedGetThem() {
        SSEStubProtocol.serve(["retry: 60000\ndata: a\n\n", "event: error\ndata: b\n\n"])
        let source = StubbedEventSource(url: "https://horizon.example.com/ledgers?cursor=now")
        self.source = source
        // The test occupies the main thread until the connection has delivered everything.
        let deadline = Date(timeIntervalSinceNow: 10)
        while source.recordedScheduledDelays.isEmpty, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.005)
        }
        let log = SynchronizedLog<String>()
        source.onOpen { response in log.append("open \(response?.statusCode ?? 0)") }
        source.onMessage { _, _, data in log.append("message \(data ?? "")") }
        source.addEventListener("error") { _, _, data in log.append("listener \(data ?? "")") }
        waitForEvents(["open 200", "message a", "listener b"], in: log)
    }

    func testRedirectIsFollowedAndNotReported() {
        SSEStubProtocol.serve(replies: [.redirect(to: "https://horizon.example.com/moved"),
                                        .unfinished(status: 200, chunks: ["data: a\n\n"])])
        let (_, log) = observedSource()
        waitForEvents(["open 200", "message a"], in: log)
        XCTAssertEqual(SSEStubProtocol.requestCount, 2)
    }

    func testErrorBeforeOnErrorIsRegisteredIsDeliveredOnce() {
        let thirdRequest = expectation(description: "third request")
        SSEStubProtocol.serve(replies: [.connectionLost(afterChunks: ["retry: 10\n\n"]),
                                        .unfinished(status: 503, chunks: []),
                                        .unfinished(status: 200, chunks: [])]) { count in
            if count == 3 { thirdRequest.fulfill() }
        }
        let source = StubbedEventSource(url: "https://horizon.example.com/ledgers?cursor=now")
        self.source = source
        wait(for: [thirdRequest], timeout: 10)

        let log = SynchronizedLog<String>()
        source.onError { error in log.append("first \(error?.code ?? 0)") }
        drainMainQueue()
        source.onError { error in log.append("second \(error?.code ?? 0)") }
        drainMainQueue()
        XCTAssertEqual(log.items, ["first \(NSURLErrorBadServerResponse)"])
    }

    func testCloseOfAnOpenConnectionReportsTheCancellation() {
        SSEStubProtocol.serve(replies: [.unfinished(status: 200, chunks: [])])
        let (source, log) = observedSource()
        waitForEvents(["open 200"], in: log)
        source.close()
        waitForEvents(["open 200", "error \(NSURLErrorCancelled)"], in: log)
        XCTAssertNil(source.lastScheduledReconnectDelay)
    }

    func testCallbacksOfAReplacedConnectionChangeNothing() throws {
        SSEStubProtocol.serve(replies: [.stream(status: 200, chunks: ["retry: 100\n\n", "id: 1\ndata: a\n\n"]),
                                        .unfinished(status: 200, chunks: [])])
        let (source, log) = observedSource()
        let session = try XCTUnwrap(source.urlSession)
        let task = try XCTUnwrap(source.task)
        waitForEvents(["open 200", "message a", "open 200"], in: log)
        XCTAssertFalse(source.task === task)

        sendLateCallbacks(to: source, session: session, task: task)
        XCTAssertEqual(source.readyState, .open)
        XCTAssertEqual(source.lastScheduledReconnectDelay, 100)
        XCTAssertEqual(log.items, ["open 200", "message a", "open 200"])
    }

    func testCallbacksOfAClosedConnectionChangeNothing() throws {
        SSEStubProtocol.serve(replies: [.unfinished(status: 200, chunks: [])])
        let (source, log) = observedSource()
        waitForEvents(["open 200"], in: log)
        let session = try XCTUnwrap(source.urlSession)
        let task = try XCTUnwrap(source.task)
        source.close()
        waitForEvents(["open 200", "error \(NSURLErrorCancelled)"], in: log)

        sendLateCallbacks(to: source, session: session, task: task)
        XCTAssertEqual(source.readyState, .closed)
        XCTAssertNil(source.lastScheduledReconnectDelay)
        XCTAssertEqual(log.items, ["open 200", "error \(NSURLErrorCancelled)"])
    }

    // MARK: - eventStream()

    func testEventStreamEndsWhenClosedDuringTheReconnectDelay() {
        let connectionEnded = expectation(description: "connection ended, reconnect scheduled")
        SSEStubProtocol.serve(["retry: 60000\n\n", "data: a\n\n"])
        let log = SynchronizedLog<String>()
        let (source, ended) = SSEStubProtocol.holdingReplies {
            let source = StubbedEventSource(url: "https://horizon.example.com/ledgers?cursor=now")
            source.onComplete = { connectionEnded.fulfill() }
            return (source, iterate(source, into: log))
        }
        self.source = source
        wait(for: [connectionEnded], timeout: 10)
        waitForEvents(["record a"], in: log)

        source.close()
        wait(for: [ended], timeout: 5)
        XCTAssertEqual(log.items, ["record a"])
    }

    func testEventStreamEndsAfterNoContentStatus() {
        SSEStubProtocol.serve(replies: [.stream(status: 200, chunks: ["retry: 10\n\n", "data: a\n\n"]),
                                        .stream(status: 204, chunks: [])])
        var ended = [XCTestExpectation]()
        let (source, log) = observedSource { ended.append(iterate($0, into: $1)) }
        wait(for: ended, timeout: 10)
        waitForEvents(["open 200", "record a"], in: log)
        XCTAssertEqual(source.readyState, .closed)
        XCTAssertEqual(source.lastScheduledReconnectDelay, 10)
        XCTAssertEqual(SSEStubProtocol.requestCount, 2)
    }

    func testEventStreamOfAClosedSourceEndsAtOnce() {
        let connectionEnded = expectation(description: "connection ended, reconnect scheduled")
        SSEStubProtocol.serve(["retry: 60000\n\n"])
        let source = SSEStubProtocol.holdingReplies {
            let source = StubbedEventSource(url: "https://horizon.example.com/ledgers?cursor=now")
            source.onComplete = { connectionEnded.fulfill() }
            return source
        }
        self.source = source
        wait(for: [connectionEnded], timeout: 10)
        source.close()
        let log = SynchronizedLog<String>()
        wait(for: [iterate(source, into: log)], timeout: 5)
        XCTAssertEqual(log.items, [])
    }

    func testEventStreamGoesOnAfterAFailedConnectionBesideOnError() {
        for registersOnErrorFirst in [true, false] {
            SSEStubProtocol.serve(replies: [.connectionLost(afterChunks: ["retry: 10\n\n", "data: a\n\n"]),
                                            .unfinished(status: 200, chunks: ["data: b\n\n"])])
            let errors = SynchronizedLog<Int>()
            let records = SynchronizedLog<String>()
            let (source, ended) = SSEStubProtocol.holdingReplies {
                let source = StubbedEventSource(url: "https://horizon.example.com/ledgers?cursor=now")
                if registersOnErrorFirst {
                    source.onError { error in errors.append(error?.code ?? 0) }
                }
                let ended = iterate(source, into: records)
                if !registersOnErrorFirst {
                    source.onError { error in errors.append(error?.code ?? 0) }
                }
                return (source, ended)
            }
            self.source = source
            waitForEvents(["record a", "record b"], in: records)
            XCTAssertEqual(errors.items, [NSURLErrorNetworkConnectionLost], "onError first: \(registersOnErrorFirst)")

            source.close()
            wait(for: [ended], timeout: 5)
        }
    }

    /// A source on the stub whose `onOpen`, `onMessage` and `onError` calls are logged in order.
    /// `configure` can replace callbacks before the stub answers.
    private func observedSource(configure: (StubbedEventSource, SynchronizedLog<String>) -> Void = { _, _ in })
        -> (StubbedEventSource, SynchronizedLog<String>) {
        let log = SynchronizedLog<String>()
        let source = SSEStubProtocol.holdingReplies {
            let source = StubbedEventSource(url: "https://horizon.example.com/ledgers?cursor=now")
            source.onOpen { response in log.append("open \(response?.statusCode ?? 0)") }
            source.onMessage { _, _, data in log.append("message \(data ?? "")") }
            source.onError { error in log.append("error \(error?.code ?? 0)") }
            configure(source, log)
            return source
        }
        self.source = source
        return (source, log)
    }

    /// Logs every record of `source.eventStream()`. The returned expectation is fulfilled when the
    /// iteration ends.
    private func iterate(_ source: StubbedEventSource, into log: SynchronizedLog<String>) -> XCTestExpectation {
        let ended = expectation(description: "eventStream() ended")
        let stream = source.eventStream()
        Task {
            for await record in stream {
                log.append("record \(record.data ?? "")")
            }
            ended.fulfill()
        }
        return ended
    }

    /// Calls every delegate method of a connection for `task`, as URLSession does for callbacks
    /// that were on their way when the connection was closed or replaced.
    private func sendLateCallbacks(to source: StubbedEventSource, session: URLSession, task: URLSessionDataTask) {
        for status in [200, 503, 204] {
            let response = HTTPURLResponse(url: source.url, statusCode: status, httpVersion: nil, headerFields: nil)!
            source.urlSession(session, dataTask: task, didReceive: response) { disposition in
                XCTAssertEqual(disposition, .cancel)
            }
        }
        source.urlSession(session, dataTask: task, didReceive: Data("data: late\n\n".utf8))
        source.urlSession(session, task: task, didCompleteWithError: URLError(.networkConnectionLost))
        source.urlSession(session, task: task, didCompleteWithError: URLError(.cancelled))
        source.urlSession(session, task: task, didCompleteWithError: nil)
        drainMainQueue()
    }

    /// Serves `replies` to consecutive connections and closes the source once the request after
    /// the last reply has started. Returns, per reply, the reconnect delay in milliseconds that
    /// the source scheduled after that connection and the measured time in seconds from the end
    /// of the connection to the start of the next request.
    private func observeReconnects(_ replies: [SSEReply]) throws -> [(scheduled: Int?, measured: TimeInterval)] {
        let measured = replies.count + 1
        let measuredRequest = expectation(description: "request \(measured)")
        SSEStubProtocol.serve(replies: replies) { count in
            if count == measured { measuredRequest.fulfill() }
        }
        let source = StubbedEventSource(url: "https://horizon.example.com/ledgers?cursor=now")
        self.source = source
        wait(for: [measuredRequest], timeout: 5)
        source.close()
        let requests = SSEStubProtocol.recordedRequestUptimes
        let completions = source.recordedCompletionUptimes
        let scheduled = source.recordedScheduledDelays
        guard requests.count > replies.count, completions.count >= replies.count, scheduled.count >= replies.count else {
            throw MissingReconnect(requests: requests.count, endedConnections: completions.count)
        }
        return replies.indices.map {
            (scheduled: scheduled[$0], measured: (Double(requests[$0 + 1]) - Double(completions[$0])) / Double(NSEC_PER_SEC))
        }
    }

    /// Streams `chunks` over one connection and returns, in order, every call of `onMessage` and of
    /// the listeners for `listeners` that the connection caused.
    private func callbacks(from chunks: [String], listeners: [String] = []) -> [Callback] {
        SSEStubProtocol.serve(chunks)
        let finished = expectation(description: "first connection finished")
        let log = SynchronizedLog<Callback>()
        let source = StubbedEventSource(url: "https://horizon.example.com/ledgers?cursor=now")
        self.source = source
        source.onComplete = { finished.fulfill() }
        source.onMessage { id, event, data in log.append(Callback("onMessage", id, event, data)) }
        for name in listeners {
            source.addEventListener(name) { id, event, data in log.append(Callback(name, id, event, data)) }
        }
        wait(for: [finished], timeout: 5)
        // The callbacks were queued on the main queue before the connection finished.
        drainMainQueue()
        return log.items
    }
}

extension XCTestCase {
    /// Waits, at most 10 seconds, until `log` holds as many entries as `expected` and the main queue has run once more, then
    /// compares the whole log with `expected`.
    func waitForEvents(_ expected: [String], in log: SynchronizedLog<String>,
                       file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date(timeIntervalSinceNow: 10)
        while log.items.count < expected.count, Date() < deadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.005))
        }
        drainMainQueue()
        XCTAssertEqual(log.items, expected, file: file, line: line)
    }

    /// Returns after every block that is on the main queue now has run.
    func drainMainQueue() {
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 5)
    }
}

private struct MissingReconnect: Error {
    let requests: Int
    let endedConnections: Int
}

private struct Callback: Equatable {
    let handler: String
    let id: String?
    let event: String?
    let data: String?

    init(_ handler: String, _ id: String?, _ event: String?, _ data: String?) {
        (self.handler, self.id, self.event, self.data) = (handler, id, event, data)
    }
}

/// Collects what callbacks of several threads receive, in order.
final class SynchronizedLog<Element: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = [Element]()

    func append(_ element: Element) {
        lock.lock()
        stored.append(element)
        lock.unlock()
    }

    var items: [Element] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}
