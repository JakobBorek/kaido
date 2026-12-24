import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import ClaudeProvider

@Suite("SSE parser")
struct SSEParserTests {
  struct Event: Hashable {
    var name: String
    var data: String
  }

  /// Feeds `bytes` in pieces cut at `cuts`.
  private func parse(_ bytes: [UInt8], cutAt cuts: [Int] = []) -> [Event] {
    var parser = SSEParser()
    var events: [Event] = []
    var start = 0
    for end in cuts + [bytes.count] {
      // A copy of its own, so a pointer kept for too long would point at garbage.
      let piece = Array(bytes[start..<end])
      piece.withUnsafeBytes { chunk in
        parser.consume(chunk) { name, data in
          events.append(
            Event(
              name: String(decoding: name, as: UTF8.self),
              data: String(decoding: data, as: UTF8.self)))
        }
      }
      start = end
    }
    return events
  }

  private func parse(_ text: String) -> [Event] { parse(Array(text.utf8)) }

  @Test("reads events in order")
  func order() {
    #expect(
      parse("event: a\ndata: 1\n\nevent: b\ndata: 2\n\n") == [
        Event(name: "a", data: "1"), Event(name: "b", data: "2"),
      ])
  }

  @Test("LF, CRLF and CR all end a line", arguments: ["\n", "\r\n", "\r"])
  func lineEnds(_ end: String) {
    let text = ["event: a", "data: 1", "data: 2", "", ": comment", "data: 3", "", ""]
      .joined(separator: end)
    #expect(parse(text) == [Event(name: "a", data: "1\n2"), Event(name: "", data: "3")])
  }

  @Test("any chunk boundary gives the same events", arguments: ["\n", "\r\n", "\r"])
  func everyBoundary(_ end: String) {
    let text = "\u{FEFF}" + RecordedStreams.toolUse + ": keep-alive\n\ndata: é\ndata: 👩🏽‍💻\n\n"
    let bytes = Array(text.replacing("\n", with: end).utf8)
    let whole = parse(bytes)
    #expect(whole.map(\.name) == RecordedStreams.toolUseTypes + [""])
    #expect(whole.last?.data == "é\n👩🏽‍💻")
    for cut in 0...bytes.count {
      #expect(parse(bytes, cutAt: [cut]) == whole, "cut at \(cut)")
    }
    #expect(parse(bytes, cutAt: Array(1..<bytes.count)) == whole, "one byte at a time")
  }

  @Test("random cuts give the same events")
  func randomCuts() {
    var random = SeededRandom(seed: 7)
    let text = String(repeating: RecordedStreams.toolUse, count: 5)
    for end in ["\n", "\r\n", "\r"] {
      let bytes = Array(text.replacing("\n", with: end).utf8)
      let whole = parse(bytes)
      for _ in 0..<200 {
        let cuts = (0..<Int.random(in: 1...40, using: &random))
          .map { _ in Int.random(in: 0...bytes.count, using: &random) }.sorted()
        #expect(parse(bytes, cutAt: cuts) == whole)
      }
    }
  }

  @Test("follows the rules for fields")
  func fields() {
    #expect(parse("data:x\n\n") == [Event(name: "", data: "x")], "no space")
    #expect(parse("data:  x\n\n") == [Event(name: "", data: " x")], "only one space is removed")
    #expect(parse("data\n\n") == [Event(name: "", data: "")], "a field without a colon is empty")
    #expect(parse("data\ndata\n\n") == [Event(name: "", data: "\n")])
    #expect(parse("data: a:b: c\n\n") == [Event(name: "", data: "a:b: c")])
    #expect(parse("DATA: x\n\n").isEmpty, "names are case-sensitive")
    #expect(parse("id: 7\nretry: 100\nnovelty: 1\ndata: x\n\n") == [Event(name: "", data: "x")])
    #expect(parse("event: a\nevent: b\ndata: x\n\n") == [Event(name: "b", data: "x")])
  }

  @Test("an event without data isn't one, and its name doesn't stick")
  func withoutData() {
    #expect(parse("event: a\n\ndata: x\n\n") == [Event(name: "", data: "x")])
    #expect(parse("\n\n\n: only a comment\n\n").isEmpty)
  }

  @Test("an unfinished event isn't delivered")
  func unfinished() {
    #expect(parse("event: a\ndata: x\n").isEmpty)
    #expect(parse("event: a\ndata: x").isEmpty)
    #expect(parse("data: 1\n\ndata: 2\n") == [Event(name: "", data: "1")])
  }

  @Test("comments and finished events leave nothing behind")
  func memory() {
    var parser = SSEParser()
    var count = 0
    for _ in 0..<1000 {
      Array(": keep-alive\n\ndata: {}\n\n: x\n".utf8).withUnsafeBytes {
        parser.consume($0) { _, _ in count += 1 }
      }
    }
    #expect(count == 1000)
    #expect(parser.pendingBytes == 0)
  }

  @Test("a very long event in small chunks takes linear time", .timeLimit(.minutes(1)))
  func longEvent() {
    let text = String(repeating: "x", count: 8 << 20)
    let bytes = Array("data: \(text)\n\n".utf8)
    let events = parse(bytes, cutAt: Array(stride(from: 1000, to: bytes.count, by: 1000)))
    #expect(events.count == 1)
    #expect(events.first?.data.utf8.count == text.utf8.count)
  }

  @Test("a flood of bare CRs takes linear time", .timeLimit(.minutes(1)))
  func manyReturns() {
    #expect(parse([UInt8](repeating: 0x0D, count: 4 << 20)).isEmpty)
  }
}

/// The same numbers in every run, so a failure can be repeated.
struct SeededRandom: RandomNumberGenerator {
  private var state: UInt64

  init(seed: UInt64) { state = seed }

  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var value = state
    value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
    value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
    return value ^ (value >> 31)
  }
}
