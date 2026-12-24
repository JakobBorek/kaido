import CoreGraphics
import Foundation
import WingsuitCore

/// How a hand draws each kind of mark. Coordinates are local to the display, y down.
enum Sketch {
  /// The strokes of a mark in the order they're drawn. Empty for badges, text and notes.
  static func strokes(
    for kind: AnnotationKind, geometry: LocalGeometry, id: AnnotationID, isSmooth: Bool = false
  ) -> [PenStroke] {
    var hand = Hand(id)
    switch (kind, geometry) {
    case (.circle, .rect(let rect)): return [circle(around: rect, &hand)]
    case (.rect, .rect(let rect)): return box(around: rect, &hand)
    case (.underline, .rect(let rect)): return [underline(rect, &hand)]
    case (.highlight, .rect(let rect)): return highlight(rect, &hand)
    case (.arrow, .line(let from, let to)): return arrow(from: from, to: to, &hand)
    case (.stroke, .path(let points)): return [freehand(points, &hand)]
    case (.shape, .path(let points)): return [outline(points, isSmooth: isSmooth, &hand)]
    default: return []
    }
  }

  // MARK: Kinds

  /// An oval that starts near the top, runs past its beginning and doesn't quite meet it.
  static func circle(around rect: CGRect, _ hand: inout Hand) -> PenStroke {
    let rect = rect.widened(toAtLeast: 10)
    var a = rect.width / 2 + min(rect.width * 0.04, 10) + 11
    var b = rect.height / 2 + min(rect.height * 0.04, 10) + 11
    // Long, flat ovals get fuller ends, as when somebody circles a line of text.
    let stretch = min(max(a / b, b / a), 6)
    let power = 2 + 0.22 * (stretch - 1)
    let roundness = 2 / power
    if min(rect.width, rect.height) < 200 {
      // The corners of a button must not stick out. A square needs a bigger circle, a line of text
      // only a higher one.
      func cornersStickOut() -> Bool {
        pow((rect.width / 2 + 3) / a, power) + pow((rect.height / 2 + 3) / b, power) > 1
      }
      let slowly = pow(1.02, 1 / (stretch * stretch))
      while cornersStickOut() {
        a *= a > b ? slowly : 1.02
        b *= a > b ? 1.02 : slowly
      }
    }
    let small = min(a, b)
    let tilt = hand.wobble(0.022) / Double(max(1, stretch / 2))
    let start = -Double.pi / 2 + hand.value(in: -0.55 ... -0.2)
    let overshoot = hand.value(in: 10.5...16.5) * .pi / 180
    let sweep = -(2 * Double.pi + overshoot)
    let gap = min(max(small * 0.16, 5), 9) * hand.value(in: 0.85...1.15)
    let unrest = min(max(small * 0.022, 0.5), 3)
    let waves = (hand.value(in: 0...6.28), hand.value(in: 0...6.28))
    let count = 40
    let knots = (0...count).map { index -> CGPoint in
      let progress = Double(index) / Double(count)
      let angle = start + sweep * progress
      let wave = unrest * (0.7 * sin(2 * angle + waves.0) + 0.3 * sin(3 * angle + waves.1))
      // The line comes in from outside and passes inside its own start, so both ends stay visible.
      let grow = wave + gap * (0.8 * pow(1 - progress, 3) - 0.2 * pow(progress, 3))
      let (c, s) = (cos(angle), sin(angle))
      let x = (Double(a) + grow) * copysign(pow(abs(c), roundness), c)
      let y = (Double(b) + grow) * copysign(pow(abs(s), roundness), s)
      return CGPoint(
        x: rect.midX + x * cos(tilt) - y * sin(tilt),
        y: rect.midY + x * sin(tilt) + y * cos(tilt))
    }
    return PenStroke(along: PenStroke.curve(through: knots), hand: &hand)
  }

  /// Two strokes, each round one corner. They cross where they meet.
  static func box(around rect: CGRect, _ hand: inout Hand) -> [PenStroke] {
    let rect = rect.widened(toAtLeast: 12).insetBy(dx: -5, dy: -5)
    let short = min(rect.width, rect.height)
    let slack = min(max(short * 0.02, 0.6), 2.4)
    func corner(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
      CGPoint(x: x + hand.wobble(slack), y: y + hand.wobble(slack))
    }
    let topLeft = corner(rect.minX, rect.minY)
    let topRight = corner(rect.maxX, rect.minY)
    let bottomLeft = corner(rect.minX, rect.maxY)
    let bottomRight = corner(rect.maxX, rect.maxY)
    let over = min(max(short * 0.09, 3), 7)
    var strokes: [PenStroke] = []
    for middle in [bottomLeft, topRight] {
      let start = topLeft + (topLeft - middle).unit * over * hand.value(in: 0.6...1.1)
      let end = bottomRight + (bottomRight - middle).unit * over * hand.value(in: 0.6...1.1)
      let line = bowed(start, middle, &hand) + bowed(middle, end, &hand)
      strokes.append(PenStroke(along: rounded(line, at: middle, radius: 5), hand: &hand))
    }
    return strokes
  }

  /// One confident stroke just under the text, a little tilted.
  static func underline(_ rect: CGRect, _ hand: inout Hand) -> PenStroke {
    let rect = rect.widened(toAtLeast: 10)
    let y = rect.maxY + 2.5
    let rise = min(rect.width * 0.012, 4) * hand.value(in: 0.5...1)
    let start = CGPoint(x: rect.minX - hand.value(in: 1...4), y: y + rise / 2)
    let end = CGPoint(x: rect.maxX + hand.value(in: 2...6), y: y - rise / 2)
    let sag = min(rect.width * 0.014, 3.2) * hand.value(in: 0.6...1)
    let knots = [
      start, start.toward(end, 0.3) + CGVector(dx: 0, dy: sag),
      start.toward(end, 0.72) + CGVector(dx: 0, dy: sag * 0.35), end,
    ]
    return PenStroke(along: PenStroke.curve(through: knots), hand: &hand)
  }

  /// Wide, flat strokes. A tall area gets one per line, back and forth.
  static func highlight(_ rect: CGRect, _ hand: inout Hand) -> [PenStroke] {
    let rect = rect.widened(toAtLeast: 8).insetBy(dx: -3, dy: -1)
    let lines = max(1, Int((rect.height / 34).rounded(.up)))
    let height = rect.height / CGFloat(lines)
    return (0..<lines).map { line in
      let y = rect.minY + height * (CGFloat(line) + 0.5)
      let lean = min(1.2, rect.width * 0.006)
      var ends = [
        CGPoint(x: rect.minX - hand.value(in: 0...2.5), y: y + hand.wobble(lean)),
        CGPoint(x: rect.maxX + hand.value(in: 0...2.5), y: y + hand.wobble(lean)),
      ]
      if line % 2 == 1 { ends.reverse() }
      let middle = ends[0].toward(ends[1], 0.5) + CGVector(dx: 0, dy: hand.wobble(lean))
      return PenStroke(
        along: PenStroke.curve(through: [ends[0], middle, ends[1]]),
        chiselWidth: height + (lines > 1 ? 1.5 : 0), hand: &hand)
    }
  }

  /// A slightly bent shaft, then the head in two separate strokes.
  static func arrow(from: CGPoint, to: CGPoint, _ hand: inout Hand) -> [PenStroke] {
    let length = from.distance(to: to)
    guard length > 1 else { return [] }
    let along = (to - from).unit
    let bend = min(length * 0.085, 30) * hand.value(in: 0.7...1.1) * hand.coin()
    let knots = [
      from, from.toward(to, 0.33) + along.normal * (bend * 0.85),
      from.toward(to, 0.7) + along.normal * (bend * 0.72), to,
    ]
    let shaft = PenStroke.curve(through: knots)
    // The head follows the direction in which the shaft really arrives.
    let near = shaft.last { $0.distance(to: to) > min(16, length * 0.4) } ?? from
    let arriving = atan2(to.y - near.y, to.x - near.x)
    let size = min(max(length * 0.17, 11), 24)
    func barb(_ side: Double) -> PenStroke {
      let angle = Double(arriving) + .pi + side * hand.value(in: 0.44...0.56)
      let reach = Double(size) * hand.value(in: 0.92...1.1)
      let end = CGPoint(x: to.x + cos(angle) * reach, y: to.y + sin(angle) * reach)
      let bulge = (end - to).unit.normal * CGFloat(side * reach * 0.07)
      let line = PenStroke.curve(through: [end, end.toward(to, 0.5) + bulge, to])
      return PenStroke(along: line, hand: &hand)
    }
    let stroke = PenStroke(along: shaft, hand: &hand)
    return [stroke, barb(-1), barb(1)]
  }

  static func freehand(_ points: [CGPoint], _ hand: inout Hand) -> PenStroke {
    let line = PenStroke.curve(through: points)
    let across = hand.drift(wavelength: 140)
    let even = PenStroke.evenlySpaced(line, by: 6)
    let shaky = even.indices.map { index -> CGPoint in
      let direction = (even[min(index + 1, even.count - 1)] - even[max(index - 1, 0)]).unit
      return even[index] + direction.normal * CGFloat(0.7 * across(Double(index) * 6))
    }
    return PenStroke(along: PenStroke.curve(through: shaky), hand: &hand)
  }

  /// Once around a shape and back to where the pen began.
  static func outline(_ points: [CGPoint], isSmooth: Bool, _ hand: inout Hand) -> PenStroke {
    guard let first = points.first else { return PenStroke(along: [], hand: &hand) }
    let closed = points.last == first ? points : points + [first]
    if isSmooth { return PenStroke(along: PenStroke.loop(through: points), hand: &hand) }
    var line: [CGPoint] = []
    for (a, b) in zip(closed, closed.dropFirst()) where a != b {
      line += line.isEmpty ? bowed(a, b, &hand) : Array(bowed(a, b, &hand).dropFirst())
    }
    return PenStroke(along: line, hand: &hand)
  }

  // MARK: Helpers

  /// A line that isn't quite straight.
  private static func bowed(_ a: CGPoint, _ b: CGPoint, _ hand: inout Hand) -> [CGPoint] {
    let length = a.distance(to: b)
    let bow = min(length * 0.009, 3.2) * hand.value(in: 0.45...1) * hand.coin()
    let peak = hand.value(in: 0.38...0.62)
    let normal = (b - a).unit.normal
    let count = max(2, Int(length / 6))
    return (0...count).map { index in
      let t = Double(index) / Double(count)
      let lift = t < peak ? sin(t / peak * .pi / 2) : sin((1 - t) / (1 - peak) * .pi / 2)
      return a.toward(b, t) + normal * CGFloat(bow * lift)
    }
  }

  /// Cuts the corner at `corner` with a small curve.
  private static func rounded(
    _ line: [CGPoint], at corner: CGPoint, radius: CGFloat
  ) -> [CGPoint] {
    let even = PenStroke.evenlySpaced(line, by: 1.5)
    guard
      let nearest = even.indices.min(by: {
        even[$0].distance(to: corner) < even[$1].distance(to: corner)
      })
    else { return line }
    let reach = Int(radius / 1.5)
    let (low, high) = (nearest - reach, nearest + reach)
    guard low > 0, high < even.count - 1 else { return line }
    let (a, b) = (even[low], even[high])
    let arc = (1..<8).map { step -> CGPoint in
      let t = CGFloat(step) / 8
      return a.toward(corner, t).toward(corner.toward(b, t), t)
    }
    return even[...low] + arc + even[high...]
  }
}

/// A mark's geometry relative to the top left of its display.
enum LocalGeometry: Hashable {
  case rect(CGRect)
  case line(from: CGPoint, to: CGPoint)
  case path([CGPoint])
  case anchor(CGPoint)

  init(_ geometry: Annotation.Geometry, on display: ScreenRect) {
    func local(_ point: ScreenPoint) -> CGPoint {
      CGPoint(x: point.x - display.minX, y: point.y - display.minY)
    }
    switch geometry {
    case .rect(let rect):
      self = .rect(rect.cgRect.standardized.offsetBy(dx: -display.minX, dy: -display.minY))
    case .line(let from, let to): self = .line(from: local(from), to: local(to))
    case .path(let points): self = .path(points.map(local))
    case .anchor(let point): self = .anchor(local(point))
    }
  }
}

extension CGRect {
  func widened(toAtLeast size: CGFloat) -> CGRect {
    insetBy(dx: min(0, (width - size) / 2), dy: min(0, (height - size) / 2))
  }
}
