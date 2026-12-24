import CoreGraphics
import Foundation

// Wingsuit has three coordinate spaces. Mixing them up is the easiest way to click the wrong thing,
// so each has its own type and `FrameGeometry` is the only place that converts between the first two.
//
//  1. Image space   `ImagePoint`, `ImageRect`    Pixels in the picture the model saw, top-left origin.
//  2. Screen space  `ScreenPoint`, `ScreenRect`  Global display points, top-left origin of the main
//                                                display, y down. CGEvent, AX and CGWindow use this.
//  3. AppKit space  `NSPoint`, `NSRect`          Global points, bottom-left origin, y up. Convert
//                                                with `ScreenRect.appKitRect(mainDisplayHeight:)`
//                                                only when placing a window.

public struct PixelSize: Sendable, Hashable, Codable, CustomStringConvertible {
  public var width: Int
  public var height: Int

  public init(width: Int, height: Int) {
    self.width = width
    self.height = height
  }

  public var longEdge: Int { max(width, height) }

  /// Visual tokens Claude charges for an image of this size: one per 28×28 patch.
  public var visualTokens: Int { ((width + 27) / 28) * ((height + 27) / 28) }

  /// The largest size with this aspect ratio that fits inside `bounds`. Never upscales.
  public func fitted(in bounds: PixelSize) -> PixelSize {
    guard width > 0, height > 0 else { return self }
    let scale = min(
      1, Double(bounds.width) / Double(width), Double(bounds.height) / Double(height))
    return PixelSize(
      width: max(1, min(bounds.width, Int((Double(width) * scale).rounded()))),
      height: max(1, min(bounds.height, Int((Double(height) * scale).rounded()))))
  }

  public var description: String { "\(width)×\(height)" }
}

/// A position in the image that was sent to the model, in pixels.
public struct ImagePoint: Sendable, Hashable, Codable {
  public var x: Double
  public var y: Double

  public init(x: Double, y: Double) {
    self.x = x
    self.y = y
  }
}

/// A rectangle in the image that was sent to the model, given by two opposite corners.
/// Always normalized: `x0 <= x1` and `y0 <= y1`.
public struct ImageRect: Sendable, Hashable, Codable {
  public var x0: Double
  public var y0: Double
  public var x1: Double
  public var y1: Double

  public init(x0: Double, y0: Double, x1: Double, y1: Double) {
    self.x0 = min(x0, x1)
    self.y0 = min(y0, y1)
    self.x1 = max(x0, x1)
    self.y1 = max(y0, y1)
  }

  public var width: Double { x1 - x0 }
  public var height: Double { y1 - y0 }
}

/// A position on the desktop in global points, top-left origin.
public struct ScreenPoint: Sendable, Hashable, Codable {
  public var x: Double
  public var y: Double

  public init(x: Double, y: Double) {
    self.x = x
    self.y = y
  }

  public init(_ point: CGPoint) {
    self.init(x: point.x, y: point.y)
  }

  public var cgPoint: CGPoint { CGPoint(x: x, y: y) }

  public func distance(to other: ScreenPoint) -> Double {
    ((x - other.x) * (x - other.x) + (y - other.y) * (y - other.y)).squareRoot()
  }
}

/// A rectangle on the desktop in global points, top-left origin.
public struct ScreenRect: Sendable, Hashable, Codable {
  public var x: Double
  public var y: Double
  public var width: Double
  public var height: Double

  public init(x: Double, y: Double, width: Double, height: Double) {
    self.x = x
    self.y = y
    self.width = width
    self.height = height
  }

  public init(_ rect: CGRect) {
    let rect = rect.standardized
    self.init(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
  }

  public static let zero = ScreenRect(x: 0, y: 0, width: 0, height: 0)

  public var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
  public var minX: Double { x }
  public var minY: Double { y }
  public var maxX: Double { x + width }
  public var maxY: Double { y + height }
  public var area: Double { max(0, width) * max(0, height) }
  public var isEmpty: Bool { width <= 0 || height <= 0 }
  public var center: ScreenPoint { ScreenPoint(x: x + width / 2, y: y + height / 2) }

  public func contains(_ point: ScreenPoint) -> Bool {
    point.x >= minX && point.x < maxX && point.y >= minY && point.y < maxY
  }

  public func intersects(_ other: ScreenRect) -> Bool {
    minX < other.maxX && other.minX < maxX && minY < other.maxY && other.minY < maxY
  }

  public func intersection(_ other: ScreenRect) -> ScreenRect? {
    guard intersects(other) else { return nil }
    let left = max(minX, other.minX)
    let top = max(minY, other.minY)
    return ScreenRect(
      x: left, y: top, width: min(maxX, other.maxX) - left, height: min(maxY, other.maxY) - top)
  }

  public func union(_ other: ScreenRect) -> ScreenRect {
    if isEmpty { return other }
    if other.isEmpty { return self }
    let left = min(minX, other.minX)
    let top = min(minY, other.minY)
    return ScreenRect(
      x: left, y: top, width: max(maxX, other.maxX) - left, height: max(maxY, other.maxY) - top)
  }

  /// Positive values shrink the rectangle, negative values grow it.
  public func insetBy(_ amount: Double) -> ScreenRect {
    ScreenRect(
      x: x + amount, y: y + amount, width: max(0, width - 2 * amount),
      height: max(0, height - 2 * amount))
  }

  /// Converts to AppKit's bottom-left-origin space. Pass the height of the *main* display (the one
  /// whose frame origin is 0,0), whichever display the rectangle is on.
  public func appKitRect(mainDisplayHeight: Double) -> CGRect {
    CGRect(x: x, y: mainDisplayHeight - y - height, width: width, height: height)
  }

  public init(appKitRect rect: CGRect, mainDisplayHeight: Double) {
    self.init(
      x: rect.minX, y: mainDisplayHeight - rect.maxY, width: rect.width, height: rect.height)
  }
}

/// Ties an image to the part of the desktop it shows, and converts between the two.
///
/// Each axis uses its own exact ratio, because rounding a downscaled image to whole pixels makes
/// the horizontal and vertical ratios differ slightly. Works for 1× and 2× displays, displays with
/// negative origins and any aspect ratio.
public struct FrameGeometry: Sendable, Hashable, Codable {
  public var displayID: DisplayID
  /// The area of the desktop the image shows. The whole display for a full frame.
  public var region: ScreenRect
  /// The image's size in pixels.
  public var imageSize: PixelSize

  public init(displayID: DisplayID, region: ScreenRect, imageSize: PixelSize) {
    self.displayID = displayID
    self.region = region
    self.imageSize = imageSize
  }

  /// The same area rendered at another size.
  public func resized(to size: PixelSize) -> FrameGeometry {
    FrameGeometry(displayID: displayID, region: region, imageSize: size)
  }

  public var pointsPerPixelX: Double { region.width / Double(max(imageSize.width, 1)) }
  public var pointsPerPixelY: Double { region.height / Double(max(imageSize.height, 1)) }

  /// Whether the point lies on the image, edges included.
  public func contains(_ point: ImagePoint) -> Bool {
    point.x >= 0 && point.y >= 0 && point.x <= Double(imageSize.width)
      && point.y <= Double(imageSize.height)
  }

  /// Converts an image position to the desktop, clamped to stay half a point inside the region so a
  /// click on the last pixel never lands on a neighbouring display.
  public func screenPoint(for point: ImagePoint) -> ScreenPoint {
    let x = region.minX + point.x * pointsPerPixelX
    let y = region.minY + point.y * pointsPerPixelY
    return ScreenPoint(
      x: min(max(x, region.minX), max(region.minX, region.maxX - 0.5)),
      y: min(max(y, region.minY), max(region.minY, region.maxY - 0.5)))
  }

  /// Like `screenPoint(for:)`, but rejects positions outside the image so the model can correct
  /// itself instead of clicking an edge.
  public func validatedScreenPoint(for point: ImagePoint) throws(ToolInputError) -> ScreenPoint {
    guard contains(point) else {
      throw .outOfBounds(x: point.x, y: point.y, size: imageSize)
    }
    return screenPoint(for: point)
  }

  public func imagePoint(for point: ScreenPoint) -> ImagePoint {
    ImagePoint(
      x: (point.x - region.minX) / max(pointsPerPixelX, .leastNonzeroMagnitude),
      y: (point.y - region.minY) / max(pointsPerPixelY, .leastNonzeroMagnitude))
  }

  public func screenRect(for rect: ImageRect) -> ScreenRect {
    ScreenRect(
      x: region.minX + rect.x0 * pointsPerPixelX, y: region.minY + rect.y0 * pointsPerPixelY,
      width: rect.width * pointsPerPixelX, height: rect.height * pointsPerPixelY)
  }

  public func imageRect(for rect: ScreenRect) -> ImageRect {
    let topLeft = imagePoint(for: ScreenPoint(x: rect.minX, y: rect.minY))
    let bottomRight = imagePoint(for: ScreenPoint(x: rect.maxX, y: rect.maxY))
    return ImageRect(x0: topLeft.x, y0: topLeft.y, x1: bottomRight.x, y1: bottomRight.y)
  }
}
