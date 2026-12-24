import AppKit
import SwiftUI
import Testing
import WingsuitCore

@testable import ShellUI

private let runsLive = ProcessInfo.processInfo.environment["WINGSUIT_LIVE_TESTS"] == "1"
private let runsTimings = ProcessInfo.processInfo.environment["WINGSUIT_TIMING_TESTS"] == "1"

/// Tests that put the real bar on the real screen for a moment.
@MainActor
@Suite(.serialized, .enabled(if: runsLive, "Set WINGSUIT_LIVE_TESTS=1 to show windows."))
struct BarLiveTests {
  private let state = ShellState()
  private let controller: BarPanelController

  init() {
    NSApplication.shared.setActivationPolicy(.accessory)
    controller = BarPanelController(state: state, actions: ShellActions())
  }

  private func windowNumber(_ x: CGFloat, _ y: CGFloat) -> Int {
    NSWindow.windowNumber(at: CGPoint(x: x, y: y), belowWindowWithWindowNumber: 0)
  }

  @Test func clicksNextToTheBarReachTheAppBelow() async throws {
    state.tasks = [
      TaskSnapshot(title: "A", request: "A", state: .acting, statusLine: "Opening Safari")
    ]
    let below = NSWindow(
      contentRect: NSScreen.main?.visibleFrame ?? .zero, styleMask: .borderless,
      backing: .buffered, defer: false)
    below.isReleasedWhenClosed = false
    below.level = .floating
    below.backgroundColor = .windowBackgroundColor
    below.orderFrontRegardless()
    defer { below.close() }
    controller.show()
    try await Task.sleep(for: .milliseconds(700))
    let screen = try #require(controller.activeScreen())
    let middle = BarPlacement.midX(of: .topCenter, on: screen)
    let top = screen.barTop
    #expect(windowNumber(middle, top - 28) == controller.panel.windowNumber, "the pill")
    #expect(windowNumber(middle, top - 56 - 6 - 8) == controller.panel.windowNumber, "the status")
    for distance in [2.0, 10, 30, 60] {
      #expect(windowNumber(middle - 280 - distance, top - 28) == below.windowNumber)
      #expect(windowNumber(middle - 200, top - 56 - distance) == below.windowNumber, "the shadow")
    }
    #expect(windowNumber(middle, top - 400) == below.windowNumber, "room for cards")

    // The agent clicks something right under the pill: the bar moves out of the way and returns.
    let height = NSScreen.screens[0].frame.height
    let target = CGPoint(x: middle, y: top - 28)
    controller.detourPause = .milliseconds(300)
    let start = MonotonicTime.now()
    await controller.stepAside(for: ScreenPoint(x: target.x, y: height - target.y))
    print("step aside: \(MonotonicTime.now().milliseconds(since: start)) ms")
    #expect(windowNumber(target.x, target.y) == below.windowNumber)
    #expect(state.corner == .topCenter, "the user's corner stays")
    try await Task.sleep(for: .milliseconds(1500))
    #expect(windowNumber(target.x, target.y) == controller.panel.windowNumber)
    let before = controller.panel.frame
    await controller.stepAside(for: ScreenPoint(x: middle, y: height - top + 400))
    #expect(controller.panel.frame == before, "nothing in the way, nothing moves")
    controller.hide()
    try await Task.sleep(for: .milliseconds(500))
    #expect(!controller.panel.isVisible)
  }

  @Test func theKeyboardGoesToTheFieldAndBack() async throws {
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    controller.show()
    try await Task.sleep(for: .milliseconds(300))
    #expect(!controller.panel.isKeyWindow, "showing the bar takes nothing")
    controller.focusField()
    try await Task.sleep(for: .milliseconds(200))
    #expect(controller.panel.isKeyWindow)
    #expect(NSWorkspace.shared.frontmostApplication?.processIdentifier == front, "still in front")
    controller.model.endTyping()
    #expect(controller.panel.isVisible)
    try await Task.sleep(for: .milliseconds(200))
    #expect(!controller.panel.isKeyWindow && !NSApp.isActive)
    #expect(controller.panel.isVisible && controller.panel.alphaValue == 1, "it never left")
    controller.hide()
  }

  @Test func typingModeOpensReadyToType() async throws {
    state.inputMode = .typing
    state.draft = "half a thought"
    controller.show()
    try await Task.sleep(for: .milliseconds(200))
    #expect(controller.model.isTyping && controller.panel.isKeyWindow)
    controller.hide()
    try await Task.sleep(for: .milliseconds(400))
    #expect(!controller.panel.isKeyWindow && state.draft == "half a thought")
    // Voice mode doesn't.
    state.inputMode = .voice
    controller.show()
    try await Task.sleep(for: .milliseconds(200))
    #expect(!controller.panel.isKeyWindow)
    // ⌘D while the bar is open.
    state.inputMode = .typing
    try await Task.sleep(for: .milliseconds(200))
    #expect(controller.model.isTyping)
    state.inputMode = .voice
    try await Task.sleep(for: .milliseconds(200))
    #expect(!controller.model.isTyping)
    controller.hide()
  }

  @Test func theAgentGetsTheKeyboardBackFromAnEmptyField() async throws {
    controller.emptyFieldPatience = .milliseconds(250)
    controller.show()
    controller.focusField()
    var task = TaskSnapshot(title: "A", request: "A", state: .acting)
    state.tasks = [task]
    try await Task.sleep(for: .milliseconds(700))
    #expect(!controller.model.isTyping)
    // With text in it, the field keeps the keyboard.
    task.state = .paused(.userTookOver)
    state.tasks = [task]
    state.draft = "and then"
    controller.focusField()
    try await Task.sleep(for: .milliseconds(100))
    task.state = .acting
    state.tasks = [task]
    try await Task.sleep(for: .milliseconds(700))
    #expect(controller.model.isTyping)
    controller.hide()
  }

  @Test func showingAndHidingQuicklyEndsInTheRightState() async throws {
    for _ in 0..<12 {
      controller.toggle()
      try await Task.sleep(for: .milliseconds(Int.random(in: 0...60)))
    }
    controller.show()
    try await Task.sleep(for: .milliseconds(600))
    #expect(controller.panel.isVisible && controller.panel.alphaValue == 1 && state.isVisible)
    controller.hide()
    controller.hide()
    try await Task.sleep(for: .milliseconds(600))
    #expect(!controller.panel.isVisible && !state.isVisible)
  }
}

/// Real timings. Run them in a release build on a quiet machine.
@MainActor
@Suite(.serialized, .enabled(if: runsTimings, "Set WINGSUIT_TIMING_TESTS=1 for real timings."))
struct BarTimingTests {
  @Test func showIsFast() async throws {
    NSApplication.shared.setActivationPolicy(.accessory)
    let state = ShellState()
    state.isListening = true
    let controller = BarPanelController(state: state, actions: ShellActions())
    let start = MonotonicTime.now()
    controller.prepare()
    print("prepare: \(ms(start)) ms")
    try await Task.sleep(for: .milliseconds(500))
    var calls: [Double] = []
    var frames: [Double] = []
    for _ in 0..<30 {
      let time = MonotonicTime.now()
      controller.show()
      calls.append(MonotonicTime.now().milliseconds(since: time))
      frames.append(await FirstFrame(window: controller.panel).milliseconds(since: time))
      try await Task.sleep(for: .milliseconds(120))
      controller.hide()
      try await Task.sleep(for: .milliseconds(350))
    }
    print("show() on the main thread: p50 \(p(calls, 50)) p95 \(p(calls, 95)) ms")
    print("show() to first frame on the display: p50 \(p(frames, 50)) p95 \(p(frames, 95)) ms")
    #expect(p(frames, 50) < 50)
  }

  @Test func idleCostsNothing() async throws {
    NSApplication.shared.setActivationPolicy(.accessory)
    let state = ShellState()
    let controller = BarPanelController(state: state, actions: ShellActions())
    func cost(_ name: String, _ seconds: Double = 4) async throws -> Double {
      try await Task.sleep(for: .milliseconds(900))
      let before = cpuSeconds()
      try await Task.sleep(for: .seconds(seconds))
      let share = (cpuSeconds() - before) / seconds * 100
      print("CPU \(name): \(String(format: "%.2f", share)) %")
      return share
    }
    controller.prepare()
    let hidden = try await cost("hidden")
    controller.show()
    let idle = try await cost("visible, idle")
    state.isListening = true
    state.micLevel = 0.5
    let listening = try await cost("listening")
    state.tasks = [TaskSnapshot(title: "A", request: "A", state: .acting)]
    let acting = try await cost("acting")
    controller.hide()
    let again = try await cost("hidden while acting")
    #expect(hidden < 1 && idle < 1 && again < 1, "\(hidden) \(idle) \(again)")
    #expect(listening < 25 && acting < 25)
  }

  private func ms(_ start: MonotonicTime) -> String {
    String(format: "%.1f", MonotonicTime.now().milliseconds(since: start))
  }

  private func p(_ values: [Double], _ percentile: Int) -> Double {
    let sorted = values.sorted()
    let value = sorted[min(sorted.count * percentile / 100, sorted.count - 1)]
    return (value * 10).rounded() / 10
  }

  private func cpuSeconds() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1e6 }
    return seconds(usage.ru_utime) + seconds(usage.ru_stime)
  }
}

/// When the first frame with the window in it reaches the display.
@MainActor
private final class FirstFrame: NSObject {
  private let window: NSWindow
  private var link: CADisplayLink?
  private var continuation: CheckedContinuation<MonotonicTime, Never>?
  private var ticks = 0

  init(window: NSWindow) { self.window = window }

  func milliseconds(since start: MonotonicTime) async -> Double {
    let shown = await withCheckedContinuation { continuation in
      self.continuation = continuation
      let link = window.displayLink(target: self, selector: #selector(tick(_:)))
      link.add(to: .main, forMode: .common)
      self.link = link
    }
    return shown.milliseconds(since: start)
  }

  /// The link only runs once the window is on a display. What was committed before a tick is shown at
  /// that tick's target time.
  @objc private func tick(_ link: CADisplayLink) {
    ticks += 1
    guard ticks == 1 else { return }
    link.invalidate()
    let time = MonotonicTime(nanoseconds: UInt64(link.targetTimestamp * 1e9))
    continuation?.resume(returning: time)
    continuation = nil
  }
}
