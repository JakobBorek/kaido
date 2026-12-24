import Foundation
import Testing
import WingsuitCore
import WingsuitMocks
@testable import AppCore

@Suite struct ProviderTests {
  @Test func missingKeyMayOnlyFallBackToTheLocalModel() async throws {
    let events = AgentEventBus()
    let stream = events.subscribe()
    let local = MockProvider(engine: .local, isMetered: false)
    let selected = SwitchingProvider(events: events, local: { local })
    let provider = try await selected.provider(for: .claude)
    #expect(provider.descriptor.engine == .local)
    events.finish()
    var warnings = 0
    for await event in stream {
      if case .problem = event { warnings += 1 }
    }
    #expect(warnings == 1)
    let paid = SwitchingProvider(events: events, local: { MockProvider(engine: .local) })
    await #expect(throws: ProviderError.missingCredential) {
      _ = try await paid.provider(for: .claude)
    }
  }

  @Test func noSilentCloudFallbackOrRetryOnNetworkErrors() async {
    let cloud = MockProvider()
    let selected = SwitchingProvider(events: AgentEventBus(), claude: { cloud })
    await #expect(throws: ProviderError.self) { _ = try await selected.provider(for: .local) }
    let unavailable = SwitchingProvider(
      events: AgentEventBus(),
      claude: { throw ProviderError.network("offline") },
      local: { MockProvider(engine: .local, isMetered: false) })
    await #expect(throws: ProviderError.network("offline")) {
      _ = try await unavailable.provider(for: .claude)
    }
    #expect(cloud.requests.value.isEmpty)
  }

  @Test func oneInstancePerHomeAndReleaseOnExit() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    do {
      let first = try #require(SingleInstance(directory: directory))
      withExtendedLifetime(first) { #expect(SingleInstance(directory: directory) == nil) }
    }
    #expect(SingleInstance(directory: directory) != nil)
  }
}
