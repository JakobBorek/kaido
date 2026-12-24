import Darwin
import Foundation

/// A point in monotonic host time, in nanoseconds.
///
/// Every timestamp in Wingsuit uses this clock. It matches `mach_absolute_time`, `CGEvent`
/// timestamps and the display time ScreenCaptureKit reports, so times from capture, input and
/// speech can be compared directly. It doesn't advance while the Mac sleeps.
public struct MonotonicTime: Sendable, Hashable, Comparable, Codable {
  public var nanoseconds: UInt64

  public init(nanoseconds: UInt64) {
    self.nanoseconds = nanoseconds
  }

  /// Converts raw `mach_absolute_time` ticks, e.g. `SCStreamFrameInfo.displayTime`.
  public init(machTicks: UInt64) {
    let (numerator, denominator) = Self.timebase
    nanoseconds = machTicks * numerator / denominator
  }

  public static func now() -> MonotonicTime {
    MonotonicTime(nanoseconds: clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
  }

  /// Milliseconds from `earlier` to this time. Negative when `earlier` is later.
  public func milliseconds(since earlier: MonotonicTime) -> Double {
    if nanoseconds >= earlier.nanoseconds {
      return Double(nanoseconds - earlier.nanoseconds) / 1_000_000
    }
    return -Double(earlier.nanoseconds - nanoseconds) / 1_000_000
  }

  public static func < (lhs: MonotonicTime, rhs: MonotonicTime) -> Bool {
    lhs.nanoseconds < rhs.nanoseconds
  }

  public static func - (lhs: MonotonicTime, rhs: MonotonicTime) -> Duration {
    lhs.nanoseconds >= rhs.nanoseconds
      ? .nanoseconds(Int64(clamping: lhs.nanoseconds - rhs.nanoseconds))
      : .zero - .nanoseconds(Int64(clamping: rhs.nanoseconds - lhs.nanoseconds))
  }

  public static func + (lhs: MonotonicTime, rhs: Duration) -> MonotonicTime {
    let delta = rhs.nanosecondCount
    return MonotonicTime(
      nanoseconds: delta >= 0
        ? lhs.nanoseconds &+ UInt64(delta)
        : lhs.nanoseconds - min(lhs.nanoseconds, UInt64(-delta)))
  }

  private static let timebase: (UInt64, UInt64) = {
    var info = mach_timebase_info_data_t()
    mach_timebase_info(&info)
    return (UInt64(info.numer), UInt64(max(info.denom, 1)))
  }()
}

extension Duration {
  /// Whole nanoseconds, saturating at the limits of `Int64`.
  public var nanosecondCount: Int64 {
    let (seconds, attoseconds) = components
    let (scaled, overflow) = seconds.multipliedReportingOverflow(by: 1_000_000_000)
    if overflow { return seconds < 0 ? .min : .max }
    return scaled.addingReportingOverflow(attoseconds / 1_000_000_000).partialValue
  }

  public var milliseconds: Double { Double(nanosecondCount) / 1_000_000 }

  public var seconds: Double { Double(nanosecondCount) / 1_000_000_000 }
}
