import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Agent

/// However often somebody pauses to think, it stays one instruction, and the model gets all of it.
@Suite(.timeLimit(.minutes(1))) struct OneInstructionTests {
  private let safari = InstantCommand.openApp(
    AppCandidate(
      name: "Safari", bundleID: "com.apple.Safari",
      url: URL(filePath: "/Applications/Safari.app")))
  private let pause = InstantCommand.media(.playPause)

  private func say(
    _ rig: EngineRig, _ text: String, _ utterance: Int = 1, isFinal: Bool = false,
    isLikelyOver: Bool = false
  ) {
    var update = TranscriptUpdate(
      utterance: utterance, stableText: text, isFinal: isFinal, at: rig.clock.now())
    update.isLikelyOver = isLikelyOver
    rig.voice.send(.transcript(update))
  }

  private func end(_ rig: EngineRig, _ turn: StagedProvider.Reply) async throws {
    turn.call(.done)
    turn.finish()
    let task = try #require(await rig.engine.tasks().last).id
    await rig.waitForEnd(of: task)
  }

  @Test func whoGoesOnAfterAPauseIsHeardAsAWhole() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    say(rig, "Find the last mail", isLikelyOver: true)
    let first = await provider.next()
    #expect(first.request.instructions == ["Find the last mail"])
    // Thought already, and nothing is done as long as they may go on.
    first.call(.type("x"))
    try await Task.sleep(for: .milliseconds(40))
    #expect(rig.actuator.performed.value.isEmpty)
    say(rig, "Find the last mail from Anna and")
    say(rig, "Find the last mail from Anna and reply that I'm late.", isFinal: true)
    let second = await provider.next()
    #expect(first.isCancelled.value)
    #expect(
      second.request.instructions == ["Find the last mail from Anna and reply that I'm late."])
    #expect(rig.actuator.performed.value.isEmpty)
    #expect(await rig.engine.tasks().count == 1)
    try await end(rig, second)
  }

  @Test func aNewSentenceRightAfterItBelongsToIt() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider, clock: FastClock(scale: 5))
    say(rig, "Find the last mail from Anna.", isFinal: true)
    let first = await provider.next()
    first.call(.type("anna"))
    await rig.wait("the first step") { rig.actuator.performed.value.count == 1 }
    say(rig, "Reply", 2)
    say(rig, "Reply that I'm late.", 2, isFinal: true)
    let second = await provider.next()
    #expect(
      second.request.instructions == ["Find the last mail from Anna. Reply that I'm late."])
    #expect(second.request.context.contains("only paused"))
    #expect(await rig.engine.tasks().count == 1)
    // A third one, and a fourth.
    second.call(.type("b"))
    await rig.wait("the second step") { rig.actuator.performed.value.count == 2 }
    say(rig, "And then close it.", 3, isFinal: true)
    let third = await provider.next()
    #expect(
      third.request.instructions
        == ["Find the last mail from Anna. Reply that I'm late. And then close it."])
    try await end(rig, third)
  }

  /// They go on while its first step is under way. That one counts as done.
  @Test func aStepUnderWayIsntDoneTwice() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider, clock: FastClock(scale: 5))
    rig.actuator.duration.value = .milliseconds(300)
    say(rig, "Find the last mail from Anna.", isFinal: true)
    let first = await provider.next()
    first.call(.type("anna"))
    let task = try #require(await rig.engine.tasks().first).id
    await rig.waitForState("typing", of: task) { $0 == .acting }
    say(rig, "Reply that I'm late.", 2, isFinal: true)
    let second = await provider.next()
    #expect(second.request.instructions == ["Find the last mail from Anna. Reply that I'm late."])
    #expect(second.request.context.contains("only paused"))
    try await end(rig, second)
  }

  /// Later it's something said to a task that's under way, as before.
  @Test func afterAWhileItIsSomethingNew() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    say(rig, "Sort my downloads by kind.", isFinal: true)
    let first = await provider.next()
    first.call(.type("a"))
    await rig.wait("the first step") { rig.actuator.performed.value.count == 1 }
    try await rig.clock.loop.sleep(.seconds(8))
    rig.speculation.decisions.value = [.finish(remainder: "Leave the pictures alone.")]
    say(rig, "Leave the pictures alone.", 2, isFinal: true)
    let second = await provider.next()
    #expect(second.request.instructions == ["Leave the pictures alone."])
    try await end(rig, second)
  }

  @Test func aQuickCommandAndANewRequestStayWhatTheyAre() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider, clock: FastClock(scale: 5))
    rig.instant.commands.value["pause the music"] = InstantParse(command: pause)
    say(rig, "Write a long poem about rain.", isFinal: true)
    let first = await provider.next()
    rig.speculation.decisions.value = [.start(.instant(pause)), .finish(remainder: nil)]
    say(rig, "Pause the music", 2, isFinal: true)
    await rig.wait("the music") { rig.instant.executed.value == [pause] }
    #expect(
      await rig.engine.tasks().contains { $0.request.contains("poem") && !$0.state.isTerminal })
    // Nobody says the next sentence within a millisecond.
    try await Task.sleep(for: .milliseconds(80))
    rig.speculation.decisions.value = [
      .finish(remainder: "Kaido, find a hotel in Lisbon instead")
    ]
    say(rig, "Kaido, find a hotel in Lisbon instead", 3, isFinal: true)
    await rig.wait("the new one") {
      provider.requests.value.last?.instructions == ["find a hotel in Lisbon instead"]
    }
    first.finish()
    await rig.engine.stop(nil, cause: .stopButton)
  }

  /// What was opened early stays open, and the model hears the whole sentence and that this part is done.
  @Test func anAppIsOpenedEarlyAndNothingOfTheSentenceIsLost() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    rig.instant.commands.value["open safari and then"] = InstantParse(
      command: safari, remainder: "and then")
    rig.speculation.decisions.value = [.start(.instant(safari))]
    say(rig, "open Safari and then")
    await rig.wait("Safari") { rig.instant.executed.value == [safari] }
    // The last reading has other words than the first, and more of them.
    say(rig, "Open up Safari, and then find a quiet hotel in Lisbon for Friday.", isFinal: true)
    let first = await provider.next()
    #expect(
      first.request.instructions
        == ["Open up Safari, and then find a quiet hotel in Lisbon for Friday."])
    #expect(first.request.context.contains("Opened Safari"))
    #expect(rig.instant.executed.value == [safari], "never twice")
    try await end(rig, first)
  }

  /// "Open Safari." is over within a moment. What comes behind it still belongs to it.
  @Test(arguments: [
    ("And then find a hotel in Lisbon.", true), ("No, I meant the hotel in Porto.", true),
    ("Find a hotel in Lisbon.", false),
  ])
  func whatFollowsAQuickCommandKnowsIt(_ next: String, _ belongs: Bool) async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider, clock: FastClock(scale: 5))
    rig.instant.commands.value["open safari."] = InstantParse(command: safari)
    rig.speculation.decisions.value = [.start(.instant(safari))]
    say(rig, "Open Safari.", isFinal: true)
    await rig.wait("Safari") { rig.instant.executed.value == [safari] }
    try await Task.sleep(for: .milliseconds(60))
    rig.speculation.decisions.value = [.finish(remainder: next)]
    say(rig, next, 2, isFinal: true)
    let first = await provider.next()
    #expect(first.request.instructions == [belongs ? "Open Safari. " + next : next])
    #expect(first.request.context.contains("nothing twice") == belongs)
    #expect(first.request.context.contains("Opened Safari"), "either way it knows")
    #expect(rig.instant.executed.value == [safari])
    try await end(rig, first)
  }

  /// Halfway it was read as something else. The last reading counts.
  @Test func aCorrectionIsRecognizedLateAsWell() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider, clock: FastClock(scale: 5))
    rig.instant.commands.value["open safari."] = InstantParse(command: safari)
    rig.speculation.decisions.value = [.start(.instant(safari))]
    say(rig, "Open Safari.", isFinal: true)
    await rig.wait("Safari") { rig.instant.executed.value == [safari] }
    try await Task.sleep(for: .milliseconds(60))
    say(rig, "Way it's open.", 2, isLikelyOver: true)
    let first = await provider.next()
    #expect(first.request.instructions == ["Way it's open."])
    say(rig, "No wait, it's the hotel in Porto.", 2, isFinal: true)
    let second = await provider.next()
    #expect(second.request.instructions == ["Open Safari. No wait, it's the hotel in Porto."])
    try await end(rig, second)
  }

  /// One order to send stays one, in however many pieces it was said.
  @Test func oneMessageIsOrderedOnce() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider, reviews: .cancel)
    say(rig, "Write to Anna", isLikelyOver: true)
    _ = await provider.next()
    say(rig, "Write to Anna that I'm late.", isFinal: true)
    let first = await provider.next()
    first.call(.axPress("e3"))
    await rig.wait("sending") { rig.accessibility.actions.value == [.press("e3")] }
    #expect(rig.reviewer.sessions.value.isEmpty, "they've said it")
    // Once more right away is a slip. The model hears that, and nobody is asked.
    first.call(.axPress("e3"))
    first.finish()
    let second = await provider.next()
    #expect(second.request.answers.contains { $0.contains("been sent already") })
    #expect(rig.reviewer.sessions.value.isEmpty)
    // Another message is another matter.
    second.call(.type("PS"))
    second.call(.axPress("e3"))
    second.finish()
    await rig.wait("a card for the second one") { rig.reviewer.sessions.value.count == 1 }
    #expect(rig.accessibility.actions.value.count == 1)
    await rig.engine.stop(nil, cause: .stopButton)
  }
}
