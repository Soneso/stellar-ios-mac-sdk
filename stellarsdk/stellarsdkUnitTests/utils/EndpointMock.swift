//
//  EndpointMock.swift
//  stellarsdkUnitTests
//

import XCTest

/// Answers the requests to one endpoint and records each of them.
///
/// Keep the mock in a stored property of the test class: it stops answering when it is released.
final class EndpointMock: ResponsesMock {

    private let method: String
    private let host: String
    private let path: String
    private let handler: MockHandler
    private let lock = NSLock()
    private var recordedRequests: [URLRequest] = []

    /// Answers with what `handler` returns, for an answer that depends on the request.
    ///
    /// The status is 200 until `handler` sets `statusCode` on the `RequestMock` it receives, and a
    /// set status stays for later requests. The request `handler` receives has its body in `httpBody`.
    ///
    /// - Parameter path: The exact path, or a pattern of `RequestMock`: `*` matches any path, and
    ///   any segment within a longer one.
    init(method: String = "GET", host: String, path: String, handler: @escaping MockHandler) {
        self.method = method
        self.host = host
        self.path = path
        self.handler = handler
        super.init()
    }

    /// Answers every request with the same status and body.
    convenience init(method: String = "GET", host: String, path: String, statusCode: Int = 200, body: String) {
        self.init(method: method, host: host, path: path) { mock, _ in
            mock.statusCode = statusCode
            return body
        }
    }

    /// The answered requests in the order of arrival, each with its body in `httpBody`.
    var requests: [URLRequest] {
        lock.withLock { recordedRequests }
    }

    /// The answered request; the test fails unless there is exactly one.
    func singleRequest(file: StaticString = #filePath, line: UInt = #line) throws -> URLRequest {
        let requests = self.requests
        XCTAssertEqual(requests.count, 1, "requests to \(method) \(host)\(path)", file: file, line: line)
        return try XCTUnwrap(requests.first, file: file, line: line)
    }

    override func requestMock() -> RequestMock {
        RequestMock(host: host, path: path, httpMethod: method) { [weak self, handler] mock, request in
            // A body stream can be read only once, so the record and the handler share its bytes.
            var readRequest = request
            readRequest.httpBody = request.httpBody ?? request.httpBodyStream?.readfully()
            self?.record(readRequest)
            return handler(mock, readRequest)
        }
    }

    private func record(_ request: URLRequest) {
        lock.withLock { recordedRequests.append(request) }
    }
}

/// What a recorded request carries, decoded for an exact comparison that ignores the order.
extension URLRequest {

    /// The value of the `Authorization` header.
    var authorization: String? {
        value(forHTTPHeaderField: "Authorization")
    }

    /// The decoded query parameters by name.
    func queryFields(file: StaticString = #filePath, line: UInt = #line) throws -> [String: String] {
        try urlEncodedFields(url?.query ?? "", file: file, line: line)
    }

    /// The decoded fields of an `application/x-www-form-urlencoded` body by name.
    func formFields(file: StaticString = #filePath, line: UInt = #line) throws -> [String: String] {
        try urlEncodedFields(bodyText(), file: file, line: line)
    }

    /// The fields and files of a `multipart/form-data` body by name. File contents must be UTF-8.
    func multipartFields(file: StaticString = #filePath, line: UInt = #line) throws -> [String: String] {
        let contentType = try XCTUnwrap(value(forHTTPHeaderField: "Content-Type"))
        let boundary = try XCTUnwrap(contentType.range(of: "boundary=").map { contentType[$0.upperBound...] })
        let lineBreak = "\r\n"
        // The first piece precedes the first boundary, the last one follows the closing boundary.
        let parts = try (lineBreak + bodyText())
            .components(separatedBy: "\(lineBreak)--\(boundary)").dropFirst().dropLast()
        let fields = try parts.map { part in
            let headerEnd = try XCTUnwrap(part.range(of: lineBreak + lineBreak))
            let nameStart = try XCTUnwrap(part.range(of: "name=\""))
            let name = part[nameStart.upperBound...].prefix { $0 != "\"" }
            return (String(name), String(part[headerEnd.upperBound...]))
        }
        return uniqueFields(fields, file: file, line: line)
    }

    /// The object of a JSON body.
    func jsonFields() throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(httpBody)) as? NSDictionary)
    }

    private func bodyText() throws -> String {
        try XCTUnwrap(String(data: XCTUnwrap(httpBody), encoding: .utf8))
    }

    /// Decodes `name=value` pairs as a server does, for which `+` is a space.
    private func urlEncodedFields(_ encoded: String, file: StaticString, line: UInt) throws -> [String: String] {
        let query = encoded.replacingOccurrences(of: "+", with: "%20")
        let items = try XCTUnwrap(URLComponents(string: "?\(query)")?.queryItems)
        return uniqueFields(try items.map { ($0.name, try XCTUnwrap($0.value)) }, file: file, line: line)
    }

    /// The fields by name; the test fails when a name repeats.
    private func uniqueFields(_ fields: [(String, String)], file: StaticString, line: UInt) -> [String: String] {
        let fieldsByName = Dictionary(fields, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(fieldsByName.count, fields.count, "a name repeats in \(fields.map(\.0))",
                       file: file, line: line)
        return fieldsByName
    }
}
