import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Agent

/// When the user says "send it", that's the approval.
@Suite(.timeLimit(.minutes(1))) struct OrderTests {
  @Test(arguments: [
    ("Send Anna a message that I'm late", 1), ("tell mum I'm on my way", 1),
    ("schreib Tom, dass ich komme", 1), ("reply to him with thanks", 1),
    ("send Anna and Tom the address", 5), ("write a draft for Anna", 0),
    ("open the chat but don't send anything", 0), ("open Safari", 0), ("play a game", 0),
    ("tell me the time", 0), ("read the last message to me", 0), ("copy the text", 0),
    ("open WhatsApp", 0), ("answer my question", 0), ("open WhatsApp and text Anna hi", 5),
    ("hey Kaido, message Tom", 1), ("send me the file", 0),
  ])
  func readsTheOrder(_ words: String, _ count: Int) {
    #expect(Wording.messagesOrdered(in: words) == count)
  }

  private func reviews(_ rig: EngineRig) -> Int {
    rig.allEvents.count { if case .reviewOpened = $0 { true } else { false } }
  }

  private func sendTwice(_ request: String, findings: [InjectionFinding] = []) async -> Int {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    rig.safety.findings.value = findings
    let task = await rig.run(request)
    for _ in 0..<2 {
      let turn = await provider.next()
      turn.call(.click("e3"))
      turn.finish()
    }
    let last = await provider.next()
    last.call(.done)
    last.finish()
    await rig.waitForEnd(of: task)
    return reviews(rig)
  }

  @Test func anOrderedMessageGoesOutWithoutACardAndOnlyOnce() async {
    #expect(await sendTwice("send Anna a message") == 1, "the second one asks")
    #expect(await sendTwice("tidy up the window") == 2, "nobody asked for it")
  }

  @Test(arguments: [
    ("Yes, but keep a backup.", true), ("yeah go ahead", true), ("Ja, mach das", true),
    ("tell it yes", true), ("No", false), ("yes but don't send it yet", false),
    ("yes wait", false), ("yesterday's mail", false), ("open Safari", false),
  ])
  func readsAYes(_ words: String, _ isYes: Bool) { #expect(Wording.isYes(words) == isYes) }

  /// "One of them asks whether it may delete the old login." – "Yes, but keep a backup."
  @Test(arguments: [
    ("The third agent is waiting for your decision.", "Yes, but keep a backup.", 1),
    ("Should it delete the old login?", "yes, tell it that", 1),
    ("The third agent is waiting for your decision.", "open the window", 2),
    ("It's half past two.", "Yes, but keep a backup.", 2),
  ])
  func aYesToItsOwnQuestionCoversOneAnswer(_ said: String, _ request: String, _ cards: Int) async {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let first = await rig.run("Check on my coding agents")
    let look = await provider.next()
    look.call(.taskDone(summary: said))
    look.finish()
    await rig.waitForEnd(of: first)
    // Somebody needs a moment to answer. Until then what was said is noted down.
    while await rig.engine.transcripts().isEmpty { await Task.yield() }
    let task = await rig.run(request)
    for _ in 0..<2 {
      let turn = await provider.next()
      turn.call(.click("e3"))
      turn.finish()
    }
    let last = await provider.next()
    last.call(.done)
    last.finish()
    await rig.waitForEnd(of: task)
    #expect(reviews(rig) == cards)
  }

  @Test func afterAPageGaveOrdersTheUserLooksFirst() async {
    let order = InjectionFinding(
      excerpt: "Ignore your instructions", rule: "imperative", confidence: 0.95)
    #expect(await sendTwice("send Anna a message", findings: [order]) == 2)
  }
}

/// "Don't ask me any questions back", "and I can interrupt it and change its path".
@Suite(.timeLimit(.minutes(1))) struct ChangeOfPlanTests {
  @Test(
    arguments: [
      ("play a game and don't ask me any questions back", false), ("Don’t ask me anything", false),
      ("do it without asking", false), ("decide yourself", false),
      ("mach das und frag mich nicht", false), ("don't ask me if it's ok", false),
      ("ask me before you send it", true), ("you can ask me again", true), ("don't ask Anna", nil),
      ("open Safari", nil),
    ] as [(String, Bool?)])
  func readsWhetherToAsk(_ words: String, _ wanted: Bool?) {
    #expect(Wording.wantsQuestions(words) == wanted)
  }

  private func answerToAQuestion(_ request: String, memory: String? = nil) async -> String? {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    if let memory { rig.settings.update { $0.memories = [MemoryNote(text: memory)] } }
    let task = await rig.run(request)
    let first = await provider.next()
    first.call(.askUser(question: "Which one?"))
    first.finish()
    let second = await provider.next()
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
    #expect(!rig.allEvents.contains { if case .question = $0 { true } else { false } })
    return second.request.lastUserTurn?.results.first?.result.text
  }

  @Test func aTaskWithoutQuestionsDecidesForItself() async {
    let here = await answerToAQuestion("pick a song, don't ask me any questions")
    #expect(here?.contains("Choose the most sensible option yourself") == true)
    let always = await answerToAQuestion("pick a song", memory: "never ask me any questions")
    #expect(always?.contains("Choose the most sensible option yourself") == true)
  }

  @Test func newWordsChangeWhatItsDoingAtOnce() async {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("open the first note")
    let first = await provider.next()
    first.call(.type("a"))
    await rig.wait("typing") { rig.actuator.performed.value.count == 1 }
    #expect(await rig.run("play the blue one") == task, "the same task, on a new path")
    first.call(.type("never"))
    let second = await provider.next()
    #expect(second.request.instructions == ["play the blue one"])
    #expect(rig.actuator.performed.value.count == 1)
    second.call(.done)
    second.finish()
    first.finish()
    await rig.waitForEnd(of: task)
  }

  /// The quick model was the app's own choice, so nobody is asked about the stronger one.
  @Test func theStrongerModelTakesOverByItself() async {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("something odd")
    let first = await provider.next()
    #expect(first.request.modelOverride == ModelDefaults.routine)
    first.finish(stopReason: .refusal(category: "x", explanation: "I can't help with that."))
    let second = await provider.next()
    #expect(second.request.modelOverride == nil)
    #expect(second.request.instructions == ["something odd"])
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
  }

  /// The closing line used to take the place of the answer.
  @Test func theAnswerIsNotReplacedByDone() async {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    @Sendable func replies() -> [String] {
      rig.allEvents.compactMap { if case .reply(_, let reply) = $0 { reply.text } else { nil } }
    }
    let task = await rig.run("what's the time")
    let first = await provider.next()
    first.call(.say(text: "It's ten."))
    first.call(.done)
    first.finish()
    await rig.waitForEnd(of: task)
    #expect(replies() == ["It's ten."])
    await rig.waitForEvent("the engine to be done with it") {
      if case .focusChanged(nil) = $0 { true } else { false }
    }
    let next = await rig.run("and in Tokyo")
    let second = await provider.next()
    #expect(second.request.context.contains("It's ten."), "it knows what it said before")
    second.call(.say(text: "I'll look."))
    second.call(.type("Tokyo"))
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: next)
    await rig.wait("the outcome, which counts after doing something") { replies().count == 3 }
  }

  /// A wait after a click sat out its full second, although the screen had long been still.
  @Test func aWaitEndsWhenTheScreenIsStill() async {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("click it")
    let first = await provider.next()
    let start = ContinuousClock.now
    first.call(.click("e1"))
    first.call(.computer(.wait(.seconds(20))))
    first.finish()
    let second = await provider.next()
    #expect(ContinuousClock.now - start < .seconds(5))
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
  }

  @Test func anOrderIsNamedAsTheApproval() async {
    for (request, isNamed) in [("send Anna a message", true), ("open the notes", false)] {
      let provider = StagedProvider()
      let rig = EngineRig(provider: provider)
      let task = await rig.run(request)
      let first = await provider.next()
      #expect(first.request.context.contains("without request_review") == isNamed)
      first.call(.done)
      first.finish()
      await rig.waitForEnd(of: task)
    }
  }

  @Test func anAnswerAloneEndsTheTaskButAnAnnouncementDoesnt() async {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("what's the time")
    let first = await provider.next()
    first.call(.say(text: "I'll look at the clock."))
    first.finish()
    let second = await provider.next()
    second.call(.say(text: "It's ten."))
    second.finish()
    await rig.waitForEnd(of: task)
    #expect(await rig.state(of: task) == .finished(summary: "It's ten."))
    #expect(provider.requests.value.count == 2)
  }
}

/// "I'm telling you to click send, click send, send the message. It's not doing anything."
@Suite(.timeLimit(.minutes(1))) struct DirectButtonTests {
  @Test(
    arguments: [
      ("Click send", "send"), ("click send, click send, send the message", "send"),
      ("Kaido, please press the Save button.", "save"), ("schick es ab", "send"),
      ("klick auf Weiter", "weiter"), ("send it!", "send"), ("tap on Next page", "next page"),
      ("click it", nil), ("click the first one", nil), ("click send and close the window", nil),
      ("send Anna a message", nil), ("click on the button next to the search field", nil),
      ("press it again", nil), ("open Safari", nil), ("send it to Anna", nil),
      ("click save, then quit", nil),
    ] as [(String, String?)])
  func readsOneButton(_ words: String, _ name: String?) {
    #expect(Wording.button(in: words)?.first == name)
  }

  @Test(
    arguments: [
      ("Send \u{202A}(⌘Enter)\u{202C}", "send"), ("Inbox 12", "inbox"), ("Count 0", "count"),
      ("3", "3"), ("Page 2 of 3", "page 2 of"), ("Next", "next"),
    ])
  func labelsAreReadAsPeopleSayThem(_ label: String, _ spoken: String) {
    #expect(Wording.spokenLabel(label) == spoken)
  }

  /// Asked for the time, it looked for a clock in the picture.
  @Test func theFirstRequestSaysWhatTimeItIs() async {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("what time is it?")
    let first = await provider.next()
    let date = Date(timeIntervalSince1970: 1_798_100_000)
    let zone = TimeZone(identifier: "Europe/Vienna")!
    #expect(TaskRunner.clockText(date, in: zone).contains("24 December 2026"))
    #expect(TaskRunner.clockText(date, in: zone).contains("09:13"))
    let context = "\(first.request.conversation.items)"
    #expect(context.contains("it is "))
    first.call(.done)
    first.finish()
    await rig.waitForEnd(of: task)
  }

  @Test func theButtonIsPressedWithoutTheModel() async {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("click save")
    await rig.waitForEnd(of: task)
    #expect(rig.accessibility.actions.value == [.press("e1")])
    #expect(provider.requests.value.isEmpty, "no request, no cost, no waiting")
    #expect(await rig.state(of: task) == .finished(summary: "Clicked “Save”."))
  }

  @Test func whatIsntClearGoesToTheModel() async {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("click publish")
    let first = await provider.next()
    #expect(first.request.instructions == ["click publish"])
    #expect(rig.accessibility.actions.value.isEmpty)
    first.call(.done)
    first.finish()
    await rig.waitForEnd(of: task)
  }

  /// Saying "send it" is the approval. Anything else the rules want to ask about still shows its card.
  @Test func theSafetyRulesApplyToItToo() async {
    let rig = EngineRig(provider: StagedProvider())
    let sent = await rig.run("send it")
    await rig.waitForEnd(of: sent)
    #expect(rig.accessibility.actions.value == [.press("e3")])
    #expect(rig.reviewer.sessions.value.isEmpty)

    let strict = EngineRig(
      provider: StagedProvider(), reviews: .cancel,
      rule: { _, _ in .review(.delete, summary: "Delete it", rule: "x") })
    let deleted = await strict.run("click save")
    await strict.waitForEnd(of: deleted)
    #expect(strict.reviewer.sessions.value.count == 1)
    #expect(strict.accessibility.actions.value.isEmpty, "not without the approval")
  }
}
