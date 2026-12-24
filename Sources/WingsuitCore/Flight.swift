import Foundation

/// A drawing on the move: through points on the screen in one smooth curve, nose first if it has one.
public struct Flight: Sendable, Hashable {
  /// Where the front of the drawing points as it was drawn.
  public enum Front: String, Sendable, Hashable, CaseIterable {
    case up, right, down, left
    /// Clockwise from the right, as on the screen.
    var degrees: Double {
      switch self {
      case .right: 0
      case .down: 90
      case .left: 180
      case .up: 270
      }
    }
  }

  public struct Place: Sendable, Hashable {
    public var center: ScreenPoint
    /// How far it's turned from how it was drawn.
    public var degrees: Double
  }

  /// The first is where it starts.
  public var points: [ScreenPoint]
  public var seconds: Double
  public var repeats: Bool
  /// Nil keeps it upright.
  public var front: Front?

  public init(points: [ScreenPoint], seconds: Double, repeats: Bool = false, front: Front? = nil) {
    self.points = points
    self.seconds = seconds
    self.repeats = repeats
    self.front = front
  }

  /// Evenly spread over the way, so it doesn't race through long stretches. It sets off and lands softly, unless it
  /// goes round and round.
  public func places(_ count: Int) -> [Place] {
    guard points.count > 1, count > 1 else {
      return points.prefix(1).map { Place(center: $0, degrees: 0) }
    }
    let curve = curve(steps: 40)
    var lengths = [0.0]
    for (a, b) in zip(curve, curve.dropFirst()) {
      lengths.append(lengths[lengths.count - 1] + hypot(b.x - a.x, b.y - a.y))
    }
    let whole = max(lengths[lengths.count - 1], 0.001)
    var places: [Place] = []
    var (index, last) = (0, 0.0)
    for step in 0..<count {
      let time = Double(step) / Double(count - 1)
      let way = (repeats ? time : time * time * (3 - 2 * time)) * whole
      while index < curve.count - 2, lengths[index + 1] < way { index += 1 }
      let (a, b) = (curve[index], curve[index + 1])
      let share = (way - lengths[index]) / max(lengths[index + 1] - lengths[index], 0.001)
      let center = ScreenPoint(x: a.x + (b.x - a.x) * share, y: a.y + (b.y - a.y) * share)
      var degrees = 0.0
      if let front {
        degrees = atan2(b.y - a.y, b.x - a.x) * 180 / .pi - front.degrees
        // The short way round, so it never spins by a whole turn between two pictures.
        while degrees - last > 180 { degrees -= 360 }
        while degrees - last < -180 { degrees += 360 }
        last = degrees
        // It turns into its way instead of jumping into it.
        if !repeats { degrees *= min(1, time / 0.12) }
      }
      places.append(Place(center: center, degrees: degrees))
    }
    return places
  }

  /// Catmull-Rom: a soft curve through every point.
  private func curve(steps: Int) -> [ScreenPoint] {
    var result = [points[0]]
    for index in 0..<(points.count - 1) {
      let (a, b) = (points[max(0, index - 1)], points[index])
      let (c, d) = (points[index + 1], points[min(points.count - 1, index + 2)])
      for step in 1...steps {
        let t = Double(step) / Double(steps)
        func mix(_ p: Double, _ q: Double, _ r: Double, _ s: Double) -> Double {
          0.5
            * (2 * q + (r - p) * t + (2 * p - 5 * q + 4 * r - s) * t * t
              + (3 * q - p - 3 * r + s) * t * t * t)
        }
        result.append(ScreenPoint(x: mix(a.x, b.x, c.x, d.x), y: mix(a.y, b.y, c.y, d.y)))
      }
    }
    return result
  }
}
