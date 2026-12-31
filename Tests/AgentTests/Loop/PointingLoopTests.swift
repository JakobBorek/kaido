import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Agent

/// "Can you please click on that one": the user's own mouse says which.
@Suite(.timeLimit(.minutes(1))) struct PointingLoopTests {
  private final class Mouse: PointerReading {
    let now: Locked<Pointing?>
    let asked = Locked(0)
    init(_ element: AXElementID, selection: String? = nil) {
      let element = AXSnapshot.notes[element]
      now = Locked(
        Pointing(
          point: element?.frame.center ?? ScreenPoint(x: 700, y: 600), element: element,
          selection: selection))
    }
    func pointing() async -> Pointing? {
      asked.update { $0 += 1 }
      return now.value
    }
  }

  private func say(_ rig: EngineRig, _ text: String, isFinal: Bool = false) {
    rig.voice.send(
      .transcript(
        TranscriptUpdate(utterance: 1, stableText: text, isFinal: isFinal, at: rig.clock.now())))
  }

  @Test(arguments: [
    "Can you please click on that one", "Click on that one.", "Click that", "Click here",
    "Press this button", "Hey Kaido, click on this", "Klick hier", "Klick auf das da",
    "Tap that one, please", "Could you click on it",
  ])
  func theRightButtonAndNoQuestion(_ words: String) async throws {
    let provider = StagedProvider()
    let mouse = Mouse("e1")
    let rig = EngineRig(provider: provider, adjust: { $0.pointer = mouse })
    say(rig, words)
    await rig.wait("a look at the mouse") { mouse.asked.value == 1 }
    // By the time they've finished speaking the mouse is somewhere else.
    mouse.now.value = Pointing(point: ScreenPoint(x: 5, y: 5), element: AXSnapshot.notes["e3"])
    say(rig, words, isFinal: true)
    await rig.wait("the press") { rig.tools["ax_press"]?.runs.value.count == 1 }
    #expect(rig.accessibility.actions.value == [.press("e1")])
    #expect(provider.requests.value.isEmpty, "nobody has to think about it")
    #expect(!rig.allEvents.contains { if case .question = $0 { true } else { false } })
    let task = try #require(await rig.engine.tasks().first).id
    await rig.waitForEnd(of: task)
  }

  @Test func whatNeedsThoughtIsToldToTheModel() async throws {
    let provider = StagedProvider()
    let mouse = Mouse("e2", selection: "Guten Tag, wie geht es Ihnen?")
    let rig = EngineRig(provider: provider, adjust: { $0.pointer = mouse })
    say(rig, "Translate this and put it into that one.", isFinal: true)
    let first = await provider.next()
    let context = first.request.context
    #expect(context.contains("their own mouse was at") && context.contains("e2 TextField"))
    #expect(context.contains("Guten Tag") && context.contains("never ask which one"))
    first.call(.type("Hello"))
    first.finish()
    let second = await provider.next()
    #expect(!second.request.context.contains("their own mouse"), "once is enough")
    second.call(.done)
    second.finish()
    await rig.waitForEnd(of: try #require(await rig.engine.tasks().first).id)
  }

  /// The mouse is on nothing that can be pressed, or on something with consequences.
  @Test func nothingIsPressedBlindly() async throws {
    let provider = StagedProvider()
    let mouse = Mouse("e2")
    let rig = EngineRig(provider: provider, reviews: .cancel, adjust: { $0.pointer = mouse })
    say(rig, "Click on that one", isFinal: true)
    let first = await provider.next()
    #expect(first.request.context.contains("e2 TextField"))
    first.call(.done)
    first.finish()
    await rig.waitForEnd(of: try #require(await rig.engine.tasks().first).id)

    let other = EngineRig(
      provider: StagedProvider(), reviews: .cancel, adjust: { $0.pointer = Mouse("e3") })
    say(other, "Click on that one", isFinal: true)
    await other.wait("the card") { other.reviewer.sessions.value.count == 1 }
    #expect(other.accessibility.actions.value.isEmpty, "sending still needs a yes")
    await other.engine.stop(nil, cause: .stopButton)
  }

  @Test func whoPointsAtNothingIsHeardAsBefore() async throws {
    let provider = StagedProvider()
    let mouse = Mouse("e1")
    let rig = EngineRig(provider: provider, adjust: { $0.pointer = mouse })
    say(rig, "Tell Anna that I'm late", isFinal: true)
    let first = await provider.next()
    #expect(!first.request.context.contains("their own mouse"))
    first.call(.done)
    first.finish()
    await rig.waitForEnd(of: try #require(await rig.engine.tasks().first).id)
  }
}
