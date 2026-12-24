import AppKit
import SwiftUI
import WingsuitCore

/// The floating, non-activating panel. It refuses the keyboard unless it's told to take it.
final class BarPanel: NSPanel {
  /// True only while the user types, tabs through the bar or decides about a review.
  var takesKeyboard = false
  /// A review is on screen. Its card needs Return and Esc even while nobody types.
  var showsReview = false
  /// Sees keys before the views. Returns true when it used one.
  var onMouseDown: ((NSEvent) -> Void)?
  var onKey: ((NSEvent) -> Bool)?
  var onShortcut: ((NSEvent) -> Bool)?

  init() {
    super.init(
      contentRect: CGRect(x: 0, y: 0, width: 700, height: 400),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    isFloatingPanel = true
    // Setting isFloatingPanel resets the window level.
    level = .statusBar
    hidesOnDeactivate = false
    becomesKeyOnlyIfNeeded = true
    isReleasedWhenClosed = false
    isMovable = false
    isOpaque = false
    backgroundColor = .clear
    // SwiftUI draws the shadow. `ignoresMouseEvents` must never be set, not even to false: that
    // turns off click-through for the transparent parts.
    hasShadow = false
    animationBehavior = .none
    allowsToolTipsWhenApplicationIsInactive = true
    title = AppIdentity.name
    setAccessibilityLabel(AppIdentity.name)
  }

  override var canBecomeKey: Bool { takesKeyboard || showsReview }
  override var canBecomeMain: Bool { false }

  /// AppKit would push the panel's empty upper edge back below the menu bar.
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    frameRect
  }

  override func sendEvent(_ event: NSEvent) {
    // The agent must never press the bar's buttons or type into its field.
    if Self.isWingsuitsOwn(event) { return }
    if event.type == .leftMouseDown { onMouseDown?(event) }
    if event.type == .keyDown, onKey?(event) == true { return }
    super.sendEvent(event)
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if Self.isWingsuitsOwn(event) { return true }
    if event.type == .keyDown, onShortcut?(event) == true { return true }
    return super.performKeyEquivalent(with: event)
  }

  static func isWingsuitsOwn(_ event: NSEvent) -> Bool {
    switch event.type {
    case .keyDown, .keyUp, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown,
      .rightMouseUp, .otherMouseDown, .otherMouseUp, .scrollWheel:
      event.cgEvent.map(SyntheticEvent.isSynthetic) ?? false
    default: false
    }
  }

  var draftView: DraftTextView? { contentView?.firstDescendant(of: DraftTextView.self) }
}

/// Hosts the bar. Clicks work while another app is active, and don't take the keyboard from it.
final class BarHostingView<Content: View>: NSHostingView<Content> {
  required init(rootView: Content) {
    super.init(rootView: rootView)
    sizingOptions = []
    safeAreaRegions = []
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("Not used: the bar is built in code") }

  override var needsPanelToBecomeKey: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

extension NSView {
  func firstDescendant<V: NSView>(of type: V.Type) -> V? {
    for view in subviews {
      if let match = view as? V ?? view.firstDescendant(of: type) { return match }
    }
    return nil
  }
}
