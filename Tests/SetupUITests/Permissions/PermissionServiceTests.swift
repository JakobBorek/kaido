import AppKit
import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import SetupUI

/// A Mac whose switches the test flips. Nothing here touches the real permissions.
private final class FakeMac: Sendable {
  struct Switches: Sendable {
    var screenAtLaunch = false
    var screenNow = false
    var accessibility = false
    var microphone = PermissionStatus.notDetermined
    var answersMicrophone = true
  }

  let switches = Locked(Switches())
  let prompts = Locked<[PermissionKind]>([])
  let opened = Locked<[URL]>([])
  let probes = Locked(0)
  let relaunches = Locked(0)
  let remembered = Locked<Set<PermissionKind>>([])

  func service() -> PermissionService {
    let system = PermissionService.System(
      screenRecordingIsActive: { self.switches.value.screenAtLaunch },
      screenRecordingInNewProcess: {
        self.probes.update { $0 += 1 }
        return self.switches.value.screenNow
      },
      accessibilityIsActive: { self.switches.value.accessibility },
      microphone: { self.switches.value.microphone },
      askForScreenRecording: { self.prompts.update { $0.append(.screenRecording) } },
      askForAccessibility: { self.prompts.update { $0.append(.accessibility) } },
      askForMicrophone: {
        self.prompts.update { $0.append(.microphone) }
        return self.switches.update {
          $0.microphone = $0.answersMicrophone ? .granted : .denied
          return $0.answersMicrophone
        }
      },
      open: { url in self.opened.update { $0.append(url) } },
      relaunch: { self.relaunches.update { $0 += 1 } })
    return PermissionService(
      system: system,
      memory: .init(
        load: { self.remembered.value }, save: { asked in self.remembered.value = asked }),
      interval: .milliseconds(5))
  }
}

@Suite struct PermissionServiceTests {
  private let mac = FakeMac()

  @Test func readingNeverAsks() {
    let service = mac.service()
    for kind in PermissionKind.allCases { #expect(service.status(of: kind) == .notDetermined) }
    #expect(mac.prompts.value.isEmpty)
    #expect(mac.probes.value == 0)
  }

  @Test func reportsWhatIsGranted() {
    mac.switches.update {
      $0.screenAtLaunch = true
      $0.accessibility = true
      $0.microphone = .granted
    }
    let service = mac.service()
    for kind in PermissionKind.allCases { #expect(service.status(of: kind) == .granted) }
  }

  @Test func asksOnceAndThenTheSwitchIsOff() async {
    let service = mac.service()
    #expect(await service.request(.accessibility) == .denied)
    #expect(mac.prompts.value == [.accessibility])
    // Remembered across launches: macOS won't show its question again.
    #expect(mac.service().status(of: .accessibility) == .denied)
    mac.switches.update { $0.accessibility = true }
    #expect(service.status(of: .accessibility) == .granted)
    #expect(await service.request(.accessibility) == .granted)
    #expect(mac.prompts.value.count == 1)
  }

  @Test func theMicrophoneAnswersDirectly() async {
    #expect(await mac.service().request(.microphone) == .granted)
    mac.switches.update {
      $0.microphone = .notDetermined
      $0.answersMicrophone = false
    }
    let service = mac.service()
    #expect(await service.request(.microphone) == .denied)
    #expect(await service.request(.microphone) == .denied)
    #expect(mac.prompts.value.count == 2, "A refusal isn't asked about again")
  }

  @Test func noticesScreenRecordingThroughANewProcess() async {
    let service = mac.service()
    let changes = service.changes()
    _ = await service.request(.screenRecording)
    #expect(service.status(of: .screenRecording) == .denied)
    mac.switches.update { $0.screenNow = true }
    var last: PermissionStatus?
    for await (kind, status) in changes where kind == .screenRecording {
      last = status
      if status == .needsRelaunch { break }
    }
    #expect(last == .needsRelaunch)
    #expect(service.status(of: .screenRecording) == .needsRelaunch)
  }

  @Test func startsNoProcessBeforeAnybodyAsked() async throws {
    let service = mac.service()
    let listening = Task { for await _ in service.changes() {} }
    try await Task.sleep(for: .milliseconds(100))
    listening.cancel()
    #expect(mac.probes.value == 0)
  }

  @Test func looksOnlyWhileSomebodyListens() async throws {
    let service = mac.service()
    _ = await service.request(.screenRecording)
    let listening = Task { for await _ in service.changes() {} }
    while mac.probes.value < 2 { try await Task.sleep(for: .milliseconds(2)) }
    listening.cancel()
    try await Task.sleep(for: .milliseconds(50))
    let count = mac.probes.value
    try await Task.sleep(for: .milliseconds(100))
    #expect(mac.probes.value == count)
  }

  @Test func opensTheExactPages() async {
    let service = mac.service()
    for kind in PermissionKind.allCases { await service.openSettings(for: kind) }
    #expect(
      mac.opened.value.map { $0.query() } == [
        "Privacy_ScreenCapture", "Privacy_Accessibility", "Privacy_Microphone",
      ])
    #expect(mac.opened.value.allSatisfy { $0.scheme == "x-apple.systempreferences" })
  }
}

@Suite struct PermissionProbeTests {
  /// A small program in place of the app.
  private func program(_ body: String) throws -> URL {
    let file = FileManager.default.temporaryDirectory.appending(
      path: "probe-\(UUID().uuidString).sh")
    try Data("#!/bin/sh\n\(body)\n".utf8).write(to: file)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
    return file
  }

  @Test func readsTheAnswer() async throws {
    let yes = try program("[ \"$1\" = \(PermissionProbe.argument) ] && printf granted")
    let no = try program("printf missing")
    #expect(await PermissionProbe.ask(yes) == true)
    #expect(await PermissionProbe.ask(no) == false)
  }

  @Test func anAppThatDoesNotKnowTheQuestionCountsAsNoAnswer() async throws {
    #expect(await PermissionProbe.ask(try program("exit 1")) == nil)
    #expect(await PermissionProbe.ask(URL(filePath: "/nowhere")) == nil)
    #expect(await PermissionProbe.ask(nil) == nil)
  }

  @Test func givesUpOnAProgramThatHangs() async throws {
    let slow = try program("exec /bin/sleep 60")
    let start = ContinuousClock.now
    #expect(await PermissionProbe.ask(slow, limit: .milliseconds(200)) == nil)
    #expect(ContinuousClock.now - start < .seconds(30))
  }

  @Test func reopensTheAppAfterTheOldProcessEnded() async throws {
    let old = Process()
    old.executableURL = URL(filePath: "/bin/sleep")
    old.arguments = ["60"]
    try old.run()
    let mark = FileManager.default.temporaryDirectory.appending(path: "open-\(UUID().uuidString)")
    let opener = try program("printf %s \"$1\" > '\(mark.path)'")
    let app = URL(filePath: "/tmp/With space & quote's.app")
    let waiting = Relauncher.process(
      waitingFor: old.processIdentifier, app: app, opener: opener.path)
    try waiting.run()
    try await Task.sleep(for: .milliseconds(300))
    #expect(!FileManager.default.fileExists(atPath: mark.path), "It waits for the old process")
    old.terminate()
    old.waitUntilExit()
    waiting.waitUntilExit()
    #expect(try String(contentsOf: mark, encoding: .utf8) == app.path)
  }
}

@MainActor
@Suite struct DragSourceTests {
  @Test func dragsTheAppAsAFile() throws {
    let app = URL(filePath: "/Applications/Wingsuit.app")
    let view = DragSourceView(app: app)
    view.frame = NSRect(x: 0, y: 0, width: 48, height: 48)
    let written = try #require(view.draggingItem().item as? NSURL)
    #expect(written.writableTypes(for: NSPasteboard(name: .drag)).contains(.fileURL))
    #expect(written as URL == app)
    #expect(view.acceptsFirstMouse(for: nil))
    #expect(!view.mouseDownCanMoveWindow)
    #expect(view.image != nil)
  }
}
