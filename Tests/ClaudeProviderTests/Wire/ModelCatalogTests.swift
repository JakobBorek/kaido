import Foundation
import Synchronization
import Testing
import WingsuitCore
import WingsuitMocks

@testable import ClaudeProvider

@Suite("Model list")
struct ModelListTests {
  private func entry(
    _ id: String, name: String? = "Name", lifecycle: String = "active", images: Bool = true,
    adaptive: Bool = true
  ) -> JSONValue {
    var entry: [String: JSONValue] = [
      "type": "model", "id": .string(id), "lifecycle": .string(lifecycle),
      "capabilities": [
        "image_input": ["supported": .bool(images)],
        "thinking": ["supported": true, "types": ["adaptive": ["supported": .bool(adaptive)]]],
      ],
    ]
    if let name { entry["display_name"] = .string(name) }
    return .object(entry)
  }

  @Test("offers what can operate the Mac, in the API's order")
  func filter() async throws {
    let page: JSONValue = [
      "data": [
        entry("claude-opus-5-6", name: "Claude Opus 5.6"), entry("claude-sonnet-5-6"),
        entry("claude-opus-4-8"), entry("claude-opus-4-7"), entry("claude-sonnet-4-6"),
        entry("claude-haiku-4-5-20251001"), entry("claude-haiku-5-5"),
        entry("claude-blind-1", images: false), entry("claude-old-1", adaptive: false),
        entry("claude-gone-1", lifecycle: "retired"), entry("claude-new-9", name: nil),
        ["id": "claude-bare-1"], ["display_name": "No ID"], "nonsense",
      ],
      "has_more": false,
    ]
    let transport = FakeTransport(pages: ["/v1/models?limit=1000": .success(page)])
    let models = try await ModelList.load(from: transport)
    #expect(
      models.map(\.id) == [
        "claude-opus-5-6", "claude-sonnet-5-6", "claude-opus-4-8", "claude-haiku-5-5",
        "claude-new-9", "claude-bare-1",
      ])
    #expect(models.first?.displayName == "Claude Opus 5.6")
    #expect(models.last?.displayName == "claude-bare-1")
  }

  @Test("reads every page")
  func pages() async throws {
    let transport = FakeTransport(pages: [
      "/v1/models?limit=1000": .success(
        ["data": [entry("claude-a-1")], "has_more": true, "last_id": "claude-a-1"]),
      "/v1/models?limit=1000&after_id=claude-a-1": .success(
        ["data": [entry("claude-b-1")], "has_more": false]),
    ])
    #expect(try await ModelList.load(from: transport).map(\.id) == ["claude-a-1", "claude-b-1"])
  }
}

@Suite("Credential validator", .timeLimit(.minutes(1)))
struct CredentialValidatorTests {
  private func validator(_ server: LoopbackServer) throws -> CredentialValidator {
    CredentialValidator(endpoint: try APIEndpoint(server.url))
  }

  @Test("lists the models a good key can use")
  func good() async throws {
    let server = try LoopbackServer { _ in
      .json(200, #"{"data":[{"id":"claude-opus-5-6","display_name":"Claude Opus 5.6"}]}"#)
    }
    let models = try await validator(server).validate(apiKey: "\n sk-ant-test-good ")
    #expect(models == [ModelInfo(id: "claude-opus-5-6", displayName: "Claude Opus 5.6")])
    #expect(server.requests.first?.headers["authorization"] == "Bearer sk-ant-test-good")
    #expect(server.requests.first?.method == "GET")
  }

  @Test("refuses a bad key, an empty one and a damaged one")
  func bad() async throws {
    let server = try LoopbackServer { _ in .apiError(401, "authentication_error") }
    let validator = try validator(server)
    await #expect(throws: ProviderError.invalidCredential) {
      try await validator.validate(apiKey: "sk-ant-test-bad")
    }
    await #expect(throws: ProviderError.missingCredential) {
      try await validator.validate(apiKey: "  ")
    }
    await #expect(throws: ProviderError.invalidCredential) {
      try await validator.validate(apiKey: "two words")
    }
    #expect(server.requests.count == 1)
  }
}

@Suite("Model catalog", .timeLimit(.minutes(1)))
struct ModelCatalogTests {
  private let opus = AnthropicModelCatalog.standardModel
  private let sonnet = AnthropicModelCatalog.fastestModel
  private let start = Date(timeIntervalSince1970: 1_798_000_000)

  private func reply(speed: String) -> [WireEvent] {
    [
      WireEvent(
        type: "message_start", data: ["message": ["usage": ["speed": .string(speed)]]],
        receivedAt: .now())
    ]
  }

  private func temporaryFile() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "fast-mode-\(UUID().uuidString).json")
  }

  private func catalog(
    _ transport: FakeTransport, key: any SecretStoring = FixedKey(), file: URL,
    patience: Duration = .seconds(20), now: @escaping @Sendable () -> Date
  ) -> AnthropicModelCatalog {
    AnthropicModelCatalog(
      transport: transport,
      fastMode: FastMode(
        transport: transport, secrets: key, file: file, patience: patience, now: now))
  }

  @Test("Default is Opus, an override wins, and neither asks anything")
  func choices() async {
    let transport = FakeTransport()
    let start = start
    let catalog = catalog(transport, file: temporaryFile(), now: { start })
    #expect(await catalog.model(for: .standard, override: nil) == opus)
    #expect(await catalog.model(for: .standard, override: " ") == opus)
    #expect(
      await catalog.model(for: .fastest, override: " claude-haiku-5-5 ") == "claude-haiku-5-5")
    let options = await catalog.speedOptions(for: .standard, model: opus)
    #expect(options.body.isEmpty && options.headers.isEmpty)
    #expect(await catalog.speedOptions(for: .fastest, model: sonnet).body.isEmpty)
    #expect(transport.requests.isEmpty)
    #expect(catalog.price(of: opus) == PriceTable.price(of: opus))
  }

  @Test("Fastest is Sonnet while Opus has no fast mode, and that's asked once a day")
  func unsupported() async {
    let file = temporaryFile()
    defer { try? FileManager.default.removeItem(at: file) }
    let time = Mutex(start)
    let transport = FakeTransport { _ in throw ProviderError.badRequest("speed is not supported") }
    let catalog = catalog(transport, file: file, now: { time.withLock { $0 } })
    for _ in 0..<5 {
      #expect(await catalog.model(for: .fastest, override: nil) == sonnet)
      #expect(await catalog.speedOptions(for: .fastest, model: sonnet).body.isEmpty)
    }
    #expect(transport.requests.count == 1)
    let probe = try? JSONValue(parsing: transport.requests[0].body)
    #expect(probe?["speed"] == "fast")
    #expect(probe?["max_tokens"] == 1, "as cheap as a request can be")
    #expect(probe?["model"]?.stringValue == opus)

    // A new launch reads the answer from the file.
    let next = self.catalog(transport, file: file, now: { time.withLock { $0 } })
    #expect(await next.model(for: .fastest, override: nil) == sonnet)
    #expect(transport.requests.count == 1)

    time.withLock { $0 += FastMode.lifetime + 1 }
    #expect(await next.model(for: .fastest, override: nil) == sonnet)
    #expect(await eventually { transport.requests.count == 2 })
  }

  @Test("Fastest is Opus in fast mode as soon as the API offers it")
  func supported() async {
    let file = temporaryFile()
    defer { try? FileManager.default.removeItem(at: file) }
    let start = start
    let transport = FakeTransport { _ in self.reply(speed: "fast") }
    let catalog = catalog(transport, file: file, now: { start })
    #expect(await catalog.model(for: .fastest, override: nil) == opus)
    let options = await catalog.speedOptions(for: .fastest, model: opus)
    #expect(options.body == ["speed": "fast"])
    #expect(options.headers.isEmpty)
    #expect(await catalog.speedOptions(for: .standard, model: opus).body.isEmpty)
    #expect(transport.requests.count == 1)
    let older = await catalog.speedOptions(for: .fastest, model: "claude-opus-5")
    #expect(older.headers == ["anthropic-beta": "fast-mode-2026-02-01"])
  }

  @Test("running at normal speed isn't fast mode")
  func ignoredSpeed() async {
    let start = start
    let transport = FakeTransport { _ in self.reply(speed: "standard") }
    let catalog = catalog(transport, file: temporaryFile(), now: { start })
    #expect(await catalog.model(for: .fastest, override: nil) == sonnet)
  }

  @Test(
    "a failure that says nothing isn't remembered",
    arguments: [
      ProviderError.network("x"), .overloaded, .rateLimited(retryAfter: nil), .invalidCredential,
      .billing("x"), .server(status: 500, message: "x"),
    ])
  func inconclusive(_ error: ProviderError) async {
    let file = temporaryFile()
    let start = start
    let transport = FakeTransport { _ in throw error }
    let catalog = catalog(transport, file: file, now: { start })
    #expect(await catalog.model(for: .fastest, override: nil) == sonnet)
    #expect(await catalog.model(for: .fastest, override: nil) == sonnet)
    #expect(transport.requests.count == 2)
    #expect(!FileManager.default.fileExists(atPath: file.path))
  }

  @Test("a slow answer doesn't hold up the first request")
  func patience() async {
    let file = temporaryFile()
    defer { try? FileManager.default.removeItem(at: file) }
    let start = start
    let (gate, open) = AsyncStream<Void>.makeStream()
    let transport = FakeTransport { _ in
      for await _ in gate { break }
      return self.reply(speed: "fast")
    }
    let catalog = catalog(
      transport, file: file, patience: .milliseconds(20), now: { start })
    #expect(await catalog.model(for: .fastest, override: nil) == sonnet)
    open.yield()
    #expect(await eventually { FileManager.default.fileExists(atPath: file.path) })
    #expect(await catalog.model(for: .fastest, override: nil) == opus)
    #expect(transport.requests.count == 1)
  }

  @Test("the model doesn't change in the middle of a session, but a withdrawn one goes at once")
  func changes() async {
    let file = temporaryFile()
    defer { try? FileManager.default.removeItem(at: file) }
    let time = Mutex(start)
    let speed = Mutex("standard")
    let transport = FakeTransport { _ in self.reply(speed: speed.withLock { $0 }) }
    let first = catalog(transport, file: file, now: { time.withLock { $0 } })
    #expect(await first.model(for: .fastest, override: nil) == sonnet)

    speed.withLock { $0 = "fast" }
    time.withLock { $0 += FastMode.lifetime + 1 }
    #expect(await first.model(for: .fastest, override: nil) == sonnet)
    #expect(
      await eventually {
        (try? String(contentsOf: file, encoding: .utf8))?.contains("true") == true
      })
    #expect(await first.model(for: .fastest, override: nil) == sonnet, "not in this launch")
    let second = catalog(transport, file: file, now: { time.withLock { $0 } })
    #expect(await second.model(for: .fastest, override: nil) == opus, "but in the next one")

    speed.withLock { $0 = "standard" }
    time.withLock { $0 += FastMode.lifetime + 1 }
    #expect(await second.model(for: .fastest, override: nil) == opus, "the last known answer")
    #expect(await eventually { transport.requests.count == 3 })
    #expect(
      await eventually {
        (try? String(contentsOf: file, encoding: .utf8))?.contains("true") == false
      })
    #expect(await second.model(for: .fastest, override: nil) == sonnet)
  }

  @Test("another key is asked again, and no key appears in the file")
  func otherKey() async throws {
    let file = temporaryFile()
    defer { try? FileManager.default.removeItem(at: file) }
    let start = start
    let transport = FakeTransport { _ in self.reply(speed: "fast") }
    for key in ["sk-ant-test-first", "sk-ant-test-second"] {
      let catalog = catalog(transport, key: FixedKey(key: key), file: file, now: { start })
      #expect(await catalog.model(for: .fastest, override: nil) == opus)
    }
    #expect(transport.requests.count == 2)
    let text = try String(contentsOf: file, encoding: .utf8)
    #expect(!text.contains("sk-ant"))
    let none = catalog(transport, key: FixedKey(key: nil), file: file, now: { start })
    #expect(await none.model(for: .fastest, override: nil) == sonnet)
    #expect(transport.requests.count == 2)
  }

  @Test("a damaged file is ignored")
  func damagedFile() async throws {
    let file = temporaryFile()
    defer { try? FileManager.default.removeItem(at: file) }
    try Data("{\"x\":".utf8).write(to: file)
    let start = start
    let transport = FakeTransport { _ in self.reply(speed: "fast") }
    #expect(
      await catalog(transport, file: file, now: { start }).model(for: .fastest, override: nil)
        == opus)
  }
}
