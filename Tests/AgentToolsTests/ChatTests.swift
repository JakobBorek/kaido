import Foundation
import Testing
import WingsuitCore
import WingsuitMocks
@testable import AgentTools

struct ChatStoreTests {
  @Test func retentionIsOptInFilesArePrivateAndDeletionPersists() async throws {
    let fixture = try FileFixture()
    defer { try? fixture.remove() }
    let folder = fixture.home.appending(path: "Chats")
    let settings = InMemorySettingsStore()
    func newStore() -> ChatStore {
      ChatStore(settings: settings, safety: MockSafety(), directory: folder)
    }
    let memory = newStore()
    let chat = ChatTranscript(title: "Sample", messages: [.init(role: .user, text: "Hi")])
    try await memory.save(chat)
    #expect(await memory.conversations() == [chat])
    #expect(!FileManager.default.fileExists(atPath: folder.path))
    settings.update { $0.keepsSessionLogs = true }
    let store = newStore()
    try await store.save(chat)
    let target = folder.appending(path: chat.id.uuidString + ".json")
    let attributes = try FileManager.default.attributesOfItem(atPath: target.path)
    #expect(attributes[.posixPermissions] as? Int == 0o600)
    var edit = chat
    edit.title = "Updated"
    edit.messages.append(.init(role: .assistant, text: "Reply"))
    try await store.save(edit)
    let other = ChatTranscript(title: "Secret", messages: [.init(role: .user, text: "secret")])
    try await store.save(other)
    let saved = try String(
      contentsOf: folder.appending(path: other.id.uuidString + ".json"), encoding: .utf8)
    #expect(!saved.lowercased().contains("secret"))
    let bad = folder.appending(path: UUID().uuidString + ".json")
    try Data("invalid".utf8).write(to: bad)
    let link = folder.appending(path: UUID().uuidString + ".json")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
    let restored = await newStore().conversations()
    #expect(restored.count == 2 && restored.contains(edit))
    try await store.delete(other.id)
    try await store.delete(other.id)
    #expect(await newStore().conversations() == [edit])
    settings.update { $0.keepsSessionLogs = false }
    let before = try Data(contentsOf: target)
    try await store.save(chat)
    #expect(try Data(contentsOf: target) == before)
    try await store.delete(chat.id)
    #expect(!FileManager.default.fileExists(atPath: target.path))
  }

  @Test func concurrentSavesAreIndependent() async throws {
    let store = ChatStore(settings: InMemorySettingsStore(), safety: MockSafety())
    try await withThrowingTaskGroup(of: Void.self) { group in
      for i in 0..<32 { group.addTask { try await store.save(ChatTranscript(title: "Chat \(i)")) } }
      try await group.waitForAll()
    }
    #expect(await store.conversations().count == 32)
  }
}

@MainActor
struct ChatTests {
  let transcript = ChatTranscript(
    title: "Garden layout",
    messages: [
      .init(role: .user, text: "Choose two herbs."),
      .init(role: .assistant, text: "Mint and thyme."),
    ])
  let agent = MockAgentController()
  let store = MockChatStore()

  @Test func followUpIsPlainTextChargedOnceAndRetained() async throws {
    let provider = MockProvider([MockTurn(text: "**Thyme** prefers sun.")])
    let dependencies = AgentDependencies.mock(provider: provider)
    let model = ChatModel(
      dependencies: dependencies, agent: agent, store: store, budgetNotice: { nil })
    model.open(transcript)
    await model.waitForUpdates()
    model.draft = "Which likes sun?"
    model.send()
    model.send()
    await model.waitForUpdates()
    #expect(model.current?.messages.count == 4 && model.problem == nil)
    #expect(provider.requests.value.count == 1)
    let request = try #require(provider.requests.value.first)
    #expect(!request.includesComputerTools && request.tools.isEmpty)
    #expect(request.conversation.items.count == 3)
    let previous = try #require(request.conversation.lastAssistantTurn)
    #expect(
      previous.text == "Mint and thyme." && previous.rawContent.isEmpty
        && previous.toolCalls.isEmpty)
    let usage = try #require(dependencies.usage as? MockUsageTracker)
    #expect(usage.recorded.value.count == 1)
    #expect(usage.recorded.value.first?.taskID.uuid == transcript.id)
    model.open(transcript)
    await model.waitForUpdates()
    #expect(model.current?.messages.last?.text == "**Thyme** prefers sun.")
    model.delete(transcript.id)
    await model.waitForUpdates()
    #expect(model.chats.isEmpty && model.current == nil)
    #expect(await store.conversations().isEmpty)
  }

  @Test func switchingDuringStreamingCancelsWithoutCommittingAPartialTurn() async throws {
    let provider = MockProvider([
      MockTurn(
        text: "partial", actions: [.taskDone(summary: "ignored")],
        delayBetweenCalls: .seconds(60))
    ])
    let model = ChatModel(
      dependencies: .mock(provider: provider), agent: agent, store: store, budgetNotice: { nil })
    model.open(transcript)
    await model.waitForUpdates()
    model.draft = "A draft"
    model.send()
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while model.pending != "partial" && ContinuousClock.now < deadline { await Task.yield() }
    #expect(model.pending == "partial")
    model.newChat()
    #expect(model.current == nil && model.pending == nil)
    model.focus(transcript.id)
    #expect(model.draft == "A draft")
    #expect(model.current == transcript)
    #expect(await store.conversations() == [transcript])
  }

  @Test func privateTextAndBudgetPauseBlockRequests() async throws {
    let provider = MockProvider()
    let dependencies = AgentDependencies.mock(provider: provider)
    let model = ChatModel(
      dependencies: dependencies, agent: agent, store: store, budgetNotice: { nil })
    model.draft = "secret"
    model.send()
    #expect(model.problem != nil)
    let tracker = try #require(dependencies.usage as? MockUsageTracker)
    tracker.notices.value = [BudgetNotice(percent: 50, kind: .pauseAndAsk)]
    model.draft = "Wait"
    model.send()
    await model.waitForUpdates()
    #expect(model.problem?.contains("budget") == true && model.draft == "Wait")
    #expect(provider.requests.value.isEmpty)
  }

  @Test func localNeverFallsBackToMeteredAndErrorsKeepTheDraft() async {
    let provider = MockProvider()
    let dependencies = AgentDependencies.mock(provider: provider)
    dependencies.settings.update { $0.engine = .local }
    let model = ChatModel(
      dependencies: dependencies, agent: agent, store: store, budgetNotice: { nil })
    model.draft = "Local question"
    model.send()
    await model.waitForUpdates()
    #expect(provider.requests.value.isEmpty && model.draft == "Local question")
    #expect(model.problem != nil && model.chats.isEmpty)
  }

  @Test func markdownAndUnsafeLinks() {
    let blocks = ChatMarkdown.blocks(
      """
      ## Title

      - **Strong**
      - [Unknown](file:///invalid)

      | A | B |
      | --- | --- |
      | 1 | 2 |

      ___

      > Text

      ~~~
      a = b
      ~~~
      """)
    #expect(blocks.contains { if case .heading(_, 2) = $0 { true } else { false } })
    #expect(
      blocks.contains {
        if case .table(let rows) = $0 { rows.count == 2 && rows.first?.count == 2 } else { false }
      })
    #expect(
      blocks.contains { if case .code(let text) = $0 { text.contains("a = b") } else { false } })
    #expect(blocks.contains { if case .quote = $0 { true } else { false } })
    let items = blocks.compactMap { block -> AttributedString? in
      if case .item(let text, _) = block { return text }
      return nil
    }
    #expect(items.count == 2)
    #expect(items.last?.runs.allSatisfy { $0.link == nil } == true)
  }
}
