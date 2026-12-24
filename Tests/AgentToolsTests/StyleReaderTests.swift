import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import AgentTools

@Suite struct StyleReaderTests {
  @Test func looksOnlyAtTheTexts() async throws {
    let store = InMemorySettingsStore()
    store.update {
      $0.writingStyle.summary = "Old and wrong"
      $0.customInstructions = "Use Firefox"
    }
    let asked = Locked<ModelRequest?>(nil)
    let provider = MockProvider(respond: { request in
      asked.value = request
      return .done("Starts with hey.")
    })
    let reader = StyleReader(provider: provider, settings: store, usage: MockUsageTracker())
    let answer = try? await reader.describe(["hey Anna"])
    let request = try #require(asked.value)
    #expect(request.system.customInstructions.isEmpty)
    #expect(request.tools.isEmpty && !request.includesComputerTools)
    guard case .user(let turn)? = request.conversation.items.first,
      case .context(let data)? = turn.content.last
    else {
      Issue.record("The texts have to travel as data")
      return
    }
    #expect(data.contains("hey Anna"))
    _ = answer
  }
}
