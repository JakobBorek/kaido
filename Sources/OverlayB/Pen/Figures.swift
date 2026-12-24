import CoreGraphics
import WingsuitCore
import simd

/// What the hand has in mind for each kind of mark. The pen adds the rest.
struct Figures {
  /// One touch of the pen: a line, or the flat stroke of a highlighter.
  struct Touch {
    var dots: [Pen.Dot]
    var isFlat = false
  }

  private var dice: Dice
  private var pen = Pen()

  init(_ id: AnnotationID) { dice = Dice(id, salt: "figure") }

  static func touches(
    _ kind: AnnotationKind, _ geometry: Annotation.Geometry, origin: ScreenPoint, id: AnnotationID,
    isSmooth: Bool = false
  ) -> [Touch] {
    var figures = Figures(id)
    func local(_ point: ScreenPoint) -> Vector { Vector(point.x - origin.x, point.y - origin.y) }
    switch (kind, geometry) {
    case (.circle, .rect(let rect)): return figures.ring(Area(rect, origin))
    case (.rect, .rect(let rect)): return figures.frame(Area(rect, origin))
    case (.underline, .rect(let rect)): return figures.underline(Area(rect, origin))
    case (.highlight, .rect(let rect)): return figures.highlight(Area(rect, origin))
    case (.arrow, .line(let from, let to)): return figures.arrow(local(from), local(to))
    case (.stroke, .path(let points)): return figures.line(points.map(local))
    case (.shape, .path(let points)): return figures.outline(points.map(local), isSmooth)
    default: return []
    }
  }

  struct Area {
    var center: Vector
    var half: Vector

    init(_ rect: ScreenRect, _ origin: ScreenPoint) {
      center = Vector(rect.center.x - origin.x, rect.center.y - origin.y)
      half = Vector(max(rect.width / 2, 5), max(rect.height / 2, 5))
    }

    func corner(_ x: Double, _ y: Double) -> Vector { center + half * Vector(x, y) }
  }

  // MARK: Kinds

  /// Clockwise from about eleven o'clock, once around and a bit further.
  private mutating func ring(_ area: Area) -> [Touch] {
    // The oval through the corners of a slightly larger box keeps everything inside it free. Very
    // flat targets would need a huge one, so those get a box-like oval instead.
    let room = area.half + Vector(4, 4) + area.half * 0.03
    let ratio = max(room.x, room.y) / min(room.x, room.y)
    let square = 2 + min(ratio - 1, 7) * 0.32
    let isLarge = min(area.half.x, area.half.y) > 110
    let stretch = pow(2, 1 / square) * (isLarge ? 0.86 : 1)
    let radii = room * stretch
    let begin = -Double.pi / 2 - dice.roll(0.35...0.75)
    let extra = dice.roll(11...16.5) * .pi / 180
    let small = min(radii.x, radii.y)
    let drift = min(max(small * 0.13, 6.5), 9) * dice.roll(0.9...1.15)
    let tremor = Tremor(&dice)
    let lumps = min(small * 0.018, 2.4)
    let lean = dice.give(0.02) / max(1, ratio / 2)
    let path = (0...120).map { step -> Vector in
      let t = Double(step) / 120
      let angle = begin + (2 * .pi + extra) * t
      let (c, s) = (cos(angle), sin(angle))
      let edge = pow(pow(abs(c), square) + pow(abs(s), square), -1 / square)
      // Starts a little outside and ends a little outside of that, so the ends never touch.
      let away = lumps * tremor(t * 5) + drift * (t < 0.5 ? 0 : pow((t - 0.5) * 2, 2.5))
      return area.center + (Vector(c, s) * edge * (radii + away)).turned(by: lean)
    }
    pen.unrest = 0.3
    return [Touch(dots: pen.draw(path, &dice))]
  }

  /// Four quick strokes, each running past its corners.
  private mutating func frame(_ area: Area) -> [Touch] {
    var area = area
    area.half += Vector(5, 5)
    let past = min(max(min(area.half.x, area.half.y) * 0.16, 3), 8)
    let loose = min(min(area.half.x, area.half.y) * 0.03, 2)
    // Top, right, left, bottom: the order in which a box is usually drawn.
    let sides: [((Double, Double), (Double, Double))] = [
      ((-1, -1), (1, -1)), ((1, -1), (1, 1)), ((-1, -1), (-1, 1)), ((-1, 1), (1, 1)),
    ]
    return sides.map { from, to in
      let along = (area.corner(to.0, to.1) - area.corner(from.0, from.1)).direction
      let shift = along.across * dice.give(loose)
      let start = area.corner(from.0, from.1) - along * (past * dice.roll(0.5...1.1)) + shift
      let end =
        area.corner(to.0, to.1) + along * (past * dice.roll(0.5...1.1))
        + along.across * dice.give(loose)
      return Touch(dots: pen.draw(bow(start, end), &dice))
    }
  }

  private mutating func underline(_ area: Area) -> [Touch] {
    let y = area.half.y + 3
    let tilt = min(area.half.x * 0.018, 3) * dice.roll(0.5...1)
    let start = area.center + Vector(-area.half.x - dice.roll(1...4), y + tilt)
    let end = area.center + Vector(area.half.x + dice.roll(3...7), y - tilt)
    return [Touch(dots: pen.draw(bow(start, end), &dice))]
  }

  /// A highlighter, one stroke for each line of text.
  private mutating func highlight(_ area: Area) -> [Touch] {
    let lines = max(1, Int((area.half.y * 2 / 32).rounded(.up)))
    let height = area.half.y * 2 / Double(lines)
    return (0..<lines).map { line in
      let y = area.center.y - area.half.y + height * (Double(line) + 0.5)
      let tilt = dice.give(min(1, area.half.x * 0.01))
      let start = Vector(area.center.x - area.half.x - dice.roll(2...5), y + tilt)
      let end = Vector(area.center.x + area.half.x + dice.roll(2...5), y - tilt)
      let tremor = Tremor(&dice)
      let route = Route(bow(start, end))
      let count = max(8, Int(route.length / 6))
      let dots = (0...count).map { step -> Pen.Dot in
        let distance = route.length * Double(step) / Double(count)
        return Pen.Dot(
          place: route.point(at: distance), radius: (height + 2 + 0.9 * tremor(distance / 37)) / 2,
          time: distance / DesignTokens.Ink.drawingSpeed)
      }
      return Touch(dots: dots, isFlat: true)
    }
  }

  /// The shaft in one swing, then both sides of the head from the tip outwards.
  private mutating func arrow(_ from: Vector, _ to: Vector) -> [Touch] {
    let way = to - from
    guard way.length > 1 else { return [] }
    let swing =
      way.direction.across * (min(way.length * 0.11, 38) * dice.side() * dice.roll(0.6...1))
    let control = from + way * dice.roll(0.42...0.58) + swing * 2
    let shaft = (0...40).map { step -> Vector in
      let t = Double(step) / 40
      return from * ((1 - t) * (1 - t)) + control * (2 * t * (1 - t)) + to * (t * t)
    }
    let arriving = (to - (from + (control - from) * 0.8)).direction
    let size = min(max(way.length * 0.16, 11), 23)
    let head = [1.0, -1.0].map { side -> [Vector] in
      let wing = (-arriving).turned(by: side * dice.roll(0.46...0.6)) * size * dice.roll(0.92...1.1)
      return bow(to, to + wing)
    }
    return ([shaft] + head).map { Touch(dots: pen.draw($0, &dice)) }
  }

  private mutating func line(_ points: [Vector]) -> [Touch] {
    [Touch(dots: pen.draw(smooth(points), &dice))]
  }

  /// Once around and back to the start, with corners or without.
  private mutating func outline(_ points: [Vector], _ isSmooth: Bool) -> [Touch] {
    var corners: [Vector] = []
    for point in points where corners.last.map({ ($0 - point).length > 0.01 }) ?? true {
      corners.append(point)
    }
    if corners.count > 1, (corners[0] - corners[corners.count - 1]).length <= 0.01 {
      corners.removeLast()
    }
    guard corners.count > 1 else { return [Touch(dots: pen.draw(corners, &dice))] }
    // A firm hand, or the corners would come out round.
    pen.grip = 170
    pen.unrest = 0.4
    if isSmooth, corners.count > 2 {
      // Two points more on either side give the curve its direction at the seam.
      let around = corners.suffix(2) + corners + corners.prefix(3)
      let line = smooth(Array(around))
      func nearest(_ point: Vector, _ range: Range<Int>) -> Int {
        range.min { (line[$0] - point).length < (line[$1] - point).length } ?? range.lowerBound
      }
      let half = line.count / 2
      let (from, to) = (nearest(corners[0], 0..<half), nearest(corners[0], half..<line.count))
      return [Touch(dots: pen.draw(Array(line[from...to]), &dice))]
    }
    var line: [Vector] = []
    for index in corners.indices {
      let side = bow(corners[index], corners[(index + 1) % corners.count])
      line += line.isEmpty ? side : Array(side.dropFirst())
    }
    return [Touch(dots: pen.draw(line, &dice))]
  }

  /// Nobody draws a straight line.
  private mutating func bow(_ a: Vector, _ b: Vector) -> [Vector] {
    let way = b - a
    let depth = min(way.length * 0.01, 3.4) * dice.roll(0.4...1) * dice.side()
    let skew = dice.roll(0.75...1.35)
    return (0...24).map { step in
      let t = Double(step) / 24
      return a + way * t + way.direction.across * (depth * sin(.pi * pow(t, skew)))
    }
  }
}
