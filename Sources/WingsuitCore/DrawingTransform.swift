import Foundation

/// Where a drawing has been moved, turned and resized to since it was drawn, on the desktop.
///
/// The drawing itself stays as it is. That's what makes "a bit more to the right" a small movement
/// instead of a new drawing.
public struct DrawingTransform: Sendable, Hashable {
  public var a = 1.0
  public var b = 0.0
  public var c = 0.0
  public var d = 1.0
  public var x = 0.0
  public var y = 0.0

  public static let identity = DrawingTransform()

  public init() {}

  /// Resizes and turns around `center`, then moves. Degrees count clockwise.
  public init(
    around center: ScreenPoint, scale: Double = 1, degrees: Double = 0, dx: Double = 0,
    dy: Double = 0
  ) {
    let angle = degrees * .pi / 180
    (a, b) = (cos(angle) * scale, sin(angle) * scale)
    (c, d) = (-b, a)
    x = center.x - a * center.x - c * center.y + dx
    y = center.y - b * center.x - d * center.y + dy
  }

  public func apply(to point: ScreenPoint) -> ScreenPoint {
    ScreenPoint(x: a * point.x + c * point.y + x, y: b * point.x + d * point.y + y)
  }

  /// This change first, `next` afterwards.
  public func then(_ next: DrawingTransform) -> DrawingTransform {
    var result = DrawingTransform()
    result.a = next.a * a + next.c * b
    result.b = next.b * a + next.d * b
    result.c = next.a * c + next.c * d
    result.d = next.b * c + next.d * d
    result.x = next.a * x + next.c * y + next.x
    result.y = next.b * x + next.d * y + next.y
    return result
  }

  /// Undoes this change.
  public var inverse: DrawingTransform {
    let determinant = a * d - b * c
    guard abs(determinant) > 1e-9 else { return .identity }
    var result = DrawingTransform()
    result.a = d / determinant
    result.b = -b / determinant
    result.c = -c / determinant
    result.d = a / determinant
    result.x = -(result.a * x + result.c * y)
    result.y = -(result.b * x + result.d * y)
    return result
  }

  /// The upright rectangle around `rect` after the change.
  public func bounds(of rect: ScreenRect) -> ScreenRect {
    let corners = [
      ScreenPoint(x: rect.minX, y: rect.minY), ScreenPoint(x: rect.maxX, y: rect.minY),
      ScreenPoint(x: rect.minX, y: rect.maxY), ScreenPoint(x: rect.maxX, y: rect.maxY),
    ].map(apply)
    let (xs, ys) = (corners.map(\.x), corners.map(\.y))
    guard let left = xs.min(), let right = xs.max(), let top = ys.min(), let bottom = ys.max()
    else {
      return rect
    }
    return ScreenRect(x: left, y: top, width: right - left, height: bottom - top)
  }
}

/// Changes drawings that are already on screen. Distances are pixels of the last picture.
public struct DrawingEdit: Sendable, Hashable {
  /// Names of marks or groups. Nil means everything that's drawn.
  public var names: [String]?
  public var moveX: Double
  public var moveY: Double
  /// The new centre. Wins over `moveX` and `moveY`.
  public var center: ImagePoint?
  public var scale: Double
  public var degrees: Double
  public var color: String?
  public var fill: String?
  /// For 3D objects: degrees its front turns to the right, and its top leans towards the viewer.
  public var around: Double
  public var tilt: Double
  public var spins: Bool?
  /// Points it flies through, from where it is.
  public var path: [ImagePoint]?
  public var seconds = 3.0
  public var repeats = false
  public var front: Flight.Front?

  public init(
    names: [String]? = nil, moveX: Double = 0, moveY: Double = 0, center: ImagePoint? = nil,
    scale: Double = 1, degrees: Double = 0, color: String? = nil, fill: String? = nil,
    around: Double = 0, tilt: Double = 0, spins: Bool? = nil
  ) {
    self.names = names
    self.moveX = moveX
    self.moveY = moveY
    self.center = center
    self.scale = scale
    self.degrees = degrees
    self.color = color
    self.fill = fill
    self.around = around
    self.tilt = tilt
    self.spins = spins
  }

  public var turnsModels: Bool { around != 0 || tilt != 0 || spins != nil }

  public var movesAnything: Bool {
    moveX != 0 || moveY != 0 || center != nil || scale != 1 || degrees != 0
  }
}
