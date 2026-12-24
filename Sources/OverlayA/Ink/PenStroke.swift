import CoreGraphics
import Foundation
import WingsuitCore

/// One stroke of the pen: where it went, how hard it pressed and when it was where.
///
/// A marker leaves less ink the faster it moves. So speed comes first, slow at both ends and in
/// curves, and both the width of the line and the timing of the drawing follow from it.
struct PenStroke {
  enum Tip { case round, chisel }

  /// Evenly spaced points along the middle of the line.
  private(set) var points: [CGPoint]
  private(set) var widths: [CGFloat]
  /// Seconds from the start of the stroke at each point.
  private(set) var times: [Double]
  var tip: Tip

  var duration: Double { times.last ?? 0 }
  static let spacing: CGFloat = 2.5

  init(along line: [CGPoint], hand: inout Hand) {
    let points = Self.evenlySpaced(line, by: Self.spacing)
    self.points = points
    tip = .round
    let step = points.count > 1 ? Double(points[0].distance(to: points[1])) : 0
    let speeds = Self.speeds(along: points, step: step)
    let pressure = hand.drift(wavelength: 95)
    typealias Ink = DesignTokens.Ink
    widths = speeds.enumerated().map { index, speed in
      let light = Ink.minimumWidth + 0.45
      let width =
        Ink.maximumWidth + (light - Ink.maximumWidth) * speed
        + 0.4 * speed * pressure(Double(index) * step)
      return CGFloat(min(max(width, Ink.minimumWidth), Ink.maximumWidth))
    }
    times = Self.times(for: speeds, step: step)
  }

  /// A flat, even stroke, as with a highlighter.
  init(along line: [CGPoint], chiselWidth: CGFloat, hand: inout Hand) {
    let points = Self.evenlySpaced(line, by: Self.spacing)
    self.points = points
    tip = .chisel
    let step = points.count > 1 ? Double(points[0].distance(to: points[1])) : 0
    let drift = hand.drift(wavelength: 90)
    widths = points.indices.map { chiselWidth + CGFloat(1.1 * drift(Double($0) * step)) }
    times = Self.times(for: [Double](repeating: 1, count: points.count), step: step)
  }

  // MARK: Outline

  /// The shape the ink fills between two points of the stroke.
  func outline(_ range: ClosedRange<Int>) -> CGPath {
    let path = CGMutablePath()
    guard range.lowerBound < range.upperBound else { return path }
    var left: [CGPoint] = []
    var right: [CGPoint] = []
    for index in range {
      let across = direction(at: index).normal * (widths[index] / 2)
      left.append(points[index] + across)
      right.append(points[index] + across * -1)
    }
    if tip == .chisel {
      // A marker's flat tip is held at an angle.
      let slant = min(widths[range.lowerBound] * 0.13, 4)
      if range.lowerBound == 0 { lean(&left, &right, at: 0, by: slant) }
      if range.upperBound == points.count - 1 { lean(&left, &right, at: left.count - 1, by: slant) }
    }
    path.move(to: left[0])
    for point in left.dropFirst() { path.addLine(to: point) }
    if tip == .round { addCap(to: path, at: range.upperBound, forward: true) }
    for point in right.reversed() { path.addLine(to: point) }
    if tip == .round { addCap(to: path, at: range.lowerBound, forward: false) }
    path.closeSubpath()
    return path
  }

  /// Tilts one end of a flat stroke. The slant points the same way whichever way it's drawn.
  private func lean(
    _ left: inout [CGPoint], _ right: inout [CGPoint], at index: Int, by slant: CGFloat
  ) {
    let along = (right[index] - left[index]).unit.normal * slant
    left[index] = left[index] + along * -1
    right[index] = right[index] + along
  }

  private func addCap(to path: CGMutablePath, at index: Int, forward: Bool) {
    let along = direction(at: index)
    let radius = widths[index] / 2
    let start = atan2(along.dx, -along.dy) + (forward ? 0 : .pi)
    for step in 1..<8 {
      let angle = start - .pi * CGFloat(step) / 8
      path.addLine(
        to: points[index] + CGVector(dx: cos(angle), dy: sin(angle)) * radius)
    }
  }

  private func direction(at index: Int) -> CGVector {
    let before = points[max(index - 1, 0)]
    let after = points[min(index + 1, points.count - 1)]
    return (after - before).unit
  }

  /// The middle line, which the reveal follows.
  func spine(_ range: ClosedRange<Int>) -> CGPath {
    let path = CGMutablePath()
    path.addLines(between: Array(points[range]))
    return path
  }

  // MARK: Speed

  /// Between 0.3 for a pen that barely moves and 1 for a pen at full speed.
  private static func speeds(along points: [CGPoint], step: Double) -> [Double] {
    guard points.count > 2, step > 0 else { return points.map { _ in 0.5 } }
    let length = Double(points.count - 1) * step
    let ramp = min(34, length / 2.6)
    let reach = 3
    let raw = points.indices.map { index -> Double in
      let distance = Double(index) * step
      let toEnd = min(distance, length - distance)
      let fromEnds = 0.3 + 0.7 * smooth(min(1, toEnd / ramp))
      let (a, b) = (max(index - reach, 0), min(index + reach, points.count - 1))
      let incoming = points[index] - points[a]
      let outgoing = points[b] - points[index]
      guard incoming.length > 0, outgoing.length > 0 else { return fromEnds }
      let turn = abs(
        atan2(
          incoming.dx * outgoing.dy - incoming.dy * outgoing.dx,
          incoming.dx * outgoing.dx + incoming.dy * outgoing.dy))
      let curvature = Double(turn) / (Double(reach) * step)
      return min(fromEnds, 1 / (1 + 13 * curvature))
    }
    // A hand has weight: it can't change speed from one point to the next.
    let half = 4
    return raw.indices.map { index in
      let window = raw[max(0, index - half)...min(raw.count - 1, index + half)]
      return window.reduce(0, +) / Double(window.count)
    }
  }

  private static func smooth(_ t: Double) -> Double { t * t * (3 - 2 * t) }

  /// Spreads the time a stroke of this length takes over its points.
  private static func times(for speeds: [Double], step: Double) -> [Double] {
    guard speeds.count > 1 else { return speeds.map { _ in 0 } }
    var times = [0.0]
    for index in 1..<speeds.count {
      times.append(times[index - 1] + 2 / (speeds[index - 1] + speeds[index]))
    }
    let total = Double(speeds.count - 1) * step / DesignTokens.Ink.drawingSpeed
    let scale = total / (times.last ?? 1)
    return times.map { $0 * scale }
  }

  // MARK: Lines

  /// The line through all points, without corners: a centripetal Catmull-Rom spline.
  static func curve(through points: [CGPoint]) -> [CGPoint] {
    var knots: [CGPoint] = []
    for point in points where knots.last.map({ $0.distance(to: point) > 0.01 }) ?? true {
      knots.append(point)
    }
    guard knots.count > 2 else { return knots }
    let first = knots[0] + (knots[0] - knots[1])
    let last = knots[knots.count - 1] + (knots[knots.count - 1] - knots[knots.count - 2])
    return spline([first] + knots + [last])
  }

  /// The same, but around and back to the first point without a kink there.
  static func loop(through points: [CGPoint]) -> [CGPoint] {
    var knots: [CGPoint] = []
    for point in points where knots.last.map({ $0.distance(to: point) > 0.01 }) ?? true {
      knots.append(point)
    }
    if let first = knots.first, knots.count > 1, knots[knots.count - 1].distance(to: first) <= 0.01
    {
      knots.removeLast()
    }
    let count = knots.count
    guard count > 2 else { return knots + knots.prefix(1) }
    let ways = knots.indices.map { index in
      (knots[(index + 1) % count] - knots[(index + count - 1) % count]).unit
    }
    var result = [knots[0]]
    for index in knots.indices {
      let (a, b) = (knots[index], knots[(index + 1) % count])
      let (out, back) = (ways[index], ways[(index + 1) % count])
      // As strong as on a circle that turns by this much. So four points make a round wheel.
      let turn = acos(min(1, max(-1, out.dx * back.dx + out.dy * back.dy)))
      let pull = a.distance(to: b) / pow(cos(min(turn, 2.6) / 4), 2)
      let steps = max(6, Int(a.distance(to: b) / 2))
      for step in 1...steps {
        let t = CGFloat(step) / CGFloat(steps)
        let (t2, t3) = (t * t, t * t * t)
        let (p, q) = (2 * t3 - 3 * t2 + 1, 3 * t2 - 2 * t3)
        let (m, n) = ((t3 - 2 * t2 + t) * pull, (t3 - t2) * pull)
        result.append(
          CGPoint(
            x: a.x * p + b.x * q + out.dx * m + back.dx * n,
            y: a.y * p + b.y * q + out.dy * m + back.dy * n))
      }
    }
    return result
  }

  /// Through all points but the outer two, which only give the direction.
  private static func spline(_ all: [CGPoint]) -> [CGPoint] {
    var result: [CGPoint] = [all[1]]
    for index in 1..<(all.count - 2) {
      let (p0, p1, p2, p3) = (all[index - 1], all[index], all[index + 1], all[index + 2])
      let t1 = p0.distance(to: p1).squareRoot()
      let t2 = t1 + p1.distance(to: p2).squareRoot()
      let t3 = t2 + p2.distance(to: p3).squareRoot()
      let count = max(4, Int(p1.distance(to: p2) / 2))
      for sample in 1...count {
        let t = t1 + (t2 - t1) * CGFloat(sample) / CGFloat(count)
        let a1 = p0.toward(p1, t / t1)
        let a2 = p1.toward(p2, (t - t1) / (t2 - t1))
        let a3 = p2.toward(p3, (t - t2) / (t3 - t2))
        let b1 = a1.toward(a2, t / t2)
        let b2 = a2.toward(a3, (t - t1) / (t3 - t1))
        result.append(b1.toward(b2, (t - t1) / (t2 - t1)))
      }
    }
    return result
  }

  static func length(of line: [CGPoint]) -> CGFloat {
    zip(line, line.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
  }

  /// The same line with points at equal distances. Always at least two.
  static func evenlySpaced(_ line: [CGPoint], by spacing: CGFloat) -> [CGPoint] {
    guard let first = line.first, let last = line.last else { return [.zero, .zero] }
    let length = length(of: line)
    guard length > 0 else { return [first, CGPoint(x: first.x + 0.5, y: first.y)] }
    let count = max(1, Int((length / spacing).rounded()))
    let step = length / CGFloat(count)
    var result = [first]
    var travelled: CGFloat = 0
    for (a, b) in zip(line, line.dropFirst()) {
      let segment = a.distance(to: b)
      while result.count < count, CGFloat(result.count) * step <= travelled + segment {
        result.append(a.toward(b, (CGFloat(result.count) * step - travelled) / segment))
      }
      travelled += segment
    }
    result.append(last)
    return result
  }
}
