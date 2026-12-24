import CoreGraphics
import Foundation
import WingsuitCore
import simd

/// The ink of one touch, ready to be drawn up to any moment.
///
/// Finished stretches are kept as paths. Only the last few points before the pen's tip are built
/// anew for each frame.
struct Ribbon {
  private let touch: Figures.Touch
  /// Seconds after the start of the figure.
  let begin: Double
  private let stretches: [Stretch]
  let bounds: CGRect
  private static let size = 40

  private struct Stretch {
    var range: ClosedRange<Int>
    var ink: CGPath
    var edge: CGPath
    var bounds: CGRect
  }

  var duration: Double { touch.dots.last?.time ?? 0 }
  var end: Double { begin + duration }
  var dots: [Pen.Dot] { touch.dots }

  /// `edge` is how far the halo reaches past the ink.
  init(_ touch: Figures.Touch, begin: Double, edge: Double) {
    self.touch = touch
    self.begin = begin
    var stretches: [Stretch] = []
    var first = 0
    while first < touch.dots.count - 1 {
      var last = min(first + Self.size, touch.dots.count - 1)
      if touch.isFlat || touch.dots.count - 1 - last < 8 { last = touch.dots.count - 1 }
      let range = max(0, first - 1)...last
      let dots = Array(touch.dots[range])
      let ink = Self.shape(dots, isFlat: touch.isFlat, grown: 0)
      let outer = edge > 0 ? Self.shape(dots, isFlat: touch.isFlat, grown: edge) : ink
      stretches.append(
        Stretch(range: range, ink: ink, edge: outer, bounds: outer.boundingBoxOfPath))
      first = last
    }
    self.stretches = stretches
    bounds = stretches.reduce(CGRect.null) { $0.union($1.bounds) }
  }

  /// Adds the ink that's on the screen at `time` to a path.
  func add(
    to path: CGMutablePath, at time: Double, asEdge: Bool, grown: Double, within clip: CGRect
  ) {
    let t = time - begin
    guard t > 0 else { return }
    for stretch in stretches where stretch.bounds.intersects(clip) {
      let (from, to) = (touch.dots[stretch.range.lowerBound], touch.dots[stretch.range.upperBound])
      if to.time <= t {
        path.addPath(asEdge ? stretch.edge : stretch.ink)
      } else if from.time < t {
        path.addPath(
          Self.shape(
            partial(stretch.range, until: t), isFlat: touch.isFlat, grown: asEdge ? grown : 0))
      }
    }
  }

  private func partial(_ range: ClosedRange<Int>, until t: Double) -> [Pen.Dot] {
    var dots: [Pen.Dot] = []
    for index in range {
      let dot = touch.dots[index]
      if dot.time <= t {
        dots.append(dot)
        continue
      }
      if let last = dots.last, dot.time > last.time {
        let part = (t - last.time) / (dot.time - last.time)
        dots.append(
          Pen.Dot(
            place: last.place + (dot.place - last.place) * part,
            radius: last.radius + (dot.radius - last.radius) * part, time: t))
      }
      break
    }
    return dots
  }

  /// Where ink appears or disappears between two moments.
  func changes(from a: Double, to b: Double) -> CGRect {
    let (low, high) = (min(a, b) - begin, max(a, b) - begin)
    guard high > 0, low < duration else { return .null }
    var box = CGRect.null
    for (index, dot) in touch.dots.enumerated() {
      // One more point on either side covers the round ends.
      let next = touch.dots[min(index + 1, touch.dots.count - 1)].time
      let previous = touch.dots[max(index - 1, 0)].time
      guard next >= low, previous <= high else { continue }
      let reach = dot.radius + 4
      box = box.union(
        CGRect(x: dot.place.x - reach, y: dot.place.y - reach, width: 2 * reach, height: 2 * reach))
    }
    return box
  }

  /// The outline around a row of dots.
  static func shape(_ dots: [Pen.Dot], isFlat: Bool, grown: Double) -> CGPath {
    let path = CGMutablePath()
    guard let first = dots.first, let last = dots.last else { return path }
    guard dots.count > 1 else {
      let radius = first.radius + grown
      if !isFlat { path.addEllipse(in: CGRect(center: first.place, radius: radius)) }
      return path
    }
    func way(_ index: Int) -> Vector {
      (dots[min(index + 1, dots.count - 1)].place - dots[max(index - 1, 0)].place).direction
    }
    if isFlat {
      // A chisel tip: slanted ends with soft corners.
      let slant = min(first.radius * 0.22, 3.5)
      for index in dots.indices {
        let lean = way(index) * (index == 0 || index == dots.count - 1 ? slant : 0)
        let top = dots[index].place - way(index).across * dots[index].radius + lean
        if index == 0 { path.move(to: top.point) } else { path.addLine(to: top.point) }
      }
      for index in dots.indices.reversed() {
        let lean = way(index) * (index == 0 || index == dots.count - 1 ? slant : 0)
        path.addLine(to: (dots[index].place + way(index).across * dots[index].radius - lean).point)
      }
      path.closeSubpath()
      return path
    }
    for index in dots.indices {
      let point = dots[index].place + way(index).across * (dots[index].radius + grown)
      if index == 0 { path.move(to: point.point) } else { path.addLine(to: point.point) }
    }
    let end = way(dots.count - 1)
    path.addRelativeArc(
      center: last.place.point, radius: last.radius + grown,
      startAngle: atan2(end.across.y, end.across.x), delta: -.pi)
    for index in dots.indices.reversed() {
      path.addLine(
        to: (dots[index].place - way(index).across * (dots[index].radius + grown)).point)
    }
    let start = way(0)
    path.addRelativeArc(
      center: first.place.point, radius: first.radius + grown,
      startAngle: atan2(-start.across.y, -start.across.x), delta: -.pi)
    path.closeSubpath()
    return path
  }
}

extension CGRect {
  init(center: Vector, radius: Double) {
    self.init(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
  }

  func grown(_ amount: Double) -> CGRect { isNull ? self : insetBy(dx: -amount, dy: -amount) }
}
