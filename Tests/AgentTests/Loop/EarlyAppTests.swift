import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Agent

/// "Open Spotify and play …": Spotify is there while the rest is still being said.
@Suite struct EarlyAppTests {
  private let names = [
    "Spotify", "WhatsApp", "Google Chrome", "Chrome", "Safari", "Notes", "Mail", "Arc",
    "Visual Studio Code", "Photo Booth", "Music", "Claude", "Excel",
  ]

  private func found(_ text: String, before: String? = nil) -> String? {
    let catalog = MockAppCatalog(names)
    let one = EarlyApp(
      resolve: catalog.resolve, sites: ["youtube", "youtube music", "google", "google docs"],
      apps: catalog.installedApps
    ).find(in: text, before: before)
    return one.map { $0.name + "|" + $0.consumed }
  }

  @Test(arguments: [
    ("Open Spotify", "spotify|Open Spotify"),
    ("Kaido, can you open Spotify and", "spotify|Kaido, can you open Spotify"),
    ("Hey Kaido, open up WhatsApp and write", "whatsapp|Hey Kaido, open up WhatsApp"),
    ("Open Notes and", "notes|Open Notes"), ("Go to Chrome, then", "chrome|Go to Chrome,"),
    ("Open Google Docs and", "google docs|Open Google Docs"),
    ("Open YouTube and play", "youtube|Open YouTube"),
    ("Play Brazilian funk on Spotify", "spotify|"),
    ("Write to Anna on WhatsApp that", "whatsapp|"),
    ("Open the chat with Anna in WhatsApp", "whatsapp|"),
    ("Look in Mail and", "mail|"), ("Öffne Spotify und", "spotify|Öffne Spotify"),
    ("Mach Safari auf", "safari|Mach Safari"), ("Spiel Jazz auf Spotify", "spotify|"),
    ("I want you to open Excel", "excel|I want you to open Excel"),
    // As the recognizer writes the name, and "write".
    ("Hey Kato, can you open Spotify?", "spotify|Hey Kato, can you open Spotify?"),
    ("Hey Kota, open Spotify", "spotify|Hey Kota, open Spotify"),
    ("Right to Anna on WhatsApp", "whatsapp|"),
  ])
  func itsKnownByNow(_ text: String, _ wanted: String) { #expect(found(text) == wanted) }

  @Test(arguments: [
    // It may still become something else.
    "Open", "Open the", "Open Google", "Open Google do", "Open Notes", "Open YouTube", "Open Arc",
    "Open Notes from yesterday", "Open Photo", "Open Visual Studio",
    // It is something else.
    "Close Spotify and", "Don't open Spotify", "Open the door", "How do I open Spotify",
    "Is Spotify open", "Mach Safari zu", "If Spotify is open, stop it",
    "Show me how to do that in Excel", "Tell me something about WhatsApp", "Quit Safari and open",
    "Write on it", "Right on WhatsApp", "Hey Anna, Spotify is great",
  ])
  func nobodyKnowsYet(_ text: String) { #expect(found(text) == nil) }

  /// A short name, or one that longer names begin with, counts when it's still the last word a moment later.
  @Test func shortNamesAreReadTwice() {
    #expect(found("Open Arc", before: "Open Ar") == nil)
    #expect(found("Open Arc", before: "Open Arc") == "arc|Open Arc")
    #expect(found("Open Google", before: "Open Google") == nil, "Docs may be coming")
  }

  /// "Open Notes" and a pause: nothing more is coming.
  @Test func aPauseIsEnoughForAnyName() {
    let catalog = MockAppCatalog(names)
    let early = EarlyApp(
      resolve: catalog.resolve, sites: ["google", "google docs"], apps: catalog.installedApps)
    for (text, name) in [
      ("Open Notes.", "notes"), ("Open Google", "google"), ("Show me my mail", "mail"),
    ] {
      #expect(early.find(in: text) == nil)
      #expect(early.find(in: text, isOver: true)?.name == name)
    }
    #expect(early.find(in: "Open Notes from yesterday", isOver: true) == nil)
  }

  // MARK: In the engine

  private func rig(_ provider: StagedProvider, _ names: [String], isOnlyAStep: Bool = false) -> (
    EngineRig, MockDirectMoves
  ) {
    let moves = MockDirectMoves(
      .success(DirectMoveResult("Playing it.", isOnlyAStep: isOnlyAStep)))
    moves.player.update { $0 = "com.apple.Spotify" }
    let rig = EngineRig(provider: provider, adjust: { $0.moves = moves })
    rig.apps.apps.update { $0 = MockAppCatalog(names).apps.value }
    return (rig, moves)
  }

  private func say(
    _ rig: EngineRig, _ text: String, _ utterance: Int = 1, isFinal: Bool = false,
    isLikelyOver: Bool = false
  ) {
    var update = TranscriptUpdate(
      utterance: utterance, stableText: text, isFinal: isFinal, at: rig.clock.now())
    update.isLikelyOver = isLikelyOver
    rig.voice.send(.transcript(update))
  }

  @Test func theSongPlaysInTheAppThatsOpenAlready() async throws {
    let provider = StagedProvider()
    let (rig, moves) = rig(provider, ["Spotify", "Safari"])
    let song = "play brazilian funk"
    rig.instant.commands.value = [
      song: InstantParse(command: .direct(.play("brazilian funk", app: nil)))
    ]
    say(rig, "Open Spotify")
    await rig.wait("Spotify") { rig.instant.executed.value.count == 1 }
    #expect(rig.instant.executed.value.first.map { "\($0)" }?.contains("Spotify") == true)
    say(rig, "Open Spotify and play brazilian")
    say(rig, "Open Spotify and play brazilian funk", isFinal: true)
    await rig.wait("the song") { moves.made.value == [.play("brazilian funk", app: nil)] }
    #expect(provider.requests.value.isEmpty, "nobody has to think about that")
    #expect(rig.instant.executed.value.count == 1, "never twice")
    #expect(await rig.engine.tasks().count == 1)
  }

  /// "Play Brazilian funk": the player that's always used comes up while they say what.
  @Test func thePlayerComesUpWithoutItsName() async throws {
    let provider = StagedProvider()
    let (rig, moves) = rig(provider, ["Spotify"])
    for words in ["play brazilian", "play brazilian funk"] {
      rig.instant.commands.value[words] = InstantParse(
        command: .direct(.play(String(words.dropFirst(5)), app: nil)))
    }
    say(rig, "Play brazilian")
    say(rig, "Play brazilian funk")
    await rig.wait("Spotify") { rig.instant.executed.value.count == 1 }
    #expect(moves.made.value.isEmpty, "the song isn't known before the end")
    say(rig, "Play brazilian funk", isFinal: true)
    await rig.wait("the song") { moves.made.value == [.play("brazilian funk", app: nil)] }
  }

  /// On YouTube, and not in Spotify.
  @Test func whatFollowsAWebsiteHappensThere() async throws {
    let provider = StagedProvider()
    let (rig, moves) = rig(provider, ["Spotify", "Safari"], isOnlyAStep: true)
    rig.instant.commands.value["play lo-fi beats"] = InstantParse(
      command: .direct(.play("lo-fi beats", app: nil)))
    say(rig, "Open YouTube and play lo-fi")
    await rig.wait("the page") { moves.made.value == [.go("youtube", kind: nil)] }
    say(rig, "Open YouTube and play lo-fi beats", isFinal: true)
    await rig.wait("the video") { moves.made.value.last == .play("lo-fi beats", app: "youtube") }
    #expect(rig.instant.executed.value.isEmpty, "Spotify has nothing to do with it")
    // Somebody has to choose a video, and knows all of what was said.
    let first = await provider.next()
    #expect(first.request.instructions == ["Open YouTube and play lo-fi beats"])
    first.call(.done)
    first.finish()
  }

  /// What the instant layer can't do is the model's, with the app in front already.
  @Test func theModelGoesOnInTheAppThatsOpen() async throws {
    let provider = StagedProvider()
    let (rig, _) = rig(provider, ["WhatsApp"])
    say(rig, "Write to Anna on WhatsApp that")
    await rig.wait("WhatsApp") { rig.instant.executed.value.count == 1 }
    say(rig, "Write to Anna on WhatsApp that I'm late", isFinal: true)
    let first = await provider.next()
    #expect(first.request.instructions == ["Write to Anna on WhatsApp that I'm late"])
    #expect(first.request.context.contains("Opened WhatsApp"))
    first.call(.done)
    first.finish()
    let task = try #require(await rig.engine.tasks().first).id
    await rig.waitForEnd(of: task)
  }

  /// They stopped to think for a moment, and so the model had begun to think about "can you play". That kept Spotify closed, and the song had to wait
  /// for the model.
  @Test func aPauseBeforeTheNameChangesNothing() async throws {
    let provider = StagedProvider()
    let (rig, moves) = rig(provider, ["Spotify"])
    let song = DirectMove.play("blinding lights", app: "Spotify")
    rig.instant.commands.value["can you play blinding lights on spotify"] = InstantParse(
      command: .direct(song))
    say(rig, "Can you play")
    say(rig, "Can you play", isLikelyOver: true)
    let thought = await provider.next()
    say(rig, "Can you play blinding lights on Spotify")
    await rig.wait("Spotify") { rig.instant.executed.value.count == 1 }
    say(rig, "Can you play blinding lights on Spotify", isFinal: true)
    await rig.wait("the song") { moves.made.value == [song] }
    thought.call(.axPress("e1"))
    thought.finish()
    try await Task.sleep(for: .milliseconds(60))
    #expect(provider.requests.value.count == 1, "nobody has to think about it any more")
    #expect(rig.accessibility.actions.value.isEmpty)
  }

  /// Nothing is called "Maskinada", so searching for it finds nothing. The model knows that it's "Mas Que Nada".
  @Test func aNameWrittenDownByEarIsForTheModel() async throws {
    let provider = StagedProvider()
    let (rig, moves) = rig(provider, ["Spotify"])
    rig.instant.commands.value["play maskinada"] = InstantParse(
      command: .direct(.play("Maskinada", app: nil)))
    var update = TranscriptUpdate(
      utterance: 1, stableText: "Play Maskinada", isFinal: true, at: rig.clock.now())
    update.byEar = [WordsByEar("Maskinada", again: ["Mask nada"])]
    rig.voice.send(.transcript(update))
    let first = await provider.next()
    #expect(first.request.instructions == ["Play Maskinada"] && moves.made.value.isEmpty)
    #expect(first.request.context.contains("“Maskinada” (by itself: “Mask nada”)"))
    first.call(.direct(.play("Mas Que Nada", app: nil)))
    first.finish()
    await rig.wait("the song") {
      rig.tools["media"]?.runs.value == [.direct(.play("Mas Que Nada", app: nil))]
    }
  }

  @Test func aPauseWithinAQuickCommandChangesNothing() async throws {
    let provider = StagedProvider()
    let (rig, _) = rig(provider, [])
    rig.instant.commands.value["can you please turn it up"] = InstantParse(command: .volumeUp)
    say(rig, "Can you please", isLikelyOver: true)
    let thought = await provider.next()
    say(rig, "Can you please turn it up", isFinal: true)
    await rig.wait("louder") { rig.instant.executed.value == [.volumeUp] }
    thought.call(.done)
    thought.finish()
    #expect(provider.requests.value.count == 1)
  }

  /// "Mute the music" isn't about the microphone, and it's shown for a moment only.
  @Test func theMicrophoneLooksMutedWithTheWord() async throws {
    let (rig, _) = rig(StagedProvider(), [])
    @Sendable func expected() -> [String] {
      rig.allEvents.compactMap {
        switch $0 {
        case .muteExpected(let isExpected): "\(isExpected)"
        case .muteRequested: "now"
        default: nil
        }
      }
    }
    say(rig, "Kaido, mute")
    await rig.wait("red") { expected() == ["true"] }
    say(rig, "Kaido, mute the music")
    await rig.wait("as before") { expected() == ["true", "false"] }
    say(rig, "Kaido, mute the music", isFinal: true)
    say(rig, "Kaido, please mute", 2)
    say(rig, "Kaido, please mute", 2, isFinal: true)
    await rig.wait("off") { expected() == ["true", "false", "true", "now"] }
  }
}
