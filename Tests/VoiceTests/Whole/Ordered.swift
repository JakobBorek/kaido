import Agent
import Foundation
import InstantLayer
import SpeculationA
import WingsuitCore
import WingsuitMocks

@testable import Voice

/// What became of a sentence in the engine, at the speed it was spoken, with a model that answers as quickly as the real one.
struct Ordered: Sendable {
  var heard: Heard
  /// Tasks that did something or asked the model, with the words the model had for them before it did the first thing.
  var tasks: [Task] = []
  /// When the first action came, in seconds after the last word. Negative: before the end of the sentence.
  var firstAction: Double?
  var firstRequest: Double?

  struct Task: Sendable {
    var id: TaskID
    var requests: [(after: Double, words: [String])] = []
    var actions: [Double] = []
    /// Apps it opened. That may happen while they're still speaking: it does no harm.
    var openings: [Double] = []
  }

  private enum Note: Sendable {
    case request(TaskID, [String])
    case action(TaskID)
    case opening(TaskID)
  }

  static func give(_ heard: Heard) async -> Ordered {
    let notes = Locked<[(at: MonotonicTime, note: Note)]>([])
    let provider = MockProvider { request in
      let words = request.conversation.items.flatMap { item -> [String] in
        guard case .user(let turn) = item else { return [] }
        return turn.content.compactMap { if case .instruction(let text) = $0 { text } else { nil } }
      }
      notes.update { $0.append((.now(), .request(request.taskID, words))) }
      return request.turn > 2
        ? MockTurn(actions: [.taskDone(summary: "Done")], firstDelay: .milliseconds(700))
        : MockTurn(actions: [.axPress("e1")], firstDelay: .milliseconds(1200))
    }
    let apps = MockAppCatalog([
      "Safari", "Mail", "Notes", "Calendar", "Spotify", "Music", "Chrome", "Photos", "Numbers",
    ])
    var parts = AgentDependencies.mock(provider: provider)
    parts.apps = apps
    parts.instant = InstantCommands(
      catalog: apps, actuator: parts.actuator, moves: MockDirectMoves(), clearDrawings: {})
    parts.speculation = GrammarSpeculator(apps: apps.apps.value)
    let began = Locked<MonotonicTime?>(nil)
    let replay = Replay(heard: heard, began: began)
    let voice = VoiceController(
      settings: parts.settings, source: Stillness(), echo: nil, parakeet: replay, system: replay)
    parts.voice = voice
    let news = parts.events.subscribe()
    let listener = _Concurrency.Task {
      for await event in news {
        if Spoken.setting("LOUD") == "1", let start = began.value {
          print(
            "TRACE" + String(format: "%+7.2f ", (.now() - start).seconds - heard.spoken.end)
              + "\(event)".prefix(230))
        }
        if case .actionStarted(let id, let record) = event {
          let isOpening = record.toolName == "instant" && record.summary.hasPrefix("Opening")
          notes.update { $0.append((.now(), isOpening ? .opening(id) : .action(id))) }
        }
      }
    }
    defer { listener.cancel() }
    let engine = AgentEngine(dependencies: parts)
    try? await voice.startListening()
    let last = heard.events.last?.after ?? 0
    try? await _Concurrency.Task.sleep(for: .seconds(max(last, heard.spoken.end) + 5))
    await voice.stopListening()
    guard let start = began.value else { return Ordered(heard: heard) }
    var result = Ordered(heard: heard)
    withExtendedLifetime(engine) {
      for (at, note) in notes.value {
        let after = (at - start).seconds - heard.spoken.end
        let id =
          switch note {
          case .request(let id, _), .action(let id), .opening(let id): id
          }
        if !result.tasks.contains(where: { $0.id == id }) { result.tasks.append(Task(id: id)) }
        let index = result.tasks.firstIndex { $0.id == id }!
        switch note {
        case .request(_, let words):
          result.tasks[index].requests.append((after, words))
          result.firstRequest = result.firstRequest ?? after
        case .action:
          result.tasks[index].actions.append(after)
          result.firstAction = result.firstAction ?? after
        case .opening: result.tasks[index].openings.append(after)
        }
      }
    }
    return result
  }

  /// One task for the model, and it got all of it as one instruction.
  var isWhole: Bool {
    let asked = tasks.filter { !$0.requests.isEmpty }
    guard asked.count == 1, let last = asked[0].requests.last?.words.last else { return false }
    return Words.compare(heard.text, last).lost == 0
  }

  /// Something else than opening an app was done before they were through.
  var isHasty: Bool { firstAction.map { $0 < 0 } ?? false }

  static func report(_ all: [Ordered]) {
    print("name\tasked tasks\tfirst request\tfirst action\topened\twhole\tthe last instruction")
    for one in all.sorted(by: { $0.heard.spoken.name < $1.heard.spoken.name }) {
      let asked = one.tasks.filter { !$0.requests.isEmpty }
      func time(_ value: Double?) -> String { value.map { String(format: "%+.2f", $0) } ?? "-" }
      print(
        [
          one.heard.spoken.name, "\(asked.count)", time(one.firstRequest), time(one.firstAction),
          time(one.tasks.flatMap(\.openings).min()), one.isWhole ? "yes" : "NO",
          asked.map { $0.requests.last?.words.last ?? "" }.joined(separator: " + "),
        ].joined(separator: "\t"))
    }
    let long = all.filter { $0.heard.spoken.kind == .long }
    print(
      "TOTAL instructions with pauses: \(long.count(where: \.isWhole)) of \(long.count) are one task with the full text; \(long.count(where: \.isHasty)) times something was done before they were through"
    )
    let others = all.filter { $0.heard.spoken.kind != .long }
    print(
      "TOTAL other sentences: \(others.count(where: { $0.tasks.count { !$0.requests.isEmpty } <= 1 })) of \(others.count) are at most one task"
    )
  }
}

/// Says again what the recognizer said, when it said it.
private struct Replay: SpeechEngine {
  let info = SpeechEngineInfo(kind: .parakeet, displayName: "Replay", downloadMegabytes: 0)
  let heard: Heard
  let began: Locked<MonotonicTime?>
  var isInstalled: Bool { get async { true } }
  func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {}
  func unload() async {}

  func transcribe(_ audio: AsyncStream<AudioChunk>) -> AsyncThrowingStream<SpeechEvent, any Error> {
    AsyncThrowingStream { output in
      let task = Task {
        let start = MonotonicTime.now()
        began.value = start
        func moved(_ time: MonotonicTime) -> MonotonicTime {
          start + .seconds((time - heard.start).seconds)
        }
        for (after, event) in heard.events {
          // Reading the sound takes this long.
          let due = start + .seconds(after + 0.07)
          let wait = due - .now()
          if wait > .zero { try? await Task.sleep(for: wait) }
          switch event {
          case .stopOverheard: output.yield(.stopOverheard)
          case .speechStarted(let time): output.yield(.speechStarted(at: moved(time)))
          case .speechEnded(let time): output.yield(.speechEnded(at: moved(time)))
          case .transcript(var update):
            update.at = .now()
            update.speechEndedAt = update.speechEndedAt.map(moved)
            output.yield(.transcript(update))
          }
        }
        try? await Task.sleep(for: .seconds(120))
      }
      output.onTermination = { _ in task.cancel() }
    }
  }
}

/// An open microphone in an empty room.
private struct Stillness: AudioSource {
  func start() async throws -> AsyncStream<AudioChunk> {
    AsyncStream { output in
      let task = Task { try? await Task.sleep(for: .seconds(180)) }
      output.onTermination = { _ in task.cancel() }
    }
  }
  func stop() async {}
}
