import AsyncHTTPClient
import BudgetKit
@testable import BudgetServerCore
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Hummingbird
import Logging
import NIOCore
import Testing

/// A real local HTTP server that can send headers and part of a body, then leave the body unfinished.
private enum StalledModelFixture {
    static func body(_ text: String, stalled: Bool) -> ResponseBody {
        ResponseBody { writer in
            try await writer.write(ByteBuffer(string: " "))
            if stalled { try await Task.sleep(for: .seconds(2)) }
            try await writer.write(ByteBuffer(string: text))
            try await writer.finish(nil)
        }
    }

    static func withServer(_ run: (URL) async throws -> Void) async throws {
        let router = Router()
        router.get("/ok") { _, _ in Response(status: .ok, body: body("OK", stalled: false)) }
        router.get("/slow-headers") { _, _ in
            try await Task.sleep(for: .seconds(2))
            return Response(status: .ok)
        }
        router.post("/v1/chat/completions") { _, _ in
            Response(status: .ok, body: body(#"{"choices":[{"message":{"role":"assistant","content":"OK"}}]}"#, stalled: true))
        }
        router.post("/v1/systemone") { _, _ in
            Response(status: .ok, body: body(#"{"answers":{"category":{"type":"choice","choice":"dining","probabilities":{"dining":1}}}}"#, stalled: true))
        }
        let (ports, continuation) = AsyncStream.makeStream(of: Int.self)
        var logger = Logger(label: "stalled-model-test")
        logger.logLevel = .critical
        let app = Application(router: router, configuration: .init(address: .hostname("127.0.0.1", port: 0)),
                              onServerRunning: { continuation.yield($0.localAddress!.port!) }, logger: logger)
        let task = Task { try await app.runService(gracefulShutdownSignals: []) }
        defer { task.cancel() }
        var iterator = ports.makeAsyncIterator()
        let port = try #require(await iterator.next())
        try await run(URL(string: "http://127.0.0.1:\(port)")!)
    }
}

/// Keeps the production model clients and HTTP stack, with a short deadline so failures are quick in these tests.
private struct ShortModelTransport: HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var request = request
        request.timeoutInterval = 1
        return try await AHCTransport.shared.send(request)
    }
}

struct AHCTransportTests {
    @Test("A scheduled morning push still goes out once when the summary model stalls")
    func scheduledPushSurvivesStalledModel() async throws {
        try await StalledModelFixture.withServer { url in
            let apns = FakeAPNs()
            let clock = TestClock(PushFixture.at(9, 31))
            let (_, service) = try await PushFixture.service(apns: apns, clock: clock)
            let model = OpenAIChatModel(baseURL: url, model: "test", transport: ShortModelTransport())
            await service.api.reconfigure(chatModel: model, decisions: DecisionRouting())
            _ = try await service.morning.register(DeviceRegistration(token: PushFixture.token, environment: .sandbox,
                                                                       timeZone: "America/Los_Angeles", enabled: true))
            await service.morning.sendDue()
            #expect(apns.sent.count == 1)
            let device = try #require(try await service.morning.devices().first)
            #expect(device.lastSentDay == "2026-09-29" && device.lastError == nil && device.enabled)
            await service.morning.sendDue()
            #expect(apns.sent.count == 1)
        }
    }

    @Test("A stalled chat response falls back to a summary and leaves the HTTP client usable")
    func stalledChatBody() async throws {
        try await StalledModelFixture.withServer { url in
            let model = OpenAIChatModel(baseURL: url, model: "test", transport: ShortModelTransport())
            let digest = DayDigest(day: "2026-09-28", spent: Money(minorUnits: 500), everydaySpent: Money(minorUnits: 500),
                                   typicalDay: nil, count: 1, pendingCount: 0, places: [], facts: [], summary: "Spent $5.", writtenBy: nil)
            let fallback = await DigestWriter(model: model).write(digest)
            #expect(fallback.summary == digest.summary)
            #expect(fallback.writerProblem != nil)
            #expect(fallback.writtenBy == nil)
            let (data, response) = try await AHCTransport.shared.send(URLRequest(url: url.appending(path: "ok")))
            #expect(response.statusCode == 200 && String(decoding: data, as: UTF8.self) == " OK")
        }
    }

    @Test("A stalled decision response fails instead of keeping the sync queue waiting")
    func stalledDecisionBody() async throws {
        try await StalledModelFixture.withServer { url in
            let model = SystemOneDecisionModel(transport: .selfHosted(baseURL: url, model: "test", apiKey: nil),
                                               httpTransport: ShortModelTransport())
            let request = DecisionRequest(state: "A made-up charge", questions: ["category": .choice(instructions: "Category", options: [("dining", "Dining")])])
            await #expect(throws: HTTPClientError.deadlineExceeded) { try await model.decide([request]) }
        }
    }

    @Test("A request deadline also applies before headers, with fractional seconds preserved")
    func stalledHeaders() async throws {
        try await StalledModelFixture.withServer { url in
            var request = URLRequest(url: url.appending(path: "slow-headers"))
            request.timeoutInterval = 0.2
            let clock = ContinuousClock()
            let started = clock.now
            await #expect(throws: HTTPClientError.deadlineExceeded) { try await AHCTransport.shared.send(request) }
            let elapsed = started.duration(to: clock.now)
            #expect(elapsed >= .milliseconds(150) && elapsed < .seconds(2))
        }
    }
}
