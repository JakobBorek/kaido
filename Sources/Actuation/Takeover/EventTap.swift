import CoreGraphics
import Foundation

/// A listening event tap on its own thread, so a busy main thread never delays a takeover.
///
/// `@unchecked Sendable`: the three Core Foundation references are written once, before `start`
/// returns, and invalidating a port or stopping a run loop is allowed from any thread.
final class EventTap: @unchecked Sendable {
  typealias Handler = @Sendable (CGEventType, CGEvent) -> Void

  private let handler: Handler
  private var port: CFMachPort?
  private var source: CFRunLoopSource?
  private var runLoop: CFRunLoop?

  private init(handler: @escaping Handler) {
    self.handler = handler
  }

  /// Nil when macOS doesn't allow it, which means the permission is missing.
  static func start(_ types: [CGEventType], handler: @escaping Handler) -> EventTap? {
    let tap = EventTap(handler: handler)
    let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
    let context = Unmanaged.passUnretained(tap).toOpaque()
    // Listening needs less trust than filtering. Some setups grant only Accessibility, which covers
    // the second kind; its callback passes every event on unchanged.
    let port =
      CGEvent.tapCreate(
        tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
        eventsOfInterest: mask, callback: callback, userInfo: context)
      ?? CGEvent.tapCreate(
        tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap,
        eventsOfInterest: mask, callback: callback, userInfo: context)
    guard let port, let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return nil }
    tap.port = port
    tap.source = source

    let ready = DispatchSemaphore(value: 0)
    // The thread keeps the tap alive until its run loop ends.
    let thread = Thread {
      let loop = CFRunLoopGetCurrent()
      tap.runLoop = loop
      CFRunLoopAddSource(loop, tap.source, .commonModes)
      // macOS switches a tap off when it was slow once, or during sleep. Switch it back on.
      let revive = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + 1, 1, 0, 0) {
        _ in tap.revive()
      }
      CFRunLoopAddTimer(loop, revive, .commonModes)
      tap.revive()
      ready.signal()
      CFRunLoopRun()
      withExtendedLifetime(tap) {}
    }
    thread.name = "dev.wingsuit.takeover"
    thread.qualityOfService = .userInteractive
    thread.threadPriority = 1
    thread.start()
    ready.wait()
    return tap
  }

  var isRunning: Bool {
    port.map { CFMachPortIsValid($0) && CGEvent.tapIsEnabled(tap: $0) } ?? false
  }

  private func revive() {
    guard let port, CFMachPortIsValid(port), !CGEvent.tapIsEnabled(tap: port) else { return }
    CGEvent.tapEnable(tap: port, enable: true)
  }

  func stop() {
    if let port {
      CGEvent.tapEnable(tap: port, enable: false)
      CFMachPortInvalidate(port)
    }
    if let runLoop { CFRunLoopStop(runLoop) }
  }

  private static let callback: CGEventTapCallBack = { _, type, event, context in
    guard let context else { return Unmanaged.passUnretained(event) }
    let tap = Unmanaged<EventTap>.fromOpaque(context).takeUnretainedValue()
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
      tap.revive()
    } else {
      tap.handler(type, event)
    }
    return Unmanaged.passUnretained(event)
  }
}
