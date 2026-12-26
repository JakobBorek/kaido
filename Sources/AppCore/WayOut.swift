import AppKit
import QuartzCore

/// Whoever says "quit" wants it gone, within the second.
public enum WayOut {
  /// What can be seen goes at once, keys and buttons are let go, and the rest gets a moment. Nothing here waits for a task on the main thread: when quitting is
  /// asked for from within one, no other ever begins there again. "Quit Kaido" waited for itself like that, forever, with a frozen bar on the screen.
  @MainActor
  public static func leave(_ app: AppCoordinator, patience: Double = 0.4) {
    for window in NSApp?.windows ?? [] { window.orderOut(nil) }
    CATransaction.flush()
    let rest = app.leave()
    let done = DispatchSemaphore(value: 0)
    Task.detached(priority: .userInitiated) {
      await rest()
      done.signal()
    }
    _ = done.wait(timeout: .now() + patience)
  }

  /// Whatever hangs on the way out, the app goes without it. A thread of its own, because everything else may be what hangs.
  public static func atTheLatest(after seconds: Double) {
    let thread = Thread {
      Thread.sleep(forTimeInterval: seconds)
      _exit(0)
    }
    thread.qualityOfService = .userInteractive
    thread.start()
  }
}
