import Foundation

/// What a tool may use while it runs.
public struct ToolContext: Sendable {
  public var taskID: TaskID
  /// Converts the model's coordinates.
  public var geometry: FrameGeometry?
  public var app: AppInfo?
  /// The provider and model settings of the running task, for `ask_model`.
  public var provider: (any ModelProvider)?
  public var speed: ModelSpeed
  /// Updates the status line, e.g. `Searching your files`.
  public var reportStatus: @Sendable (String) -> Void
  /// Reports paid requests a tool makes itself.
  public var reportUsage: @Sendable (UsageEvent) -> Void

  public init(
    taskID: TaskID, geometry: FrameGeometry? = nil, app: AppInfo? = nil,
    provider: (any ModelProvider)? = nil, speed: ModelSpeed = .standard,
    reportStatus: @escaping @Sendable (String) -> Void = { _ in },
    reportUsage: @escaping @Sendable (UsageEvent) -> Void = { _ in }
  ) {
    self.taskID = taskID
    self.geometry = geometry
    self.app = app
    self.provider = provider
    self.speed = speed
    self.reportStatus = reportStatus
    self.reportUsage = reportUsage
  }
}

/// One of Wingsuit's own tools. Implemented in `AgentTools`.
///
/// The agent loop handles `annotate`, `clear_annotations`, `request_review`, `say`, `ask_user`,
/// `switch_display` and `task_done` itself, because they steer the loop. Everything else is a tool.
///
/// Tools don't ask for reviews: the loop has already run the safety rules on the action.
public protocol AgentTool: Sendable {
  /// The entry in `ToolCatalog` this implements.
  var definition: ToolDefinition { get }

  /// Never throws: failures come back as error results that tell the model what to try instead.
  /// Results that quote file names or page text are data, like everything from the screen.
  func run(_ action: AgentAction, context: ToolContext) async -> ActionResult
}

public struct FoundFile: Sendable, Hashable {
  public var url: URL
  public var kind: String
  public var bytes: Int64?
  public var modifiedAt: Date?
  /// When it arrived, e.g. was downloaded.
  public var addedAt: Date?
  /// Where it was downloaded from, when known.
  public var origin: String?

  public init(
    url: URL, kind: String, bytes: Int64? = nil, modifiedAt: Date? = nil, addedAt: Date? = nil,
    origin: String? = nil
  ) {
    self.url = url
    self.kind = kind
    self.bytes = bytes
    self.modifiedAt = modifiedAt
    self.addedAt = addedAt
    self.origin = origin
  }
}

/// Searches the user's files with Spotlight. Implemented in `AgentTools`.
public protocol FileSearching: Sendable {
  /// Newest first. Leaves out system files, caches and hidden folders.
  func search(_ query: FileQuery, limit: Int) async throws -> [FoundFile]
}

/// Keeps conversations opened with "Open in chat" (§2.21e). Implemented in `AgentTools`.
public protocol ChatStoring: Sendable {
  func conversations() async -> [ChatTranscript]
  func save(_ transcript: ChatTranscript) async throws
  func delete(_ id: UUID) async throws
}
