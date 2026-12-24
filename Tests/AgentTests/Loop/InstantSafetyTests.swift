import Testing
import WingsuitCore
import WingsuitMocks
@testable import Agent

@Suite struct InstantSafetyTests {
  @Test func aCancelledInstantShortcutNeverGetsPostedOrSentToTheModel() async {
    let provider = MockProvider()
    let rig = EngineRig(
      provider: provider, reviews: .cancel,
      rule: { _, _ in
        .review(.send, summary: "Send the message", rule: "Return")
      })
    rig.instant.commands.value = ["finish it": InstantParse(command: .press(chord: "Return"))]
    let id = await rig.run("finish it")
    await rig.waitForEnd(of: id)
    #expect(rig.reviewer.sessions.value.count == 1)
    #expect(rig.instant.executed.value.isEmpty)
    #expect(provider.requests.value.isEmpty)
  }

  @Test func anApprovedInstantShortcutRunsOnce() async {
    let rig = EngineRig(
      provider: MockProvider(),
      rule: { _, _ in
        .review(.send, summary: "Send the message", rule: "Return")
      })
    let key = InstantCommand.press(chord: "Return")
    rig.instant.commands.value = ["finish it": InstantParse(command: key)]
    let id = await rig.run("finish it")
    await rig.waitForEnd(of: id)
    #expect(rig.reviewer.sessions.value.count == 1)
    #expect(rig.instant.executed.value == [key])
  }

  @Test func privateTextNeverFallsBackToTheModel() async {
    for command in [InstantCommand.type("secret"), .find("secret"), .type("harmless")] {
      let provider = MockProvider()
      let rig = EngineRig(provider: provider)
      rig.accessibility.secureInput.value = command == .type("harmless")
      rig.instant.commands.value = ["test": InstantParse(command: command)]
      let id = await rig.run("test")
      await rig.waitForEnd(of: id)
      #expect(rig.instant.executed.value.isEmpty)
      #expect(provider.requests.value.isEmpty)
    }
  }

  @Test func splitTextAndTheFindDestinationAreChecked() async {
    let rig = EngineRig(provider: MockProvider())
    rig.instant.commands.value = [
      "parts": InstantParse(command: .type("sec"), remainder: "tail"),
      "tail": InstantParse(command: .type("ret")),
    ]
    let id = await rig.run("parts")
    await rig.waitForEnd(of: id)
    #expect(rig.instant.executed.value == [.type("sec")])

    let find = EngineRig(provider: MockProvider())
    find.instant.commands.value = ["search": InstantParse(command: .find("paper"))]
    let search = await find.run("search")
    await find.waitForEnd(of: search)
    #expect(find.instant.executed.value == [.press(chord: "super+f"), .type("paper")])
    #expect(find.safety.evaluated.value.count == 2)
  }
}
