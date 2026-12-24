import WingsuitCore

/// Finds out whether the picture moved, by how well its brightness lines up again after a shift.
enum Movement {
  /// `ongoing` is how the content moved a moment ago. Lines of text repeat, so a short step back can look
  /// almost like a longer step on; what was already happening settles it.
  static func direction(
    from old: Sense, to new: Sense, tiles: TileSet, ongoing: ScrollDirection?
  ) -> ScrollDirection? {
    var perColumn = [Int](repeating: 0, count: TileGrid.columns)
    var perRow = [Int](repeating: 0, count: TileGrid.rows)
    for tile in tiles.indices {
      perColumn[tile % TileGrid.columns] += 1
      perRow[tile / TileGrid.columns] += 1
    }
    let vertical = best(
      old.down, new.down, stride: Sense.columns, lanes: strips(perColumn), along: perRow,
      size: Sense.fineRows / TileGrid.rows, ongoing: ongoing == .down ? -1 : ongoing == .up ? 1 : 0)
    let horizontal = best(
      old.across, new.across, stride: Sense.rows, lanes: strips(perRow), along: perColumn,
      size: Sense.fineColumns / TileGrid.columns,
      ongoing: ongoing == .right ? -1 : ongoing == .left ? 1 : 0)
    if let vertical, vertical.gain >= horizontal?.gain ?? 0 {
      return vertical.shift < 0 ? .down : .up
    }
    return horizontal.map { $0.shift < 0 ? .right : .left }
  }

  private static func strips(_ counts: [Int]) -> [Int] {
    counts.indices.filter { counts[$0] >= 3 }
      .flatMap { $0 * Sense.perTile..<($0 + 1) * Sense.perTile }
  }

  /// `gain` is how much closer the pictures get, from 0 to 1.
  private static func best(
    _ old: [Int32], _ new: [Int32], stride: Int, lanes: [Int], along counts: [Int], size: Int,
    ongoing: Int
  ) -> (shift: Int, gain: Double)? {
    guard lanes.count >= 2 * Sense.perTile, let first = counts.firstIndex(where: { $0 > 0 }),
      let last = counts.lastIndex(where: { $0 > 0 }), last - first >= 2
    else { return nil }
    let range = first * size..<(last + 1) * size
    // Lines of text are evenly spaced, so any line roughly fits any other. What sets a line apart is
    // where its words are, which shows once the average of the line is taken away. Content without
    // such differences is compared as it is.
    for isRelative in [true, false] {
      let from = pack(old, stride: stride, lanes: lanes, range: range, isRelative: isRelative)
      let to = pack(new, stride: stride, lanes: lanes, range: range, isRelative: isRelative)
      let still = error(from, to, lanes.count, quarters: 0)
      guard still > 24 else { continue }
      let reach = max(1, min(size * 2, range.count / 2))
      // Rough first: whole rows, every second position. Then in quarter steps around the best few.
      let rough = (1...reach).flatMap { [$0 * 4, -$0 * 4] }
        .map { ($0, error(from, to, lanes.count, quarters: $0, step: 2)) }
        .sorted { $0.1 < $1.1 }.prefix(6)
      let near = Set(rough.flatMap { center in (-2...2).map { center.0 + $0 } }).subtracting([0])
      let exact = near.map { ($0, error(from, to, lanes.count, quarters: $0)) }
      guard var match = exact.min(by: { ($0.1, $0.0) < ($1.1, $1.0) }) else { return nil }
      if ongoing != 0, match.0.signum() != ongoing,
        let same = exact.filter({ $0.0.signum() == ongoing }).min(by: { $0.1 < $1.1 }),
        same.1 <= match.1 * 1.15
      {
        match = same
      }
      let gain = 1 - match.1 / still
      return gain > 0.5 ? (match.0, gain) : nil
    }
    return nil
  }

  /// The wanted strips side by side, smoothed along the movement so single sampled rows matter less.
  private static func pack(
    _ values: [Int32], stride: Int, lanes: [Int], range: Range<Int>, isRelative: Bool
  ) -> [Int16] {
    let width = lanes.count
    let limit = values.count / stride - 1
    return [Int16](unsafeUninitializedCapacity: range.count * width) { packed, count in
      values.withUnsafeBufferPointer { values in
        lanes.withUnsafeBufferPointer { lanes in
          for position in range {
            let row = position * stride
            let above = max(0, position - 1) * stride
            let below = min(limit, position + 1) * stride
            let start = (position - range.lowerBound) * width
            var total: Int32 = 0
            for index in 0..<width {
              let lane = lanes[index]
              let value = values[above + lane] &+ 2 &* values[row + lane] &+ values[below + lane]
              total &+= value
              packed[start + index] = Int16(truncatingIfNeeded: value)
            }
            guard isRelative else { continue }
            let average = Int16(truncatingIfNeeded: total / Int32(width))
            for index in 0..<width { packed[start + index] &-= average }
          }
        }
      }
      count = range.count * width
    }
  }

  private static func error(
    _ from: [Int16], _ to: [Int16], _ width: Int, quarters: Int, step: Int = 1
  ) -> Double {
    let shift = quarters >> 2
    let part = Int32(quarters & 3)
    let positions = from.count / width
    let first = max(0, shift + 1)
    let last = min(positions, positions + shift)
    guard first < last else { return .infinity }
    var total: Int64 = 0
    var rows = 0
    from.withUnsafeBufferPointer { from in
      to.withUnsafeBufferPointer { to in
        guard let from = from.baseAddress, let to = to.baseAddress else { return }
        for position in Swift.stride(from: first, to: last, by: step) {
          let here = to + position * width
          let near = from + (position - shift) * width
          var sum: Int32 = 0
          if part == 0 {
            for index in 0..<width { sum &+= abs(Int32(here[index]) &- Int32(near[index])) }
          } else {
            let next = near - width
            for index in 0..<width {
              let expected = (Int32(near[index]) &* (4 &- part) &+ Int32(next[index]) &* part) >> 2
              sum &+= abs(Int32(here[index]) &- expected)
            }
          }
          total += Int64(sum)
          rows += 1
        }
      }
    }
    return Double(total) / Double(rows * width)
  }
}
