import Foundation
import Synchronization
import Testing
import WingsuitCore
import WingsuitMocks

@testable import ClaudeProvider

/// Real timings. They need an optimized build and a quiet machine:
///
///     scripts/build.sh --module ClaudeProvider -c release --build-tests -Xswiftc -enable-testing
///     WINGSUIT_TIMING_TESTS=1 scripts/quiet.sh env WINGSUIT_LOCK_DIR="$(mktemp -d)" \
///       scripts/test.sh --module ClaudeProvider -c release -Xswiftc -enable-testing --filter Timing
///
/// The second lock folder is needed because `quiet.sh` already holds every build slot.
@Suite(
  "Timing", .serialized,
  .enabled(if: ProcessInfo.processInfo.environment["WINGSUIT_TIMING_TESTS"] == "1"))
struct WireTimingTests {
  private static let delta =
    "event: content_block_delta\ndata: {\"type\":\"content_block_delta\",\"index\":0,"
    + "\"delta\":{\"type\":\"text_delta\",\"text\":\" weather\"}}\n\n"

  /// Runs `body` five times and returns the best time in seconds.
  private func best(_ body: () throws -> Void) rethrows -> Double {
    var best = Double.infinity
    for _ in 0..<5 {
      let start = MonotonicTime.now()
      try body()
      best = min(best, MonotonicTime.now().milliseconds(since: start) / 1000)
    }
    return best
  }

  private func report(_ name: String, _ samples: [Double]) {
    let sorted = samples.sorted()
    func percentile(_ fraction: Double) -> String {
      let value = sorted[min(sorted.count - 1, Int(fraction * Double(sorted.count)))]
      return String(format: "%.0f", value * 1000)
    }
    print(
      "TIMING \(name): p50 \(percentile(0.5)) µs, p90 \(percentile(0.9)) µs, "
        + "p99 \(percentile(0.99)) µs, n \(sorted.count)")
  }

  @Test("parser throughput")
  func throughput() throws {
    let count = 100_000
    let bytes = Array(String(repeating: Self.delta, count: count).utf8)
    let megabytes = Double(bytes.count) / 1e6
    // As they come from the network: 16 KB at a time, cut anywhere.
    let chunks = stride(from: 0, to: bytes.count, by: 16_384)
      .map { Data(bytes[$0..<min($0 + 16_384, bytes.count)]) }

    var events = 0
    let splitting = best {
      var parser = SSEParser()
      events = 0
      for chunk in chunks {
        chunk.withUnsafeBytes { parser.consume($0) { _, _ in events += 1 } }
      }
    }
    #expect(events == count)
    let decoding = try best {
      var decoder = EventStreamDecoder()
      events = 0
      for chunk in chunks {
        try decoder.receive(chunk, at: .now()) { _ in events += 1 }
      }
    }
    #expect(events == count)

    let payload = Data(Self.delta.split(separator: "\n")[1].dropFirst(6).utf8)
    let direct = try best { for _ in 0..<10_000 { _ = try JSONReader.parse(payload) } }
    let foundation = try best { for _ in 0..<10_000 { _ = try JSONValue(parsing: payload) } }

    print(String(format: "TIMING SSE only: %.0f MB/s", megabytes / splitting))
    print(
      String(
        format: "TIMING SSE and JSON: %.0f MB/s, %.2f µs per event", megabytes / decoding,
        decoding / Double(count) * 1e6))
    print(
      String(
        format: "TIMING JSON of one event: %.2f µs, with JSONDecoder %.2f µs", direct * 100,
        foundation * 100))
    #expect(decoding / Double(count) * 1e6 < 20)
  }

  private final class Clock: Sendable {
    let sent = Mutex<[MonotonicTime]>([])
  }

  /// Sends `count` events 2 ms apart and notes when each one leaves.
  private func metronome(_ count: Int, _ clock: Clock) throws -> LoopbackServer {
    try LoopbackServer { _ in
      clock.sent.withLock { $0.removeAll() }
      var steps: [LoopbackServer.Step] = [.eventStreamHead]
      for _ in 0..<count {
        steps += [
          .run { clock.sent.withLock { $0.append(.now()) } }, .chunk(Self.delta),
          .pause(.milliseconds(2)),
        ]
      }
      return steps + [.chunk("event: message_stop\ndata: {}\n\n"), .endOfBody]
    }
  }

  @Test("from the server's write to the consumer")
  func latency() async throws {
    let count = 3000
    let clock = Clock()
    let server = try metronome(count, clock)
    let transport = HTTPTransport(secrets: FixedKey(), endpoint: try APIEndpoint(server.url))
    let request = WireRequest(path: "/v1/messages", headers: [:], body: Data(count: 100_000))
    var arrivals: [(MonotonicTime, MonotonicTime)] = []
    for try await event in transport.stream(request) where event.type == "content_block_delta" {
      arrivals.append((event.receivedAt, .now()))
    }
    try #require(arrivals.count == count)
    let sent = clock.sent.withLock { $0 }
    let total = zip(sent, arrivals).map { $1.1.milliseconds(since: $0) }
    report("write to URLSession callback", zip(sent, arrivals).map { $1.0.milliseconds(since: $0) })
    report("callback to consumer, our share", arrivals.map { $1.milliseconds(since: $0) })
    report("write to consumer, delegate", total)

    // The alternative that wasn't taken.
    var post = URLRequest(url: server.url)
    post.httpMethod = "POST"
    post.httpBody = request.body
    let (bytes, _) = try await URLSession(configuration: .ephemeral).bytes(for: post)
    var line = 0
    var ends: [MonotonicTime] = []
    for try await byte in bytes {
      if byte == UInt8(ascii: "\n") {
        if line == 0 { ends.append(.now()) }
        line = 0
      } else {
        line += 1
      }
    }
    let again = clock.sent.withLock { $0 }
    report(
      "write to consumer, URLSession.bytes", zip(again, ends).map { $1.milliseconds(since: $0) })
    #expect(total.sorted()[count / 2] < 2)
  }

  @Test("from cancelling to a closed connection")
  func cancellation() async throws {
    let server = try LoopbackServer { _ in
      [.eventStreamHead, .chunk(RecordedStreams.beginning), .hang]
    }
    var samples: [Double] = []
    for round in 1...50 {
      let transport = HTTPTransport(secrets: FixedKey(), endpoint: try APIEndpoint(server.url))
      let (started, signal) = AsyncStream<Void>.makeStream()
      let consumer = Task {
        let request = WireRequest(path: "/v1/messages", headers: [:], body: Data())
        for try await _ in transport.stream(request) { signal.yield() }
      }
      for await _ in started { break }
      let cancelled = MonotonicTime.now()
      consumer.cancel()
      #expect(await eventually { server.disconnects.count == round })
      samples.append(try #require(server.disconnects.last).milliseconds(since: cancelled))
    }
    report("cancel to connection closed", samples)
  }

  @Test("reading the key")
  func keychain() throws {
    let store = KeychainStore(service: "dev.wingsuit.tests.\(UUID().uuidString)")
    defer { try? store.delete(.claudeAPIKey) }
    try store.save("sk-ant-test-timing", as: .claudeAPIKey)
    var first: [Double] = []
    var next: [Double] = []
    for _ in 0..<100 {
      KeychainStore.forget()
      let start = MonotonicTime.now()
      _ = try store.read(.claudeAPIKey)
      let middle = MonotonicTime.now()
      _ = try store.read(.claudeAPIKey)
      first.append(middle.milliseconds(since: start))
      next.append(MonotonicTime.now().milliseconds(since: middle))
    }
    report("first keychain read", first)
    report("later reads", next)
  }
}
