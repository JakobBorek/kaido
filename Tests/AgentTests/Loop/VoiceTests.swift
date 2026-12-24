import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Agent

@Suite struct VoiceTests {
  private let safari = InstantCommand.openApp(
    AppCandidate(
      name: "Safari", bundleID: "com.apple.Safari",
      url: URL(filePath: "/Applications/Safari.app")))

  private func say(
    _ rig: EngineRig, _ text: String, _ utterance: Int = 1, isFinal: Bool = false
  ) {
    rig.voice.send(
      .transcript(
        TranscriptUpdate(
          utterance: utterance, stableText: text, isFinal: isFinal, at: rig.clock.now())))
  }

  private func instructions(_ provider: StagedProvider) -> [String] {
    provider.requests.value.flatMap(\.instructions)
  }

  @Test func theFirstStepStartsWhileTheUserIsStillTalking() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    rig.instant.commands.value = [
      "open safari and search": InstantParse(command: safari, remainder: "search")
    ]
    rig.speculation.decisions.value = [
      .wait, .start(.instant(safari)), .wait, .append("search for flights"),
      .finish(remainder: nil),
    ]
    say(rig, "open")
    say(rig, "open Safari and search")
    await rig.wait("Safari") { rig.instant.executed.value == [safari] }
    let task = try #require(await rig.engine.tasks().first).id
    #expect(await rig.state(of: task)?.isTerminal == false, "there may be more to come")
    say(rig, "open Safari and search for")
    say(rig, "open Safari and search for flights")
    let first = await provider.next()
    #expect(first.request.instructions == ["search for flights"])
    #expect(first.request.context.contains("Opened Safari"))
    say(rig, "open Safari and search for flights", isFinal: true)
    first.call(.done)
    first.finish()
    await rig.waitForEnd(of: task)
    #expect(rig.instant.executed.value == [safari], "never twice")
    #expect(await rig.engine.tasks().count == 1)
    #expect(!rig.latency.samples(for: .speculationDecision).isEmpty)
  }

  @Test func anInstantCommandAloneNeedsNoModel() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    rig.speculation.decisions.value = [.start(.instant(safari)), .finish(remainder: nil)]
    say(rig, "open Safari")
    say(rig, "open Safari", isFinal: true)
    await rig.wait("the end") {
      await rig.engine.tasks().first?.state == .finished(summary: "Opened Safari")
    }
    #expect(provider.requests.value.isEmpty)
    #expect(rig.instant.executed.value.count == 1)
  }

  @Test func repeatedDecisionsDontRepeatTheWork() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    rig.speculation.decisions.value = [
      .start(.model("write a poem")), .start(.model("write a poem")),
      .start(.model("write a poem about rain")), .append("write a poem"),
      .finish(remainder: "write a poem about rain and snow"),
    ]
    for text in [
      "write a poem", "write a poem", "write a poem about rain", "write a poem about rain and",
    ] {
      say(rig, text)
    }
    say(rig, "write a poem about rain and snow", isFinal: true)
    let first = await provider.next()
    first.call(.type("x"))
    first.finish()
    let second = await provider.next()
    second.call(.done)
    second.finish()
    let task = try #require(await rig.engine.tasks().first).id
    await rig.waitForEnd(of: task)
    #expect(await rig.engine.tasks().count == 1)
    let words = instructions(provider).joined(separator: " ")
    #expect(words == "write a poem about rain and snow")
  }

  @Test func detailsAppendsAndCorrectionsFindTheirTask() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("open my notes")
    let first = await provider.next()
    first.call(.type("a"))
    await rig.wait("typing") { rig.actuator.performed.value.count == 1 }
    rig.speculation.decisions.value = [.detail("the blue one"), .finish(remainder: nil)]
    say(rig, "the blue one")
    say(rig, "the blue one", isFinal: true)
    await rig.wait("both to be heard") { rig.speculation.decisions.value.isEmpty }
    first.call(.type("b"))
    await rig.wait("typing to go on") { rig.actuator.performed.value.count == 2 }
    rig.speculation.decisions.value = [.correct("no the red one"), .finish(remainder: nil)]
    say(rig, "no the red one", 2)
    say(rig, "no the red one", 2, isFinal: true)
    await rig.wait("the old reply to end") { first.isCancelled.value }
    first.call(.type("never"))
    let second = await provider.next()
    #expect(second.request.instructions == ["the blue one", "no the red one"])
    #expect(rig.actuator.performed.value.count == 2)
    second.call(.done)
    second.finish()
    first.finish()
    await rig.waitForEnd(of: task)
  }

  @Test func sayingStopStopsAtTheFirstWord() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    rig.actuator.duration.value = .seconds(20)
    let task = await rig.run("type")
    let first = await provider.next()
    first.call(.type("long"))
    await rig.waitForState("typing", of: task) { $0 == .acting }
    say(rig, "stop")
    await rig.waitForState("holding still", of: task) { $0 == .paused(.userPaused) }
    say(rig, "stop", isFinal: true)
    await rig.waitForEnd(of: task)
    #expect(await rig.state(of: task) == .stopped(.stopButton))
    #expect(rig.actuator.performed.value.isEmpty)
  }

  @Test func stopAtTheStartOfASentenceOnlyHoldsStill() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("play music")
    _ = await provider.next()
    say(rig, "stop")
    await rig.waitForState("holding still", of: task) { $0 == .paused(.userPaused) }
    rig.speculation.decisions.value = [.wait, .finish(remainder: "stop the video first")]
    say(rig, "stop the video")
    say(rig, "stop the video first", isFinal: true)
    let second = await provider.next()
    #expect(second.request.instructions.contains("stop the video first"))
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
  }

  @Test func theModelNeverHearsAnApproval() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider, reviews: .ignore)
    let task = await rig.run("finish it")
    let first = await provider.next()
    first.call(.askUser(question: "To whom?"))
    first.finish()
    await rig.waitForState("the question", of: task) {
      $0 == .paused(.waitingForAnswer("To whom?"))
    }
    say(rig, "to")
    say(rig, "to Anna", isFinal: true)
    let second = await provider.next()
    #expect(second.request.instructions == ["to Anna"])
    second.call(.click("e3"))
    second.finish()
    await rig.waitForState("the card", of: task) {
      if case .needsReview = $0 { true } else { false }
    }
    say(rig, "yes approve", 2, isFinal: true)
    try await Task.sleep(for: .milliseconds(60))
    #expect(rig.reviewer.sessions.value.first?.outcomeIfResolved == nil)
    #expect(rig.actuator.performed.value.isEmpty)
    await rig.engine.stop(task, cause: .stopButton)
  }

  /// "I want to correct it, because it has so many mistakes."
  @Test func noISaidLearnsTheWordAndDoesItRight() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("message kido")
    let first = await provider.next()
    say(rig, "no I said")
    say(rig, "No, I said Kaido.", isFinal: true)
    let second = await provider.next()
    #expect(second.request.instructions.last == "message Kaido")
    #expect(rig.settings.current.vocabulary.first?.heardAs == ["kido"])
    second.call(.done)
    second.finish()
    first.finish()
    await rig.waitForEnd(of: task)
    let count = provider.requests.value.count
    say(rig, "Learn the word Pharos", 2, isFinal: true)
    await rig.wait("the word") { rig.settings.current.vocabulary.count == 2 }
    #expect(provider.requests.value.count == count, "no model is needed for that")
  }

  @Test func speakingWhileItWorksChangesItsPathAtOnce() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("open the first note")
    let first = await provider.next()
    first.call(.type("a"))
    await rig.wait("typing") { rig.actuator.performed.value.count == 1 }
    say(rig, "play the blue one", isFinal: true)
    let second = await provider.next()
    first.call(.type("never"))
    #expect(second.request.instructions.contains { $0.contains("play the blue one") })
    #expect(rig.actuator.performed.value.count == 1)
    second.call(.done)
    second.finish()
    first.finish()
    await rig.waitForEnd(of: task)
  }

  private func pause(_ rig: EngineRig, _ text: String) {
    var update = TranscriptUpdate(utterance: 1, stableText: text, at: rig.clock.now())
    update.isLikelyOver = true
    rig.voice.send(.transcript(update))
  }

  /// The model thinks during the pause, but nothing happens before the sentence is really over.
  @Test func aPauseIsUsedToThinkAhead() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    pause(rig, "Write hello in the note.")
    let first = await provider.next()
    #expect(first.request.instructions == ["Write hello in the note."])
    first.call(.type("hello"))
    first.call(.done)
    first.finish()
    try await Task.sleep(for: .milliseconds(80))
    #expect(rig.actuator.performed.value.isEmpty, "they may still go on")
    say(rig, "Write hello in the note.", isFinal: true)
    await rig.wait("the text") { rig.actuator.performed.value.count == 1 }
    let task = try #require(await rig.engine.tasks().first?.id)
    await rig.waitForEnd(of: task)
    #expect(provider.requests.value.count == 1, "nothing was asked twice")
  }

  @Test func whoeverGoesOnIsHeardInFull() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    pause(rig, "Write to Anna that I'm late.")
    let first = await provider.next()
    first.call(.click("e3"))
    say(rig, "Write to Anna that I'm late. But don't send it yet.", isFinal: true)
    let second = await provider.next()
    #expect(rig.actuator.performed.value.isEmpty, "the half sentence did nothing")
    let words = (first.request.instructions + second.request.instructions).joined(separator: " ")
    #expect(words.contains("don't send it yet"))
    second.call(.done)
    second.finish()
    first.finish()
    let task = try #require(await rig.engine.tasks().first?.id)
    await rig.waitForEnd(of: task)
  }

  @Test func whatNeedsNoModelIsntThoughtAbout() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    for text in ["Please click the save button.", "Remember that Anna is my sister."] {
      pause(rig, text)
    }
    try await Task.sleep(for: .milliseconds(60))
    #expect(provider.requests.value.isEmpty)
  }

  @Test func quittingAppsNeverStartsFromUnfinishedSpeech() async throws {
    let rig = EngineRig(provider: StagedProvider())
    let quit = InstantCommand.quitApp(
      AppCandidate(name: "Mail", bundleID: nil, url: URL(filePath: "/Applications/Mail.app")))
    rig.speculation.decisions.value = [.start(.instant(quit)), .start(.instant(quit))]
    say(rig, "quit Mail")
    try await Task.sleep(for: .milliseconds(20))
    #expect(await rig.engine.tasks().isEmpty)
    say(rig, "quit Mail", isFinal: true)
    // Without a card: the user said it, and the app itself asks about unsaved work.
    await rig.wait("it to happen") { rig.instant.executed.value == [quit] }
    #expect(rig.reviewer.sessions.value.isEmpty)
  }

  /// "When you interrupt it, it's not doing anything": it paused on the first word and waited for the rest for good.
  @Test(arguments: [false, true])
  func aSentenceThatNeverEndsHoldsNothingUp(_ endsEmpty: Bool) async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("go")
    let first = await provider.next()
    say(rig, "stop")
    await rig.waitForState("the pause", of: task) { $0 == .paused(.userPaused) }
    // The rest was a line of a song, or somebody else, and was left out.
    if endsEmpty { say(rig, "", isFinal: true) } else { rig.voice.send(.speechEnded(at: .now())) }
    await rig.waitForState("going on", of: task) { $0.isRunning }
    let next = await provider.next()
    first.finish()
    next.call(.done)
    next.finish()
    await rig.waitForEnd(of: task)
  }

  @Test func theModelIsSwitchedByVoice() async throws {
    let rig = EngineRig(provider: StagedProvider())
    rig.speculation.decisions.value = [.start(.model("switch to a better model"))]
    say(rig, "switch to a")
    say(rig, "switch to a better model")
    try await Task.sleep(for: .milliseconds(20))
    #expect(rig.settings.current.claudeModel == nil, "not before the sentence is over")
    say(rig, "switch to a better model", isFinal: true)
    await rig.wait("the new model") { rig.settings.current.claudeModel == "claude-opus-5-6" }
    await rig.wait("the answer") {
      rig.allEvents.contains {
        if case .reply(_, let reply) = $0 { reply.text.contains("Opus 5.6") } else { false }
      }
    }
    #expect(await rig.engine.tasks().isEmpty, "nothing for the model to do")
  }

  /// "Please do this task, switch to a higher model."
  @Test func aTaskAndABetterModelInOneSentence() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    rig.speculation.decisions.value = [.start(.model("compare these hotels"))]
    say(rig, "compare these hotels")
    let first = await provider.next()
    say(rig, "compare these hotels, switch to the best model", isFinal: true)
    let second = await provider.next()
    #expect(first.isCancelled.value, "what had begun with the other model")
    #expect(second.request.modelOverride == "claude-fable-5-2")
    #expect(second.request.instructions == ["compare these hotels"])
    second.call(.done)
    second.finish()
    let task = try #require(await rig.engine.tasks().last).id
    await rig.waitForEnd(of: task)
  }

  @Test func silenceClosesTheTask() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    rig.speculation.decisions.value = [.start(.model("write hello"))]
    say(rig, "write hello")
    let first = await provider.next()
    first.call(.done)
    first.finish()
    let task = try #require(await rig.engine.tasks().first).id
    try await Task.sleep(for: .milliseconds(20))
    #expect(await rig.state(of: task)?.isTerminal == false)
    rig.voice.send(.listening(false))
    await rig.waitForEnd(of: task)
  }

  @Test func everyVoiceEventIsPassedOnInOrder() async throws {
    let rig = EngineRig(provider: StagedProvider())
    let events: [VoiceEvent] = [
      .listening(true), .level(0.2), .muted(true), .muted(false), .bargeIn,
    ]
    for event in events { rig.voice.send(event) }
    await rig.wait("all events") {
      rig.allEvents.compactMap { if case .voice(let event) = $0 { event } else { nil } } == events
    }
  }
}

@Suite struct SpeechSessionTests {
  @Test func wordsAreTakenOnce() {
    var session = SpeechSession()
    #expect(session.unconsumed(in: "open Safari") == "open Safari")
    session.consume("Open Safari,")
    #expect(session.unconsumed(in: "open Safari, and search, please") == "and search, please")
    #expect(session.unconsumed(in: "search") == "search", "only a repeated start is left out")
    #expect(session.unconsumed(in: "open safaris") == "", "the same word, read again at the end")
    #expect(session.unconsumed(in: "open the mail") == "open the mail")
    session.consume("and search")
    #expect(session.unconsumed(in: "Open Safari and search") == "")
  }
}
