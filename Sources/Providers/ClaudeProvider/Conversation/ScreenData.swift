import CryptoKit
import Foundation

/// Marks text that came from the screen, so the model can tell it from the user's words.
///
/// The tags carry a code computed from the text between them. Whoever wrote that text can't know the
/// code, and any attempt to include one changes it, so nothing inside can close the tag early. The
/// same text always gets the same code: the prompt cache and the model's preserved thinking need
/// every turn to be sent again unchanged.
enum ScreenData {
  static let tag = "screen_data"
  static let exampleTag = "past_example"

  static func wrap(_ text: String, tag: String = tag) -> String {
    let clean = neutralized(text)
    let name = "\(tag)_\(code(for: clean))"
    return "<\(name)>\n\(clean)\n</\(name)>"
  }

  /// 64 bits of SHA-256.
  static func code(for text: String) -> String {
    SHA256.hash(data: Data(text.utf8)).prefix(8)
      .map { byte in (byte < 16 ? "0" : "") + String(byte, radix: 16) }.joined()
  }

  /// Names that mean something in Wingsuit's prompts.
  private static let reserved = [tag, exampleTag, "user_preferences"].map { Array($0.utf8) }

  /// Turns the `<` of anything that looks like one of our tags into `‹`, and drops NUL characters,
  /// which the API doesn't take in text. The code already makes tags unforgeable; this keeps a
  /// careless reader from being fooled by a look-alike.
  static func neutralized(_ text: String) -> String {
    var text = text
    return text.withUTF8 { bytes in
      guard bytes.contains(where: { $0 == UInt8(ascii: "<") || $0 == 0 }) else {
        return String(decoding: bytes, as: UTF8.self)
      }
      var result: [UInt8] = []
      result.reserveCapacity(bytes.count)
      for index in bytes.indices where bytes[index] != 0 {
        if bytes[index] == UInt8(ascii: "<"), opensReservedTag(bytes, after: index) {
          result.append(contentsOf: "‹".utf8)
        } else {
          result.append(bytes[index])
        }
      }
      return String(decoding: result, as: UTF8.self)
    }
  }

  private static func opensReservedTag(
    _ bytes: UnsafeBufferPointer<UInt8>, after index: Int
  ) -> Bool {
    let skipped: Set<UInt8> = [0x20, 0x09, 0x0A, 0x0D, UInt8(ascii: "/")]
    guard let start = bytes[(index + 1)...].firstIndex(where: { !skipped.contains($0) }) else {
      return false
    }
    return reserved.contains { name in
      // Setting bit 5 lowercases ASCII letters and leaves the underscore's match below intact.
      bytes[start...].prefix(name.count).elementsEqual(name) { byte, expected in
        byte == expected || (byte | 0x20) == expected
      }
    }
  }
}
