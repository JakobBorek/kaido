import Foundation
import WingsuitCore

/// Turns the bytes of one streamed response into events and knows when the reply is complete.
struct EventStreamDecoder {
  private var parser = SSEParser()
  /// An event was delivered, so asking again could repeat what already happened.
  private(set) var hasStarted = false
  /// `message_stop` arrived. A stream that ends without it was cut off, even if the connection
  /// closed in an orderly way: URLSession reports no error then.
  private(set) var isComplete = false

  /// No event comes close to this. It keeps a broken server from filling the memory.
  static let longestEvent = 64 << 20

  mutating func receive(
    _ chunk: Data, at time: MonotonicTime, deliver: (WireEvent) -> Void
  ) throws(WireFailure) {
    // Returned rather than thrown: Swift 6.3 crashes on a closure with a typed error here.
    let failure = chunk.withUnsafeBytes { bytes -> WireFailure? in
      do throws(WireFailure) {
        try receive(bytes, at: time, deliver: deliver)
        return nil
      } catch {
        return error
      }
    }
    if let failure { throw failure }
  }

  private mutating func receive(
    _ chunk: UnsafeRawBufferPointer, at time: MonotonicTime, deliver: (WireEvent) -> Void
  ) throws(WireFailure) {
    var parser = SSEParser()
    swap(&parser, &self.parser)
    defer { swap(&parser, &self.parser) }
    do {
      try parser.consume(chunk) { name, data in
        if let event = try read(name, data, at: time) { deliver(event) }
      }
    } catch let failure as WireFailure {
      throw failure
    } catch {
      throw .broken("Claude's reply was damaged on the way.", hasStarted: hasStarted)
    }
    if parser.pendingBytes > Self.longestEvent {
      throw .broken("Claude's reply was too large.", hasStarted: hasStarted)
    }
  }

  private mutating func read(
    _ name: UnsafeRawBufferPointer, _ data: UnsafeRawBufferPointer, at time: MonotonicTime
  ) throws -> WireEvent? {
    guard !isComplete else { return nil }
    let known = Self.known(name)
    let payload: JSONValue
    do {
      payload = try JSONReader.parse(data)
    } catch {
      // New kinds of events may look different. In a known one, a missing piece could turn a tool
      // call into another one.
      if known == nil, !name.isEmpty { return nil }
      throw error
    }
    let type =
      known ?? (name.isEmpty ? payload["type"]?.stringValue : nil)
      ?? String(decoding: name, as: UTF8.self)
    switch type {
    case "error": throw APIError(event: payload).failure.inStream(hasStarted: hasStarted)
    // Before the reply starts, a ping proves nothing, and delivering it would rule out a retry.
    case "ping" where !hasStarted: return nil
    case "message_stop": isComplete = true
    default: break
    }
    hasStarted = true
    return WireEvent(type: type, data: payload, receivedAt: time)
  }

  /// The usual names, without allocating a string for each event.
  private static func known(_ name: UnsafeRawBufferPointer) -> String? {
    func matches(_ text: StaticString) -> Bool { name.matches(text, at: 0..<name.count) }
    if matches("content_block_delta") { return "content_block_delta" }
    if matches("content_block_start") { return "content_block_start" }
    if matches("content_block_stop") { return "content_block_stop" }
    if matches("message_delta") { return "message_delta" }
    if matches("message_start") { return "message_start" }
    if matches("message_stop") { return "message_stop" }
    if matches("ping") { return "ping" }
    if matches("error") { return "error" }
    return nil
  }
}

extension WireFailure {
  fileprivate func inStream(hasStarted: Bool) -> WireFailure {
    var failure = self
    if hasStarted { failure.isRetryable = false }
    return failure
  }
}
