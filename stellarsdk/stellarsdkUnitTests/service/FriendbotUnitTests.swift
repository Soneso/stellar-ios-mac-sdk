//
//  FriendbotUnitTests.swift
//  stellarsdkUnitTests
//
//  Created by Soneso on 26.12.26.
//  Copyright © 2026 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

/// `createTestAccount` and `createFutureNetTestAccount` report Friendbot's answer by its HTTP status.
final class FriendbotUnitTests: XCTestCase {

    /// One of the two methods under test with the Friendbot address of its network.
    private struct Friendbot: Sendable {
        let host: String
        let path: String
        let fund: @Sendable (AccountService, String) async -> CreateTestAccountResponseEnum
    }

    /// Records the requests the mocked Friendbot answers.
    private final class RequestLog: @unchecked Sendable {
        var urls: [URLComponents] = []
    }

    private static let testnet = Friendbot(host: "horizon-testnet.stellar.org", path: "/friendbot") {
        await $0.createTestAccount(accountId: $1)
    }
    private static let futurenet = Friendbot(host: "friendbot-futurenet.stellar.org", path: "") {
        await $0.createFutureNetTestAccount(accountId: $1)
    }

    private let accountId = "GA7QYNF7SOWQ3GLR2BGMZEHXAVIRZA4KVWLTJJFC7MGXUA74P7UJVSGZ"
    private let accounts = StellarSDK.testNet().accounts

    override func setUp() {
        super.setUp()
        // URL loading asks the class registered last first, so the catcher gets only the
        // requests without a mock and fails them as an unreachable host.
        URLProtocol.registerClass(SACUnmatchedRequestCatcher.self)
        URLProtocol.registerClass(ServerMock.self)
    }

    override func tearDown() {
        ServerMock.removeAll()
        URLProtocol.unregisterClass(ServerMock.self)
        URLProtocol.unregisterClass(SACUnmatchedRequestCatcher.self)
        SACUnmatchedRequestCatcher.clear()
        super.tearDown()
    }

    func testJsonAnswerIsSuccess() async {
        for friendbot in [Self.testnet, Self.futurenet] {
            let requests = answer(friendbot, statusCode: 200, body: """
            {"hash": "3389e9f0f1a65f19736cacf544c2e825313e8447f569233bb8db39aa607c8889", "successful": true}
            """)

            let response = await friendbot.fund(accounts, accountId)

            guard case .success(let details) = response else {
                XCTFail("\(friendbot.host): expected success, got \(response)")
                continue
            }
            XCTAssertEqual(details as? NSDictionary, [
                "hash": "3389e9f0f1a65f19736cacf544c2e825313e8447f569233bb8db39aa607c8889",
                "successful": true
            ])
            XCTAssertEqual(requests.urls.map(\.host), [friendbot.host])
            XCTAssertEqual(requests.urls.map(\.path), [friendbot.path])
            XCTAssertEqual(requests.urls.map(\.queryItems), [[URLQueryItem(name: "addr", value: accountId)]])
        }
    }

    func testRefusalOfAFundedAccountIsFailure() async {
        for friendbot in [Self.testnet, Self.futurenet] {
            _ = answer(friendbot, statusCode: 400, body: """
            {
              "type": "https://stellar.org/friendbot-errors/bad_request",
              "title": "Bad Request",
              "status": 400,
              "detail": "account already funded to starting balance"
            }
            """)

            let response = await friendbot.fund(accounts, accountId)

            guard case .failure(.badRequest(_, let problem?)) = response else {
                XCTFail("\(friendbot.host): expected badRequest with a problem document, got \(response)")
                continue
            }
            XCTAssertEqual(problem.title, "Bad Request")
            XCTAssertEqual(problem.detail, "account already funded to starting balance")
        }
    }

    func testRefusalOfAnInvalidAddressIsFailure() async {
        for friendbot in [Self.testnet, Self.futurenet] {
            _ = answer(friendbot, statusCode: 400, body: """
            {
              "type": "https://stellar.org/friendbot-errors/bad_request",
              "title": "Bad Request",
              "status": 400,
              "detail": "The request you sent was invalid in some way.",
              "extras": {
                "invalid_field": "addr",
                "reason": "invalid address: must be a valid G or C address"
              }
            }
            """)

            let response = await friendbot.fund(accounts, "GABC")

            guard case .failure(.badRequest(_, let problem?)) = response else {
                XCTFail("\(friendbot.host): expected badRequest with a problem document, got \(response)")
                continue
            }
            XCTAssertEqual(problem.title, "Bad Request")
            XCTAssertEqual(problem.detail, "The request you sent was invalid in some way.")
            XCTAssertEqual(problem.extras?.invalidField, "addr")
            XCTAssertEqual(problem.extras?.reason, "invalid address: must be a valid G or C address")
        }
    }

    func testRateLimitWithPlainTextIsFailure() async {
        _ = answer(Self.testnet, statusCode: 429, body: "Too many requests")

        let response = await accounts.createTestAccount(accountId: accountId)

        guard case .failure(.rateLimitExceeded(let message, nil)) = response else {
            return XCTFail("Expected rateLimitExceeded, got \(response)")
        }
        XCTAssertEqual(message, "Too many requests")
    }

    func testAnswerWithoutJsonIsFailure() async {
        _ = answer(Self.testnet, statusCode: 200, body: "<html></html>")

        let response = await accounts.createTestAccount(accountId: accountId)

        guard case .failure(.parsingResponseFailed) = response else {
            return XCTFail("Expected parsingResponseFailed, got \(response)")
        }
    }

    func testNoConnectionIsFailure() async {
        let response = await accounts.createTestAccount(accountId: accountId)

        guard case .failure(.requestFailed(_, nil)) = response else {
            return XCTFail("Expected requestFailed, got \(response)")
        }
        XCTAssertEqual(SACUnmatchedRequestCatcher.records, ["GET https://horizon-testnet.stellar.org/friendbot?addr=\(accountId)"])
    }

    /// Answers every request to the host of `friendbot` and logs its URL.
    private func answer(_ friendbot: Friendbot, statusCode: Int, body: String) -> RequestLog {
        let log = RequestLog()
        ServerMock.add(mock: RequestMock(host: friendbot.host, path: "*", httpMethod: "GET", statusCode: statusCode) { _, request in
            if let url = request.url, let components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                log.urls.append(components)
            }
            return body
        })
        return log
    }
}
