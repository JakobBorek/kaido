import Foundation
import Synchronization
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Voice

/// "When I say make it 100 percent loud, it goes back to 40 as long as Kaido listens. I never get to hear 100."
///
/// Every situation with music, on a slider like a MacBook's that nobody hears, with short waits.
@Suite(.timeLimit(.minutes(1))) struct MusicTests {
  /// The Mac's slider and what the app does with it.
  private final class Mac: PlaybackListening {
    let level: Mutex<Float>
    let plays = Mutex(true)
    let isOnCall = Mutex(false)
    let isInTheRoom: Bool
    let lowest = Mutex<Float>(1)
    nonisolated(unsafe) private(set) var ducker: SoundDucker!
    nonisolated(unsafe) private(set) var guardian: EchoGuard!
    private let input: AsyncStream<AudioChunk>.Continuation
    private let work = Mutex<[Task<Void, Never>]>([])

    init(at level: Float, plays: Bool = true, inTheRoom: Bool = true, lowers: Bool = true) {
      self.level = Mutex(level)
      self.plays.withLock { $0 = plays }
      isInTheRoom = inTheRoom
      let (audio, input) = AsyncStream<AudioChunk>.makeStream()
      self.input = input
      ducker = SoundDucker(
        volume: { [weak self] in self?.now },
        write: { [weak self] new in
          self?.level.withLock { $0 = new }
          self?.lowest.withLock { $0 = min($0, new) }
        }, remember: { _ in }, gain: { pow(10, -63.5 * (1 - $0) / 20) })
      guardian = EchoGuard(
        playback: self, ducker: lowers ? ducker : nil, gain: { 1 }, isInTheRoom: { inTheRoom },
        manners: MusicManners(
          afterwards: .milliseconds(900), opening: .milliseconds(500), speaking: .milliseconds(250),
          already: .milliseconds(600)))
      let cleaned = guardian.clean(audio)
      work.withLock {
        $0 = [
          Task { for await _ in cleaned {} },
          Task {
            while !Task.isCancelled {
              input.yield(
                AudioChunk(samples: [Float](repeating: 0, count: 160), startedAt: .now()))
              try? await Task.sleep(for: .milliseconds(10))
            }
          },
        ]
      }
    }

    var now: Float { level.withLock { $0 } }
    var apps: OtherApps {
      OtherApps(isPlaying: plays.withLock { $0 }, isOnCall: isOnCall.withLock { $0 })
    }
    func start(into sound: PlayedSound) async throws {}
    func stop() async {}
    /// By hand, or with the keys.
    func turn(to new: Float) { level.withLock { $0 = new } }
    /// "Make it 100 percent loud."
    func ask(for new: Float) {
      ducker.end()
      turn(to: new)
    }
    func close() {
      work.withLock { $0.last?.cancel() }
      input.finish()
    }

    func wait(_ what: String, _ test: () -> Bool) async {
      for _ in 0..<500 where !test() { try? await Task.sleep(for: .milliseconds(10)) }
      #expect(test(), "\(what), but it's at \(now)")
    }
    /// It is so, and stays so.
    func stays(at wanted: Float, _ what: String, for time: Duration = .milliseconds(1500)) async {
      let end = ContinuousClock.now + time
      while ContinuousClock.now < end {
        guard abs(now - wanted) < 0.01 else {
          Issue.record("\(what), but it went to \(now)")
          return
        }
        try? await Task.sleep(for: .milliseconds(15))
      }
    }
  }

  /// On that slider, the loudest at which somebody is still heard.
  private static let likeAVoice: Float = 0.47

  @Test func aHundredPercentStaysAHundredPercent() async {
    let mac = Mac(at: 0.6)
    await mac.wait("it opens, and the user is about to speak") { mac.now < 0.35 }
    mac.guardian.makeRoom()
    mac.ask(for: 1)
    mac.guardian.heard()
    await mac.stays(at: 1, "it was asked for, and the app goes on listening", for: .seconds(2))
    #expect(mac.guardian.isDeaf, "and says that it can't hear anybody now")
    // The singer isn't the user.
    mac.guardian.makeRoom()
    await mac.stays(at: 1, "a line of the song", for: .milliseconds(500))
    mac.close()
    await mac.stays(at: 1, "closing it changes nothing", for: .milliseconds(500))
  }

  @Test func theUsualLevelComesBackAfterTheLastWord() async {
    let mac = Mac(at: 0.8)
    await mac.wait("the first sentence") { mac.now < 0.35 }
    mac.guardian.heard()
    await mac.wait("they're still talking") { abs(mac.now - Self.likeAVoice) < 0.04 }
    #expect(!mac.guardian.isDeaf, "so more can be said")
    mac.guardian.answered()
    await mac.wait("nobody has said anything for a while") { abs(mac.now - 0.8) < 0.005 }
    await mac.stays(at: 0.8, "and it stays there, though the app listens")
    mac.guardian.answered()
    await mac.stays(at: 0.8, "also when a longer task is done", for: .milliseconds(700))
    mac.close()
  }

  /// Opened and closed with a look, or by mistake: the music comes back sooner than after a talk.
  @Test func openingItWithoutAWordIsSoonOver() {
    var manners = MusicManners(afterwards: .seconds(8), opening: .seconds(5))
    let start = MonotonicTime.now()
    manners.opened(at: start, timesTurned: 0)
    #expect(manners.holds(at: start + .seconds(4)) && !manners.holds(at: start + .seconds(6)))
    manners.opened(at: start, timesTurned: 0)
    manners.talked(at: start + .seconds(4))
    #expect(manners.holds(at: start + .seconds(11)) && !manners.holds(at: start + .seconds(13)))
    manners.answered(at: start + .seconds(11))
    #expect(manners.holds(at: start + .seconds(18)))
  }

  @Test func oneKeyIsEnoughToBeHeardOverIt() async {
    let mac = Mac(at: 0.9)
    mac.ask(for: 1)
    await mac.wait("loud") { mac.guardian.isDeaf }
    mac.guardian.listenClosely()
    #expect(mac.now < 0.35 && !mac.guardian.isDeaf, "it steps back at once")
    mac.guardian.makeRoom()
    mac.guardian.heard()
    await mac.wait("back to all of it") { mac.now > 0.995 }
    await mac.stays(at: 1, "and nothing holds it down afterwards")
    mac.close()
  }

  @Test func musicThatWasAskedForStartsAsLoudAsItIsSet() async {
    let mac = Mac(at: 0.7, plays: false)
    try? await Task.sleep(for: .milliseconds(750))
    mac.guardian.heard()
    mac.plays.withLock { $0 = true }
    await mac.wait("it plays") { mac.guardian.isActive }
    await mac.stays(at: 0.7, "nobody turns it down first")
    mac.close()
  }

  @Test func theUsersOwnHandWinsWhileItIsHeldDown() async {
    let mac = Mac(at: 0.9)
    await mac.wait("it opens") { mac.now < 0.35 }
    mac.guardian.heard()
    await mac.wait("held") { abs(mac.now - Self.likeAVoice) < 0.04 }
    mac.turn(to: 0.62)
    await mac.stays(at: 0.62, "they turned it up themselves")
    mac.close()
    await mac.stays(at: 0.62, "also after closing", for: .milliseconds(700))
  }

  @Test func quietMusicOnlyStepsBackForAVoice() async {
    let mac = Mac(at: 0.35)
    await mac.wait("it opens") { mac.now < 0.3 }
    mac.guardian.heard()
    await mac.wait("back") { abs(mac.now - 0.35) < 0.005 }
    await mac.stays(at: 0.35, "nothing needs to be held")
    #expect(!mac.guardian.isDeaf, "it can be talked to at any time")
    mac.guardian.makeRoom()
    #expect(mac.now < 0.3)
    await mac.wait("back again") { abs(mac.now - 0.35) < 0.005 }
    mac.close()
  }

  @Test func aQuestionIsAnsweredOverAnyMusic() async {
    let mac = Mac(at: 0.5)
    mac.ask(for: 1)
    await mac.wait("loud") { mac.guardian.isDeaf }
    mac.guardian.isUsersTurn(true)
    await mac.wait("it's their turn to speak") { abs(mac.now - Self.likeAVoice) < 0.04 }
    #expect(!mac.guardian.isDeaf)
    mac.guardian.isUsersTurn(false)
    await mac.wait("answered") { mac.now > 0.995 }
    mac.close()
  }

  @Test func theOtherPersonOnThePhoneIsNeverTurnedDown() async {
    let mac = Mac(at: 0.8)
    mac.isOnCall.withLock { $0 = true }
    await mac.wait("the call is noticed") { mac.guardian.isOnCall }
    await mac.wait("back up, if it began a moment earlier") { abs(mac.now - 0.8) < 0.005 }
    mac.guardian.makeRoom()
    mac.guardian.listenClosely()
    await mac.stays(at: 0.8, "on a call")
    #expect(!mac.guardian.isDeaf)
    mac.close()
  }

  @Test(arguments: [true, false])
  func nothingChangesWithHeadphonesOrWhenItIsSwitchedOff(_ hasHeadphones: Bool) async {
    let mac = Mac(at: 0.9, inTheRoom: !hasHeadphones, lowers: hasHeadphones)
    try? await Task.sleep(for: .milliseconds(400))
    mac.guardian.makeRoom()
    mac.guardian.listenClosely()
    await mac.stays(at: 0.9, "left alone", for: .milliseconds(900))
    #expect(!mac.guardian.isDeaf)
    mac.close()
  }

  @Test func closingInTheMiddleGivesItBack() async {
    let mac = Mac(at: 0.75)
    await mac.wait("it opens") { mac.now < 0.35 }
    mac.close()
    await mac.wait("closed") { abs(mac.now - 0.75) < 0.005 }
  }

  // MARK: Lyrics

  /// Says what it's told to, whatever it hears.
  private final class Prompter: SpeechEngine {
    let info = SpeechEngineInfo(kind: .system, displayName: "Prompter", downloadMegabytes: 0)
    var isInstalled: Bool { true }
    private let output = Mutex<AsyncThrowingStream<SpeechEvent, any Error>.Continuation?>(nil)
    private let count = Mutex(0)
    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws { progress(1) }
    func unload() async {}
    func transcribe(_ audio: AsyncStream<AudioChunk>) -> AsyncThrowingStream<SpeechEvent, any Error>
    {
      let (stream, output) = AsyncThrowingStream<SpeechEvent, any Error>.makeStream()
      self.output.withLock { $0 = output }
      return stream
    }
    var isReady: Bool { output.withLock { $0 != nil } }
    func begin() {
      count.withLock { $0 += 1 }
      _ = output.withLock { $0?.yield(.speechStarted(at: .now())) }
    }
    func say(
      _ text: String, isFinal: Bool = true, by speaker: TranscriptUpdate.Speaker = .unknown
    ) {
      var update = TranscriptUpdate(
        utterance: count.withLock { $0 }, stableText: text, volatileText: "", isFinal: isFinal,
        at: .now())
      update.speaker = speaker
      _ = output.withLock { $0?.yield(.transcript(update)) }
    }
  }

  @Test func aSongSaysNothingAndTheUserIsHeardAfterAKey() async throws {
    let mac = Mac(at: 1)
    let engine = Prompter()
    let voice = VoiceController(
      settings: InMemorySettingsStore(), source: Feed(), echo: mac.guardian, parakeet: nil,
      system: engine, synthesizer: MockSpeechSynthesizer(), isOnCall: { false }, notice: { _ in })
    let heard = Locked<[String]>([])
    let states = Locked<[Bool]>([])
    let listening = Task { [events = voice.events()] in
      for await event in events {
        if case .transcript(let update) = event, update.isFinal {
          heard.update { $0.append(update.text) }
        }
        if case .speechStarted = event { heard.update { $0.append("speech") } }
        if case .overMusic(let isLoud) = event { states.update { $0.append(isLoud) } }
      }
    }
    try await voice.startListening()
    await mac.wait("the engine is there") { engine.isReady }
    mac.ask(for: 1)
    await mac.wait("it says that it can't hear") { states.value.last == true }

    engine.begin()
    engine.say("hold the lantern over the river", isFinal: false)
    engine.say("hold the lantern over the river")
    // This line goes on while the user presses the key.
    engine.begin()
    engine.say("carry me home", isFinal: false)
    try await Task.sleep(for: .milliseconds(100))
    await voice.listenClosely()
    engine.say("carry me home and")
    try await Task.sleep(for: .milliseconds(50))
    #expect(heard.value == [], "not a word of the song is a request")
    #expect(states.value.last == false && mac.now < 0.35)

    engine.begin()
    engine.say("play the next song")
    await mac.wait("the user") { heard.value == ["speech", "play the next song"] }
    await mac.wait("and back to full") { mac.now > 0.995 }
    await mac.wait("which it says again") { states.value.last == true }
    // Its name always counts, if it gets through.
    engine.begin()
    engine.say("Kaido, turn it down")
    await mac.wait("by name") { heard.value.last == "Kaido, turn it down" }
    // And so does a voice it has been taught, without the name.
    await mac.wait("loud again") { mac.now > 0.995 && mac.guardian.isDeaf }
    try await Task.sleep(for: .milliseconds(50))
    engine.begin()
    engine.say("who will carry me home", by: .unsure)
    engine.begin()
    engine.say("the river is calling", by: .likely)
    engine.begin()
    engine.say("skip this one", by: .user)
    await mac.wait("by voice") { heard.value.last == "skip this one" }
    #expect(heard.value.filter { $0.contains("home") || $0.contains("river") }.isEmpty)
    // Not beyond doubt, but it sounds like an order.
    await mac.wait("loud once more") { mac.now > 0.995 && mac.guardian.isDeaf }
    try await Task.sleep(for: .milliseconds(50))
    engine.begin()
    engine.say("turn it up again", by: .likely)
    await mac.wait("an order") { heard.value.last == "turn it up again" }
    await voice.stopListening()
    listening.cancel()
    mac.close()
  }
}
