import Foundation
import WingsuitCore

/// Both surfaces start with a fresh, text-only request. No reference to the task's conversation,
/// screen or the agent's tool dispatcher is available during streaming.
enum TextReply {
  enum Failure: String, Error {
    case refused = "The model declined this request. Ask a different question."
    case interrupted = "The answer was interrupted. Try again."
    case tooLong = "The conversation was too long. Try a shorter question or a new chat."
    case invalid = "The model did not return a text answer."
    case privateText = "Remove private information before asking the model."
    case unavailable = "The selected model is unavailable."
  }

  static func ask(
    _ question: String, data: String?, context: ToolContext,
    settings: WingsuitSettings, safety: any SafetyChecking
  ) async throws -> ActionResult {
    guard let provider = context.provider else { throw Failure.unavailable }
    guard !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return .failure("Provide a question.")
    }
    guard safety.containsSecret(question) == nil, safety.containsSecret(data ?? "") == nil else {
      throw Failure.privateText
    }
    context.reportStatus("Thinking it through")
    var content: [UserContent] = [.instruction(question)]
    if let data, !data.isEmpty {
      content.append(.context(try QuotedData.encode(data, label: "reference")))
    }
    var conversation = Conversation()
    conversation.append(UserTurn(content: content))
    let request = makeRequest(
      conversation, provider: provider, settings: settings, speed: context.speed)
    let answer = try await stream(
      request, provider: provider, billTo: context.taskID,
      charge: { context.reportUsage($0) }, update: { _ in })
    guard safety.containsSecret(answer) == nil else { throw Failure.privateText }
    return .text(try QuotedData.encode(answer, label: "model answer"))
  }

  static func makeRequest(
    _ conversation: Conversation, provider: any ModelProvider,
    settings: WingsuitSettings, speed: ModelSpeed, id: TaskID = TaskID(), turn: Int = 1
  ) -> ModelRequest {
    let model: String? =
      switch provider.descriptor.engine {
      case .claude: settings.claudeModel
      case .local: settings.localModel
      case .custom: settings.customEndpoint?.model
      }
    return ModelRequest(
      taskID: id, turn: turn,
      system: SystemPrompt(base: "", customInstructions: settings.standingInstructions),
      tools: [], includesComputerTools: false, conversation: conversation, speed: speed,
      effort: .medium, modelOverride: model)
  }

  static func stream(
    _ request: ModelRequest, provider: any ModelProvider, billTo: TaskID,
    charge: @Sendable (UsageEvent) async -> Void, update: @Sendable (String) async -> Void
  ) async throws -> String {
    var model = await provider.model(for: request.speed, override: request.modelOverride)
    try Task.checkCancellation()
    var receivedAction = false
    var buffer = ""
    var final: AssistantTurn?
    for try await event in provider.stream(request) {
      switch event {
      case .started(let name): model = name
      case .progress, .thinking: break
      case .text(let delta):
        if !receivedAction {
          buffer += delta
          await update(delta)
        }
      case .toolCallStarted, .toolCall:
        // Consume through usage even for a malformed reply. Never run a call.
        receivedAction = true
      case .usage(let usage):
        await charge(
          UsageEvent(
            taskID: billTo, model: model, usage: usage,
            costUSD: provider.cost(of: usage, model: model)))
      case .finished(let turn): final = turn
      }
    }
    try Task.checkCancellation()
    guard let final else { throw Failure.interrupted }
    guard !receivedAction, final.toolCalls.isEmpty else { throw Failure.invalid }
    switch final.stopReason {
    case .endTurn, .stopSequence: break
    case .refusal: throw Failure.refused
    case .maxTokens, .contextWindowExceeded: throw Failure.tooLong
    default: throw Failure.interrupted
    }
    let text = final.text.isEmpty ? buffer : final.text
    guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw Failure.invalid
    }
    return text
  }
}
