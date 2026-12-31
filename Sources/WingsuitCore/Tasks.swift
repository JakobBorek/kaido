import Foundation

public struct TaskID: Sendable, Hashable, Codable, CustomStringConvertible {
  public var uuid: UUID
  public init(_ uuid: UUID = UUID()) { self.uuid = uuid }
  public var description: String { String(uuid.uuidString.prefix(8)) }
}

/// What the user asked for.
public struct TaskRequest: Sendable, Hashable {
  public enum Origin: String, Sendable, Hashable, Codable {
    case typed, voice, onboarding, bench, phone
  }

  public enum Mode: String, Sendable, Hashable, Codable {
    /// The agent decides from the wording whether to do it or show how.
    case automatic
    /// Point and annotate only. Never click or type (§2.20).
    case teach
  }

  public enum Placement: Sendable, Hashable {
    /// Redirects the focused running task, unless the wording clearly asks for something alongside
    /// it ("meanwhile…"). Starts a new task when none is running.
    case automatic
    case newTask
    case redirect(TaskID)
  }

  public var text: String
  public var origin: Origin
  public var mode: Mode
  public var placement: Placement
  /// The user is still talking: more instructions may follow for this task (§2.6).
  public var isOpenEnded: Bool
  public var createdAt: MonotonicTime

  public init(
    text: String, origin: Origin, mode: Mode = .automatic, placement: Placement = .automatic,
    isOpenEnded: Bool = false, createdAt: MonotonicTime = .now()
  ) {
    self.text = text
    self.origin = origin
    self.mode = mode
    self.placement = placement
    self.isOpenEnded = isOpenEnded
    self.createdAt = createdAt
  }
}

public enum PauseReason: Sendable, Hashable {
  /// The user moved the mouse or typed.
  case userTookOver
  /// The user has begun to say something. It holds still until the sentence is over.
  case listening
  case userPaused
  /// Half the budget is gone and the user hasn't said whether to go on.
  case budget
  case waitingForAnswer(String)
  case missingPermission(PermissionKind)
  /// A password, card number, code or CAPTCHA: the user has to do this part.
  case userMustAct(String)
  /// The network or model failed and retries ran out. Continue tries again.
  case connection(String)

  /// Whether it's over in a moment without anybody pressing anything.
  public var endsByItself: Bool { self == .userTookOver || self == .listening }
}

public enum StopCause: String, Sendable, Hashable, Codable {
  case stopButton, escapeTwice, hotkey, hardKill, budgetExhausted, quit, replaced

  /// The user wanted it to stop, and may want it to go on later.
  public var isByUser: Bool { [.stopButton, .escapeTwice, .hotkey, .hardKill].contains(self) }
}

public enum TaskState: Sendable, Hashable {
  /// Waiting for the input lock held by another task.
  case queued
  case thinking
  case acting
  case paused(PauseReason)
  case needsReview(ReviewRequest)
  case finished(summary: String)
  case stopped(StopCause)
  case failed(String)

  public var isTerminal: Bool {
    switch self {
    case .finished, .stopped, .failed: true
    default: false
    }
  }

  /// Working right now, so Stop applies and Continue doesn't.
  public var isRunning: Bool {
    switch self {
    case .queued, .thinking, .acting, .needsReview: true
    default: false
    }
  }

  /// It waits, and doesn't go on by itself.
  public var isHeld: Bool {
    if case .paused(let reason) = self { return !reason.endsByItself }
    return false
  }
}

/// Everything the interface shows about a task.
public struct TaskSnapshot: Sendable, Hashable, Identifiable {
  public var id: TaskID
  /// About three words, for the chip.
  public var title: String
  /// The original request in full.
  public var request: String
  public var state: TaskState
  /// What's happening now, e.g. `Opening Safari`.
  public var statusLine: String
  /// Counts model turns from 1. 0 before the first.
  public var step: Int
  /// The app the task is working in, for the chip's icon.
  public var app: AppInfo?
  public var costUSD: Double
  public var startedAt: Date

  public init(
    id: TaskID = TaskID(), title: String, request: String, state: TaskState = .thinking,
    statusLine: String = "", step: Int = 0, app: AppInfo? = nil, costUSD: Double = 0,
    startedAt: Date = Date()
  ) {
    self.id = id
    self.title = title
    self.request = request
    self.state = state
    self.statusLine = statusLine
    self.step = step
    self.app = app
    self.costUSD = costUSD
    self.startedAt = startedAt
  }
}

/// Runs tasks. The interface and voice pipeline talk to the agent only through this.
/// Implemented in `Agent`. Results come back on the `AgentEventBus`.
public protocol AgentControlling: Sendable {
  /// Starts a task or redirects a running one, per `placement`. Returns the task that took it.
  /// A redirect reaches the model at the next turn boundary without restarting anything (§2.7).
  @discardableResult
  func submit(_ request: TaskRequest) async -> TaskID

  /// Adds to a running task. `isDetailOnly` marks speech that only fills in the current step, which
  /// must not interrupt it (§2.6).
  func extend(_ task: TaskID, with text: String, isDetailOnly: Bool) async

  /// The user finished talking, so nothing more will be added to an open-ended task.
  func closeInput(of task: TaskID) async

  func pause(_ task: TaskID, reason: PauseReason) async

  /// Picks up exactly where the task stopped. Nil means every paused task that can go on.
  func resume(_ task: TaskID?) async

  /// Ends the task at once and releases any held key or button. Nil means every task.
  func stop(_ task: TaskID?, cause: StopCause) async

  /// Answers `ask_user`.
  func answer(_ task: TaskID, with text: String) async

  func focus(_ task: TaskID) async

  /// The user's answer to the 50 % budget question.
  func resolveBudgetPause(continuing: Bool) async

  func tasks() async -> [TaskSnapshot]

  /// The task as a plain text conversation, for "Open in chat". Nil when the task is unknown.
  func transcript(of task: TaskID) async -> ChatTranscript?
  /// Everything since the app was opened, the newest first.
  func transcripts() async -> [ChatTranscript]
}

extension AgentControlling {
  public func transcripts() async -> [ChatTranscript] { [] }
}

public struct ChatTranscript: Sendable, Hashable, Codable, Identifiable {
  public struct Message: Sendable, Hashable, Codable, Identifiable {
    public enum Role: String, Sendable, Hashable, Codable { case user, assistant }
    public var id: UUID
    public var role: Role
    public var text: String
    public var at: Date

    public init(id: UUID = UUID(), role: Role, text: String, at: Date = Date()) {
      self.id = id
      self.role = role
      self.text = text
      self.at = at
    }
  }

  public var id: UUID
  public var title: String
  public var messages: [Message]

  public init(id: UUID = UUID(), title: String, messages: [Message] = []) {
    self.id = id
    self.title = title
    self.messages = messages
  }
}

/// Decides which task may use the mouse and keyboard (§2.21b). Implemented in `Agent`.
public protocol InputLocking: Sendable {
  /// Waits for the lock. First come, first served, except that a focused task goes to the front.
  /// Throws `CancellationError` when the waiting task is cancelled.
  func acquire(for task: TaskID) async throws

  /// Does nothing when the task doesn't hold the lock.
  func release(by task: TaskID) async

  var holder: TaskID? { get }
}
