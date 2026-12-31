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
    _ rig: EngineRig, _ text: String, _ utterance: Int = 1, isFinal: Bool = false,
    isLikelyOver: Bool = false
  ) {
    var update = TranscriptUpdate(
      utterance: utterance, stableText: text, isFinal: isFinal, at: rig.clock.now())
    update.isLikelyOver = isLikelyOver
    rig.voice.send(.transcript(update))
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
      .wait, .start(.instant(safari)), .append("search for"),
    ]
    say(rig, "open")
    say(rig, "open Safari and search")
    await rig.wait("Safari") { rig.instant.executed.value == [safari] }
    let task = try #require(await rig.engine.tasks().first).id
    #expect(await rig.state(of: task)?.isTerminal == false, "there may be more to come")
    say(rig, "open Safari and search for")
    #expect(provider.requests.value.isEmpty, "half a sentence is no order")
    say(rig, "open Safari and search for flights", isLikelyOver: true)
    let first = await provider.next()
    #expect(first.request.instructions == ["open Safari and search for flights"], "all of it")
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

  /// The comma isn't the end. Handed to the model, it would have been two timers.
  @Test func whatNeedsNoModelWaitsForTheEndOfTheSentence() async throws {
    let provider = StagedProvider()
    let moves = MockDirectMoves(.success(DirectMoveResult("“Pasta” rings in 12 minutes.")))
    let rig = EngineRig(provider: provider, adjust: { $0.moves = moves })
    let (half, whole) = ("set a timer for 12 minutes", "set a timer for 12 minutes, for the pasta")
    let timer = DirectMove.plan(PlanRequest(.timer, title: "Pasta", minutes: 12))
    rig.instant.commands.value[half] = InstantParse(
      command: .direct(.plan(PlanRequest(.timer, minutes: 12))))
    rig.instant.commands.value[whole] = InstantParse(command: .direct(timer))
    rig.speculation.decisions.value = [.start(.model(half)), .finish(remainder: whole)]
    say(rig, half + ",")
    try await Task.sleep(for: .milliseconds(60))
    #expect(provider.requests.value.isEmpty && moves.made.value.isEmpty)
    say(rig, whole, isFinal: true)
    await rig.wait("the timer") { moves.made.value == [timer] }
    #expect(provider.requests.value.isEmpty)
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
    rig.speculation.decisions.value = [.detail("the blue"), .detail("the blue one")]
    say(rig, "the blue one")
    say(rig, "the blue one", isFinal: true)
    await rig.wait("the old reply to end") { first.isCancelled.value }
    first.call(.type("never"))
    let second = await provider.next()
    #expect(second.request.instructions == ["the blue one"])
    second.call(.type("b"))
    await rig.wait("typing to go on") { rig.actuator.performed.value.count == 2 }
    rig.speculation.decisions.value = [.wait, .correct("no the red one")]
    say(rig, "no the red one", 2)
    say(rig, "no the red one", 2, isFinal: true)
    let third = await provider.next()
    second.call(.type("never"))
    #expect(third.request.instructions == ["no the red one"])
    #expect(rig.actuator.performed.value.count == 2)
    third.call(.done)
    third.finish()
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
    await rig.waitForState("holding still", of: task) { $0 == .paused(.listening) }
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
    await rig.waitForState("holding still", of: task) { $0 == .paused(.listening) }
    rig.speculation.decisions.value = [.wait, .finish(remainder: "stop the video first")]
    say(rig, "stop the video")
    say(rig, "stop the video first", isFinal: true)
    let second = await provider.next()
    #expect(second.request.instructions.contains("stop the video first"))
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
  }

  /// "If you're watching a video: hey Kaido, hide." Whatever it's doing goes on out of sight.
  @Test func sentAwayInTheMiddleOfATaskItGoesOn() async {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("sort my downloads")
    let first = await provider.next()
    say(rig, "Hey Kaido")
    say(rig, "Hey Kaido, hide", isFinal: true)
    await rig.wait("being sent away") {
      rig.allEvents.contains { if case .hideRequested = $0 { true } else { false } }
    }
    first.call(.click("e3"))
    first.finish()
    let second = await provider.next()
    let isMentioned = second.request.instructions.contains { $0.lowercased().contains("hide") }
    #expect(!isMentioned, "the words are no part of the task")
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
  }

  /// "Pause the music, I'm on the phone" is one wish and a reason for it.
  @Test func aReasonIsNoSecondTask() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let whole = "pause the music, I'm on the phone"
    rig.instant.commands.value[whole.lowercased()] = InstantParse(
      command: .playPause, remainder: "I'm on the phone")
    let task = await rig.run(whole)
    await rig.waitForEnd(of: task)
    #expect(provider.requests.value.isEmpty)
    for reason in [
      "I'm on the phone", "because the baby is sleeping", "someone's at the door",
      "ich bin am Telefon",
      "weil ich schlafen will gleich", "it's too loud", "I have a meeting",
    ] {
      #expect(Wording.isOnlyAReason(reason) == !reason.contains("will"), "\(reason)")
    }
    for wish in [
      "I'm looking for my tax return", "I need the invoice", "open Mail", "I want to hear jazz",
      "I have to send Anna a message", "ich brauche die Rechnung",
      "I'm on the phone, then open Notes",
    ] {
      #expect(!Wording.isOnlyAReason(wish), "\(wish)")
    }
  }

  /// "Hide the sidebar or show it?" "Hide." Then the sidebar is meant.
  @Test func anAnswerIsNoOrderToGo() async {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("change the sidebar")
    let first = await provider.next()
    first.call(.askUser(question: "Hide it or show it?"))
    first.finish()
    await rig.waitForState("the question", of: task) {
      $0 == .paused(.waitingForAnswer("Hide it or show it?"))
    }
    say(rig, "hide", isFinal: true)
    let second = await provider.next()
    #expect(second.request.instructions == ["hide"])
    #expect(!rig.allEvents.contains { if case .hideRequested = $0 { true } else { false } })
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

  /// It holds still at the second word, long before the sentence is over.
  @Test func itHoldsStillWhileSomebodyTalks() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    rig.actuator.duration.value = .seconds(20)
    let task = await rig.run("open the first note")
    let first = await provider.next()
    first.call(.type("long"))
    await rig.waitForState("typing", of: task) { $0 == .acting }
    say(rig, "no")
    say(rig, "no the")
    await rig.waitForState("listening", of: task) { $0 == .paused(.listening) }
    #expect(rig.actuator.performed.value.isEmpty, "not even the action under way goes on")
    say(rig, "no the second one", isFinal: true)
    let second = await provider.next()
    #expect(second.request.instructions == ["no the second one"])
    #expect(second.request.context.contains("interrupted you"))
    rig.actuator.duration.value = .zero
    second.call(.done)
    second.finish()
    first.finish()
    await rig.waitForEnd(of: task)
    #expect(await rig.state(of: task)?.isTerminal == true)
  }

  /// While it only thinks, nothing of the old answer is used any more.
  @Test func thinkingStopsForNewWordsToo() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("open the first note")
    let first = await provider.next()
    say(rig, "wait open")
    await rig.waitForState("listening", of: task) { $0 == .paused(.listening) }
    await rig.wait("the old request to end") { first.isCancelled.value }
    first.call(.type("never"))
    say(rig, "wait open the second", isFinal: true)
    let second = await provider.next()
    #expect(rig.actuator.performed.value.isEmpty)
    second.call(.done)
    second.finish()
    first.finish()
    await rig.waitForEnd(of: task)
  }

  @Test func withItsNameInFrontTheOldTaskIsPushedAside() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let old = await rig.run("write a long letter")
    let first = await provider.next()
    first.call(.type("Dear"))
    await rig.wait("typing") { rig.actuator.performed.value.count == 1 }
    rig.speculation.decisions.value = [
      .wait, .finish(remainder: "Kaido, find a hotel in Lisbon"),
    ]
    say(rig, "Kaido, find a")
    say(rig, "Kaido, find a hotel in Lisbon", isFinal: true)
    await rig.waitForEnd(of: old)
    #expect(await rig.state(of: old) == .stopped(.replaced))
    let second = await provider.next()
    #expect(second.request.instructions == ["find a hotel in Lisbon"])
    #expect(second.request.context.contains("write a long letter"), "it knows what came before")
    first.call(.type("never"))
    #expect(rig.actuator.performed.value.count == 1)
    second.call(.done)
    second.finish()
    first.finish()
  }

  /// Words that come to nothing cost a moment, not the task.
  @Test func itGoesOnWhenNothingWasMeant() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("open the first note")
    let first = await provider.next()
    say(rig, "la la")
    await rig.waitForState("listening", of: task) { $0 == .paused(.listening) }
    say(rig, "", isFinal: true)
    let second = await provider.next()
    second.call(.done)
    second.finish()
    first.finish()
    await rig.waitForEnd(of: task)
  }

  @Test(arguments: [
    ("Kaido, open Safari instead", "open Safari instead" as String?),
    ("Hey Kaido, play some music please", "play some music please"),
    ("no, forget that and open my calendar", "forget that and open my calendar"),
    ("Okay Kaido, no, find a hotel", "find a hotel"),
    ("Kaido, the blue one", nil), ("Kaido, that is wrong", nil), ("the second one", nil),
    ("open Safari", nil), ("and then close Safari instead", nil), ("Kaido", nil),
    ("Kaido stop", nil),
    ("make it a little bigger", nil),
  ])
  func whatPushesATaskAside(_ words: String, _ new: String?) {
    #expect(Wording.replacement(words) == new)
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
    await rig.waitForState("the pause", of: task) { $0 == .paused(.listening) }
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
    say(rig, "compare these hotels", isLikelyOver: true)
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
    say(rig, "write hello", isLikelyOver: true)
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
