import AppKit
import QuartzCore
import WingsuitCore

/// The pulsing amber frame around what a review is about.
@MainActor
final class ReviewOutline {
  let root = CALayer()
  private let glow = CAShapeLayer()
  private let line = CAShapeLayer()

  init(around target: CGRect, options: DisplayOptions, scale: CGFloat) {
    let rect = target.widened(toAtLeast: 16).insetBy(dx: -6, dy: -6)
    let radius = min(DesignTokens.Radius.control + 2, min(rect.width, rect.height) / 2)
    let box = CGRect(
      x: -rect.width / 2, y: -rect.height / 2, width: rect.width, height: rect.height)
    let path = CGPath(
      roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)
    let amber = DesignTokens.Palette.reviewAmber
    let width = options.increaseContrast ? 5.0 : 3.5
    MarkLayer.still {
      root.position = CGPoint(x: rect.midX, y: rect.midY)
      let edge = CAShapeLayer()
      edge.strokeColor = InkStyle.nearBlack.opacity(options.increaseContrast ? 1 : 0.4).cgColor
      edge.lineWidth = width + (options.increaseContrast ? 2 : 1.2)
      glow.strokeColor = amber.opacity(0.4).cgColor
      glow.lineWidth = 12
      line.strokeColor = amber.cgColor
      line.lineWidth = width
      for layer in [glow, edge, line] {
        layer.path = path
        layer.fillColor = nil
        layer.contentsScale = scale
        root.addSublayer(layer)
      }
    }
    pulse(box.size, options)
  }

  private func pulse(_ size: CGSize, _ options: DisplayOptions) {
    let enter = CABasicAnimation(keyPath: "opacity")
    enter.fromValue = 0
    enter.duration = 0.18
    root.add(enter, forKey: "enter")
    // The frame itself stays put, so it always says exactly which control is meant.
    guard !options.reduceMotion else { return }
    let arrive = CASpringAnimation(
      perceptualDuration: DesignTokens.Motion.springResponse, bounce: 0.15)
    arrive.keyPath = "transform.scale"
    arrive.fromValue = 1 + min(0.35, 26 / max(size.width, size.height, 1))
    arrive.toValue = 1
    root.add(arrive, forKey: "arrive")
    let breathe = CABasicAnimation(keyPath: "lineWidth")
    breathe.fromValue = 5
    breathe.toValue = 19
    let fade = CABasicAnimation(keyPath: "opacity")
    fade.fromValue = 1
    fade.toValue = 0.3
    let group = CAAnimationGroup()
    group.animations = [breathe, fade]
    group.duration = 0.75
    group.autoreverses = true
    group.repeatCount = .infinity
    group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    glow.add(group, forKey: "pulse")
  }

  func leave() {
    let fade = CABasicAnimation(keyPath: "opacity")
    fade.fromValue = root.presentation()?.opacity ?? 1
    fade.duration = 0.18
    fade.delegate = AnimationEnd { [root] in root.removeFromSuperlayer() }
    MarkLayer.still { root.opacity = 0 }
    root.add(fade, forKey: "leave")
  }
}
