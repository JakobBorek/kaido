import AppKit
import WingsuitCore

/// The user's own pointer.
@MainActor
protocol PointerFollowing: AnyObject {
  var location: ScreenPoint? { get }
  /// Called for every move while it's set.
  var follower: ((ScreenPoint) -> Void)? { get set }
}

@MainActor
final class UserPointer: PointerFollowing {
  private var watchers: [Any] = []

  var location: ScreenPoint? {
    NSScreen.screens.first.map { main in
      ScreenPoint(x: NSEvent.mouseLocation.x, y: main.frame.height - NSEvent.mouseLocation.y)
    }
  }

  /// Pointer moves can be watched without any permission. Keys couldn't, and aren't.
  var follower: ((ScreenPoint) -> Void)? {
    didSet {
      if follower == nil {
        watchers.forEach(NSEvent.removeMonitor)
        watchers = []
      } else if watchers.isEmpty {
        let kinds: NSEvent.EventTypeMask = [
          .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
        ]
        let tell = { [weak self] in
          MainActor.assumeIsolated {
            if let self, let location = self.location { self.follower?(location) }
          }
        }
        watchers = [
          NSEvent.addGlobalMonitorForEvents(matching: kinds) { _ in tell() },
          NSEvent.addLocalMonitorForEvents(matching: kinds) { event in
            tell()
            return event
          },
        ].compactMap(\.self)
      }
    }
  }

  isolated deinit { watchers.forEach(NSEvent.removeMonitor) }
}

/// The only part of the overlay that takes clicks: a mark's X, 28 points wide.
@MainActor
final class RemoveButton {
  static let side = DesignTokens.Size.hitTarget
  let window: SheetWindow
  let button: FirstClickButton
  private(set) var isShown = false

  init(removing name: String, comfort: Comfort, action: @escaping () -> Void) {
    let box = CGRect(x: 0, y: 0, width: Self.side, height: Self.side)
    window = SheetWindow(frame: box, takesClicks: true)
    button = FirstClickButton(frame: box, action: action)
    button.setAccessibilityLabel("Remove \(name)")
    button.toolTip = "Remove \(name)"
    let disc = NSView(frame: CGRect(x: 4, y: 4, width: 20, height: 20))
    let body = NSView(frame: disc.bounds)
    let cross = NSImageView(
      image: NSImage(systemSymbolName: "xmark", accessibilityDescription: nil) ?? NSImage())
    cross.symbolConfiguration = .init(pointSize: 9, weight: .bold)
    cross.contentTintColor = .labelColor
    cross.frame = body.bounds
    body.addSubview(cross)
    disc.addSubview(Plate.sheet(body, radius: 10, tint: nil, comfort: comfort))
    let content = NSView(frame: box)
    content.addSubview(disc)
    content.addSubview(button)
    window.contentView = content
    window.alphaValue = 0
  }

  func show(at frame: CGRect, onScreen: Bool) {
    guard !isShown || window.frame != frame else { return }
    window.setFrame(frame, display: false)
    if !isShown, onScreen { window.orderFrontRegardless() }
    isShown = true
    fade(to: 1)
  }

  func hide() {
    guard isShown else { return }
    isShown = false
    // From now on clicks go to what's below, even during the fade.
    window.ignoresMouseEvents = true
    fade(to: 0)
  }

  private func fade(to alpha: CGFloat) {
    if alpha > 0 { window.ignoresMouseEvents = false }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.15
      window.animator().alphaValue = alpha
    } completionHandler: { [weak self] in
      MainActor.assumeIsolated {
        if let self, !self.isShown { self.window.orderOut(nil) }
      }
    }
  }
}

/// Reacts to the first click while another app is in front, and never to the agent's.
final class FirstClickButton: NSButton {
  private let run: () -> Void

  init(frame: CGRect, action: @escaping () -> Void) {
    run = action
    super.init(frame: frame)
    isBordered = false
    title = ""
    isTransparent = true
    target = self
    self.action = #selector(press)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("Not used: the overlay is built in code") }

  @objc private func press() { run() }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func mouseDown(with event: NSEvent) {
    if event.cgEvent.map(SyntheticEvent.isSynthetic) ?? false { return }
    super.mouseDown(with: event)
  }
}
