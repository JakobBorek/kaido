import Foundation
import WingsuitCore

/// Plays given samples, in real time or as fast as they're read.
public final class MockAudioSource: AudioSource {
  private let samples: [Float]
  private let isRealTime: Bool
  private let running = Locked(false)

  public init(samples: [Float] = [], isRealTime: Bool = false) {
    self.samples = samples
    self.isRealTime = isRealTime
  }

  public func start() async throws -> AsyncStream<AudioChunk> {
    running.value = true
    let chunkSize = 1600
    return AsyncStream { continuation in
      let task = Task { [samples, isRealTime, running] in
        for start in stride(from: 0, to: samples.count, by: chunkSize) {
          guard running.value, !Task.isCancelled else { break }
          let end = min(start + chunkSize, samples.count)
          continuation.yield(
            AudioChunk(samples: Array(samples[start..<end]), startedAt: .now()))
          if isRealTime { try? await Task.sleep(for: .milliseconds(100)) }
        }
        continuation.finish()
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }

  public func stop() async { running.value = false }
}

/// Speaks scripted transcripts, whatever it hears.
public final class MockSpeechEngine: SpeechEngine {
  public let info = SpeechEngineInfo(kind: .system, displayName: "Mock", downloadMegabytes: 0)
  public let isPrepared = Locked(false)
  private let script: [SpeechEvent]
  private let interval: Duration

  public init(script: [SpeechEvent] = [], interval: Duration = .zero) {
    self.script = script
    self.interval = interval
  }

  public var isInstalled: Bool { get async { true } }

  public func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
    progress(1)
    isPrepared.value = true
  }

  public func transcribe(
    _ audio: AsyncStream<AudioChunk>
  ) -> AsyncThrowingStream<SpeechEvent, any Error> {
    AsyncThrowingStream { continuation in
      let task = Task { [script, interval] in
        for event in script {
          if interval > .zero { try? await Task.sleep(for: interval) }
          if Task.isCancelled { break }
          continuation.yield(event)
        }
        continuation.finish()
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }

  public func unload() async { isPrepared.value = false }
}

public final class MockSpeechSynthesizer: SpeechSynthesizing {
  public let spoken = Locked<[String]>([])
  public init() {}
  public func speak(_ text: String) async { spoken.update { $0.append(text) } }
  public func stop() async {}
  public var isSpeaking: Bool { false }
}

/// Lets tests say things.
public final class MockVoice: VoiceControlling {
  private let listening = Locked(false)
  private let muted = Locked(false)
  public let spoken = Locked<[String]>([])
  public let context = Locked(SpokenContext())
  public let startError: Locked<VoiceError?>
  private let broadcaster = Broadcaster<VoiceEvent>()
  private let utterance = Locked(0)

  public init(startError: VoiceError? = nil) { self.startError = Locked(startError) }

  public func prepare() async throws {}

  public func startListening() async throws {
    if let error = startError.value { throw error }
    listening.value = true
    broadcaster.send(.listening(true))
  }

  public func stopListening() async {
    listening.value = false
    broadcaster.send(.listening(false))
  }

  public let waitsForName = Locked(false)
  public func listenForName(_ isOn: Bool) async { waitsForName.value = isOn }
  /// Somebody says "Hey Kaido".
  public func call() { broadcaster.send(.called) }

  public func setMuted(_ muted: Bool) async {
    self.muted.value = muted
    broadcaster.send(.muted(muted))
  }

  public var isListening: Bool { listening.value }
  public var isMuted: Bool { muted.value }
  public func events() -> AsyncStream<VoiceEvent> { broadcaster.subscribe() }
  public let finishedSentences = Locked(0)
  public func finishSentence() async { finishedSentences.update { $0 += 1 } }
  public func expect(_ context: SpokenContext) async { self.context.value = context }
  public func speak(_ text: String) async { spoken.update { $0.append(text) } }
  public func stopSpeaking() async {}

  public func send(_ event: VoiceEvent) { broadcaster.send(event) }

  /// Says one utterance word by word, the last word of each update still volatile.
  public func say(_ text: String, wordInterval: Duration = .zero) async {
    let number = utterance.update {
      $0 += 1; return $0
    }
    let words = text.split(separator: " ").map(String.init)
    broadcaster.send(.speechStarted(at: .now()))
    for index in words.indices {
      if wordInterval > .zero { try? await Task.sleep(for: wordInterval) }
      broadcaster.send(
        .transcript(
          TranscriptUpdate(
            utterance: number, stableText: words[..<index].joined(separator: " "),
            volatileText: words[index])))
    }
    let end = MonotonicTime.now()
    broadcaster.send(.speechEnded(at: end))
    broadcaster.send(
      .transcript(
        TranscriptUpdate(utterance: number, stableText: text, isFinal: true, speechEndedAt: end)))
  }
}

/// Waits for the end of the utterance unless told otherwise.
public final class MockSpeculation: SpeculativeStarting {
  /// Consumed one per update.
  public let decisions: Locked<[SpeculationDecision]>
  public init(_ decisions: [SpeculationDecision] = []) { self.decisions = Locked(decisions) }

  public func consider(
    _ update: TranscriptUpdate, context: SpeculationContext
  ) -> SpeculationDecision {
    if let next = decisions.update({ $0.isEmpty ? nil : $0.removeFirst() }) { return next }
    return update.isFinal ? .finish(remainder: update.text) : .wait
  }

  public func reset() {}
}

/// Knows only the commands it's given.
public final class MockInstantLayer: InstantHandling {
  public let commands: Locked<[String: InstantParse]>
  public let executed = Locked<[InstantCommand]>([])
  public let guesses = Locked<[String: DirectMove]>([:])
  public init(_ commands: [String: InstantParse] = [:]) { self.commands = Locked(commands) }
  public func parse(_ text: String) -> InstantParse? { commands.value[text.lowercased()] }
  public func guess(_ text: String) -> DirectMove? { guesses.value[text.lowercased()] }
  public func execute(_ command: InstantCommand) async throws {
    executed.update { $0.append(command) }
  }
}

public final class MockAppCatalog: AppCataloging {
  public let apps: Locked<[AppCandidate]>
  public let opened = Locked<[String]>([])
  public let openedURLs = Locked<[URL]>([])
  public let quitApps = Locked<[String]>([])

  public init(_ names: [String] = ["Safari", "Calculator", "Mail", "Notes"]) {
    apps = Locked(
      names.map {
        AppCandidate(
          name: $0, bundleID: "com.apple.\($0)", url: URL(filePath: "/Applications/\($0).app"))
      })
  }

  public func resolve(_ name: String) -> AppCandidate? {
    apps.value.first {
      $0.name.caseInsensitiveCompare(name) == .orderedSame || $0.bundleID == name
    }
  }

  public func installedApps() -> [AppCandidate] { apps.value }

  public func open(_ app: AppCandidate) async throws -> AppInfo {
    opened.update { $0.append(app.name) }
    return AppInfo(bundleID: app.bundleID, name: app.name, pid: 4242)
  }

  public func quit(_ app: AppCandidate) async throws { quitApps.update { $0.append(app.name) } }
  public func quitAll(except kept: [AppCandidate]) async -> (closed: [String], open: [String]) {
    let gone = apps.value.map(\.name).filter { name in !kept.contains { $0.name == name } }
    quitApps.update { $0 += gone }
    return (gone, [])
  }
  public func openURL(_ url: URL) async throws { openedURLs.update { $0.append(url) } }
  public func refresh() async {}
}
