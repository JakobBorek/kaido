import AppKit
import SwiftUI
import Testing
import WingsuitCore
import WingsuitMocks

@testable import SetupUI

/// The real windows, laid out but never put on screen.
@MainActor
@Suite struct WindowTests {
  private func layOut(_ window: NSWindow) {
    window.contentView?.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
  }

  @Test func bothWindowsShareOneDownload() {
    let installer = MockModelInstaller()
    let windows = SetupWindows(services: makeServices(models: installer)) {
      AsyncStream { $0.finish() }
    }
    #expect(windows.onboarding.model.downloads === windows.settings.model.downloads)
    #expect(windows.settings.model.runSetup != nil)
    #expect(!windows.settings.isVisible)
    #expect(!windows.onboarding.isVisible)
  }

  @Test(arguments: SettingsPane.allCases)
  func everyPaneLaysOutAtEverySizeAndDirection(_ pane: SettingsPane) async {
    let controller = SettingsController(services: makeServices(models: MockModelInstaller()))
    controller.model.pane = pane
    for pose in [
      ViewPose(typeSize: .xSmall), ViewPose(direction: .rightToLeft),
      ViewPose(typeSize: .accessibility5, direction: .rightToLeft),
    ] {
      let window = controller.makeWindow(pose: pose)
      layOut(window)
      #expect(window.contentLayoutRect.width >= DesignTokens.Size.settingsWindow.width)
      window.close()
      await Task.yield()
    }
  }

  @Test(arguments: [
    ModelsRoute.source(.local), .source(.plan), .source(.claude),
    .source(.provider(URL(string: "https://openrouter.ai/api/v1")!)), .adding,
  ])
  func everyPageOfTheModelsLaysOut(_ route: ModelsRoute) {
    let store = InMemorySettingsStore()
    store.update {
      $0.save(
        CustomEndpoint(baseURL: URL(string: "https://openrouter.ai/api/v1")!, model: "x"),
        using: false)
    }
    let controller = SettingsController(
      services: makeServices(settings: store, models: MockModelInstaller()))
    controller.model.openSource = route
    for pose in [ViewPose(), ViewPose(typeSize: .accessibility5, direction: .rightToLeft)] {
      let window = controller.makeWindow(pose: pose)
      layOut(window)
      window.close()
    }
    controller.model.pane = .voice
    #expect(controller.model.openSource == nil, "the list is there again next time")
  }

  @Test(arguments: OnboardingStep.allCases)
  func everyStepKeepsTheWindowsSize(_ step: OnboardingStep) async {
    let store = InMemorySettingsStore()
    store.update { $0.onboardingStep = step.rawValue }
    let controller = OnboardingController(
      services: makeServices(
        settings: store, permissions: MockPermissions([.screenRecording: .denied]),
        models: MockModelInstaller())
    ) { AsyncStream { $0.finish() } }
    await controller.model.resume()
    controller.model.choose(.both)
    controller.model.visit(step)
    #expect(controller.model.step == step)
    for size in [DynamicTypeSize.large, .accessibility5] {
      let window = controller.makeWindow(pose: ViewPose(typeSize: size))
      layOut(window)
      // Long text scrolls. It never pushes the window's edges out.
      #expect(window.contentLayoutRect.width == DesignTokens.Size.onboardingWindow.width)
      #expect(window.frame.height == DesignTokens.Size.onboardingWindow.height)
      window.close()
      await Task.yield()
    }
  }

  @Test func aPosingWindowNeverTakesTheKeyboard() {
    let window = SetupWindow(
      contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.titled],
      backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    #expect(window.canBecomeKey)
    window.posesAsActive = true
    #expect(!window.canBecomeKey)
    #expect(!window.canBecomeMain)
  }

  @Test func theHelperStaysAboveSystemSettingsWithoutTakingTheKeyboard() {
    let panel = PermissionHelperPanel.makePanel(PermissionHelper(kind: .accessibility) {})
    #expect(!panel.canBecomeKey)
    #expect(panel.level == .floating)
    #expect(!panel.hidesOnDeactivate)
    #expect(panel.styleMask.contains(.nonactivatingPanel))
    #expect(panel.frame.width > 200)
  }

  @Test func shortcutsEditTheFieldWithoutAMenuBarOnAnRussianKeyboard() throws {
    let window = SetupWindow(
      contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled, .closable],
      backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
    text.string = "sk-ant-test"
    window.contentView = text
    window.makeFirstResponder(text)
    text.setSelectedRange(NSRange(location: 0, length: 0))
    // ⌘A. The key types "ф" on a Russian layout.
    let event = try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0,
        context: nil, characters: "ф", charactersIgnoringModifiers: "ф", isARepeat: false,
        keyCode: 0))
    #expect(window.performKeyEquivalent(with: event))
    #expect(text.selectedRange().length == 11)
  }

  @Test func aClosedWindowLetsGoOfItsViews() {
    let controller = SettingsController(services: makeServices())
    let window = controller.makeWindow()
    #expect(window.contentViewController != nil)
    window.close()
    #expect(window.contentViewController == nil)
  }
}

/// Counts who's listening for permission changes.
private final class CountedPermissions: PermissionChecking {
  let listeners = Locked(0)
  func status(of kind: PermissionKind) -> PermissionStatus { .granted }
  func request(_ kind: PermissionKind) async -> PermissionStatus { .granted }
  func openSettings(for kind: PermissionKind) async {}
  func relaunch() async {}
  func changes() -> AsyncStream<(PermissionKind, PermissionStatus)> {
    AsyncStream { continuation in
      listeners.update { $0 += 1 }
      continuation.onTermination = { [listeners] _ in listeners.update { $0 -= 1 } }
    }
  }
}

/// Opens real windows for a moment. They never take the keyboard.
@MainActor
@Suite(
  .serialized,
  .enabled(if: ProcessInfo.processInfo.environment["WINGSUIT_LIVE_TESTS"] == "1", "Opens windows"))
struct LiveWindowTests {
  @Test func asksForPermissionsOnlyWhileTheyAreOnScreen() async {
    let permissions = CountedPermissions()
    let controller = SettingsController(services: makeServices(permissions: permissions))
    controller.model.pane = .privacy
    let window = controller.makeWindow(pose: ViewPose())
    window.posesAsActive = true
    window.orderFrontRegardless()
    #expect(await eventually { permissions.listeners.value == 1 })
    controller.model.pane = .teach
    #expect(await eventually { permissions.listeners.value == 0 })
    controller.model.pane = .voice
    #expect(await eventually { permissions.listeners.value == 1 })
    window.close()
    #expect(await eventually { permissions.listeners.value == 0 })
  }
}
