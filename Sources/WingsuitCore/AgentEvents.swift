import Foundation

/// The one event feed everything listens to: interface, sounds, logs, learning, bench.
/// Publish with `send`, listen with `subscribe()`.
public typealias AgentEventBus = Broadcaster<AgentEvent>

public enum AgentEvent: Sendable {
  case taskAdded(TaskSnapshot)
  case taskChanged(TaskSnapshot)
  /// The chip goes away. The task ended a while ago.
  case taskRemoved(TaskID)
  case focusChanged(TaskID?)

  case turnStarted(TaskID, turn: Int)
  case turnFinished(TaskID, TurnReport)
  case actionStarted(TaskID, ActionRecord)
  case actionFinished(TaskID, ActionRecord)
  /// The watcher saw something unexpected and the rest of the batch was dropped.
  case batchAborted(TaskID, UnexpectedChange)

  /// An answer to show (`say`) or a finished task's summary.
  case reply(TaskID, Reply)
  case question(TaskID, String)
  case reviewOpened(ReviewSession)
  case reviewClosed(UUID, isApproved: Bool)
  /// Text on screen tried to give the agent orders.
  case injectionSuspected(TaskID, InjectionFinding)

  case paused(TaskID, PauseReason)
  case resumed(TaskID)
  case userTookOver(at: MonotonicTime)
  case userWentIdle

  case usage(UsageSnapshot)
  case budgetNotice(BudgetNotice)

  case voice(VoiceEvent)
  case speculation(SpeculationDecision)
  case instantCommand(InstantCommand, elapsed: Duration)

  /// The user wants the app gone. It's never discussed.
  case quitRequested
  /// The user wants it out of sight, but not gone.
  case hideRequested
  /// The user wants not to be listened to. What's under way goes on.
  case muteRequested
  /// They're saying it right now. The microphone looks muted at once, and is again as it was when they go on: "mute … the music".
  case muteExpected(Bool)
  /// The user wants to see a page of the app's own settings.
  case pageRequested(OwnPage)
  /// The user wants to dictate, and the text field is ready.
  case dictationRequested

  /// Something went wrong that the user should know about. One sentence in plain language.
  case problem(TaskID?, String)
}

public struct Reply: Sendable, Hashable {
  /// Markdown.
  public var text: String
  /// Where on screen it belongs, when it's about something specific.
  public var near: ScreenRect?
  /// The task is over and this is its result.
  public var isFinal: Bool

  public init(text: String, near: ScreenRect? = nil, isFinal: Bool = false) {
    self.text = text
    self.near = near
    self.isFinal = isFinal
  }
}

/// One action, for the status line, the action log and the bench. Contains no pictures.
public struct ActionRecord: Sendable, Hashable, Identifiable {
  public enum Outcome: String, Sendable, Hashable, Codable {
    case running, succeeded, failed, notExecuted, blocked
  }

  /// The tool call's ID.
  public var id: String
  public var toolName: String
  /// Plain words for the status line, e.g. `Clicking Send`. Never contains typed secrets.
  public var summary: String
  public var app: AppInfo?
  public var startedAt: MonotonicTime
  public var finishedAt: MonotonicTime?
  public var outcome: Outcome
  public var detail: String?

  public init(
    id: String, toolName: String, summary: String, app: AppInfo? = nil,
    startedAt: MonotonicTime = .now(), finishedAt: MonotonicTime? = nil,
    outcome: Outcome = .running, detail: String? = nil
  ) {
    self.id = id
    self.toolName = toolName
    self.summary = summary
    self.app = app
    self.startedAt = startedAt
    self.finishedAt = finishedAt
    self.outcome = outcome
    self.detail = detail
  }
}

/// Where one model turn's time and money went.
public struct TurnReport: Sendable, Hashable {
  public var turn: Int
  public var model: String
  public var requestSentAt: MonotonicTime
  public var firstEventAt: MonotonicTime?
  public var firstToolCallAt: MonotonicTime?
  public var firstActionPostedAt: MonotonicTime?
  public var finishedAt: MonotonicTime
  public var toolCalls: Int
  public var usage: TokenUsage
  public var costUSD: Double

  public init(
    turn: Int, model: String, requestSentAt: MonotonicTime, firstEventAt: MonotonicTime? = nil,
    firstToolCallAt: MonotonicTime? = nil, firstActionPostedAt: MonotonicTime? = nil,
    finishedAt: MonotonicTime, toolCalls: Int, usage: TokenUsage, costUSD: Double
  ) {
    self.turn = turn
    self.model = model
    self.requestSentAt = requestSentAt
    self.firstEventAt = firstEventAt
    self.firstToolCallAt = firstToolCallAt
    self.firstActionPostedAt = firstActionPostedAt
    self.finishedAt = finishedAt
    self.toolCalls = toolCalls
    self.usage = usage
    self.costUSD = costUSD
  }
}
