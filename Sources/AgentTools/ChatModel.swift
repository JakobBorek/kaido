import Foundation
import Observation
import WingsuitCore

/// Rebuild only visible words. Even if the source task used tools, none of its tool results,
/// reasoning blocks, screenshots or provider-specific bytes enter the new conversation.
enum ChatHistory {
  static func conversation(_ messages: [ChatTranscript.Message]) -> Conversation {
    var history = Conversation()
    var group: [String] = []
    var role: ChatTranscript.Message.Role?
    func flush() {
      guard let role, !group.isEmpty else { return }
      let line = group.joined(separator: "\n\n")
      if role == .user {
        history.append(UserTurn(content: [.instruction(line)]))
      } else if history.items.isEmpty {
        history.append(UserTurn(content: [.context(line)]))
      } else {
        history.append(
          AssistantTurn(
            providerID: "wingsuit.plain-text", model: "",
            rawContent: Data(), text: line, toolCalls: [], stopReason: .endTurn))
      }
      group.removeAll()
    }
    for message in messages where !message.text.isEmpty {
      if role != message.role { flush(); role = message.role }
      group.append(message.text)
    }
    flush()
    return history
  }
}

@MainActor @Observable
final class ChatModel {
  private let store: any ChatStoring
  private let dependencies: AgentDependencies
  private let agent: any AgentControlling
  private let budgetNotice: @MainActor () -> BudgetNotice?
  private var drafts: [UUID: String] = [:]
  @ObservationIgnored private var load: Task<Void, Never>?
  @ObservationIgnored private var work: Task<Void, Never>?
  @ObservationIgnored private var settingsWatch: Task<Void, Never>?
  @ObservationIgnored private var writes: Task<Void, Never>?
  var chats: [ChatTranscript] = []
  var selected: UUID?
  var draft = ""
  var outgoing: String?
  var pending: String?
  var problem: String?
  var isLoading = false
  var keepsHistory: Bool
  var current: ChatTranscript? { chats.first { $0.id == selected } }
  var canSend: Bool {
    pending == nil && !isLoading && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  init(
    dependencies: AgentDependencies, agent: any AgentControlling, store: any ChatStoring,
    budgetNotice: @escaping @MainActor () -> BudgetNotice?
  ) {
    self.dependencies = dependencies
    self.agent = agent
    self.store = store
    self.budgetNotice = budgetNotice
    keepsHistory = dependencies.settings.current.keepsSessionLogs
    let updates = dependencies.settings.changes()
    settingsWatch = Task { [weak self] in
      for await settings in updates {
        self?.keepsHistory = settings.keepsSessionLogs
      }
    }
  }

  isolated deinit {
    settingsWatch?.cancel()
    work?.cancel()
    load?.cancel()
  }

  func open(_ source: ChatTranscript) { open([source]) }

  /// Adds what the agent did to what was kept, and opens the newest of it.
  func open(_ sources: [ChatTranscript]) {
    stop()
    load?.cancel()
    isLoading = true
    let previous = writes
    load = Task { [weak self, store] in
      await previous?.value
      let history = await store.conversations()
      guard let self, !Task.isCancelled else { return }
      isLoading = false
      chats = history
      // The newest last, so it ends up on top.
      for source in sources.reversed() { add(source, to: history) }
      focus(sources.isEmpty ? selected ?? history.first?.id : chats.first?.id)
    }
  }

  private func add(_ source: ChatTranscript, to history: [ChatTranscript]) {
    var chat = source
    if dependencies.safety.containsSecret(chat.title) != nil { chat.title = "Conversation" }
    for i in chat.messages.indices
    where dependencies.safety.containsSecret(chat.messages[i].text) != nil {
      chat.messages[i].text = "Private information removed."
    }
    // Opening the same task again must not discard follow-up messages.
    if let saved = history.first(where: { $0.id == chat.id }) {
      let visible = chat.messages.map(\.text)
      if saved.messages.map(\.text).starts(with: visible) {
        chat = saved
      } else if !visible.starts(with: saved.messages.map(\.text)) {
        chat.id = UUID()
      }
    }
    put(chat)
  }

  func focus(_ id: UUID?) {
    if selected == id { return }
    stop()
    if let selected { drafts[selected] = draft }
    selected = id
    draft = id.flatMap { drafts[$0] } ?? ""
    problem = nil
  }

  func newChat() {
    stop()
    focus(nil)
    draft = ""
    problem = nil
  }

  func delete(_ id: UUID) {
    if selected == id { focus(nil) }
    drafts[id] = nil
    guard let removed = chats.first(where: { $0.id == id }) else { return }
    chats.removeAll { $0.id == id }
    enqueue(
      { try await $0.delete(id) },
      failed: { model in
        if !model.chats.contains(where: { $0.id == id }) { model.chats.append(removed) }
        model.problem = "Couldn’t delete this conversation. Please try again."
      })
  }

  private func put(_ chat: ChatTranscript) {
    chats.removeAll { $0.id == chat.id }
    chats.insert(chat, at: 0)
    enqueue(
      { try await $0.save(chat) },
      failed: { model in
        model.problem = "Couldn’t save this conversation on your Mac."
      })
  }

  /// Keep store operations ordered across asynchronous completions and quick delete/reopen.
  private func enqueue(
    _ operation: @escaping @Sendable (any ChatStoring) async throws -> Void,
    failed: @escaping @MainActor (ChatModel) -> Void
  ) {
    let previous = writes
    writes = Task { [weak self, store] in
      await previous?.value
      do { try await operation(store) } catch { if let self { failed(self) } }
    }
  }

  func stop() {
    work?.cancel()
    work = nil
    if let outgoing, draft.isEmpty { draft = outgoing }
    outgoing = nil
    pending = nil
  }

  func close() {
    load?.cancel()
    isLoading = false
    stop()
  }

  func send() {
    guard canSend else { return }
    let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard dependencies.safety.containsSecret(text) == nil else {
      problem = TextReply.Failure.privateText.rawValue
      return
    }
    let configuration = dependencies.settings.current
    problem = nil
    outgoing = text
    draft = ""
    pending = ""
    work = Task { [weak self] in
      guard let self else { return }
      defer {
        if !Task.isCancelled {
          if let outgoing, draft.isEmpty { draft = outgoing }
          outgoing = nil
          pending = nil
          work = nil
        }
      }
      do {
        try await respond(to: text, configuration: configuration)
      } catch {
        guard !Task.isCancelled else { return }
        problem =
          (error as? TextReply.Failure)?.rawValue
          ?? "Couldn’t get a reply. Check your engine in Settings and try again."
        if draft.isEmpty { draft = text }
      }
    }
  }

  private func respond(to text: String, configuration: WingsuitSettings) async throws {
    guard !dependencies.session.suspended else { throw TextReply.Failure.unavailable }
    let provider = try await dependencies.provider(configuration.engine)
    let descriptor = provider.descriptor
    guard
      descriptor.engine == configuration.engine
        || (descriptor.engine == .local && !descriptor.isMetered)
    else { throw TextReply.Failure.unavailable }
    if descriptor.isMetered {
      try Task.checkCancellation()
      guard configuration.isPaid, budgetNotice()?.kind != .pauseAndAsk,
        budgetNotice()?.kind != .exhausted, await checkSpending()
      else {
        try Task.checkCancellation()
        problem = "Check your weekly budget in \(AppIdentity.name) before continuing."
        return
      }
    }
    try Task.checkCancellation()
    guard !dependencies.session.suspended,
      configuration.engine == dependencies.settings.current.engine
    else { throw TextReply.Failure.unavailable }
    var chat = current ?? ChatTranscript(title: String(text.prefix(56)))
    chat.messages.append(.init(role: .user, text: text))
    let request = TextReply.makeRequest(
      ChatHistory.conversation(chat.messages),
      provider: provider, settings: configuration, speed: configuration.modelSpeed,
      turn: chat.messages.filter { $0.role == .user }.count)
    let answer = try await TextReply.stream(
      request, provider: provider, billTo: TaskID(chat.id),
      charge: { [weak self] event in await self?.record(event) },
      update: { [weak self] delta in await self?.receive(delta) })
    try Task.checkCancellation()
    guard !dependencies.session.suspended else { throw CancellationError() }
    guard dependencies.safety.containsSecret(answer) == nil else {
      throw TextReply.Failure.privateText
    }
    chat.messages.append(.init(role: .assistant, text: answer))
    selected = chat.id
    outgoing = nil
    put(chat)
  }

  private func receive(_ delta: String) {
    guard !Task.isCancelled, !dependencies.session.suspended else { return }
    pending?.append(delta)
  }

  private func record(_ event: UsageEvent) async {
    guard event.costUSD > 0 else { return }
    await dependencies.usage.record(event)
    _ = await checkSpending()
  }

  private func checkSpending() async -> Bool {
    let snapshot = await dependencies.usage.snapshot()
    dependencies.events.send(.usage(snapshot))
    if let notice = await dependencies.usage.checkBudget() {
      dependencies.events.send(.budgetNotice(notice))
      if notice.kind != .banner {
        await dependencies.voice.stopListening()
        for task in await agent.tasks() where !task.state.isTerminal {
          if notice.kind == .exhausted {
            await agent.stop(task.id, cause: .budgetExhausted)
          } else {
            await agent.pause(task.id, reason: .budget)
          }
        }
        return false
      }
    }
    return snapshot.fractionUsed < 1
  }

  func waitForUpdates() async {
    await load?.value
    await work?.value
    await writes?.value
  }
}
