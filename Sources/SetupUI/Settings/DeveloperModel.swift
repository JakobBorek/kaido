import Foundation
import Observation
import WingsuitCore

/// What goes on inside, line by line, while developer mode is on.
@MainActor
@Observable
final class DeveloperModel {
  struct Line: Identifiable, Equatable {
    var id: Int
    var time: Date
    var text: String
  }

  private(set) var lines: [Line] = []
  @ObservationIgnored private let events: AgentEventBus?
  @ObservationIgnored private var count = 0
  private static let most = 400

  init(events: AgentEventBus?, hearing: HearingTrace = .shared) {
    (self.events, self.hearing) = (events, hearing)
  }

  // MARK: What it hears

  @ObservationIgnored private let hearing: HearingTrace
  /// One for each sentence, the newest last.
  private(set) var sentences: [HearingTrace.Sentence] = []
  private(set) var tracesHearing = false

  func traceHearing(_ isOn: Bool) {
    hearing.isOn = isOn
    look()
  }

  /// Runs for as long as the pane is open.
  func followHearing() async {
    look()
    for await _ in hearing.news() { look() }
  }

  private func look() { (tracesHearing, sentences) = (hearing.isOn, hearing.sentences) }

  /// What "Copy All" puts on the clipboard.
  var hearingText: String {
    sentences.map { sentence in
      let time = sentence.date.formatted(.iso8601.time(includingFractionalSeconds: false))
      return ([time + "  " + sentence.line] + sentence.readings.map { "    " + $0 })
        .joined(separator: "\n")
    }
    .joined(separator: "\n")
  }

  /// Runs for as long as the pane is open.
  func follow() async {
    guard let events else { return }
    for await event in events.subscribe() {
      if let text = Self.describe(event) { add(text) }
    }
  }

  func add(_ text: String) {
    count += 1
    lines.append(Line(id: count, time: Date(), text: text))
    if lines.count > Self.most { lines.removeFirst(lines.count - Self.most) }
  }

  func clear() { lines = [] }

  var text: String {
    lines.map {
      "\($0.time.formatted(.iso8601.time(includingFractionalSeconds: true)))  \($0.text)"
    }
    .joined(separator: "\n")
  }

  /// One line for whoever builds on it, or nil for what isn't worth one.
  static func describe(_ event: AgentEvent) -> String? {
    switch event {
    case .taskAdded(let task): return "task     \(task.title)"
    case .turnFinished(_, let turn):
      let first = turn.firstToolCallAt.map {
        "first call after \(Int($0.milliseconds(since: turn.requestSentAt))) ms, "
      }
      return "turn \(turn.turn)   \(turn.model), \(first ?? "")\(turn.usage.input) new, "
        + "\(turn.usage.cacheRead) cached, \(turn.usage.output) out"
    case .actionFinished(_, let action):
      let time = action.finishedAt.map { " \(Int($0.milliseconds(since: action.startedAt))) ms" }
      return
        "tool     \(action.toolName) \(action.outcome.rawValue)\(time ?? ""): \(action.summary)"
    case .batchAborted: return "watcher  something unexpected, the rest of the batch was dropped"
    case .reply(_, let reply): return "says     \(reply.text)"
    case .question(_, let text): return "asks     \(text)"
    case .reviewOpened(let session): return "review   \(session.request.summary)"
    case .reviewClosed(_, let isApproved): return "review   \(isApproved ? "approved" : "declined")"
    case .paused(_, let reason): return "paused   \(reason)"
    case .resumed: return "resumed"
    case .instantCommand(_, let elapsed):
      return "instant  done without the model in \(Int(elapsed.seconds * 1000)) ms"
    case .problem(_, let text): return "problem  \(text)"
    default: return nil
    }
  }
}
