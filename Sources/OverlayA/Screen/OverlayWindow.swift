import AppKit
import QuartzCore
import WingsuitCore

/// A transparent window over one display that never takes a click or the keyboard.
final class OverlayWindow: NSPanel {
  init(frame: CGRect) {
    super.init(
      contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    Self.prepare(self, level: .screenSaver)
    ignoresMouseEvents = true
    title = "\(AppIdentity.name) Overlay"
    setAccessibilityLabel("Marks on screen")
  }

  static func prepare(_ panel: NSPanel, level: NSWindow.Level) {
    panel.collectionBehavior = [
      .canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle,
    ]
    panel.isFloatingPanel = true
    panel.level = level
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.isMovable = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.animationBehavior = .none
    panel.isExcludedFromWindowsMenu = true
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
  /// AppKit would push the window below the menu bar.
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    frameRect
  }
}

/// Holds layers whose coordinates start at the top left.
final class LayerView: NSView {
  let stage = CALayer()

  init(size: CGSize) {
    super.init(frame: CGRect(origin: .zero, size: size))
    let backing = CALayer()
    layer = backing
    wantsLayer = true
    stage.frame = bounds
    stage.isGeometryFlipped = true
    stage.actions = ["sublayers": NSNull(), "bounds": NSNull(), "position": NSNull()]
    backing.addSublayer(stage)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("Not used: the overlay is built in code") }
}

/// The window's content. Tells VoiceOver about the marks, which are only layers.
final class OverlayContentView: NSView {
  var marks: () -> [NSAccessibilityElement] = { [] }
  var onAppearanceChange: () -> Void = {}
  override var isFlipped: Bool { true }
  override func accessibilityChildren() -> [Any]? { marks() }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    onAppearanceChange()
  }

  override func isAccessibilityElement() -> Bool { false }
}

/// Everything the overlay shows on one display.
@MainActor
final class OverlayScreen {
  let window: OverlayWindow
  let content: OverlayContentView
  /// Badges, captions and pills.
  let glass: OverlayContentView
  let ink: CALayer
  let cursor: CursorLayer
  private(set) var display: DisplayInfo
  private let inkView: LayerView
  private let cursorView: LayerView

  init(_ display: DisplayInfo, mainHeight: Double, isVisible: Bool) {
    self.display = display
    let size = display.frame.cgRect.size
    window = OverlayWindow(frame: display.frame.appKitRect(mainDisplayHeight: mainHeight))
    content = OverlayContentView(frame: CGRect(origin: .zero, size: size))
    glass = OverlayContentView(frame: content.bounds)
    inkView = LayerView(size: size)
    cursorView = LayerView(size: size)
    ink = inkView.stage
    cursor = CursorLayer(scale: display.scale, refreshRate: display.refreshRate)
    cursorView.stage.addSublayer(cursor.root)
    for view in [inkView, glass, cursorView] {
      view.autoresizingMask = [.width, .height]
      content.addSubview(view)
    }
    window.contentView = content
    window.setFrame(display.frame.appKitRect(mainDisplayHeight: mainHeight), display: false)
    if isVisible { window.orderFrontRegardless() }
  }

  var isDark: Bool {
    content.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
  }

  /// Where text may go: the display without menu bar and Dock.
  var textArea: CGRect {
    let visible = display.visibleFrame.intersection(display.frame) ?? display.frame
    return CGRect(
      x: visible.minX - display.frame.minX, y: visible.minY - display.frame.minY,
      width: visible.width, height: visible.height
    ).insetBy(dx: 8, dy: 8)
  }

  func local(_ point: ScreenPoint) -> CGPoint {
    CGPoint(x: point.x - display.frame.minX, y: point.y - display.frame.minY)
  }

  func local(_ rect: ScreenRect) -> CGRect {
    rect.cgRect.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
  }

  func global(_ rect: CGRect) -> ScreenRect {
    ScreenRect(rect.offsetBy(dx: display.frame.minX, dy: display.frame.minY))
  }

  func close() {
    window.orderOut(nil)
    window.close()
  }
}
