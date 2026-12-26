import Foundation
import Synchronization
import Testing
@_spi(Testing) import WingsuitCore
import WingsuitMocks

@testable import Agent

/// Time that runs faster than real time, so waiting 1.5 s for the user costs a test 15 ms.
struct FastClock: Sendable {
  let scale: Double
  private let start = MonotonicTime.now()

  init(scale: Double = 100) { self.scale = scale }

  func now() -> MonotonicTime {
    start + .nanoseconds(Int64(MonotonicTime.now().milliseconds(since: start) * 1e6 * scale))
  }

  var loop: LoopClock {
    LoopClock(
      now: { now() },
      sleep: { [scale] duration in try await Task.sleep(for: duration / scale) })
  }
}

/// Decides reviews on the engine's clock. Approves only through the session, like a person.
final class RigReviewer: ReviewPresenting {
  enum Answer: Sendable { case approve, cancel, ignore }
  let answer: Locked<Answer>
  let sessions = Locked<[ReviewSession]>([])

  init(_ answer: Answer) { self.answer = Locked(answer) }

  func present(_ session: ReviewSession) async -> ReviewOutcome {
    sessions.update { $0.append(session) }
    switch answer.value {
    case .cancel: session.cancel(.cancelButton)
    case .approve:
      while !session.canApprove, session.outcomeIfResolved == nil, !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(1))
      }
      try? session.approve(via: .approveButton)
    case .ignore: break
    }
    return await session.outcome()
  }
}

/// Reads whatever the test says is written there.
struct RigTextReader: NearbyTextReading {
  let words: Locked<[String]>
  func text(around point: ScreenPoint, in frame: Frame) async -> [String] { words.value }
}

/// An engine on mocks, with everything a test wants to look at or change.
final class EngineRig: Sendable {
  let clock: FastClock
  let frames = MockFrameSource()
  let watcher = MockChangeWatcher()
  let actuator = MockActuator()
  let accessibility: MockAccessibility
  let overlay = MockOverlay()
  let monitor = MockTakeoverMonitor()
  let voice = MockVoice()
  let speculation = MockSpeculation()
  let instant = MockInstantLayer()
  let apps = MockAppCatalog()
  let usage = MockUsageTracker()
  let recorder = MockEpisodeRecorder()
  let examples = MockExampleRetriever()
  let log = MockActionLog()
  let settings: InMemorySettingsStore
  let permissions = MockPermissions.allGranted()
  let displays = MockDisplayManager([.macBook, .external])
  let reviewer: RigReviewer
  let safety: MockSafety
  let nearby = Locked<[String]>([])
  let tools: [String: MockTool]
  let latency = LatencyRecorder()
  let events = AgentEventBus()
  let engine: AgentEngine

  private let received = Locked<[AgentEvent]>([])
  private let listener: Task<Void, Never>

  init(
    provider: any ModelProvider, reviews: RigReviewer.Answer = .approve,
    settings: WingsuitSettings = WingsuitSettings(), clock: FastClock = FastClock(),
    tuning: LoopTuning = .patient, snapshot: AXSnapshot = .notes,
    toolBodies: [String: @Sendable (AgentAction, ToolContext) async -> ActionResult] = [:],
    rule: @escaping @Sendable (ProposedAction, ReviewDeclaration?) -> SafetyVerdict = Rules.send,
    adjust: (inout AgentDependencies) -> Void = { _ in }
  ) {
    self.clock = clock
    var settings = settings
    settings.actionSpeed = .fast
    self.settings = InMemorySettingsStore(settings)
    accessibility = MockAccessibility(snapshot)
    reviewer = RigReviewer(reviews)
    safety = MockSafety(rule: rule)
    var tools: [String: MockTool] = [:]
    for definition in ToolCatalog.all where !LoopEnvironment.ownTools.contains(definition.name) {
      let accessibility = accessibility
      tools[definition.name] = MockTool(
        definition,
        body: toolBodies[definition.name] ?? { action, _ in
          await Self.standardTool(action, accessibility)
        })
    }
    self.tools = tools
    let encoder = MockFrameEncoder()
    var dependencies = AgentDependencies(
      settings: self.settings, events: events, provider: { _ in provider }, displays: displays,
      frames: frames, encoder: encoder,
      screenshots: MockScreenshotPrefetcher(source: frames, encoder: encoder),
      accessibility: accessibility, accessibilityActions: accessibility,
      compactor: MockAXCompactor(), watcher: watcher, actuator: actuator, takeover: monitor,
      overlay: overlay, instant: instant, apps: apps, tools: Array(tools.values), safety: safety,
      reviews: reviewer, usage: usage, log: log, permissions: permissions, voice: voice,
      speculation: speculation, sounds: MockSoundPlayer(), recorder: recorder, examples: examples)
    adjust(&dependencies)
    let now = clock.now
    let stream = events.subscribe()
    listener = Task { [received] in
      for await event in stream { received.update { $0.append(event) } }
    }
    engine = AgentEngine(
      LoopEnvironment(
        dependencies: dependencies, clock: clock.loop, tuning: tuning, latency: latency,
        textReader: RigTextReader(words: nearby),
        makeReview: { ReviewSession(request: $0, now: now) }))
  }

  deinit { listener.cancel() }

  private static func standardTool(
    _ action: AgentAction, _ accessibility: MockAccessibility
  ) async -> ActionResult {
    do {
      switch action {
      case .axPress(let id): try await accessibility.press(id)
      case .axSetValue(let id, let text): try await accessibility.setValue(id, to: text)
      default: break
      }
      return .ok
    } catch { return .failure("\(error)") }
  }

  // MARK: Doing

  @discardableResult
  func run(_ text: String, mode: TaskRequest.Mode = .automatic) async -> TaskID {
    await engine.submit(TaskRequest(text: text, origin: .typed, mode: mode, createdAt: clock.now()))
  }

  func touchMouse(at point: ScreenPoint = ScreenPoint(x: 400, y: 400)) {
    monitor.simulate(
      UserInput(kind: .mouseDown(.left, clicks: 1), location: point, at: clock.now()))
  }

  /// The user leaves the Mac alone for longer than needed.
  func letGo() { monitor.idle.value = .seconds(10) }

  // MARK: Looking

  var allEvents: [AgentEvent] { received.value }

  func state(of task: TaskID) async -> TaskState? {
    await engine.tasks().first { $0.id == task }?.state
  }

  /// Every state the task was in, without repeats.
  func states(of task: TaskID) -> [TaskState] {
    var result: [TaskState] = []
    for event in allEvents {
      if case .taskChanged(let snapshot) = event, snapshot.id == task,
        result.last != snapshot.state
      {
        result.append(snapshot.state)
      }
    }
    return result
  }

  func wait(
    _ what: String, for limit: Duration = .seconds(30),
    sourceLocation: SourceLocation = #_sourceLocation,
    until condition: @Sendable () async -> Bool
  ) async {
    let deadline = ContinuousClock.now + limit
    while ContinuousClock.now < deadline {
      if await condition() { return }
      try? await Task.sleep(for: .milliseconds(1))
    }
    Issue.record("timed out waiting for: \(what)", sourceLocation: sourceLocation)
  }

  func waitForState(
    _ what: String, of task: TaskID, sourceLocation: SourceLocation = #_sourceLocation,
    _ matches: @escaping @Sendable (TaskState) -> Bool
  ) async {
    await wait(what, sourceLocation: sourceLocation) { [self] in
      await state(of: task).map(matches) ?? false
    }
  }

  /// The newest review, once the card is open.
  func openReview(sourceLocation: SourceLocation = #_sourceLocation) async -> ReviewSession? {
    await wait("a review", sourceLocation: sourceLocation) { [reviewer] in
      reviewer.sessions.value.last?.outcomeIfResolved == nil && !reviewer.sessions.value.isEmpty
    }
    return reviewer.sessions.value.last
  }

  func waitForEvent(
    _ what: String, sourceLocation: SourceLocation = #_sourceLocation,
    _ matches: @escaping @Sendable (AgentEvent) -> Bool
  ) async {
    await wait(what, sourceLocation: sourceLocation) { [self] in allEvents.contains(where: matches)
    }
  }

  func waitForEnd(
    of task: TaskID, sourceLocation: SourceLocation = #_sourceLocation
  ) async {
    await waitForState("the end of the task", of: task, sourceLocation: sourceLocation) {
      $0.isTerminal
    }
    // Events come in order, but a moment later. With the last one here, `allEvents` has everything the task has said.
    await wait("the news of the end", sourceLocation: sourceLocation) { [received] in
      received.value.contains {
        if case .taskChanged(let snapshot) = $0 {
          snapshot.id == task && snapshot.state.isTerminal
        } else {
          false
        }
      }
    }
  }
}

extension LoopTuning {
  /// Mocks answer at once, but on a busy Mac even that takes a while. Limits on other modules' answers
  /// are far away, so only the waits that belong to the behaviour are left.
  static var patient: LoopTuning {
    var tuning = LoopTuning()
    tuning.targetLookup = .seconds(6000)
    tuning.snapshot = .seconds(6000)
    tuning.textRecognition = .seconds(6000)
    tuning.examples = .seconds(6000)
    tuning.memory = .seconds(6000)
    // A minute here is over in 0.6 seconds, which a busy Mac can take to use an approval.
    tuning.approval = .seconds(6000)
    tuning.glideSlack = .seconds(6000)
    tuning.elsewhere = .seconds(6000)
    tuning.stop = .seconds(6000)
    tuning.ownEffect = .milliseconds(900)
    return tuning
  }
}

/// Safety rules for tests, in the shape of the real ones.
enum Rules {
  static let send: @Sendable (ProposedAction, ReviewDeclaration?) -> SafetyVerdict = {
    proposal, declared in
    let title = proposal.target?.label ?? ""
    let label = title.isEmpty ? proposal.nearbyText.joined(separator: " ") : title
    guard isActivation(proposal.action), ["Send", "Delete"].contains(where: label.contains) else {
      return .allow
    }
    let kind = label.contains("Send") ? ReviewActionKind.send : .delete
    if let declared, declared.kind == kind, declared.targetDescription.contains(label) {
      return .allow
    }
    return .review(kind, summary: "\(label) in \(proposal.app?.name ?? "the app")", rule: label)
  }

  static func isActivation(_ action: AgentAction) -> Bool {
    switch action {
    case .computer(.leftClick), .computer(.doubleClick), .axPress: true
    default: false
    }
  }
}

extension AXSnapshot {
  /// A small window with harmless controls, a consequential one and a password field.
  static let notes = AXSnapshot(
    app: AppInfo(bundleID: "com.apple.Notes", name: "Notes", pid: 100), windowTitle: "Untitled",
    elements: [
      AXElement(
        id: "e1", role: "Button", label: "Save",
        frame: ScreenRect(x: 100, y: 100, width: 60, height: 24), isPressable: true),
      AXElement(
        id: "e2", role: "TextField", label: "Name", value: "",
        frame: ScreenRect(x: 100, y: 140, width: 300, height: 24), isFocused: true,
        isEditable: true),
      AXElement(
        id: "e3", role: "Button", label: "Send",
        frame: ScreenRect(x: 200, y: 200, width: 60, height: 24), isPressable: true),
      AXElement(
        id: "e4", role: "SecureTextField", label: "Password",
        frame: ScreenRect(x: 100, y: 240, width: 300, height: 24), isSecure: true,
        isEditable: true),
    ], focusedID: "e2")
}

extension AgentAction {
  /// A click on a control of `AXSnapshot.notes`, in pixels of the 756×491 mock picture.
  static func click(_ id: AXElementID, in snapshot: AXSnapshot = .notes) -> AgentAction {
    let center = snapshot[id]?.frame.center ?? ScreenPoint(x: 0, y: 0)
    return .computer(
      .leftClick(at: ImagePoint(x: center.x / 2, y: center.y / 2), modifiers: []))
  }

  static func type(_ text: String) -> AgentAction { .computer(.type(text: text)) }
  static func key(_ chord: String) -> AgentAction { .computer(.key(chord: chord, count: 1)) }
  static let done = AgentAction.taskDone(summary: "All done")
}
