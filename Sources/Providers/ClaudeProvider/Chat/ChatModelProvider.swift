import Foundation
import Synchronization
import WingsuitCore

/// Any other company's models, or a server on this Mac, over the chat-completions interface.
///
/// Services differ in small things: how the length of a reply is limited, whether effort can be chosen. The first
/// refusal that names such a field is taken at its word, and the request goes out again without it.
public final class ChatModelProvider: ModelProvider {
  public let descriptor: ProviderDescriptor
  private let endpoint: CustomEndpoint
  private let key: String?
  /// Set when the user's ChatGPT plan pays.
  private let account: ChatGPTAccount?
  /// Where a line can be kept open. Nil asks with a request each time.
  private let line: URL?
  private let isFast: Bool
  /// Where the small model on this Mac answers, once it's loaded. Such a model gets short requests (`SmallModel`).
  private let place: Place?
  /// It was trained for this app, so it's asked without rules and answers in `ShortLines`.
  private let isTrained: Bool
  private let session: URLSession
  private let retries: ReplyRetries
  private let habits = Mutex(Habits())
  private let warmedAt = Mutex<MonotonicTime?>(nil)
  /// How many add-ons the server on this Mac has loaded. Asked once for each server.
  private let addOns = Mutex<(base: URL, count: Int)?>(nil)
  /// The page a model on this Mac is reading, or has read, before anybody has asked.
  private let ahead = Mutex<(page: Data?, work: Task<Void, any Error>?)>((nil, nil))

  private struct Habits {
    var limit = "max_completion_tokens"
    var takesEffort = true
    var takesUsage = true

    /// Whether there's another way to ask.
    mutating func learn(from message: String) -> Bool {
      let words = message.lowercased()
      if takesEffort, words.contains("reasoning") || words.contains("effort") {
        takesEffort = false
      } else if takesUsage, words.contains("stream_options") || words.contains("include_usage") {
        takesUsage = false
      } else if limit == "max_completion_tokens", words.contains("max_completion_tokens") {
        limit = "max_tokens"
      } else if limit == "max_tokens", words.contains("max_tokens") {
        limit = ""
      } else {
        return false
      }
      return true
    }
  }

  /// Reads the key once, bound to the address it was saved for.
  public convenience init(endpoint: CustomEndpoint, secrets: any SecretStoring) throws {
    guard CustomEndpoint.isAllowed(endpoint.baseURL) else {
      throw ProviderError.badRequest("The address isn't secure.")
    }
    let key = BoundKey.key(in: try secrets.read(.customEndpointKey), for: endpoint.baseURL)
    guard key != nil || endpoint.isLoopback else { throw ProviderError.missingCredential }
    self.init(endpoint: endpoint, key: key)
  }

  /// With the user's ChatGPT plan instead of a key.
  public convenience init(endpoint: CustomEndpoint, account: ChatGPTAccount, isFast: Bool = true) {
    self.init(
      endpoint: endpoint, key: nil, account: account,
      line: URL(string: "wss://api.openai.com/v1/responses"), isFast: isFast)
  }

  public typealias Place = @Sendable () async throws -> (base: URL, key: String?)

  /// A small model that the app itself runs on this Mac.
  public convenience init(
    onThisMac model: String, name: String, isTrained: Bool = false, place: @escaping Place
  ) {
    self.init(
      endpoint: CustomEndpoint(
        baseURL: URL(string: "http://127.0.0.1/v1")!, model: model, contextTokens: 16_000),
      key: nil, place: place, isTrained: isTrained, name: name)
  }

  init(
    endpoint: CustomEndpoint, key: String?, account: ChatGPTAccount? = nil, line: URL? = nil,
    isFast: Bool = false, place: Place? = nil, isTrained: Bool = false, name: String? = nil,
    retries: ReplyRetries = ReplyRetries()
  ) {
    self.endpoint = endpoint
    self.key = key
    self.account = account
    self.line = line
    self.isFast = isFast
    self.place = place
    self.isTrained = isTrained
    self.retries = retries
    descriptor = ProviderDescriptor(
      id: ChatMessages.providerID, engine: place == nil ? .custom : .local,
      displayName: name ?? endpoint.name,
      supportsKeyframes: false, isMetered: !endpoint.isFree)
    let configuration = URLSessionConfiguration.ephemeral
    configuration.urlCache = nil
    configuration.httpCookieStorage = nil
    configuration.timeoutIntervalForRequest = 90
    configuration.timeoutIntervalForResource = 600
    configuration.networkServiceType = .responsiveData
    configuration.httpAdditionalHeaders = [
      "User-Agent": AppIdentity.name, "Accept-Language": "en",
    ]
    if endpoint.isLoopback { configuration.connectionProxyDictionary = [:] }
    session = URLSession(
      configuration: configuration, delegate: ChatRedirects(), delegateQueue: nil)
  }

  deinit { session.finishTasksAndInvalidate() }

  // MARK: Models and prices

  /// Opens the connection with a free question.
  public func warmUp() async throws {
    if let place {
      _ = try await place()
      return
    }
    let isWarm = warmedAt.withLock { $0.map { MonotonicTime.now() - $0 < .seconds(60) } ?? false }
    guard !isWarm else { return }
    // One service's list of models is a megabyte. It has something shorter to ask for.
    let path = ModelService.at(endpoint.baseURL)?.id == "openrouter" ? "key" : "models"
    do {
      var request = try await request(path)
      request.timeoutInterval = 10
      let (body, response) = try await session.data(for: request)
      warmedAt.withLock { $0 = .now() }
      if (response as? HTTPURLResponse)?.statusCode == 401 { throw ProviderError.invalidCredential }
      _ = body
    } catch let error as ProviderError {
      throw error
    } catch { throw ProviderError.network(error.localizedDescription) }
  }

  /// Opens the line and has the instructions and tools read, while the user is still talking. Costs nothing.
  public func readAhead(_ request: ModelRequest) async throws -> UsageEvent? {
    if place != nil {
      // Whoever is asked first reads first.
      let skills: [SmallModel.Skill?] = await hasTwoParts() ? [.moves, .screen] : [nil]
      let pages = skills.map {
        SmallModel.beginning(
          request, model: endpoint.model, form: isTrained ? .short : .full, skill: $0
        ).serialized()
      }
      let work: Task<Void, any Error>? = ahead.withLock { ahead in
        guard ahead.page != pages[0] else { return nil }
        ahead.work?.cancel()
        let work = Task { [weak self] in
          for page in pages { _ = try await self?.receive(page) { _ in } }
        }
        ahead = (pages[0], work)
        return work
      }
      try await work?.value
      return nil
    }
    guard let account, let line else { return nil }
    let asked = body(request, ChatMessages.all(for: request))
    await account.lines.prepare(asked, at: line, token: try await account.token())
    return nil
  }

  public func availableModels() async throws -> [ModelInfo] {
    [ModelInfo(id: endpoint.model, displayName: endpoint.model)]
  }

  public func model(for speed: ModelSpeed, override: String?) async -> String { model(override) }

  /// A plan has several models, a key was given for one.
  private func model(_ override: String?) -> String {
    account == nil ? endpoint.model : override ?? endpoint.model
  }

  public func cost(of usage: TokenUsage, model: String) -> Double {
    endpoint.price?.cost(of: usage) ?? 0
  }

  // MARK: Replies

  public func stream(
    _ request: ModelRequest
  ) -> AsyncThrowingStream<ModelStreamEvent, any Error> {
    AsyncThrowingStream { continuation in
      let task = Task(priority: .userInitiated) {
        do {
          try await run(request) { continuation.yield($0) }
          continuation.finish()
        } catch { continuation.finish(throwing: error) }
      }
      continuation.onTermination = { reason in
        if case .cancelled = reason { task.cancel() }
      }
    }
  }

  /// What a trained model has learned can come in two add-ons, and each request goes to one of them.
  private func hasTwoParts() async -> Bool {
    guard isTrained, let here = try? await place?() else { return false }
    if let known = addOns.withLock({ $0 }), known.base == here.base { return known.count > 1 }
    var request = URLRequest(
      url: here.base.deletingLastPathComponent().appending(path: "lora-adapters"))
    request.timeoutInterval = 5
    if let key = here.key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
    guard let (data, response) = try? await session.data(for: request),
      (response as? HTTPURLResponse)?.statusCode == 200
    else { return false }
    let count = (try? JSONValue(parsing: data))?.arrayValue?.count ?? 0
    addOns.withLock { $0 = (here.base, count) }
    return count > 1
  }

  private func run(_ request: ModelRequest, deliver: (ModelStreamEvent) -> Void) async throws {
    let isSmall = place != nil && request.includesComputerTools
    // It stops where it is, and what has been read by then counts.
    if place != nil {
      ahead.withLock { ahead in
        ahead.work?.cancel()
        ahead = (nil, nil)
      }
    }
    let form = isSmall ? SmallModel.form(for: request, isTrained: isTrained) : .full
    let messages =
      isSmall ? SmallModel.messages(for: request, form: form) : ChatMessages.all(for: request)
    let isDouble = place == nil ? false : await hasTwoParts()
    var skill = isDouble && form == .short ? SmallModel.firstSkill(for: request) : nil
    let hasMoved = skill == .moves && SmallModel.hasMoved(request)
    var reader = isSmall ? SmallModel.Reader(request) : nil
    /// What a small model leaves out is filled in before anybody acts on it.
    func complete(_ event: ModelStreamEvent) -> ModelStreamEvent {
      switch event {
      case .toolCall(let call): return .toolCall(reader?.read(call) ?? call)
      case .finished(var turn) where isSmall:
        var again = SmallModel.Reader(request)
        turn.toolCalls = turn.toolCalls.map { again.read($0) }
        return .finished(turn)
      default: return event
      }
    }
    var failures = 0
    while true {
      try Task.checkCancellation()
      var asked =
        isSmall
        ? SmallModel.body(
          request, model: endpoint.model, form: form, isTrained: isTrained, skill: skill)
        : body(request, messages)
      // With two of them none is on by itself.
      if isDouble, !isSmall, var whole = asked.objectValue {
        whole["lora"] = .array([.object(["id": 0, "scale": 1])])
        asked = .object(whole)
      }
      let body = asked.serialized()
      var reply = ChatReply(model: model(request.modelOverride), turn: request.turn)
      let pictures = Self.pictures(in: messages)
      func spent() -> TokenUsage {
        reply.usage(sent: body.count - pictures.bytes, pictures: pictures.count)
      }
      let failure: ProviderError
      var lines = ShortLines()
      // Held back until the first word has said whose business it is.
      var (held, beginning, isDecided, isForTheOther) = ([JSONValue](), "", skill != .moves, false)
      do {
        try await receive(asked, body) { chunk throws(ProviderError) in
          held.append(chunk)
          if !isDecided {
            let choice = chunk["choices"]?[0]
            beginning += choice?["delta"]?["content"]?.stringValue ?? ""
            let isMove = SmallModel.Skill.isMove(
              beginning, isOver: choice?["finish_reason"]?.stringValue != nil, mayFinish: hasMoved)
            guard let isMove else { return }
            guard isMove else {
              isForTheOther = true
              throw ProviderError.streamInterrupted("It's about something on the screen.")
            }
            isDecided = true
          }
          let isShort = form == .short
          for chunk in held {
            let chunk = isShort ? lines.translate(chunk) : chunk
            for event in try reply.ingest(chunk, callsAreWhole: isShort) {
              deliver(complete(event))
            }
          }
          held = []
        }
        for event in reply.end() { deliver(complete(event)) }
        deliver(.usage(spent()))
        deliver(complete(.finished(reply.finished())))
        warmedAt.withLock { $0 = .now() }
        return
      } catch let error as ProviderError {
        if isForTheOther {
          skill = .screen
          continue
        }
        failure = error
      } catch {
        try Task.checkCancellation()
        failure =
          reply.hasStarted
          ? .streamInterrupted("The connection broke off.") : .network(error.localizedDescription)
      }
      try Task.checkCancellation()
      if reply.hasStarted { deliver(.usage(spent())) }
      // Calls that went out may have run. A second reply could run them again.
      guard reply.calls.isEmpty else {
        throw ProviderError.streamInterrupted("The connection broke off.")
      }
      if case .badRequest(let message) = failure, habits.withLock({ $0.learn(from: message) }) {
        continue
      }
      guard failure.isTransient, failures < retries.limit,
        let delay = retries.delay(afterFailures: failures, failure)
      else { throw failure }
      failures += 1
      try await retries.sleep(delay)
    }
  }

  private func body(_ request: ModelRequest, _ messages: [JSONValue]) -> JSONValue {
    let habits = habits.withLock { $0 }
    var object: [String: JSONValue] = [
      "model": .string(model(request.modelOverride)), "messages": .array(messages), "stream": true,
    ]
    let tools =
      (request.includesComputerTools ? ComputerFunctions.all : [])
      + request.tools.map(ComputerFunctions.function)
    if !tools.isEmpty { object["tools"] = .array(tools) }
    if !habits.limit.isEmpty { object[habits.limit] = .int(request.maxOutputTokens) }
    if habits.takesUsage { object["stream_options"] = .object(["include_usage": true]) }
    if habits.takesEffort { object["reasoning_effort"] = .string(request.effort.rawValue) }
    let chat = JSONValue.object(object)
    return account == nil ? chat : ResponsesShape.body(chat, isFast: isFast)
  }

  private static func pictures(in messages: [JSONValue]) -> (count: Int, bytes: Int) {
    var (count, bytes) = (0, 0)
    for message in messages {
      for part in message["content"]?.arrayValue ?? [] {
        guard let url = part["image_url"]?["url"]?.stringValue else { continue }
        count += 1
        bytes += url.utf8.count
      }
    }
    return (count, bytes)
  }

  private func request(_ path: String) async throws -> URLRequest {
    let here = try await place?()
    var request = URLRequest(url: (here?.base ?? endpoint.baseURL).appending(path: path))
    let token = here == nil ? try await account?.token() : nil
    if let key = here?.key ?? token ?? key {
      request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
    }
    return request
  }

  /// Over the open line if there is one, and otherwise with a request.
  private func receive(
    _ asked: JSONValue, _ body: Data, _ take: (JSONValue) throws(ProviderError) -> Void
  ) async throws {
    guard let account, let line else { return try await receive(body, take) }
    do {
      var reader = ResponsesReader()
      var isFinished = false
      for try await event in try await account.lines.ask(asked, at: line, token: account.token()) {
        if let failure = ResponsesShape.failure(event, status: 200) { throw failure }
        guard let chunk = reader.chunk(event) else { continue }
        try take(chunk)
        if chunk["choices"]?[0]?["finish_reason"]?.stringValue != nil { isFinished = true }
      }
      try Task.checkCancellation()
      guard isFinished else { throw ProviderError.streamInterrupted("The reply ended early.") }
    } catch is ResponsesLines.Unavailable {
      Log.provider.notice("no open line, asking with a request")
      try await receive(body, take)
    }
  }

  private func receive(
    _ body: Data, _ take: (JSONValue) throws(ProviderError) -> Void
  ) async throws {
    var post = try await request(account == nil ? "chat/completions" : "responses")
    post.httpMethod = "POST"
    post.httpBody = body
    post.setValue("application/json", forHTTPHeaderField: "Content-Type")
    post.setValue("text/event-stream", forHTTPHeaderField: "Accept")
    post.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
    let (bytes, response) = try await session.bytes(for: post)
    guard let response = response as? HTTPURLResponse else {
      throw ProviderError.network("No answer.")
    }
    guard response.statusCode == 200 else {
      var body = Data()
      for try await byte in bytes where body.count < 1 << 16 { body.append(byte) }
      throw Self.failure(response, body)
    }
    // Whoever has heard enough doesn't let it talk to the end.
    var hasHeardEnough = true
    defer { if hasHeardEnough { bytes.task.cancel() } }
    var isFinished = false
    var reader = ResponsesReader()
    var line: [UInt8] = []
    for try await byte in bytes {
      guard byte == UInt8(ascii: "\n") else {
        line.append(byte)
        continue
      }
      defer { line.removeAll(keepingCapacity: true) }
      guard line.starts(with: "data:".utf8) else { continue }
      let data = Data(line.dropFirst(5))
      if String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        == "[DONE]"
      {
        hasHeardEnough = false
        return
      }
      guard var chunk = try? JSONValue(parsing: data) else { continue }
      if account != nil {
        if let failure = ResponsesShape.failure(chunk, status: 200) { throw failure }
        guard let same = reader.chunk(chunk) else { continue }
        chunk = same
      }
      try take(chunk)
      if chunk["choices"]?[0]?["finish_reason"]?.stringValue != nil { isFinished = true }
    }
    hasHeardEnough = false
    // Without a word that it's over, part of it may be missing.
    guard isFinished else { throw ProviderError.streamInterrupted("The reply ended early.") }
  }

  private static func failure(_ response: HTTPURLResponse, _ body: Data) -> ProviderError {
    var value = try? JSONValue(parsing: body)
    // One service wraps its errors in a list.
    if let first = value?[0] { value = first }
    if let failure = ResponsesShape.failure(value, status: response.statusCode) { return failure }
    let message =
      value?["error"]?["message"]?.stringValue ?? value?["message"]?.stringValue
      ?? value?["error"]?.stringValue ?? ""
    let wait = response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init)
    Log.provider.error("another service answered HTTP \(response.statusCode)")
    return ChatFailure.error(
      status: response.statusCode, message: String(message.prefix(500)),
      retryAfter: wait.map { .seconds($0) })
  }

  // MARK: Long conversations

  public func compactionAdvice(
    for conversation: Conversation, lastUsage: TokenUsage?
  ) -> CompactionAdvice {
    let size = ConversationSize(conversation)
    let tokens = min(
      lastUsage.map { $0.promptTokens + $0.output } ?? size.tokenEstimate, size.tokenCeiling)
    let room = endpoint.contextTokens ?? 128_000
    guard CompactionPolicy.cut(in: conversation.items) != nil else { return .unnecessary }
    if tokens >= room * 3 / 4 { return .required }
    // Services charge for the whole conversation again with each step.
    return tokens >= min(60_000, room / 2) || size.pictureBytes >= 6_000_000
      ? .recommended : .unnecessary
  }

  /// Keeps what was said and done and leaves out the old pictures. Free, and at once.
  public func compact(_ request: ModelRequest) async throws -> (Conversation, TokenUsage) {
    var conversation = request.conversation
    guard let cut = CompactionPolicy.cut(in: conversation.items) else {
      return (conversation, TokenUsage())
    }
    let summary = conversation.prefix(cut).transcript
    conversation.compact(
      first: cut,
      into: CompactedHistory(
        providerID: ChatMessages.providerID, rawContent: Data(), summary: summary))
    return (conversation, TokenUsage())
  }
}

/// Following a redirect would send the key and the screen to someone else.
private final class ChatRedirects: NSObject, URLSessionTaskDelegate, Sendable {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
  ) async -> URLRequest? { nil }
}
