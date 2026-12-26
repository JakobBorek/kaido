import Agent
import Foundation
import InstantLayer
import SpeculationA
import Testing
import WingsuitCore
import WingsuitMocks

/// What the recognizer hands on while somebody is still talking, word by word, through everything that's between the microphone and what's done. Each part
/// was right by itself, and "set a timer for 12 minutes, for the pasta" would still have been two timers.
@Suite(.timeLimit(.minutes(2))) struct SpokenTests {
  private struct Rig {
    let voice = MockVoice()
    let moves = MockDirectMoves()
    let coding = MockCoding()
    let provider = MockProvider()
    let events: AgentEventBus
    let engine: AgentEngine

    init() {
      var parts = AgentDependencies.mock()
      events = parts.events
      let (provider, moves) = (provider, moves)
      let apps = MockAppCatalog(["Safari", "Mail", "Notes", "Calendar", "Spotify", "Music"])
      parts.provider = { _ in provider }
      (parts.voice, parts.moves, parts.coding, parts.apps) = (voice, moves, coding, apps)
      parts.instant = InstantCommands(
        catalog: apps, actuator: parts.actuator, moves: moves, clearDrawings: {})
      parts.speculation = GrammarSpeculator(apps: apps.apps.value)
      engine = AgentEngine(dependencies: parts)
    }

    /// The words one by one, a pause that sounds like the end, and the end.
    func say(_ sentence: String) async {
      let words = sentence.split(separator: " ")
      for count in 1...words.count {
        voice.send(
          .transcript(
            TranscriptUpdate(
              utterance: 1, stableText: words.prefix(count).joined(separator: " "), at: .now())))
        try? await Task.sleep(for: .milliseconds(4))
      }
      var pause = TranscriptUpdate(utterance: 1, stableText: sentence, at: .now())
      pause.isLikelyOver = true
      voice.send(.transcript(pause))
      try? await Task.sleep(for: .milliseconds(30))
      voice.send(
        .transcript(
          TranscriptUpdate(utterance: 1, stableText: sentence, isFinal: true, at: .now())))
    }

    func wait(_ condition: () -> Bool) async {
      let end = ContinuousClock.now + .seconds(20)
      while !condition(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(5)) }
    }
  }

  @Test(arguments: [
    "Set a timer for 12 minutes, for the pasta", "Play Brazilian funk", "What's on tomorrow?",
    "Rename all the photos in my downloads to Paris", "Go to desktop 3", "Turn on dark mode",
    "Put lunch with Tom on Friday at 1 in my calendar", "Remind me tomorrow at 8 to call the bank",
    "Move the meeting with Lena to 4 pm", "Sort my downloads by kind", "Wake me up tomorrow at 7",
    "Cancel my dentist appointment on Friday", "Was steht am Montag an?",
    "Erinnere mich morgen um 9 daran, Mama anzurufen", "Search YouTube for lo-fi beats",
    "Put Safari on the left", "Delete all the screenshots on my desktop",
  ])
  func oneMoveAndNoModel(_ sentence: String) async {
    let rig = Rig()
    await rig.say(sentence)
    await rig.wait { !rig.moves.made.value.isEmpty }
    // A second one would come a moment later.
    try? await Task.sleep(for: .milliseconds(60))
    #expect(rig.moves.made.value.count == 1, "\(rig.moves.made.value)")
    #expect(rig.provider.requests.value.isEmpty, "nobody has to think about that")
  }

  /// "Quit" by itself may be the beginning of anything. Whoever thought ahead about it took the name to the model.
  @Test(arguments: [
    "Quit Kaido", "Kaido, quit yourself", "Can you please quit Kai Do", "Mach Kaido aus",
    "Quit Keto.",
  ])
  func tellingItToGoNeedsNobody(_ sentence: String) async {
    let rig = Rig()
    let quits = Locked(0)
    let news = rig.events.subscribe()
    let listener = Task {
      for await event in news {
        if case .quitRequested = event { quits.update { $0 += 1 } }
      }
    }
    defer { listener.cancel() }
    await rig.say(sentence)
    await rig.wait { quits.value > 0 }
    try? await Task.sleep(for: .milliseconds(60))
    #expect(quits.value == 1)
    #expect(rig.provider.requests.value.isEmpty && rig.moves.made.value.isEmpty)
  }

  @Test(arguments: [
    "Build me a website for my bakery, with opening hours and prices",
    "Make a website for my flower shop, and put the prices on it",
    "Kannst du mir eine Webseite für mein Café bauen", "I need a website for my flower shop",
    "Let Codex and Claude build me an app that reminds me to drink water",
  ])
  func oneOrderWithEveryWordOfIt(_ sentence: String) async {
    let rig = Rig()
    await rig.say(sentence)
    await rig.wait { !rig.coding.orders.value.isEmpty }
    try? await Task.sleep(for: .milliseconds(60))
    #expect(rig.coding.orders.value.map(\.goal) == [sentence])
    #expect(rig.provider.requests.value.isEmpty && rig.moves.made.value.isEmpty)
  }
}
