import Foundation
import QuartzCore

/// The overlay's clock, in the seconds Core Animation counts in. Tests bring their own.
@MainActor
protocol OverlayTime: AnyObject {
  var now: Double { get }
  /// Returns early when the task is cancelled.
  func sleep(until time: Double) async
}

@MainActor
final class SystemTime: OverlayTime {
  var now: Double { CACurrentMediaTime() }

  func sleep(until time: Double) async {
    let left = time - now
    guard left > 0 else { return }
    try? await Task.sleep(for: .seconds(left), tolerance: .milliseconds(1))
  }
}
