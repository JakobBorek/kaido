import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import LocalProvider

@Suite struct BundleTests {
  private static let root = URL(filePath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()

  @Test func theModelListIsComplete() throws {
    let lock = try JSONDecoder().decode(
      ModelsLock.self, from: Data(contentsOf: Self.root.appending(path: "config/models.lock")))
    #expect(lock.models.filter(\.isDefault).count == 1)
    #expect(Set(lock.models.map(\.id)).count == lock.models.count)
    for model in lock.models {
      #expect(model.residentMegabytes > 0, "\(model.id): measure it first")
      #expect(model.files.contains { $0.path.contains("mmproj") } && model.files.count == 2)
      for file in model.files {
        #expect(file.sha256.count == 64 && file.bytes > 100_000_000)
        #expect(file.url.scheme == "https" && file.url.host() == "huggingface.co")
        // The exact version, never "main".
        #expect(file.url.path.contains("/resolve/\(model.revision)/") && model.revision.count == 40)
      }
    }
  }

  /// WINGSUIT_APP is a built Wingsuit.app.
  @Test(
    .enabled(if: ProcessInfo.processInfo.environment["WINGSUIT_APP"] != nil, "needs a built app"))
  func theAppOffersLocalMode() async throws {
    let app = try #require(ProcessInfo.processInfo.environment["WINGSUIT_APP"])
    let bundle = try #require(Bundle(path: app))
    let models = try #require(
      LocalModels(settings: InMemorySettingsStore(), bundle: bundle))
    #expect(models.installer.catalog().model(id: nil)?.actionFormat == .tools)
  }
}
