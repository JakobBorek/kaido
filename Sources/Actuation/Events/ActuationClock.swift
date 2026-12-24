import Dispatch
import WingsuitCore

/// Wakes a waiting action. Once rung it stays rung, so nothing waits on it again.
final class Alarm: Sendable {
  private let semaphore = DispatchSemaphore(value: 0)

  func ring() { semaphore.signal() }

  /// Blocks until the deadline or the ring, whichever comes first.
  func wait(until deadline: MonotonicTime) {
    let timeout = DispatchTime(uptimeNanoseconds: deadline.nanoseconds)
    if semaphore.wait(timeout: timeout) == .success { semaphore.signal() }
  }
}

/// Time for the actuator. Tests bring one that jumps ahead instead of waiting.
protocol ActuationClock: Sendable {
  func now() -> MonotonicTime

  /// Blocks the calling thread until `deadline`, or until the alarm rings.
  func wait(until deadline: MonotonicTime, alarm: Alarm)
}

struct SystemActuationClock: ActuationClock {
  func now() -> MonotonicTime { .now() }
  func wait(until deadline: MonotonicTime, alarm: Alarm) { alarm.wait(until: deadline) }
}
