import Foundation
import WingsuitCore

/// Learns the user's voice from a few sentences they read out. Only the resulting numbers are kept, never the
/// recording.
public actor VoiceTeacher: VoiceLearning {
  private let source: any AudioSource
  private let own: OwnVoice

  init(own: OwnVoice, source: any AudioSource) {
    self.own = own
    self.source = source
  }

  /// Learns through the same microphone that listens later.
  public init(own: OwnVoice, settings: any SettingsStoring) {
    self.init(
      own: own,
      source: MicrophoneSource(sparesHeadphones: { settings.current.sparesHeadphones }))
  }

  public nonisolated var downloadMegabytes: Int { OwnVoice.downloadMegabytes }
  public var isInstalled: Bool { get async { await own.isInstalled } }

  public func install(progress: @escaping @Sendable (Double) -> Void) async throws {
    try await own.install(progress: progress)
  }

  public nonisolated func learn(sentences: Int) -> AsyncThrowingStream<VoiceLearningStep, any Error>
  {
    AsyncThrowingStream { output in
      let work = Task {
        do {
          try await self.listen(for: sentences, output)
          output.finish()
        } catch { output.finish(throwing: error) }
        await self.source.stop()
      }
      output.onTermination = { _ in work.cancel() }
    }
  }

  /// The same from recordings that are there already.
  public static func learn(from recordings: [[Float]], with own: OwnVoice) async throws -> [Float]?
  {
    try await own.prepare()
    var prints: [[Float]] = []
    for recording in recordings {
      let spoken = voiced(recording)
      guard spoken.count >= 16_000 else { continue }
      prints.append(try await own.print(of: Array(spoken.prefix(160_000))))
    }
    let mean = OwnVoice.mean(prints)
    // One that doesn't sound like the others would only make it worse.
    let alike = prints.filter { OwnVoice.likeness($0, mean) > 0.45 }
    return alike.count >= 4 ? OwnVoice.mean(alike) : nil
  }

  /// Without the silence in it, and without whoever was quieter.
  static func voiced(_ sentence: [Float]) -> [Float] {
    let levels = NearVoice.levels(of: sentence)
    guard let level = NearVoice.reference(levels) else { return [] }
    return levels.enumerated().filter { $0.element > level - NearVoice.margin }
      .flatMap { sentence[($0.offset * NearVoice.frame)..<(($0.offset + 1) * NearVoice.frame)] }
  }

  private func listen(
    for count: Int, _ output: AsyncThrowingStream<VoiceLearningStep, any Error>.Continuation
  ) async throws {
    try await own.prepare()
    let audio = try await source.start()
    output.yield(.listening)
    var meter = SoundMeter()
    var endpoint = Endpoint()
    var sentence: [Float] = []
    var prints: [[Float]] = []
    for await chunk in audio {
      try Task.checkCancellation()
      for frame in chunk.frames(of: NearVoice.frame) {
        if let reading = meter.measure(frame) { output.yield(.level(reading.level)) }
        endpoint.feed(frame)
        guard endpoint.started != nil, let last = endpoint.lastVoice else { continue }
        sentence += frame.samples
        guard frame.end - last >= .milliseconds(700) else { continue }
        defer {
          sentence = []
          endpoint = Endpoint()
        }
        let spoken = Self.voiced(sentence)
        guard spoken.count >= 16000 else {
          output.yield(.again("That was too short. Please read the whole sentence."))
          continue
        }
        let print = try await own.print(of: spoken)
        if prints.count >= 2, OwnVoice.likeness(print, OwnVoice.mean(prints)) < 0.4 {
          output.yield(.again("That sounded like somebody else. Please read it once more."))
          continue
        }
        prints.append(print)
        output.yield(.heard(prints.count))
        if prints.count == count {
          output.yield(.learned(OwnVoice.mean(prints)))
          return
        }
      }
    }
    throw VoiceError.noInputDevice
  }
}
