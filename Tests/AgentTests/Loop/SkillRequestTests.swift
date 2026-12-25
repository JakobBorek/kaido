import Testing
import WingsuitCore
import WingsuitMocks

@testable import Agent

@Suite(.timeLimit(.minutes(1))) struct SkillRequestTests {
  private func replies(_ rig: EngineRig) -> [String] {
    rig.allEvents.compactMap { if case .reply(_, let reply) = $0 { reply.text } else { nil } }
  }

  @Test func taughtInTwoSentencesAndUsedByName() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    await rig.run("Learn a new skill called Subway Surfers.")
    await rig.wait("the question") { replies(rig).last.map(WingsuitSettings.asksForSkill) == true }
    #expect(rig.settings.current.skills.isEmpty)
    await rig.run("When a train comes, swipe up. Then roll.")
    await rig.wait("the answer") { replies(rig).count == 2 }
    #expect(rig.settings.current.skills.map(\.text) == ["When a train comes, swipe up. Then roll."])
    #expect(await rig.engine.tasks().isEmpty && provider.requests.value.isEmpty, "no model needed")

    await rig.run("help me with subway surfers")
    let first = await provider.next()
    #expect(first.request.system.customInstructions.contains("When a train comes, swipe up."))
    #expect(first.request.instructions == ["help me with subway surfers"])
    first.call(.done)
    first.finish()
  }

  @Test(arguments: ["never mind", "Stop"])
  func nobodyHasToExplain(_ words: String) async {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    await rig.run("Learn a new skill")
    await rig.run(words)
    await rig.wait("the answer") { replies(rig).last == "Okay, no new skill." }
    #expect(rig.settings.current.skills.isEmpty && provider.requests.value.isEmpty)
  }

  @Test func aPasswordIsNoSkill() async {
    let rig = EngineRig(provider: StagedProvider())
    await rig.run("Learn a new skill called Login: my password is hunter2!Secret")
    await rig.wait("the answer") { replies(rig).last?.contains("don't keep passwords") == true }
    #expect(rig.settings.current.skills.isEmpty)
  }
}
