import Foundation
import WingsuitCore

/// Something the user said that belongs to this task.
struct UserMessage: Sendable, Hashable {
  enum Kind: Sendable, Hashable {
    case request
    /// More work, or a change of mind.
    case addition
    /// Fills in the current step. Never interrupts it (§2.6).
    case detail
    case answer
  }

  var text: String
  var kind: Kind
  /// Which instruction it is. Of several readings of the same one only the last counts. Nil for what stands alone.
  var instruction: Int?
}

/// Everything the next request has to say. It's kept until a reply has used it, so nothing the user
/// said and no result is lost to a pause, a surprise or a broken connection.
struct TurnDraft: Sendable {
  var results: [ToolResult] = []
  var messages: [UserMessage] = []
  var notes: [String] = []
  var examples: [FewShotExample] = []
  /// Changes since then are worth showing. Nil when nothing was done to the screen.
  var changesSince: MonotonicTime?
  /// When each action of the last batch went out, for labelling the pictures in between.
  var actions: [(name: String, at: MonotonicTime)] = []

  /// Whether there's a reason to ask the model anything.
  var hasWork: Bool { !results.isEmpty || !messages.isEmpty || needsReply }
  /// The last reply led nowhere and the model should go on.
  var needsReply = false

  /// What there's to say. Whoever pauses in the middle of an instruction is heard twice, once with half of it.
  var said: [UserMessage] {
    messages.enumerated().filter { index, message in
      message.instruction == nil
        || !messages[(index + 1)...].contains { $0.instruction == message.instruction }
    }.map(\.element)
  }

  mutating func note(_ text: String) {
    if !notes.contains(text) { notes.append(text) }
  }
}

/// What to do once a reply is over and its calls are answered.
enum ReplyReview: Sendable, Hashable {
  case goOn
  /// Text and no calls: that's the answer.
  case answer(String)
  /// Neither text nor calls.
  case empty
  /// The API paused a long reply and continues it when it gets it back.
  case resumeReply
  case tooLong
  case refused(String?)
  /// The output is unusable by definition.
  case malformed
  case contextFull

  init(_ turn: AssistantTurn, hasCalls: Bool) {
    switch turn.stopReason {
    case .refusal(_, let explanation): self = .refused(explanation)
    case .schemaEnforcementFailed: self = .malformed
    case .contextWindowExceeded: self = .contextFull
    case .maxTokens: self = .tooLong
    case .pauseTurn: self = hasCalls ? .goOn : .resumeReply
    case .endTurn, .toolUse, .stopSequence, .compaction, .other:
      let text = turn.text.trimmingCharacters(in: .whitespacesAndNewlines)
      self = hasCalls ? .goOn : text.isEmpty ? .empty : .answer(text)
    }
  }
}

extension AssistantTurn {
  /// Marks replies Wingsuit had to put together itself, because the original was cut off. Providers
  /// replay only the text and calls of turns that aren't their own.
  static let cutOffProviderID = "wingsuit.cut-off"

  static func cutOff(text: String, calls: [ToolCall], model: String) -> AssistantTurn {
    AssistantTurn(
      providerID: cutOffProviderID, model: model, rawContent: Data("[]".utf8), text: text,
      toolCalls: calls, stopReason: .other("interrupted"))
  }
}
