import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Learning

@Suite(.timeLimit(.minutes(1))) struct RecorderTests {
  private let folder = FileManager.default.temporaryDirectory.appending(path: "learn-\(UUID())")
  private let monitor = MockTakeoverMonitor()
  private let search = AXElement(
    id: "e1", role: "TextField", label: "Search",
    frame: ScreenRect(x: 0, y: 0, width: 200, height: 40))
  private let password = AXElement(
    id: "e2", role: "TextField", label: "Password",
    frame: ScreenRect(x: 0, y: 100, width: 200, height: 40),
    isSecure: true)

  private func reader(
    _ app: String = "WhatsApp", _ id: String = "net.whatsapp", window: String? = "Chats",
    focused: AXElementID? = "e1"
  ) -> MockAccessibility {
    MockAccessibility(
      AXSnapshot(
        app: AppInfo(bundleID: id, name: app, pid: 7), windowTitle: window,
        windowFrame: ScreenRect(x: 0, y: 0, width: 1000, height: 500),
        elements: [search, password],
        focusedID: focused))
  }

  private func recorder(_ reader: MockAccessibility) -> EpisodeRecorder {
    EpisodeRecorder(takeover: monitor, accessibility: reader, folder: folder) {
      $0.contains("hunter2")
    }
  }

  private func click(_ x: Double, _ y: Double, _ count: Int = 1, isForApp: Bool = false) {
    var input = UserInput(kind: .mouseDown(.left, clicks: count), location: ScreenPoint(x: x, y: y))
    input.isForApp = isForApp
    monitor.simulate(input)
  }

  private func type(_ text: String) {
    for letter in text {
      monitor.simulate(
        UserInput(
          kind: .keyDown(keyCode: 0, characters: String(letter), isRepeat: false),
          location: ScreenPoint(x: 0, y: 0)))
    }
  }

  private func press(_ code: UInt16, _ modifiers: KeyModifiers = [], _ characters: String? = nil) {
    monitor.simulate(
      UserInput(
        kind: .keyDown(keyCode: code, characters: characters, isRepeat: false),
        location: ScreenPoint(x: 0, y: 0),
        modifiers: modifiers))
  }

  private func steps(_ recorder: EpisodeRecorder) async throws -> [String] {
    try await Task.sleep(for: .milliseconds(80))
    guard let done = await recorder.stopDemonstration() else { return [] }
    return await recorder.examples(for: done.task, app: nil, limit: 1).first?.steps ?? []
  }

  @Test func watchesAndUsesItForTheSameTask() async throws {
    let recorder = recorder(reader())
    try await recorder.startDemonstration(of: "message Anna")
    #expect(recorder.isRecording)
    click(20, 20)
    type("Anna")
    press(36)
    press(45, .command, "n")
    press(126)
    press(126)
    await recorder.note("always pick the first chat")
    click(500, 400)
    click(500, 400, 2)
    click(5, 5, isForApp: true)
    let steps = try await steps(recorder)
    #expect(
      steps.filter { !$0.contains("explains") } == [
        "in WhatsApp", "click “Search” (TextField)", "type “Anna” into “Search” (TextField)",
        "press Return",
        "press ⌘N", "press ↑ 2 times",
        "double-click at 50 % from the left and 80 % from the top of the window",
      ])
    #expect(steps.contains("the user explains: “always pick the first chat”"))
    #expect(!recorder.isRecording)
    let similar = await recorder.examples(
      for: "please message Anna that I'm late", app: nil, limit: 2)
    #expect(similar.count == 1)
    #expect(await recorder.examples(for: "what's the weather", app: nil, limit: 2).isEmpty)
    #expect(await recorder.examples(for: "do it like I showed you", app: nil, limit: 2).count == 1)
  }

  /// The promise: whatever is secret never reaches the disk.
  @Test func nothingPrivateIsWritten() async throws {
    for (reader, isSecret) in [
      (reader(focused: "e2"), true), (reader("1Password", "com.1password.1password"), true),
      (reader("Safari", "com.apple.Safari", window: "Start — Private Browsing"), true),
      (reader("Sparkasse", "de.sparkasse.app"), true), (reader(), false),
    ] {
      let recorder = recorder(reader)
      try await recorder.startDemonstration(of: "log in")
      click(20, 20)
      type(isSecret ? "swordfish" : "hunter2")
      _ = try await steps(recorder)
    }
    let files =
      (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))
      ?? []
    let written = try files.map { try String(contentsOf: $0, encoding: .utf8) }.joined()
    #expect(!written.contains("swordfish") && !written.contains("hunter2"))
    #expect(written.contains("[private text]"))
    for file in files {
      let mode =
        try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
      #expect(mode == 0o600)
    }
  }

  @Test func deletedMeansGoneAndNothingShownIsNothingKept() async throws {
    let recorder = recorder(reader())
    try await recorder.startDemonstration(of: "nothing")
    #expect(try await steps(recorder).isEmpty)
    #expect(await recorder.episodes().isEmpty)
    try await recorder.startDemonstration(of: "")
    click(20, 20)
    try await Task.sleep(for: .milliseconds(80))
    let done = try #require(await recorder.stopDemonstration())
    #expect(done.task == "What the user showed in WhatsApp")
    try await recorder.delete([done.id])
    #expect(await recorder.episodes().isEmpty)
    #expect(await recorder.examples(for: "like I showed you", app: nil, limit: 1).isEmpty)
  }
}
