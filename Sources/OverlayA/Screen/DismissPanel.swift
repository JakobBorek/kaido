import AppKit
import SwiftUI
import WingsuitCore

/// The tiny window with a mark's X. The overlay lets every click through; only this takes one.
final class DismissPanel: NSPanel {
  static let disc: CGFloat = 20
  static let side = CGFloat(DesignTokens.Size.hitTarget)
  private let button: DismissButton
  private(set) var isOffered = false

  init(label: String, options: DisplayOptions, action: @escaping @MainActor () -> Void) {
    button = DismissButton(label: label, options: options, action: action)
    super.init(
      contentRect: CGRect(x: 0, y: 0, width: Self.side, height: Self.side),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    OverlayWindow.prepare(
      self, level: NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1))
    // Said explicitly, so the see-through corners of the window count as part of the button.
    ignoresMouseEvents = false
    acceptsMouseMovedEvents = true
    contentView = button
    alphaValue = 0
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    frameRect
  }

  func offer(at frame: CGRect, isVisible: Bool) {
    guard !isOffered || self.frame != frame else { return }
    setFrame(frame, display: false)
    if !isOffered {
      isOffered = true
      if isVisible { orderFrontRegardless() }
    }
    fade(to: 1)
  }

  func withdraw() {
    guard isOffered else { return }
    isOffered = false
    fade(to: 0) { [weak self] in
      if let self, !self.isOffered { self.orderOut(nil) }
    }
  }

  private func fade(to alpha: CGFloat, then finish: (@MainActor @Sendable () -> Void)? = nil) {
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.15
      animator().alphaValue = alpha
    } completionHandler: {
      MainActor.assumeIsolated { finish?() }
    }
  }
}

/// A round button that works with the first click, whatever app is in front.
final class DismissButton: NSView {
  private let label: String
  private let options: DisplayOptions
  private let action: @MainActor () -> Void
  private let face: NSHostingView<DismissFace>
  private var isPressed = false {
    didSet { face.rootView.isPressed = isPressed }
  }

  init(label: String, options: DisplayOptions, action: @escaping @MainActor () -> Void) {
    self.label = label
    self.options = options
    self.action = action
    face = NSHostingView(rootView: DismissFace(options: options))
    super.init(frame: CGRect(x: 0, y: 0, width: DismissPanel.side, height: DismissPanel.side))
    face.sizingOptions = []
    face.frame = bounds
    addSubview(face)
    toolTip = label
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityLabel(label)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("Not used: the overlay is built in code") }

  override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func accessibilityChildren() -> [Any]? { nil }

  override func accessibilityPerformPress() -> Bool {
    action()
    return true
  }

  override func mouseDown(with event: NSEvent) {
    // Only the user removes marks this way. The agent has a tool for it.
    if event.cgEvent.map(SyntheticEvent.isSynthetic) ?? false { return }
    isPressed = true
  }

  override func mouseDragged(with event: NSEvent) {
    guard isPressed || bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
    isPressed = bounds.contains(convert(event.locationInWindow, from: nil))
  }

  override func mouseUp(with event: NSEvent) {
    guard isPressed else { return }
    isPressed = false
    action()
  }
}
