//
//  HealthRemoteTestCase.swift
//  stellarsdk
//
//  Created by Soneso on 05/10/2025.
//  Copyright © 2025 Soneso. All rights reserved.
//

import XCTest
import stellarsdk

class HealthRemoteTestCase: XCTestCase {

    func testGetHealth() async throws {
        let health = try await StellarSDK.testNet().health.getHealth().get()

        XCTAssertTrue(health.databaseConnected)
        XCTAssertTrue(health.coreUp)
        XCTAssertTrue(health.coreSynced)
        XCTAssertTrue(health.isHealthy)
    }
}
