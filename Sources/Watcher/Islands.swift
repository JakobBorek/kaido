import WingsuitCore

/// Changed areas that lie apart from each other. A pressed button and a dialog that opens in the same
/// picture are two things, and only one of them may be in the way.
struct Island: Sendable {
  var region: ScreenRect
  var tiles: TileSet

  var blocks: Set<Int>

  /// How much of its outline changed. A window brings a border or shadow all around, while new content
  /// in the same place is ragged at the edges.
  var rim: Double {
    var (minX, minY, maxX, maxY) = (Sense.columns, Sense.rows, 0, 0)
    for block in blocks {
      let (row, column) = (block / Sense.columns, block % Sense.columns)
      (minX, maxX) = (min(minX, column), max(maxX, column))
      (minY, maxY) = (min(minY, row), max(maxY, row))
    }
    guard maxX > minX, maxY > minY else { return 0 }
    var (changed, all) = (0, 0)
    func look(_ row: Int, _ column: Int) {
      all += 1
      if blocks.contains(row * Sense.columns + column) { changed += 1 }
    }
    for column in minX...maxX { look(minY, column); look(maxY, column) }
    for row in minY...maxY { look(row, minX); look(row, maxX) }
    return Double(changed) / Double(all)
  }

  mutating func grow(by other: Island) {
    region = region.union(other.region)
    tiles.formUnion(other.tiles)
    blocks.formUnion(other.blocks)
  }

  /// The islands that could be a window, largest first. Blocks that touch belong together.
  static func find(_ blocks: [Int], in screen: ScreenRect) -> [Island] {
    let (columns, rows) = (Sense.columns, Sense.rows)
    var isOpen = [Bool](repeating: false, count: columns * rows)
    for block in blocks { isOpen[block] = true }
    let (width, height) = (screen.width / Double(columns), screen.height / Double(rows))
    var islands: [Island] = []
    var pending: [Int] = []
    for start in isOpen.indices where isOpen[start] {
      isOpen[start] = false
      pending.append(start)
      var tiles = TileSet()
      var members: Set<Int> = []
      var (minX, minY, maxX, maxY) = (columns, rows, 0, 0)
      while let block = pending.popLast() {
        let (row, column) = (block / columns, block % columns)
        (minX, maxX) = (min(minX, column), max(maxX, column))
        (minY, maxY) = (min(minY, row), max(maxY, row))
        tiles.insert(row / 5 * TileGrid.columns + column / 5)
        members.insert(block)
        for y in max(0, row - 1)...min(rows - 1, row + 1) {
          for x in max(0, column - 1)...min(columns - 1, column + 1) where isOpen[y * columns + x] {
            isOpen[y * columns + x] = false
            pending.append(y * columns + x)
          }
        }
      }
      // Smaller things are parts of the page.
      guard tiles.count >= 5 else { continue }
      let region = ScreenRect(
        x: screen.minX + Double(minX) * width, y: screen.minY + Double(minY) * height,
        width: Double(maxX - minX + 1) * width, height: Double(maxY - minY + 1) * height)
      islands.append(Island(region: region, tiles: tiles, blocks: members))
    }
    return islands.sorted { $0.tiles.count > $1.tiles.count }
  }
}
