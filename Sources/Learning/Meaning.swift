import Accelerate
import Foundation

/// Tells what a sentence is about: 384 numbers that lie close together for sentences with a similar meaning, whatever the words and
/// the language. "Are my sneakers here yet" comes out next to "Order the blue running shoes".
///
/// A small language model with six layers, run on the processor. A sentence takes a few milliseconds, and nothing leaves the Mac. Its
/// file is made by `research/meaning/build_meaning.py`.
public final class Meaning: Sendable {
  static let dimension = 384
  private static let heads = 12
  private static let group = 32

  /// One matrix with what's added after it.
  private struct Step {
    var weights: [Float]
    var bias: [Float]
  }
  private struct Norm {
    var scale: [Float]
    var bias: [Float]
  }
  private struct Layer {
    var query, key, value, joined, wide, narrow: Step
    var afterAttention, afterAll: Norm
  }

  private let data: Data
  private let count: Int
  private let longest: Int
  private let positions: Int
  private let ends: Range<Int>
  private let letters: Range<Int>
  private let scores: Range<Int>
  private let scales: Range<Int>
  private let steps: Range<Int>
  private let places: [Float]
  private let first: Norm
  private let layers: [Layer]

  /// Nil when the file isn't what it should be.
  public init?(contentsOf url: URL) {
    guard let data = try? Data(contentsOf: url, options: .alwaysMapped), data.count > 64,
      data.prefix(8) == Data("MEANING1".utf8)
    else { return nil }
    let head = (0..<7).map { index in
      Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8 + index * 4, as: UInt32.self) })
    }
    let (count, size, wide) = (head[0], head[1], head[4])
    guard size == Self.dimension, head[2] == 6, head[3] == Self.heads, count > 0 else { return nil }
    var reader = Reader(data: data, at: 64)
    let rows = count + 3
    guard let ends = reader.take((count + 1) * 4), let last = reader.number(ends.upperBound - 4),
      let letters = reader.take(last), let scores = reader.take(count * 4),
      let scales = reader.take(rows * size / Self.group * 2),
      let steps = reader.take(rows * size / 2), let places = reader.floats(head[5] * size),
      let first = reader.norm(size)
    else { return nil }
    var layers: [Layer] = []
    for _ in 0..<head[2] {
      guard let query = reader.step(size, size), let key = reader.step(size, size),
        let value = reader.step(size, size), let joined = reader.step(size, size),
        let up = reader.step(size, wide), let down = reader.step(wide, size),
        let afterAttention = reader.norm(size), let afterAll = reader.norm(size)
      else { return nil }
      layers.append(
        Layer(
          query: query, key: key, value: value, joined: joined, wide: up, narrow: down,
          afterAttention: afterAttention, afterAll: afterAll))
    }
    (self.data, self.count, self.longest, self.positions) = (data, count, head[6], head[5])
    (self.ends, self.letters, self.scores) = (ends, letters, scores)
    (self.scales, self.steps, self.places, self.first) = (scales, steps, places, first)
    self.layers = layers
  }

  /// Reads the file from front to back. Every part starts at a multiple of 64.
  private struct Reader {
    let data: Data
    var at: Int

    mutating func take(_ bytes: Int) -> Range<Int>? {
      guard bytes >= 0, at + bytes <= data.count else { return nil }
      defer { at = (at + bytes + 63) / 64 * 64 }
      return at..<at + bytes
    }

    func number(_ place: Int) -> Int? {
      Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: place, as: UInt32.self) })
    }

    mutating func floats(_ count: Int) -> [Float]? {
      take(count * 4).map { range in
        data.withUnsafeBytes { Array($0[range].bindMemory(to: Float.self)) }
      }
    }

    mutating func norm(_ size: Int) -> Norm? {
      guard let scale = floats(size), let bias = floats(size) else { return nil }
      return Norm(scale: scale, bias: bias)
    }

    /// A matrix with a row for each number that comes out.
    mutating func step(_ input: Int, _ output: Int) -> Step? {
      let count = input * output
      guard let scales = take(count / Meaning.group * 2), let steps = take(count),
        let bias = floats(output)
      else { return nil }
      let weights = data.withUnsafeBytes { bytes in
        let scales = bytes[scales].bindMemory(to: Float16.self)
        let steps = bytes[steps].bindMemory(to: Int8.self)
        return [Float](unsafeUninitializedCapacity: count) { room, used in
          guard let steps = steps.baseAddress, let room = room.baseAddress else { return }
          vDSP_vflt8(steps, 1, room, 1, vDSP_Length(count))
          for (index, scale) in scales.enumerated() {
            var scale = Float(scale)
            let group = room + index * Meaning.group
            vDSP_vsmul(group, 1, &scale, group, 1, vDSP_Length(Meaning.group))
          }
          used = count
        }
      }
      return Step(weights: weights, bias: bias)
    }
  }

  // MARK: Words

  /// Cuts a text into the most likely pieces the model knows.
  func pieces(_ text: String) -> [Int] {
    let words = text.precomposedStringWithCompatibilityMapping.split(whereSeparator: \.isWhitespace)
    // Longer than anybody asks in one go. The beginning says what it's about.
    let signs = Array(("\u{2581}" + words.joined(separator: "\u{2581}")).unicodeScalars.prefix(600))
    var bytes: [UInt8] = []
    var starts = [0]
    for sign in signs {
      bytes += Array(String(sign).utf8)
      starts.append(bytes.count)
    }
    var best = [Float](repeating: -.infinity, count: signs.count + 1)
    var back = [(from: Int, piece: Int)](repeating: (0, 0), count: signs.count + 1)
    best[0] = 0
    data.withUnsafeBytes { file in
      for start in 0..<signs.count {
        var knowsSign = false
        for end in (start + 1)...min(signs.count, start + longest) {
          guard let piece = find(bytes[starts[start]..<starts[end]], in: file) else { continue }
          if end == start + 1 { knowsSign = true }
          let score =
            best[start]
            + file.loadUnaligned(fromByteOffset: scores.lowerBound + piece * 4, as: Float.self)
          if score > best[end] { (best[end], back[end]) = (score, (start, piece)) }
        }
        if !knowsSign, best[start] - 30 > best[start + 1] {
          (best[start + 1], back[start + 1]) = (best[start] - 30, (start, count + 2))
        }
      }
    }
    var pieces: [Int] = []
    var end = signs.count
    while end > 0 {
      pieces.append(back[end].piece)
      end = back[end].from
    }
    return [count] + pieces.reversed().prefix(positions - 2) + [count + 1]
  }

  /// The words are sorted.
  private func find(_ word: ArraySlice<UInt8>, in file: UnsafeRawBufferPointer) -> Int? {
    func end(_ index: Int) -> Int {
      Int(file.loadUnaligned(fromByteOffset: ends.lowerBound + index * 4, as: UInt32.self))
    }
    return word.withUnsafeBytes { word in
      var (low, high) = (0, count)
      while low < high {
        let middle = (low + high) / 2
        let (from, to) = (end(middle), end(middle + 1))
        let order = memcmp(
          file.baseAddress! + letters.lowerBound + from, word.baseAddress!,
          min(to - from, word.count))
        if order == 0, to - from == word.count { return middle }
        if order < 0 || order == 0 && to - from < word.count {
          low = middle + 1
        } else {
          high = middle
        }
      }
      return nil
    }
  }

  // MARK: Layers

  /// Has length 1, so the likeness of two texts is their product.
  public func vector(_ text: String) -> [Float] {
    let pieces = pieces(text)
    let (length, size) = (pieces.count, Self.dimension)
    var state = Array(places.prefix(length * size))
    data.withUnsafeBytes { file in
      for (row, piece) in pieces.enumerated() {
        for index in 0..<size {
          let pair = file[steps.lowerBound + (piece * size + index) / 2]
          let step = Int(index.isMultiple(of: 2) ? pair & 15 : pair >> 4) - 8
          let scale = file.loadUnaligned(
            fromByteOffset: scales.lowerBound + (piece * size + index) / Self.group * 2,
            as: Float16.self)
          state[row * size + index] += Float(step) * Float(scale)
        }
      }
    }
    Self.normalize(&state, first)
    for layer in layers {
      Self.add(attention(state, layer, length), to: &state)
      Self.normalize(&state, layer.afterAttention)
      var wide = Self.apply(layer.wide, to: state, length)
      for index in wide.indices { wide[index] *= 0.5 * (1 + erff(wide[index] * 0.70710678)) }
      Self.add(Self.apply(layer.narrow, to: wide, length), to: &state)
      Self.normalize(&state, layer.afterAll)
    }
    let result = Array(state.prefix(size))
    let norm = vDSP.sumOfSquares(result).squareRoot()
    return norm > 0 ? vDSP.divide(result, norm) : result
  }

  private func attention(_ state: [Float], _ layer: Layer, _ length: Int) -> [Float] {
    let width = Self.dimension / Self.heads
    let query = Self.apply(layer.query, to: state, length)
    let key = Self.apply(layer.key, to: state, length)
    let value = Self.apply(layer.value, to: state, length)
    var joined = [Float](repeating: 0, count: state.count)
    func part(_ all: [Float], _ head: Int) -> [Float] {
      var result: [Float] = []
      result.reserveCapacity(length * width)
      for row in 0..<length {
        let start = row * Self.dimension + head * width
        result += all[start..<(start + width)]
      }
      return result
    }
    for head in 0..<Self.heads {
      let keys = part(key, head)
      var turned = [Float](repeating: 0, count: keys.count)
      vDSP_mtrans(keys, 1, &turned, 1, vDSP_Length(width), vDSP_Length(length))
      var weights = Self.product(part(query, head), turned, length, width, length)
      for row in 0..<length {
        let range = (row * length)..<((row + 1) * length)
        let scaled = vDSP.divide(weights[range], Float(width).squareRoot())
        let powers = vForce.exp(vDSP.add(-vDSP.maximum(scaled), scaled))
        weights.replaceSubrange(range, with: vDSP.divide(powers, vDSP.sum(powers)))
      }
      let mixed = Self.product(weights, part(value, head), length, length, width)
      for row in 0..<length {
        let start = row * Self.dimension + head * width
        joined.replaceSubrange(
          start..<(start + width), with: mixed[(row * width)..<((row + 1) * width)])
      }
    }
    return Self.apply(layer.joined, to: joined, length)
  }

  private static func product(
    _ a: [Float], _ b: [Float], _ rows: Int, _ inner: Int, _ columns: Int
  ) -> [Float] {
    var result = [Float](repeating: 0, count: rows * columns)
    vDSP_mmul(a, 1, b, 1, &result, 1, vDSP_Length(rows), vDSP_Length(columns), vDSP_Length(inner))
    return result
  }

  private static func apply(_ step: Step, to state: [Float], _ length: Int) -> [Float] {
    let (input, output) = (state.count / length, step.bias.count)
    // One row of the matrix for each number that comes out, so it's the matrix times the turned state.
    var turned = [Float](repeating: 0, count: state.count)
    vDSP_mtrans(state, 1, &turned, 1, vDSP_Length(input), vDSP_Length(length))
    let product = product(step.weights, turned, output, input, length)
    var result = [Float](repeating: 0, count: output * length)
    vDSP_mtrans(product, 1, &result, 1, vDSP_Length(length), vDSP_Length(output))
    result.withUnsafeMutableBufferPointer { all in
      guard let all = all.baseAddress else { return }
      for row in 0..<length {
        vDSP_vadd(
          all + row * output, 1, step.bias, 1, all + row * output, 1, vDSP_Length(output))
      }
    }
    return result
  }

  private static func add(_ more: [Float], to state: inout [Float]) {
    vDSP.add(state, more, result: &state)
  }

  private static func normalize(_ state: inout [Float], _ norm: Norm) {
    let size = norm.scale.count
    for row in 0..<(state.count / size) {
      let range = (row * size)..<((row + 1) * size)
      let centred = vDSP.add(-vDSP.mean(state[range]), state[range])
      let spread = (vDSP.meanSquare(centred) + 1e-12).squareRoot()
      state.replaceSubrange(
        range, with: vDSP.add(multiplication: (vDSP.divide(centred, spread), norm.scale), norm.bias)
      )
    }
  }
}
