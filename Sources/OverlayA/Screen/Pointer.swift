import AppKit
import WingsuitCore

/// Where the user's own pointer is. Watching it needs no permission and costs nothing while it rests.
@MainActor
protocol PointerWatching: AnyObject {
  var location: ScreenPoint? { get }
  /// Calls back on every move until it's set to nil.
  var onMove: ((ScreenPoint) -> Void)? { get set }
}

@MainActor
final class SystemPointer: PointerWatching {
  private var monitors: [Any] = []

  var onMove: ((ScreenPoint) -> Void)? {
    didSet {
      if onMove != nil, monitors.isEmpty { start() }
      if onMove == nil { stop() }
    }
  }

  var location: ScreenPoint? {
    guard let height = NSScreen.screens.first?.frame.height else { return nil }
    let point = NSEvent.mouseLocation
    return ScreenPoint(x: point.x, y: height - point.y)
  }

  private func start() {
    let moves: NSEvent.EventTypeMask = [
      .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
    ]
    // The global monitor sees moves over other apps, the local one those over Wingsuit itself.
    let global = NSEvent.addGlobalMonitorForEvents(matching: moves) { [weak self] _ in
      MainActor.assumeIsolated { self?.moved() }
    }
    let local = NSEvent.addLocalMonitorForEvents(matching: moves) { [weak self] event in
      MainActor.assumeIsolated { self?.moved() }
      return event
    }
    monitors = [global, local].compactMap(\.self)
  }

  private func stop() {
    for monitor in monitors { NSEvent.removeMonitor(monitor) }
    monitors = []
  }

  private func moved() {
    if let location { onMove?(location) }
  }

  isolated deinit { stop() }
}
