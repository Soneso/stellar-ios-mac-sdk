//
//  TransferServerRemoteTestCase.swift
//  stellarsdkIntegrationTests
//
//  Created by Soneso on 26.12.26.
//  Copyright © 2026 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

/// Requests a deposit at the test anchor of the SDF with SEP-6 and sends the customer's data with
/// SEP-12.
final class TransferServerRemoteTestCase: XCTestCase {

    func testDepositWithCustomerData() async throws {
        let (accountId, token) = try await logInAtAnchor()
        // The anchor pays the deposit in the background once it has the customer's data. A deposit
        // it cannot pay holds up its queue, also for the next run of this test.
        try await fundTestAccountAndAwaitVisibility(accountId: accountId, horizon: StellarSDK.testNet())
        let transferService = try await TransferServerService.forDomain(domain: anchorUrl).get()

        let info = try await transferService.info().get()
        // The account can receive the native asset without a trustline.
        let assetCode = "native"
        let asset = try XCTUnwrap(info.deposit?[assetCode])
        XCTAssertTrue(asset.enabled)
        let amount = 1.0
        XCTAssertLessThanOrEqual(try XCTUnwrap(asset.minAmount), amount)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(asset.maxAmount), amount)

        var depositRequest = DepositRequest(assetCode: assetCode, account: accountId, jwt: token)
        depositRequest.type = try XCTUnwrap(asset.fields?["type"]?.choices?.first)
        depositRequest.amount = String(amount)
        let deposit = try await transferService.deposit(request: depositRequest).get()
        let transactionId = try XCTUnwrap(deposit.id)

        let transaction = try await transferService.getTransaction(request: AnchorTransactionRequest(id: transactionId, jwt: token)).get().transaction
        XCTAssertEqual(transaction.id, transactionId)
        XCTAssertEqual(transaction.kind, .deposit)

        let kycService = try await KycService.forDomain(domain: anchorUrl).get()
        let customerType = "sep6"
        var customerRequest = GetCustomerInfoRequest(jwt: token)
        customerRequest.type = customerType
        customerRequest.transactionId = transactionId
        var customerData = PutCustomerInfoRequest(jwt: token)
        customerData.type = customerType
        customerData.transactionId = transactionId

        // The anchor asks for more fields once it has processed the deposit in the background, so
        // the test answers each request for data until none is left.
        var customer = try await kycService.getCustomerInfo(request: customerRequest).get()
        XCTAssertEqual(customer.status, "NEEDS_INFO")
        var customerId: String?
        var otherFields: Set<String> = []
        let deadline = Date().addingTimeInterval(60)
        while customer.status != "ACCEPTED" {
            guard Date() < deadline else {
                throw AnchorTestError(description: "The anchor did not accept the customer in time, last status: \(customer.status)")
            }
            var requiredFields = (customer.fields ?? [:]).filter { $0.value.optional != true && $0.value.type != "binary" }
            if !requiredFields.isEmpty {
                let needsFirstName = requiredFields.removeValue(forKey: firstNameField) != nil
                customerData.fields = needsFirstName ? [.firstName(inventedWord)] : nil
                customerData.extraFields = Dictionary(uniqueKeysWithValues: requiredFields.map { ($0.key, value(for: $0.key, choices: $0.value.choices)) })
                customerId = try await kycService.putCustomerInfo(request: customerData).get().id
                otherFields.formUnion(requiredFields.keys)
            }
            try await Task.sleep(nanoseconds: 1_000_000_000)
            customer = try await kycService.getCustomerInfo(request: customerRequest).get()
        }

        XCTAssertEqual(customer.id, customerId)
        let providedFields = try XCTUnwrap(customer.providedFields)
        XCTAssertNotNil(providedFields[firstNameField])
        XCTAssertFalse(otherFields.isDisjoint(with: providedFields.keys))
    }

    /// The SEP-9 name of the field that the SDK sends for `firstName`.
    private let firstNameField = "first_name"

    private let inventedWord = "Testvalue"

    /// A valid value for a SEP-9 field: the first choice where the anchor lists any.
    private func value(for field: String, choices: [String]?) -> String {
        if let choice = choices?.first {
            return choice
        }
        switch field {
        case "birth_date", "id_issue_date":
            return "2001-02-03"
        case "id_expiration_date":
            return "2091-02-03"
        case "email_address":
            return "customer@example.com"
        case "address_country_code", "birth_country_code", "id_country_code":
            return "USA"
        default:
            return inventedWord
        }
    }
}

extension TransferServerServiceForDomainEnum: AnchorResult {
    func value() throws -> TransferServerService {
        switch self {
        case .success(let service): return service
        case .failure(let error): throw error
        }
    }
}

extension AnchorInfoResponseEnum: AnchorResult {
    func value() throws -> AnchorInfoResponse {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw error
        }
    }
}

extension DepositResponseEnum: AnchorResult {
    func value() throws -> DepositResponse {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw error
        }
    }
}

extension AnchorTransactionResponseEnum: AnchorResult {
    func value() throws -> AnchorTransactionResponse {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw error
        }
    }
}

extension KycServiceForDomainEnum: AnchorResult {
    func value() throws -> KycService {
        switch self {
        case .success(let service): return service
        case .failure(let error): throw error
        }
    }
}

extension GetCustomerInfoResponseEnum: AnchorResult {
    func value() throws -> GetCustomerInfoResponse {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw error
        }
    }
}

extension PutCustomerInfoResponseEnum: AnchorResult {
    func value() throws -> PutCustomerInfoResponse {
        switch self {
        case .success(let response): return response
        case .failure(let error): throw error
        }
    }
}
