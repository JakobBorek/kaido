import AppKit
import IOSurface
import QuartzCore

/// A transparent sheet as large as a display, kept as tiles.
///
/// Only tiles with something on them exist, and only those a change touched are drawn again. They're
/// drawn straight into memory the window server reads, so no picture is ever copied.
@MainActor
final class TilePlane {
  static let side = 128
  let root = CALayer()
  private let size: CGSize
  private let scale: CGFloat
  /// The window server reads a surface's colour space for every new picture. A named one costs
  /// nothing, a display's own profile more than all the drawing.
  private let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
  private var tiles: [Key: Tile] = [:]
  /// Sheets nobody shows right now. Making new ones takes milliseconds, and a gliding cursor crosses a
  /// lot of tiles.
  private var spare: [Sheet] = []
  private static let kept = 24
  private(set) var redrawn = 0

  struct Key: Hashable {
    var column: Int
    var row: Int
  }

  /// One picture that can be drawn on.
  private struct Sheet {
    var surface: IOSurface
    var context: CGContext
  }

  private final class Tile {
    let layer = CALayer()
    var shown: Sheet?
  }

  init(size: CGSize, scale: CGFloat) {
    self.size = size
    self.scale = scale
    root.frame = CGRect(origin: .zero, size: size)
    root.actions = ["sublayers": NSNull()]
  }

  var count: Int { tiles.count }

  static func keys(touching rects: [CGRect], in size: CGSize) -> Set<Key> {
    var keys: Set<Key> = []
    let whole = CGRect(origin: .zero, size: size)
    for rect in rects {
      let rect = rect.intersection(whole)
      guard !rect.isNull, rect.width > 0, rect.height > 0 else { continue }
      let columns = Int(rect.minX) / side...Int(rect.maxX.nextDown) / side
      let rows = Int(rect.minY) / side...Int(rect.maxY.nextDown) / side
      for column in columns { for row in rows { keys.insert(Key(column: column, row: row)) } }
    }
    return keys
  }

  /// Draws the parts of the canvas that `rects` cover, and nothing else. `draw` gets a context with the
  /// display's coordinates, y down, and says whether anything was there.
  func redraw(_ rects: [CGRect], draw: (CGContext, CGRect) -> Bool) {
    let keys = Self.keys(touching: rects, in: size)
    guard !keys.isEmpty else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for key in keys {
      redrawn += 1
      let side = CGFloat(Self.side)
      let area = CGRect(
        x: CGFloat(key.column) * side, y: CGFloat(key.row) * side, width: side, height: side)
      let tile = tiles[key] ?? Tile()
      guard let sheet = takeSheet() else { continue }
      let changed = Self.changed(rects, in: area)
      sheet.surface.lock(options: [], seed: nil)
      if let shown = tile.shown?.surface {
        // The rest of the tile is as it was. Copying it is far cheaper than drawing it.
        shown.lock(options: .readOnly, seed: nil)
        memcpy(sheet.surface.baseAddress, shown.baseAddress, shown.allocationSize)
        shown.unlock(options: .readOnly, seed: nil)
      } else {
        memset(sheet.surface.baseAddress, 0, sheet.surface.allocationSize)
      }
      let context = sheet.context
      context.saveGState()
      context.translateBy(x: -area.minX, y: -area.maxY)
      context.clip(to: changed)
      context.clear(changed)
      let isUsed = draw(context, changed)
      context.restoreGState()
      context.flush()
      let isEmpty = !isUsed && Self.isBlank(sheet.surface)
      sheet.surface.unlock(options: [], seed: nil)
      if let shown = tile.shown { spare.append(shown) }
      if isEmpty {
        spare.append(sheet)
        tile.layer.removeFromSuperlayer()
        tiles[key] = nil
        continue
      }
      tile.layer.contents = sheet.surface
      tile.shown = sheet
      if tiles[key] == nil {
        tile.layer.contentsScale = scale
        tile.layer.frame = CGRect(
          x: area.minX, y: size.height - area.maxY, width: side, height: side)
        root.addSublayer(tile.layer)
        tiles[key] = tile
      }
    }
    CATransaction.commit()
  }

  /// The box around everything that changed in one tile, on whole points.
  private static func changed(_ rects: [CGRect], in area: CGRect) -> CGRect {
    rects.reduce(CGRect.null) { box, rect in
      let part = rect.intersection(area)
      return part.isNull || part.isEmpty ? box : box.union(part)
    }.integral.intersection(area)
  }

  /// Compares the memory with itself, one byte further on: equal means every byte is like the first.
  /// A closure for each word would check its thread every time and take longer than the drawing.
  private nonisolated static func isBlank(_ surface: IOSurface) -> Bool {
    let bytes = surface.baseAddress
    return bytes.load(as: UInt8.self) == 0
      && memcmp(bytes, bytes + 1, surface.allocationSize - 1) == 0
  }

  /// Gives back most of the spare memory. The pictures stay on screen.
  func rest() { if spare.count > Self.kept { spare.removeFirst(spare.count - Self.kept) } }

  /// A sheet the window server has let go of, or a new one.
  private func takeSheet() -> Sheet? {
    if let index = spare.firstIndex(where: { !$0.surface.isInUse }) {
      return spare.remove(at: index)
    }
    return makeSheet()
  }

  private func makeSheet() -> Sheet? {
    let pixels = Int(CGFloat(Self.side) * scale)
    guard
      let surface = IOSurface(properties: [
        .width: pixels, .height: pixels, .bytesPerElement: 4,
        .pixelFormat: kCVPixelFormatType_32BGRA,
      ])
    else { return nil }
    if let name = space.copyPropertyList() {
      IOSurfaceSetValue(surface, kIOSurfaceColorSpace, name)
    }
    guard
      let context = CGContext(
        data: surface.baseAddress, width: pixels, height: pixels, bitsPerComponent: 8,
        bytesPerRow: surface.bytesPerRow, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
          | CGBitmapInfo.byteOrder32Little.rawValue)
    else { return nil }
    context.scaleBy(x: scale, y: -scale)
    return Sheet(surface: surface, context: context)
  }
}
