import Testing
import WingsuitCore
import WingsuitMocks

@testable import Agent

/// A name the recognizer doesn't know isn't what it looks like, and the model has to be told.
@Suite struct NamesByEarTests {
  @Test func whatTheRecognizerDidntKnow() {
    let words = [WordsByEar("Maskinada", again: ["Mask nada"]), WordsByEar("Lina")]
    let note = NamesByEar.note(for: "Play Maskinada", words, page: nil) ?? ""
    #expect(note.contains("“Maskinada” (by itself: “Mask nada”)") && !note.contains("Lina"))
    #expect(NamesByEar.note(for: "Open Safari", words, page: nil) == nil)
  }

  /// The model took "garden" for what was meant and left out the rest.
  @Test func aNameIsSearchedForAsAWhole() {
    let note = NamesByEar.note(for: "Show me the newest garden shit video", [], page: nil) ?? ""
    #expect(note.contains("“garden shit” is a name"))
    #expect(NamesByEar.note(for: "Show me the newest bike video on YouTube", [], page: nil) == nil)
  }

  /// Telling the model wasn't enough: it searched for "garden" all the same.
  @Test func theWholeNameIsSearchedForOnce() async throws {
    let provider = StagedProvider()
    let rig = EngineRig(provider: provider)
    let task = await rig.run("Show me the newest garden shit video on YouTube")
    let first = await provider.next()
    first.call(.direct(.search("garden", place: "YouTube")))
    first.finish()
    let second = await provider.next()
    second.call(.direct(.search("garden", place: "YouTube")))
    second.call(.taskDone(summary: "There."))
    second.finish()
    await rig.waitForEnd(of: task)
    #expect(
      rig.tools["search"]?.runs.value == [
        .direct(.search("garden shit", place: "YouTube")),
        .direct(.search("garden", place: "YouTube")),
      ])
  }
}
