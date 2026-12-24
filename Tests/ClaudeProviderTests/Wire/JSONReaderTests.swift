import Foundation
import Testing
import WingsuitCore

@testable import ClaudeProvider

@Suite("JSON reader")
struct JSONReaderTests {
  private func parse(_ text: String) throws -> JSONValue {
    try JSONReader.parse(Data(text.utf8))
  }

  @Test("reads every kind of value")
  func values() throws {
    let value = try parse(
      #" { "a" : [ 1 , -2, 3.5, 1e3, true, false, null, "x" ] , "b":{}, "c":[] , "" : "é" } "#)
    #expect(
      value == [
        "a": [1, -2, 3.5, 1000.0, true, false, nil, "x"], "b": .object([:]), "c": .array([]),
        "": "é",
      ])
  }

  @Test("keeps numbers as they were written")
  func numbers() throws {
    #expect(try parse("1.0") == .double(1))
    #expect(try parse("1") == .int(1))
    #expect(try parse("-0") == .int(0))
    #expect(try parse("0.1") == .double(0.1))
    #expect(try parse("1E-2") == .double(0.01))
    #expect(try parse("9223372036854775807") == .int(.max))
    #expect(try parse("-9223372036854775808") == .int(.min))
    #expect(try parse("9223372036854775808") == .double(9.223372036854775808e18))
    #expect(try parse("-9223372036854775809") == .double(-9.223372036854775808e18))
    #expect(try parse("123456789012345678901234567890") == .double(1.2345678901234568e29))
  }

  @Test("reads every escape")
  func escapes() throws {
    #expect(try parse(#""\"\\\/\b\f\n\r\t""#) == .string("\"\\/\u{8}\u{C}\n\r\t"))
    #expect(try parse(#""\u0041\u00e9\u4E2D""#) == "Aé中")
    #expect(try parse(#""a\ud83d\ude00b""#) == "a😀b")
    #expect(try parse(#""שלום \u0000""#) == .string("שלום \0"))
  }

  @Test(
    "refuses damaged input",
    arguments: [
      "", " ", "{", "[", "\"", "{\"a\"", "{\"a\":", "{\"a\":1", "{\"a\":1,}", "{,}", "[1,]",
      "[1 2]",
      "{\"a\" 1}", "{a:1}", "{'a':1}", "01", "-", "-01", "1.", ".5", "1e", "1e+", "+1", "0x10",
      "tru",
      "nul", "True", "NaN", "Infinity", "1e999", "\"\\x\"", "\"\\u12\"", "\"\\u12G4\"",
      "\"\\ud83d\"",
      "\"\\ud83dx\"", "\"\\ud83d\\u0041\"", "\"\\ude00\"", "\"a\nb\"", "\"\t\"", "\"\\", "1 1",
      "{}x",
      "[1]]",
    ])
  func damaged(_ text: String) {
    #expect(throws: JSONReader.Malformed.self) { try parse(text) }
  }

  @Test("refuses invalid UTF-8", arguments: [[0xFF], [0xC3], [0xED, 0xA0, 0x80], [0xC0, 0xAF]])
  func invalidText(_ bytes: [UInt8]) {
    let quote: [UInt8] = [0x22]
    #expect(throws: JSONReader.Malformed.self) {
      try JSONReader.parse(Data(quote + bytes + quote))
    }
    #expect(throws: JSONReader.Malformed.self) {
      try JSONReader.parse(Data(quote + [0x5C, 0x6E] + bytes + quote))
    }
  }

  @Test("refuses to nest without end")
  func depth() throws {
    let limit = JSONReader.maximumDepth
    let fine = String(repeating: "[", count: limit) + String(repeating: "]", count: limit)
    _ = try parse(fine)
    #expect(throws: JSONReader.Malformed.self) { try parse("[" + fine + "]") }
    #expect(throws: JSONReader.Malformed.self) {
      try parse(String(repeating: "{\"a\":", count: 1_000_000))
    }
  }

  @Test("reads back whatever JSONValue writes")
  func roundTrip() throws {
    var random = SeededRandom(seed: 1)
    for _ in 0..<2000 {
      let value = randomValue(depth: 4, using: &random)
      #expect(try JSONReader.parse(value.serialized()) == value)
    }
  }

  /// Foundation may repair invalid UTF-8 or parse overflowing exponents as infinity.
  /// Neither is valid input for a tool call. Check the original bytes and require
  /// that Foundation can also serialize its result, including nested numbers.
  @Test("accepts only intact UTF-8 and representable JSON after random damage")
  func mutations() throws {
    var random = SeededRandom(seed: 2)
    let alphabet = Array(#"{}[]",:\ 0123456789.eE+-truefalsnu/"#.utf8) + [0x0A, 0x00, 0xC3, 0xA9]
    var accepted = 0
    for _ in 0..<5000 {
      var bytes = Array(randomValue(depth: 3, using: &random).serialized())
      for _ in 0..<Int.random(in: 1...3, using: &random) where !bytes.isEmpty {
        let index = Int.random(in: 0..<bytes.count, using: &random)
        switch Int.random(in: 0..<3, using: &random) {
        case 0: bytes[index] = alphabet.randomElement(using: &random) ?? 0
        case 1: bytes.remove(at: index)
        default: bytes.insert(alphabet.randomElement(using: &random) ?? 0, at: index)
        }
      }
      let data = Data(bytes)
      let reference = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)
      let intact = String(validating: bytes, as: UTF8.self) != nil
      let valid = intact && (reference.map { JSONSerialization.isValidJSONObject([$0]) } ?? false)
      let mine = try? JSONReader.parse(data)
      if mine != nil { accepted += 1 }
      #expect(
        (mine != nil) == valid,
        "\(String(decoding: bytes, as: UTF8.self).debugDescription)")
    }
    #expect(accepted > 500)
  }

  private func randomValue(depth: Int, using random: inout SeededRandom) -> JSONValue {
    switch Int.random(in: 0..<(depth > 0 ? 8 : 6), using: &random) {
    case 0: return .null
    case 1: return .bool(Bool.random(using: &random))
    case 2: return .int(Int.random(in: -1_000_000...1_000_000, using: &random))
    case 3: return .double(Double.random(in: -1e6...1e6, using: &random))
    case 4, 5:
      let pool = Array("aé中😀\"\\\n\t\u{1}/ ")
      return .string(
        String(
          (0..<Int.random(in: 0...12, using: &random))
            .compactMap { _ in pool.randomElement(using: &random) }))
    case 6:
      return .array(
        (0..<Int.random(in: 0...4, using: &random))
          .map { _ in randomValue(depth: depth - 1, using: &random) })
    default:
      return .object(
        Dictionary(
          (0..<Int.random(in: 0...4, using: &random))
            .map { ("key\($0)\"", randomValue(depth: depth - 1, using: &random)) },
          uniquingKeysWith: { $1 }))
    }
  }
}
