import Foundation
import WingsuitCore

/// Writes JSON into one growing buffer, in exactly the order it's told.
///
/// Requests go through this instead of `JSONEncoder` because the prompt cache needs the same bytes
/// every turn, and because pictures shouldn't be copied more often than necessary.
struct JSONWriter {
  private(set) var data = Data()

  init(capacity: Int = 0) {
    if capacity > 0 { data.reserveCapacity(capacity) }
  }

  /// JSON that's already written.
  mutating func raw(_ json: StaticString) {
    json.withUTF8Buffer { data.append($0) }
  }

  /// JSON that's already written.
  mutating func raw(_ json: Data) { data.append(json) }

  mutating func int(_ value: Int) { data.append(contentsOf: String(value).utf8) }

  mutating func value(_ value: JSONValue) { value.write(to: &data) }

  /// A quoted string.
  mutating func string(_ value: String) {
    data.append(UInt8(ascii: "\""))
    var value = value
    value.withUTF8 { bytes in
      // Text is appended in runs between the few bytes that need escaping.
      var start = 0
      for index in bytes.indices {
        let byte = bytes[index]
        guard byte < 0x20 || byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "\\") else {
          continue
        }
        if start < index { data.append(UnsafeBufferPointer(rebasing: bytes[start..<index])) }
        start = index + 1
        switch byte {
        case UInt8(ascii: "\""): raw("\\\"")
        case UInt8(ascii: "\\"): raw("\\\\")
        case 0x0A: raw("\\n")
        case 0x0D: raw("\\r")
        case 0x09: raw("\\t")
        default:
          raw(byte < 0x10 ? "\\u000" : "\\u00")
          data.append(contentsOf: String(byte, radix: 16).utf8)
        }
      }
      if start < bytes.count { data.append(UnsafeBufferPointer(rebasing: bytes[start...])) }
    }
    data.append(UInt8(ascii: "\""))
  }

  /// A quoted Base64 string.
  mutating func base64(_ bytes: Data) {
    data.append(UInt8(ascii: "\""))
    data.append(bytes.base64EncodedData())
    data.append(UInt8(ascii: "\""))
  }
}
