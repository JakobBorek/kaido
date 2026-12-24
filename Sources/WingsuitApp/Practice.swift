import AppKit
import WingsuitCore

/// Whether the user has approved a practice message with their own hand and seen exactly that happen.
/// Until then the approval card is unproven on this Mac, and Wingsuit controls nothing.
enum PracticeProof {
  private static let key = "approvalWorksOnThisMac"
  static var isGiven: Bool { UserDefaults.standard.bool(forKey: key) }
  static func give() { UserDefaults.standard.set(true, forKey: key) }
}

/// Runs this app's practice mode in a process of its own, so nothing real is connected to it.
@MainActor
final class Practice {
  nonisolated static let flag = "--practice"
  /// Not 0 or 1, so an ordinary exit never counts as proof.
  nonisolated static let proven: Int32 = 73

  static let invitation =
    "Watch \(AppIdentity.name) work in a practice window. When it asks, click Approve yourself. Nothing real is sent."
  /// The bar would be in the way of the practice window's own.
  var onStart: () -> Void = {}
  var onProven: () -> Void = {}
  private var running: Task<Bool, Never>?
  private var isAsking = false

  /// True once the user has approved. Joins a practice that already runs.
  func run() async -> Bool {
    if let running { return await running.value }
    onStart()
    let task = Task { await Self.launch() }
    running = task
    let isProven = await task.value
    running = nil
    if isProven {
      PracticeProof.give()
      onProven()
    }
    return isProven
  }

  /// For a user whose setup is complete except for this.
  func offer() {
    guard !isAsking, running == nil else { return }
    isAsking = true
    let alert = NSAlert()
    alert.messageText = "One practice before the first real task"
    alert.informativeText = Self.invitation
    alert.addButton(withTitle: "Start")
    alert.addButton(withTitle: "Later")
    alert.layout()
    alert.window.showInFront(centered: true)
    let answer = alert.runModal()
    isAsking = false
    if answer == .alertFirstButtonReturn { Task { _ = await run() } }
  }

  private static func launch() async -> Bool {
    guard let executable = Bundle.main.executableURL else { return false }
    let home = FileManager.default.temporaryDirectory.appending(path: "wingsuit-practice-\(UUID())")
    defer { try? FileManager.default.removeItem(at: home) }
    let process = Process()
    process.executableURL = executable
    process.arguments = [flag]
    var environment = ProcessInfo.processInfo.environment
    environment["WINGSUIT_HOME"] = home.path
    process.environment = environment
    return await withCheckedContinuation { continuation in
      process.terminationHandler = {
        continuation.resume(
          returning: $0.terminationReason == .exit && $0.terminationStatus == proven)
      }
      do { try process.run() } catch { continuation.resume(returning: false) }
    }
  }
}
