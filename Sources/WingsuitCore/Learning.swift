import Foundation

public struct EpisodeID: Sendable, Hashable, Codable, CustomStringConvertible {
  public var uuid: UUID
  public init(_ uuid: UUID = UUID()) { self.uuid = uuid }
  public var description: String { uuid.uuidString }
}

public enum EpisodeSource: String, Sendable, Hashable, Codable {
  /// Wingsuit did the task.
  case agent
  /// The user showed it ("watch me do this").
  case demonstration
  /// Practice runs on the fixture app.
  case selfPlay
}

public enum EpisodeOutcome: String, Sendable, Hashable, Codable {
  case success, failed, corrected, abandoned
}

/// One recorded step: what the screen looked like, what was done and what came of it.
public struct EpisodeStep: Sendable {
  public var before: EncodedImage?
  public var after: EncodedImage?
  /// Small pictures of the change in between, oldest first.
  public var keyframes: [EncodedImage]
  /// The compact element list at that moment.
  public var elements: String
  public var action: AgentAction
  public var outcome: EpisodeOutcome
  public var at: Date

  public init(
    before: EncodedImage?, after: EncodedImage?, keyframes: [EncodedImage] = [], elements: String,
    action: AgentAction, outcome: EpisodeOutcome, at: Date = Date()
  ) {
    self.before = before
    self.after = after
    self.keyframes = keyframes
    self.elements = elements
    self.action = action
    self.outcome = outcome
    self.at = at
  }
}

public struct EpisodeSummary: Sendable, Hashable, Codable, Identifiable {
  public var id: EpisodeID
  public var task: String
  public var appBundleID: String?
  public var source: EpisodeSource
  public var outcome: EpisodeOutcome
  public var stepCount: Int
  public var startedAt: Date

  public init(
    id: EpisodeID, task: String, appBundleID: String?, source: EpisodeSource,
    outcome: EpisodeOutcome, stepCount: Int, startedAt: Date
  ) {
    self.id = id
    self.task = task
    self.appBundleID = appBundleID
    self.source = source
    self.outcome = outcome
    self.stepCount = stepCount
    self.startedAt = startedAt
  }
}

/// Records tasks for on-device learning (§5b.1). Implemented in `Learning`.
///
/// Records nothing unless the user turned Learning on. Skips every moment in which secure input is
/// on, a password field has focus, or a password manager is in front.
public protocol EpisodeRecording: Sendable {
  /// Whether something is being recorded right now. The bar shows a red dot while it is.
  var isRecording: Bool { get }
  func recordingChanges() -> AsyncStream<Bool>

  /// Nil when Learning is off. Recording must never get in the way of a task.
  func begin(task: String, app: AppInfo?, source: EpisodeSource) async -> EpisodeID?
  func record(_ step: EpisodeStep, in episode: EpisodeID) async
  func finish(_ episode: EpisodeID, outcome: EpisodeOutcome) async

  /// Records the user's own clicks and keys as a labelled demonstration.
  func startDemonstration(of task: String) async throws
  /// What the user explains meanwhile.
  func note(_ words: String) async
  func stopDemonstration() async -> EpisodeSummary?

  func episodes() async -> [EpisodeSummary]
  func delete(_ episodes: [EpisodeID]) async throws
}

extension EpisodeRecording {
  public func note(_ words: String) async {}
}

/// A past success, written out for a model's prompt.
public struct FewShotExample: Sendable, Hashable {
  public var task: String
  public var appName: String?
  /// The steps in plain words and tool calls. Text only.
  public var steps: [String]
  public var similarity: Double

  public init(task: String, appName: String?, steps: [String], similarity: Double) {
    self.task = task
    self.appName = appName
    self.steps = steps
    self.similarity = similarity
  }
}

/// Finds past successes that resemble a new task (§5b.5). Implemented in `Learning`.
public protocol ExampleRetrieving: Sendable {
  /// At most `limit`, best first. Empty when Learning is off or nothing is close. Under 30 ms.
  func examples(for task: String, app: AppInfo?, limit: Int) async -> [FewShotExample]
}

public struct AdapterInfo: Sendable, Hashable, Codable, Identifiable {
  public var id: String
  public var baseModel: String
  public var trainedAt: Date
  public var episodeCount: Int
  /// Success on the held-out tasks, 0 to 1.
  public var successRate: Double
  public var baselineSuccessRate: Double
  public var medianStepMilliseconds: Double

  public init(
    id: String, baseModel: String, trainedAt: Date, episodeCount: Int, successRate: Double,
    baselineSuccessRate: Double, medianStepMilliseconds: Double
  ) {
    self.id = id
    self.baseModel = baseModel
    self.trainedAt = trainedAt
    self.episodeCount = episodeCount
    self.successRate = successRate
    self.baselineSuccessRate = baselineSuccessRate
    self.medianStepMilliseconds = medianStepMilliseconds
  }
}

public struct LearningStatus: Sendable, Hashable {
  public enum Activity: Sendable, Hashable {
    case idle
    /// Not on AC power, the Mac is in use, or too few episodes.
    case waiting(String)
    case training(progress: Double)
    case evaluating
    case failed(String)
  }

  public var activity: Activity
  public var demonstrationCount: Int
  public var episodeCount: Int
  public var active: AdapterInfo?
  /// What "Roll back" returns to.
  public var previous: AdapterInfo?

  public init(
    activity: Activity = .idle, demonstrationCount: Int = 0, episodeCount: Int = 0,
    active: AdapterInfo? = nil, previous: AdapterInfo? = nil
  ) {
    self.activity = activity
    self.demonstrationCount = demonstrationCount
    self.episodeCount = episodeCount
    self.active = active
    self.previous = previous
  }
}

/// Trains the local model on recorded tasks (§5b.2–4). Implemented in `Learning`.
public protocol LearningTraining: Sendable {
  func status() async -> LearningStatus
  func changes() -> AsyncStream<LearningStatus>
  /// Trains when conditions allow (AC power, idle Mac), or right away when forced by the user.
  func train(now: Bool) async
  func pause() async
  /// Goes back to the previous adapter, or to the plain base model.
  func rollBack() async throws
}
