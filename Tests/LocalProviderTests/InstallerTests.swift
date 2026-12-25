import CryptoKit
import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import LocalProvider

@Suite(.timeLimit(.minutes(1))) struct InstallerTests {
  private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  private static let weights = Data((0..<300_000).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 3) })
  private static let vision = Data("eyes".utf8)

  private func model(_ server: TestServer, sha: String? = nil) -> LocalModelSpec {
    func file(_ path: String, _ data: Data, _ sha: String? = nil) -> ModelFile {
      ModelFile(
        path: path, url: server.url(path),
        sha256: sha ?? SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
        bytes: Int64(data.count))
    }
    return LocalModelSpec(
      id: "owl", displayName: "Owl", role: .action, runtime: .llamaCpp, actionFormat: .guiOwl,
      repository: "x/y", revision: "abc", license: "mit",
      files: [file("weights.gguf", Self.weights, sha), file("sub/vision.gguf", Self.vision)],
      residentMegabytes: 1)
  }

  private func installer(_ model: LocalModelSpec, free: Int64 = .max / 2) -> ModelInstaller {
    ModelInstaller(
      lock: ModelsLock(models: [model]), folder: folder, retries: [.zero, .zero, .zero],
      availableBytes: { _ in free })
  }

  /// Answers like a good content server, with ranges.
  private static func good(_ request: TestServer.Request) -> TestServer.Reply {
    let data = request.path.hasSuffix("vision.gguf") ? vision : weights
    guard let start = request.rangeStart else { return .data(data) }
    return .data(
      data.dropFirst(start), status: 206,
      headers: ["Content-Range": "bytes \(start)-\(data.count - 1)/\(data.count)"])
  }

  private func finish(_ installer: ModelInstaller, _ model: LocalModelSpec) async throws
    -> [DownloadProgress]
  {
    var all: [DownloadProgress] = []
    for try await progress in installer.install(model) { all.append(progress) }
    return all
  }

  private func isComplete(_ model: LocalModelSpec) throws -> Bool {
    let home = folder.appending(path: "owl")
    return try Data(contentsOf: home.appending(path: "weights.gguf")) == Self.weights
      && Data(contentsOf: home.appending(path: "sub/vision.gguf")) == Self.vision
      && !FileManager.default.fileExists(atPath: home.appending(path: "weights.gguf.partial").path)
  }

  @Test func downloadsChecksAndRemoves() async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let server = try await TestServer { request, _ in Self.good(request) }
    let model = model(server)
    let installer = installer(model)
    #expect(await installer.state(of: model) == .notInstalled)
    let progress = try await finish(installer, model)
    #expect(progress.last?.phase == .finished && progress.last?.fraction == 1)
    #expect(try isComplete(model))
    #expect(await installer.state(of: model) == .installed(installer.folder(of: model)))
    let count = server.requests.value.count
    _ = try await finish(installer, model)
    #expect(server.requests.value.count == count, "nothing is fetched twice")
    try await installer.remove(model)
    #expect(await installer.state(of: model) == .notInstalled)
  }

  @Test func aBrokenConnectionGoesOnWhereItStopped() async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let part = folder.appending(path: "owl/weights.gguf.partial").path
    let server = try await TestServer { request, count in
      if count == 0 {
        return TestServer.Reply(chunks: [Self.weights.prefix(100_000)], breaksOff: true) {
          for _ in 0..<500 {
            let size = try? FileManager.default.attributesOfItem(atPath: part)[.size] as? Int
            if size == 100_000 { return }
            try? await Task.sleep(for: .milliseconds(10))
          }
        }
      }
      return count == 1 ? .data(Data(), status: 503) : Self.good(request)
    }
    let model = model(server)
    _ = try await finish(installer(model), model)
    #expect(try isComplete(model))
    #expect(server.requests.value.dropFirst().first?.rangeStart == 100_000)
  }

  @Test func pausingKeepsWhatIsThere() async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let isSlow = Locked(true)
    let server = try await TestServer { request, _ in
      guard isSlow.value else { return Self.good(request) }
      let parts = stride(from: 0, to: 300_000, by: 30_000).map { Self.weights[$0..<$0 + 30_000] }
      return TestServer.Reply(chunks: parts.map { Data($0) }, pause: .milliseconds(60))
    }
    let model = model(server)
    let installer = installer(model)
    let work = Task { try await finish(installer, model) }
    var kept: Int64 = 0
    while kept < 60_000 {
      if case .partial(let bytes) = await installer.state(of: model) { kept = bytes }
      try await Task.sleep(for: .milliseconds(5))
    }
    work.cancel()
    _ = await work.result
    isSlow.value = false
    _ = try await finish(installer, model)
    #expect(try isComplete(model))
    #expect((server.requests.value.compactMap(\.rangeStart).first ?? 0) >= 60_000)
  }

  @Test func aServerWithoutRangesStartsOver() async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let server = try await TestServer { request, count in
      count == 0
        ? TestServer.Reply(chunks: [Data(repeating: 9, count: 5000)], breaksOff: true)
        : .data(request.path.hasSuffix("vision.gguf") ? Self.vision : Self.weights)
    }
    let model = model(server)
    _ = try await finish(installer(model), model)
    #expect(try isComplete(model))
  }

  @Test func aDamagedFileIsNeverUsed() async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let server = try await TestServer { request, _ in Self.good(request) }
    let model = model(server, sha: String(repeating: "0", count: 64))
    let installer = installer(model)
    await #expect(throws: ModelDownloadError.checksumMismatch("weights.gguf")) {
      try await finish(installer, model)
    }
    #expect(await installer.state(of: model) == .notInstalled)
    #expect(server.requests.value.count == 2, "tried again once")
  }

  @Test func aMissingFileIsNotTriedAgain() async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let server = try await TestServer { _, _ in .data(Data(), status: 404) }
    let model = model(server)
    await #expect(throws: ModelDownloadError.network("The server answered 404.")) {
      try await finish(installer(model), model)
    }
    #expect(server.requests.value.count == 1)
  }

  @Test func aFullDiskIsNoticedFirst() async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let server = try await TestServer { request, _ in Self.good(request) }
    let model = model(server)
    let needed = model.downloadBytes + ModelInstaller.reserve
    await #expect(
      throws: ModelDownloadError.notEnoughDiskSpace(neededBytes: needed, availableBytes: 5)
    ) { try await finish(installer(model, free: 5), model) }
    #expect(server.requests.value.isEmpty)
  }

  @Test(arguments: ["../out", "/etc/x", "a//b", ".hidden", "a/../b"])
  func filesStayInTheirFolder(_ path: String) async throws {
    let server = try await TestServer { request, _ in Self.good(request) }
    var model = model(server)
    model.files[0].path = path
    await #expect(throws: ModelDownloadError.self) { try await finish(installer(model), model) }
    #expect(server.requests.value.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: folder.path))
  }
}
