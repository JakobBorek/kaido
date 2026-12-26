import Foundation

/// A simple shape somebody asks for in passing: "draw a red circle in the middle". Nobody has to think about that, and a small model couldn't do it.
public struct Sketch: Sendable, Hashable {
  public enum Shape: String, Sendable, Hashable, CaseIterable {
    case circle, square, rectangle, triangle, line, arrow, heart, star, cross, check, smiley
  }

  public var shape: Shape
  /// As `AnnotationColor` reads it. Nil is the color from Settings.
  public var color: String?
  /// Where its middle is, from 0 at the left and the top to 1.
  public var x: Double
  public var y: Double
  /// 1 is a good third of the screen's height.
  public var size: Double
  /// Which way an arrow points, in degrees, clockwise from the right.
  public var angle: Double

  public init(
    _ shape: Shape, color: String? = nil, x: Double = 0.5, y: Double = 0.5, size: Double = 1,
    angle: Double = 0
  ) {
    (self.shape, self.color, self.x, self.y) = (shape, color, x, y)
    (self.size, self.angle) = (size, angle)
  }

  public func marks(
    in area: ScreenRect, on display: DisplayID, color usual: AnnotationColor, task: TaskID?
  ) -> [Annotation] {
    // Some reach further than the others.
    let (wide, high) =
      switch shape {
      case .rectangle: (1.6, 1.0)
      case .line: (1.45, 0.2)
      case .arrow: (1.25, 1.25)
      default: (1.0, 1.0)
      }
    let side = min(
      min(area.width, area.height) * 0.38 * size, area.width * 0.8 / wide, area.height * 0.8 / high)
    let (width, height) = (side * wide, side * high)
    // Beside the edge, not over it.
    let middle = ScreenPoint(
      x: area.x + width * 0.6 + (area.width - width * 1.2) * x,
      y: area.y + height * 0.6 + (area.height - height * 1.2) * y)
    let ink = color.flatMap(AnnotationColor.init(parsing:)) ?? usual
    func mark(
      _ kind: AnnotationKind, _ geometry: Annotation.Geometry, isSmooth: Bool = false
    ) -> Annotation {
      var mark = Annotation(
        kind: kind, geometry: geometry, color: ink, displayID: display, taskID: task)
      (mark.group, mark.isSmooth) = (shape.rawValue, isSmooth)
      return mark
    }
    /// From -1 to 1 in both directions.
    func point(_ x: Double, _ y: Double) -> ScreenPoint {
      ScreenPoint(x: middle.x + x * side / 2, y: middle.y + y * side / 2)
    }
    let box = ScreenRect(
      x: middle.x - width / 2, y: middle.y - height / 2, width: width, height: height)
    let (dx, dy) = (cos(angle * .pi / 180), sin(angle * .pi / 180))
    switch shape {
    case .circle: return [mark(.circle, .rect(box))]
    case .square, .rectangle: return [mark(.rect, .rect(box))]
    case .triangle: return [mark(.shape, .path([point(0, -0.9), point(1, 0.85), point(-1, 0.85)]))]
    case .line: return [mark(.stroke, .path([point(-1.4, 0), point(1.4, 0)]))]
    case .arrow:
      return [mark(.arrow, .line(from: point(-dx * 1.2, -dy * 1.2), to: point(dx * 1.2, dy * 1.2)))]
    case .cross:
      return [
        mark(.stroke, .path([point(-0.8, -0.8), point(0.8, 0.8)])),
        mark(.stroke, .path([point(0.8, -0.8), point(-0.8, 0.8)])),
      ]
    case .check:
      return [mark(.stroke, .path([point(-0.8, 0.1), point(-0.2, 0.7), point(0.9, -0.7)]))]
    case .star:
      let corners = (0..<10).map { index in
        let (far, turn) = (index % 2 == 0 ? 1.0 : 0.42, Double(index) * .pi / 5 - .pi / 2)
        return point(cos(turn) * far, sin(turn) * far)
      }
      return [mark(.shape, .path(corners))]
    case .heart:
      let line = (0..<36).map { index in
        let t = Double(index) / 36 * 2 * .pi
        let y = 13 * cos(t) - 5 * cos(2 * t) - 2 * cos(3 * t) - cos(4 * t)
        return point(16 * pow(sin(t), 3) / 17, -(y + 2.5) / 15)
      }
      return [mark(.shape, .path(line), isSmooth: true)]
    case .smiley:
      let smile = (0...12).map { index in
        let turn = (0.15 + 0.7 * Double(index) / 12) * .pi
        return point(cos(turn) * 0.55, sin(turn) * 0.5 + 0.05)
      }
      func eye(_ x: Double) -> ScreenRect {
        let center = point(x, -0.28)
        return ScreenRect(
          x: center.x - side * 0.05, y: center.y - side * 0.07, width: side * 0.1,
          height: side * 0.14)
      }
      return [
        mark(.circle, .rect(box)), mark(.circle, .rect(eye(-0.35))),
        mark(.circle, .rect(eye(0.35))), mark(.stroke, .path(smile), isSmooth: true),
      ]
    }
  }
}
