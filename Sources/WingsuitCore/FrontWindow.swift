import AppKit

extension NSWindow {
  /// The app is opening itself to bring a window forward. That isn't the user asking for the bar, which
  /// would also switch on the microphone.
  @MainActor public private(set) static var isReopeningApp = false

  /// Shows a window the user has to see: on the first screen, the one with the menu bar, in front of
  /// whatever else is open there.
  ///
  /// macOS may refuse to make an app active when the user didn't click on it, and then an ordinary
  /// window opens behind all others. So this doesn't depend on it.
  @MainActor
  public func showInFront(centered: Bool = false) {
    // Not on the desktop where it was opened last, and also next to an app in full screen.
    if !collectionBehavior.contains(.canJoinAllSpaces) {
      collectionBehavior.insert(.moveToActiveSpace)
    }
    collectionBehavior.insert(.fullScreenAuxiliary)
    if let area = NSScreen.screens.first?.visibleFrame,
      centered || !area.intersects(frame.insetBy(dx: 40, dy: 40))
    {
      setFrameOrigin(Self.origin(for: frame.size, in: area))
    }
    NSApp.activate()
    makeKeyAndOrderFront(nil)
    orderFrontRegardless()
    // Someone who works in a full-screen app sees none of this: ordinary windows open on another
    // desktop. Opening the app the way the Dock does brings them there.
    guard NSApp.activationPolicy() == .regular, Bundle.main.bundleURL.pathExtension == "app" else {
      return
    }
    Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(250))
      guard let self, self.isVisible, !NSApp.isActive || !self.isOnActiveSpace else { return }
      let settings = NSWorkspace.OpenConfiguration()
      settings.activates = true
      settings.createsNewApplicationInstance = false
      Self.isReopeningApp = true
      _ = try? await NSWorkspace.shared.openApplication(
        at: Bundle.main.bundleURL, configuration: settings)
      // The event can arrive a little after the call returns.
      try? await Task.sleep(for: .milliseconds(500))
      Self.isReopeningApp = false
    }
  }

  /// A little above the middle, like the system's own. A window that's too big keeps its title bar.
  static func origin(for size: CGSize, in area: CGRect) -> CGPoint {
    CGPoint(
      x: max(area.minX, (area.midX - size.width / 2).rounded()),
      y: min(
        (area.midY - size.height / 2 + (area.height - size.height) / 8).rounded(),
        area.maxY - size.height))
  }
}
