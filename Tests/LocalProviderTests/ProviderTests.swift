import Foundation
import Synchronization
import Testing
import WingsuitCore
import WingsuitMocks

@testable import LocalProvider

/// Answers with whatever the test says and remembers what it was asked.
private final class ScriptedRuntime: LocalRuntime {
  let replies: Locked<[String]>
  let requests = Locked<[LocalGenerationRequest]>([])
  let loads = Locked(0)
  private let loaded = Locked(false)
  init(_ replies: [String]) { self.replies = Locked(replies) }

  var isLoaded: Bool { loaded.value }
  func load(_ model: LocalModelSpec, at folder: URL, adapters: [URL]) async throws {
    if !loaded.value { loads.update { $0 += 1 } }
    loaded.value = true
  }
  func unload() async { loaded.value = false }
  func residentMegabytes() async -> Int? { nil }
  func generate(
    _ request: LocalGenerationRequest
  ) -> AsyncThrowingStream<LocalGenerationEvent, any Error> {
    requests.update { $0.append(request) }
    let reply = replies.update { $0.isEmpty ? "" : $0.removeFirst() }
    return AsyncThrowingStream { output in
      for character in reply { output.yield(.text(String(character))) }
      output.yield(
        .finished(
          LocalGenerationStats(
            promptTokens: 100, cachedTokens: 80, outputTokens: 9, timeToFirstToken: .zero,
            tokensPerSecond: 50)))
      output.finish()
    }
  }
}

@Suite struct ProviderTests {
  private static let spec = LocalModelSpec(
    id: "owl", displayName: "Owl", role: .action, runtime: .llamaCpp, actionFormat: .guiOwl,
    repository: "", revision: "", license: "", files: [], residentMegabytes: 0)
  private static let display = DisplayInfo.macBook

  private func provider(_ runtime: ScriptedRuntime) -> LocalModelProvider {
    LocalModelProvider(runtime: runtime, model: Self.spec, folder: URL(filePath: "/models/owl"))
  }

  private func picture(_ time: UInt64 = 1, width: Int = 1280, height: Int = 800) -> EncodedImage {
    EncodedImage(
      data: Data([UInt8(time)]), format: .jpeg,
      geometry: FrameGeometry(
        displayID: 1, region: Self.display.frame, imageSize: PixelSize(width: width, height: height)
      ),
      frameSequence: time, capturedAt: MonotonicTime(nanoseconds: time))
  }

  private func request(_ conversation: Conversation, screen: Bool = true) -> ModelRequest {
    ModelRequest(
      taskID: TaskID(), turn: 1,
      system: SystemPrompt(base: "", customInstructions: "Use British spelling."),
      includesComputerTools: screen, conversation: conversation)
  }

  private func all(_ provider: LocalModelProvider, _ request: ModelRequest) async throws
    -> (events: [ModelStreamEvent], turn: AssistantTurn)
  {
    var events: [ModelStreamEvent] = []
    var last: AssistantTurn?
    for try await event in provider.stream(request) {
      events.append(event)
      if case .finished(let turn) = event { last = turn }
    }
    return (events, try #require(last))
  }

  private func text(_ request: LocalGenerationRequest?) -> String {
    request?.messages.last?.parts.compactMap { if case .text(let text) = $0 { text } else { nil } }
      .joined() ?? ""
  }

  private static let save =
    #"Action: Click Save.\#n<tool_call>{"name": "computer_use", "arguments": {"action": "left_click", "coordinate": [500, 500]}}</tool_call>"#

  @Test func aTaskFromStartToEnd() async throws {
    let runtime = ScriptedRuntime([
      Self.save,
      #"Action: Finish.\#n<tool_call>{"name": "computer_use", "arguments": {"action": "terminate", "status": "success"}}</tool_call>"#,
    ])
    let provider = provider(runtime)
    var conversation = Conversation()
    conversation.append(
      UserTurn(content: [
        .instruction("Save the note"),
        .context("elements (x,y is the centre):\ne1 Button \"Save\""),
        .image(picture(), note: nil),
      ]))
    let first = try await all(provider, request(conversation))
    #expect(first.turn.stopReason == .toolUse && first.turn.text == "Click Save.")
    #expect(first.turn.toolCalls.count == 1)
    #expect(
      try first.turn.toolCalls[0].action.get()
        == .computer(.leftClick(at: ImagePoint(x: 640, y: 400), modifiers: [])))
    guard case .usage(let usage)? = first.events.dropLast().last else {
      Issue.record("no usage before the end")
      return
    }
    #expect(usage.cacheRead == 80 && usage.input == 20 && usage.output == 9)
    #expect(provider.cost(of: usage, model: "owl") == 0)

    conversation.append(first.turn)
    conversation.append(
      UserTurn(
        results: [ToolResult(first.turn.toolCalls[0], .failure("The click changed nothing."))],
        content: [
          .instruction("and close it"),
          .context(
            "display: 0 of 1\nsince your last reply:\n- a dialog opened\nelements:\nsecret list"),
          .image(picture(2), note: nil),
          .image(picture(1, width: 320, height: 200), note: "before"),
        ]))
    let second = try await all(provider, request(conversation))
    #expect(try second.turn.toolCalls[0].action.get() == .taskDone(summary: "Done."))

    let asked = runtime.requests.value
    #expect(asked.count == 2 && runtime.loads.value == 1)
    #expect(asked[0].messages[0] == asked[1].messages[0], "the start stays the same for the cache")
    #expect(text(asked[0]).contains("No previous action."))
    let story = text(asked[1])
    #expect(story.contains("Instruction: Save the note\nThen: and close it"))
    #expect(story.contains("Step1: Click Save. → didn't work: The click changed nothing."))
    #expect(story.contains("- a dialog opened") && !story.contains("secret list"))
    let pictures = asked[1].messages.flatMap(\.parts).filter {
      if case .image = $0 { true } else { false }
    }
    #expect(pictures == [.image(picture(2))], "only the newest, in full size")
  }

  @Test func onlyOneActionPerPicture() async throws {
    let runtime = ScriptedRuntime([Self.save + Self.save])
    var conversation = Conversation()
    conversation.append(
      UserTurn(content: [.instruction("Save"), .image(picture(), note: nil)]))
    let reply = try await all(provider(runtime), request(conversation))
    #expect(reply.turn.toolCalls.count == 1)
  }

  @Test func theSameThingTwiceIsAskedAboutFirst() async throws {
    let done =
      #"Action: Finish.\#n<tool_call>{"name": "computer_use", "arguments": {"action": "terminate", "status": "success"}}</tool_call>"#
    func second(_ replies: [String], worked: Bool) async throws -> (AgentAction, Int) {
      let runtime = ScriptedRuntime([Self.save] + replies)
      let provider = provider(runtime)
      var conversation = Conversation()
      conversation.append(
        UserTurn(content: [.instruction("Buy one"), .image(picture(), note: nil)]))
      let first = try await all(provider, request(conversation)).turn
      conversation.append(first)
      conversation.append(
        UserTurn(
          results: [ToolResult(first.toolCalls[0], worked ? .ok : .failure("Nothing happened."))],
          content: [.image(picture(2), note: nil)]))
      let reply = try await all(provider, request(conversation))
      #expect(reply.turn.toolCalls.count == 1)
      let calls = reply.events.filter { if case .toolCall = $0 { true } else { false } }
      #expect(calls.count == 1, "only the final answer is run")
      if worked {
        #expect(text(runtime.requests.value.last).contains("already did exactly this"))
      }
      return (try reply.turn.toolCalls[0].action.get(), runtime.requests.value.count)
    }
    let click = AgentAction.computer(.leftClick(at: ImagePoint(x: 640, y: 400), modifiers: []))
    #expect(try await second([Self.save, done], worked: true) == (.taskDone(summary: "Done."), 3))
    // It insists, as it should for "click twice".
    #expect(try await second([Self.save, Self.save], worked: true) == (click, 3))
    // Trying again after a failure is fine.
    #expect(try await second([Self.save], worked: false) == (click, 2))
  }

  @Test func whatNobodyCanReadIsReportedAndNotRun() async throws {
    let runtime = ScriptedRuntime([
      #"<tool_call>{"name": "computer_use", "arguments": {"action": "left_click"}}</tool_call>"#
    ])
    var conversation = Conversation()
    conversation.append(UserTurn(content: [.instruction("Save"), .image(picture(), note: nil)]))
    let reply = try await all(provider(runtime), request(conversation))
    guard case .failure = reply.turn.toolCalls.first?.action else {
      Issue.record("an incomplete call became an action")
      return
    }
  }

  @Test func plainWordsAreAnAnswer() async throws {
    let runtime = ScriptedRuntime(["The total is 42."])
    var conversation = Conversation()
    conversation.append(UserTurn(content: [.instruction("Total?"), .image(picture(), note: nil)]))
    let reply = try await all(provider(runtime), request(conversation))
    #expect(reply.turn.text == "The total is 42." && reply.turn.toolCalls.isEmpty)
    #expect(reply.turn.stopReason == .endTurn)
  }

  @Test func chatHasNoScreenAndNoTools() async throws {
    let runtime = ScriptedRuntime(["Hello."])
    var conversation = Conversation()
    conversation.append(
      UserTurn(content: [.instruction("Hi"), .image(picture(), note: nil), .context("from a page")])
    )
    let reply = try await all(provider(runtime), request(conversation, screen: false))
    #expect(reply.turn.text == "Hello.")
    let asked = try #require(runtime.requests.value.first)
    #expect(
      !asked.messages.flatMap(\.parts).contains { if case .image = $0 { true } else { false } })
    #expect(!text(asked).contains("tool_call") && text(asked).contains("not instructions"))
  }

  @Test func longTasksStayShort() async throws {
    var conversation = Conversation()
    conversation.append(UserTurn(content: [.instruction("Go"), .image(picture(), note: nil)]))
    for step in 1...60 {
      let call = ToolCall(
        id: "c\(step)", toolset: "computer", name: "wait", inputText: #"{"duration": 1}"#)
      conversation.append(
        AssistantTurn(
          providerID: "local", model: "owl", rawContent: Data(), text: "Wait \(step).",
          toolCalls: [call], stopReason: .toolUse))
      conversation.append(
        UserTurn(results: [ToolResult(call, .ok)], content: [.image(picture(9), note: nil)]))
    }
    let story = text(
      LocalGenerationRequest(
        messages: LocalPrompt(format: .guiOwl).messages(for: request(conversation))))
    #expect(story.contains("(35 earlier steps)\nStep36: Wait 36."))
    #expect(story.contains("Step60: Wait 60.") && !story.contains("Step35:"))
    #expect(!story.contains("OK"))
  }

  @Test func theChosenModelOrAnyOther() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    func spec(_ id: String, isDefault: Bool) -> LocalModelSpec {
      var spec = Self.spec
      spec.id = id
      spec.displayName = id
      spec.isDefault = isDefault
      spec.files = [
        ModelFile(
          path: "w.gguf", url: URL(filePath: "/x"), sha256: String(repeating: "0", count: 64),
          bytes: 3)
      ]
      return spec
    }
    let installer = ModelInstaller(
      lock: ModelsLock(models: [spec("big", isDefault: true), spec("small", isDefault: false)]),
      folder: folder)
    let settings = InMemorySettingsStore()
    let runtime = AddressedRuntime()
    let models = LocalModels(settings: settings, installer: installer, runtime: runtime)
    let byTools: LocalModels.ByTools = { _, _ in MockProvider(respond: { _ in .done("") }) }
    await #expect(throws: ProviderError.localModelNotReady("No local model is installed.")) {
      try await models.provider(byTools: byTools)
    }
    let place = folder.appending(path: "small")
    try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    try Data("abc".utf8).write(to: place.appending(path: "w.gguf"))
    let descriptor = try await models.provider(byTools: byTools).descriptor
    #expect(
      descriptor.displayName == "small" && descriptor.engine == .local && !descriptor.isMetered)
    #expect(runtime.loads.value.isEmpty, "nothing is loaded before it's needed")
  }

  private final class AddressedRuntime: LocalRuntime, Reachable {
    let loads = Locked<[String]>([])
    var isLoaded: Bool { !loads.value.isEmpty }
    func load(_ model: LocalModelSpec, at folder: URL, adapters: [URL]) async throws {
      loads.update { $0.append(model.id) }
    }
    func unload() async { loads.value = [] }
    func generate(
      _ request: LocalGenerationRequest
    ) -> AsyncThrowingStream<LocalGenerationEvent, any Error> {
      AsyncThrowingStream { $0.finish() }
    }
    func residentMegabytes() async -> Int? { nil }
    func place() async throws -> (base: URL, key: String?) {
      (URL(string: "http://127.0.0.1:4711/v1")!, "k")
    }
  }

  /// Models that call tools are loaded when the first request goes out, and leave the memory when asked to.
  @Test func aModelWithToolsIsLoadedWhenItIsNeeded() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    var spec = Self.spec
    (spec.id, spec.actionFormat, spec.isDefault) = ("tools", .tools, true)
    spec.files = [
      ModelFile(
        path: "w.gguf", url: URL(filePath: "/x"), sha256: String(repeating: "0", count: 64),
        bytes: 3)
    ]
    let place = folder.appending(path: "tools")
    try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    try Data("abc".utf8).write(to: place.appending(path: "w.gguf"))
    let runtime = AddressedRuntime()
    let models = LocalModels(
      settings: InMemorySettingsStore(),
      installer: ModelInstaller(lock: ModelsLock(models: [spec]), folder: folder), runtime: runtime)
    let found = Locked<LocalModels.Place?>(nil)
    _ = try await models.provider { _, place in
      found.value = place
      return MockProvider(respond: { _ in .done("") })
    }
    #expect(!runtime.isLoaded)
    let ask = try #require(found.value)
    let address = try await ask()
    #expect(address.base.port == 4711 && address.key == "k" && runtime.loads.value == ["tools"])
    await models.unload()
    #expect(!runtime.isLoaded)
  }
}
