import Darwin
import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import LocalProvider

@Suite(.timeLimit(.minutes(1))) struct ServerTests {
  private let question = LocalGenerationRequest(
    messages: [LocalMessage(role: .user, parts: [.text("Hi")])], maxTokens: 5)

  private static func chunk(_ text: String) -> Data {
    Data("data: {\"choices\":[{\"delta\":{\"content\":\"\(text)\"}}]}\n\n".utf8)
  }
  private static let end = Data(
    """
    data: {"choices":[{"delta":{},"finish_reason":"stop"}]}

    data: {"choices":[],"usage":{"prompt_tokens":12,"completion_tokens":2,"prompt_tokens_details":{"cached_tokens":7}}}

    data: [DONE]


    """.utf8)

  private func answer(_ server: TestServer, token: String? = nil) async throws -> (
    String, LocalGenerationStats?
  ) {
    let chat = try ChatServer(base: server.url("v1"), token: token, model: "m")
    var text = ""
    var stats: LocalGenerationStats?
    for try await event in chat.generate(question) {
      switch event {
      case .text(let piece): text += piece
      case .finished(let value): stats = value
      }
    }
    return (text, stats)
  }

  @Test func streamsAnAnswer() async throws {
    let server = try await TestServer { _, _ in
      TestServer.Reply(chunks: [Self.chunk("Hel"), Self.chunk("lo"), Self.end])
    }
    let (text, stats) = try await answer(server, token: "pass")
    #expect(text == "Hello")
    #expect(stats?.promptTokens == 12 && stats?.cachedTokens == 7 && stats?.outputTokens == 2)
    let request = try #require(server.requests.value.first)
    #expect(
      request.path == "v1/chat/completions" && request.headers["authorization"] == "Bearer pass")
    let body = try JSONValue(parsing: request.body).objectValue
    #expect(body?["stream"] == true && body?["max_tokens"] == 5)
  }

  @Test func problemsHaveNames() async throws {
    let cases: [(TestServer.Reply, ProviderError)] = [
      (.json(#"{"error":{"message":"no"}}"#, status: 401), .invalidCredential),
      (
        .json("{}", status: 404), .modelUnavailable("The local server doesn't have this model.")
      ),
      (.json("{}", status: 503), .localModelNotReady("The local model is still loading.")),
      (
        .json(#"{"error":{"message":"request exceeds the context size"}}"#, status: 400),
        .contextTooLong
      ),
      (
        .json(#"{"error":{"message":"broken"}}"#, status: 500),
        .server(status: 500, message: "broken")
      ),
      (
        TestServer.Reply(chunks: [Self.chunk("Hel")]),
        .streamInterrupted("The local model stopped early.")
      ),
    ]
    for (reply, expected) in cases {
      let server = try await TestServer { _, _ in reply }
      await #expect(throws: expected) { try await answer(server) }
    }
    let gone = try ChatServer(
      base: URL(string: "http://127.0.0.1:9/v1")!, token: nil, model: "m")
    await #expect(throws: ProviderError.network("The local model doesn't answer.")) {
      for try await _ in gone.generate(question) {}
    }
  }

  @Test(arguments: [
    "https://example.org/v1", "http://192.168.1.5:1234/v1", "http://localhost.example.org/v1",
    "ftp://localhost/v1",
  ])
  func nothingButThisMac(_ address: String) {
    #expect(throws: ProviderError.self) {
      try ChatServer(base: URL(string: address)!, token: nil, model: "m")
    }
  }

  @Test func redirectsAreNotFollowed() async throws {
    let other = try await TestServer { _, _ in .data(Self.end) }
    let target = other.url("v1/chat/completions").absoluteString
    let server = try await TestServer { _, _ in
      .data(Data(), status: 307, headers: ["Location": target])
    }
    await #expect(throws: ProviderError.self) { try await answer(server) }
    #expect(other.requests.value.isEmpty, "the picture of the screen stays here")
  }

  // MARK: The child process

  private static let spec = LocalModelSpec(
    id: "owl", displayName: "Owl", role: .action, runtime: .llamaCpp, actionFormat: .guiOwl,
    repository: "", revision: "", license: "",
    files: ["w.gguf", "w.mmproj.gguf"].map {
      ModelFile(path: $0, url: URL(filePath: "/x"), sha256: "", bytes: 1)
    }, residentMegabytes: 0)

  /// A stand-in for llama-server that prints the same line. Its answers come from the test's server.
  private func fake(_ script: String) throws -> (binary: URL, folder: URL) {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    for file in Self.spec.files {
      try Data("x".utf8).write(to: folder.appending(path: file.path))
    }
    let binary = folder.appending(path: "server")
    try Data("#!/bin/sh\n\(script)\n".utf8).write(to: binary)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: binary.path)
    return (binary, folder)
  }

  private func processes(_ marker: String) -> [Int32] {
    let list = Process()
    let output = Pipe()
    list.executableURL = URL(filePath: "/usr/bin/pgrep")
    list.arguments = ["-f", marker]
    list.standardOutput = output
    try? list.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    list.waitUntilExit()
    return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { Int32($0) }
  }

  @Test func theServerStartsAnswersAndEnds() async throws {
    let server = try await TestServer { request, _ in
      request.path == "health"
        ? .json("{}") : TestServer.Reply(chunks: [Self.chunk("Hello"), Self.end])
    }
    let (binary, folder) = try fake(
      """
      echo "$@" > "$(dirname "$0")/arguments"
      echo "0.02 I srv  server_on_li: listening on http://127.0.0.1:\(server.port)" >&2
      exec sleep 300
      """)
    defer { try? FileManager.default.removeItem(at: folder) }
    let runtime = LlamaServerRuntime(binary: binary, options: [], startLimit: .seconds(20))
    try await runtime.load(Self.spec, at: folder, adapter: nil)
    try await runtime.load(Self.spec, at: folder, adapter: nil)
    #expect(runtime.isLoaded)
    #expect(await runtime.residentMegabytes() != nil)
    var text = ""
    for try await case .text(let piece) in runtime.generate(question) { text += piece }
    #expect(text == "Hello")
    let password = try #require(server.requests.value.last?.headers["authorization"])
    #expect(password.count > 60)
    let arguments = try String(contentsOf: folder.appending(path: "arguments"), encoding: .utf8)
    #expect(arguments.contains("--host 127.0.0.1 --port 0"))
    #expect(!arguments.contains(password.dropFirst(7)), "other programs can read arguments")

    await runtime.unload()
    #expect(!runtime.isLoaded)
    await #expect(throws: ProviderError.self) { for try await _ in runtime.generate(question) {} }
    let deadline = ContinuousClock.now + .seconds(20)
    while !processes(folder.path).isEmpty, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(processes(folder.path).isEmpty, "nothing is left behind")
  }

  @Test func aServerThatDiesIsStartedAgain() async throws {
    let server = try await TestServer { _, _ in .json("{}") }
    let (binary, folder) = try fake(
      """
      echo x >> "$(dirname "$0")/starts"
      echo "listening on http://127.0.0.1:\(server.port)" >&2
      exec sleep 300
      """)
    defer { try? FileManager.default.removeItem(at: folder) }
    let runtime = LlamaServerRuntime(binary: binary, options: [], startLimit: .seconds(20))
    try await runtime.load(Self.spec, at: folder, adapter: nil)
    for id in processes("sleep 300")
    where getppid(of: id).map(processes(folder.path).contains) == true {
      kill(id, SIGKILL)
    }
    let deadline = ContinuousClock.now + .seconds(20)
    while !processes(folder.path).isEmpty, ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(20))
    }
    try await runtime.load(Self.spec, at: folder, adapter: nil)
    let starts = try String(contentsOf: folder.appending(path: "starts"), encoding: .utf8)
    #expect(starts.split(separator: "\n").count == 2)
    await runtime.unload()
  }

  @Test(arguments: ["exit 1", "sleep 300"])
  func aServerThatNeverStarts(_ script: String) async throws {
    let (binary, folder) = try fake(script)
    defer { try? FileManager.default.removeItem(at: folder) }
    let runtime = LlamaServerRuntime(binary: binary, options: [], startLimit: .milliseconds(1500))
    await #expect(throws: ProviderError.localModelNotReady("The local model couldn't be started."))
    {
      try await runtime.load(Self.spec, at: folder, adapter: nil)
    }
    #expect(!runtime.isLoaded)
  }

  private func getppid(of id: Int32) -> Int32? {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    return proc_pidinfo(id, PROC_PIDTBSDINFO, 0, &info, size) == size ? Int32(info.pbi_ppid) : nil
  }
}
