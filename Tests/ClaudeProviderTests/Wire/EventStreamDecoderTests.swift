import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import ClaudeProvider

@Suite("Event stream")
struct EventStreamDecoderTests {
  /// Decodes `text` in pieces and returns the events, the error and the decoder.
  private func decode(
    _ text: String, piecesOf size: Int = .max
  ) -> (events: [WireEvent], failure: WireFailure?, decoder: EventStreamDecoder) {
    var decoder = EventStreamDecoder()
    var events: [WireEvent] = []
    var rest = Array(text.utf8)[...]
    while !rest.isEmpty {
      let piece = Data(rest.prefix(size))
      rest = rest.dropFirst(size)
      do {
        try decoder.receive(piece, at: MonotonicTime(nanoseconds: 7)) { events.append($0) }
      } catch {
        return (events, error, decoder)
      }
    }
    return (events, nil, decoder)
  }

  @Test("delivers typed events with their payload", arguments: [1, 7, 100, .max])
  func events(size: Int) {
    let (events, failure, decoder) = decode(RecordedStreams.toolUse, piecesOf: size)
    #expect(failure == nil)
    #expect(events.map(\.type) == RecordedStreams.toolUseTypes)
    #expect(events.allSatisfy { $0.data["type"]?.stringValue == $0.type })
    #expect(events.allSatisfy { $0.receivedAt.nanoseconds == 7 })
    #expect(events[3].data["delta"]?["text"] == "Okay, je vérifie — שלום 👩🏽‍💻")
    #expect(events[6].data["delta"]?["partial_json"] == "{\"coordinate\":")
    #expect(decoder.isComplete)
  }

  @Test("nothing after message_stop counts")
  func afterTheEnd() {
    let (events, failure, _) = decode(
      RecordedStreams.toolUse + RecordedStreams.ping + RecordedStreams.error("api_error")
        + "event: message_stop\ndata: [DONE]\n\n")
    #expect(failure == nil)
    #expect(events.count == RecordedStreams.toolUseTypes.count)
  }

  @Test("a stream that ends early isn't complete")
  func early() {
    #expect(!decode(RecordedStreams.beginning).decoder.isComplete)
    #expect(decode(RecordedStreams.beginning).decoder.hasStarted)
    #expect(!decode("").decoder.hasStarted)
  }

  @Test("unknown events pass, whatever they contain")
  func unknown() {
    let (events, failure, _) = decode(
      "event: something_new\ndata: {\"a\":1}\n\nevent: stranger\ndata: not json\n\n"
        + "data: {\"type\":\"nameless\"}\n\n")
    #expect(failure == nil)
    #expect(events.map(\.type) == ["something_new", "nameless"])
  }

  @Test("damage in a known event breaks the stream instead of hiding")
  func damaged() {
    let text = RecordedStreams.beginning + "event: content_block_delta\ndata: {\"type\":\n\n"
    let (events, failure, _) = decode(text)
    #expect(events.count == 2)
    guard case .streamInterrupted = failure?.error else {
      Issue.record("expected an interrupted stream, got \(String(describing: failure))")
      return
    }
    #expect(failure?.isRetryable == false)
    #expect(decode("event: message_start\ndata: {\n\n").failure?.isRetryable == true)
  }

  @Test("error events are thrown, and only an unstarted reply may be tried again")
  func errors() {
    let early = decode(RecordedStreams.ping + RecordedStreams.error("overloaded_error"))
    #expect(early.events.isEmpty, "a ping before the start isn't delivered")
    #expect(early.failure == WireFailure(error: .overloaded, isRetryable: true))
    let late = decode(RecordedStreams.beginning + RecordedStreams.error("overloaded_error"))
    #expect(late.events.count == 2)
    #expect(late.failure == WireFailure(error: .overloaded, isRetryable: false))
  }
}
