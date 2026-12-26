import Foundation
import Testing
import WingsuitCore

@testable import Crew

/// Stands in for Telegram's servers. Every test has its own, told apart by the key in the address.
private final class Telegram: URLProtocol, @unchecked Sendable {
  struct Server: Sendable {
    var asked: [(method: String, body: String)] = []
    /// What the user does on the phone. Handed out once.
    var updates: [JSONValue] = []
    var isUnknown = false
  }
  static let servers = Note<[String: Server]>([:])

  static func change(_ key: String, _ change: (inout Server) -> Void) {
    servers.change { change(&$0[key, default: Server()]) }
  }

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}

  override func startLoading() {
    let parts = request.url!.path.split(separator: "/").map(String.init)
    // "/file/bot123:AA/voice/file_7.oga" is a download.
    let isFile = parts[0] == "file"
    let key = String(parts[isFile ? 1 : 0].dropFirst(3))
    let method = isFile ? "download" : parts[1]
    var data = request.httpBody ?? Data()
    if let stream = request.httpBodyStream {
      stream.open()
      var buffer = [UInt8](repeating: 0, count: 65536)
      while stream.hasBytesAvailable {
        let count = stream.read(&buffer, maxLength: buffer.count)
        guard count > 0 else { break }
        data.append(contentsOf: buffer[..<count])
      }
      stream.close()
    }
    let body = String(decoding: data, as: UTF8.self)
    var result: JSONValue = true
    let server = Self.servers.change { all in
      let server = all[key] ?? Server()
      if method == "getUpdates" { all[key]?.updates = [] }
      return server
    }
    if method == "getMe" { result = ["id": 1, "username": "my_kaido_bot"] }
    if method == "getFile" { result = ["file_id": "f7", "file_path": "voice/file_7.oga"] }
    if method == "getUpdates" {
      result = .array(server.updates)
      if server.updates.isEmpty { Thread.sleep(forTimeInterval: 0.02) }
    } else {
      Self.change(key) { $0.asked.append((method, body)) }
    }
    let answer: JSONValue =
      server.isUnknown
      ? ["ok": false, "description": "Unauthorized"] : ["ok": true, "result": result]
    let response = HTTPURLResponse(
      url: request.url!, statusCode: server.isUnknown ? 401 : 200, httpVersion: nil,
      headerFields: nil)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: isFile ? Data(parts.last!.utf8) : answer.serialized())
    client?.urlProtocolDidFinishLoading(self)
  }
}

@Suite(.timeLimit(.minutes(1))) struct PhoneLineTests {
  private let key = "12345678:\(UUID().uuidString)"
  private let chat = Note<Int?>(42)

  private func line(
    transcribe: @escaping @Sendable (Data) async -> String? = { _ in nil }
  ) -> PhoneLine {
    let setup = URLSessionConfiguration.ephemeral
    setup.protocolClasses = [Telegram.self]
    let (key, chat) = (key, chat)
    return PhoneLine(
      session: URLSession(configuration: setup),
      account: { PhoneLine.Account(key: key, chat: chat.value) }, paired: { chat.value = $0 },
      transcribe: transcribe)
  }

  private var asked: [(method: String, body: String)] { Telegram.servers.value[key]?.asked ?? [] }

  private func wait(_ condition: () -> Bool, at location: SourceLocation = #_sourceLocation) async {
    let end = ContinuousClock.now + .seconds(20)
    while !condition(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(5)) }
    #expect(condition(), sourceLocation: location)
  }

  private func message(_ text: String, from: Int = 42, chat: Int? = nil, number: Int = 1)
    -> JSONValue
  {
    [
      "update_id": .int(number),
      "message": [
        "text": .string(text), "from": ["id": .int(from)], "chat": ["id": .int(chat ?? from)],
      ],
    ]
  }

  /// It counts like something written, and what was understood is sent back.
  @Test func aVoiceMessageIsHeard() async throws {
    let line = line { sound in
      sound == Data("file_7.oga".utf8) ? "Open Safari and draw a circle on the screen." : nil
    }
    let heard = Note<[String]>([])
    let words = line.words()
    let listener = Task { for await one in words { heard.change { $0.append(one) } } }
    defer { listener.cancel() }
    func sent(by user: Int, _ number: Int) -> JSONValue {
      [
        "update_id": .int(number),
        "message": [
          "voice": ["file_id": "f7", "duration": 3, "mime_type": "audio/ogg"],
          "from": ["id": .int(user)], "chat": ["id": .int(user)],
        ],
      ]
    }
    Telegram.change(key) { $0.updates = [sent(by: 7, 1), sent(by: 42, 2)] }
    await line.listen()
    await wait { heard.value == ["Open Safari and draw a circle on the screen."] }
    #expect(asked.map(\.method) == ["sendChatAction", "getFile", "download", "sendMessage"])
    #expect(asked.last?.body.contains("“Open Safari and draw a circle on the screen.”") == true)
    await line.stop()
  }

  @Test func whatNobodyUnderstandsIsSaid() async throws {
    let line = line()
    Telegram.change(key) {
      $0.updates = [
        [
          "update_id": 1,
          "message": [
            "voice": ["file_id": "f7"], "from": ["id": 42], "chat": ["id": 42],
          ],
        ]
      ]
    }
    await line.listen()
    await wait { self.asked.last?.method == "sendMessage" }
    #expect(asked.last?.body.contains("couldn't understand") == true)
    await line.stop()
  }

  @Test func onlyWhoShowsTheCodeIsTheUser() async throws {
    chat.value = nil
    let line = line()
    #expect(try await line.name(of: key) == "my_kaido_bot")
    let link = try #require(await line.invitation(to: "my_kaido_bot"))
    let code = try #require(
      URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems?.first?.value)
    Telegram.change(key) {
      $0.updates = [
        self.message("/start", from: 7), self.message("/start wrong", from: 7, number: 2),
        self.message("delete everything", from: 7, number: 3),
        // In a group everybody could answer.
        self.message("/start \(code)", from: 7, chat: -100, number: 4),
        self.message("/start \(code)", from: 9, number: 5),
        self.message("/start \(code)", from: 7, number: 6),
      ]
    }
    await wait { self.chat.value != nil }
    #expect(chat.value == 9, "the first with the right code, and nobody after that")
    try await Task.sleep(for: .milliseconds(60))
    #expect(chat.value == 9)
    await line.stop()
  }

  @Test func askingWithButtons() async throws {
    let line = line()
    let answer = Task { await line.ask(OwnerQuestion(text: "Allow it?")) }
    await wait { !self.asked.isEmpty }
    let body = asked[0].body
    #expect(
      asked[0].method == "sendMessage" && body.contains("Allow it?") && body.contains("\"Yes\""))
    let data = try #require(body.firstMatch(of: /"callback_data":"([a-z0-9]+):0"/)?.1)
    func press(_ who: Int, _ index: Int, _ number: Int) -> JSONValue {
      [
        "update_id": .int(number),
        "callback_query": [
          "id": "q", "from": ["id": .int(who)], "data": .string("\(data):\(index)"),
          "message": ["message_id": 5],
        ],
      ]
    }
    // Somebody else presses first. That's nobody's answer.
    Telegram.change(key) { $0.updates = [press(7, 0, 1), press(42, 1, 2)] }
    #expect(await answer.value == "No")
    await wait { self.asked.contains { $0.method == "editMessageReplyMarkup" } }
    await line.stop()
  }

  @Test func aWrittenYesCountsAndEverythingElseIsAWish() async throws {
    let line = line()
    var wishes = line.words().makeAsyncIterator()
    let answer = Task { await line.ask(OwnerQuestion(text: "Allow it?")) }
    await wait { !self.asked.isEmpty }
    Telegram.change(key) {
      $0.updates = [
        self.message("make it blue"), self.message("yes", number: 2),
        self.message("from a stranger", from: 7, number: 3),
      ]
    }
    #expect(await answer.value == "Yes")
    #expect(await wishes.next() == "make it blue")
    await line.stop()
  }

  @Test func nobodyWaitsForever() async {
    let line = line()
    #expect(await line.ask(OwnerQuestion(text: "?", patience: .milliseconds(60))) == nil)
    await line.stop()
  }

  @Test func picturesGoAlong() async throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).png")
    try Data("PNG".utf8).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let line = line()
    await line.tell(OwnerNews(text: "Finished", picture: file.path))
    #expect(asked.count == 1 && asked[0].method == "sendPhoto")
    #expect(asked[0].body.contains("Finished") && asked[0].body.contains("PNG"))
    await line.tell(OwnerNews(text: String(repeating: "long ", count: 900), picture: file.path))
    #expect(asked.map(\.method) == ["sendPhoto", "sendPhoto", "sendMessage", "sendMessage"])
  }

  @Test func aWrongKeyIsSaidWithoutSayingTheKey() async {
    let line = line()
    Telegram.change(key) { $0.isUnknown = true }
    await #expect(throws: PhoneLine.Problem.wrongKey) { try await line.name(of: key) }
    await #expect(throws: PhoneLine.Problem.wrongKey) { try await line.name(of: "../x") }
    #expect(!PhoneLine.Problem.wrongKey.message.contains(key))
  }

  @Test func longWordsAreCutAtTheEndOfALine() {
    let text = String(repeating: "a line of words\n", count: 600)
    let parts = PhoneLine.parts(of: text)
    #expect(parts.joined() == text && parts.allSatisfy { $0.count <= 4000 })
    #expect(parts.dropLast().allSatisfy { $0.hasSuffix("\n") } && PhoneLine.parts(of: "") == [""])
  }
}
