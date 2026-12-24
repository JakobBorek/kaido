import AppKit
import QuartzCore

/// How often a frame is needed.
enum Pace: Int, Comparable {
  /// Slow, breathing light.
  case calm = 30
  /// Pens and cursors.
  case full = 120
  static func < (a: Pace, b: Pace) -> Bool { a.rawValue < b.rawValue }
}

/// Asks for the next frame of one display, and only while there's something to draw.
@MainActor
protocol FramePumping: AnyObject {
  /// Gets the time at which the frame will be on screen.
  var onFrame: ((Double) -> Void)? { get set }
  /// Nil stops all frames.
  var pace: Pace? { get set }
  func invalidate()
}

/// Time in the seconds display links use. Waiting works without frames too: a sleeping display
/// sends none.
@MainActor
protocol Timekeeping: AnyObject {
  var now: Double { get }
  func wait(until time: Double) async
}

@MainActor
final class HostTime: Timekeeping {
  var now: Double { CACurrentMediaTime() }

  func wait(until time: Double) async {
    let left = time - now
    if left > 0 { try? await Task.sleep(for: .seconds(left), tolerance: .milliseconds(1)) }
  }
}

@MainActor
final class DisplayPump: NSObject, FramePumping {
  var onFrame: ((Double) -> Void)?
  private var link: CADisplayLink?

  init(view: NSView) {
    super.init()
    let link = view.displayLink(target: self, selector: #selector(step))
    link.isPaused = true
    link.add(to: .main, forMode: .common)
    self.link = link
  }

  var pace: Pace? {
    didSet {
      guard pace != oldValue else { return }
      if let pace {
        let top = Float(pace.rawValue)
        link?.preferredFrameRateRange = CAFrameRateRange(
          minimum: 30, maximum: max(top, 60), preferred: top)
      }
      link?.isPaused = pace == nil
    }
  }

  @objc private func step(_ link: CADisplayLink) { onFrame?(link.targetTimestamp) }

  func invalidate() {
    link?.invalidate()
    link = nil
  }
}
