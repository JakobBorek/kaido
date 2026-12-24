import CoreGraphics
import WingsuitCore
import simd

/// A simulated pen.
///
/// The hand moves along the path it has in mind and pulls the pen behind it like a small weight on a
/// spring. The pen cuts corners a little, swings out after them and never moves at an even speed. How
/// fast it goes decides how much ink it leaves.
struct Pen {
  struct Dot {
    var place: Vector
    /// Half the width of the line here.
    var radius: Double
    /// Seconds after touching down.
    var time: Double
  }

  /// How tightly the hand holds the pen. Higher follows the path more closely.
  var grip = 95.0
  /// How far a tired hand strays, in points.
  var unrest = 0.55

  private static let tick = 1.0 / 480
  private typealias Ink = DesignTokens.Ink

  /// Draws along `path` and returns what the pen left behind, timed at 900 points a second.
  func draw(_ path: [Vector], _ dice: inout Dice) -> [Dot] {
    let route = Route(path)
    guard route.length > 0.5 else {
      let spot = path.first ?? .zero
      let radius = Ink.maximumWidth / 2
      return [
        Dot(place: spot, radius: radius, time: 0),
        Dot(place: spot + Vector(0.5, 0), radius: radius, time: 0.02),
      ]
    }
    let (sway, press) = (Tremor(&dice), Tremor(&dice))
    var (place, velocity) = (route.start, Vector.zero)
    var (hand, time) = (0.0, 0.0)
    var dots = [(place: place, speed: 0.0)]
    // The spring reacts faster on short strokes, or it would never catch up.
    let grip = grip + 9000 / max(60, route.length)
    while time < 60 {
      let left = route.length - hand
      // Off the mark quickly, slower in bends, braking before the end.
      let start = min(1, 0.35 + time * 14)
      let end = min(1, 0.3 + left / 55)
      let bend = 1 / (1 + 16 * route.curvature(at: hand))
      hand = min(route.length, hand + Ink.drawingSpeed * 1.15 * start * end * bend * Self.tick)
      let aim =
        route.point(at: hand)
        + route.direction(at: hand).across * (unrest * sway(hand / 48))
      // A little under critical damping: a hand overshoots slightly.
      velocity += ((aim - place) * (grip * grip) - velocity * (1.72 * grip)) * Self.tick
      place += velocity * Self.tick
      time += Self.tick
      dots.append((place, velocity.length))
      if left <= 0, (place - route.end).length < 0.3, velocity.length < 60 { break }
    }
    return Self.inked(dots, press: press)
  }

  /// Turns speed into width and sets the pace.
  private static func inked(
    _ raw: [(place: Vector, speed: Double)], press: Tremor
  ) -> [Dot] {
    var dots: [Dot] = []
    var (travelled, since) = (0.0, 0.0)
    var last = raw[0].place
    var width = Ink.maximumWidth
    let top = max(1, raw.map(\.speed).max() ?? 1)
    for (index, dot) in raw.enumerated() {
      let step = (dot.place - last).length
      travelled += step
      since += step
      last = dot.place
      let slow = 1 - min(1, dot.speed / top)
      let wanted =
        Ink.minimumWidth + 0.35 + (Ink.maximumWidth - Ink.minimumWidth)
        * (slow * slow * 0.9 + slow * 0.3)
        + 0.3 * press(travelled / 70)
      // Ink spreads and dries: the width follows the speed with a delay.
      width += (min(max(wanted, Ink.minimumWidth), Ink.maximumWidth) - width) * 0.06
      if index == 0 || since >= 1.8 || index == raw.count - 1 {
        dots.append(Dot(place: dot.place, radius: width / 2, time: Double(index) * tick))
        since = 0
      }
    }
    // The pace is 900 points a second overall, whatever the simulation needed.
    let total = travelled / Ink.drawingSpeed
    let scale = total / max(dots[dots.count - 1].time, tick)
    for index in dots.indices { dots[index].time *= scale }
    return dots
  }
}

/// A path that can be asked for any distance along it.
struct Route {
  private var points: [Vector]
  private var marks: [Double]

  init(_ path: [Vector]) {
    points = []
    marks = []
    for point in path {
      if let last = points.last {
        let step = (point - last).length
        guard step > 1e-6 else { continue }
        marks.append(marks[marks.count - 1] + step)
      } else {
        marks.append(0)
      }
      points.append(point)
    }
  }

  var length: Double { marks.last ?? 0 }
  var start: Vector { points.first ?? .zero }
  var end: Vector { points.last ?? .zero }

  private func segment(at distance: Double) -> Int {
    var (low, high) = (0, points.count - 2)
    while low < high {
      let middle = (low + high + 1) / 2
      if marks[middle] <= distance { low = middle } else { high = middle - 1 }
    }
    return low
  }

  func point(at distance: Double) -> Vector {
    guard points.count > 1 else { return start }
    let index = segment(at: min(max(distance, 0), length))
    let t = (min(max(distance, 0), length) - marks[index]) / (marks[index + 1] - marks[index])
    return points[index] + (points[index + 1] - points[index]) * t
  }

  func direction(at distance: Double) -> Vector {
    (point(at: distance + 1.5) - point(at: distance - 1.5)).direction
  }

  /// One over the radius of the bend ahead.
  func curvature(at distance: Double) -> Double {
    let reach = min(9, length / 4)
    guard reach > 0.1 else { return 0 }
    let (a, b) = (direction(at: distance), direction(at: distance + reach))
    return abs(atan2(a.x * b.y - a.y * b.x, simd_dot(a, b))) / reach
  }
}

/// A smooth line that passes through every one of the points.
func smooth(_ points: [Vector]) -> [Vector] {
  guard points.count > 2 else { return points }
  func tangent(_ index: Int) -> Vector {
    if index == 0 { return points[1] - points[0] }
    if index == points.count - 1 { return points[index] - points[index - 1] }
    let (before, after) = (points[index] - points[index - 1], points[index + 1] - points[index])
    let (l, r) = (max(before.length, 1e-6), max(after.length, 1e-6))
    // Weighted by the other side's length, so uneven points don't make loops.
    return (before / l * r + after / r * l) / (l + r)
  }
  var result = [points[0]]
  for index in 0..<(points.count - 1) {
    let (a, b) = (points[index], points[index + 1])
    let span = (b - a).length
    guard span > 1e-6 else { continue }
    let (out, back) = (tangent(index).direction, tangent(index + 1).direction)
    // The pull a circle would have that turns this much between the two points.
    let turn = acos(min(1, max(-1, simd_dot(out, back))))
    let pull = span / pow(cos(min(turn, 2.6) / 4), 2)
    let (m0, m1) = (out * pull, back * pull)
    let count = max(6, Int(span / 2.5))
    for step in 1...count {
      let t = Double(step) / Double(count)
      let (t2, t3) = (t * t, t * t * t)
      let start = a * (2 * t3 - 3 * t2 + 1) + m0 * (t3 - 2 * t2 + t)
      let end = b * (3 * t2 - 2 * t3) + m1 * (t3 - t2)
      result.append(start + end)
    }
  }
  return result
}
