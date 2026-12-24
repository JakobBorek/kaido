import AppKit
import QuartzCore
import SwiftUI
import WingsuitCore

/// The panel's position and opacity on springs. One step per display frame, and it stops by itself.
///
/// It moves the window, not its content: fading a layer above glass would cut the glass off from
/// what's behind it.
struct PanelSpring: Equatable {
  typealias Value = AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>>

  static let movement = Spring(
    response: DesignTokens.Motion.springResponse, dampingRatio: DesignTokens.Motion.springDamping)
  /// The fade is quicker than the drop: the bar should be readable at once.
  static let fade = Spring(response: 0.16, dampingRatio: 1)

  private(set) var origin: CGPoint
  private(set) var alpha: CGFloat
  var targetOrigin: CGPoint
  var targetAlpha: CGFloat
  private var velocity = AnimatablePair<CGFloat, CGFloat>.zero
  private var alphaVelocity: CGFloat = 0

  init(origin: CGPoint = .zero, alpha: CGFloat = 1) {
    self.origin = origin
    self.alpha = alpha
    targetOrigin = origin
    targetAlpha = alpha
  }

  mutating func jump(to origin: CGPoint) {
    self.origin = origin
    targetOrigin = origin
    velocity = .zero
  }

  mutating func setAlpha(_ value: CGFloat) {
    alpha = value
    alphaVelocity = 0
  }

  mutating func push(_ speed: CGPoint) { velocity = AnimatablePair(speed.x, speed.y) }

  mutating func step(_ time: TimeInterval) {
    var position = AnimatablePair(origin.x, origin.y)
    Self.movement.update(
      value: &position, velocity: &velocity,
      target: AnimatablePair(targetOrigin.x, targetOrigin.y), deltaTime: time)
    origin = CGPoint(x: position.first, y: position.second)
    Self.fade.update(
      value: &alpha, velocity: &alphaVelocity, target: targetAlpha, deltaTime: time)
    alpha = min(max(alpha, 0), 1)
    if isSettled {
      jump(to: targetOrigin)
      setAlpha(targetAlpha)
    }
  }

  var isSettled: Bool {
    abs(origin.x - targetOrigin.x) < 0.25 && abs(origin.y - targetOrigin.y) < 0.25
      && abs(velocity.first) < 8 && abs(velocity.second) < 8 && abs(alpha - targetAlpha) < 0.01
  }
}

@MainActor
final class PanelMotion: NSObject {
  private weak var panel: NSPanel?
  private var spring = PanelSpring()
  private var link: CADisplayLink?
  private var lastTick: CFTimeInterval = 0
  private var completion: (() -> Void)?

  var isRunning: Bool { link != nil }

  init(panel: NSPanel) {
    self.panel = panel
  }

  /// Drops in from just above `origin`. Already faintly visible in the first frame.
  func appear(at origin: CGPoint, reduceMotion: Bool) {
    guard let panel else { return }
    if !panel.isVisible {
      spring.jump(
        to: CGPoint(x: origin.x, y: origin.y + (reduceMotion ? 0 : BarMetrics.drop)))
      spring.setAlpha(0.25)
    }
    spring.targetOrigin = origin
    if reduceMotion { spring.jump(to: origin) }
    spring.targetAlpha = 1
    run(then: nil)
  }

  func disappear(reduceMotion: Bool, then completion: @escaping () -> Void) {
    if !reduceMotion {
      spring.targetOrigin = CGPoint(
        x: spring.targetOrigin.x, y: spring.targetOrigin.y + BarMetrics.drop)
    }
    spring.targetAlpha = 0
    run(then: completion)
  }

  /// Springs to `origin`, carrying on at `speed`. With Reduce Motion it cross-fades there instead.
  func glide(to origin: CGPoint, from start: CGPoint, speed: CGPoint = .zero, reduceMotion: Bool) {
    if reduceMotion {
      spring.jump(to: origin)
      spring.setAlpha(0)
    } else {
      spring.jump(to: start)
      spring.push(speed)
      spring.targetOrigin = origin
    }
    spring.targetAlpha = 1
    run(then: nil)
  }

  /// Puts the panel somewhere without animation.
  func place(at origin: CGPoint) {
    stop()
    spring.jump(to: origin)
    apply()
  }

  func stop() {
    link?.invalidate()
    link = nil
    completion = nil
  }

  private func run(then completion: (() -> Void)?) {
    self.completion = completion
    apply()
    guard link == nil, let panel else { return }
    let link = panel.displayLink(target: self, selector: #selector(tick(_:)))
    link.add(to: .main, forMode: .common)
    lastTick = CACurrentMediaTime()
    self.link = link
  }

  @objc private func tick(_ link: CADisplayLink) {
    let now = link.targetTimestamp
    // After a hitch, go on from here and don't leap.
    spring.step(min(max(now - lastTick, 0), 1 / 30))
    lastTick = now
    apply()
    if spring.isSettled {
      let done = completion
      stop()
      done?()
    }
  }

  private func apply() {
    guard let panel else { return }
    if panel.frame.origin != spring.origin { panel.setFrameOrigin(spring.origin) }
    if panel.alphaValue != spring.alpha { panel.alphaValue = spring.alpha }
  }
}
