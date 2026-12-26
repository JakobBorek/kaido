import Foundation
import WingsuitCore

/// Timers. They ring when their time is up, and one that ended while the app was closed says so when it's back.
public actor Countdowns: CountdownKeeping {
  private let file: URL
  private let ring: @Sendable (Countdown) async -> Void
  private var running: [Countdown] = []
  private var alarm: Task<Void, Never>?
  /// As long as a short timer runs, the Mac doesn't fall asleep by itself.
  private var vigil: (any NSObjectProtocol)?
  private let news = Broadcaster<[Countdown]>()

  public init(
    file: URL = AppPaths.home.appending(path: "timers.json"),
    ring: @escaping @Sendable (Countdown) async -> Void
  ) {
    (self.file, self.ring) = (file, ring)
  }

  /// Goes on with what was running when the app was closed. Whatever ended half a day ago isn't news any more.
  public func wake() {
    guard running.isEmpty, let data = try? Data(contentsOf: file),
      let old = try? JSONDecoder().decode([Countdown].self, from: data)
    else { return }
    running = old.filter { $0.endsAt.timeIntervalSinceNow > -43_200 }
    changed()
  }

  public func add(_ countdown: Countdown) {
    running.append(countdown)
    changed()
  }

  public func remove(_ id: UUID) {
    guard running.contains(where: { $0.id == id }) else { return }
    running.removeAll { $0.id == id }
    changed()
  }

  public func all() -> [Countdown] { running }
  public nonisolated func changes() -> AsyncStream<[Countdown]> { news.subscribe() }

  private func changed() {
    running.sort { $0.endsAt < $1.endsAt }
    try? FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? JSONEncoder().encode(running).write(to: file, options: .atomic)
    news.send(running)
    stayAwake()
    alarm?.cancel()
    guard let next = running.first else { return }
    alarm = Task { [weak self] in
      // In short steps: the user may set the clock, and the Mac may sleep.
      while next.endsAt.timeIntervalSinceNow > 0 {
        do {
          try await Task.sleep(for: .seconds(min(20, max(0.02, next.endsAt.timeIntervalSinceNow))))
        } catch { return }
      }
      await self?.end(next)
    }
  }

  private func end(_ one: Countdown) async {
    guard running.contains(where: { $0.id == one.id }) else { return }
    running.removeAll { $0.id == one.id }
    // The alarm this comes from is over, so the next one is set before anybody is told.
    alarm = nil
    changed()
    await ring(one)
  }

  private func stayAwake() {
    let isShort = running.contains { $0.endsAt.timeIntervalSinceNow < 3 * 3600 }
    if isShort, vigil == nil {
      vigil = ProcessInfo.processInfo.beginActivity(
        options: .idleSystemSleepDisabled, reason: "A timer is running")
    } else if !isShort, let old = vigil {
      ProcessInfo.processInfo.endActivity(old)
      vigil = nil
    }
  }
}
