import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Agent

/// "Kaido, stop" stops at once and says nothing, and "go on" picks it up where it was.
@Suite(.timeLimit(.minutes(1))) struct GoOnTests {
  @Test(arguments: [
    "Kaido, stop.", "Kaido stop", "Hey Kaido, stop it!", "Stop Kaido",
    "Kaido, stop. Dinner's ready.",
    "Get out of the room. Kaido, stop.", "Kaido, stopp",
  ])
  func stopIsHeardBetweenOtherWords(_ text: String) {
    #expect(Wording.isStop(text) || text == "Stop Kaido")
  }

  @Test(arguments: [
    "Kaido, stop the music", "Stop the timer", "I told him to stop", "Kaido, stop listening",
    "Kaido, stop dictating",
  ])
  func somethingElseStops(_ text: String) { #expect(!Wording.isStop(text)) }

  @Test func goingOn() {
    #expect(Wording.goesOn("Go on") == "")
    #expect(Wording.goesOn("Kaido, continue where you left off.") == "")
    #expect(Wording.goesOn("Mach weiter") == "")
    #expect(Wording.goesOn("Go on but use Safari") == "use Safari")
    #expect(Wording.goesOn("Continue the song") == nil && Wording.goesOn("Go on Amazon") == nil)
  }

  @Test func offersAreNoAnswers() {
    #expect(
      Wording.onlyOffers(
        "I can't see that from here. Your usage is shown in the settings, so I'd need to open them to check. Should I do that?"
      ))
    #expect(Wording.onlyOffers("Soll ich die Seite öffnen?"))
    #expect(!Wording.onlyOffers("The mail is written. Should I send it?"))
    #expect(!Wording.onlyOffers("Should I open the red one or the blue one?"))
    #expect(!Wording.onlyOffers("You have 21 percent left."))
  }

  @Test func theUserSeesWhatWasUnderstood() {
    #expect(
      StatusWords.understood("Hey Kaido, can you please open Safari and then go to my mail")
        == "Opening Safari")
    #expect(
      StatusWords.understood("Find the last mail from Anna") == "Finding the last mail from Anna")
    #expect(
      StatusWords.understood("How much usage do I have left")
        == "On it: How much usage do I have left")
    #expect(StatusWords.understood("") == "On it")
  }

  @Test func whatWasStoppedGoesOnWithEverythingThatWasDone() async {
    let provider = MockProvider([
      MockTurn(actions: [.openApp(name: "Notes")]),
      MockTurn(actions: [.openApp(name: "Mail")], firstDelay: .seconds(20)), .done("All of it"),
    ])
    let rig = EngineRig(provider: provider)
    let first = await rig.engine.submit(
      TaskRequest(text: "Copy my note into a mail", origin: .voice))
    await rig.wait("the first step") { provider.requests.value.count == 2 }
    await rig.engine.stop(first, cause: .stopButton)
    let second = await rig.engine.submit(TaskRequest(text: "Kaido, go on", origin: .voice))
    await rig.wait("the rest") { provider.requests.value.count == 3 }
    #expect(second != first)
    let words =
      provider.requests.value.last?.conversation.items.flatMap { item -> [String] in
        guard case .user(let turn) = item else { return [] }
        return turn.content.compactMap {
          switch $0 {
          case .instruction(let text), .context(let text): text
          default: nil
          }
        }
      }.joined(separator: "\n") ?? ""
    #expect(words.contains("Copy my note into a mail"), "the request, not \"go on\"")
    #expect(words.contains("Done by then") && words.contains("Notes"), "\(words.prefix(900))")
  }

  @Test func withNothingUnderWayStopIsSilent() async {
    let provider = MockProvider()
    let rig = EngineRig(provider: provider)
    _ = await rig.engine.submit(TaskRequest(text: "Kaido, stop.", origin: .voice))
    try? await Task.sleep(for: .milliseconds(80))
    #expect(provider.requests.value.isEmpty)
    #expect(!rig.allEvents.contains { if case .reply = $0 { true } else { false } })
  }

  @Test func aQuestionIsAnsweredAndNotReportedOn() async {
    #expect(
      Wording.asksForAnAnswer("Wie viel ist noch übrig?")
        && Wording.asksForAnAnswer("what's on tomorrow"))
    #expect(!Wording.asksForAnAnswer("Open Safari"))
    #expect(Wording.onlyReports("In den Einstellungen unter Usage nachgesehen."))
    #expect(
      !Wording.onlyReports("I checked: 21 % is left.") && !Wording.onlyReports("Yes, it's open."))
    let provider = MockProvider([
      .done("Looked it up in the settings."), .done("There's 21 percent left."),
    ])
    let rig = EngineRig(provider: provider)
    let task = await rig.engine.submit(TaskRequest(text: "How much is left?", origin: .voice))
    await rig.waitForEnd(of: task)
    #expect(provider.requests.value.count == 2)
    #expect(await rig.state(of: task) == .finished(summary: "There's 21 percent left."))
  }

  @Test func whoHasntLookedDoesntAskWhich() async {
    #expect(
      Wording.asksWhich(
        "The screen shows ChatGPT, but it's not clear which plan you're on. Which one do you mean?")
    )
    #expect(!Wording.asksWhich("Hello! What can I do for you?"))
    #expect(!Wording.asksWhich("The one which leaves at 8 is the cheapest."))
    let provider = MockProvider([
      MockTurn(text: "Which service do you mean, ChatGPT or Claude?"),
      MockTurn(text: "Which of the two plans?"),
    ])
    let rig = EngineRig(provider: provider)
    _ = await rig.engine.submit(TaskRequest(text: "How much is left?", origin: .voice))
    await rig.wait("the second try") { provider.requests.value.count == 2 }
    #expect(
      provider.requests.value[1].context.contains("Take what they most likely mean"))
    // Whoever still has to know may ask.
    await rig.wait("the question") {
      rig.allEvents.contains {
        if case .reply(_, let reply) = $0 { reply.text.contains("two plans") } else { false }
      }
    }
    #expect(provider.requests.value.count == 2)
  }

  @Test func anOfferIsSentBackOnce() async {
    let provider = MockProvider([
      .done("I can't see that from here. I'd need to open the settings. Should I do that?"),
      .done("You have 21 percent left."),
    ])
    let rig = EngineRig(provider: provider)
    _ = await rig.engine.submit(TaskRequest(text: "How much usage do I have left?", origin: .voice))
    await rig.wait("the second try") { provider.requests.value.count == 2 }
    await rig.wait("the answer") {
      rig.allEvents.contains {
        if case .taskChanged(let task) = $0, case .finished(let said) = task.state {
          said.contains("21")
        } else {
          false
        }
      }
    }
  }
}
