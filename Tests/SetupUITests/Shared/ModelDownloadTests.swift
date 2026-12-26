import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import SetupUI

/// Hands out progress only when the test says so, and keeps what was downloaded.
final class ScriptedInstaller: ModelInstalling {
  let received = Locked<Int64>(0)
  let isInstalled = Locked(false)
  let starts = Locked(0)
  private let feed = Locked<AsyncThrowingStream<DownloadProgress, any Error>.Continuation?>(nil)
  static let total = MockModelInstaller.model.downloadBytes

  func catalog() -> ModelsLock { ModelsLock(models: [MockModelInstaller.model]) }
  func state(of model: LocalModelSpec) async -> ModelInstallState {
    if isInstalled.value { return .installed(URL(filePath: "/dev/null")) }
    return received.value > 0 ? .partial(bytes: received.value) : .notInstalled
  }
  func install(_ model: LocalModelSpec) -> AsyncThrowingStream<DownloadProgress, any Error> {
    AsyncThrowingStream { continuation in
      starts.update { $0 += 1 }
      feed.value = continuation
    }
  }
  func remove(_ model: LocalModelSpec) async throws {
    isInstalled.value = false
    received.value = 0
  }

  func receive(_ bytes: Int64) {
    received.value = bytes
    feed.value?.yield(
      DownloadProgress(phase: .downloading, receivedBytes: bytes, totalBytes: Self.total))
  }
  func finish() {
    isInstalled.value = true
    feed.value?.finish()
  }
  func fail(_ error: any Error) { feed.value?.finish(throwing: error) }
}

/// Several models. Each download ends when the test says so.
final class QueueInstaller: ModelInstalling {
  let started = Locked<[String]>([])
  private let models: [LocalModelSpec]
  private let done = Locked<Set<String>>([])
  private let feed = Locked<AsyncThrowingStream<DownloadProgress, any Error>.Continuation?>(nil)
  init(_ models: [LocalModelSpec]) { self.models = models }

  func catalog() -> ModelsLock { ModelsLock(models: models) }
  func state(of model: LocalModelSpec) async -> ModelInstallState {
    done.value.contains(model.id) ? .installed(URL(filePath: "/dev/null")) : .notInstalled
  }
  func install(_ model: LocalModelSpec) -> AsyncThrowingStream<DownloadProgress, any Error> {
    AsyncThrowingStream { continuation in
      feed.value = continuation
      started.update { $0.append(model.id) }
    }
  }
  func remove(_ model: LocalModelSpec) async throws {}
  func finish() {
    if let last = started.value.last { done.update { _ = $0.insert(last) } }
    feed.value?.finish()
  }
}

@MainActor
@Suite struct ModelDownloadTests {
  private let installer = ScriptedInstaller()
  private let model = MockModelInstaller.model

  @Test func downloadsPausesAndGoesOn() async {
    let downloads = ModelDownloads(installer: installer)
    await downloads.refresh()
    #expect(downloads.state(of: model) == .notInstalled)
    downloads.download(model)
    #expect(await eventually { installer.starts.value == 1 })
    installer.receive(1_000)
    #expect(await eventually { downloads.activeProgress?.receivedBytes == 1_000 })
    downloads.download(model)
    downloads.pause(model)
    #expect(await eventually { downloads.state(of: model) == .paused(receivedBytes: 1_000) })
    #expect(downloads.problems.isEmpty, "Pausing isn't a problem")
    #expect(installer.starts.value == 1, "A second press doesn't start a second download")

    downloads.download(model)
    // What's already here counts from the first moment.
    #expect(downloads.activeProgress?.receivedBytes == 1_000)
    #expect(await eventually { installer.starts.value == 2 })
    installer.finish()
    #expect(await eventually { downloads.state(of: model) == .installed })
    #expect(downloads.isInstalled(nil))
  }

  @Test func keepsWhatArrivedWhenTheConnectionBreaks() async {
    let downloads = ModelDownloads(installer: installer)
    downloads.download(model)
    #expect(await eventually { installer.starts.value == 1 })
    installer.receive(500)
    installer.fail(ModelDownloadError.network("offline"))
    #expect(await eventually { downloads.state(of: model) == .paused(receivedBytes: 500) })
    #expect(downloads.problems[model.id]?.canRetry == true)
    downloads.download(model)
    #expect(downloads.problems.isEmpty)
  }

  @Test func removesAModel() async {
    installer.isInstalled.value = true
    let downloads = ModelDownloads(installer: installer)
    await downloads.refresh()
    #expect(downloads.state(of: model) == .installed)
    await downloads.remove(model)
    #expect(downloads.state(of: model) == .notInstalled)
  }

  /// Several can be ticked at once. They come one after the other, because the second may need what the first one loads.
  @Test func severalComeOneAfterTheOther() async {
    func spec(_ id: String, _ files: [(String, Int64)]) -> LocalModelSpec {
      var spec = MockModelInstaller.model
      spec.id = id
      spec.files = files.map {
        ModelFile(path: $0.0, url: URL(filePath: "/dev/null"), sha256: $0.0, bytes: $0.1)
      }
      return spec
    }
    let plain = spec("plain", [("weights", 3000), ("vision", 300)])
    let trained = spec("trained", [("weights", 3000), ("vision", 300), ("learned", 50)])
    let installer = QueueInstaller([plain, trained])
    let downloads = ModelDownloads(installer: installer)
    await downloads.refresh()
    #expect(downloads.missingBytes(for: [plain, trained]) == 3350, "what they share counts once")
    #expect(downloads.current(chosen: "plain") == nil)

    downloads.download([plain, trained])
    downloads.download([trained])
    #expect(await eventually { installer.started.value == ["plain"] })
    #expect(downloads.state(of: trained) == .waiting)
    installer.finish()
    #expect(await eventually { installer.started.value == ["plain", "trained"] })
    #expect(downloads.state(of: plain) == .installed)
    #expect(downloads.missingBytes(for: [trained]) == 50, "the rest is here already")
    #expect(downloads.better(than: plain) == nil, "it's on its way")
    #expect(downloads.current(chosen: "trained")?.id == "plain", "what's here works meanwhile")
    installer.finish()
    #expect(await eventually { downloads.state(of: trained) == .installed })
    #expect(downloads.current(chosen: "trained")?.id == "trained")
  }

  /// After an update there may be a new recommended model. The one that's here goes on working, and nothing says otherwise.
  @Test func aNewModelDoesntPutTheOldOneOutOfWork() async {
    var (new, old) = (model, model)
    (new.id, new.displayName, new.isDefault) = ("new", "New", true)
    (old.id, old.displayName, old.isDefault) = ("old", "Old", false)
    let installer = QueueInstaller([old, new])
    let downloads = ModelDownloads(installer: installer)
    await downloads.refresh()
    #expect(downloads.models.map(\.id) == ["new", "old"], "the recommended one comes first")
    #expect(!downloads.isInstalled(nil) && downloads.model(id: nil)?.id == "new")
    #expect(downloads.model(id: "old")?.id == "old", "what was chosen is what gets loaded")

    downloads.download(old)
    #expect(await eventually { installer.started.value == ["old"] })
    installer.finish()
    #expect(await eventually { downloads.state(of: old) == .installed })
    for chosen in [nil, "old", "new", "gone"] {
      #expect(downloads.isInstalled(chosen) && downloads.model(id: chosen)?.id == "old")
    }

    #expect(downloads.better(than: old)?.id == "new", "the same files, so nothing is missing")
    downloads.download(new)
    #expect(await eventually { installer.started.value == ["old", "new"] })
    installer.finish()
    #expect(await eventually { downloads.state(of: new) == .installed })
    #expect(downloads.model(id: nil)?.id == "new", "as soon as the better one is here, it's used")
    #expect(downloads.model(id: "old")?.id == "old", "unless the user chose the other one")
  }

  @Test func whoWaitsCanBeSentAway() async {
    var other = model
    other.id = "other"
    let installer = QueueInstaller([model, other])
    let downloads = ModelDownloads(installer: installer)
    await downloads.refresh()
    downloads.download([model, other])
    #expect(downloads.state(of: other) == .waiting)
    downloads.pause(other)
    #expect(await eventually { downloads.state(of: other) == .notInstalled })
    installer.finish()
    #expect(await eventually { downloads.state(of: model) == .installed })
    #expect(installer.started.value == [model.id])
  }

  @Test func explainsAFullDisk() {
    let text = ModelDownloads.explain(
      ModelDownloadError.notEnoughDiskSpace(
        neededBytes: 3_400_000_000, availableBytes: 1_100_000_000)
    ).message
    #expect(text.contains(ByteText.size(3_400_000_000)))
    #expect(text.contains(ByteText.size(1_100_000_000)))
  }

  @Test func withoutAnInstallerThereIsNothingToOffer() {
    let downloads = ModelDownloads(installer: nil)
    #expect(!downloads.isAvailable)
    #expect(!downloads.isInstalled(nil))
  }
}
