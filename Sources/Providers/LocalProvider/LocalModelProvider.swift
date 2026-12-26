import Foundation
import WingsuitCore

/// Lets a model on this Mac drive Wingsuit. Free, and nothing leaves the Mac.
public struct LocalModelProvider: ModelProvider {
  public let descriptor: ProviderDescriptor
  private let runtime: any LocalRuntime
  private let model: LocalModelSpec
  private let folder: URL
  private let prompt: LocalPrompt

  public init(runtime: any LocalRuntime, model: LocalModelSpec, folder: URL) {
    self.init(runtime: runtime, model: model, folder: folder, engine: .local)
  }

  init(runtime: any LocalRuntime, model: LocalModelSpec, folder: URL, engine: EngineKind) {
    self.runtime = runtime
    self.model = model
    self.folder = folder
    prompt = LocalPrompt(format: model.actionFormat ?? .guiOwl)
    descriptor = ProviderDescriptor(
      id: engine == .custom ? "custom" : "local", engine: engine, displayName: model.displayName,
      supportsKeyframes: false, isMetered: false)
  }

  /// Loads the model and lets it read the part of the prompt that never changes.
  public func warmUp() async throws {
    let isFresh = !runtime.isLoaded
    try await runtime.load(model, at: folder, adapters: [])
    guard isFresh else { return }
    let greeting = LocalGenerationRequest(
      messages: [
        LocalMessage(role: .system, parts: [.text(prompt.system(customInstructions: ""))]),
        LocalMessage(role: .user, parts: [.text("Ready?")]),
      ], maxTokens: 1)
    for try await _ in runtime.generate(greeting) {}
  }

  public func stream(
    _ request: ModelRequest
  ) -> AsyncThrowingStream<ModelStreamEvent, any Error> {
    AsyncThrowingStream { output in
      let work = Task {
        do {
          try await runtime.load(model, at: folder, adapters: [])
          if request.includesComputerTools {
            try await act(request, output)
          } else {
            try await talk(request, output)
          }
          output.finish()
        } catch {
          output.finish(throwing: error)
        }
      }
      output.onTermination = { _ in work.cancel() }
    }
  }

  private typealias Output = AsyncThrowingStream<ModelStreamEvent, any Error>.Continuation

  private func talk(_ request: ModelRequest, _ output: Output) async throws {
    let generation = LocalGenerationRequest(
      messages: LocalPrompt.chat(request), maxTokens: min(request.maxOutputTokens, 2048),
      temperature: 0.3)
    var text = ""
    var usage = TokenUsage()
    output.yield(.started(model: model.id))
    for try await event in runtime.generate(generation) {
      switch event {
      case .text(let piece):
        text += piece
        output.yield(.text(piece))
      case .finished(let stats): usage = Self.usage(stats)
      }
    }
    finish(text, calls: [], raw: text, usage, output)
  }

  private func act(_ request: ModelRequest, _ output: Output) async throws {
    let story = Story(request.conversation)
    guard let picture = story.picture else {
      throw ProviderError.badRequest("There's no picture of the screen.")
    }
    output.yield(.started(model: model.id))
    var answer = try await ask(prompt.messages(for: request), story, picture.size, output)
    // Once more before it buys the same thing twice.
    if case .success(let action)? = answer.call?.action, action.repeats(story.lastAction) {
      let hint =
        "Step\(story.steps.count) already did exactly this, and it worked. Repeat it only if the "
        + "instruction asks for it more than once."
      let first = answer.usage
      answer = try await ask(
        prompt.messages(for: request, hint: hint), story, picture.size, output)
      answer.usage = first + answer.usage
    }
    if let call = answer.call {
      if case .success = call.action {
        output.yield(.toolCallStarted(id: call.id, name: call.name))
      }
      output.yield(.toolCall(call))
    }
    // Without a call, whatever it wrote is the answer.
    let text =
      answer.call == nil
      ? answer.raw.trimmingCharacters(in: .whitespacesAndNewlines) : answer.note ?? ""
    finish(
      text, calls: answer.call.map { [$0] } ?? [], raw: answer.raw, answer.usage, output)
  }

  private struct Answer {
    var raw = ""
    var note: String?
    var call: ToolCall?
    var usage = TokenUsage()
  }

  private func ask(
    _ messages: [LocalMessage], _ story: Story, _ picture: PixelSize, _ output: Output
  ) async throws -> Answer {
    var reader = GUIOwlReader(picture: picture, tools: LocalPrompt.tools, position: story.position)
    var answer = Answer()
    func handle(_ events: [ReaderEvent]) {
      for event in events {
        // It was trained to do one thing per picture. A second one would act on an old picture.
        guard answer.call == nil else { return }
        switch event {
        case .note(let text):
          answer.note = text
          output.yield(.progress(text))
        case .call(let toolset, let name, let input):
          answer.call = ToolCall(
            id: "local_\(UUID().uuidString)", toolset: toolset, name: name,
            inputText: input.jsonString)
        case .unreadable(let text):
          // Goes back to the model as an error. Nothing is run.
          answer.call = ToolCall(
            id: "local_\(UUID().uuidString)", toolset: nil, name: "computer_use", inputText: text)
        }
      }
    }
    for try await event in runtime.generate(
      LocalGenerationRequest(messages: messages, maxTokens: 400))
    {
      switch event {
      case .text(let piece):
        answer.raw += piece
        handle(reader.read(piece))
      case .finished(let stats): answer.usage = Self.usage(stats)
      }
    }
    handle(reader.finish())
    return answer
  }

  private func finish(
    _ text: String, calls: [ToolCall], raw: String, _ usage: TokenUsage, _ output: Output
  ) {
    output.yield(.usage(usage))
    output.yield(
      .finished(
        AssistantTurn(
          providerID: descriptor.id, model: model.id,
          rawContent: Data(JSONValue.string(raw).jsonString.utf8), text: text, toolCalls: calls,
          stopReason: calls.isEmpty ? .endTurn : .toolUse)))
  }

  private static func usage(_ stats: LocalGenerationStats) -> TokenUsage {
    TokenUsage(
      input: max(0, stats.promptTokens - stats.cachedTokens), output: stats.outputTokens,
      cacheRead: stats.cachedTokens)
  }

  // MARK: Models and cost

  public func availableModels() async throws -> [ModelInfo] {
    [ModelInfo(id: model.id, displayName: model.displayName)]
  }

  public func model(for speed: ModelSpeed, override: String?) async -> String { model.id }

  public func cost(of usage: TokenUsage, model: String) -> Double { 0 }

  /// Every request is a short story of the task, so there's nothing to shorten.
  public func compactionAdvice(
    for conversation: Conversation, lastUsage: TokenUsage?
  ) -> CompactionAdvice { .unnecessary }

  public func compact(_ request: ModelRequest) async throws -> (Conversation, TokenUsage) {
    (request.conversation, TokenUsage())
  }
}
