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
