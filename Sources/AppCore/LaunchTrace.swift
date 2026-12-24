import Darwin
import Foundation
import Synchronization
import WingsuitCore
import os

/// How long each step of the start took, counted from the moment macOS created the process.
///
/// Always on, because it costs microseconds: the steps are signposts for Instruments. With
/// `WINGSUIT_LAUNCH_TRACE=1` the app also prints them once its first window is on screen, and ends.
/// `scripts/launch.sh` does that several times and sums it up.
public enum LaunchTrace {
  private static let steps = Mutex<[(name: String, milliseconds: Double)]>([])
  private static let signposter = OSSignposter(subsystem: AppIdentity.bundleID, category: "launch")

  public static let isPrinting =
    ProcessInfo.processInfo.environment["WINGSUIT_LAUNCH_TRACE"] == "1"

  /// Notes that the start has got this far.
  public static func reached(_ step: String) {
    let time = age()
    steps.withLock { $0.append((step, time)) }
    signposter.emitEvent("launch", "\(step, privacy: .public) \(time)")
  }

  private static let isUp = Mutex(false)

  /// The first window has been handed to the window server, which shows it with its next frame.
  public static func windowIsUp() {
    let isFirst = isUp.withLock { isUp in
      defer { isUp = true }
      return !isUp
    }
    guard isFirst else { return }
    reached("first window")
    guard isPrinting else { return }
    for step in steps.withLock({ $0 }) {
      print("launch\t\(String(format: "%.1f", step.milliseconds))\t\(step.name)")
    }
    fflush(stdout)
    // Before anything else begins: a measurement must not open the microphone.
    _exit(0)
  }

  /// Milliseconds since the process was created.
  private static func age() -> Double {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    guard proc_pidinfo(getpid(), PROC_PIDTBSDINFO, 0, &info, size) == size else { return 0 }
    var now = timeval()
    gettimeofday(&now, nil)
    let seconds = Double(now.tv_sec) - Double(info.pbi_start_tvsec)
    return seconds * 1000 + (Double(now.tv_usec) - Double(info.pbi_start_tvusec)) / 1000
  }
}
