import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Agent

/// Large models give up, ask back or stop a step too early. Once in a task they're sent on.
@Suite(.timeLimit(.minutes(1))) struct HasteTests {
  private static func page(_ things: [(String, String)]) -> AXSnapshot {
    let tabs = [("RadioButton", "Pages"), ("RadioButton", "Tools"), ("RadioButton", "View")]
    return AXSnapshot(
      app: AppInfo(bundleID: "com.example.pdf", name: "Papercut", pid: 100),
      windowTitle: "Papercut",
      elements: (tabs + things).enumerated().map { place, thing in
        AXElement(
          id: AXElementID(rawValue: "e\(place + 1)"), role: thing.0, label: thing.1,
          frame: ScreenRect(x: 100, y: 60 + Double(place) * 30, width: 200, height: 24),
          isPressable: thing.0 != "StaticText")
      })
  }
  private static let tools = page([("Button", "Merge files"), ("Button", "Add signature")])
  private static let pages = page([("StaticText", "135 pages"), ("Button", "Delete page")])

  private func replies(_ rig: EngineRig) -> [String] {
    rig.allEvents.compactMap { if case .reply(_, let reply) = $0 { reply.text } else { nil } }
  }

  @Test func whoHasntLookedIsSentToLook() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider, snapshot: Self.tools)
    let task = await rig.run("how many pages does it have")
    let first = await provider.next()
    first.call(.say(text: "The page count isn't visible on this screen."))
    first.call(.done)
    first.finish()
    let second = await provider.next()
    let answer = try #require(second.request.answers.first)
    #expect(answer.contains("you haven't looked") && answer.contains("\"Pages\", \"Tools\""))
    #expect(replies(rig).isEmpty, "nothing of it has reached the user")
    second.call(.axPress("e1"))
    await rig.wait("pressing") { rig.tools["ax_press"]?.runs.value.count == 1 }
    rig.accessibility.tree.value = Self.pages
    second.finish()
    let third = await provider.next()
    third.call(.say(text: "I can't tell, the number isn't visible."))
    third.finish()
    let fourth = await provider.next()
    let again = try #require(fourth.request.answers.first)
    #expect(again.contains("\"Tools\"") && !again.contains("\"Pages\""), "it has seen that one")
    fourth.call(.axPress("e2"))
    await rig.wait("pressing") { rig.tools["ax_press"]?.runs.value.count == 2 }
    rig.accessibility.tree.value = Self.tools
    fourth.finish()
    let fifth = await provider.next()
    fifth.call(.say(text: "I can't tell, the number isn't visible."))
    fifth.finish()
    // The app isn't everything there is.
    let sixth = await provider.next()
    #expect(sixth.request.answers.first?.contains("can still be reached") == true)
    sixth.call(.say(text: "I can't tell, the number isn't visible."))
    sixth.call(.done)
    sixth.finish()
    await rig.waitForEnd(of: task)
    #expect(replies(rig).contains("I can't tell, the number isn't visible."), "it has looked now")
  }

  @Test(arguments: [("how many pages does it have", 2), ("show me the pages", 1)])
  func aTabOnTheWayIsNotTheEnd(_ request: String, _ turns: Int) async {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider, snapshot: Self.tools)
    let task = await rig.run(request)
    let first = await provider.next()
    first.call(.axPress("e1"))
    await rig.wait("pressing") { rig.tools["ax_press"]?.runs.value.count == 1 }
    rig.accessibility.tree.value = Self.pages
    first.call(.done)
    first.finish()
    if turns == 2 {
      let second = await provider.next()
      #expect(second.request.answers.last?.contains("has only opened \"Pages\"") == true)
      second.call(.taskDone(summary: "135 pages."))
      second.finish()
    }
    await rig.waitForEnd(of: task)
    #expect(provider.requests.value.count == turns)
  }

  @Test func nobodyIsAskedWhetherTheyWereUnderstood() async {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider, snapshot: Self.tools)
    let task = await rig.run("letters in 16")
    let first = await provider.next()
    first.call(.askUser(question: "Do you mean set the text to 16-point font?"))
    first.finish()
    let second = await provider.next()
    #expect(second.request.answers.first?.contains("Do it now") == true)
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
  }

  /// "On paper please", and "Print" was in the next menu.
  @Test func whoAsksHasLookedAround() async {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider, snapshot: Self.tools)
    let task = await rig.run("on paper please")
    let first = await provider.next()
    first.call(.askUser(question: "What would you like on paper?"))
    first.finish()
    let second = await provider.next()
    #expect(second.request.answers.first?.contains("you haven't looked around") == true)
    second.call(.askUser(question: "Which pages would you like on paper?"))
    second.finish()
    await rig.wait("the question") {
      rig.allEvents.contains { if case .question = $0 { true } else { false } }
    }
    await rig.engine.stop(task, cause: .stopButton)
  }

  @Test func nobodyIsSentAwayByAccident() async {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider, snapshot: Self.tools)
    let task = await rig.run("that's enough, unplug it")
    let first = await provider.next()
    first.call(.quitSelf)
    first.finish()
    let second = await provider.next()
    #expect(second.request.answers.first?.contains("Not quit") == true)
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: task)
    #expect(!rig.allEvents.contains { if case .quitRequested = $0 { true } else { false } })
    for words in [
      "go away", "Kaido, that's enough", "tschüss", "you can leave now", "schließ dich",
    ] {
      #expect(Wording.mayBeAboutLeaving(words), "\(words)")
    }
    #expect(!Wording.mayBeAboutLeaving("I'm out of here"))
  }

  @Test func theWords() {
    for said in [
      "The page count isn't visible on this screen.",
      "Dein genauer Standort ist hier nicht sichtbar.",
      "Auf dem sichtbaren Bildschirm ist kein Dokumenttext zu sehen",
      "Auf dem Bildschirm ist kein Text zu sehen, dessen Länge ich zählen könnte.",
    ] { #expect(Wording.saysItIsNotThere(said), "\(said)") }
    for said in [
      "It has 135 pages.", "Canberra.", "The timer is off.", "Es sind vier Teilnehmer da.",
    ] {
      #expect(!Wording.saysItIsNotThere(said), "\(said)")
    }
    #expect(
      Wording.asksWhetherUnderstood("Do you mean you want links to open in Chrome by default?"))
    #expect(Wording.asksWhetherUnderstood("Soll ich die Schrift auf 16 stellen?"))
    #expect(!Wording.asksWhetherUnderstood("Do you mean Anna Keller or Anna Vogel?"))
    #expect(!Wording.asksWhetherUnderstood("What's their name?"))
    #expect(Wording.asksToOpen("My shelf", in: ["show me my shelf"]))
    #expect(Wording.asksToOpen("Settings", in: ["open the settings please"]))
    #expect(!Wording.asksToOpen("Directions", in: ["to Museum Street 4 by bike"]))
    #expect(!Wording.asksToOpen("Pages", in: ["how many pages does it have"]))
    #expect(Wording.asksToOpen("Familie", in: ["zeig mir die Bilder von der Familie"]))
  }
}

extension ModelRequest {
  /// What the calls of the last reply were answered with.
  var answers: [String] { (lastUserTurn?.results ?? []).map(\.result.text) }
}
