import AppKit
import WingsuitCore

/// Keep independent reasons for suspension. For example, waking the display does not unlock it.
@MainActor
final class MacSession {
  private var registrations: [(NotificationCenter, NSObjectProtocol)] = []

  init(coordinator: AppCoordinator) {
    let workspace = NSWorkspace.shared.notificationCenter
    let distributed = DistributedNotificationCenter.default()
    func notice(
      _ center: NotificationCenter, _ name: Notification.Name,
      _ interruption: AppCoordinator.Interruption, _ active: Bool
    ) {
      let observer = center.addObserver(forName: name, object: nil, queue: .main) {
        [weak coordinator] _ in
        MainActor.assumeIsolated { coordinator?.set(interruption, active: active) }
      }
      registrations.append((center, observer))
    }
    notice(workspace, NSWorkspace.willSleepNotification, .sleep, true)
    notice(workspace, NSWorkspace.didWakeNotification, .sleep, false)
    notice(workspace, NSWorkspace.screensDidSleepNotification, .screensAsleep, true)
    notice(workspace, NSWorkspace.screensDidWakeNotification, .screensAsleep, false)
    notice(workspace, NSWorkspace.sessionDidResignActiveNotification, .inactiveSession, true)
    notice(workspace, NSWorkspace.sessionDidBecomeActiveNotification, .inactiveSession, false)
    notice(distributed, .init("com.apple.screenIsLocked"), .screenLocked, true)
    notice(distributed, .init("com.apple.screenIsUnlocked"), .screenLocked, false)
  }

  isolated deinit {
    for (center, observer) in registrations { center.removeObserver(observer) }
  }
}

public enum MacLock {
  /// Whether the screen is locked right now.
  public static var isLocked: Bool {
    let session = CGSessionCopyCurrentDictionary() as? [String: Any]
    return session?["CGSSessionScreenIsLocked"] as? Bool ?? false
  }
}

/// One lock per user data directory. The descriptor stays open until the process exits.
public final class SingleInstance {
  private let descriptor: Int32

  public init?(directory: URL = AppPaths.home) {
    let path = directory.appending(path: ".instance").path
    let fd = open(path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { return nil }
    guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
      close(fd)
      return nil
    }
    descriptor = fd
  }

  deinit { close(descriptor) }
}
