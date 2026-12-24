import AVFAudio
import Foundation
import Testing
import WingsuitCore

@testable import Voice

/// Writes down what recognition hears in a sound file, sentence by sentence. To check a recording without listening to it, the
/// film's voice for example: `KAIDO_SOUND=film/public/sfx/film.wav scripts/test.sh --module Voice --filter SoundFileTests`
@Suite(.enabled(if: ProcessInfo.processInfo.environment["KAIDO_SOUND"] != nil))
struct SoundFileTests {
  @Test func writesItDown() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["KAIDO_SOUND"])
    let engine = ParakeetEngine(
      folder: URL.applicationSupportDirectory.appending(path: "Wingsuit/models/parakeet-v3"))
    try #require(await engine.isInstalled)
    try await engine.prepareInstalled()
    let samples = try Self.samples(URL(filePath: path)) + [Float](repeating: 0, count: 24_000)
    let start = MonotonicTime.now()
    let (stream, input) = AsyncStream<AudioChunk>.makeStream()
    for offset in stride(from: 0, to: samples.count, by: 320) {
      input.yield(
        AudioChunk(
          samples: Array(samples[offset..<min(offset + 320, samples.count)]),
          startedAt: start + .seconds(Double(offset) / 16_000)))
    }
    input.finish()
    var count = 0
    for try await event in engine.transcribe(stream) {
      if case .transcript(let update) = event, update.isFinal {
        print("HEARD \(update.text)")
        count += 1
      }
    }
    #expect(count > 0)
  }

  /// The same as a dictation: pauses, commands and all. Prints what would be written.
  @Test func writesItDownAsDictation() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["KAIDO_SOUND"])
    let engine = ParakeetEngine(
      folder: URL.applicationSupportDirectory.appending(path: "Wingsuit/models/parakeet-v3"))
    try #require(await engine.isInstalled)
    try await engine.prepareInstalled()
    engine.setDictating(true)
    let samples = try Self.samples(URL(filePath: path)) + [Float](repeating: 0, count: 48_000)
    let start = MonotonicTime.now()
    let (stream, input) = AsyncStream<AudioChunk>.makeStream()
    for offset in stride(from: 0, to: samples.count, by: 320) {
      input.yield(
        AudioChunk(
          samples: Array(samples[offset..<min(offset + 320, samples.count)]),
          startedAt: start + .seconds(Double(offset) / 16_000)))
    }
    input.finish()
    var dictation: Dictation?
    for try await event in engine.transcribe(stream) {
      guard case .transcript(let update) = event, update.isFinal else { continue }
      print("PIECE \(update.text)")
      if dictation == nil {
        guard let rest = Dictation.start(update.text) else { continue }
        dictation = Dictation()
        _ = dictation?.hear(rest)
        print("DICTATION BEGINS")
      } else if let step = dictation?.hear(update.text), step != .goOn {
        print("DICTATION \(step)\nWRITTEN \(dictation?.text ?? "")")
        dictation = nil
      }
    }
  }

  /// One channel at 16 kHz, as from the microphone.
  private static func samples(_ url: URL) throws -> [Float] {
    let file = try AVAudioFile(forReading: url)
    let whole = try #require(
      AVAudioPCMBuffer(
        pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
    try file.read(into: whole)
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
    let converter = try #require(AVAudioConverter(from: file.processingFormat, to: format))
    let length = Double(file.length) * 16_000 / file.processingFormat.sampleRate
    let result = try #require(
      AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(length) + 1024))
    nonisolated(unsafe) var rest: AVAudioPCMBuffer? = whole
    var failure: NSError?
    converter.convert(to: result, error: &failure) { _, status in
      status.pointee = rest == nil ? .endOfStream : .haveData
      defer { rest = nil }
      return rest
    }
    if let failure { throw failure }
    return Array(
      UnsafeBufferPointer(start: result.floatChannelData![0], count: Int(result.frameLength)))
  }
}
