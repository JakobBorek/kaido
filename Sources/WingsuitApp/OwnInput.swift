import Actuation
import AppKit
import Synchronization
import WingsuitCore

/// Knows which clicks and keys are meant for the app itself. Those never stop a task: only a click or a key
/// somewhere else does.
@MainActor
final class OwnInput {
  nonisolated private static let hasKeyboard = Mutex(false)
  private var clicks: Any?
  private var observers: [any NSObjectProtocol] = []

  init(_ takeover: TakeoverMonitor, settings: any SettingsStoring) {
    takeover.setOwnInput { event, type in
      if type == .keyDown {
        return Self.hasKeyboard.withLock { $0 } || Self.isShortcut(event, settings.current.shortcut)
      }
      return Self.isOnOurWindow(event.location)
    }
    // The bar's panel is larger than what's drawn. This only hears clicks that other apps get, so one
    // that went through a transparent part still counts.
    clicks = NSEvent.addGlobalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    ) { [weak takeover] event in
      if let event = event.cgEvent { takeover?.clickedElsewhere(event) }
    }
    for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
      observers.append(
        NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
          let isKey = name == NSWindow.didBecomeKeyNotification
          Self.hasKeyboard.withLock { $0 = isKey }
        })
    }
  }

  nonisolated private static func isShortcut(_ event: CGEvent, _ shortcut: KeyCombo) -> Bool {
    guard event.getIntegerValueField(.keyboardEventKeycode) == Int64(shortcut.keyCode) else {
      return false
    }
    let held = event.flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift])
    return !held.isEmpty
  }

  /// Windows as large as a display are the drawing layer, which lets every click through.
  nonisolated private static func isOnOurWindow(_ point: CGPoint) -> Bool {
    let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
    guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[CFString: Any]]
    else { return false }
    var display = CGDirectDisplayID()
    var count: UInt32 = 0
    CGGetDisplaysWithPoint(point, 1, &display, &count)
    let screen = count > 0 ? CGDisplayBounds(display) : .infinite
    return list.contains { window in
      guard window[kCGWindowOwnerPID] as? Int32 == getpid(),
        let bounds = window[kCGWindowBounds] as? NSDictionary,
        let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary)
      else { return false }
      return frame.contains(point)
        && !(frame.width >= screen.width && frame.height >= screen.height)
    }
  }
}
