import Testing
import WingsuitCore
import WingsuitMocks

@testable import Agent

@Suite(.timeLimit(.minutes(1))) struct MemoryRequestTests {
  private func replies(_ rig: EngineRig) -> [String] {
    rig.allEvents.compactMap { if case .reply(_, let reply) = $0 { reply.text } else { nil } }
  }

  @Test func itIsKeptWithoutAModelAndKnownInTheNextTask() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    await rig.run("Remember that my sister's name is Anna.")
    await rig.wait("the answer") { replies(rig) == ["I'll remember: my sister's name is Anna."] }
    #expect(rig.settings.current.memories.map(\.text) == ["my sister's name is Anna"])
    #expect(await rig.engine.tasks().isEmpty && provider.requests.value.isEmpty)

    await rig.run("write to my sister")
    let first = await provider.next()
    #expect(first.request.system.customInstructions.contains("- my sister's name is Anna"))
    first.call(.done)
    first.finish()
  }

  /// A correction that gets lost lets the task go on with the wrong thing.
  @Test(arguments: [
    "Forget about it and go back", "forget the calendar",
  ])
  func aRunningTaskHearsTheCorrection(_ words: String) async throws {
    let provider = StagedProvider()
    var settings = WingsuitSettings()
    _ = settings.apply(.remember("my work calendar is in Outlook"))
    let rig = EngineRig(provider: provider, settings: settings)
    let task = await rig.run("open the calendar")
    let first = await provider.next()
    first.call(.type("a"))
    await rig.wait("typing") { rig.actuator.performed.value.count == 1 }
    #expect(await rig.run(words) == task)
    first.finish()
    let second = await provider.next()
    #expect(second.request.instructions == [words])
    #expect(rig.settings.current.memories.count == 1, "nothing is deleted on a guess")
    #expect(!replies(rig).contains { $0.contains("don't remember") })
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
  }

  /// With a whole new request the old one ends at once, and nothing is deleted from the memory for it.
  @Test(arguments: [
    "Forget that, open Mail instead", "Forget the calendar, open Mail instead",
    "Vergiss das, öffne Mail",
  ])
  func aNewRequestTakesItsPlace(_ words: String) async throws {
    let provider = StagedProvider()
    var settings = WingsuitSettings()
    _ = settings.apply(.remember("my work calendar is in Outlook"))
    let rig = EngineRig(provider: provider, settings: settings)
    let task = await rig.run("open the calendar")
    let first = await provider.next()
    first.call(.type("a"))
    await rig.wait("typing") { rig.actuator.performed.value.count == 1 }
    let new = await rig.run(words)
    #expect(new != task)
    #expect(await rig.state(of: task) == .stopped(.replaced))
    first.finish()
    let second = await provider.next()
    #expect(second.request.instructions == [words])
    #expect(rig.settings.current.memories.count == 1, "nothing is deleted on a guess")
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: new)
  }

  @Test func fromNowOnCountsForTheRunningTaskToo() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("write two letters")
    let first = await provider.next()
    await rig.run("From now on, use the other window")
    await rig.run("Remember that Anna is my sister")
    first.finish()
    let second = await provider.next()
    let heard = second.request.instructions
    #expect(
      heard.contains("From now on, use the other window")
        && heard.contains("Remember that Anna is my sister"))
    #expect(rig.settings.current.memories.count == 2)
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
  }

  @Test func forgettingWorksWithAndWithoutATask() async throws {
    var settings = WingsuitSettings()
    _ = settings.apply(.remember("my work calendar is in Outlook"))
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider, settings: settings)
    await rig.run("Forget about the car")
    await rig.wait("the answer") { replies(rig) == ["I don't remember anything like that."] }
    #expect(await rig.engine.tasks().isEmpty)
    let task = await rig.run("open the calendar")
    let first = await provider.next()
    // Two words of the note: clearly this one.
    await rig.run("Forget that my work calendar is in Outlook")
    await rig.wait("the note to go") { rig.settings.current.memories.isEmpty }
    first.call(.done)
    first.finish()
    await rig.waitForEnd(of: task)
  }

  @Test func aSecretIsNotKept() async throws {
    let rig = EngineRig(provider: StagedProvider())
    // What the mock takes for a secret.
    await rig.run("Remember that the word is secret")
    await rig.wait("the answer") { replies(rig).count == 1 }
    #expect(rig.settings.current.memories.isEmpty)
    #expect(replies(rig).first?.contains("don't keep") == true)
  }

  @Test func itIsKeptWhenSaidDuringATask() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    await rig.run("tidy up")
    let turn = await provider.next()
    rig.speculation.decisions.value = [.finish(remainder: "Remember that my sister is Anna")]
    rig.voice.send(
      .transcript(
        TranscriptUpdate(
          utterance: 1, stableText: "Remember that my sister is Anna", isFinal: true,
          at: rig.clock.now())))
    await rig.wait("the note") {
      rig.settings.current.memories.map(\.text) == ["my sister is Anna"]
    }
    turn.call(.done)
    turn.finish()
  }
}
