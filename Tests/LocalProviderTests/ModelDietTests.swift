import CryptoKit
import Foundation
import Testing
import WingsuitCore

@testable import LocalProvider

/// Writes small files in the format of the models.
struct TinyModel {
  private var fields = Data()
  private var fieldCount = 0
  private var tensors: [(name: String, shape: [UInt64], kind: UInt32, data: Data)] = []

  static func bytes(_ value: some FixedWidthInteger) -> Data {
    withUnsafeBytes(of: value.littleEndian) { Data($0) }
  }
  static func string(_ text: String) -> Data { bytes(UInt64(text.utf8.count)) + Data(text.utf8) }

  mutating func add(_ key: String, _ type: UInt32, _ value: Data) {
    fields += Self.string(key) + Self.bytes(type) + value
    fieldCount += 1
  }
  mutating func add(_ key: String, _ texts: [String]) {
    add(
      key, 9,
      texts.reduce(Self.bytes(UInt32(8)) + Self.bytes(UInt64(texts.count))) {
        $0 + Self.string($1)
      })
  }
  mutating func add(_ key: String, _ numbers: [Int32]) {
    add(
      key, 9,
      numbers.reduce(Self.bytes(UInt32(5)) + Self.bytes(UInt64(numbers.count))) {
        $0 + Self.bytes($1)
      })
  }
  mutating func add(_ name: String, _ shape: [UInt64], kind: UInt32, _ data: Data) {
    tensors.append((name, shape, kind, data))
  }

  var data: Data {
    var file =
      Data("GGUF".utf8) + Self.bytes(UInt32(3)) + Self.bytes(UInt64(tensors.count))
      + Self.bytes(UInt64(fieldCount)) + fields
    var offset = 0
    func filled(_ count: Int) -> Int { (count + 31) / 32 * 32 }
    for tensor in tensors {
      file += Self.string(tensor.name) + Self.bytes(UInt32(tensor.shape.count))
      for size in tensor.shape { file += Self.bytes(size) }
      file += Self.bytes(tensor.kind) + Self.bytes(UInt64(offset))
      offset = filled(offset + tensor.data.count)
    }
    for tensor in tensors {
      file = file + Data(count: filled(file.count) - file.count) + tensor.data
    }
    return file + Data(count: filled(file.count) - file.count)
  }

  /// The code in which the words of a model are written: a printable sign for each byte.
  static func coded(_ text: String) -> String {
    let plain = Array(33...126) + Array(161...172) + Array(174...255)
    let others = (0...255).filter { !plain.contains($0) }
    return String(
      String.UnicodeScalarView(
        text.utf8.map { byte in
          let place = others.firstIndex(of: Int(byte)).map { 256 + $0 } ?? Int(byte)
          return Unicode.Scalar(UInt32(place))!
        }))
  }

  /// Seven words, among them one in Japanese and one that was never used, with a dictionary for reading and one for writing.
  static func sample(rowsForWriting: Bool = true) -> TinyModel {
    var model = TinyModel()
    model.add("general.architecture", 8, string("test"))
    model.add("test.vocab_size", 4, bytes(UInt32(7)))
    model.add(
      "tokenizer.ggml.tokens",
      ["H", "i", "Hi", "日本", "<end>", "<spare>", "Größe"].map {
        $0.hasPrefix("<") ? $0 : coded($0)
      })
    model.add("tokenizer.ggml.token_type", [1, 1, 1, 1, 3, 5, 1] as [Int32])
    model.add("tokenizer.ggml.merges", ["H i", "\(coded("日")) \(coded("本"))"])
    model.add("tokenizer.ggml.eos_token_id", 4, bytes(UInt32(4)))
    func rows(_ start: UInt8) -> Data {
      (0..<7).reduce(Data()) { $0 + Data(repeating: start + UInt8($1), count: 34) }
    }
    if rowsForWriting { model.add("output.weight", [32, 7], kind: 8, rows(100)) }
    model.add("blk.0.weight", [4, 4], kind: 0, Data(repeating: 9, count: 64))
    model.add("token_embd.weight", [32, 7], kind: 8, rows(10))
    return model
  }
}

@Suite struct ModelDietTests {
  private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

  private func slim(_ data: Data) throws -> Data {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let (old, new) = (folder.appending(path: "old"), folder.appending(path: "new"))
    try data.write(to: old)
    try ModelDiet.slim(old, to: new)
    return try Data(contentsOf: new)
  }

  @Test func takesOutWhatNobodyNeedsHere() throws {
    // Written out by hand: five words, one rule, the end is now the fourth word, and the rows of the dictionary for writing.
    var expected = TinyModel()
    expected.add("general.architecture", 8, TinyModel.string("test"))
    expected.add("test.vocab_size", 4, TinyModel.bytes(UInt32(5)))
    expected.add(
      "tokenizer.ggml.tokens", ["H", "i", "Hi", "<end>", TinyModel.coded("Größe")])
    expected.add("tokenizer.ggml.token_type", [1, 1, 1, 3, 1] as [Int32])
    expected.add("tokenizer.ggml.merges", ["H i"])
    expected.add("tokenizer.ggml.eos_token_id", 4, TinyModel.bytes(UInt32(3)))
    expected.add("blk.0.weight", [4, 4], kind: 0, Data(repeating: 9, count: 64))
    let rows = [100, 101, 102, 104, 106].reduce(Data()) {
      $0 + Data(repeating: UInt8($1), count: 34)
    }
    expected.add("token_embd.weight", [32, 5], kind: 8, rows)
    #expect(try slim(TinyModel.sample().data) == expected.data)
  }

  @Test func aSingleDictionaryStays() throws {
    let slim = try slim(TinyModel.sample(rowsForWriting: false).data)
    #expect(slim.range(of: Data(repeating: 10, count: 34)) != nil)
    #expect(slim.range(of: Data(repeating: 13, count: 34)) == nil, "the row of the Japanese word")
  }

  @Test func aDamagedFileIsNoModel() {
    let whole = TinyModel.sample().data
    for data in [Data(), Data("GGUF".utf8), whole.prefix(200), Data(repeating: 255, count: 4000)] {
      #expect(throws: (any Error).self) { try slim(data) }
    }
  }

  /// For `research/make_lock.py`: the size and checksum of a real model after its diet.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["DIET"] != nil))
  func printsWhatIsLeftOfARealModel() throws {
    let path = try #require(ProcessInfo.processInfo.environment["DIET"])
    let new = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: new) }
    try ModelDiet.slim(URL(filePath: path), to: new)
    let data = try Data(contentsOf: new, options: .alwaysMapped)
    print(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), data.count)
  }
}
