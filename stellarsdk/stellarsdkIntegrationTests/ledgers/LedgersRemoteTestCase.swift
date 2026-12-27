//
//  LedgersRemoteTestCase.swift
//  stellarsdkTests
//
//  Created by Rogobete Christian on 03.02.18.
//  Copyright © 2018 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

private let sdk = StellarSDK.testNet()

class LedgersRemoteTestCase: XCTestCase {

    func testGetLedgers() async throws {
        let limit = 10
        let cursor = try await sdk.settledLedgerCursor()
        let firstPage = try await sdk.ledgers.getLedgers(cursor: String(cursor), order: .descending, limit: limit).get()
        let secondPage = try await firstPage.getNextPage().get()
        XCTAssertEqual(firstPage.records.count, limit)
        XCTAssertEqual(secondPage.records.count, limit)
        let ledgers = firstPage.records + secondPage.records
        for (ledger, olderLedger) in zip(ledgers, ledgers.dropFirst()) {
            XCTAssertEqual(ledger.sequenceNumber, olderLedger.sequenceNumber + 1)
            XCTAssertEqual(ledger.previousHashXdr, olderLedger.hashXdr)
        }

        // The records of a previous page are in ascending order.
        let previousPage = try await secondPage.getPreviousPage().get()
        XCTAssertEqual(previousPage.records.reversed().map(\.hashXdr), firstPage.records.map(\.hashXdr))

        let listed = try XCTUnwrap(ledgers.last)
        let ledger = try await sdk.ledgers.getLedger(sequenceNumber: String(listed.sequenceNumber)).get()
        XCTAssertEqual(ledger.sequenceNumber, listed.sequenceNumber)
        XCTAssertEqual(ledger.hashXdr, listed.hashXdr)
        XCTAssertEqual(ledger.headerXdr, listed.headerXdr)

        let headerData = try XCTUnwrap(Data(base64Encoded: ledger.headerXdr))
        let header = try XDRDecoder.decode(LedgerHeaderXDR.self, data: headerData)
        let stroopsPerXlm = Decimal(StellarProtocolConstants.stroopsPerXlm)
        XCTAssertEqual(Int64(header.ledgerSeq), ledger.sequenceNumber)
        XCTAssertEqual(Decimal(header.totalCoins) / stroopsPerXlm, Decimal(string: ledger.totalCoins))
        XCTAssertEqual(Decimal(header.feePool) / stroopsPerXlm, Decimal(string: ledger.feePool))
        XCTAssertEqual(Int(header.baseFee), ledger.baseFeeInStroops)
        XCTAssertEqual(Int(header.baseReserve), ledger.baseReserveInStroops)
        XCTAssertEqual(Decimal(header.ledgerVersion), ledger.protocolVersion)
    }
}
