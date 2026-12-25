import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import SetupUI

@MainActor
@Suite struct EndpointTests {
  private let store = InMemorySettingsStore()
  private let secrets = InMemorySecretStore()

  private func model(_ tester: any EndpointTesting = FakeTester()) -> EndpointModel {
    EndpointModel(settings: SettingsMirror(store), secrets: secrets, tester: tester)
  }

  struct FakeTester: EndpointTesting {
    var result: Result<[OfferedModel], EndpointError> = .success([OfferedModel(id: "vision-8b")])
    let asked = Locked<[String]>([])
    func models(at baseURL: URL, key: String?) async throws -> [OfferedModel] {
      asked.update { $0.append("\(baseURL.absoluteString) \(key ?? "-")") }
      return try result.get()
    }
  }

  @Test(arguments: [
    ("localhost:1234", "http://localhost:1234/v1"),
    ("http://127.0.0.1:8080/", "http://127.0.0.1:8080/v1"),
    (" https://localhost/api/ ", "https://localhost/api"),
    ("http://[::1]:9000/v1", "http://[::1]:9000/v1"),
    ("127.0.0.1:1234/v1?x=1#y", "http://127.0.0.1:1234/v1"),
    ("models.example.com", "https://models.example.com/v1"),
    ("https://models.example.com/api/v2/", "https://models.example.com/api/v2"),
  ])
  func tidiesAddresses(_ text: String, _ address: String) throws {
    #expect(try EndpointAddress.parse(text).get().absoluteString == address)
  }

  @Test(arguments: [
    "", "http://example.com", "http://192.168.1.4:1234", "http://localhost.example.com",
    "http://127.0.0.1.example.com", "ftp://localhost", "http://user:pass@localhost:1",
    "https://user:pass@example.com", "http://", "http://2130706433", "file:///etc/passwd",
    "http://0.0.0.0:1234",
  ])
  func refusesWhatOthersCouldRead(_ text: String) async {
    #expect(throws: SetupProblemError.self) { try EndpointAddress.parse(text).get() }
    let tester = FakeTester()
    let model = model(tester)
    model.service = nil
    model.address = text
    model.modelName = "m"
    model.keyDraft = "secret"
    await model.test()
    #expect(await model.save() == false)
    #expect(model.problem != nil)
    #expect(tester.asked.value.isEmpty)
    #expect(store.current.customEndpoint == nil)
  }

  @Test func aServerOnThisMacNeedsNeitherKeyNorPrice() async throws {
    let tester = FakeTester()
    let model = model(tester)
    model.service = nil
    model.address = "localhost:1234"
    await model.test()
    #expect(model.check == .reachable([OfferedModel(id: "vision-8b")]))
    #expect(model.modelName == "vision-8b", "The only one there is")
    #expect(store.current.customEndpoint == nil, "Checking saves nothing")
    #expect(await model.save())
    let saved = try #require(store.current.customEndpoint)
    #expect(saved.isFree && saved.price == nil)
    #expect(try secrets.read(.customEndpointKey) == nil)
    #expect(!model.hasChanges)
  }

  @Test func anotherCompanyNeedsKeyModelAndPrice() async throws {
    let price = ModelPrice(input: 1.5, output: 7.5, cached: 0.15)
    let tester = FakeTester(
      result: .success([
        OfferedModel(id: "a/seeing", price: price, contextTokens: 200_000, isCapable: true),
        OfferedModel(id: "a/blind", isCapable: false),
        OfferedModel(id: "a/unpriced", isCapable: true),
      ]))
    let model = model(tester)
    model.service = ModelService.all.first { $0.id == "openrouter" }
    #expect(await model.save() == false)
    await model.test()
    #expect(tester.asked.value.isEmpty, "Without a key there's nothing to ask")
    model.keyDraft = " sk-one "
    await model.test()
    #expect(tester.asked.value == ["https://openrouter.ai/api/v1 sk-one"])
    #expect(model.foundModels.map(\.id) == ["a/seeing", "a/unpriced"])

    model.modelName = "a/unpriced"
    #expect(await model.save() == false, "Without a price the limits couldn't work")
    #expect(model.problem?.message.contains("costs") == true)
    model.modelName = "a/seeing"
    #expect(model.inputPrice == "1.5" && model.outputPrice == "7.5")
    #expect(await model.save())
    let saved = try #require(store.current.customEndpoint)
    #expect(saved.price == price && saved.contextTokens == 200_000 && !saved.isFree)
    #expect(model.keyDraft.isEmpty && model.hasKey && !model.hasChanges)

    store.update { $0.engine = .custom }
    #expect(await eventually { model.isConfigured })
    #expect(store.current.isPaid)
    await model.remove()
    #expect(store.current.customEndpoint == nil)
    #expect(store.current.engine == .claude, "An engine without a provider can't work")
    #expect(try secrets.read(.customEndpointKey) == nil)
  }

  /// The key of one company must never reach another.
  @Test func aKeyStaysWithItsCompany() async throws {
    let tester = FakeTester()
    let model = model(tester)
    model.service = ModelService.all.first { $0.id == "openai" }
    model.keyDraft = "sk-openai"
    model.modelName = "gpt-6-luna"
    #expect(model.inputPrice == "0.1", "Known prices are filled in")
    #expect(await model.save())

    model.service = ModelService.all.first { $0.id == "google" }
    #expect(!model.hasKey && model.modelName.isEmpty)
    await model.test()
    #expect(tester.asked.value.isEmpty)
    let google = try #require(ModelService.all.first { $0.id == "google" }?.baseURL)
    let openAI = try #require(ModelService.all.first { $0.id == "openai" }?.baseURL)
    let stored = try secrets.read(.customEndpointKey)
    #expect(BoundKey.key(in: stored, for: openAI) == "sk-openai")
    #expect(BoundKey.key(in: stored, for: google) == nil)
    // Saved by an earlier version, when only this Mac was possible.
    let here = try #require(URL(string: "http://localhost:1/v1"))
    #expect(
      BoundKey.key(in: "old", for: here) == "old" && BoundKey.key(in: "old", for: openAI) == nil)
  }

  /// Several at once, each with its own key, and the ChatGPT plan isn't lost over it.
  @Test func providersStandSideBySide() async throws {
    store.update { $0.customEndpoint = ChatGPTPlan.endpoint(model: "gpt-6.1-terra") }
    let model = model()
    for (id, name) in [("openai", "gpt-6-luna"), ("google", "gemini-helium")] {
      model.add(ModelService.all.first { $0.id == id })
      model.keyDraft = "sk-\(id)"
      model.modelName = name
      #expect(await model.save())
    }
    let openAI = try #require(ModelService.all.first { $0.id == "openai" }?.baseURL)
    let google = try #require(ModelService.all.first { $0.id == "google" }?.baseURL)
    #expect(store.current.providers.map(\.baseURL) == [openAI, google])
    #expect(
      store.current.sources == [.local, .plan, .claude, .provider(openAI), .provider(google)])
    var stored = try secrets.read(.customEndpointKey)
    #expect(BoundKey.key(in: stored, for: openAI) == "sk-openai")
    #expect(BoundKey.key(in: stored, for: google) == "sk-google")

    // Changing the one that isn't in use doesn't switch to it.
    store.update { $0.use(.provider(google)) }
    model.edit(try #require(store.current.provider(at: openAI)))
    #expect(model.hasKey && model.modelName == "gpt-6-luna" && !model.hasChanges)
    model.modelName = "gpt-6.1-sol"
    #expect(await model.save())
    #expect(store.current.source == .provider(google))
    #expect(store.current.provider(at: openAI)?.model == "gpt-6.1-sol")

    await model.remove()
    stored = try secrets.read(.customEndpointKey)
    #expect(BoundKey.key(in: stored, for: openAI) == nil)
    #expect(BoundKey.key(in: stored, for: google) == "sk-google")
    #expect(store.current.providers.map(\.baseURL) == [google])
    store.update { $0.use(.plan) }
    #expect(store.current.source == .plan && store.current.customEndpoint?.model == "gpt-6.1-terra")
  }

  @Test(arguments: [
    EndpointError.unreachable, .unauthorized, .unexpectedReply(status: 404), .notAllowed,
  ])
  func explainsWhyACheckFailed(_ error: EndpointError) async {
    let model = model(FakeTester(result: .failure(error)))
    model.service = nil
    model.address = "localhost:1234"
    await model.test()
    #expect(model.problem != nil)
    #expect(model.check == .idle)
    model.address = "localhost:4321"
    #expect(model.problem == nil, "The old problem isn't about the new address")
  }

  // MARK: Against a real server on this Mac

  private func reply(_ status: String, _ body: String, _ headers: String = "")
    -> [LoopbackServer.Step]
  {
    let text =
      "HTTP/1.1 \(status)\r\nContent-Length: \(body.utf8.count)\r\n\(headers)Connection: close\r\n\r\n\(body)"
    return [.send(Array(text.utf8)), .close]
  }

  @Test func asksTheServerForItsModels() async throws {
    let list = reply("200 OK", #"{"data":[{"id":"a"},{"id":"b"}]}"#)
    let server = try LoopbackServer { _ in list }
    let base = try #require(URL(string: "http://127.0.0.1:\(server.port)/v1"))
    #expect(try await EndpointTester().models(at: base, key: "abc").map(\.id) == ["a", "b"])
    let request = try #require(server.requests.first)
    #expect(request.method == "GET")
    #expect(request.path == "/v1/models")
    #expect(request.headers["authorization"] == "Bearer abc")
  }

  @Test func neverFollowsARedirectOffThisMac() async throws {
    let away = reply("302 Found", "", "Location: http://example.com/models\r\n")
    let server = try LoopbackServer { _ in away }
    let base = try #require(URL(string: "http://127.0.0.1:\(server.port)/v1"))
    await #expect(throws: EndpointError.unexpectedReply(status: 302)) {
      try await EndpointTester().models(at: base, key: nil)
    }
    #expect(server.requests.count == 1)
  }

  @Test func tellsWrongServersApart() async throws {
    let answers = [
      ("401 Unauthorized", "", EndpointError.unauthorized),
      ("200 OK", "<html>", .unexpectedReply(status: 200)),
      ("404 Not Found", "", .unexpectedReply(status: 404)),
    ]
    for (status, body, error) in answers {
      let steps = reply(status, body)
      let server = try LoopbackServer { _ in steps }
      let base = try #require(URL(string: "http://127.0.0.1:\(server.port)/v1"))
      await #expect(throws: error) {
        try await EndpointTester().models(at: base, key: nil)
      }
    }
  }

  @Test func refusesUnencryptedAddressesBeforeSendingAnything() async throws {
    let away = try #require(URL(string: "http://example.com/v1"))
    await #expect(throws: EndpointError.notAllowed) {
      try await EndpointTester().models(at: away, key: "abc")
    }
  }

  @Test func readsPricesAndAbilitiesWhereTheyAreListed() throws {
    let model = try #require(
      EndpointTester.model(
        try JSONValue(
          parsing: """
            {"id": "x/one", "name": "One", "context_length": 1000, "architecture":
            {"input_modalities": ["text", "image"]}, "supported_parameters": ["tools"], "pricing":
            {"prompt": "0.000002", "completion": "0.00001", "input_cache_read": "0.0000001"}}
            """)))
    #expect(model.isCapable == true && model.contextTokens == 1000)
    #expect(model.price.map { abs($0.input - 2) < 1e-9 && abs($0.cacheRead - 0.1) < 1e-9 } == true)
    #expect(EndpointTester.model(["id": "models/gemini-x"])?.id == "gemini-x")
  }
}
