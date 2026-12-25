import AppKit
import Testing
import WingsuitCore

@testable import AppCore

@MainActor
@Suite struct ModelMenuTests {
  @Test func showsWhatCanBeChosenAndWhatIs() {
    let item = NSMenuItem(title: "Model", action: nil, keyEquivalent: "")
    item.submenu = NSMenu()
    var settings = WingsuitSettings()
    settings.engine = .custom
    settings.customEndpoint = ChatGPTPlan.endpoint(model: ChatGPTPlan.usualModel)
    settings.customEndpoint?.offer(["gpt-6.1-terra", "gpt-6.2-sol", "gpt-6-luna"])
    StatusItemController.fill(item, from: settings)
    #expect(item.title == "Model: Automatic" && !item.isHidden)
    #expect(
      item.submenu?.items.map(\.title) == [
        "Automatic", "", "GPT-6.1 Terra (fastest, 4.0 s)", "GPT-6.2 Sol (smarter, 4.2 s)",
      ])

    settings.chosenModel = "gpt-6.2-sol"
    StatusItemController.fill(item, from: settings)
    #expect(item.title == "Model: GPT-6.2 Sol")
    #expect(item.submenu?.items.filter { $0.state == .on }.count == 1)

    // A server of one's own has one model, so there's nothing to choose.
    settings.customEndpoint = CustomEndpoint(
      baseURL: URL(string: "http://localhost:1")!, model: "m")
    StatusItemController.fill(item, from: settings)
    #expect(item.isHidden)
  }
}
