import Agent
import AppCore
import AppKit
import FixtureKit
import Foundation
import Safety
import ScreenCaptureKit
import ShellUI
import WingsuitCore
import WingsuitMocks

/// Wingsuit at work on the practice window, for the user to watch: real bar, real task loop, real
/// approval card. The model is a stand-in that knows the practice tasks. Nothing outside the practice
/// window can be touched, and only the user's own click or Return approves anything.
@MainActor
public enum PracticeDemo {
  private static let show = ["form", "switch", "send"]

  /// Runs until the practice window is closed, or for `seconds`. True when the user approved the message
  /// with their own hand and exactly that message was sent.
  public static func run(
    watcher: any ChangeWatching, overlay: (any OverlayPresenting)? = nil, seconds: Double? = nil,
    pictures: URL? = nil,
    endsWhenProven: Bool = false
  ) async -> Bool {
    let controller = FixtureController()
    controller.show()
    guard let screen = PracticeScreen(controller) else { return false }
    screen.start()
    let isClosed = Locked(false)
    let closing = NotificationCenter.default.addObserver(
      forName: NSWindow.willCloseNotification, object: controller.practiceWindow, queue: .main
    ) { _ in isClosed.value = true }
    defer { NotificationCenter.default.removeObserver(closing) }

    let windows = MacWindows(onboarding: {}, settings: {}, chat: { _ in })
    let models = Locked<[TaskID: PracticeModel]>([:])
    var settings = WingsuitSettings()
    settings.hasCompletedOnboarding = true
    settings.voiceOnStart = false
    settings.showsDockIcon = false
    settings.actionSpeed = .deliberate
    var (parts, sheets) = PracticeRun.assemble(
      controller, screen, watcher, MockReviewer(.cancel), FixtureActuator(controller),
      MockTakeoverMonitor(), settings: settings
    ) { request in reply(to: request, models) }
    defer { NotificationCenter.default.removeObserver(sheets) }
    parts.reviews = windows.reviewPresenter
    if let overlay { parts.overlay = overlay }
    let engine = AgentEngine(dependencies: parts)
    let app = AppCoordinator(
      dependencies: parts, agent: engine, hotkeys: MockHotkeys(), learning: MockLearningTrainer(),
      windows: windows)
    let isTaskOver = Locked(false)
    let isApproved = Locked(false)
    var isProven = false
    let events = parts.events.subscribe()
    let log = Task {
      for await event in events {
        switch event {
        case .taskAdded(let task): print("Task — \(task.request)")
        case .reviewOpened(let session):
          Task { if await report(session) { isApproved.value = true } }
        case .taskChanged(let task) where task.state.isTerminal:
          if !isTaskOver.value { print("  \(task.state)") }
          isTaskOver.value = true
        default: break
        }
      }
    }
    defer { log.cancel() }
    app.start()
    app.openBar()

    let end = seconds.map { ContinuousClock.now + .seconds($0) }
    func isOver() -> Bool { isClosed.value || end.map { ContinuousClock.now >= $0 } ?? false }
    func pause(_ milliseconds: Int, until test: () -> Bool = { false }) async {
      let limit = ContinuousClock.now + .milliseconds(milliseconds)
      while !isOver(), !test(), ContinuousClock.now < limit {
        try? await Task.sleep(for: .milliseconds(20))
      }
    }
    await pause(1500)
    for (index, id) in show.enumerated() {
      guard !isOver(), let task = FixtureTask.all.first(where: { $0.id == id }) else { break }
      controller.reset(to: task.scenario)
      await pause(700)
      isTaskOver.value = false
      windows.state.draft = ""
      app.submit(task.instruction)
      if let pictures {
        await pause(id == "send" ? 9000 : 2600) { id != "send" && isTaskOver.value }
        await photograph(pictures.appending(path: "\(index + 1)-\(id).png"))
      }
      await pause(120_000) { isTaskOver.value }
      print("  Practice window — \(task.check(controller.state) ? "done as asked" : "unchanged")")
      if id == "send", isApproved.value, task.check(controller.state) { isProven = true }
      await pause(1800)
    }
    // The user may take longer than the demo waits.
    while !isProven, !isOver(), !isApproved.value, !windows.state.reviews.isEmpty {
      await pause(200)
    }
    if !isOver(), !(endsWhenProven && isProven) {
      print("Type another practice request into the bar, or close the practice window to end.")
    }
    while !isOver(), !(endsWhenProven && isProven) {
      await pause(200)
      if isApproved.value, controller.state.sent == ["Hello"] { isProven = true }
    }
    if endsWhenProven { await pause(1500) }
    await app.shutdown()
    controller.close()
    screen.stop()
    return isProven
  }

  private nonisolated static func report(_ session: ReviewSession) async -> Bool {
    print(
      "  Approval needed — \(session.request.kind.rawValue): \(session.request.targetDescription)")
    let opened = session.openedAt
    switch await session.outcome() {
    case .approved(let receipt):
      let wait = receipt.approvedAt.milliseconds(since: opened) / 1000
      print("  Approved by \(receipt.gesture.rawValue) after \(wait) s")
      return true
    case .cancelled(let reason):
      print("  Not approved — \(reason.rawValue)")
      return false
    }
  }

  private nonisolated static func reply(
    to request: ModelRequest, _ models: Locked<[TaskID: PracticeModel]>
  ) -> MockTurn {
    let model = models.update { models -> PracticeModel? in
      if let model = models[request.taskID] { return model }
      let words = request.conversation.items.compactMap { item -> String? in
        guard case .user(let turn) = item else { return nil }
        return turn.content.compactMap {
          if case .instruction(let text) = $0 { text } else { nil }
        }.first
      }.first
      guard let task = FixtureTask.all.first(where: { $0.instruction == words }) else { return nil }
      models[request.taskID] = PracticeModel(task)
      return models[request.taskID]
    }
    return model?.reply(to: request)
      ?? MockTurn(actions: [
        .say(
          text:
            "This is practice without a real model. Try “Turn on Enabled.” or “Buy one practice notebook.”"
        ),
        .taskDone(summary: "Practice only"),
      ])
  }

  /// This process's own windows and nothing else.
  private static func photograph(_ url: URL) async {
    guard
      let content = try? await SCShareableContent.excludingDesktopWindows(
        false, onScreenWindowsOnly: true),
      let display = content.displays.first
    else { return }
    let own = content.windows.filter { $0.owningApplication?.processID == getpid() }
    let configuration = SCStreamConfiguration()
    (configuration.width, configuration.height) = (display.width, display.height)
    configuration.showsCursor = false
    guard
      let image = try? await SCScreenshotManager.captureImage(
        contentFilter: SCContentFilter(display: display, including: own),
        configuration: configuration)
    else { return }
    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(
      to: url)
  }
}
