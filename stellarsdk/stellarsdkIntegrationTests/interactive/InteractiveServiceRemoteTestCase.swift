//
//  InteractiveServiceRemoteTestCase.swift
//  stellarsdkIntegrationTests
//
//  Created by Soneso on 26.12.26.
//  Copyright © 2026 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

/// Starts hosted deposits and withdrawals at the test anchor of the SDF with SEP-24.
final class InteractiveServiceRemoteTestCase: XCTestCase {

    func testDepositAndWithdrawal() async throws {
        let token = try await logInAtAnchor().token
        let service = try await InteractiveService.forDomain(domain: anchorUrl).get()

        let info = try await service.info().get()
        let depositAssets = try XCTUnwrap(info.depositAssets).filter { $0.value.enabled }
        let withdrawAssets = try XCTUnwrap(info.withdrawAssets).filter { $0.value.enabled }
        let assetCode = try XCTUnwrap(depositAssets.keys.filter { withdrawAssets[$0] != nil }.min())

        // The lower limit of an asset can be 0, so the amounts are the upper limits.
        var depositRequest = Sep24DepositRequest(jwt: token, assetCode: assetCode)
        depositRequest.amount = String(try XCTUnwrap(depositAssets[assetCode]?.maxAmount))
        let deposit = try await service.deposit(request: depositRequest).get()
        var withdrawRequest = Sep24WithdrawRequest(jwt: token, assetCode: assetCode)
        withdrawRequest.amount = String(try XCTUnwrap(withdrawAssets[assetCode]?.maxAmount))
        let withdrawal = try await service.withdraw(request: withdrawRequest).get()

        XCTAssertNotEqual(deposit.id, withdrawal.id)
        for (interaction, kind) in [(deposit, "deposit"), (withdrawal, "withdrawal")] {
            try assertCustomerInfoNeeded(interaction)
            var request = Sep24TransactionRequest(jwt: token)
            request.id = interaction.id
            let transaction = try await service.getTransaction(request: request).get().transaction
            XCTAssertEqual(transaction.id, interaction.id)
            XCTAssertEqual(transaction.kind, kind)
            XCTAssertEqual(transaction.status, "incomplete")
        }

        let transactions = try await service.getTransactions(request: Sep24TransactionsRequest(jwt: token, assetCode: assetCode)).get().transactions
        XCTAssertEqual(transactions.map(\.id).sorted(), [deposit.id, withdrawal.id].sorted())
    }

    /// Checks the type and the URL of an answer. The URL can hold a token, so each check compares
    /// to a Boolean, which keeps the URL out of a failure message.
    private func assertCustomerInfoNeeded(_ interaction: Sep24InteractiveResponse) throws {
        XCTAssertEqual(interaction.type, "interactive_customer_info_needed")
        let url = try XCTUnwrap(URLComponents(string: interaction.url))
        XCTAssertTrue(url.scheme == "https", "The scheme of the interactive URL is not https")
        XCTAssertTrue(url.host?.isEmpty == false, "The interactive URL has no host")
        let transactionId = URLQueryItem(name: "transaction_id", value: interaction.id)
        XCTAssertTrue(url.queryItems?.contains(transactionId) == true, "The interactive URL does not name the transaction")
    }
}

extension InteractiveServiceForDomainEnum: AnchorResult {
    func value() throws -> InteractiveService {
        switch self {
        case .success(let service): return service
        case .failure(let error): throw error
        }
    }
}

extension Sep24InfoResponseEnum: AnchorResult {
    func value() throws -> Sep24InfoResponse {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw error
        }
    }
}

extension Sep24InteractiveResponseEnum: AnchorResult {
    func value() throws -> Sep24InteractiveResponse {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw error
        }
    }
}

extension Sep24TransactionResponseEnum: AnchorResult {
    func value() throws -> Sep24TransactionResponse {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw error
        }
    }
}

extension Sep24TransactionsResponseEnum: AnchorResult {
    func value() throws -> Sep24TransactionsResponse {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw error
        }
    }
}
