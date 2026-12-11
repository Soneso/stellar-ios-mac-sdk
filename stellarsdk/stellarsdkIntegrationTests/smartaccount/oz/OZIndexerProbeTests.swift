import XCTest

final class OZIndexerProbeTests: XCTestCase {
    func testHTTPErrorStatusIsReachable() throws {
        XCTAssertNil(try classifyIndexerProbeOutcome(.success(500)))
    }

    func testConnectionFailuresAreUnreachable() throws {
        for code: URLError.Code in [.cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
                                    .notConnectedToInternet, .timedOut, .networkConnectionLost] {
            let error = URLError(code)
            XCTAssertEqual(try classifyIndexerProbeOutcome(.failure(error)), error.localizedDescription)
        }
    }

    func testProbeDeadlineIsUnreachable() throws {
        XCTAssertEqual(try classifyIndexerProbeOutcome(.failure(IndexerProbeDeadline())),
                       "no response headers after 5 s")
    }

    func testTLSFailureIsRethrown() {
        let error = URLError(.secureConnectionFailed)
        XCTAssertThrowsError(try classifyIndexerProbeOutcome(.failure(error))) {
            XCTAssertEqual(($0 as? URLError)?.code, error.code)
        }
    }

    func testUnknownErrorIsRethrown() {
        let error = NSError(domain: "IndexerProbeTests", code: 1)
        XCTAssertThrowsError(try classifyIndexerProbeOutcome(.failure(error))) {
            XCTAssertTrue(($0 as NSError) === error)
        }
    }
}
