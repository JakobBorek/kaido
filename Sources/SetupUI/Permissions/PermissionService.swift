import AVFoundation
import AppKit
import ApplicationServices
import CoreGraphics
import Synchronization
import WingsuitCore

/// The macOS permissions as they really are. Reading them never shows anything.
///
/// Screen Recording is special: a running process keeps the answer it got at launch. Whether the user
/// has flipped the switch since then is only visible to a new process, so `PermissionProbe` starts one.
public final class PermissionService: PermissionChecking {
  /// What the service asks the system. Tests replace all of it, so no test ever asks for real.
  struct System: Sendable {
    var screenRecordingIsActive: @Sendable () -> Bool = { CGPreflightScreenCaptureAccess() }
    /// Asked in a new process. Nil when that isn't possible.
    var screenRecordingInNewProcess: @Sendable () async -> Bool? = { await PermissionProbe.ask() }
    var accessibilityIsActive: @Sendable () -> Bool = { AXIsProcessTrusted() }
    var microphone: @Sendable () -> PermissionStatus = {
      switch AVCaptureDevice.authorizationStatus(for: .audio) {
      case .authorized: .granted
      case .notDetermined: .notDetermined
      default: .denied
      }
    }
    var askForScreenRecording: @Sendable () -> Void = { _ = CGRequestScreenCaptureAccess() }
    var askForAccessibility: @Sendable () -> Void = {
      // The value of `kAXTrustedCheckOptionPrompt`, which Swift 6 can't read safely.
      let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
      _ = AXIsProcessTrustedWithOptions(options)
    }
    var askForMicrophone: @Sendable () async -> Bool = {
      await AVCaptureDevice.requestAccess(for: .audio)
    }
    var open: @Sendable (URL) async -> Void = { url in
      _ = await MainActor.run { NSWorkspace.shared.open(url) }
    }
    var relaunch: @Sendable () async -> Void = { await Relauncher.relaunch() }
  }

  private struct Known {
    /// Asked in this process or before, so macOS won't show its question again.
    var asked: Set<PermissionKind> = []
    /// Granted, but not in effect before a relaunch.
    var screenRecordingIsWaiting = false
  }

  static let interval = Duration.seconds(1)

  private let system: System
  private let interval: Duration
  private let memory: Memory
  private let known: Mutex<Known>

  /// Remembers which questions were already shown, across launches: macOS shows each one only once.
  struct Memory: Sendable {
    var load: @Sendable () -> Set<PermissionKind>
    var save: @Sendable (Set<PermissionKind>) -> Void

    static let userDefaults = Memory(
      load: {
        Set(
          (UserDefaults.standard.stringArray(forKey: key) ?? [])
            .compactMap(PermissionKind.init(rawValue:)))
      },
      save: { UserDefaults.standard.set($0.map(\.rawValue).sorted(), forKey: key) })
    private static let key = "askedPermissions"
  }

  public convenience init() {
    self.init(system: System(), memory: .userDefaults, interval: Self.interval)
  }

  init(system: System, memory: Memory, interval: Duration) {
    self.system = system
    self.memory = memory
    self.interval = interval
    known = Mutex(Known(asked: memory.load()))
  }

  public func status(of kind: PermissionKind) -> PermissionStatus {
    let known = known.withLock { $0 }
    switch kind {
    case .microphone: return system.microphone()
    case .accessibility:
      if system.accessibilityIsActive() { return .granted }
    case .screenRecording:
      if system.screenRecordingIsActive() { return .granted }
      if known.screenRecordingIsWaiting { return .needsRelaunch }
    }
    return known.asked.contains(kind) ? .denied : .notDetermined
  }

  public func request(_ kind: PermissionKind) async -> PermissionStatus {
    let before = status(of: kind)
    guard before == .notDetermined || before == .denied else { return before }
    switch kind {
    case .screenRecording: system.askForScreenRecording()
    case .accessibility: system.askForAccessibility()
    case .microphone: if before == .notDetermined { _ = await system.askForMicrophone() }
    }
    let asked = known.withLock {
      $0.asked.insert(kind)
      return $0.asked
    }
    memory.save(asked)
    return status(of: kind)
  }

  public func openSettings(for kind: PermissionKind) async {
    if let page = Self.settingsPage(for: kind) { await system.open(page) }
  }

  /// The exact page of System Settings.
  static func settingsPage(for kind: PermissionKind) -> URL? {
    let anchor =
      switch kind {
      case .screenRecording: "Privacy_ScreenCapture"
      case .accessibility: "Privacy_Accessibility"
      case .microphone: "Privacy_Microphone"
      }
    return URL(
      string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(anchor)")
  }

  public func changes() -> AsyncStream<(PermissionKind, PermissionStatus)> {
    AsyncStream { continuation in
      let last = Dictionary(
        uniqueKeysWithValues: PermissionKind.allCases.map { ($0, status(of: $0)) })
      let watcher = Task { [weak self, interval] in
        var last = last
        while !Task.isCancelled {
          guard let service = self else { break }
          await service.lookForScreenRecording()
          for kind in PermissionKind.allCases {
            let status = service.status(of: kind)
            guard last[kind] != status else { continue }
            last[kind] = status
            continuation.yield((kind, status))
          }
          try? await Task.sleep(for: interval)
        }
        continuation.finish()
      }
      continuation.onTermination = { _ in watcher.cancel() }
    }
  }

  /// Starts a process only while the answer can matter: after asking, and until it's yes.
  private func lookForScreenRecording() async {
    let isUndecided = known.withLock {
      $0.asked.contains(.screenRecording) && !$0.screenRecordingIsWaiting
    }
    guard isUndecided, !system.screenRecordingIsActive() else { return }
    guard await system.screenRecordingInNewProcess() == true else { return }
    known.withLock { $0.screenRecordingIsWaiting = true }
  }

  public func relaunch() async { await system.relaunch() }
}

/// Asks about Screen Recording in a new process of Wingsuit's own program.
///
/// The app's `main.swift` has to call `PermissionProbe.answerIfAsked()` before anything else.
public enum PermissionProbe {
  static let argument = "--screen-recording-status"
  private static let yes = "granted"

  /// Answers and ends the process if it was started as a probe. Otherwise does nothing.
  public static func answerIfAsked(_ arguments: [String] = CommandLine.arguments) {
    guard arguments.dropFirst().first == argument else { return }
    FileHandle.standardOutput.write(
      Data((CGPreflightScreenCaptureAccess() ? yes : "missing").utf8))
    exit(0)
  }

  /// Nil when there was no answer within `limit`.
  static func ask(
    _ program: URL? = Bundle.main.executableURL, limit: Duration = .seconds(3)
  ) async -> Bool? {
    guard let program else { return nil }
    let process = Process()
    process.executableURL = program
    process.arguments = [argument]
    let output = Pipe()
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    process.standardInput = FileHandle.nullDevice
    let ended = AsyncStream<Void> { continuation in
      process.terminationHandler = { _ in continuation.finish() }
    }
    do { try process.run() } catch { return nil }
    let timer = Task {
      try await Task.sleep(for: limit)
      process.terminate()
    }
    defer { timer.cancel() }
    await withTaskCancellationHandler {
      for await _ in ended {}
    } onCancel: {
      process.terminate()
    }
    guard !process.isRunning, process.terminationReason == .exit, process.terminationStatus == 0
    else { return nil }
    let answer = try? output.fileHandleForReading.readToEnd()
    return answer.map { String(decoding: $0, as: UTF8.self) == yes }
  }
}

/// Quits Wingsuit and opens it again.
enum Relauncher {
  /// Waits for the old process to end, because a second one would refuse to start beside it. Gives up
  /// after 30 seconds, in case quitting was cancelled.
  static let script = """
    tries=0
    while /bin/kill -0 "$1" 2>/dev/null; do
      tries=$((tries + 1))
      [ "$tries" -gt 300 ] && exit 1
      /bin/sleep 0.1
    done
    exec "$3" "$2"
    """

  static func process(
    waitingFor pid: Int32, app: URL, opener: String = "/usr/bin/open"
  ) -> Process {
    let process = Process()
    process.executableURL = URL(filePath: "/bin/sh")
    process.arguments = ["-c", script, "wingsuit-relaunch", String(pid), app.path, opener]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    return process
  }

  @MainActor static func relaunch() {
    let app = Bundle.main.bundleURL
    // Running from a build folder there's no app to open again. Quitting would just lose the window.
    guard app.pathExtension == "app" else {
      Log.interface.notice("Not running from an app, so it can't restart itself")
      return
    }
    do {
      try process(waitingFor: ProcessInfo.processInfo.processIdentifier, app: app).run()
      NSApp.terminate(nil)
    } catch {
      Log.interface.error("Couldn't restart: \(error.localizedDescription, privacy: .public)")
    }
  }
}
