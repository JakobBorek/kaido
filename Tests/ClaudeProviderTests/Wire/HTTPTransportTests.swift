import Foundation
import Synchronization
import Testing
import WingsuitCore
import WingsuitMocks

@testable import ClaudeProvider

@Suite("HTTP transport", .timeLimit(.minutes(2)))
struct HTTPTransportTests {
  private let request = WireRequest(
    path: "/v1/messages", headers: ["anthropic-beta": "one,two"], body: Data("{\"a\":1}".utf8))

  private func transport(
    _ server: LoopbackServer, key: any SecretStoring = FixedKey(), idle: Duration = .seconds(30),
    clock: any Clock<Duration> = InstantClock(),
    timeAsleep: @escaping @Sendable () -> Duration = { .zero }
  ) throws -> HTTPTransport {
    var options = HTTPTransport.Options()
    options.idleTimeout = idle
    return HTTPTransport(
      secrets: key, endpoint: try APIEndpoint(server.url), options: options, clock: clock,
      timeAsleep: timeAsleep)
  }

  // MARK: Requests

  @Test("sends the documented headers and the exact body")
  func requestShape() async throws {
    let server = try LoopbackServer { _ in .eventStream(RecordedStreams.toolUse) }
    var request = request
    request.headers["Authorization"] = "Bearer someone-else"
    let (events, error) = try await transport(server, key: FixedKey(key: " sk-ant-test-key\n"))
      .stream(request).collect()
    #expect(error == nil)
    #expect(events.map(\.type) == RecordedStreams.toolUseTypes)
    let sent = try #require(server.requests.first)
    #expect(sent.method == "POST")
    #expect(sent.path == "/v1/messages")
    #expect(sent.body == request.body)
    #expect(sent.headers["authorization"] == "Bearer sk-ant-test-key")
    #expect(sent.headers["anthropic-version"] == "2026-10-21")
    #expect(sent.headers["anthropic-beta"] == "one,two")
    #expect(sent.headers["content-type"] == "application/json")
    #expect(sent.headers["accept-encoding"] == "identity")
    #expect(sent.headers["accept-language"] == "en", "the user's languages stay private")
    #expect(sent.headers["cookie"] == nil)
  }

  @Test("nothing is sent without a usable key")
  func keys() async throws {
    let server = try LoopbackServer { _ in .eventStream(RecordedStreams.toolUse) }
    let cases: [(any SecretStoring, ProviderError)] = [
      (FixedKey(key: nil), .missingCredential), (FixedKey(key: " \n"), .missingCredential),
      (FixedKey(key: "sk-ant-test\r\nx-evil: 1"), .invalidCredential),
      (FixedKey(key: "sk-ant-tést"), .invalidCredential), (LockedKeychain(), .missingCredential),
    ]
    for (key, expected) in cases {
      let transport = try transport(server, key: key)
      let (events, error) = await transport.stream(request).collect()
      #expect(events.isEmpty)
      #expect(error as? ProviderError == expected)
      await #expect(throws: expected) { try await transport.warmUp() }
      await #expect(throws: expected) {
        try await transport.fetch(path: "/v1/models", headers: [:])
      }
    }
    #expect(server.connections == 0)
  }

  @Test("plain HTTP only reaches this Mac")
  func endpoints() throws {
    for good in [
      "https://api.anthropic.com", "https://proxy.example:8443/", "http://127.0.0.1:8080",
      "http://localhost:1", "http://[::1]:9",
    ] {
      _ = try APIEndpoint(try #require(URL(string: good)))
    }
    for bad in [
      "http://api.anthropic.com", "http://192.168.1.2", "http://127.0.0.1.evil.example", "ftp://x",
      "http://localhost.evil.example", "https://user:pw@api.anthropic.com", "https://a.example/v1",
      "https://a.example?x=1", "file:///tmp",
    ] {
      let url = try #require(URL(string: bad))
      #expect(throws: ProviderError.self, "\(bad)") { try APIEndpoint(url) }
    }
    #expect(
      try APIEndpoint.anthropic.url(for: "/v1/x").absoluteString == "https://api.anthropic.com/v1/x"
    )
    #expect(throws: ProviderError.self) { try APIEndpoint.anthropic.url(for: "@evil.example/") }
  }

  @Test("never follows a redirect")
  func redirect() async throws {
    let other = try LoopbackServer { _ in .eventStream(RecordedStreams.toolUse) }
    let target = other.url.appending(path: "stolen").absoluteString
    let server = try LoopbackServer { _ in
      [.head(307, ["location": target, "content-length": "0"])]
    }
    let transport = try transport(server)
    let (events, error) = await transport.stream(request).collect()
    #expect(events.isEmpty)
    #expect(error as? ProviderError == WireFailure.unexpectedReply.error)
    await #expect(throws: ProviderError.self) {
      try await transport.fetch(path: "/v1/models", headers: [:])
    }
    #expect(other.requests.isEmpty)
  }

  // MARK: Streams

  @Test("slow drips, one byte at a time")
  func drip() async throws {
    let server = try LoopbackServer { _ in
      .eventStream(RecordedStreams.toolUse, piecesOf: 1, pause: .microseconds(20))
    }
    let (events, error) = try await transport(server).stream(request).collect()
    #expect(error == nil)
    #expect(events.map(\.type) == RecordedStreams.toolUseTypes)
  }

  @Test("delivers each event when it arrives, not at the end")
  func noBuffering() async throws {
    let release = DispatchSemaphore(value: 0)
    let server = try LoopbackServer { _ in
      [
        .eventStreamHead, .chunk(RecordedStreams.beginning), .run { release.wait() },
        .chunk(String(RecordedStreams.toolUse.dropFirst(0))), .endOfBody,
      ]
    }
    var seen = 0
    for try await _ in try transport(server).stream(request) {
      seen += 1
      // The server goes on only after both events of the first piece have been read.
      if seen == 2 { release.signal() }
    }
    #expect(seen == 2 + RecordedStreams.toolUseTypes.count)
  }

  @Test("ends at message_stop, even if the server keeps the connection open")
  func endsPromptly() async throws {
    let server = try LoopbackServer { _ in
      [.eventStreamHead, .chunk(RecordedStreams.toolUse), .hang]
    }
    let (events, error) = try await transport(server).stream(request).collect()
    #expect(error == nil)
    #expect(events.last?.type == "message_stop")
  }

  @Test("a reply cut off in the middle is reported and not repeated")
  func cutOff() async throws {
    let half = String(RecordedStreams.toolUse.prefix(RecordedStreams.toolUse.count / 2))
    let endings: [(String, [LoopbackServer.Step])] = [
      ("orderly", [.endOfBody]), ("closed", [.close]),
      ("reset", [.reset]),
      ("nonsense", [.send("zz\r\n"), .close]),
    ]
    for (name, ending) in endings {
      // A malformed chunk in the same socket read can invalidate the entire
      // HTTP response. Interrupt only after the client has received an event.
      let received = DispatchSemaphore(value: 0)
      let server = try LoopbackServer { _ in
        [.eventStreamHead, .chunk(half), .run { _ = received.wait(timeout: .now() + 5) }] + ending
      }
      let (events, error) = try await transport(server).stream(request).collect {
        received.signal()
      }
      #expect(!events.isEmpty, "\(name)")
      guard case .streamInterrupted = error as? ProviderError else {
        Issue.record("\(name): \(String(describing: error))")
        continue
      }
      #expect(server.requests.count == 1, "\(name)")
    }
  }

  @Test("an error event ends the stream")
  func errorEvent() async throws {
    let server = try LoopbackServer { _ in
      [
        .eventStreamHead, .chunk(RecordedStreams.beginning),
        .chunk(RecordedStreams.error("overloaded_error")), .hang,
      ]
    }
    let (events, error) = try await transport(server).stream(request).collect()
    #expect(events.count == 2)
    #expect(error as? ProviderError == .overloaded)
    #expect(server.requests.count == 1, "events were delivered, so it's not repeated")
    #expect(await eventually { !server.disconnects.isEmpty }, "the connection is dropped")
  }

  @Test("silence ends the stream, any sign of life keeps it")
  func idle() async throws {
    let lively = try LoopbackServer { _ in
      var steps: [LoopbackServer.Step] = [.eventStreamHead, .chunk(RecordedStreams.beginning)]
      for _ in 0..<6 { steps += [.pause(.milliseconds(400)), .chunk(RecordedStreams.ping)] }
      return steps + [.chunk(RecordedStreams.toolUse), .endOfBody]
    }
    let silent = try LoopbackServer { _ in
      [.eventStreamHead, .chunk(RecordedStreams.beginning), .hang]
    }
    // The pings take longer than the timeout in total, but each one starts it again.
    let (_, noError) = try await transport(lively, idle: .milliseconds(1500))
      .stream(request).collect()
    #expect(noError == nil)
    let (events, error) = try await transport(silent, idle: .milliseconds(500))
      .stream(request).collect()
    #expect(events.count == 2)
    #expect(error as? ProviderError == .streamInterrupted("Claude didn't answer in time."))
  }

  @Test("a web page instead of events")
  func foreignPage() async throws {
    let server = try LoopbackServer { _ in
      .json(200, "<html>Please log in</html>", headers: ["content-type": "text/html"])
    }
    let transport = try transport(server)
    let (events, error) = await transport.stream(request).collect()
    #expect(events.isEmpty)
    #expect(error as? ProviderError == WireFailure.unexpectedReply.error)
    await #expect(throws: WireFailure.unexpectedReply.error) {
      try await transport.fetch(path: "/v1/models", headers: [:])
    }
  }

  // MARK: Retries

  @Test("tries again after transient failures, with growing waits")
  func retries() async throws {
    let clock = InstantClock()
    let server = try LoopbackServer { request in
      switch request.number {
      case 1: .apiError(529, "overloaded_error")
      case 2: .apiError(500, "api_error")
      case 3: [.eventStreamHead, .chunk(RecordedStreams.error("overloaded_error")), .endOfBody]
      default: .eventStream(RecordedStreams.toolUse)
      }
    }
    let (events, error) = try await transport(server, clock: clock).stream(request).collect()
    #expect(error == nil)
    #expect(events.map(\.type) == RecordedStreams.toolUseTypes, "each event arrives once")
    #expect(server.requests.count == 4)
    #expect(server.requests.allSatisfy { $0.body == request.body })
    #expect(clock.waits.count == 3)
    #expect(zip(clock.waits, [0.25, 0.5, 1]).allSatisfy { $0.seconds > $1 * 0.9 })
    #expect(zip(clock.waits, [0.5, 1, 2]).allSatisfy { $0.seconds <= $1 })
  }

  @Test("gives up after four attempts with the last error")
  func givesUp() async throws {
    let server = try LoopbackServer { _ in .apiError(529, "overloaded_error") }
    let transport = try transport(server)
    let (_, error) = await transport.stream(request).collect()
    #expect(error as? ProviderError == .overloaded)
    #expect(server.requests.count == 4)
  }

  @Test("429 with retry-after waits that long, without it backs off")
  func rateLimit() async throws {
    let clock = InstantClock()
    let server = try LoopbackServer { request in
      switch request.number {
      case 1: .apiError(429, "rate_limit_error", headers: ["retry-after": "7"])
      case 2: .apiError(429, "rate_limit_error")
      default: .eventStream(RecordedStreams.toolUse)
      }
    }
    let (_, error) = try await transport(server, clock: clock).stream(request).collect()
    #expect(error == nil)
    #expect(clock.waits.count == 2)
    #expect(clock.waits[0].seconds > 6.9 && clock.waits[0].seconds < 7.3)
    #expect(clock.waits[1].seconds <= 1)
  }

  @Test("a long retry-after is the caller's business")
  func longRetryAfter() async throws {
    let clock = InstantClock()
    let server = try LoopbackServer { _ in
      .apiError(429, "rate_limit_error", headers: ["retry-after": "120"])
    }
    let (_, error) = try await transport(server, clock: clock).stream(request).collect()
    #expect(error as? ProviderError == .rateLimited(retryAfter: .seconds(120)))
    #expect(server.requests.count == 1)
    #expect(clock.waits.isEmpty)
  }

  @Test("errors that waiting can't fix aren't repeated")
  func permanent() async throws {
    let cases: [([LoopbackServer.Step], ProviderError)] = [
      (.apiError(401, "authentication_error"), .invalidCredential),
      (.apiError(400, "invalid_request_error", "Bad field"), .badRequest("Bad field")),
      (.apiError(402, "billing_error", "Pay"), .billing("Pay")),
      (
        .apiError(429, "rate_limit_error", "Cap", code: "enforced_spend_limit_reached"),
        .billing("Cap")
      ),
      (
        .apiError(500, "api_error", "No", headers: ["x-should-retry": "false"]),
        .server(status: 500, message: "No")
      ),
    ]
    for (reply, expected) in cases {
      let server = try LoopbackServer { _ in reply }
      let (_, error) = try await transport(server).stream(request).collect()
      #expect(error as? ProviderError == expected)
      #expect(server.requests.count == 1)
    }
  }

  @Test("a connection the server closed is replaced without waiting")
  func staleConnection() async throws {
    let clock = InstantClock()
    let server = try LoopbackServer { request in
      request.number == 2 ? [.close] : Self.completeStream
    }
    let transport = try transport(server, clock: clock)
    for _ in 0..<2 {
      let (events, error) = await transport.stream(request).collect()
      #expect(error == nil)
      #expect(events.count == RecordedStreams.toolUseTypes.count)
    }
    #expect(server.requests.count == 3)
    #expect(clock.waits.isEmpty)
  }

  @Test("nobody there")
  func unreachable() async throws {
    let server = try LoopbackServer { _ in [] }
    let transport = try transport(server)
    server.stop()
    try await Task.sleep(for: .milliseconds(200))
    let (_, error) = await transport.stream(request).collect()
    guard case .network = error as? ProviderError else {
      Issue.record("expected a network error, got \(String(describing: error))")
      return
    }
  }

  // MARK: Cancellation

  @Test("cancelling the consumer closes the connection at once")
  func cancellation() async throws {
    let server = try LoopbackServer { _ in
      [.eventStreamHead, .chunk(RecordedStreams.beginning), .hang]
    }
    let transport = try transport(server)
    let (started, signal) = AsyncStream<Void>.makeStream()
    let consumer = Task {
      var count = 0
      for try await _ in transport.stream(request) {
        count += 1
        signal.yield()
      }
      return count
    }
    for await _ in started { break }
    let cancelled = MonotonicTime.now()
    consumer.cancel()
    #expect(await eventually { !server.disconnects.isEmpty })
    let delay = try #require(server.disconnects.first).milliseconds(since: cancelled)
    #expect(delay < 1000)
    _ = try await consumer.value
  }

  @Test("leaving the loop closes the connection too")
  func abandoned() async throws {
    let server = try LoopbackServer { _ in
      [.eventStreamHead, .chunk(RecordedStreams.beginning), .hang]
    }
    let transport = try transport(server)
    for try await _ in transport.stream(request) { break }
    #expect(await eventually { !server.disconnects.isEmpty })
  }

  @Test("cancelling during a wait stops the retries")
  func cancelledWait() async throws {
    let server = try LoopbackServer { _ in
      .apiError(429, "rate_limit_error", headers: ["retry-after": "15"])
    }
    let transport = try transport(server, clock: ContinuousClock())
    let consumer = Task { await transport.stream(request).collect() }
    #expect(await eventually { server.requests.count == 1 })
    try await Task.sleep(for: .milliseconds(100))
    // From here on, because on a busy Mac the first request alone can take a while.
    let start = MonotonicTime.now()
    consumer.cancel()
    _ = await consumer.value
    #expect(MonotonicTime.now().milliseconds(since: start) < 12_000)
    #expect(server.requests.count == 1)
  }

  // MARK: Connection

  // A chunked stream can deliver message_stop before HTTP's terminating
  // chunk. Use a fixed length to make the socket reusable at the last byte.
  private static var completeStream: [LoopbackServer.Step] {
    let body = RecordedStreams.toolUse
    return [
      .head(200, ["content-type": "text/event-stream", "content-length": "\(body.utf8.count)"]),
      .send(body),
    ]
  }

  @Test("warming up opens the one connection that requests then share")
  func warmConnection() async throws {
    // The system takes the connection back a moment after the reply is over. On a busy Mac that's later than the next request here,
    // and never later than somebody's next sentence. So the pause grows until it was long enough.
    for pause in [100, 400, 1200] where try await connections(pause: .milliseconds(pause)) == 1 {
      return
    }
    Issue.record("Each request opened a connection of its own.")
  }

  private func connections(pause: Duration) async throws -> Int {
    let server = try LoopbackServer { request in
      request.method == "GET" ? .json(200, "{\"data\":[]}") : Self.completeStream
    }
    let transport = try transport(server)
    // Several callers at once share one attempt.
    try await withThrowingTaskGroup { group in
      for _ in 0..<8 { group.addTask { try await transport.warmUp() } }
      try await group.waitForAll()
    }
    #expect(server.requests.map(\.path) == ["/v1/models?limit=1"])
    for _ in 0..<3 {
      try await Task.sleep(for: pause)
      let (_, error) = await transport.stream(request).collect()
      #expect(error == nil)
    }
    try await transport.warmUp()
    #expect(server.requests.count == 4, "a connection in use needs no warming up")
    return server.connections
  }

  @Test("warming up reports a bad key, but a busy server is warm enough")
  func warmUpErrors() async throws {
    let refused = try LoopbackServer { _ in .apiError(401, "authentication_error") }
    let transport = try transport(refused)
    await #expect(throws: ProviderError.invalidCredential) { try await transport.warmUp() }
    let busy = try LoopbackServer { _ in .apiError(529, "overloaded_error") }
    try await self.transport(busy).warmUp()
    #expect(busy.requests.count == 1)
    let gone = try LoopbackServer { _ in [.close] }
    let lost = try self.transport(gone)
    await #expect(throws: ProviderError.self) { try await lost.warmUp() }
  }

  @Test("after sleep it starts with a new connection")
  func sleep() async throws {
    let asleep = Mutex(Duration.zero)
    let server = try LoopbackServer { request in
      request.method == "GET" ? .json(200, "{}") : Self.completeStream
    }
    let transport = try transport(server, timeAsleep: { asleep.withLock { $0 } })
    _ = await transport.stream(request).collect()
    _ = await transport.stream(request).collect()
    #expect(server.connections == 1)
    // A reply is handed over before its connection has come to rest. The Mac doesn't fall asleep in between.
    try await Task.sleep(for: .milliseconds(250))
    asleep.withLock { $0 = .seconds(600) }
    try await transport.warmUp()
    #expect(server.connections == 2)
    // It stays with the new one. On a busy Mac that one takes a while to come to rest, so it gets more than one chance.
    var before = 0
    for pause in [250, 600, 1500] {
      before = server.connections
      try await Task.sleep(for: .milliseconds(pause))
      let (_, error) = await transport.stream(request).collect()
      #expect(error == nil)
      if server.connections == before { break }
    }
    #expect(server.connections == before)
  }

  @Test("the time asleep stands still while the Mac is awake")
  func clocks() {
    let before = HTTPTransport.timeAsleep()
    #expect(before >= .zero)
    #expect(HTTPTransport.timeAsleep() - before < .seconds(2))
  }

  @Test("many streams at the same time")
  func parallel() async throws {
    let server = try LoopbackServer { _ in
      .eventStream(RecordedStreams.toolUse, piecesOf: 50, pause: .microseconds(200))
    }
    let transport = try transport(server)
    let results = await withTaskGroup { group in
      for _ in 0..<12 { group.addTask { await transport.stream(request).collect() } }
      return await group.reduce(into: []) { $0.append(($1.elements.map(\.type), $1.error == nil)) }
    }
    #expect(results.count == 12)
    #expect(results.allSatisfy { $0.0 == RecordedStreams.toolUseTypes && $0.1 })
  }

  @Test("a transport may go away before its streams end")
  func lifetime() async throws {
    let server = try LoopbackServer { _ in
      .eventStream(RecordedStreams.toolUse, piecesOf: 200, pause: .milliseconds(1))
    }
    for _ in 0..<20 {
      let stream = try transport(server).stream(request)
      let (events, error) = await stream.collect()
      #expect(error == nil)
      #expect(events.count == RecordedStreams.toolUseTypes.count)
    }
  }

  // MARK: Fetching

  @Test("fetch returns JSON, retries, and maps errors")
  func fetch() async throws {
    let server = try LoopbackServer { request in
      switch request.path {
      case "/busy" where request.number < 3: .apiError(503, "overloaded_error")
      case "/denied": .apiError(401, "authentication_error")
      default: .json(200, "{\"ok\":1.0}")
      }
    }
    let transport = try transport(server)
    #expect(
      try await transport.fetch(path: "/busy", headers: ["x-test": "1"]) == ["ok": .double(1)])
    #expect(server.requests.count == 3)
    #expect(server.requests.last?.headers["x-test"] == "1")
    #expect(server.requests.last?.method == "GET")
    await #expect(throws: ProviderError.invalidCredential) {
      try await transport.fetch(path: "/denied", headers: [:])
    }
  }

  @Test("cancelling a fetch throws CancellationError")
  func cancelledFetch() async throws {
    let server = try LoopbackServer { _ in [.hang] }
    let transport = try transport(server)
    let task = Task { try await transport.fetch(path: "/v1/models", headers: [:]) }
    #expect(await eventually { server.requests.count == 1 })
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
  }
}
