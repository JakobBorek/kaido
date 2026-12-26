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
    #expect(!installer.hasAny)
    let progress = try await finish(installer, model)
    #expect(progress.last?.phase == .finished && progress.last?.fraction == 1)
    #expect(try isComplete(model))
    #expect(await installer.state(of: model) == .installed(installer.folder(of: model)))
    #expect(installer.hasAny)
    let count = server.requests.value.count
    _ = try await finish(installer, model)
    #expect(server.requests.value.count == count, "nothing is fetched twice")
    try await installer.remove(model)
    #expect(await installer.state(of: model) == .notInstalled)
  }

  /// What's published really can be downloaded, the way the app does it. After `scripts/release_models.sh`, with LIVE_ADDONS=1.
  @Test(.enabled(if: ProcessInfo.processInfo.environment["LIVE_ADDONS"] != nil))
  func whatTheModelsLearnedIsThere() async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent()
    let lock = try JSONDecoder().decode(
      ModelsLock.self, from: Data(contentsOf: root.appending(path: "config/models.lock")))
    let trained = lock.models.filter { $0.addOn != nil }
    try #require(!trained.isEmpty)
    for var model in trained {
      model.files = [try #require(model.addOn)]
      let installer = installer(model)
      let progress = try await finish(installer, model)
      #expect(progress.last?.phase == .finished)
      #expect(await installer.state(of: model) == .installed(installer.folder(of: model)))
    }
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

  /// A trained model is the same large file with a small one beside it. Nobody loads the large one twice.
  @Test func whatTwoModelsShareIsLoadedOnce() async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let server = try await TestServer { request, _ in Self.good(request) }
    let plain = model(server)
    var trained = plain
    trained.id = "trained"
    trained.files[1].path = "learned.lora.gguf"
    let installer = ModelInstaller(
      lock: ModelsLock(models: [plain, trained]), folder: folder, retries: [.zero],
      availableBytes: { _ in .max / 2 })
    _ = try await finish(installer, plain)
    let count = server.requests.value.count
    let progress = try await finish(installer, trained)
    #expect(server.requests.value.count == count, "everything was here already")
    #expect(progress.last?.fraction == 1)
    #expect(trained.addOn?.path == "learned.lora.gguf" && plain.addOn == nil)
    // Each has its own: deleting one leaves the other whole.
    try await installer.remove(plain)
    let place = installer.folder(of: trained)
    #expect(await installer.state(of: trained) == .installed(place))
    #expect(try Data(contentsOf: place.appending(path: "weights.gguf")) == Self.weights)
    // Now there's nothing to copy from.
    try await installer.remove(trained)
    _ = try await finish(installer, trained)
    #expect(server.requests.value.count == count + 2)
  }

  /// After an update of the app there's a newer add-on in the list. The model works on with the old one until the new one is here.
  @Test func whatItHasLearnedSinceComesByItself() async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let isOnline = Locked(false)
    let server = try await TestServer { request, _ in
      isOnline.value ? Self.good(request) : .data(Data(), status: 503)
    }
    var before = model(server)
    before.files[1].path = "owl-1.lora.gguf"
    before.files[1].url = server.url("one/vision.gguf")
    isOnline.value = true
    _ = try await finish(installer(before), before)

    var after = before
    after.files[1].path = "owl-2.lora.gguf"
    after.files[1].url = server.url("two/vision.gguf")
    isOnline.value = false
    let installer = installer(after)
    let home = installer.folder(of: after)
    #expect(await installer.state(of: after) == .installed(home) && installer.hasAny)
    #expect(installer.addOns(of: after).map(\.lastPathComponent) == ["owl-1.lora.gguf"])
    // No internet: everything stays as it was.
    await installer.updateAddOns()
    #expect(installer.addOns(of: after).map(\.lastPathComponent) == ["owl-1.lora.gguf"])
    isOnline.value = true
    let count = server.requests.value.count
    await installer.updateAddOns()
    #expect(server.requests.value.count == count + 1, "only the small file")
    #expect(installer.addOns(of: after).map(\.lastPathComponent) == ["owl-2.lora.gguf"])
    let names = try FileManager.default.contentsOfDirectory(atPath: home.path)
    #expect(names.sorted() == ["owl-2.lora.gguf", "weights.gguf"])
    await installer.updateAddOns()
    #expect(server.requests.value.count == count + 1)
  }

  /// A second add-on is about something else. Until it's here the model works as it did before there was one.
  @Test func aSecondAddOnIsExtra() async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let server = try await TestServer { request, _ in Self.good(request) }
    var before = model(server)
    before.files[1].path = "owl-1.lora.gguf"
    before.files[1].url = server.url("one/vision.gguf")
    _ = try await finish(installer(before), before)
    var after = before
    after.files.append(before.files[1])
    after.files[2].path = "owl-moves-1.lora.gguf"
    after.files[2].url = server.url("two/vision.gguf")
    let installer = installer(after)
    #expect(await installer.state(of: after) == .installed(installer.folder(of: after)))
    #expect(installer.addOns(of: after).map(\.lastPathComponent) == ["owl-1.lora.gguf"])
    let count = server.requests.value.count
    await installer.updateAddOns()
    #expect(server.requests.value.count == count + 1, "only what's missing")
    #expect(
      installer.addOns(of: after).map(\.lastPathComponent)
        == ["owl-1.lora.gguf", "owl-moves-1.lora.gguf"])
  }

  /// What the app can't use is taken out once it's here, and only if the result is exactly the expected one.
  @Test(arguments: [true, false])
  func aModelIsSlimmedDownOrStaysAsItCame(_ isExpected: Bool) async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let whole = TinyModel.sample().data
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let (old, new) = (folder.appending(path: "old"), folder.appending(path: "new"))
    try whole.write(to: old)
    try ModelDiet.slim(old, to: new)
    let slim = try Data(contentsOf: new)
    let sum = SHA256.hash(data: slim).map { String(format: "%02x", $0) }.joined()
    let server = try await TestServer { _, _ in .data(whole) }
    var model = model(server)
    model.files = [
      ModelFile(
        path: "weights.gguf", url: server.url("weights.gguf"),
        sha256: SHA256.hash(data: whole).map { String(format: "%02x", $0) }.joined(),
        bytes: Int64(whole.count),
        slim: .init(
          sha256: isExpected ? sum : String(repeating: "0", count: 64), bytes: Int64(slim.count)))
    ]
    let installer = installer(model)
    _ = try await finish(installer, model)
    let place = installer.folder(of: model)
    #expect(await installer.state(of: model) == .installed(place))
    let weights = place.appending(path: "weights.gguf")
    #expect(try Data(contentsOf: weights) == (isExpected ? slim : whole))
    #expect(try FileManager.default.contentsOfDirectory(atPath: place.path) == ["weights.gguf"])
    // One from before the app could do that.
    try whole.write(to: weights)
    #expect(await installer.state(of: model) == .installed(place))
    await installer.slimInstalled()
    #expect(try Data(contentsOf: weights) == (isExpected ? slim : whole))
    #expect(server.requests.value.count == 1)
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
