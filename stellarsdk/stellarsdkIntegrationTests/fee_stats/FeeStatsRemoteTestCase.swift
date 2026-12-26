//
//  FeeStatsRemoteTestCase.swift
//  stellarsdk
//
//  Created by Christian Rogobete on 09.02.20.
//  Copyright © 2020 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

class FeeStatsRemoteTestCase: XCTestCase {

    func testGetFeeStats() async throws {
        let stats = try await StellarSDK.testNet().feeStats.getFeeStats().get()

        XCTAssertGreaterThan(try XCTUnwrap(Int(stats.lastLedger)), 0)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(UInt32(stats.lastLedgerBaseFee)), StellarProtocolConstants.MIN_BASE_FEE)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(Double(stats.ledgerCapacityUsage)), 0)

        let charged = stats.feeCharged
        try assertDistribution([charged.min, charged.p10, charged.p20, charged.p30, charged.p40, charged.p50, charged.p60,
                                charged.p70, charged.p80, charged.p90, charged.p95, charged.p99, charged.max], mode: charged.mode)
        let maxFee = stats.maxFee
        try assertDistribution([maxFee.min, maxFee.p10, maxFee.p20, maxFee.p30, maxFee.p40, maxFee.p50, maxFee.p60,
                                maxFee.p70, maxFee.p80, maxFee.p90, maxFee.p95, maxFee.p99, maxFee.max], mode: maxFee.mode)
    }

    /// Checks fees given from the minimum over the percentiles to the maximum: they never fall,
    /// and the most frequent fee lies between the first and the last.
    private func assertDistribution(_ fees: [String], mode: String, line: UInt = #line) throws {
        let values = try fees.map { try XCTUnwrap(Int($0), "not a number: \($0)", line: line) }
        XCTAssertEqual(values, values.sorted(), line: line)
        let modeValue = try XCTUnwrap(Int(mode), "not a number: \(mode)", line: line)
        XCTAssertGreaterThanOrEqual(modeValue, values[0], line: line)
        XCTAssertLessThanOrEqual(modeValue, values[values.count - 1], line: line)
    }
}
