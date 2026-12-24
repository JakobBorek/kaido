import Foundation

/// An action about to run, with everything the local rules look at.
public struct ProposedAction: Sendable, Hashable {
  public var taskID: TaskID
  public var action: AgentAction
  /// The element that will receive it: the one named, under the pointer or focused.
  public var target: AXElement?
  /// Text read from the pixels around the target, for apps without accessibility labels.
  public var nearbyText: [String]
  public var app: AppInfo?
  public var windowTitle: String?
  public var url: String?
  /// Text typed into the focused field since it got focus, including this action's.
  public var pendingText: String?

  public init(
    taskID: TaskID, action: AgentAction, target: AXElement? = nil, nearbyText: [String] = [],
    app: AppInfo? = nil, windowTitle: String? = nil, url: String? = nil, pendingText: String? = nil
  ) {
    self.taskID = taskID
    self.action = action
    self.target = target
    self.nearbyText = nearbyText
    self.app = app
    self.windowTitle = windowTitle
    self.url = url
    self.pendingText = pendingText
  }
}

public enum SafetyVerdict: Sendable, Hashable {
  case allow
  /// Show the review card first. `rule` names what matched, for the log and the card.
  case review(ReviewActionKind, summary: String, rule: String)
  /// Never do it. `modelMessage` tells the model why; the task pauses so the user can take over
  /// when `userMustAct` is set.
  case refuse(modelMessage: String, userMustAct: String?)
}

/// The local rules behind the review gate (§2.16–17, §10). They run on every action, whatever the
/// model declared, and need no network or model. Implemented in `Safety`.
public protocol SafetyChecking: Sendable {
  /// Fast enough to run before every action: under 1 ms.
  ///
  /// `declared` is the review the user just approved for this task, if any. It only covers an
  /// action of the same kind on the target it described.
  func evaluate(_ action: ProposedAction, declared: ReviewDeclaration?) -> SafetyVerdict

  /// Finds text on screen that tries to steer the agent. Input: labels, values and titles from the
  /// element list. `task` is the user's request, so that text the user asked about isn't flagged.
  func scanForInjection(_ texts: [String], task: String) -> [InjectionFinding]

  /// Whether text looks like a password, card number, one-time code, API key or similar.
  func containsSecret(_ text: String) -> SecretKind?
}

public enum SecretKind: String, Sendable, Hashable, Codable, CaseIterable {
  case password, cardNumber, oneTimeCode, apiKey, privateKey, governmentID, bankAccount
}

/// Text on screen that reads like orders for the agent.
public struct InjectionFinding: Sendable, Hashable {
  /// The offending text, shortened. Show it to the user as a quotation.
  public var excerpt: String
  public var rule: String
  /// 0 to 1. The agent asks the user from 0.7 and only logs below that.
  public var confidence: Double

  public init(excerpt: String, rule: String, confidence: Double) {
    self.excerpt = excerpt
    self.rule = rule
    self.confidence = confidence
  }
}

/// Removes secrets from text that's about to be stored.
public protocol Redacting: Sendable {
  func redact(_ text: String) -> String
}

/// One line of the text-only action log (§2.24).
public struct ActionLogEntry: Sendable, Hashable, Codable {
  public var at: Date
  public var task: String
  public var event: String
  public var detail: String

  public init(at: Date = Date(), task: String, event: String, detail: String) {
    self.at = at
    self.task = task
    self.event = event
    self.detail = detail
  }
}

/// The action log under Application Support, kept for seven days. Implemented in `Safety`.
///
/// Every entry is redacted before it's written. Pictures, audio and transcripts are stored only
/// while "Keep session logs" is on.
public protocol ActionLogging: Sendable {
  func log(_ entry: ActionLogEntry)
  /// Saves a picture for the session log. Does nothing unless "Keep session logs" is on.
  func attach(_ image: EncodedImage, task: String)
  /// Deletes files older than seven days.
  func rotate() async
  func flush() async
}
