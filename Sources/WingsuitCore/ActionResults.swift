import Foundation

/// One tool call from a model, parsed and ready to run.
public struct ToolCall: Sendable, Hashable, Identifiable {
  /// The provider's ID for the call. The result must carry it back.
  public var id: String
  /// As the model sent it: `"computer"` for toolset members, usually nil for Wingsuit's own tools.
  public var toolset: String?
  public var name: String
  /// The input exactly as streamed. Keep it for logs and replay.
  public var inputText: String
  /// The parsed action, or why it can't run. Answer a failure with an error result; never guess.
  public var action: Result<AgentAction, ToolInputError>
  /// When the last byte of the input arrived.
  public var receivedAt: MonotonicTime

  public init(
    id: String, toolset: String?, name: String, inputText: String,
    receivedAt: MonotonicTime = .now()
  ) {
    self.id = id
    self.toolset = toolset
    self.name = name
    self.inputText = inputText
    self.receivedAt = receivedAt
    do throws(ToolInputError) {
      action = .success(
        try ToolCodec.decode(toolset: toolset, name: name, inputText: inputText))
    } catch {
      action = .failure(error)
    }
  }

  /// Builds the call a model would make for `action`. For mocks, few-shot examples and local
  /// models that don't speak JSON.
  public init(id: String, action: AgentAction, receivedAt: MonotonicTime = .now()) {
    self.id = id
    toolset = action.toolsetName
    name = action.toolName
    inputText = ToolCodec.encodeInput(action).jsonString
    self.action = .success(action)
    self.receivedAt = receivedAt
  }
}

public enum ResultContent: Sendable, Hashable {
  case text(String)
  case image(EncodedImage)
}

/// What came of running an action.
public struct ActionResult: Sendable, Hashable {
  public var content: [ResultContent]
  public var isError: Bool
  /// It was told to do something, it's done, and the text says so. Nobody has to look whether it worked.
  public var saysItAll = false
  /// What was found in a sentence of its own. A small model needn't look for words, then.
  public var answer: String?

  public init(content: [ResultContent], isError: Bool = false) {
    self.content = content
    self.isError = isError
  }

  /// The API documentation requires this exact sentence for the actions left over after one failed.
  public static let notExecutedMessage =
    "Not executed: an earlier computer action in this turn failed."

  public static let ok = ActionResult(content: [.text("OK")])
  public static let notExecuted = ActionResult(
    content: [.text(notExecutedMessage)], isError: true)

  public static func text(_ text: String) -> ActionResult {
    ActionResult(content: [.text(text)])
  }

  public static func image(_ image: EncodedImage) -> ActionResult {
    ActionResult(content: [.image(image)])
  }

  public static func failure(_ message: String) -> ActionResult {
    ActionResult(content: [.text(message)], isError: true)
  }

  public static func failure(_ error: ToolInputError) -> ActionResult {
    failure(error.modelMessage)
  }

  public var hasImage: Bool {
    content.contains { if case .image = $0 { true } else { false } }
  }

  /// All text joined, for logs and tests.
  public var text: String {
    content.compactMap { if case .text(let text) = $0 { text } else { nil } }
      .joined(separator: "\n")
  }
}

/// An action's result, addressed to the call it answers.
public struct ToolResult: Sendable, Hashable {
  public var callID: String
  /// Copied from the call. Providers must send it back on toolset results.
  public var toolset: String?
  public var result: ActionResult

  public init(callID: String, toolset: String?, result: ActionResult) {
    self.callID = callID
    self.toolset = toolset
    self.result = result
  }

  public init(_ call: ToolCall, _ result: ActionResult) {
    self.init(callID: call.id, toolset: call.toolset, result: result)
  }
}
