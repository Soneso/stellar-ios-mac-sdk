import XCTest
import stellarsdk

struct IndexerProbeDeadline: Error {}

func classifyIndexerProbeOutcome(_ outcome: Result<Int, Error>) throws -> String? {
    switch outcome {
    case .success: return nil
    case .failure(is IndexerProbeDeadline): return "no response headers after 5 s"
    case .failure(let error as URLError) where [URLError.Code.cannotFindHost, .cannotConnectToHost,
        .dnsLookupFailed, .notConnectedToInternet, .timedOut, .networkConnectionLost].contains(error.code):
        return error.localizedDescription
    case .failure(let error): throw error
    }
}

private final class IndexerProbeRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

func requireTestnetIndexer() async throws {
    let urlString = try XCTUnwrap(OZIndexerClient.getDefaultUrl(networkPassphrase: Network.testnet.passphrase))
    let url = try XCTUnwrap(URL(string: urlString))
    let session = URLSession(configuration: .ephemeral, delegate: IndexerProbeRedirectDelegate(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    let outcome: Result<Int, Error>
    do {
        outcome = .success(try await withThrowingTaskGroup(of: Int.self) { group in
            defer { group.cancelAll() }
            group.addTask {
                // Returning at the headers avoids waiting for or consuming the response body.
                let (_, response) = try await session.bytes(from: url)
                return try XCTUnwrap(response as? HTTPURLResponse).statusCode
            }
            group.addTask {
                try await Task.sleep(nanoseconds: 5_000_000_000)
                throw IndexerProbeDeadline()
            }
            return try await group.next()!
        })
    } catch {
        outcome = .failure(error)
    }
    if let cause = try classifyIndexerProbeOutcome(outcome) {
        throw XCTSkip("Mercury testnet indexer unreachable (\(url.host ?? urlString): \(cause)); live indexer test skipped")
    }
}
