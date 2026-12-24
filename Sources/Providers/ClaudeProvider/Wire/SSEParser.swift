import Darwin

/// Splits a byte stream into server-sent events, following the WHATWG rules.
///
/// Chunks may end anywhere: inside a character, between CR and LF, in the middle of a field name.
/// Only the bytes of an unfinished event are kept, in a buffer that's reused, so a finished event
/// costs no allocation and usually no copy.
struct SSEParser {
  typealias Bytes = UnsafeRawBufferPointer

  /// The unfinished event, from its first line on. The offsets below count from its start.
  private var pending: [UInt8] = []
  private var lineStart = 0
  /// Everything before this offset has already been searched for a line end.
  private var searched = 0
  private var name: Range<Int>?
  private var data: Range<Int>?
  /// Replaces `data` once an event has more than one data line.
  private var joined: [UInt8] = []
  private var isJoined = false
  /// The last chunk ended with CR. If the next one starts with LF, both are one line end.
  private var endedWithReturn = false
  private var isFirstLine = true

  /// Bytes held back for the unfinished event.
  var pendingBytes: Int { pending.count + joined.count }

  /// Reads the next chunk and reports each event it completes. `name` is empty when the event has
  /// none. The pointers are valid only during the call.
  mutating func consume(
    _ chunk: Bytes, onEvent: (_ name: Bytes, _ data: Bytes) throws -> Void
  ) rethrows {
    if pending.isEmpty {
      let used = try scan(chunk, onEvent)
      pending.append(contentsOf: chunk.slice(used..<chunk.count))
    } else {
      // Moved out while it's read, because reading changes the other properties.
      var bytes: [UInt8] = []
      swap(&bytes, &pending)
      bytes.append(contentsOf: chunk)
      let used = try bytes.withUnsafeBytes { try scan($0, onEvent) }
      bytes.removeFirst(used)
      swap(&bytes, &pending)
    }
  }

  /// Returns how many bytes belong to finished events.
  private mutating func scan(
    _ bytes: Bytes, _ onEvent: (_ name: Bytes, _ data: Bytes) throws -> Void
  ) rethrows -> Int {
    var used = 0
    if endedWithReturn, lineStart < bytes.count {
      endedWithReturn = false
      if bytes[lineStart] == UInt8(ascii: "\n") {
        lineStart += 1
        searched = lineStart
        if !hasFields { used = lineStart }
      }
    }
    // Remembered between lines, so a stream that only uses CR isn't searched again for every line.
    var lineFeed = bytes.offset(of: UInt8(ascii: "\n"), in: searched..<bytes.count)
    while true {
      let limit = lineFeed ?? bytes.count
      let carriageReturn = bytes.offset(of: UInt8(ascii: "\r"), in: searched..<limit)
      guard let end = carriageReturn ?? lineFeed else { break }
      var next = end + 1
      if carriageReturn != nil {
        if next == bytes.count {
          endedWithReturn = true
        } else if next == lineFeed {
          next += 1
        }
      }
      try endLine(lineStart..<end, in: bytes, onEvent)
      lineStart = next
      searched = next
      if !hasFields { used = next }
      if let found = lineFeed, found < next {
        lineFeed = bytes.offset(of: UInt8(ascii: "\n"), in: next..<bytes.count)
      }
    }
    searched = bytes.count - used
    lineStart -= used
    name = name.map { $0.lowerBound - used..<$0.upperBound - used }
    data = data.map { $0.lowerBound - used..<$0.upperBound - used }
    return used
  }

  private var hasFields: Bool { name != nil || data != nil || isJoined }

  private mutating func endLine(
    _ range: Range<Int>, in bytes: Bytes,
    _ onEvent: (_ name: Bytes, _ data: Bytes) throws -> Void
  ) rethrows {
    var line = range
    if isFirstLine {
      isFirstLine = false
      if bytes.matches("\u{FEFF}", at: line.prefix(3)) {
        line = line.lowerBound + 3..<line.upperBound
      }
    }
    guard !line.isEmpty else {
      defer { startEvent() }
      let label = bytes.slice(name ?? 0..<0)
      if isJoined {
        try joined.withUnsafeBytes { try onEvent(label, $0) }
      } else if let data {
        try onEvent(label, bytes.slice(data))
      }
      return
    }
    // A line that starts with a colon is a comment, which leaves the field name empty.
    let colon = bytes.offset(of: UInt8(ascii: ":"), in: line) ?? line.upperBound
    var value = min(colon + 1, line.upperBound)..<line.upperBound
    if !value.isEmpty, bytes[value.lowerBound] == UInt8(ascii: " ") {
      value = value.lowerBound + 1..<value.upperBound
    }
    let field = line.lowerBound..<colon
    if bytes.matches("data", at: field) {
      append(value, of: bytes)
    } else if bytes.matches("event", at: field) {
      name = value
    }
  }

  private mutating func append(_ value: Range<Int>, of bytes: Bytes) {
    if let first = data {
      joined.append(contentsOf: bytes.slice(first))
      data = nil
      isJoined = true
    } else if !isJoined {
      data = value
      return
    }
    joined.append(UInt8(ascii: "\n"))
    joined.append(contentsOf: bytes.slice(value))
  }

  private mutating func startEvent() {
    name = nil
    data = nil
    isJoined = false
    joined.removeAll(keepingCapacity: joined.count < 1 << 20)
  }
}

extension UnsafeRawBufferPointer {
  fileprivate func offset(of byte: UInt8, in range: Range<Int>) -> Int? {
    guard !range.isEmpty, let base = baseAddress,
      let found = memchr(base + range.lowerBound, Int32(byte), range.count)
    else { return nil }
    return UnsafeRawPointer(found) - base
  }

  func slice(_ range: Range<Int>) -> UnsafeRawBufferPointer {
    UnsafeRawBufferPointer(rebasing: self[range])
  }

  /// Whether exactly `text` stands at `range`.
  func matches(_ text: StaticString, at range: Range<Int>) -> Bool {
    guard range.count == text.utf8CodeUnitCount, let base = baseAddress else { return false }
    return memcmp(base + range.lowerBound, text.utf8Start, range.count) == 0
  }
}
