//
//  HorizonTestSupport.swift
//  stellarsdkIntegrationTests
//
//  Created by Soneso on 26.12.26.
//  Copyright © 2026 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

/// The reason a Horizon request, a read or a stream did not give what a test asked for. A test
/// that lets it propagate fails with `description`, one line without the response or the envelope.
enum HorizonTestError: LocalizedError, CustomStringConvertible {
    case request(HorizonRequestError)
    case destinationRequiresMemo(accountId: String)
    case notIngested(lastAnswer: String)
    case stream(message: String)
    case timeout(message: String)

    var description: String {
        switch self {
        case .request(let error):
            return error.summary
        case .destinationRequiresMemo(let accountId):
            return "The destination account \(accountId) requires a memo"
        case .notIngested(let lastAnswer):
            return "Horizon did not serve the written state in time, last answer: \(lastAnswer)"
        case .stream(let message), .timeout(let message):
            return message
        }
    }

    var errorDescription: String? {
        return description
    }
}

/// The case of an enum error without its associated values. `DecodingError` describes itself as
/// its case, a colon and a text that can quote the data.
func caseName(of error: any Error) -> String {
    return String(String(describing: error).prefix { $0 != "(" && $0 != ":" })
}

private extension HorizonRequestError {

    /// The case, then title, detail and result codes of Horizon's answer, or the SDK's message
    /// when the error carries no answer of Horizon.
    var summary: String {
        let errorCase = caseName(of: self)
        let (message, response) = content
        guard let response = response else {
            // The message can be a whole body, such as the HTML page of a proxy.
            let line = message.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return "\(errorCase): \(line.prefix(300))"
        }
        var parts = [response.title, response.detail].compactMap { $0 }
        if let codes = response.extras?.resultCodes {
            let all = [codes.transaction, codes.innerTransaction].compactMap { $0 } + (codes.operations ?? [])
            parts.append("result codes: " + all.joined(separator: ", "))
        }
        return "\(errorCase): " + parts.joined(separator: " | ")
    }

    var content: (message: String, response: ErrorResponse?) {
        switch self {
        case .requestFailed(let message, let response): return (message, response)
        case .badRequest(let message, let response): return (message, response)
        case .forbidden(let message, let response): return (message, response)
        case .notFound(let message, let response): return (message, response)
        case .notAcceptable(let message, let response): return (message, response)
        case .duplicate(let message, let response): return (message, response)
        case .beforeHistory(let message, let response): return (message, response)
        case .payloadTooLarge(let message, let response): return (message, response)
        case .rateLimitExceeded(let message, let response): return (message, response)
        case .internalServerError(let message, let response): return (message, response)
        case .notImplemented(let message, let response): return (message, response)
        case .staleHistory(let message, let response): return (message, response)
        case .timeout(let message, let response): return (message, response)
        case .unauthorized(let message), .parsingResponseFailed(let message), .errorOnStreamReceive(let message):
            return (message, nil)
        case .emptyResponse:
            return ("Horizon sent no body", nil)
        }
    }
}

// MARK: - Results

// Each `get()` returns the value of a service result or throws `HorizonTestError`.

extension OperationDetailsResponseEnum {
    func get() throws -> OperationResponse {
        switch self {
        case .success(let details): return details
        case .failure(let error): throw HorizonTestError.request(error)
        }
    }
}

extension ClaimableBalanceDetailsResponseEnum {
    func get() throws -> ClaimableBalanceResponse {
        switch self {
        case .success(let details): return details
        case .failure(let error): throw HorizonTestError.request(error)
        }
    }
}

extension TransactionPostAsyncResponseEnum {
    func get() throws -> SubmitTransactionAsyncResponse {
        switch self {
        case .success(let details): return details
        case .destinationRequiresMemo(let accountId): throw HorizonTestError.destinationRequiresMemo(accountId: accountId)
        case .failure(let error): throw HorizonTestError.request(error)
        }
    }
}

extension PageResponse.ResponseEnum {
    func get() throws -> PageResponse<Element> {
        switch self {
        case .success(let page): return page
        case .failure(let error): throw HorizonTestError.request(error)
        }
    }
}

extension AccountResponseEnum {
    func get() throws -> AccountResponse {
        switch self {
        case .success(let details): return details
        case .failure(let error): throw HorizonTestError.request(error)
        }
    }
}

extension DataForAccountResponseEnum {
    func get() throws -> DataForAccountResponse {
        switch self {
        case .success(let details): return details
        case .failure(let error): throw HorizonTestError.request(error)
        }
    }
}

extension FeeStatsResponseEnum {
    func get() throws -> FeeStatsResponse {
        switch self {
        case .success(let details): return details
        case .failure(let error): throw HorizonTestError.request(error)
        }
    }
}

extension HealthCheckResponseEnum {
    func get() throws -> HealthCheckResponse {
        switch self {
        case .success(let details): return details
        case .failure(let error): throw HorizonTestError.request(error)
        }
    }
}

extension LedgerDetailsResponseEnum {
    func get() throws -> LedgerResponse {
        switch self {
        case .success(let details): return details
        case .failure(let error): throw HorizonTestError.request(error)
        }
    }
}

extension TransactionDetailsResponseEnum {
    func get() throws -> TransactionResponse {
        switch self {
        case .success(let details): return details
        case .failure(let error): throw HorizonTestError.request(error)
        }
    }
}

extension TransactionPostResponseEnum {
    func get() throws -> TransactionResponse {
        switch self {
        case .success(let details): return details
        case .destinationRequiresMemo(let accountId): throw HorizonTestError.destinationRequiresMemo(accountId: accountId)
        case .failure(let error): throw HorizonTestError.request(error)
        }
    }
}

extension OfferResponseEnum {
    func get() throws -> OfferResponse {
        switch self {
        case .success(let details): return details
        case .failure(let error): throw HorizonTestError.request(error)
        }
    }
}

extension OrderbookResponseEnum {
    func get() throws -> OrderbookResponse {
        switch self {
        case .success(let details): return details
        case .failure(let error): throw HorizonTestError.request(error)
        }
    }
}

extension PaymentPathsResponseEnum {
    func get() throws -> FindPaymentPathsResponse {
        switch self {
        case .success(let details): return details
        case .failure(let error): throw HorizonTestError.request(error)
        }
    }
}

extension LiquidityPoolDetailsResponseEnum {
    func get() throws -> LiquidityPoolResponse {
        switch self {
        case .success(let details): return details
        case .failure(let error): throw HorizonTestError.request(error)
        }
    }
}

extension LiquidityPoolTradesResponseEnum {
    func get() throws -> LiquidityPoolTradesResponse {
        switch self {
        case .success(let details): return details
        case .failure(let error): throw HorizonTestError.request(error)
        }
    }
}

// MARK: - Values of Horizon's answers

extension AccountResponse {

    /// The XLM balance as a number, for calculations with amounts and fees.
    func nativeBalance() throws -> Decimal {
        let balance = try XCTUnwrap(balances.first { $0.assetType == AssetTypeAsString.NATIVE }).balance
        return try XCTUnwrap(Decimal(string: balance))
    }
}

extension TransactionResponse {

    /// The ID of the first operation: the ID of the transaction plus the position from 1 on.
    func firstOperationId() throws -> String {
        return String(try XCTUnwrap(Int64(pagingToken)) + 1)
    }
}

extension String {

    /// The "B..." ID of a claimable balance in the form of Horizon's records. Horizon writes the
    /// type of the ID with four bytes, the "B..." form with one.
    func horizonClaimableBalanceId() throws -> String {
        return "000000" + (try decodeClaimableBalanceIdToHex())
    }
}

// MARK: - Accounts

extension StellarSDK {

    /// Two new accounts, funded at the same time, that Horizon serves.
    func twoFundedKeyPairs() async throws -> (KeyPair, KeyPair) {
        let first = try KeyPair.generateRandomKeyPair()
        let second = try KeyPair.generateRandomKeyPair()
        async let firstFunding: Void = fundTestAccountAndAwaitVisibility(accountId: first.accountId, horizon: self)
        async let secondFunding: Void = fundTestAccountAndAwaitVisibility(accountId: second.accountId, horizon: self)
        _ = try await (firstFunding, secondFunding)
        return (first, second)
    }
}

// MARK: - Submitting

extension StellarSDK {

    /// Builds a testnet transaction, signs it with every signer in order, submits it and returns
    /// Horizon's answer.
    ///
    /// Building the transaction raises the sequence number of `source`, so a test passes the same
    /// account object to consecutive calls without loading it again. A fresh load can come from a
    /// Horizon replica that has not taken in the last transaction, and its sequence number gives
    /// `tx_bad_seq`.
    ///
    /// - Throws: `HorizonTestError` when the transaction is not successful, and the SDK's error
    ///   when it cannot be built or signed.
    func submit(
        _ operations: [stellarsdk.Operation],
        source: any TransactionAccount,
        memo: Memo = .none,
        signers: [KeyPair]
    ) async throws -> TransactionResponse {
        let transaction = try Transaction(sourceAccount: source, operations: operations, memo: memo)
        for signer in signers {
            try transaction.sign(keyPair: signer, network: .testnet)
        }
        return try await transactions.submitTransaction(transaction: transaction).get()
    }
}

// MARK: - Reading after writing

/// Reads what the test has just written until three answers in a row, one second apart, hold it,
/// and returns the last one.
///
/// Several Horizon replicas answer on testnet and take in ledgers at different times. After a
/// single good answer the next request, such as a list or a stream, can still reach one that lags.
///
/// `notFound` starts the count again, because the replica does not have what the write created.
/// For something that existed before, pass a `marker`: the property that holds the ledger of the
/// last change, and the ledger of the write. An answer with an older ledger starts the count again
/// too. The marker must be independent of the values the test checks, because a wrong value must
/// fail at once. Every other error is thrown at once.
///
/// - Throws: `HorizonTestError.notIngested` with the last answer after 30 seconds.
func readIngested<Value>(
    marker: (KeyPath<Value, Int>, atLeast: Int)? = nil,
    _ read: () async throws -> Value
) async throws -> Value {
    let requiredAnswers = 3
    let deadline = Date().addingTimeInterval(30)
    var goodAnswers = 0
    while true {
        let lastAnswer: String
        do {
            let value = try await read()
            if let (ledger, writeLedger) = marker, value[keyPath: ledger] < writeLedger {
                goodAnswers = 0
                lastAnswer = "state of ledger \(value[keyPath: ledger]), expected \(writeLedger) or later"
            } else {
                goodAnswers += 1
                if goodAnswers == requiredAnswers {
                    return value
                }
                lastAnswer = "good answer \(goodAnswers) of \(requiredAnswers) in a row"
            }
        } catch HorizonTestError.request(let error) {
            guard case .notFound = error else {
                throw HorizonTestError.request(error)
            }
            goodAnswers = 0
            lastAnswer = error.summary
        }
        guard Date() < deadline else {
            throw HorizonTestError.notIngested(lastAnswer: lastAnswer)
        }
        try await Task.sleep(nanoseconds: 1_000_000_000)
    }
}

/// Asks for payment paths until there is one. The path search reads an order book that Horizon
/// keeps in memory, and that one can be behind the ledgers Horizon serves.
///
/// - Throws: `HorizonTestError.notIngested` when there is no path after 30 seconds.
func awaitPaths(_ search: () async -> PaymentPathsResponseEnum) async throws -> [PaymentPathResponse] {
    let deadline = Date().addingTimeInterval(30)
    while true {
        let paths = try await search().get().records
        if !paths.isEmpty {
            return paths
        }
        guard Date() < deadline else {
            throw HorizonTestError.notIngested(lastAnswer: "no payment path")
        }
        try await Task.sleep(nanoseconds: 1_000_000_000)
    }
}

// MARK: - Reading the network's history

extension StellarSDK {

    /// The paging token of the ledger ten behind the newest one. Pages of the network's history
    /// that start there do not depend on which Horizon replica answers.
    func settledLedgerCursor() async throws -> Int64 {
        let newest = try await ledgers.getLedgers(order: .descending, limit: 1).get()
        return (try XCTUnwrap(newest.records.first).sequenceNumber - 10) << 32
    }
}

// MARK: - Streams

/// The events of one stream in the order of arrival. What arrives between two calls is buffered.
struct StreamEvents<Element: Decodable & Sendable> {
    fileprivate typealias Buffer = AsyncThrowingStream<StreamResponseEnum<Element>, Error>

    fileprivate var iterator: Buffer.Iterator

    /// Waits until the connection is open. Horizon resolves the cursor "now" when the request
    /// arrives, so a test opens the stream before the action whose event it expects.
    mutating func waitForOpen() async throws {
        guard case .open = try await nextEvent() else {
            throw HorizonTestError.stream(message: "The stream delivered data before it was open")
        }
    }

    /// Waits for the next data on the open connection. A renewed connection is an error, because
    /// the stream of a single resource starts with its current state again.
    mutating func next() async throws -> Element {
        guard case .response(_, let data) = try await nextEvent() else {
            throw HorizonTestError.stream(message: "The stream was opened again while the test waited for data")
        }
        return data
    }

    private mutating func nextEvent() async throws -> StreamResponseEnum<Element> {
        guard let event = try await iterator.next() else {
            throw HorizonTestError.stream(message: "The stream ended without another event")
        }
        return event
    }
}

/// Opens a stream for at most 50 seconds, hands its events to `body` and closes the stream when
/// `body` returns or throws. An error the stream delivers, and the end of the time, are thrown by
/// the call that waits for the next event. Horizon itself ends a connection after about 55 seconds.
///
/// The stream items have no common protocol, so a test passes the two functions of its item:
/// `withStream(item.onReceive, close: item.closeStream) { events in ... }`.
func withStream<Element>(
    _ onReceive: (@escaping StreamResponseEnum<Element>.ResponseClosure) -> Void,
    close: () -> Void,
    body: (inout StreamEvents<Element>) async throws -> Void
) async throws {
    let (buffer, continuation) = StreamEvents<Element>.Buffer.makeStream()
    let limit = 50
    // Not `Task.sleep`: XCTest reports its `CancellationError` in place of the error of the stream.
    let timeout = DispatchWorkItem {
        continuation.finish(throwing: HorizonTestError.stream(message: "The stream did not deliver the expected events within \(limit) seconds"))
    }
    DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(limit), execute: timeout)
    defer {
        timeout.cancel()
        close()
        continuation.finish()
    }
    onReceive { event in
        if case .error(let error) = event {
            let requestError = error as? HorizonRequestError
            continuation.finish(throwing: requestError.map { HorizonTestError.request($0) } ?? error)
        } else {
            continuation.yield(event)
        }
    }
    var events = StreamEvents(iterator: buffer.makeAsyncIterator())
    try await body(&events)
}
