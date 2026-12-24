import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import WingsuitCore

/// Where events go, and what has to be known about the Mac before sending one. Tests record events
/// here instead of posting them.
protocol EventSink: Sendable {
  /// Whether macOS lets Wingsuit post events.
  var isPermitted: Bool { get }

  /// Whether a password field or an app such as Terminal has claimed the keyboard.
  var isSecureInputActive: Bool { get }

  /// Where the pointer is on screen.
  var pointerLocation: ScreenPoint? { get }

  func post(_ event: CGEvent)
}

/// Posts to the whole system, at the point where the hardware's own events come in.
struct SystemEventSink: EventSink {
  // Takes under a microsecond. `CGPreflightPostEventAccess` answers the same question in 14 ms.
  var isPermitted: Bool { AXIsProcessTrusted() }

  var isSecureInputActive: Bool { IsSecureEventInputEnabled() }

  var pointerLocation: ScreenPoint? { CGEvent(source: nil).map { ScreenPoint($0.location) } }

  func post(_ event: CGEvent) { event.post(tap: .cghidEventTap) }
}
