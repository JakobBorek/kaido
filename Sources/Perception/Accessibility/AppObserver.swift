import AppKit
import ApplicationServices
import WingsuitCore

/// Listens to one app's accessibility notifications on a thread of its own.
///
/// `@unchecked Sendable`: `observer` and `runLoop` are written before `init` returns and only read
/// afterwards.
final class AppObserver: @unchecked Sendable {
  typealias Handler = @Sendable (_ notification: String, _ element: ElementRef) -> Void

  let pid: Int32
  private let handler: Handler
  private var observer: AXObserver?
  private var runLoop: CFRunLoop?

  private static let notifications =
    [
      kAXWindowCreatedNotification, kAXSheetCreatedNotification,
      kAXFocusedWindowChangedNotification,
      kAXMainWindowChangedNotification, kAXFocusedUIElementChangedNotification,
      kAXMenuOpenedNotification, kAXMenuClosedNotification, kAXValueChangedNotification,
      kAXTitleChangedNotification, kAXSelectedChildrenChangedNotification,
      kAXSelectedRowsChangedNotification, kAXSelectedTextChangedNotification,
      kAXLayoutChangedNotification, kAXUIElementDestroyedNotification, kAXWindowMovedNotification,
      kAXWindowResizedNotification, kAXWindowMiniaturizedNotification,
      kAXRowCountChangedNotification,
      kAXCreatedNotification,
    ] as [String]

  /// Nil when the app can't be observed.
  init?(pid: Int32, handler: @escaping Handler) {
    self.pid = pid
    self.handler = handler
    var created: AXObserver?
    guard AXObserverCreate(pid, Self.callback, &created) == .success, let created else {
      return nil
    }
    observer = created
    let app = AXUIElementCreateApplication(pid)
    let context = Unmanaged.passUnretained(self).toOpaque()
    var isListening = false
    for name in Self.notifications
    where AXObserverAddNotification(created, app, name as CFString, context) == .success {
      isListening = true
    }
    guard isListening else { return nil }

    let ready = DispatchSemaphore(value: 0)
    let thread = Thread { [self] in
      let loop = CFRunLoopGetCurrent()
      runLoop = loop
      if let observer {
        CFRunLoopAddSource(loop, AXObserverGetRunLoopSource(observer), .defaultMode)
      }
      ready.signal()
      CFRunLoopRun()
      withExtendedLifetime(self) {}
    }
    thread.name = "dev.wingsuit.ax-observer"
    thread.qualityOfService = .userInitiated
    thread.start()
    ready.wait()
  }

  func stop() {
    if let observer {
      let app = AXUIElementCreateApplication(pid)
      for name in Self.notifications {
        AXObserverRemoveNotification(observer, app, name as CFString)
      }
    }
    if let runLoop { CFRunLoopStop(runLoop) }
  }

  private static let callback: AXObserverCallback = { _, element, notification, context in
    guard let context else { return }
    Unmanaged<AppObserver>.fromOpaque(context).takeUnretainedValue()
      .handler(notification as String, ElementRef(element))
  }
}
