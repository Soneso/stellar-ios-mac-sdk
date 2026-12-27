//
//  StreamingHelperUnitTests.swift
//  stellarsdk
//
//  Created by Claude Code
//  Copyright © 2026 Soneso. All rights reserved.
//

import XCTest
@testable import stellarsdk

/// A StreamingHelper whose connections load through `SSEStubProtocol`.
final class StubbedStreamingHelper: StreamingHelper, @unchecked Sendable {
    private(set) var sources = [StubbedEventSource]()
    var source: StubbedEventSource? { sources.last }
    /// Runs on `streamFrom` each time it has set a callback of the source, with its name.
    var whenCallbackSet: ((String) -> Void)?

    override func newEventSource(requestUrl: String) -> EventSource {
        let source = StubbedEventSource(unconnected: requestUrl, headers: [:])
        source.whenCallbackSet = whenCallbackSet
        sources.append(source)
        return source
    }
}

/// An EventSource whose connections never start.
final class IdleEventSource: EventSource, @unchecked Sendable {
    override func resumeSession() {}
}

/// A StreamingHelper whose connections never start: a request that is closed at once can reach the
/// stub late and take a reply of the next test.
final class IdleStreamingHelper: StreamingHelper, @unchecked Sendable {
    private(set) var source: IdleEventSource?
    /// Runs on `streamFrom` while it creates the source.
    var whileCreating: (() -> Void)?

    override func newEventSource(requestUrl: String) -> EventSource {
        let source = IdleEventSource(unconnected: requestUrl, headers: [:])
        self.source = source
        whileCreating?()
        return source
    }
}

class StreamingHelperUnitTests: XCTestCase {

    // MARK: - Errors from the connection to the app

    private let dataUrl = "https://horizon.example.com/accounts/GABC/data/key"

    func testErrorStatusesReachTheAppAsTheirHorizonRequestError() {
        let document = "{\"type\": \"stale_history\", \"title\": \"Historical DB Is Too Stale\", \"status\": 503}"
        let (item, helper, log) = openDataStream([.stream(status: 200, chunks: ["retry: 10\n\n"]),
                                                  .unfinished(status: 429, chunks: []),
                                                  .stream(status: 503, chunks: [document]),
                                                  .stream(status: 404, chunks: []),
                                                  .stream(status: 502, chunks: []),
                                                  .unfinished(status: 200, chunks: [])])
        waitForEvents(["open",
                       "error rateLimitExceeded(message: \"The server answered with HTTP status 429\", horizonErrorResponse: nil)",
                       "error staleHistory(message: \"The server answered with HTTP status 503\", horizonErrorResponse: nil)",
                       "error notFound(message: \"The server answered with HTTP status 404\", horizonErrorResponse: nil)",
                       "error requestFailed(message: \"The server answered with HTTP status 502\", horizonErrorResponse: nil)",
                       "open"], in: log)
        XCTAssertEqual(helper.source?.recordedScheduledDelays, [10, 1000, 1000, 1000, 1000])
        item.closeStream()
    }

    func testFailedConnectionsReachTheAppWithUrlAndReason() {
        let (item, helper, log) = openDataStream([
            .connectionLost(afterChunks: ["retry: 10\n\n", "id: 1\ndata: {\"value\": \"YQ==\"}\n\n"]),
            .connectionError,
            .unfinished(status: 200, chunks: ["id: 2\ndata: {\"value\": \"Yg==\"}\n\n"])])
        waitForEvents(["open", "response 1 YQ==", streamError(.networkConnectionLost), streamError(.cannotConnectToHost),
                       "open", "response 2 Yg=="], in: log)
        XCTAssertEqual(helper.source?.recordedScheduledDelays, [1000, 1000])
        item.closeStream()
    }

    func testOrderlyEndOfAConnectionReportsNoError() {
        let (item, helper, log) = openDataStream([
            .stream(status: 200, chunks: ["retry: 10\n\n", "id: 1\ndata: {\"value\": \"YQ==\"}\n\n"]),
            .stream(status: 200, chunks: []),
            .stream(status: 200, chunks: ["retry: 10\nevent: close\ndata: \"byebye\"\n\n"]),
            .unfinished(status: 200, chunks: [])])
        waitForEvents(["open", "response 1 YQ==", "open", "open", "open"], in: log)
        XCTAssertEqual(helper.source?.recordedScheduledDelays, [10, 10, 10])
        item.closeStream()
    }

    func testErrorEventOfHorizonReachesTheAppOnce() {
        let (item, helper, log) = openDataStream([
            .stream(status: 200, chunks: ["retry: 10\nevent: open\ndata: \"hello\"\n\n",
                                          "event: error\ndata: Rate limit exceeded\n\n"]),
            .unfinished(status: 200, chunks: [])])
        waitForEvents(["open", "error errorOnStreamReceive(message: \"Rate limit exceeded\")", "open"], in: log)
        XCTAssertEqual(helper.source?.recordedScheduledDelays, [10])
        item.closeStream()
    }

    func testEveryStreamItemPassesTheErrorOnUnwrapped() {
        for startStream in everyStreamItem() {
            SSEStubProtocol.serve(replies: [.stream(status: 404, chunks: [])])
            let helper = StubbedStreamingHelper()
            let log = SynchronizedLog<String>()
            let item = SSEStubProtocol.holdingReplies { startStream(helper, log) }
            waitForEvents(["error notFound(message: \"The server answered with HTTP status 404\", horizonErrorResponse: nil)"],
                          in: log)
            withExtendedLifetime(item) { helper.close() }
        }
    }

    func testNothingArrivesAfterCloseStreamWhileAnErrorWaits() throws {
        for reply in [SSEReply.stream(status: 404, chunks: []), .stream(status: 503, chunks: []), .connectionError] {
            let (item, helper, log) = openDataStream([reply])
            let source = try XCTUnwrap(helper.source)
            // The test occupies the main thread, so the error stays on the main queue until the stream is closed.
            let deadline = Date(timeIntervalSinceNow: 10)
            while source.recordedScheduledDelays.isEmpty, Date() < deadline {
                Thread.sleep(forTimeInterval: 0.005)
            }
            XCTAssertEqual(source.recordedScheduledDelays, [3000])
            item.closeStream()
            drainMainQueue()
            XCTAssertEqual(log.items, [], "\(reply)")
        }
    }

    func testRequestErrorsCarryTheDocumentOfHorizon() async {
        URLProtocol.registerClass(ServerMock.self)
        defer {
            ServerMock.removeAll()
            URLProtocol.unregisterClass(ServerMock.self)
        }
        let cases = [400: "badRequest", 401: "unauthorized", 403: "forbidden", 404: "notFound", 406: "notAcceptable",
                     409: "duplicate", 410: "beforeHistory", 413: "payloadTooLarge", 429: "rateLimitExceeded",
                     500: "internalServerError", 501: "notImplemented", 503: "staleHistory", 504: "timeout",
                     204: "requestFailed", 502: "requestFailed"]
        for (status, name) in cases {
            for body in ["{\"type\": \"t\", \"title\": \"Title \(status)\", \"status\": \(status)}", "no document"] {
                ServerMock.removeAll()
                ServerMock.add(mock: RequestMock(host: "horizon.example.com", path: "*", httpMethod: "GET",
                                                 statusCode: status) { _, _ in body })
                let result = await ServiceHelper(baseURL: "https://horizon.example.com").GETRequestWithPath(path: "/x")
                guard case .failure(let error) = result, let payload = Mirror(reflecting: error).children.first else {
                    XCTFail("status \(status) is no failure")
                    continue
                }
                XCTAssertEqual(payload.label, name)
                let values = Mirror(reflecting: payload.value).children.map { $0.value }
                let namesStatus = name == "requestFailed" && body == "no document"
                XCTAssertEqual((values.first ?? payload.value) as? String,
                               namesStatus ? "The server answered with HTTP status \(status): no document" : body)
                let document = values.compactMap { $0 as? ErrorResponse }.first
                let expectsDocument = status != 401 && body != "no document"
                XCTAssertEqual(document?.title, expectsDocument ? "Title \(status)" : nil)
            }
        }
    }

    func testStatusWithoutItsOwnCaseIsNamedUnlessTheBodyIsJson() async {
        let page = "<html><head><title>502 Bad Gateway</title></head></html>"
        let anchorError = "{\"error\": \"The amount is too low\"}"
        let document = "{\"type\": \"t\", \"title\": \"Bad Gateway\", \"status\": 502}"
        let notUTF8 = Data([0xff])
        let cases: [(status: Int, body: Data, message: String, title: String?)] = [
            (502, Data(page.utf8), "The server answered with HTTP status 502: \(page)", nil),
            (502, Data(), "The server answered with HTTP status 502", nil),
            (520, Data("error code: 520".utf8), "The server answered with HTTP status 520: error code: 520", nil),
            (502, notUTF8, "The server answered with HTTP status 502: \(HTTPURLResponse.localizedString(forStatusCode: 502))", nil),
            (422, Data(anchorError.utf8), anchorError, nil),
            (502, Data("\"Bad Gateway\"".utf8), "\"Bad Gateway\"", nil),
            (502, Data(document.utf8), document, "Bad Gateway")]
        for (status, body, message, title) in cases {
            let result = await whileServing(status: status, body: body) {
                await StellarSDK(withHorizonUrl: "https://horizon.example.com").accounts.getAccountDetails(accountId: "GABC")
            }
            guard case .failure(.requestFailed(let receivedMessage, let receivedDocument)) = result else {
                XCTFail("expected requestFailed for \(message), got \(result)")
                continue
            }
            XCTAssertEqual(receivedMessage, message)
            XCTAssertEqual(receivedDocument?.title, title, message)
        }
    }

    func testAnchorErrorWithAStatusWithoutItsOwnCaseReachesTheAppAsItsText() async {
        let result = await whileServing(status: 422, body: Data("{\"error\": \"The amount is too low\"}".utf8)) {
            await InteractiveService(serviceAddress: "https://horizon.example.com").info()
        }
        guard case .failure(.anchorError(let message)) = result else {
            return XCTFail("expected anchorError, got \(result)")
        }
        XCTAssertEqual(message, "The amount is too low")
    }

    /// Runs `request` while horizon.example.com answers every GET with `status` and `body`.
    private func whileServing<Response>(status: Int, body: Data, _ request: () async -> Response) async -> Response {
        URLProtocol.registerClass(ServerMock.self)
        defer {
            ServerMock.removeAll()
            URLProtocol.unregisterClass(ServerMock.self)
        }
        let mock = RequestMock(host: "horizon.example.com", path: "*", httpMethod: "GET", statusCode: status) { _, _ in nil }
        mock.bodyData = body
        ServerMock.add(mock: mock)
        return await request()
    }

    // MARK: - Lifetime of the connections

    func testReleasedStreamItemClosesItsConnection() throws {
        for startStream in everyStreamItem() {
            SSEStubProtocol.serve(replies: [.unfinished(status: 200, chunks: [])])
            let log = SynchronizedLog<String>()
            var helper: StubbedStreamingHelper? = StubbedStreamingHelper()
            var item = helper.map { helper in SSEStubProtocol.holdingReplies { startStream(helper, log) } }
            waitForEvents(["open"], in: log)
            let source = try XCTUnwrap(helper?.source)
            XCTAssertNotNil(source.urlSession)

            weak var releasedItem: AnyObject?
            releasedItem = item
            helper = nil
            item = nil
            XCTAssertNil(releasedItem)
            XCTAssertNil(source.urlSession)
            drainMainQueue()
            XCTAssertEqual(log.items, ["open"])
        }
    }

    func testCloseStreamClosesEveryConnectionOfTheItem() {
        let (item, helper, first) = openDataStream([.unfinished(status: 200, chunks: ["id: 1\ndata: {\"value\": \"YQ==\"}\n\n"])])
        let second = SynchronizedLog<String>()
        SSEStubProtocol.holdingReplies { item.onReceive(response: logging(second)) }
        waitForEvents(["open", "response 1 YQ=="], in: first)
        waitForEvents(["open", "response 1 YQ=="], in: second)
        XCTAssertEqual(helper.sources.compactMap { $0.urlSession }.count, 2)

        item.closeStream()
        XCTAssertEqual(helper.sources.compactMap { $0.urlSession }.count, 0)
        drainMainQueue()
        XCTAssertEqual(first.items, ["open", "response 1 YQ=="])
        XCTAssertEqual(second.items, ["open", "response 1 YQ=="])
    }

    func testOnReceiveAfterCloseStreamOpensNoConnection() {
        let (item, helper, log) = openDataStream([.unfinished(status: 200, chunks: [])])
        waitForEvents(["open"], in: log)
        item.closeStream()

        item.onReceive(response: logging(log))
        XCTAssertEqual(helper.sources.count, 1)
        drainMainQueue()
        XCTAssertEqual(log.items, ["open"])
        XCTAssertEqual(SSEStubProtocol.requestCount, 1)
    }

    func testCloseStreamDuringOnReceiveLeavesNoConnectionOpen() throws {
        let helper = IdleStreamingHelper()
        let item = AccountDataStreamItem(requestUrl: dataUrl, streamingHelper: helper)
        let closing = DispatchGroup()
        helper.whileCreating = {
            let started = DispatchSemaphore(value: 0)
            DispatchQueue.global().async(group: closing) {
                started.signal()
                item.closeStream()
            }
            XCTAssertEqual(started.wait(timeout: .now() + 10), .success)
            XCTAssertEqual(closing.wait(timeout: .now() + 0.2), .timedOut,
                           "closeStream() finished while onReceive was between its check and storing the source")
        }
        item.onReceive { _ in }
        XCTAssertEqual(closing.wait(timeout: .now() + 10), .success)
        XCTAssertNil(try XCTUnwrap(helper.source).urlSession)
    }

    func testCloseStreamBeforeTheSourceConnectsLeavesNoConnectionOpen() throws {
        SSEStubProtocol.serve(replies: [.unfinished(status: 200, chunks: [])])
        let helper = StubbedStreamingHelper()
        let item = AccountDataStreamItem(requestUrl: dataUrl, streamingHelper: helper)
        helper.whenCallbackSet = { _ in item.closeStream() }
        item.onReceive { _ in }
        XCTAssertNil(try XCTUnwrap(helper.source).urlSession)
    }

    func testNewEventSourceIsNotConnected() {
        // A closed port of this machine.
        let source = StreamingHelper().newEventSource(requestUrl: "http://127.0.0.1:9/ledgers")
        XCTAssertNil(source.urlSession)
        XCTAssertEqual(source.readyState, .closed)
        source.close()
    }

    func testAnswerCannotArriveBeforeTheCallbacksAreSet() {
        SSEStubProtocol.serve(replies: [.unfinished(status: 200, chunks: ["id: 1\ndata: {\"value\": \"YQ==\"}\n\n"])])
        let helper = StubbedStreamingHelper()
        var callbacks = Set<String>()
        helper.whenCallbackSet = { [unowned helper] name in
            callbacks.insert(name)
            XCTAssertNil(helper.source?.urlSession, "connected before \(name) was set")
            XCTAssertEqual(SSEStubProtocol.requestCount, 0, "requested before \(name) was set")
        }
        let item = AccountDataStreamItem(requestUrl: dataUrl, streamingHelper: helper)
        let log = SynchronizedLog<String>()
        item.onReceive(response: logging(log))
        XCTAssertEqual(callbacks, ["onOpen", "onError", "error", "onMessage"])
        waitForEvents(["open", "response 1 YQ=="], in: log)
        item.closeStream()
    }

    /// Per kind of stream item a function that opens its stream with the helper, logs what arrives
    /// and returns the item.
    private func everyStreamItem() -> [(StreamingHelper, SynchronizedLog<String>) -> AnyObject] {
        let url = "https://horizon.example.com/resource"
        return [
            { let item = AccountDataStreamItem(requestUrl: url, streamingHelper: $0); item.onReceive(response: self.logging($1)); return item },
            { let item = AccountStreamItem(requestUrl: url, streamingHelper: $0); item.onReceive(response: self.logging($1)); return item },
            { let item = EffectsStreamItem(requestUrl: url, streamingHelper: $0); item.onReceive(response: self.logging($1)); return item },
            { let item = LedgersStreamItem(requestUrl: url, streamingHelper: $0); item.onReceive(response: self.logging($1)); return item },
            { let item = LiquidityPoolTradesStreamItem(requestUrl: url, streamingHelper: $0); item.onReceive(response: self.logging($1)); return item },
            { let item = OffersStreamItem(requestUrl: url, streamingHelper: $0); item.onReceive(response: self.logging($1)); return item },
            { let item = OperationsStreamItem(requestUrl: url, streamingHelper: $0); item.onReceive(response: self.logging($1)); return item },
            { let item = OrderbookStreamItem(requestUrl: url, streamingHelper: $0); item.onReceive(response: self.logging($1)); return item },
            { let item = TradesStreamItem(requestUrl: url, streamingHelper: $0); item.onReceive(response: self.logging($1)); return item },
            { let item = TransactionsStreamItem(requestUrl: url, streamingHelper: $0); item.onReceive(response: self.logging($1)); return item }
        ]
    }

    /// Opens an account data stream on the stub and logs what the app receives, in order.
    private func openDataStream(_ replies: [SSEReply]) -> (AccountDataStreamItem, StubbedStreamingHelper, SynchronizedLog<String>) {
        SSEStubProtocol.serve(replies: replies)
        let helper = StubbedStreamingHelper()
        let item = AccountDataStreamItem(requestUrl: dataUrl, streamingHelper: helper)
        let log = SynchronizedLog<String>()
        SSEStubProtocol.holdingReplies { item.onReceive(response: logging(log)) }
        return (item, helper, log)
    }

    private func logging<Record>(_ log: SynchronizedLog<String>) -> StreamResponseEnum<Record>.ResponseClosure {
        return { response in
            switch response {
            case .open:
                log.append("open")
            case .response(let id, let data):
                log.append("response \(id) \((data as? DataForAccountResponse)?.value ?? "")")
            case .error(let error):
                log.append("error \(error.map { String(describing: $0) } ?? "nil")")
            }
        }
    }

    /// The log entry for a connection of `openDataStream` that failed with `code`.
    private func streamError(_ code: URLError.Code) -> String {
        let reason = URLError(code).localizedDescription
        let error = HorizonRequestError.errorOnStreamReceive(message: "Error from Horizon on stream with url \(dataUrl): \(reason)")
        return "error \(error)"
    }

    // MARK: - StreamingHelper Direct Tests

    func testStreamingHelperInitialization() {
        let helper = StreamingHelper()
        XCTAssertNotNil(helper)
        helper.close()
    }

    func testStreamingHelperClose() {
        let helper = StreamingHelper()
        helper.close()
        // Helper should be closed without error
    }

    func testStreamingHelperCloseIdempotency() {
        // Test that multiple close calls are safe
        let helper = StreamingHelper()
        helper.close()
        helper.close()
        helper.close()
        // Should not crash on multiple close() calls
    }

    func testStreamingHelperSendableConformance() {
        // Test that StreamingHelper conforms to Sendable
        let helper = StreamingHelper()

        // Verify Sendable conformance by using in concurrent context
        let expectation = XCTestExpectation(description: "Sendable test")

        Task {
            let _: Sendable = helper
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1.0)
        helper.close()
    }

    func testStreamingHelperCanBeCreatedMultipleTimes() {
        // Verify multiple instances can be created and managed independently
        let helper1 = StreamingHelper()
        let helper2 = StreamingHelper()
        let helper3 = StreamingHelper()

        XCTAssertNotNil(helper1)
        XCTAssertNotNil(helper2)
        XCTAssertNotNil(helper3)

        // Each instance is independent
        helper1.close()
        helper2.close()
        helper3.close()
    }

    func testStreamingHelperCloseAfterStreamFromDoesNotCrash() {
        let helper = StreamingHelper()

        // Start a stream with a callback
        helper.streamFrom(requestUrl: "https://horizon-testnet.stellar.org/ledgers?cursor=now") { _ in
            // Ignore response
        }

        // Close immediately after starting stream
        helper.close()
        // Should not crash
    }

    func testStreamingHelperThreadSafety() {
        // Test thread safety by closing from multiple threads
        let helper = StreamingHelper()
        let group = DispatchGroup()

        for _ in 0..<10 {
            group.enter()
            DispatchQueue.global().async {
                helper.close()
                group.leave()
            }
        }

        let result = group.wait(timeout: .now() + 5.0)
        XCTAssertEqual(result, .success, "Thread safety test should complete without deadlock")
    }

    func testStreamingHelperCloseBeforeStreamFrom() {
        // Test that close before streamFrom is safe
        let helper = StreamingHelper()
        helper.close()
        // Should not crash when closed without ever starting a stream
    }

    // MARK: - EffectsFactory Direct Tests

    func testEffectsFactoryAccountCreatedEffect() throws {
        let factory = EffectsFactory()

        let jsonData = """
        {
            "_links": {
                "operation": {"href": "https://horizon.stellar.org/operations/12345"},
                "precedes": {"href": "https://horizon.stellar.org/effects?cursor=12345&order=asc"},
                "succeeds": {"href": "https://horizon.stellar.org/effects?cursor=12345&order=desc"}
            },
            "id": "12345-1",
            "paging_token": "12345-1",
            "account": "GDWGJSTUVRNFTR7STPUUHFWQYAN6KBVWCZT2YN7MY276GCSSXSWPS6JY",
            "type": "account_created",
            "type_i": 0,
            "created_at": "2023-01-15T10:00:00Z",
            "starting_balance": "10000.0000000"
        }
        """.data(using: .utf8)!

        let effect = try factory.effectFromData(data: jsonData)

        XCTAssertTrue(effect is AccountCreatedEffectResponse)
        XCTAssertEqual(effect.id, "12345-1")
        XCTAssertEqual(effect.account, "GDWGJSTUVRNFTR7STPUUHFWQYAN6KBVWCZT2YN7MY276GCSSXSWPS6JY")
        XCTAssertEqual(effect.effectType, .accountCreated)

        if let accountCreatedEffect = effect as? AccountCreatedEffectResponse {
            XCTAssertEqual(accountCreatedEffect.startingBalance, "10000.0000000")
        } else {
            XCTFail("Expected AccountCreatedEffectResponse")
        }
    }

    func testEffectsFactoryAccountRemovedEffect() throws {
        let factory = EffectsFactory()

        let jsonData = """
        {
            "_links": {
                "operation": {"href": "https://horizon.stellar.org/operations/12345"},
                "precedes": {"href": "https://horizon.stellar.org/effects?cursor=12345&order=asc"},
                "succeeds": {"href": "https://horizon.stellar.org/effects?cursor=12345&order=desc"}
            },
            "id": "12345-2",
            "paging_token": "12345-2",
            "account": "GDWGJSTUVRNFTR7STPUUHFWQYAN6KBVWCZT2YN7MY276GCSSXSWPS6JY",
            "type": "account_removed",
            "type_i": 1,
            "created_at": "2023-01-15T10:00:00Z"
        }
        """.data(using: .utf8)!

        let effect = try factory.effectFromData(data: jsonData)

        XCTAssertTrue(effect is AccountRemovedEffectResponse)
        XCTAssertEqual(effect.effectType, .accountRemoved)
    }

    func testEffectsFactorySignerCreatedEffect() throws {
        let factory = EffectsFactory()

        let jsonData = """
        {
            "_links": {
                "operation": {"href": "https://horizon.stellar.org/operations/12345"},
                "precedes": {"href": "https://horizon.stellar.org/effects?cursor=12345&order=asc"},
                "succeeds": {"href": "https://horizon.stellar.org/effects?cursor=12345&order=desc"}
            },
            "id": "12345-3",
            "paging_token": "12345-3",
            "account": "GDWGJSTUVRNFTR7STPUUHFWQYAN6KBVWCZT2YN7MY276GCSSXSWPS6JY",
            "type": "signer_created",
            "type_i": 10,
            "created_at": "2023-01-15T10:00:00Z",
            "weight": 1,
            "public_key": "GBIA4FH6TV64KSPDAJCNUQSM7PFL4ILGUVJDPCLUOPJ7ONMKBBVUQHRO",
            "key": ""
        }
        """.data(using: .utf8)!

        let effect = try factory.effectFromData(data: jsonData)

        XCTAssertTrue(effect is SignerCreatedEffectResponse)
        XCTAssertEqual(effect.effectType, .signerCreated)

        if let signerEffect = effect as? SignerCreatedEffectResponse {
            XCTAssertEqual(signerEffect.weight, 1)
            XCTAssertEqual(signerEffect.publicKey, "GBIA4FH6TV64KSPDAJCNUQSM7PFL4ILGUVJDPCLUOPJ7ONMKBBVUQHRO")
        } else {
            XCTFail("Expected SignerCreatedEffectResponse")
        }
    }

    func testEffectsFactoryTrustlineCreatedEffect() throws {
        let factory = EffectsFactory()

        let jsonData = """
        {
            "_links": {
                "operation": {"href": "https://horizon.stellar.org/operations/12345"},
                "precedes": {"href": "https://horizon.stellar.org/effects?cursor=12345&order=asc"},
                "succeeds": {"href": "https://horizon.stellar.org/effects?cursor=12345&order=desc"}
            },
            "id": "12345-4",
            "paging_token": "12345-4",
            "account": "GDWGJSTUVRNFTR7STPUUHFWQYAN6KBVWCZT2YN7MY276GCSSXSWPS6JY",
            "type": "trustline_created",
            "type_i": 20,
            "created_at": "2023-01-15T10:00:00Z",
            "asset_type": "credit_alphanum4",
            "asset_code": "USD",
            "asset_issuer": "GBIA4FH6TV64KSPDAJCNUQSM7PFL4ILGUVJDPCLUOPJ7ONMKBBVUQHRO",
            "limit": "1000000.0000000"
        }
        """.data(using: .utf8)!

        let effect = try factory.effectFromData(data: jsonData)

        XCTAssertTrue(effect is TrustlineCreatedEffectResponse)
        XCTAssertEqual(effect.effectType, .trustlineCreated)

        if let trustlineEffect = effect as? TrustlineCreatedEffectResponse {
            XCTAssertEqual(trustlineEffect.assetCode, "USD")
            XCTAssertEqual(trustlineEffect.assetIssuer, "GBIA4FH6TV64KSPDAJCNUQSM7PFL4ILGUVJDPCLUOPJ7ONMKBBVUQHRO")
            XCTAssertEqual(trustlineEffect.limit, "1000000.0000000")
        } else {
            XCTFail("Expected TrustlineCreatedEffectResponse")
        }
    }

    func testEffectsFactoryTradeEffect() throws {
        let factory = EffectsFactory()

        let jsonData = """
        {
            "_links": {
                "operation": {"href": "https://horizon.stellar.org/operations/12345"},
                "precedes": {"href": "https://horizon.stellar.org/effects?cursor=12345&order=asc"},
                "succeeds": {"href": "https://horizon.stellar.org/effects?cursor=12345&order=desc"}
            },
            "id": "12345-5",
            "paging_token": "12345-5",
            "account": "GDWGJSTUVRNFTR7STPUUHFWQYAN6KBVWCZT2YN7MY276GCSSXSWPS6JY",
            "type": "trade",
            "type_i": 33,
            "created_at": "2023-01-15T10:00:00Z",
            "seller": "GBIA4FH6TV64KSPDAJCNUQSM7PFL4ILGUVJDPCLUOPJ7ONMKBBVUQHRO",
            "offer_id": "12345",
            "sold_amount": "100.0000000",
            "sold_asset_type": "credit_alphanum4",
            "sold_asset_code": "USD",
            "sold_asset_issuer": "GBIA4FH6TV64KSPDAJCNUQSM7PFL4ILGUVJDPCLUOPJ7ONMKBBVUQHRO",
            "bought_amount": "50.0000000",
            "bought_asset_type": "native"
        }
        """.data(using: .utf8)!

        let effect = try factory.effectFromData(data: jsonData)

        XCTAssertTrue(effect is TradeEffectResponse)
        XCTAssertEqual(effect.effectType, .tradeEffect)

        if let tradeEffect = effect as? TradeEffectResponse {
            XCTAssertEqual(tradeEffect.seller, "GBIA4FH6TV64KSPDAJCNUQSM7PFL4ILGUVJDPCLUOPJ7ONMKBBVUQHRO")
            XCTAssertEqual(tradeEffect.offerId, "12345")
            XCTAssertEqual(tradeEffect.soldAmount, "100.0000000")
            XCTAssertEqual(tradeEffect.boughtAmount, "50.0000000")
        } else {
            XCTFail("Expected TradeEffectResponse")
        }
    }

    func testEffectsFactoryUnknownType() {
        let factory = EffectsFactory()

        let jsonData = """
        {
            "_links": {
                "operation": {"href": "https://horizon.stellar.org/operations/12345"},
                "precedes": {"href": "https://horizon.stellar.org/effects?cursor=12345&order=asc"},
                "succeeds": {"href": "https://horizon.stellar.org/effects?cursor=12345&order=desc"}
            },
            "id": "12345-6",
            "paging_token": "12345-6",
            "account": "GDWGJSTUVRNFTR7STPUUHFWQYAN6KBVWCZT2YN7MY276GCSSXSWPS6JY",
            "type": "unknown_effect_type",
            "type_i": 9999,
            "created_at": "2023-01-15T10:00:00Z"
        }
        """.data(using: .utf8)!

        XCTAssertThrowsError(try factory.effectFromData(data: jsonData)) { error in
            if let horizonError = error as? HorizonRequestError {
                switch horizonError {
                case .parsingResponseFailed(let message):
                    XCTAssertTrue(message.contains("Unknown effect type"))
                default:
                    XCTFail("Expected parsingResponseFailed error")
                }
            } else {
                XCTFail("Expected HorizonRequestError")
            }
        }
    }

    func testEffectsFactoryInvalidJSON() {
        let factory = EffectsFactory()

        let invalidJSON = "{ not valid json".data(using: .utf8)!

        XCTAssertThrowsError(try factory.effectFromData(data: invalidJSON)) { error in
            // The factory wraps errors as HorizonRequestError.parsingResponseFailed
            if let horizonError = error as? HorizonRequestError {
                switch horizonError {
                case .parsingResponseFailed:
                    // Expected
                    break
                default:
                    XCTFail("Expected parsingResponseFailed error, got \(horizonError)")
                }
            } else {
                // Some JSON errors might be thrown directly
                XCTAssertNotNil(error)
            }
        }
    }

    func testEffectsFactoryMissingTypeField() {
        let factory = EffectsFactory()

        let jsonData = """
        {
            "_links": {
                "operation": {"href": "https://horizon.stellar.org/operations/12345"}
            },
            "id": "12345-7",
            "paging_token": "12345-7",
            "account": "GDWGJSTUVRNFTR7STPUUHFWQYAN6KBVWCZT2YN7MY276GCSSXSWPS6JY",
            "type": "account_created",
            "created_at": "2023-01-15T10:00:00Z"
        }
        """.data(using: .utf8)!

        // Missing type_i field
        XCTAssertThrowsError(try factory.effectFromData(data: jsonData)) { error in
            XCTAssertTrue(error is HorizonRequestError)
        }
    }

    func testEffectsFactorySendableConformance() {
        let factory = EffectsFactory()

        // Verify Sendable conformance
        let expectation = XCTestExpectation(description: "Sendable test")

        Task {
            let _: Sendable = factory
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1.0)
    }

    // MARK: - OperationsFactory Direct Tests

    func testOperationsFactoryPaymentOperation() throws {
        let factory = OperationsFactory()

        let jsonData = """
        {
            "_links": {
                "effects": {"href": "https://horizon.stellar.org/operations/12345/effects", "templated": true},
                "precedes": {"href": "https://horizon.stellar.org/operations?cursor=12345&order=asc"},
                "self": {"href": "https://horizon.stellar.org/operations/12345"},
                "succeeds": {"href": "https://horizon.stellar.org/operations?cursor=12345&order=desc"},
                "transaction": {"href": "https://horizon.stellar.org/transactions/abc123"}
            },
            "id": "12345",
            "paging_token": "12345",
            "source_account": "GDWGJSTUVRNFTR7STPUUHFWQYAN6KBVWCZT2YN7MY276GCSSXSWPS6JY",
            "type": "payment",
            "type_i": 1,
            "created_at": "2023-01-15T10:00:00Z",
            "transaction_hash": "abc123def456789",
            "transaction_successful": true,
            "from": "GDWGJSTUVRNFTR7STPUUHFWQYAN6KBVWCZT2YN7MY276GCSSXSWPS6JY",
            "to": "GBIA4FH6TV64KSPDAJCNUQSM7PFL4ILGUVJDPCLUOPJ7ONMKBBVUQHRO",
            "amount": "100.0000000",
            "asset_type": "native"
        }
        """.data(using: .utf8)!

        let operation = try factory.operationFromData(data: jsonData)

        XCTAssertTrue(operation is PaymentOperationResponse)
        XCTAssertEqual(operation.id, "12345")
        XCTAssertEqual(operation.operationTypeString, "payment")

        if let payment = operation as? PaymentOperationResponse {
            XCTAssertEqual(payment.from, "GDWGJSTUVRNFTR7STPUUHFWQYAN6KBVWCZT2YN7MY276GCSSXSWPS6JY")
            XCTAssertEqual(payment.to, "GBIA4FH6TV64KSPDAJCNUQSM7PFL4ILGUVJDPCLUOPJ7ONMKBBVUQHRO")
            XCTAssertEqual(payment.amount, "100.0000000")
            XCTAssertEqual(payment.assetType, "native")
        } else {
            XCTFail("Expected PaymentOperationResponse")
        }
    }

    func testOperationsFactoryCreateAccountOperation() throws {
        let factory = OperationsFactory()

        let jsonData = """
        {
            "_links": {
                "effects": {"href": "https://horizon.stellar.org/operations/12345/effects", "templated": true},
                "precedes": {"href": "https://horizon.stellar.org/operations?cursor=12345&order=asc"},
                "self": {"href": "https://horizon.stellar.org/operations/12345"},
                "succeeds": {"href": "https://horizon.stellar.org/operations?cursor=12345&order=desc"},
                "transaction": {"href": "https://horizon.stellar.org/transactions/abc123"}
            },
            "id": "12346",
            "paging_token": "12346",
            "source_account": "GDWGJSTUVRNFTR7STPUUHFWQYAN6KBVWCZT2YN7MY276GCSSXSWPS6JY",
            "type": "create_account",
            "type_i": 0,
            "created_at": "2023-01-15T10:00:00Z",
            "transaction_hash": "abc123def456789",
            "transaction_successful": true,
            "account": "GBIA4FH6TV64KSPDAJCNUQSM7PFL4ILGUVJDPCLUOPJ7ONMKBBVUQHRO",
            "funder": "GDWGJSTUVRNFTR7STPUUHFWQYAN6KBVWCZT2YN7MY276GCSSXSWPS6JY",
            "starting_balance": "10000.0000000"
        }
        """.data(using: .utf8)!

        let operation = try factory.operationFromData(data: jsonData)

        XCTAssertTrue(operation is AccountCreatedOperationResponse)
        XCTAssertEqual(operation.operationTypeString, "create_account")

        if let createAccount = operation as? AccountCreatedOperationResponse {
            XCTAssertEqual(createAccount.account, "GBIA4FH6TV64KSPDAJCNUQSM7PFL4ILGUVJDPCLUOPJ7ONMKBBVUQHRO")
            XCTAssertEqual(createAccount.funder, "GDWGJSTUVRNFTR7STPUUHFWQYAN6KBVWCZT2YN7MY276GCSSXSWPS6JY")
            XCTAssertEqual(createAccount.startingBalance, Decimal(string: "10000.0000000"))
        } else {
            XCTFail("Expected AccountCreatedOperationResponse")
        }
    }

    func testOperationsFactoryManageBuyOfferOperation() throws {
        let factory = OperationsFactory()

        let jsonData = """
        {
            "_links": {
                "effects": {"href": "https://horizon.stellar.org/operations/12345/effects", "templated": true},
                "precedes": {"href": "https://horizon.stellar.org/operations?cursor=12345&order=asc"},
                "self": {"href": "https://horizon.stellar.org/operations/12345"},
                "succeeds": {"href": "https://horizon.stellar.org/operations?cursor=12345&order=desc"},
                "transaction": {"href": "https://horizon.stellar.org/transactions/abc123"}
            },
            "id": "12347",
            "paging_token": "12347",
            "source_account": "GDWGJSTUVRNFTR7STPUUHFWQYAN6KBVWCZT2YN7MY276GCSSXSWPS6JY",
            "type": "manage_buy_offer",
            "type_i": 12,
            "created_at": "2023-01-15T10:00:00Z",
            "transaction_hash": "abc123def456789",
            "transaction_successful": true,
            "amount": "100.0000000",
            "price": "0.5",
            "price_r": {"n": 1, "d": 2},
            "buying_asset_type": "credit_alphanum4",
            "buying_asset_code": "USD",
            "buying_asset_issuer": "GBIA4FH6TV64KSPDAJCNUQSM7PFL4ILGUVJDPCLUOPJ7ONMKBBVUQHRO",
            "selling_asset_type": "native",
            "offer_id": "0"
        }
        """.data(using: .utf8)!

        let operation = try factory.operationFromData(data: jsonData)

        XCTAssertTrue(operation is ManageBuyOfferOperationResponse)
        XCTAssertEqual(operation.operationTypeString, "manage_buy_offer")

        if let manageBuyOffer = operation as? ManageBuyOfferOperationResponse {
            XCTAssertEqual(manageBuyOffer.amount, "100.0000000")
            XCTAssertEqual(manageBuyOffer.buyingAssetCode, "USD")
            XCTAssertEqual(manageBuyOffer.sellingAssetType, "native")
        } else {
            XCTFail("Expected ManageBuyOfferOperationResponse")
        }
    }

    func testOperationsFactorySetOptionsOperation() throws {
        let factory = OperationsFactory()

        let jsonData = """
        {
            "_links": {
                "effects": {"href": "https://horizon.stellar.org/operations/12345/effects", "templated": true},
                "precedes": {"href": "https://horizon.stellar.org/operations?cursor=12345&order=asc"},
                "self": {"href": "https://horizon.stellar.org/operations/12345"},
                "succeeds": {"href": "https://horizon.stellar.org/operations?cursor=12345&order=desc"},
                "transaction": {"href": "https://horizon.stellar.org/transactions/abc123"}
            },
            "id": "12348",
            "paging_token": "12348",
            "source_account": "GDWGJSTUVRNFTR7STPUUHFWQYAN6KBVWCZT2YN7MY276GCSSXSWPS6JY",
            "type": "set_options",
            "type_i": 5,
            "created_at": "2023-01-15T10:00:00Z",
            "transaction_hash": "abc123def456789",
            "transaction_successful": true,
            "home_domain": "example.com",
            "low_threshold": 1,
            "med_threshold": 2,
            "high_threshold": 3
        }
        """.data(using: .utf8)!

        let operation = try factory.operationFromData(data: jsonData)

        XCTAssertTrue(operation is SetOptionsOperationResponse)
        XCTAssertEqual(operation.operationTypeString, "set_options")

        if let setOptions = operation as? SetOptionsOperationResponse {
            XCTAssertEqual(setOptions.homeDomain, "example.com")
            XCTAssertEqual(setOptions.lowThreshold, 1)
            XCTAssertEqual(setOptions.medThreshold, 2)
            XCTAssertEqual(setOptions.highThreshold, 3)
        } else {
            XCTFail("Expected SetOptionsOperationResponse")
        }
    }

    func testOperationsFactoryUnknownType() {
        let factory = OperationsFactory()

        let jsonData = """
        {
            "_links": {
                "effects": {"href": "https://horizon.stellar.org/operations/12345/effects"}
            },
            "id": "12349",
            "paging_token": "12349",
            "source_account": "GDWGJSTUVRNFTR7STPUUHFWQYAN6KBVWCZT2YN7MY276GCSSXSWPS6JY",
            "type": "unknown_operation_type",
            "type_i": 9999,
            "created_at": "2023-01-15T10:00:00Z",
            "transaction_hash": "abc123def456789",
            "transaction_successful": true
        }
        """.data(using: .utf8)!

        XCTAssertThrowsError(try factory.operationFromData(data: jsonData)) { error in
            if let horizonError = error as? HorizonRequestError {
                switch horizonError {
                case .parsingResponseFailed(let message):
                    XCTAssertTrue(message.contains("Unknown operation type"))
                default:
                    XCTFail("Expected parsingResponseFailed error")
                }
            } else {
                XCTFail("Expected HorizonRequestError")
            }
        }
    }

    func testOperationsFactoryInvalidJSON() {
        let factory = OperationsFactory()

        let invalidJSON = "not json at all".data(using: .utf8)!

        XCTAssertThrowsError(try factory.operationFromData(data: invalidJSON)) { error in
            // The factory wraps errors as HorizonRequestError.parsingResponseFailed
            if let horizonError = error as? HorizonRequestError {
                switch horizonError {
                case .parsingResponseFailed:
                    // Expected
                    break
                default:
                    XCTFail("Expected parsingResponseFailed error, got \(horizonError)")
                }
            } else {
                // Some JSON errors might be thrown directly
                XCTAssertNotNil(error)
            }
        }
    }

    func testOperationsFactoryMissingTypeField() {
        let factory = OperationsFactory()

        let jsonData = """
        {
            "_links": {
                "effects": {"href": "https://horizon.stellar.org/operations/12345/effects"}
            },
            "id": "12350",
            "paging_token": "12350",
            "source_account": "GDWGJSTUVRNFTR7STPUUHFWQYAN6KBVWCZT2YN7MY276GCSSXSWPS6JY",
            "type": "payment",
            "created_at": "2023-01-15T10:00:00Z"
        }
        """.data(using: .utf8)!

        // Missing type_i field
        XCTAssertThrowsError(try factory.operationFromData(data: jsonData)) { error in
            XCTAssertTrue(error is HorizonRequestError)
        }
    }

    func testOperationsFactorySendableConformance() {
        let factory = OperationsFactory()

        // Verify Sendable conformance
        let expectation = XCTestExpectation(description: "Sendable test")

        Task {
            let _: Sendable = factory
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1.0)
    }

    // MARK: - Protocol Conformance Tests

    func testStreamResponseEnumSendable() {
        // Test that StreamResponseEnum conforms to Sendable
        let openResponse: StreamResponseEnum<String> = .open
        let dataResponse: StreamResponseEnum<String> = .response(id: "123", data: "test")
        let errorResponse: StreamResponseEnum<String> = .error(error: nil)

        let expectation = XCTestExpectation(description: "Sendable test")

        Task {
            // These should compile without error due to Sendable conformance
            let _: Sendable = openResponse
            let _: Sendable = dataResponse
            let _: Sendable = errorResponse
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1.0)
    }

    func testEffectsStreamItemSendable() {
        let streamItem = EffectsStreamItem(requestUrl: "https://horizon.stellar.org/effects")

        let expectation = XCTestExpectation(description: "Sendable test")

        Task {
            let _: Sendable = streamItem
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1.0)
        streamItem.closeStream()
    }

    func testOperationsStreamItemSendable() {
        let streamItem = OperationsStreamItem(requestUrl: "https://horizon.stellar.org/operations")

        let expectation = XCTestExpectation(description: "Sendable test")

        Task {
            let _: Sendable = streamItem
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1.0)
        streamItem.closeStream()
    }

    func testTransactionsStreamItemSendable() {
        let streamItem = TransactionsStreamItem(requestUrl: "https://horizon.stellar.org/transactions")

        let expectation = XCTestExpectation(description: "Sendable test")

        Task {
            let _: Sendable = streamItem
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1.0)
        streamItem.closeStream()
    }

    func testLedgersStreamItemSendable() {
        let streamItem = LedgersStreamItem(requestUrl: "https://horizon.stellar.org/ledgers")

        let expectation = XCTestExpectation(description: "Sendable test")

        Task {
            let _: Sendable = streamItem
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1.0)
        streamItem.closeStream()
    }

    func testTradesStreamItemSendable() {
        let streamItem = TradesStreamItem(requestUrl: "https://horizon.stellar.org/trades")

        let expectation = XCTestExpectation(description: "Sendable test")

        Task {
            let _: Sendable = streamItem
            expectation.fulfill()
        }

        wait(for: [expectation], timeout: 1.0)
        streamItem.closeStream()
    }

    // MARK: - EffectsFactory Page Response Tests

    func testEffectsFactoryEffectsFromResponseData() throws {
        let factory = EffectsFactory()

        let jsonData = """
        {
            "_embedded": {
                "records": [
                    {
                        "_links": {
                            "operation": {"href": "https://horizon.stellar.org/operations/12345"},
                            "precedes": {"href": "https://horizon.stellar.org/effects?cursor=12345&order=asc"},
                            "succeeds": {"href": "https://horizon.stellar.org/effects?cursor=12345&order=desc"}
                        },
                        "id": "12345-1",
                        "paging_token": "12345-1",
                        "account": "GDWGJSTUVRNFTR7STPUUHFWQYAN6KBVWCZT2YN7MY276GCSSXSWPS6JY",
                        "type": "account_created",
                        "type_i": 0,
                        "created_at": "2023-01-15T10:00:00Z",
                        "starting_balance": "10000.0000000"
                    }
                ]
            },
            "_links": {
                "next": {"href": "https://horizon.stellar.org/effects?cursor=12345-1"},
                "prev": {"href": "https://horizon.stellar.org/effects?cursor=12345-1&order=desc"},
                "self": {"href": "https://horizon.stellar.org/effects"}
            }
        }
        """.data(using: .utf8)!

        let pageResponse = try factory.effectsFromResponseData(data: jsonData)

        XCTAssertEqual(pageResponse.records.count, 1)
        XCTAssertTrue(pageResponse.records[0] is AccountCreatedEffectResponse)
        XCTAssertEqual(pageResponse.records[0].id, "12345-1")
    }

    func testEffectsFactoryEffectsFromResponseDataInvalidEmbedded() {
        let factory = EffectsFactory()

        let jsonData = """
        {
            "_links": {
                "next": {"href": "https://horizon.stellar.org/effects?cursor=12345-1"}
            }
        }
        """.data(using: .utf8)!

        XCTAssertThrowsError(try factory.effectsFromResponseData(data: jsonData)) { error in
            XCTAssertTrue(error is HorizonRequestError)
        }
    }

    // MARK: - OperationsFactory Page Response Tests

    func testOperationsFactoryOperationsFromResponseData() throws {
        let factory = OperationsFactory()

        let jsonData = """
        {
            "_embedded": {
                "records": [
                    {
                        "_links": {
                            "effects": {"href": "https://horizon.stellar.org/operations/12345/effects", "templated": true},
                            "precedes": {"href": "https://horizon.stellar.org/operations?cursor=12345&order=asc"},
                            "self": {"href": "https://horizon.stellar.org/operations/12345"},
                            "succeeds": {"href": "https://horizon.stellar.org/operations?cursor=12345&order=desc"},
                            "transaction": {"href": "https://horizon.stellar.org/transactions/abc123"}
                        },
                        "id": "12345",
                        "paging_token": "12345",
                        "source_account": "GDWGJSTUVRNFTR7STPUUHFWQYAN6KBVWCZT2YN7MY276GCSSXSWPS6JY",
                        "type": "payment",
                        "type_i": 1,
                        "created_at": "2023-01-15T10:00:00Z",
                        "transaction_hash": "abc123def456789",
                        "transaction_successful": true,
                        "from": "GDWGJSTUVRNFTR7STPUUHFWQYAN6KBVWCZT2YN7MY276GCSSXSWPS6JY",
                        "to": "GBIA4FH6TV64KSPDAJCNUQSM7PFL4ILGUVJDPCLUOPJ7ONMKBBVUQHRO",
                        "amount": "100.0000000",
                        "asset_type": "native"
                    }
                ]
            },
            "_links": {
                "next": {"href": "https://horizon.stellar.org/operations?cursor=12345"},
                "prev": {"href": "https://horizon.stellar.org/operations?cursor=12345&order=desc"},
                "self": {"href": "https://horizon.stellar.org/operations"}
            }
        }
        """.data(using: .utf8)!

        let pageResponse = try factory.operationsFromResponseData(data: jsonData)

        XCTAssertEqual(pageResponse.records.count, 1)
        XCTAssertTrue(pageResponse.records[0] is PaymentOperationResponse)
        XCTAssertEqual(pageResponse.records[0].id, "12345")
    }

    func testOperationsFactoryOperationsFromResponseDataMissingLinks() {
        let factory = OperationsFactory()

        let jsonData = """
        {
            "_embedded": {
                "records": []
            }
        }
        """.data(using: .utf8)!

        XCTAssertThrowsError(try factory.operationsFromResponseData(data: jsonData)) { error in
            XCTAssertTrue(error is HorizonRequestError)
        }
    }
}
