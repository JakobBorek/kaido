import Foundation

/// Microphone audio: 16 kHz, mono, samples from -1 to 1.
public struct AudioChunk: Sendable {
  public static let sampleRate = 16_000.0
  public var samples: [Float]
  /// When the first sample was recorded.
  public var startedAt: MonotonicTime

  public init(samples: [Float], startedAt: MonotonicTime) {
    self.samples = samples
    self.startedAt = startedAt
  }

  public var duration: Duration { .seconds(Double(samples.count) / Self.sampleRate) }
}

public enum VoiceError: Error, Sendable, Hashable {
  case microphoneDenied
  case noInputDevice
  case modelNotInstalled
  case engineFailed(String)
}

/// Where audio comes from: the microphone, or a file in tests and benchmarks.
/// Implemented in `Voice`. Audio is never written to disk.
public protocol AudioSource: Sendable {
  /// Starts and returns the audio. The stream ends on `stop()`.
  func start() async throws -> AsyncStream<AudioChunk>
  func stop() async
}

/// Words the recognizer didn't know and wrote down the way they sound: "Maskinada" for "Mas Que Nada".
public struct WordsByEar: Sendable, Hashable {
  /// As they stand in the text.
  public var heard: String
  /// What it made of the same sound without the sentence around it.
  public var again: [String]

  public init(_ heard: String, again: [String] = []) {
    (self.heard, self.again) = (heard, again)
  }

  /// For a model that knows more names than the recognizer.
  public var description: String {
    "“\(heard)”"
      + (again.isEmpty
        ? "" : " (by itself: " + again.map { "“\($0)”" }.joined(separator: ", ") + ")")
  }
}

/// The text of one utterance so far.
public struct TranscriptUpdate: Sendable, Hashable {
  /// Counts up with each stretch of speech between pauses.
  public var utterance: Int
  /// Words that won't change any more.
  public var stableText: String
  /// The newest words, which later audio may still correct.
  public var volatileText: String
  public var isFinal: Bool
  /// The speaker has paused after what sounds like a whole sentence. They may still go on.
  public var isLikelyOver = false
  public var at: MonotonicTime
  /// When the user stopped talking. Set on the final update, for measuring latency.
  public var speechEndedAt: MonotonicTime?
  /// Somebody else was talking as well, and isn't in it.
  public var leavesOut = false
  /// Whether it's the user, as far as their voice says.
  public enum Speaker: Sendable, Hashable {
    /// Nobody has taught the app a voice.
    case unknown
    case user
    /// It sounds like them, though not beyond doubt: over a loud song one in seven sentences of theirs does.
    case likely
    /// There's too little of it to tell.
    case unsure

    public var isInDoubt: Bool { self == .likely || self == .unsure }
  }
  public var speaker = Speaker.unknown
  /// What the recognizer has only written down by ear. Mostly names, and words of another language.
  public var byEar: [WordsByEar] = []

  public init(
    utterance: Int, stableText: String, volatileText: String = "", isFinal: Bool = false,
    at: MonotonicTime = .now(), speechEndedAt: MonotonicTime? = nil, leavesOut: Bool = false
  ) {
    self.utterance = utterance
    self.leavesOut = leavesOut
    self.stableText = stableText
    self.volatileText = volatileText
    self.isFinal = isFinal
    self.at = at
    self.speechEndedAt = speechEndedAt
  }

  public var text: String {
    stableText.isEmpty || volatileText.isEmpty
      ? stableText + volatileText : stableText + " " + volatileText
  }
}

public enum SpeechEngineKind: String, Sendable, Hashable, Codable, CaseIterable {
  /// Parakeet TDT 0.6B v3 through FluidAudio.
  case parakeet
  /// Apple's SpeechAnalyzer. Needs no download.
  case system
}

public struct SpeechEngineInfo: Sendable, Hashable {
  public var kind: SpeechEngineKind
  public var displayName: String
  public var downloadMegabytes: Int

  public init(kind: SpeechEngineKind, displayName: String, downloadMegabytes: Int) {
    self.kind = kind
    self.displayName = displayName
    self.downloadMegabytes = downloadMegabytes
  }
}

public enum SpeechEvent: Sendable, Hashable {
  case speechStarted(at: MonotonicTime)
  case transcript(TranscriptUpdate)
  case speechEnded(at: MonotonicTime)
  /// "Kaido, stop!" in a voice that didn't sound like the user's. Whoever shouts sounds like somebody else.
  case stopOverheard
}

/// Streaming speech recognition on this Mac. Implemented in `Voice`, twice: Parakeet and Apple's.
public protocol SpeechEngine: Sendable {
  var info: SpeechEngineInfo { get }

  /// Whether `prepare` can run without downloading anything.
  var isInstalled: Bool { get async }

  /// Downloads if needed, loads and warms up. `progress` runs from 0 to 1.
  func prepare(progress: @escaping @Sendable (Double) -> Void) async throws

  /// Transcribes `audio` until it ends. Detects speech and pauses itself. Sends updates several
  /// times a second while someone talks, and one final update per utterance.
  func transcribe(_ audio: AsyncStream<AudioChunk>) -> AsyncThrowingStream<SpeechEvent, any Error>

  /// Frees the memory. `prepare` brings it back.
  func unload() async
}

/// Reads answers aloud (§2.21). Implemented in `Voice`.
public protocol SpeechSynthesizing: Sendable {
  /// Returns when it has finished or was interrupted.
  func speak(_ text: String) async
  func stop() async
  var isSpeaking: Bool { get }
}

public enum VoiceEvent: Sendable, Hashable {
  case listening(Bool)
  case muted(Bool)
  /// How loud the voice is, from 0 for the noise of the room to 1, about 30 times a second while listening.
  case level(Float)
  /// How high the voice is, from 0 for a very low one to 1. Comes with a level, while somebody speaks.
  case pitch(Float)
  case speechStarted(at: MonotonicTime)
  case transcript(TranscriptUpdate)
  case speechEnded(at: MonotonicTime)
  /// "Kaido, stop!" in a voice that didn't sound like the user's.
  case stopOverheard
  case speaking(Bool)
  /// The user talked over a spoken reply, which has been stopped.
  case bargeIn
  /// Somebody said "Hey Kaido" while the app wasn't listening to anything else.
  case called
  /// The user talks to somebody else through another app, so only what has the app's name in it counts.
  case onCall(Bool)
  /// What the Mac plays is too loud to hear the user. `listenClosely` turns it down for a sentence.
  case overMusic(Bool)
  case failed(VoiceError)
}

/// The whole voice pipeline: microphone, recognition, spoken replies and barge-in.
/// Implemented in `Voice`. The agent and interface use this and nothing below it.
public enum VoiceLearningStep: Sendable, Equatable {
  /// The microphone is open.
  case listening
  case level(Float)
  /// So many sentences are done.
  case heard(Int)
  /// The last one didn't count. Says why.
  case again(String)
  /// The voice as numbers. No sound can be made from them.
  case learned([Float])
}

/// Learns to tell the user's voice from others.
public protocol VoiceLearning: Sendable {
  var downloadMegabytes: Int { get }
  var isInstalled: Bool { get async }
  func install(progress: @escaping @Sendable (Double) -> Void) async throws
  func learn(sentences: Int) -> AsyncThrowingStream<VoiceLearningStep, any Error>
}

public protocol VoiceControlling: Sendable {
  /// Loads the engine ahead of time so listening starts at once.
  func prepare() async throws

  func startListening() async throws
  func stopListening() async

  /// The shortcut was pressed at that moment, and `startListening` follows. Whoever presses it may be speaking already, so the
  /// microphone opens now, beside everything else that has to happen first, and what's said from that moment on counts.
  func willListen(since time: MonotonicTime)

  /// Waits for "Hey Kaido" while nothing else is listened to. Everything heard meanwhile stays in memory for a few seconds.
  func listenForName(_ isOn: Bool) async

  /// Keeps the session but drops audio. Nothing is recorded or recognized while muted.
  func setMuted(_ muted: Bool) async

  var isListening: Bool { get }
  var isMuted: Bool { get }

  func events() -> AsyncStream<VoiceEvent>

  /// What's on the screen right now, to tell words apart that sound alike.
  func expect(_ context: SpokenContext) async

  /// The user has finished: reads what was said without waiting for a pause.
  func finishSentence() async

  /// The user wants to say something over whatever is playing.
  func listenClosely() async
  /// The app has answered on the screen, and the user may want to add something.
  func answered() async

  /// Speaks a reply. Returns at once when spoken replies are off.
  func speak(_ text: String) async
  func stopSpeaking() async
}

extension VoiceControlling {
  public func willListen(since time: MonotonicTime) {}
  public func listenForName(_ isOn: Bool) async {}
  public func listenClosely() async {}
  public func answered() async {}
}
