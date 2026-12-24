import Foundation
import WingsuitCore

/// How long each part of an action takes (§2.13).
///
/// Even at the fastest speed no rest is zero: an app needs to see the pointer arrive before the
/// press, and the press before the release.
struct Pacing: Sendable {
  /// From the pointer's arrival to the press.
  var settle: Duration
  /// How long a button or key stays down.
  var press: Duration
  var betweenClicks: Duration
  /// Between the repetitions of a key combination.
  var betweenChords: Duration
  /// From the modifiers going down to the key, and from the key to the modifiers going up.
  var modifierLead: Duration
  /// How long the pointer stays after a click. Apps that open a menu at the pointer need it there.
  var linger: Duration
  /// From the press to the first movement of a drag.
  var grab: Duration
  /// From the arrival of a drag to the release. Drop targets need it to notice what's coming.
  var drop: Duration
  /// The shortest and longest a drag's or a scroll's movement takes.
  var drag: ClosedRange<Duration>
  var scroll: ClosedRange<Duration>
  /// Average gap between typed characters.
  var typing: Duration
  var pauseAfterAction: Duration

  init(_ speed: ActionSpeed) {
    typing = speed.typingInterval
    pauseAfterAction = speed.pauseAfterAction
    switch speed {
    case .deliberate:
      (settle, press) = (.milliseconds(40), .milliseconds(60))
      (betweenClicks, betweenChords) = (.milliseconds(90), .milliseconds(80))
      (modifierLead, linger) = (.milliseconds(20), .milliseconds(120))
      (grab, drop) = (.milliseconds(120), .milliseconds(150))
      (drag, scroll) = (
        .milliseconds(350) ... .milliseconds(900), .milliseconds(300) ... .milliseconds(800)
      )
    case .balanced:
      (settle, press) = (.milliseconds(15), .milliseconds(30))
      (betweenClicks, betweenChords) = (.milliseconds(60), .milliseconds(30))
      (modifierLead, linger) = (.milliseconds(8), .milliseconds(45))
      (grab, drop) = (.milliseconds(60), .milliseconds(80))
      (drag, scroll) = (
        .milliseconds(180) ... .milliseconds(450), .milliseconds(140) ... .milliseconds(400)
      )
    case .fast:
      (settle, press) = (.milliseconds(6), .milliseconds(12))
      (betweenClicks, betweenChords) = (.milliseconds(30), .milliseconds(8))
      (modifierLead, linger) = (.milliseconds(2), .milliseconds(20))
      (grab, drop) = (.milliseconds(30), .milliseconds(40))
      (drag, scroll) = (
        .milliseconds(90) ... .milliseconds(200), .milliseconds(60) ... .milliseconds(180)
      )
    }
  }

  /// One movement per frame of a 120 Hz display.
  static let frame = Duration.milliseconds(8)

  /// Moving focus takes an app a moment. Text that follows a Tab too quickly would arrive before a
  /// password field can say that it is one.
  static let focusChange = Duration.milliseconds(50)

  /// Long text at the fast speed goes out in pieces, one per beat.
  static let burst = Duration.milliseconds(5)

  /// Longer distances take longer, but not in proportion, as when a person does it.
  static func duration(of distance: Double, in range: ClosedRange<Duration>) -> Duration {
    // 0 at a standstill, 1 from about 1,600 points on.
    let share = min(1, log2(1 + max(0, distance) / 50) / 5)
    return range.lowerBound + (range.upperBound - range.lowerBound) * share
  }

  /// How much of a movement is done after `time`, both from 0 to 1. Slow at both ends, like a hand.
  static func ease(_ time: Double) -> Double {
    let t = min(max(time, 0), 1)
    return t * t * t * (10 - 15 * t + 6 * t * t)
  }
}

/// Small random differences, so typing has a human rhythm. The average stays what it was.
struct Variation: Sendable {
  private var state: UInt64

  init(seed: UInt64 = .random(in: .min ... .max)) { state = seed }

  /// A factor from 0.7 to 1.3.
  mutating func next() -> Double {
    // SplitMix64: tiny, and reproducible in tests.
    state &+= 0x9E37_79B9_7F4A_7C15
    var mixed = state
    mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
    mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
    mixed ^= mixed >> 31
    return 0.7 + 0.6 * Double(mixed >> 11) / Double(1 << 53)
  }
}

/// How a key repeats while it's held. macOS repeats only real keys, so held keys repeat here.
struct KeyRepeat: Sendable {
  var delay: Duration
  var interval: Duration

  /// The user's setting, within limits: with key repeat switched off, the interval is over an hour.
  init(delay: Double, interval: Double) {
    self.delay = .milliseconds(Int((min(max(delay, 0.15), 1) * 1000).rounded()))
    self.interval = .milliseconds(Int((min(max(interval, 0.015), 0.12) * 1000).rounded()))
  }
}
