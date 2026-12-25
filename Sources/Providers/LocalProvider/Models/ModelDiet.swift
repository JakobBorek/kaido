import Foundation

/// Takes out of a downloaded model what this app can't use. No number that stays is changed.
///
/// 1. The dictionary is in the file twice, for reading and for writing, though the model was made with one for both. The more exact one
///    stays.
/// 2. Words in scripts that the app's speech recognition doesn't know: Chinese, Japanese, Korean, Arabic, Hebrew, Thai, those of
///    India. Latin, Greek and Cyrillic stay. Every character can still be read and written, from its bytes, only slower. Text in the
///    scripts that stay is cut into the same pieces as before.
///
/// For Holo 3.1 4B that's 0.54 GB less on the disk and 0.6 GB less memory. `research/slim/slim.py` does the same and was used to
/// compare the answers.
enum ModelDiet {
  struct Damaged: Error {}

  private struct Tensor {
    var name: String
    var shape: [UInt64]
    var kind: UInt32
    var bytes: Range<Int>
  }

  static func slim(_ source: URL, to target: URL) throws {
    let data = try Data(contentsOf: source, options: .alwaysMapped)
    try data.withUnsafeBytes { try slim($0, to: target) }
  }

  private static func slim(_ file: UnsafeRawBufferPointer, to target: URL) throws {
    var reader = Reader(file: file)
    guard try reader.integer(UInt32.self) == 0x4655_4747, try reader.integer(UInt32.self) == 3
    else { throw Damaged() }
    let tensorCount = Int(try reader.integer(UInt64.self))
    let fieldCount = Int(try reader.integer(UInt64.self))
    guard tensorCount < 100_000, fieldCount < 10_000 else { throw Damaged() }

    var fields: [(key: String, type: UInt32, value: Range<Int>)] = []
    for _ in 0..<fieldCount {
      let key = try reader.string()
      let type = try reader.integer(UInt32.self)
      let start = reader.at
      try reader.skip(type)
      fields.append((key, type, start..<reader.at))
    }
    func field(_ key: String) throws -> (type: UInt32, value: Range<Int>) {
      guard let found = fields.first(where: { $0.key == key }) else { throw Damaged() }
      return (found.type, found.value)
    }

    guard !fields.contains(where: { $0.key == "general.alignment" }) else { throw Damaged() }

    var tensors = try (0..<tensorCount).map { _ in
      let name = try reader.string()
      let count = Int(try reader.integer(UInt32.self))
      guard count <= 4 else { throw Damaged() }
      let shape = try (0..<count).map { _ in try reader.integer(UInt64.self) }
      let kind = try reader.integer(UInt32.self)
      let start = Int(try reader.integer(UInt64.self))
      return Tensor(name: name, shape: shape, kind: kind, bytes: start..<start)
    }
    // Each part ends where the next one begins, apart from what fills it up.
    let base = Self.filled(reader.at)
    let starts = (tensors.map(\.bytes.lowerBound) + [file.count - base]).sorted()
    for index in tensors.indices {
      let start = tensors[index].bytes.lowerBound
      guard let end = starts.first(where: { $0 > start }), base + end <= file.count else {
        throw Damaged()
      }
      tensors[index].bytes = (base + start)..<(base + end)
    }

    // MARK: Words
    let words = try reader.strings(field("tokenizer.ggml.tokens").value)
    let kinds = try reader.numbers(field("tokenizer.ggml.token_type").value)
    guard words.count == kinds.count,
      let reading = tensors.firstIndex(where: { $0.name == "token_embd.weight" }),
      tensors[reading].shape.count == 2, tensors[reading].shape[1] == words.count
    else { throw Damaged() }
    let signs = Self.signs
    let kept = words.indices.filter { index in
      switch kinds[index] {
      case 1: !Self.isForeign(file[words[index]], signs)
      case 5: false
      default: true
      }
    }
    var place = [Int?](repeating: nil, count: words.count)
    for (new, old) in kept.enumerated() { place[old] = new }
    let names = Set(kept.map { Bytes(file[words[$0]]) })
    // A rule puts two pieces together to a third one. It stays when all three do.
    let rules = try reader.strings(field("tokenizer.ggml.merges").value).filter { rule in
      let text = file[rule]
      guard let gap = text.dropFirst().firstIndex(of: UInt8(ascii: " ")) else { return false }
      let (left, right) = (text[text.startIndex..<gap], text[(gap + 1)...])
      return names.contains(Bytes(left)) && names.contains(Bytes(right))
        && names.contains(Bytes(left, right))
    }

    // MARK: What's in the new file
    // Without a dictionary of its own for writing, the one for reading is used for both.
    if let writing = tensors.firstIndex(where: { $0.name == "output.weight" }) {
      guard tensors[writing].shape == tensors[reading].shape else { throw Damaged() }
      (tensors[reading].kind, tensors[reading].bytes) = (
        tensors[writing].kind, tensors[writing].bytes
      )
      tensors.remove(at: writing)
    }
    let dictionary = try tensors.firstIndex { $0.name == "token_embd.weight" }.orThrow()
    let all = tensors[dictionary].bytes
    // The end may be filled up, so the length of a row comes from its kind.
    let row = try Self.length(of: tensors[dictionary].shape[0], kind: tensors[dictionary].kind)
    guard row * words.count <= all.count else { throw Damaged() }
    tensors[dictionary].shape[1] = UInt64(kept.count)

    var head = Writer()
    head.integer(UInt32(0x4655_4747))
    head.integer(UInt32(3))
    head.integer(UInt64(tensors.count))
    head.integer(UInt64(fields.count))
    for (key, type, value) in fields {
      head.string(Array(key.utf8))
      head.integer(type)
      switch key {
      case "tokenizer.ggml.tokens": head.strings(kept.map { file[words[$0]] })
      case "tokenizer.ggml.merges": head.strings(rules.map { file[$0] })
      case "tokenizer.ggml.token_type", "tokenizer.ggml.scores":
        // Both have four bytes for each word.
        head.data += file[value.lowerBound..<value.lowerBound + 4]
        head.integer(UInt64(kept.count))
        for old in kept { head.data += file[(value.lowerBound + 12 + old * 4)...].prefix(4) }
      default:
        if key.hasPrefix("tokenizer.ggml."), key.hasSuffix("token_id"), type == 4 {
          let old = Int(file.loadUnaligned(fromByteOffset: value.lowerBound, as: UInt32.self))
          guard old < place.count, let new = place[old] else { throw Damaged() }
          head.integer(UInt32(new))
        } else if key.hasSuffix(".vocab_size"), type == 4 {
          head.integer(UInt32(kept.count))
        } else {
          head.data += file[value]
        }
      }
    }
    var offset = 0
    for (index, tensor) in tensors.enumerated() {
      head.string(Array(tensor.name.utf8))
      head.integer(UInt32(tensor.shape.count))
      for size in tensor.shape { head.integer(size) }
      head.integer(tensor.kind)
      head.integer(UInt64(offset))
      offset = Self.filled(offset + (index == dictionary ? row * kept.count : tensor.bytes.count))
    }

    // MARK: Writing it
    guard FileManager.default.createFile(atPath: target.path, contents: nil) else {
      throw Damaged()
    }
    let out = try FileHandle(forWritingTo: target)
    defer { try? out.close() }
    var written = 0
    func put(_ data: some DataProtocol) throws {
      try out.write(contentsOf: data)
      written += data.count
    }
    func fill() throws { try put(Data(count: Self.filled(written) - written)) }
    try put(head.data)
    try fill()
    for (index, tensor) in tensors.enumerated() {
      if index == dictionary {
        var rows = Data(capacity: 64 << 20)
        for old in kept {
          rows += file[(all.lowerBound + old * row)...].prefix(row)
          if rows.count > 60 << 20 {
            try put(rows)
            rows.removeAll(keepingCapacity: true)
          }
        }
        try put(rows)
      } else {
        for start in stride(
          from: tensor.bytes.lowerBound, to: tensor.bytes.upperBound, by: 32 << 20)
        {
          try put(Data(file[start..<min(start + 32 << 20, tensor.bytes.upperBound)]))
        }
      }
      try fill()
    }
  }

  // MARK: The format

  private static func filled(_ count: Int) -> Int { (count + 31) / 32 * 32 }

  /// Bytes for a row of so many numbers. They come in blocks.
  private static func length(of numbers: UInt64, kind: UInt32) throws -> Int {
    let blocks: [UInt32: (numbers: Int, bytes: Int)] = [
      0: (1, 4), 1: (1, 2), 2: (32, 18), 8: (32, 34), 12: (256, 144), 13: (256, 176),
      14: (256, 210), 30: (1, 2),
    ]
    guard let block = blocks[kind], Int(numbers) % block.numbers == 0 else { throw Damaged() }
    return Int(numbers) / block.numbers * block.bytes
  }

  private struct Reader {
    let file: UnsafeRawBufferPointer
    var at = 0

    mutating func integer<T: FixedWidthInteger>(_ type: T.Type) throws -> T {
      let end = at + MemoryLayout<T>.size
      guard end <= file.count else { throw Damaged() }
      defer { at = end }
      return T(littleEndian: file.loadUnaligned(fromByteOffset: at, as: T.self))
    }

    private mutating func text() throws -> Range<Int> {
      let count = try integer(UInt64.self)
      guard count <= UInt64(file.count - at) else { throw Damaged() }
      defer { at += Int(count) }
      return at..<at + Int(count)
    }

    mutating func string() throws -> String { String(decoding: file[try text()], as: UTF8.self) }

    mutating func skip(_ type: UInt32) throws {
      let sizes: [UInt32: Int] = [
        0: 1, 1: 1, 2: 2, 3: 2, 4: 4, 5: 4, 6: 4, 7: 1, 10: 8, 11: 8, 12: 8,
      ]
      switch type {
      case 8: _ = try text()
      case 9:
        let inner = try integer(UInt32.self)
        let count = Int(try integer(UInt64.self))
        if let size = sizes[inner] {
          guard count >= 0, count <= (file.count - at) / size else { throw Damaged() }
          at += size * count
        } else {
          for _ in 0..<count { try skip(inner) }
        }
      default:
        guard let size = sizes[type], at + size <= file.count else { throw Damaged() }
        at += size
      }
    }

    /// The places of the strings in a list.
    func strings(_ value: Range<Int>) throws -> [Range<Int>] {
      var reader = Reader(file: file, at: value.lowerBound)
      guard try reader.integer(UInt32.self) == 8 else { throw Damaged() }
      return try (0..<Int(try reader.integer(UInt64.self))).map { _ in try reader.text() }
    }

    func numbers(_ value: Range<Int>) throws -> [Int32] {
      var reader = Reader(file: file, at: value.lowerBound)
      guard try reader.integer(UInt32.self) == 5 else { throw Damaged() }
      return try (0..<Int(try reader.integer(UInt64.self))).map { _ in
        try reader.integer(Int32.self)
      }
    }
  }

  private struct Writer {
    var data = Data()

    mutating func integer(_ value: some FixedWidthInteger) {
      withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
    mutating func string(_ bytes: some Collection<UInt8>) {
      integer(UInt64(bytes.count))
      data.append(contentsOf: bytes)
    }
    mutating func strings(_ all: [Slice<UnsafeRawBufferPointer>]) {
      integer(UInt32(8))
      integer(UInt64(all.count))
      for bytes in all { string(bytes) }
    }
  }

  /// A piece of text as its bytes, quicker to look up than a string.
  private struct Bytes: Hashable {
    var bytes: ContiguousArray<UInt8>
    init(_ parts: Slice<UnsafeRawBufferPointer>...) { bytes = ContiguousArray(parts.joined()) }
  }

  // MARK: Scripts

  /// Words are written in a code of their own, one printable sign for each byte.
  private static let signs: [Unicode.Scalar: UInt8] = {
    let plain = Array(33...126) + Array(161...172) + Array(174...255)
    var signs: [Unicode.Scalar: UInt8] = [:]
    var extra = 0
    for byte in 0...255 {
      let sign = plain.contains(byte) ? byte : 256 + extra
      if sign != byte { extra += 1 }
      signs[Unicode.Scalar(UInt32(sign))!] = UInt8(byte)
    }
    return signs
  }()

  private static func isForeign(
    _ word: Slice<UnsafeRawBufferPointer>, _ signs: [Unicode.Scalar: UInt8]
  ) -> Bool {
    // Nearly all are plain, and that's seen without decoding: the first bytes of other scripts are written with these signs.
    guard word.contains(where: { $0 >= 0x80 }) else { return false }
    var bytes: [UInt8] = []
    for scalar in String(decoding: word, as: UTF8.self).unicodeScalars {
      guard let byte = signs[scalar] else { return false }
      bytes.append(byte)
    }
    // Part of a character: needed to put any other one together.
    guard let text = String(validating: bytes, as: UTF8.self) else { return false }
    return text.unicodeScalars.contains(where: isForeign)
  }

  private static func isForeign(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 0x10A0..<0x1100, 0x1C80..<0x1C90: false
    case 0x590..<0x1200, 0x1780..<0x1D00, 0x2E80..<0xD800, 0xF900..<0xFB00, 0xFB1D..<0xFE00,
      0xFE70..<0xFFF0, 0x20000...:
      true
    default: false
    }
  }
}

extension Optional {
  fileprivate func orThrow() throws -> Wrapped {
    guard let self else { throw ModelDiet.Damaged() }
    return self
  }
}
