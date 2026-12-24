import CoreGraphics
import Foundation

/// The way of the agent's cursor: critically damped springs, one after the other.
///
/// The spring is solved exactly, so a new glide can take over position and speed at any moment and
/// the cursor never jerks.
struct Glide {
  struct Leg {
    var start: CGPoint
    var velocity: CGVector
    var target: CGPoint
    var begin: Double
    var duration: Double

    var end: Double { begin + duration }
    /// Stiff enough that 99.5 % of the way is done in time. The tiny rest is spread over the glide.
    private static let settling = 7.5

    func position(at time: Double) -> CGPoint {
      let t = time - begin
      if t <= 0 { return start }
      if t >= duration { return target }
      let rest = offset(at: duration) * CGFloat(-pow(t / duration, 2))
      return target + offset(at: t) + rest
    }

    func velocity(at time: Double) -> CGVector {
      let t = time - begin
      guard t >= 0, t < duration else { return .zero }
      let omega = Self.settling / duration
      let away = start - target
      let push = velocity + away * omega
      let decay = exp(-omega * t)
      let speed = (push * (1 - omega * t) + away * -omega) * decay
      return speed + offset(at: duration) * (-2 * t / (duration * duration))
    }

    /// Distance from the target, without the correction for the rest.
    private func offset(at t: Double) -> CGVector {
      let omega = Self.settling / duration
      let away = start - target
      return (away + (velocity + away * omega) * t) * exp(-omega * t)
    }
  }

  private(set) var legs: [Leg]

  init(at point: CGPoint) {
    legs = [Leg(start: point, velocity: .zero, target: point, begin: -.infinity, duration: 0)]
  }

  var target: CGPoint { legs[legs.count - 1].target }
  var end: Double { legs[legs.count - 1].end }

  /// Where the cursor is, or was: the trail looks back.
  func position(at time: Double) -> CGPoint {
    for leg in legs.reversed() where time >= leg.begin { return leg.position(at: time) }
    return legs[0].start
  }

  mutating func turn(to point: CGPoint, at now: Double, over duration: Double) {
    let last = legs[legs.count - 1]
    let leg = Leg(
      start: position(at: now), velocity: now < last.end ? last.velocity(at: now) : .zero,
      target: point, begin: now, duration: duration)
    legs = legs.suffix(3) + [leg]
  }
}

extension CGVector {
  static func + (a: CGVector, b: CGVector) -> CGVector {
    CGVector(dx: a.dx + b.dx, dy: a.dy + b.dy)
  }
}
