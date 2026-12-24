import AppKit
import SwiftUI
import WingsuitCore

/// The agent's cursor as numbers: where it is, how fast, how visible, and what it's doing.
@MainActor
final class AgentPointer {
  struct Click {
    var place: Vector
    var time: Double
    var isLeft: Bool
  }
  struct Scroll {
    var place: Vector
    var time: Double
    var way: Vector
  }

  private struct Flight {
    var from: Vector
    var speed: Vector
    var to: Vector
    var begin: Double
    var length: Double
    var spring: Spring
  }

  private var flight: Flight?
  private(set) var target: Vector
  private var light: (from: Double, to: Double, since: Double, over: Double) = (0, 0, 0, 0)
  /// The last frames, for the trail.
  private(set) var past: [(time: Double, place: Vector)] = []
  private(set) var clicks: [Click] = []
  private(set) var scroll: Scroll?

  static let rippleTime = DesignTokens.Cursor.rippleDuration
  static let scrollTime = 0.55
  static let pressTime = 0.18
  /// The trail is six frames long, counted at 60 a second.
  static let trailTime = Double(DesignTokens.Cursor.trailFrames) / 60

  init(at place: Vector) { target = place }

  // MARK: Movement

  func place(at now: Double) -> Vector {
    guard let flight, now < flight.begin + flight.length else { return target }
    let t = now - flight.begin
    guard t > 0 else { return flight.from }
    let way = flight.to - flight.from
    let gone = Vector(
      flight.spring.value(target: way.x, initialVelocity: flight.speed.x, time: t),
      flight.spring.value(target: way.y, initialVelocity: flight.speed.y, time: t))
    // A spring never quite arrives. The last stretch closes the gap in time.
    let last = max(0, (t / flight.length - 0.7) / 0.3)
    return flight.from + gone + (way - gone) * (last * last * (3 - 2 * last))
  }

  func fly(to place: Vector, at now: Double, over length: Double) {
    let step = 0.0005
    let here = self.place(at: now)
    let speed = (here - self.place(at: now - step)) / step
    flight = Flight(
      from: here, speed: isFlying(at: now) ? speed : .zero, to: place, begin: now, length: length,
      spring: Spring(response: length * 0.86, dampingRatio: 1))
    target = place
  }

  func jump(to place: Vector) {
    flight = nil
    target = place
    past = []
  }

  func isFlying(at now: Double) -> Bool {
    flight.map { now >= $0.begin && now < $0.begin + $0.length } ?? false
  }

  /// Notes where the cursor is in this frame.
  func remember(at now: Double) {
    let here = place(at: now)
    if past.last.map({ $0.time < now }) ?? true { past.append((now, here)) }
    past.removeAll { $0.time < now - Self.trailTime }
  }

  // MARK: Light

  func shine(_ strength: Double, at now: Double, over time: Double) {
    guard strength != light.to else { return }
    light = (brightness(at: now), strength, now, time)
  }

  func brightness(at now: Double) -> Double {
    guard light.over > 0, now < light.since + light.over else { return light.to }
    let t = max(0, (now - light.since) / light.over)
    return light.from + (light.to - light.from) * (1 - (1 - t) * (1 - t))
  }

  // MARK: Actions

  func click(isLeft: Bool, count: Int, at now: Double) {
    for index in 0..<min(max(count, 1), 3) {
      clicks.append(Click(place: target, time: now + Double(index) * 0.1, isLeft: isLeft))
    }
  }

  func turnWheel(_ direction: ScrollDirection, at now: Double) {
    let way: Vector =
      switch direction {
      case .up: Vector(0, -1)
      case .down: Vector(0, 1)
      case .left: Vector(-1, 0)
      case .right: Vector(1, 0)
      }
    scroll = Scroll(place: target, time: now, way: way)
  }

  func forgetOldActions(at now: Double) {
    clicks.removeAll { now > $0.time + Self.rippleTime }
    if let scroll, now > scroll.time + Self.scrollTime { self.scroll = nil }
  }

  /// The arrow dips when it clicks.
  func size(at now: Double) -> Double {
    for click in clicks where now >= click.time && now < click.time + Self.pressTime {
      return 1 - 0.17 * sin(.pi * (now - click.time) / Self.pressTime)
    }
    return 1
  }

  func isBusy(at now: Double) -> Bool {
    isFlying(at: now) || !clicks.isEmpty || scroll != nil || now < light.since + light.over
      || (past.first.map { ($0.place - target).length > 0.5 } ?? false)
  }
}
