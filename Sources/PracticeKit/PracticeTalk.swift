import Agent
import AppCore
import AppKit
import FixtureKit
import Foundation
import ShellUI
import WingsuitCore
import WingsuitMocks

/// A conversation with the real model on the practice window: one sentence after the other, as if spoken. Shows
/// what the user would see and how long each step takes. Nothing outside the practice window can be
/// touched, and approval cards are always declined.
@MainActor
public enum PracticeTalk {
  /// Without a provider a stand-in only says that it was asked, which shows what needs no model.
  public static func run(
    _ sentences: [String], provider: (any ModelProvider)?, backup: (any ModelProvider)? = nil,
    watcher: any ChangeWatching, settings: WingsuitSettings,
    past: any TaskRemembering = NoPastTasks(),
    tools: (AgentDependencies) -> [any AgentTool]
  ) async {
    let controller = FixtureController(automated: true)
    controller.show()
    defer { controller.close() }
    guard let screen = PracticeScreen(controller) else { return print("no screen") }
    screen.start()
    defer { screen.stop() }
    controller.reset(to: .plain)
    if sentences.contains(where: { $0.contains("agent") }) { controller.showAgents() }
    let reviewer = MockReviewer(.cancel)
    var (parts, sheets) = PracticeRun.assemble(
      controller, screen, watcher, reviewer, FixtureActuator(controller), MockTakeoverMonitor(),
      settings: settings
    ) { _ in .done("I asked the model.") }
    defer { NotificationCenter.default.removeObserver(sheets) }
    if let provider { parts.provider = { $0 == .custom ? backup ?? provider : provider } }
    parts.past = past
    parts.tools = tools(parts)
    let engine = AgentEngine(dependencies: parts)
    let events = parts.events.subscribe()
    let start = Locked(MonotonicTime.now())
    let log = Task.detached {
      func note(_ text: String) {
        let seconds = MonotonicTime.now().milliseconds(since: start.value) / 1000
        print("  \(seconds.formatted(.number.precision(.fractionLength(1)))) s  \(text)")
      }
      for await event in events {
        switch event {
        case .actionFinished(_, let action):
          note(
            "\(action.toolName) \(action.outcome.rawValue): \(action.summary) \(action.detail ?? "")"
          )
        case .turnFinished(_, let turn):
          func at(_ time: MonotonicTime?) -> String {
            time.map { "\(Int($0.milliseconds(since: turn.requestSentAt)))" } ?? "–"
          }
          note(
            "turn \(turn.turn) \(turn.model): sent at \(Int(turn.requestSentAt.milliseconds(since: start.value))) ms, first word +\(at(turn.firstEventAt)), first call +\(at(turn.firstToolCallAt)), over +\(at(turn.finishedAt)); in \(turn.usage.input), cached \(turn.usage.cacheRead), out \(turn.usage.output)"
          )
        case .reply(_, let reply): note("SAYS: \(reply.text)")
        case .question(_, let text): note("ASKS: \(text)")
        case .problem(_, let text): note("PROBLEM: \(text)")
        case .reviewOpened(let session): note("CARD: \(session.request.summary)")
        case .paused(_, let reason): note("paused: \(reason)")
        default: break
        }
      }
    }
    // As when the bar opens.
    await engine.prepare()
    print(
      "ready after \(Int(MonotonicTime.now().milliseconds(since: start.value))) ms, before anything is said"
    )
    for (number, sentence) in sentences.enumerated() where Interruption(sentence) == nil {
      start.value = .now()
      print("YOU: \(sentence)")
      if let open = await engine.tasks().first(where: { !$0.state.isTerminal }),
        case .paused(.waitingForAnswer) = open.state
      {
        await engine.answer(open.id, with: sentence)
      } else {
        await engine.submit(TaskRequest(text: sentence, origin: .voice))
      }
      // "@1.5 Kaido, press Count instead" is said out loud 1.5 seconds into the sentence before it.
      if number + 1 < sentences.count, let next = Interruption(sentences[number + 1]) {
        try? await Task.sleep(for: next.wait)
        note(start, "YOU, meanwhile: \(next.words)")
        await (parts.voice as? MockVoice)?.say(next.words, wordInterval: .milliseconds(220))
      }
      let limit = ContinuousClock.now + .seconds(90)
      while ContinuousClock.now < limit {
        try? await Task.sleep(for: .milliseconds(50))
        let isBusy = await engine.tasks().contains { task in
          if case .paused(.waitingForAnswer) = task.state { return false }
          return !task.state.isTerminal
        }
        if !isBusy { break }
      }
      let state = controller.state
      let marks = parts.overlay.annotations
      for mark in marks where mark.picture != nil {
        print(
          "  PICTURE \(mark.group ?? "") \(mark.bounds): \(mark.picture!.split(separator: "\n").joined(separator: " "))"
        )
      }
      for mark in marks where mark.picture == nil {
        print("  MARK \(mark.kind.rawValue) \(mark.text ?? "") at \(mark.bounds)")
      }
      if let answers = state.agentAnswers { print("  → agent 3 was told \(answers)") }
      print(
        "  → sent \(state.sent.isEmpty ? "nothing" : "\(state.sent) to \(state.sentRecipients)"), message field “\(state.message)”, Level \(Int(state.level)), Priority \(state.priority), Enabled \(state.checked ? "on" : "off"), Count \(state.counts["count", default: 0])"
      )
    }
    await engine.stop(nil, cause: .quit)
    log.cancel()
  }

  private struct Interruption {
    var wait: Duration
    var words: String

    init?(_ sentence: String) {
      let parts = sentence.split(separator: " ", maxSplits: 1)
      guard parts.count == 2, parts[0].first == "@", let seconds = Double(parts[0].dropFirst())
      else { return nil }
      (wait, words) = (.seconds(seconds), String(parts[1]))
    }
  }

  private static func note(_ start: Locked<MonotonicTime>, _ text: String) {
    let seconds = MonotonicTime.now().milliseconds(since: start.value) / 1000
    print("  \(seconds.formatted(.number.precision(.fractionLength(1)))) s  \(text)")
  }

  /// Sends recorded speech through the real recognizer into the real bar and measures how well the box keeps
  /// up: when each word was recognized and shown, how long the interface stood still, and the load.
  public static func dictate(_ voice: any VoiceControlling, settings: WingsuitSettings) async {
    var settings = settings
    settings.hasCompletedOnboarding = true
    settings.voiceOnStart = true
    let windows = MacWindows(onboarding: {}, settings: {})
    var parts = AgentDependencies.mock(
      provider: MockProvider(respond: { _ in .done("Heard.") }), settings: settings)
    parts.voice = voice
    parts.reviews = windows.reviewPresenter
    let engine = AgentEngine(dependencies: parts)
    let app = AppCoordinator(
      dependencies: parts, agent: engine, hotkeys: MockHotkeys(), learning: MockLearningTrainer(),
      windows: windows)
    try? await voice.prepare()
    app.start()
    app.openBar()
    let start = MonotonicTime.now()
    func time() -> Int { Int(MonotonicTime.now().milliseconds(since: start)) }
    var (raw, box) = ("", "")
    var recognized: [Int] = []
    var shown: [Int] = []
    var stalls: [Int] = []
    var before = time()
    let load = processorSeconds()
    while time() < 16_000, windows.state.said == nil {
      try? await Task.sleep(for: .milliseconds(5))
      let now = time()
      if now - before > 25 { stalls.append(now - before) }
      before = now
      if let text = windows.state.transcript?.text, text != raw {
        raw = text
        let count = text.split(separator: " ").count
        while recognized.count < count { recognized.append(now) }
      }
      if windows.state.liveText != box {
        box = windows.state.liveText
        let count = box.split(separator: " ").count
        print("  \(now) ms  \(box)")
        while shown.count < count { shown.append(now) }
      }
    }
    let seconds = Double(time()) / 1000
    let lags = zip(recognized, shown).map { $1 - $0 }.sorted()
    print("  final: \(windows.state.said ?? "nothing")")
    print(
      "  shown after recognized: median \(lags.isEmpty ? 0 : lags[lags.count / 2]) ms, worst \(lags.last ?? 0) ms; interface stood still over 25 ms: \(stalls.count) times, worst \(stalls.max() ?? 0) ms; load \(Int((processorSeconds() - load) / seconds * 100)) %"
    )
    await app.shutdown()
  }

  private static func processorSeconds() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1e6 }
    return seconds(usage.ru_utime) + seconds(usage.ru_stime)
  }
}
