import Foundation

public enum EngineKind: String, Sendable, Hashable, Codable, CaseIterable {
  case claude, local, custom
}

/// Settings → Model speed. Independent of `ActionSpeed`.
public enum ModelSpeed: String, Sendable, Hashable, Codable, CaseIterable {
  case standard, fastest
}

public enum ModelDefaults {
  /// For tasks of a few plain steps.
  public static let routine = "claude-sonnet-5-6"
  /// For pictures. A fast model draws circles and lines; this one takes longer and draws.
  public static let drawing = "claude-opus-5-6"

  /// The model a task starts with, or nil for the one that goes with the speed.
  public static func override(_ settings: WingsuitSettings, isRoutine: Bool) -> String? {
    if settings.engine == .custom {
      return isRoutine ? nil : settings.customEndpoint?.smarterModel
    }
    guard settings.engine == .claude else { return nil }
    return settings.claudeModel ?? (isRoutine && settings.modelSpeed == .standard ? routine : nil)
  }

  /// Whether simple tasks get a quicker model than complex ones.
  public static func isAutomatic(_ settings: WingsuitSettings) -> Bool {
    switch settings.engine {
    case .claude: settings.claudeModel == nil && settings.modelSpeed == .standard
    case .custom: settings.customEndpoint?.smarterModel != nil
    case .local: false
    }
  }

  /// The model for a picture, or nil when the usual one is as good or the user doesn't want another.
  public static func forPicture(_ settings: WingsuitSettings) -> String? {
    guard settings.engine == .claude, settings.drawsWithBetterModel else { return nil }
    let usual = settings.claudeModel ?? ""
    return ["opus", "fable", "mythos"].contains(where: usual.contains) ? nil : drawing
  }
}

/// How hard the model thinks. Action turns use `low`; planning a complex task uses `medium`.
public enum ReasoningEffort: String, Sendable, Hashable, Codable, CaseIterable {
  case low, medium, high
}

public struct ProviderDescriptor: Sendable, Hashable {
  /// Stable identifier, e.g. `claude`. Marks assistant turns with who can replay them.
  public var id: String
  public var engine: EngineKind
  public var displayName: String
  /// Whether it understands several pictures per turn.
  public var supportsKeyframes: Bool
  /// Whether requests cost money.
  public var isMetered: Bool

  public init(
    id: String, engine: EngineKind, displayName: String, supportsKeyframes: Bool, isMetered: Bool
  ) {
    self.id = id
    self.engine = engine
    self.displayName = displayName
    self.supportsKeyframes = supportsKeyframes
    self.isMetered = isMetered
  }
}

public struct ModelInfo: Sendable, Hashable, Codable, Identifiable {
  public var id: String
  public var displayName: String

  public init(id: String, displayName: String) {
    self.id = id
    self.displayName = displayName
  }
}

/// One turn's request. Providers turn it into their own wire format.
public struct ModelRequest: Sendable {
  public var taskID: TaskID
  /// Counts from 1 within the task.
  public var turn: Int
  public var system: SystemPrompt
  /// Wingsuit's tools. Empty for `ask_model` and chat.
  public var tools: [ToolDefinition]
  /// Whether the model may see and control the screen.
  public var includesComputerTools: Bool
  public var conversation: Conversation
  public var speed: ModelSpeed
  public var effort: ReasoningEffort
  /// Settings → Advanced: model. Overrides `speed`'s choice.
  public var modelOverride: String?
  public var maxOutputTokens: Int

  public init(
    taskID: TaskID, turn: Int, system: SystemPrompt, tools: [ToolDefinition] = ToolCatalog.all,
    includesComputerTools: Bool = true, conversation: Conversation, speed: ModelSpeed = .standard,
    effort: ReasoningEffort = .low, modelOverride: String? = nil, maxOutputTokens: Int = 8192
  ) {
    self.taskID = taskID
    self.turn = turn
    self.system = system
    self.tools = tools
    self.includesComputerTools = includesComputerTools
    self.conversation = conversation
    self.speed = speed
    self.effort = effort
    self.modelOverride = modelOverride
    self.maxOutputTokens = maxOutputTokens
  }
}

public enum ModelStreamEvent: Sendable {
  /// The first byte of the reply arrived.
  case started(model: String)
  /// The model is thinking. Also sent as a sign of life while nothing else arrives.
  case thinking
  /// A short progress note the model wrote for the user.
  case progress(String)
  case text(String)
  /// A tool call began. Its input is still streaming, so this is only good for the status line.
  case toolCallStarted(id: String, name: String)
  /// A tool call is complete. Run it now; don't wait for the end of the message.
  case toolCall(ToolCall)
  case usage(TokenUsage)
  /// Always the last event of a successful stream.
  case finished(AssistantTurn)
}

public enum ProviderError: Error, Sendable, Hashable {
  case missingCredential
  case invalidCredential
  /// The organization's data-retention setting doesn't allow this model.
  case dataRetentionRequired(String)
  case billing(String)
  case rateLimited(retryAfter: Duration?)
  case overloaded
  case network(String)
  /// The stream broke off. Tool calls already delivered may have run.
  case streamInterrupted(String)
  case badRequest(String)
  case contextTooLong
  case modelUnavailable(String)
  /// Local mode: the model isn't downloaded or its runtime isn't running.
  case localModelNotReady(String)
  case server(status: Int, message: String)

  public var isTransient: Bool {
    switch self {
    case .rateLimited, .overloaded, .network, .streamInterrupted: true
    case .server(let status, _): status >= 500
    default: false
    }
  }
}

public enum CompactionAdvice: Sendable, Hashable {
  case unnecessary
  /// Worth doing at the next quiet moment.
  case recommended
  /// The next request may not fit without it.
  case required
}

/// A model that can drive the Mac. Implemented by `ClaudeProvider` and `LocalProvider`.
public protocol ModelProvider: Sendable {
  var descriptor: ProviderDescriptor { get }

  /// Makes the first request fast: opens the connection, loads and warms the model. Safe to call
  /// repeatedly. Never sends anything that costs money.
  func warmUp() async throws

  /// Has the model read the instructions and tools ahead of time, so the first reply starts at once instead of
  /// after several seconds. Returns what it cost, or nil when they're still fresh or there's nothing to do.
  func readAhead(_ request: ModelRequest) async throws -> UsageEvent?

  /// Streams one reply. Throws `ProviderError`.
  ///
  /// The provider retries transient failures itself, but only before the first tool call was
  /// delivered: after that a retry could run actions twice. Cancelling the consuming task aborts
  /// the request at once.
  func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelStreamEvent, any Error>

  /// Models for Settings → Advanced. Costs nothing.
  func availableModels() async throws -> [ModelInfo]

  /// The model a request would use.
  func model(for speed: ModelSpeed, override: String?) async -> String

  /// Dollar cost of `usage` on `model`. 0 when not metered.
  func cost(of usage: TokenUsage, model: String) -> Double

  func compactionAdvice(for conversation: Conversation, lastUsage: TokenUsage?) -> CompactionAdvice

  /// Returns the request's conversation with older turns summarized, plus what that cost.
  func compact(_ request: ModelRequest) async throws -> (Conversation, TokenUsage)
}

extension ModelProvider {
  public func readAhead(_ request: ModelRequest) async throws -> UsageEvent? { nil }
}

/// Checks and keeps the API key. Implemented in `ClaudeProvider`.
public protocol CredentialChecking: Sendable {
  /// Calls the free `GET /v1/models`. Throws `ProviderError.invalidCredential` for a bad key.
  func validate(apiKey: String) async throws -> [ModelInfo]
}

/// Stores secrets in the macOS Keychain and nowhere else. Implemented in `ClaudeProvider`.
///
/// Values never go into logs, errors, settings or the environment of a child process.
public protocol SecretStoring: Sendable {
  func read(_ secret: SecretName) throws -> String?
  func save(_ value: String, as secret: SecretName) throws
  func delete(_ secret: SecretName) throws
}

public enum SecretName: String, Sendable, Hashable, CaseIterable {
  case claudeAPIKey = "claude-api-key"
  case customEndpointKey = "custom-endpoint-key"
  case phoneBotKey = "telegram-bot-key"
}
