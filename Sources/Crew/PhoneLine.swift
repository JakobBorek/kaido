import Foundation
import WingsuitCore

/// Kaido's own account on the user's phone: a Telegram bot that belongs to the user. It sends news and pictures, asks with real buttons, and hears what's
/// written back. Only one chat counts, the one that has shown the code from Settings. Whoever else finds the bot is ignored.
public actor PhoneLine: PhoneTalking, PhoneConnecting {
  /// What Telegram needs to be told. The key is a password: it's never logged and never part of an error.
  public struct Account: Sendable, Hashable {
    public var key: String
    /// The chat with the user. Nil until they've pressed Start.
    public var chat: Int?
    public init(key: String, chat: Int?) { (self.key, self.chat) = (key, chat) }
  }

  public enum Problem: PhoneProblem, Sendable, Hashable {
    case wrongKey, unreachable, notConnected
    case refused(String)

    public var message: String {
      switch self {
      case .wrongKey: "Telegram doesn't know this key. Copy it from BotFather once more."
      case .unreachable: "Telegram can't be reached right now."
      case .notConnected: "The phone isn't connected yet."
      case .refused(let why): "Telegram said: \(why)"
      }
    }
  }

  private let session: URLSession
  private let account: @Sendable () -> Account?
  /// Remembers the chat once the user has pressed Start.
  private let paired: @Sendable (Int) -> Void
  /// What's said in a recording. It's understood on this Mac.
  private let transcribe: @Sendable (Data) async -> String?
  private var ear: Task<Void, Never>?
  private var last = 0
  /// What the bot has to be shown before it believes that this is the user.
  private var code: String?
  private var questions: [String: CheckedContinuation<String?, Never>] = [:]
  private var open: [String: OwnerQuestion] = [:]
  private let heard = Broadcaster<String>()
  private let pairings = Broadcaster<Int>()

  public init(
    session: URLSession = PhoneLine.session, account: @escaping @Sendable () -> Account?,
    paired: @escaping @Sendable (Int) -> Void,
    transcribe: @escaping @Sendable (Data) async -> String? = { _ in nil }
  ) {
    (self.session, self.account, self.paired) = (session, account, paired)
    self.transcribe = transcribe
  }

  /// Nothing of it is kept on disk: the key is part of every address.
  public static var session: URLSession {
    let setup = URLSessionConfiguration.ephemeral
    setup.timeoutIntervalForRequest = 70
    setup.waitsForConnectivity = true
    return URLSession(configuration: setup)
  }

  // MARK: Connecting

  /// The name of the bot this key belongs to, without the @.
  public func name(of key: String) async throws -> String {
    let answer = try await call("getMe", [:], key: key)
    guard let name = answer["username"]?.stringValue else { throw Problem.wrongKey }
    return name
  }

  /// The address that opens the chat on the phone. Pressing Start there sends the code back, and that's the proof.
  public func invitation(to bot: String) -> URL? {
    let letters = Array("abcdefghjkmnpqrstuvwxyz23456789")
    let code = String((0..<16).map { _ in letters.randomElement(using: &random)! })
    self.code = code
    listen()
    return URL(string: "https://t.me/\(bot)?start=\(code)")
  }
  private var random = SystemRandomNumberGenerator()

  public nonisolated func connections() -> AsyncStream<Int> { pairings.subscribe() }
  /// What the user writes that isn't an answer to a question.
  public nonisolated func words() -> AsyncStream<String> { heard.subscribe() }
  public var isConnected: Bool { account()?.chat != nil }

  /// Hears what comes from the phone, as long as there's an account.
  public func listen() {
    guard ear == nil, account() != nil else { return }
    ear = Task { [weak self] in
      while !Task.isCancelled {
        guard let self, await self.hearOnce() else { break }
      }
      await self?.stopped()
    }
  }

  public func stop() {
    ear?.cancel()
    ear = nil
    code = nil
    for one in questions.values { one.resume(returning: nil) }
    questions = [:]
  }

  private func stopped() { ear = nil }

  // MARK: Talking

  public func greet() async throws {
    try await send("This is \(AppIdentity.name). The connection to your phone works.")
  }

  public func tell(_ news: OwnerNews) async {
    try? await send(news.text, picture: news.picture)
  }

  public func showBusy() async {
    guard let account = account(), let chat = account.chat else { return }
    _ = try? await call(
      "sendChatAction", ["chat_id": .int(chat), "action": "typing"], key: account.key)
  }

  /// Sends it, or says why it couldn't.
  public func send(_ text: String, picture: String? = nil, buttons: JSONValue? = nil) async throws {
    guard let account = account(), let chat = account.chat else { throw Problem.notConnected }
    if let picture, let data = try? Data(contentsOf: URL(filePath: picture)), !data.isEmpty {
      // Under a picture there's room for 1,024 letters.
      let isShort = text.count <= 1000
      try await sendPicture(
        data, text: isShort ? text : nil, buttons: isShort ? buttons : nil, chat, account.key)
      if isShort { return }
    }
    for (index, part) in Self.parts(of: text).enumerated() {
      var body: [String: JSONValue] = ["chat_id": .int(chat), "text": .string(part)]
      if let buttons, index == 0 { body["reply_markup"] = buttons }
      _ = try await call("sendMessage", body, key: account.key)
    }
  }

  public func ask(_ question: OwnerQuestion) async -> String? {
    let id = UUID().uuidString.prefix(8).lowercased()
    let row = question.answers.enumerated().map { index, answer in
      JSONValue.object(["text": .string(answer), "callback_data": .string("\(id):\(index)")])
    }
    do {
      try await send(
        question.text, picture: question.picture,
        buttons: .object(["inline_keyboard": .array([.array(row)])]))
    } catch { return nil }
    listen()
    open[String(id)] = question
    let patience = Task { [weak self] in
      try await Task.sleep(for: question.patience)
      await self?.answer(String(id), nil)
    }
    defer { patience.cancel() }
    return await withTaskCancellationHandler {
      await withCheckedContinuation { questions[String(id)] = $0 }
    } onCancel: {
      Task { await self.answer(String(id), nil) }
    }
  }

  private func answer(_ id: String, _ words: String?) {
    open[id] = nil
    questions.removeValue(forKey: id)?.resume(returning: words)
  }

  // MARK: Hearing

  /// Waits up to 50 seconds for something new. False when there's no use in going on.
  private func hearOnce() async -> Bool {
    guard let account = account() else { return false }
    do {
      let updates = try await call(
        "getUpdates",
        [
          "timeout": 50, "offset": .int(last + 1),
          "allowed_updates": ["message", "callback_query"],
        ], key: account.key)
      for update in updates.arrayValue ?? [] {
        last = max(last, update["update_id"]?.intValue ?? last)
        await take(update, account)
      }
      return true
    } catch Problem.wrongKey {
      return false
    } catch {
      // No internet, or another program asks for the same bot. Later, then.
      try? await Task.sleep(for: .seconds(5))
      return !Task.isCancelled
    }
  }

  private func take(_ update: JSONValue, _ account: Account) async {
    if let press = update["callback_query"] {
      guard press["from"]?["id"]?.intValue == account.chat,
        let data = press["data"]?.stringValue, let id = press["id"]?.stringValue
      else { return }
      let parts = data.split(separator: ":").map(String.init)
      let question = parts.first.flatMap { open[$0] }
      let words = parts.last.flatMap(Int.init).flatMap { index in
        question?.answers.indices.contains(index) == true ? question?.answers[index] : nil
      }
      _ = try? await call(
        "answerCallbackQuery",
        ["callback_query_id": .string(id), "text": .string(words ?? "That's over already.")],
        key: account.key)
      if let message = press["message"]?["message_id"]?.intValue, let chat = account.chat {
        // What has been answered can't be pressed again.
        _ = try? await call(
          "editMessageReplyMarkup",
          [
            "chat_id": .int(chat), "message_id": .int(message),
            "reply_markup": .object(["inline_keyboard": .array([])]),
          ], key: account.key)
      }
      if let first = parts.first, let words { answer(first, words) }
      return
    }
    guard let message = update["message"], let chat = message["chat"]?["id"]?.intValue,
      // A chat with one person, not a group somebody has put it into.
      message["from"]?["id"]?.intValue == chat
    else { return }
    let sound = ["voice", "audio", "video_note"].lazy.compactMap { message[$0] }.first
    if let sound, chat == account.chat { return await hear(sound, account) }
    guard let text = message["text"]?.stringValue ?? message["caption"]?.stringValue else {
      return
    }
    if text.hasPrefix("/start") {
      guard let code, text.split(separator: " ").last.map(String.init) == code else { return }
      self.code = nil
      paired(chat)
      pairings.send(chat)
      _ = try? await call(
        "sendMessage",
        [
          "chat_id": .int(chat),
          "text": .string(
            "Hi, it's \(AppIdentity.name). Write to me or send a voice message, and I do it on your Mac, just as if you were sitting in front of it. I also tell you here what's finished, and ask when I need a yes or a no."
          ),
        ], key: account.key)
      return
    }
    guard chat == account.chat else { return }
    take(text)
  }

  /// A voice message is the same as a written one. What was understood is sent back, so nobody has to wonder.
  private func hear(_ sound: JSONValue, _ account: Account) async {
    await showBusy()
    guard let id = sound["file_id"]?.stringValue,
      let file = try? await call("getFile", ["file_id": .string(id)], key: account.key),
      let data = try? await download(file["file_path"]?.stringValue ?? "", account.key),
      let words = await transcribe(data)?.trimmingCharacters(in: .whitespacesAndNewlines),
      !words.isEmpty
    else {
      try? await send(
        "I couldn't understand that voice message. Please say it again, or write it.")
      return
    }
    try? await send("🎙 “\(words)”")
    take(words)
  }

  private func download(_ path: String, _ key: String) async throws -> Data {
    // "voice/file_12.oga". It comes from outside and becomes part of an address.
    guard path.wholeMatch(of: /[A-Za-z0-9_-]+(\/[A-Za-z0-9_-]+)*\.[A-Za-z0-9]{1,5}/) != nil,
      var request = Optional(try request("getFile", key: key)),
      let address = request.url?.absoluteString.replacing(
        "/bot", with: "/file/bot", maxReplacements: 1
      )
      .replacing(/getFile$/, with: path)
    else { throw Problem.unreachable }
    request.url = URL(string: address)
    request.httpMethod = "GET"
    do {
      let (data, response) = try await session.data(for: request)
      guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Problem.unreachable }
      return data
    } catch { throw Problem.unreachable }
  }

  private func take(_ text: String) {
    // "Yes" written out counts as well, when only one thing has been asked.
    if open.count == 1, let (id, question) = open.first,
      let answer = question.answers.first(where: { $0.lowercased() == text.lowercased() })
        ?? (question.answers == ["Yes", "No"]
          ? SmallTalk.isYes(text).map { $0 ? "Yes" : "No" } : nil)
    {
      return self.answer(id, answer)
    }
    heard.send(text)
  }

  // MARK: Telegram

  private func call(
    _ method: String, _ body: [String: JSONValue], key: String
  ) async throws -> JSONValue {
    var request = try request(method, key: key)
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = JSONValue.object(body).serialized()
    return try await answer(to: request)
  }

  private func sendPicture(
    _ picture: Data, text: String?, buttons: JSONValue?, _ chat: Int, _ key: String
  ) async throws {
    var request = try request("sendPhoto", key: key)
    let line = "kaido-\(UUID().uuidString)"
    request.setValue("multipart/form-data; boundary=\(line)", forHTTPHeaderField: "Content-Type")
    var body = Data()
    func add(_ name: String, _ value: String) {
      body.append(
        Data(
          "--\(line)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
    }
    add("chat_id", String(chat))
    if let text { add("caption", text) }
    if let buttons { add("reply_markup", String(decoding: buttons.serialized(), as: UTF8.self)) }
    body.append(
      Data(
        "--\(line)\r\nContent-Disposition: form-data; name=\"photo\"; filename=\"picture.png\"\r\nContent-Type: image/png\r\n\r\n"
          .utf8))
    body.append(picture)
    body.append(Data("\r\n--\(line)--\r\n".utf8))
    request.httpBody = body
    _ = try await answer(to: request)
  }

  private func request(_ method: String, key: String) throws -> URLRequest {
    let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
    // "123456789:AA…": anything else would end up in the address as something else.
    guard key.wholeMatch(of: /[0-9]{5,}:[A-Za-z0-9_-]{20,}/) != nil,
      let url = URL(string: "https://api.telegram.org/bot\(key)/\(method)")
    else { throw Problem.wrongKey }
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    return request
  }

  private func answer(to request: URLRequest) async throws -> JSONValue {
    let (data, response): (Data, URLResponse)
    do { (data, response) = try await session.data(for: request) } catch {
      if error is CancellationError || Task.isCancelled { throw CancellationError() }
      // The address is in the original error, and the key in the address.
      throw Problem.unreachable
    }
    let answer = try? JSONValue(parsing: data)
    if let result = answer?["result"], answer?["ok"]?.boolValue == true { return result }
    switch (response as? HTTPURLResponse)?.statusCode {
    case 401, 404: throw Problem.wrongKey
    default: throw Problem.refused(answer?["description"]?.stringValue ?? "something unexpected")
    }
  }

  /// A message may have 4,096 letters. Cut at the end of a line where that's possible.
  static func parts(of text: String, most: Int = 4000) -> [String] {
    var (rest, parts) = (Substring(text), [String]())
    while rest.count > most {
      let piece = rest.prefix(most)
      let end = piece.lastIndex(of: "\n").map { rest.index(after: $0) } ?? piece.endIndex
      parts.append(String(rest[..<end]))
      rest = rest[end...]
    }
    return parts + (rest.isEmpty && !parts.isEmpty ? [] : [String(rest)])
  }
}
