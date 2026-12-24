import Foundation

/// Checks JSON against RFC 8259 to the letter.
///
/// Foundation's parser is lenient: it takes a comma before a closing bracket, for one. That's fine for
/// reading, but not for text that's sent on as it is.
struct StrictJSON {
  private var bytes: ArraySlice<UInt8>

  static func isValid(_ data: Data) -> Bool {
    var parser = StrictJSON(bytes: ArraySlice(data))
    return parser.value(depth: 0) && parser.next == nil
  }

  /// Deeper nesting than any tool input has.
  private static let maximumDepth = 128

  /// The next byte that isn't blank. Leaves it in place.
  private var next: UInt8? {
    mutating get {
      while let byte = bytes.first, [0x20, 0x09, 0x0A, 0x0D].contains(byte) { bytes.removeFirst() }
      return bytes.first
    }
  }

  private mutating func take(_ byte: UInt8) -> Bool {
    guard bytes.first == byte else { return false }
    bytes.removeFirst()
    return true
  }

  private mutating func take(_ text: StaticString) -> Bool {
    let expected = text.withUTF8Buffer { Array($0) }
    guard bytes.starts(with: expected) else { return false }
    bytes.removeFirst(expected.count)
    return true
  }

  private mutating func value(depth: Int) -> Bool {
    guard depth < Self.maximumDepth, let first = next else { return false }
    switch first {
    case UInt8(ascii: "{"):
      return list(until: UInt8(ascii: "}")) { parser in
        guard parser.next == UInt8(ascii: "\""), parser.string(), parser.next != nil,
          parser.take(UInt8(ascii: ":"))
        else { return false }
        return parser.value(depth: depth + 1)
      }
    case UInt8(ascii: "["):
      return list(until: UInt8(ascii: "]")) { $0.value(depth: depth + 1) }
    case UInt8(ascii: "\""): return string()
    case UInt8(ascii: "t"): return take("true")
    case UInt8(ascii: "f"): return take("false")
    case UInt8(ascii: "n"): return take("null")
    default: return number()
    }
  }

  /// Elements separated by single commas, brackets included.
  private mutating func list(
    until end: UInt8, element: (inout StrictJSON) -> Bool
  ) -> Bool {
    bytes.removeFirst()
    if next == end { return take(end) }
    while element(&self) {
      if next == end { return take(end) }
      guard take(UInt8(ascii: ",")) else { return false }
    }
    return false
  }

  private mutating func digits() -> Bool {
    let count = bytes.prefix { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }.count
    bytes.removeFirst(count)
    return count > 0
  }

  private mutating func number() -> Bool {
    _ = take(UInt8(ascii: "-"))
    // No digit may follow a leading zero.
    if !take(UInt8(ascii: "0")), !digits() { return false }
    if take(UInt8(ascii: ".")), !digits() { return false }
    if take(UInt8(ascii: "e")) || take(UInt8(ascii: "E")) {
      if !take(UInt8(ascii: "+")) { _ = take(UInt8(ascii: "-")) }
      return digits()
    }
    return true
  }

  private mutating func string() -> Bool {
    bytes.removeFirst()
    while let byte = bytes.popFirst() {
      switch byte {
      case UInt8(ascii: "\""): return true
      case UInt8(ascii: "\\"):
        guard let escape = bytes.popFirst() else { return false }
        if escape == UInt8(ascii: "u") {
          guard let unit = codeUnit() else { return false }
          // Half a surrogate pair is no character.
          if (0xDC00...0xDFFF).contains(unit) { return false }
          if (0xD800...0xDBFF).contains(unit) {
            guard take("\\u"), let second = codeUnit(), (0xDC00...0xDFFF).contains(second) else {
              return false
            }
          }
        } else if !"\"\\/bfnrt".utf8.contains(escape) {
          return false
        }
      case 0..<0x20: return false
      default: break
      }
    }
    return false
  }

  private mutating func codeUnit() -> UInt16? {
    let text = String(decoding: bytes.prefix(4), as: UTF8.self)
    guard text.utf8.count == 4, !text.hasPrefix("+"), !text.hasPrefix("-"),
      let unit = UInt16(text, radix: 16)
    else { return nil }
    bytes.removeFirst(4)
    return unit
  }
}
