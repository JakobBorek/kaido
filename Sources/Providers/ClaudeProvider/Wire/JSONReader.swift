import Foundation
import WingsuitCore

/// Parses JSON straight from the receive buffer.
///
/// `JSONValue(parsing:)` goes through `JSONDecoder`, which tries one type after another for every
/// value and turns `1.0` into `1`. A stream has thousands of small events, and tool calls and
/// thinking blocks go back to the API as they came, so this reader is direct and keeps numbers as
/// they were written. It's strict: damaged input is an error, never a guess, because a guess could
/// become a click in the wrong place.
struct JSONReader {
  struct Malformed: Error, Hashable {
    /// Bytes from the start of the document.
    var offset: Int
  }

  /// Deeper nesting is refused before it could exhaust the stack.
  static let maximumDepth = 128

  private let bytes: UnsafeRawBufferPointer
  private var position = 0

  static func parse(_ bytes: UnsafeRawBufferPointer) throws(Malformed) -> JSONValue {
    var reader = JSONReader(bytes: bytes)
    let value = try reader.readValue(depth: 0)
    reader.skipWhitespace()
    guard reader.position == bytes.count else { throw reader.malformed }
    return value
  }

  static func parse(_ data: Data) throws(Malformed) -> JSONValue {
    let result = data.withUnsafeBytes { bytes in
      Result { () throws(Malformed) in try parse(bytes) }
    }
    return try result.get()
  }

  private init(bytes: UnsafeRawBufferPointer) { self.bytes = bytes }

  private var malformed: Malformed { Malformed(offset: position) }

  private var next: UInt8? { position < bytes.count ? bytes[position] : nil }

  private mutating func skipWhitespace() {
    while position < bytes.count {
      switch bytes[position] {
      case 0x20, 0x0A, 0x0D, 0x09: position += 1
      default: return
      }
    }
  }

  private mutating func readValue(depth: Int) throws(Malformed) -> JSONValue {
    skipWhitespace()
    guard let next else { throw malformed }
    switch next {
    case UInt8(ascii: "\""): return .string(try readString())
    case UInt8(ascii: "{"): return try readObject(depth: depth + 1)
    case UInt8(ascii: "["): return try readArray(depth: depth + 1)
    case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"): return try readNumber()
    case UInt8(ascii: "t"): return try readWord("true", as: .bool(true))
    case UInt8(ascii: "f"): return try readWord("false", as: .bool(false))
    case UInt8(ascii: "n"): return try readWord("null", as: .null)
    default: throw malformed
    }
  }

  private mutating func readWord(
    _ word: StaticString, as value: JSONValue
  ) throws(Malformed) -> JSONValue {
    let end = position + word.utf8CodeUnitCount
    guard end <= bytes.count, bytes.matches(word, at: position..<end) else { throw malformed }
    position = end
    return value
  }

  private mutating func readObject(depth: Int) throws(Malformed) -> JSONValue {
    guard depth <= Self.maximumDepth else { throw malformed }
    position += 1
    var members: [String: JSONValue] = [:]
    skipWhitespace()
    if next == UInt8(ascii: "}") {
      position += 1
      return .object(members)
    }
    while true {
      skipWhitespace()
      guard next == UInt8(ascii: "\"") else { throw malformed }
      let key = try readString()
      skipWhitespace()
      guard next == UInt8(ascii: ":") else { throw malformed }
      position += 1
      members[key] = try readValue(depth: depth)
      skipWhitespace()
      switch next {
      case UInt8(ascii: ","): position += 1
      case UInt8(ascii: "}"):
        position += 1
        return .object(members)
      default: throw malformed
      }
    }
  }

  private mutating func readArray(depth: Int) throws(Malformed) -> JSONValue {
    guard depth <= Self.maximumDepth else { throw malformed }
    position += 1
    var elements: [JSONValue] = []
    skipWhitespace()
    if next == UInt8(ascii: "]") {
      position += 1
      return .array(elements)
    }
    while true {
      elements.append(try readValue(depth: depth))
      skipWhitespace()
      switch next {
      case UInt8(ascii: ","): position += 1
      case UInt8(ascii: "]"):
        position += 1
        return .array(elements)
      default: throw malformed
      }
    }
  }

  // MARK: Numbers

  private mutating func readNumber() throws(Malformed) -> JSONValue {
    let start = position
    let isNegative = next == UInt8(ascii: "-")
    if isNegative { position += 1 }
    let firstDigit = position
    var magnitude: Int? = 0
    while let digit = nextDigit {
      // Counting downwards from zero reaches Int.min, which has no positive counterpart.
      if let value = magnitude {
        let (scaled, tooLarge) = value.multipliedReportingOverflow(by: 10)
        let (sum, overflow) = scaled.subtractingReportingOverflow(digit)
        magnitude = tooLarge || overflow ? nil : sum
      }
      position += 1
    }
    let digits = position - firstDigit
    guard digits > 0, digits == 1 || bytes[firstDigit] != UInt8(ascii: "0") else { throw malformed }

    var isWhole = true
    if next == UInt8(ascii: ".") {
      isWhole = false
      position += 1
      try skipDigits()
    }
    if next == UInt8(ascii: "e") || next == UInt8(ascii: "E") {
      isWhole = false
      position += 1
      if next == UInt8(ascii: "+") || next == UInt8(ascii: "-") { position += 1 }
      try skipDigits()
    }
    if isWhole, let magnitude {
      if isNegative { return .int(magnitude) }
      if magnitude != .min { return .int(-magnitude) }
    }
    let text = String(decoding: bytes.slice(start..<position), as: UTF8.self)
    guard let value = Double(text), value.isFinite else { throw malformed }
    return .double(value)
  }

  private var nextDigit: Int? {
    guard let next, next >= UInt8(ascii: "0"), next <= UInt8(ascii: "9") else { return nil }
    return Int(next - UInt8(ascii: "0"))
  }

  private mutating func skipDigits() throws(Malformed) {
    guard nextDigit != nil else { throw malformed }
    while nextDigit != nil { position += 1 }
  }

  // MARK: Strings

  private mutating func readString() throws(Malformed) -> String {
    position += 1
    let start = position
    while position < bytes.count {
      switch bytes[position] {
      case UInt8(ascii: "\""):
        let text = try decode(bytes.slice(start..<position))
        position += 1
        return text
      case UInt8(ascii: "\\"): return try readEscapedString(from: start)
      case 0..<0x20: throw malformed
      default: position += 1
      }
    }
    throw malformed
  }

  private func decode(_ slice: UnsafeRawBufferPointer) throws(Malformed) -> String {
    guard let text = String(validating: slice, as: UTF8.self) else { throw malformed }
    return text
  }

  /// The slower path for strings with escapes. `position` is at the first backslash.
  private mutating func readEscapedString(from start: Int) throws(Malformed) -> String {
    var text = Array(bytes.slice(start..<position))
    while let byte = next {
      switch byte {
      case UInt8(ascii: "\""):
        guard let string = String(validating: text, as: UTF8.self) else { throw malformed }
        position += 1
        return string
      case UInt8(ascii: "\\"):
        position += 1
        try readEscape(into: &text)
      case 0..<0x20: throw malformed
      default:
        text.append(byte)
        position += 1
      }
    }
    throw malformed
  }

  private mutating func readEscape(into text: inout [UInt8]) throws(Malformed) {
    guard let byte = next else { throw malformed }
    position += 1
    switch byte {
    case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"): text.append(byte)
    case UInt8(ascii: "n"): text.append(0x0A)
    case UInt8(ascii: "t"): text.append(0x09)
    case UInt8(ascii: "r"): text.append(0x0D)
    case UInt8(ascii: "b"): text.append(0x08)
    case UInt8(ascii: "f"): text.append(0x0C)
    case UInt8(ascii: "u"):
      var code = try readHex()
      if (0xD800..<0xDC00).contains(code) {
        // Characters outside the basic plane come as two escapes.
        let end = position + 2
        guard end <= bytes.count, bytes.matches("\\u", at: position..<end) else { throw malformed }
        position = end
        let low = try readHex()
        guard (0xDC00..<0xE000).contains(low) else { throw malformed }
        code = 0x10000 + (code - 0xD800) << 10 + (low - 0xDC00)
      }
      guard let scalar = Unicode.Scalar(code) else { throw malformed }
      text.append(contentsOf: UTF8.encode(scalar) ?? UTF8.encodedReplacementCharacter)
    default: throw malformed
    }
  }

  private mutating func readHex() throws(Malformed) -> UInt32 {
    guard position + 4 <= bytes.count else { throw malformed }
    var code: UInt32 = 0
    for _ in 0..<4 {
      let digit: UInt8
      switch bytes[position] {
      case let byte where byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9"):
        digit = byte - UInt8(ascii: "0")
      case let byte where byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "f"):
        digit = byte - UInt8(ascii: "a") + 10
      case let byte where byte >= UInt8(ascii: "A") && byte <= UInt8(ascii: "F"):
        digit = byte - UInt8(ascii: "A") + 10
      default: throw malformed
      }
      code = code << 4 | UInt32(digit)
      position += 1
    }
    return code
  }
}
