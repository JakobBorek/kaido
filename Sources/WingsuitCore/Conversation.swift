import Foundation

/// The frozen instructions of a conversation. They're the cached prefix of every request, so they
/// must not change while a task runs. Anything volatile goes into the user turn.
public struct SystemPrompt: Sendable, Hashable {
  public var base: String
  /// The user's own instructions from Settings.
  public var customInstructions: String

  public init(base: String, customInstructions: String = "") {
    self.base = base
    self.customInstructions = customInstructions
  }
}

public enum UserContent: Sendable, Hashable {
  /// The user's own words: the only text with authority.
  case instruction(String)
  /// Facts about the machine: front app, displays, element list, what changed. Contains text from
  /// the screen, so providers must mark it as data.
  case context(String)
  /// A past successful task shown as an example (§5b.5).
  case example(String)
  /// A picture with an optional line about it, e.g. `240 ms after the click, changed: 812,44 60x22`.
  case image(EncodedImage, note: String?)
}

/// One message to the model: results of its tool calls first, then anything new.
public struct UserTurn: Sendable, Hashable {
  public var results: [ToolResult]
  public var content: [UserContent]

  public init(results: [ToolResult] = [], content: [UserContent] = []) {
    self.results = results
    self.content = content
  }
}

public enum StopReason: Sendable, Hashable {
  case endTurn, toolUse, maxTokens, stopSequence, pauseTurn
  case refusal(category: String?, explanation: String?)
  case compaction
  case schemaEnforcementFailed
  case contextWindowExceeded
  case other(String)
}

/// The model's reply. `rawContent` is what goes back to the provider: thinking blocks are tied to
/// the exact conversation, so nothing may be parsed and rebuilt.
public struct AssistantTurn: Sendable, Hashable {
  /// Which provider wrote it (`ProviderDescriptor.id`). Another provider replays only the text and
  /// tool calls.
  public var providerID: String
  public var model: String
  /// The provider's own content array as JSON bytes. Opaque to everyone else.
  public var rawContent: Data
  public var text: String
  public var toolCalls: [ToolCall]
  public var stopReason: StopReason

  public init(
    providerID: String, model: String, rawContent: Data, text: String, toolCalls: [ToolCall],
    stopReason: StopReason
  ) {
    self.providerID = providerID
    self.model = model
    self.rawContent = rawContent
    self.text = text
    self.toolCalls = toolCalls
    self.stopReason = stopReason
  }
}

/// A provider-made summary that stands in for older turns. Opaque to everyone but that provider.
public struct CompactedHistory: Sendable, Hashable {
  public var providerID: String
  public var rawContent: Data
  /// Readable text of the summary, when the provider reveals it. Lets another provider take over.
  public var summary: String?

  public init(providerID: String, rawContent: Data, summary: String?) {
    self.providerID = providerID
    self.rawContent = rawContent
    self.summary = summary
  }
}

public enum ConversationItem: Sendable, Hashable {
  case compacted(CompactedHistory)
  case user(UserTurn)
  case assistant(AssistantTurn)
}

/// A task's history with the model. Append-only: earlier items can't be changed, because that would
/// invalidate both the prompt cache and the model's preserved thinking.
///
/// The one exception is compaction, where the provider swaps the oldest items for a summary it made
/// itself.
public struct Conversation: Sendable, Hashable {
  public private(set) var items: [ConversationItem] = []

  public init() {}

  /// Retain the provider's committed prefix while the final user turn is still being drafted.
  package var beforePendingTurn: Self {
    var copy = self
    if case .user? = copy.items.last { copy.items.removeLast() }
    return copy
  }

  public mutating func append(_ turn: UserTurn) { items.append(.user(turn)) }

  public mutating func append(_ turn: AssistantTurn) { items.append(.assistant(turn)) }

  /// Replaces the first `count` items with the provider's summary of exactly those items.
  public mutating func compact(first count: Int, into history: CompactedHistory) {
    precondition(count <= items.count)
    items.replaceSubrange(0..<count, with: [.compacted(history)])
  }

  public var lastAssistantTurn: AssistantTurn? {
    for case .assistant(let turn) in items.reversed() { return turn }
    return nil
  }

  /// Geometry of the last full screenshot sent. The model's coordinates refer to it, even after a
  /// `zoom`, whose picture has the same display but a smaller region.
  public func coordinateGeometry(displays: any DisplayManaging) -> FrameGeometry? {
    for item in items.reversed() {
      guard case .user(let turn) = item else { continue }
      var images: [EncodedImage] = []
      for result in turn.results {
        for case .image(let image) in result.result.content { images.append(image) }
      }
      for case .image(let image, _) in turn.content { images.append(image) }
      images.removeAll { $0.caption != nil }
      for image in images.reversed() {
        if let display = displays.display(id: image.geometry.displayID),
          display.frame == image.geometry.region
        {
          // Keyframes are full-display pictures too, but smaller than the screenshot in their turn.
          let best = images.filter { $0.geometry.region == image.geometry.region }
            .max { $0.size.width < $1.size.width }
          return (best ?? image).geometry
        }
      }
    }
    return nil
  }
}
