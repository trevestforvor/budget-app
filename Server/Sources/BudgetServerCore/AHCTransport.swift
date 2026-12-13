import AsyncHTTPClient
import BudgetKit
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import NIOCore
import NIOFoundationCompat
import NIOHTTP1

/// `HTTPTransport` over AsyncHTTPClient — the server's network layer for providers, models and APNs.
public struct AHCTransport: HTTPTransport {
    private let client: HTTPClient

    /// A long-lived client; lives for the process.
    public static let shared = AHCTransport(client: HTTPClient(eventLoopGroupProvider: .singleton))

    init(client: HTTPClient) { self.client = client }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let seconds = request.timeoutInterval > 0 ? request.timeoutInterval : 60
        // AsyncHTTPClient's execute deadline ends when the response headers arrive. Keep a deadline over the body
        // too: a model that sends headers and then stalls mustn't hold every sync and morning summary behind it.
        return try await withThrowingTaskGroup(of: (Data, HTTPURLResponse).self) { group in
            group.addTask { try await execute(request, timeout: seconds) }
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                throw HTTPClientError.deadlineExceeded
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }

    private func execute(_ request: URLRequest, timeout seconds: TimeInterval) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url else { throw BudgetAPIError.rejected("request has no URL") }
        var r = HTTPClientRequest(url: url.absoluteString)
        r.method = HTTPMethod(rawValue: request.httpMethod ?? "GET")
        for (name, value) in request.allHTTPHeaderFields ?? [:] { r.headers.add(name: name, value: value) }
        if let body = request.httpBody { r.body = .bytes(ByteBuffer(data: body)) }
        let response = try await client.execute(r, timeout: .nanoseconds(Int64(seconds * 1_000_000_000)))
        let buffer = try await response.body.collect(upTo: 64 * 1024 * 1024)
        var headers: [String: String] = [:]
        for header in response.headers { headers[header.name] = header.value }
        guard let http = HTTPURLResponse(url: url, statusCode: Int(response.status.code), httpVersion: "HTTP/1.1", headerFields: headers) else {
            throw BudgetAPIError.unreachable
        }
        return (Data(buffer: buffer), http)
    }
}
