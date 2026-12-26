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
      let whole = model.files.filter { !model.addOns.contains($0) }
      #expect(whole.contains { $0.path.contains("mmproj") } && whole.count == 2)
      // What was learned for this app is a small file of our own, and needs the model's own language.
      #expect((model.addOn != nil) == (model.actionFormat == .lines))
      for learned in model.addOns {
        #expect(learned.sha256.count == 64 && learned.bytes > 10_000_000)
        #expect(learned.url.absoluteString.hasPrefix("\(AppIdentity.source)/releases/download/"))
        #expect(learned.url.lastPathComponent == learned.path)
      }
      for file in whole {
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
