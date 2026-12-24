import CoreVideo
import Foundation
import WingsuitCore

/// What the screen looks like, block by block: how bright, and how much structure in each direction.
/// Text that changes keeps its brightness but not its structure, and the other way round for colours.
struct Sense: Sendable {
  static let columns = 80
  static let rows = 50
  static let count = columns * rows
  /// Blocks per tile, in each direction.
  static let perTile = 5
  static let samples = 6
  static let fineRows = rows * samples
  static let fineColumns = columns * samples

  var brightness = [UInt8](repeating: 0, count: count)
  var structure = [UInt8](repeating: 0, count: count)
  /// Every sample. An average hides a digit that changes; a single sample shows it.
  var fine = [UInt8](repeating: 0, count: fineRows * fineColumns)
  /// Brightness along each axis, for measuring movement: fine position × block. The strips are narrow
  /// enough to tell one line of text from the next.
  var down = [Int32](repeating: 0, count: fineRows * columns)
  var across = [Int32](repeating: 0, count: fineColumns * rows)
}

struct SenseSampler {
  /// Two pixels per sample, half a step apart in both directions, so thin strokes don't fall between.
  private var offsets = [Int](repeating: 0, count: Sense.fineColumns)
  private var between = [Int](repeating: 0, count: Sense.fineColumns)
  private var light = [Int32](repeating: 0, count: Sense.columns)
  private var edges = [Int32](repeating: 0, count: Sense.columns)
  private var above = [Int32](repeating: 0, count: Sense.fineColumns)
  private var width = 0

  mutating func read(_ buffer: CVPixelBuffer, into sense: inout Sense) -> Bool {
    guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
      CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess
    else { return false }
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(buffer) else { return false }
    let (pixelWidth, pixelHeight) = (CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer))
    let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
    guard pixelWidth > 0, pixelHeight > 0 else { return false }
    if width != pixelWidth {
      width = pixelWidth
      for column in offsets.indices {
        offsets[column] = (4 * column + 1) * pixelWidth / (4 * Sense.fineColumns)
        between[column] = (4 * column + 3) * pixelWidth / (4 * Sense.fineColumns)
      }
    }
    let area = Int32(Sense.samples * Sense.samples)
    sense.across.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }

    between.withUnsafeBufferPointer { between in
      offsets.withUnsafeBufferPointer { offsets in
        sense.fine.withUnsafeMutableBufferPointer { fine in
          above.withUnsafeMutableBufferPointer { above in
            light.withUnsafeMutableBufferPointer { light in
              edges.withUnsafeMutableBufferPointer { edges in
                sense.down.withUnsafeMutableBufferPointer { down in
                  sense.across.withUnsafeMutableBufferPointer { across in
                    for fineRow in 0..<Sense.fineRows {
                      let y = (4 * fineRow + 1) * pixelHeight / (4 * Sense.fineRows)
                      let line = (base + y * rowBytes).assumingMemoryBound(to: UInt32.self)
                      let below = (4 * fineRow + 3) * pixelHeight / (4 * Sense.fineRows)
                      let second = (base + below * rowBytes).assumingMemoryBound(to: UInt32.self)
                      let isFirst = fineRow % Sense.samples == 0
                      if isFirst {
                        light.update(repeating: 0)
                        edges.update(repeating: 0)
                      }
                      let lane = fineRow / Sense.samples
                      var previous: Int32 = 0
                      var total: Int32 = 0
                      for column in 0..<Sense.fineColumns {
                        let (a, b) = (line[offsets[column]], second[between[column]])
                        let value =
                          Int32(
                            truncatingIfNeeded: ((a & 0xFF) &+ (b & 0xFF)) &* 29
                              &+ (((a >> 8) & 0xFF) &+ ((b >> 8) & 0xFF)) &* 150
                              &+ (((a >> 16) & 0xFF) &+ ((b >> 16) & 0xFF)) &* 77) >> 9
                        let block = column / Sense.samples
                        light[block] &+= value
                        if column % Sense.samples != 0 { edges[block] &+= abs(value &- previous) }
                        if !isFirst { edges[block] &+= abs(value &- above[column]) }
                        above[column] = value
                        fine[fineRow * Sense.fineColumns + column] = UInt8(
                          truncatingIfNeeded: value)
                        previous = value
                        across[column * Sense.rows + lane] &+= value
                        total &+= value
                        if column % Sense.samples == Sense.samples - 1 {
                          down[fineRow * Sense.columns + block] = total
                          total = 0
                        }
                      }
                      if fineRow % Sense.samples == Sense.samples - 1 {
                        let start = fineRow / Sense.samples * Sense.columns
                        for block in 0..<Sense.columns {
                          sense.brightness[start + block] = UInt8(
                            truncatingIfNeeded: light[block] / area)
                          sense.structure[start + block] = UInt8(clamping: edges[block] / area)
                        }
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
    return true
  }
}

extension Sense {
  /// Samples that differ a lot from those in `other`, counted per block.
  func spots(from other: Sense, into spots: inout [UInt8]) {
    fine.withUnsafeBufferPointer { new in
      other.fine.withUnsafeBufferPointer { old in
        spots.withUnsafeMutableBufferPointer { spots in
          spots.update(repeating: 0)
          guard let new = new.baseAddress, let old = old.baseAddress else { return }
          for row in 0..<Self.fineRows {
            let start = row * Self.fineColumns
            // Most rows of most pictures are the same.
            guard memcmp(new + start, old + start, Self.fineColumns) != 0 else { continue }
            let block = row / Self.samples * Self.columns
            for column in 0..<Self.columns {
              var count: UInt8 = 0
              let from = start + column * Self.samples
              for sample in from..<from + Self.samples {
                count &+= abs(Int16(new[sample]) &- Int16(old[sample])) >= 14 ? 1 : 0
              }
              spots[block + column] &+= count
            }
          }
        }
      }
    }
  }

  /// Changes whenever any sample of the block looks clearly different.
  func signature(of block: Int) -> UInt16 {
    let (row, column) = (block / Self.columns * Self.samples, block % Self.columns * Self.samples)
    var result: UInt16 = 0
    for y in row..<row + Self.samples {
      for x in column..<column + Self.samples {
        result = result &* 31 &+ UInt16(fine[y * Self.fineColumns + x] >> 5)
      }
    }
    return result
  }
}
