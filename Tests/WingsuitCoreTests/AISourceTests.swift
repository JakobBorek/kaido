import Foundation
import Testing

@testable import WingsuitCore

@Suite struct AISourceTests {
  private let router = URL(string: "https://openrouter.ai/api/v1")!

  @Test func switchingAwayAndBackLosesNothing() throws {
    var settings = WingsuitSettings()
    settings.customEndpoint = ChatGPTPlan.endpoint(model: "gpt-6.1-terra")
    settings.engine = .custom
    settings.customEndpoint?.offer(["gpt-6.1-terra", "gpt-6.2-sol"])
    settings.save(CustomEndpoint(baseURL: router, model: "a"), using: true)
    #expect(settings.source == .provider(router))
    settings.use(.local)
    #expect(settings.source == .local && settings.engine == .local)
    settings.use(.plan)
    #expect(settings.customEndpoint?.smarterModel == "gpt-6.2-sol")
    settings.use(.provider(URL(string: "https://nobody.example/v1")!))
    #expect(settings.source == .plan, "what isn't there can't be used")

    let copy = try JSONDecoder().decode(WingsuitSettings.self, from: JSONEncoder().encode(settings))
    #expect(copy == settings)
  }

  @Test func whatIsForgottenIsNotUsedAnyLonger() {
    var settings = WingsuitSettings()
    settings.save(CustomEndpoint(baseURL: router, model: "a"), using: true)
    settings.engine = .custom
    settings.forget(.provider(router))
    #expect(
      settings.source == .claude && settings.providers.isEmpty && settings.customEndpoint == nil)
    settings.customEndpoint = ChatGPTPlan.endpoint(model: "gpt-6.1-terra")
    settings.save(CustomEndpoint(baseURL: router, model: "a"), using: true)
    settings.engine = .custom
    settings.forget(.provider(router))
    #expect(settings.source == .plan)
  }

  /// Settings of earlier versions knew one provider.
  @Test func theOldOneIsTakenAlong() throws {
    func read(_ endpoint: String) throws -> WingsuitSettings {
      try JSONDecoder().decode(
        WingsuitSettings.self,
        from: Data(#"{"engine":"custom","customEndpoint":\#(endpoint)}"#.utf8))
    }
    let plan = try read(
      #"{"baseURL":"https://api.openai.com/v1","model":"gpt-6.1-terra","usesPlan":true}"#)
    #expect(
      plan.source == .plan && plan.planEndpoint?.model == "gpt-6.1-terra" && plan.providers.isEmpty)
    let own = try read(#"{"baseURL":"https://openrouter.ai/api/v1","model":"a"}"#)
    #expect(own.source == .provider(router) && own.providers.count == 1 && own.planEndpoint == nil)
  }

  @Test func keysOfSeveralProvidersAreOneItem() {
    let other = URL(string: "https://api.x.ai/v1")!
    var stored = BoundKey.setting("one", for: router, in: nil)
    stored = BoundKey.setting("two", for: other, in: stored)
    stored = BoundKey.setting("three", for: router, in: stored)
    #expect(
      BoundKey.key(in: stored, for: router) == "three"
        && BoundKey.key(in: stored, for: other) == "two")
    stored = BoundKey.setting(nil, for: router, in: stored)
    #expect(
      BoundKey.key(in: stored, for: router) == nil && BoundKey.key(in: stored, for: other) == "two")
    #expect(BoundKey.setting(nil, for: other, in: stored) == nil)
  }

  /// One click in the menu bar on the train, and one at home.
  @Test func theSwitchGoesToThisMacAndBack() throws {
    var settings = WingsuitSettings()
    settings.thinkOnThisMac(false)
    #expect(settings.source == .claude, "nothing to go back from")
    settings.thinkOnThisMac(true)
    #expect(settings.source == .local)
    settings = try JSONDecoder().decode(
      WingsuitSettings.self, from: JSONEncoder().encode(settings))
    settings.thinkOnThisMac(false)
    #expect(settings.source == .claude && settings.engineBefore == nil)

    settings.customEndpoint = ChatGPTPlan.endpoint(model: ChatGPTPlan.usualModel)
    settings.engine = .custom
    settings.thinkOnThisMac(true)
    settings.thinkOnThisMac(true)
    settings.thinkOnThisMac(false)
    #expect(settings.source == .plan)

    // Claude was in use, though there's a plan as well.
    settings.engine = .claude
    settings.thinkOnThisMac(true)
    settings.thinkOnThisMac(false)
    #expect(settings.source == .claude)

    // Chosen in Settings, so nothing is remembered. And what was used before may be gone.
    settings.engine = .local
    settings.thinkOnThisMac(false)
    #expect(settings.source == .plan)
    settings.thinkOnThisMac(true)
    settings.forget(.plan)
    settings.thinkOnThisMac(false)
    #expect(settings.source == .claude)
  }
}
