import CoreAudio
import CoreMedia
import Foundation
import ScreenCaptureKit
import Synchronization
import WingsuitCore

/// What the Mac has just played, by the moment it was played.
final class PlayedSound: Sendable {
  private struct State {
    var samples: [Float] = []
    /// When the first of them was played.
    var start: MonotonicTime?
  }
  /// Enough for the slowest reader.
  private static let kept = 32_000
  private let state = Mutex(State())

  func add(_ new: [Float], at time: MonotonicTime) {
    state.withLock { state in
      guard let start = state.start else {
        (state.samples, state.start) = (new, time)
        return
      }
      let expected = start + .seconds(Double(state.samples.count) / AudioChunk.sampleRate)
      let gap = Int(((time - expected).seconds * AudioChunk.sampleRate).rounded())
      if gap > Self.kept || gap < -Self.kept {
        (state.samples, state.start) = (new, time)
        return
      }
      // Small differences are only the clocks. A real gap was silence.
      if gap > 160 { state.samples += [Float](repeating: 0, count: gap) }
      state.samples += new
      let extra = state.samples.count - Self.kept
      if extra > 0 {
        state.samples.removeFirst(extra)
        state.start = start + .seconds(Double(extra) / AudioChunk.sampleRate)
      }
    }
  }

  func clear() { state.withLock { $0 = State() } }

  /// What was played from `time` on. Nil while the end of it hasn't come in yet.
  func read(from time: MonotonicTime, count: Int) -> [Float]? {
    state.withLock { state in
      guard let start = state.start else { return nil }
      let first = Int(((time - start).seconds * AudioChunk.sampleRate).rounded())
      guard first + count <= state.samples.count else { return nil }
      return (first..<(first + count)).map { $0 >= 0 ? state.samples[$0] : 0 }
    }
  }
}

/// The sound of all other apps, in place of the loudspeaker in tests.
protocol PlaybackListening: Sendable {
  /// Whether another app is making sound right now.
  var isPlaying: Bool { get }
  func start(into sound: PlayedSound) async throws
  func stop() async
}

/// Hears the other apps through screen recording, which the user has allowed already. Nothing is kept.
final class SystemPlayback: NSObject, PlaybackListening, SCStreamOutput, SCStreamDelegate {
  /// Documented as usable from any thread, but not marked so.
  private struct Stream: @unchecked Sendable { var value: SCStream }
  private struct State {
    var stream: Stream?
    var sound: PlayedSound?
  }
  private let state = Mutex(State())
  private let queue = DispatchQueue(label: "\(AppIdentity.bundleID).played", qos: .userInteractive)

  var isPlaying: Bool {
    guard CGPreflightScreenCaptureAccess() else { return false }
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
    let system = AudioObjectID(kAudioObjectSystemObject)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else {
      return false
    }
    var all = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
    guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &all) == noErr else {
      return false
    }
    return all.contains { process in
      Self.value(of: process, kAudioProcessPropertyIsRunningOutput, as: UInt32.self) == 1
        && Self.value(of: process, kAudioProcessPropertyPID, as: pid_t.self) != getpid()
    }
  }

  private static func value<Value: BinaryInteger>(
    of object: AudioObjectID, _ selector: AudioObjectPropertySelector, as type: Value.Type
  ) -> Value? {
    var address = AudioObjectPropertyAddress(
      mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
    var value = Value.zero
    var size = UInt32(MemoryLayout<Value>.size)
    return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr
      ? value : nil
  }

  func start(into sound: PlayedSound) async throws {
    guard state.withLock({ $0.stream == nil }) else { return }
    let content = try await SCShareableContent.excludingDesktopWindows(
      true, onScreenWindowsOnly: true)
    guard let display = content.displays.first else { return }
    let setup = SCStreamConfiguration()
    setup.capturesAudio = true
    setup.excludesCurrentProcessAudio = true
    setup.sampleRate = Int(AudioChunk.sampleRate)
    setup.channelCount = 1
    // Only the sound is wanted. A stream can't be without a picture, so it's as small and rare as can be.
    (setup.width, setup.height) = (2, 2)
    setup.minimumFrameInterval = CMTime(value: 5, timescale: 1)
    let stream = SCStream(
      filter: SCContentFilter(display: display, excludingWindows: []), configuration: setup,
      delegate: self)
    try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
    let held = Stream(value: stream)
    let isFirst = state.withLock { state in
      guard state.stream == nil else { return false }
      (state.stream, state.sound) = (held, sound)
      return true
    }
    guard isFirst else { return }
    do { try await stream.startCapture() } catch {
      state.withLock { $0 = State() }
      throw error
    }
  }

  func stop() async {
    let stream = state.withLock { state in
      defer { state = State() }
      return state.stream
    }
    try? await stream?.value.stopCapture()
  }

  func stream(_ stream: SCStream, didStopWithError error: any Error) {
    state.withLock { $0 = State() }
  }

  func stream(
    _ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType
  ) {
    guard type == .audio, let sound = state.withLock({ $0.sound }) else { return }
    let time = MonotonicTime(
      nanoseconds: UInt64(max(0, buffer.presentationTimeStamp.seconds) * 1e9))
    try? buffer.withAudioBufferList { list, _ in
      guard let first = list.first, let data = first.mData else { return }
      let count = Int(first.mDataByteSize) / MemoryLayout<Float>.size
      let samples = data.bindMemory(to: Float.self, capacity: count)
      sound.add(Array(UnsafeBufferPointer(start: samples, count: count)), at: time)
    }
  }
}

/// Sits between the microphone and recognition and takes out what the Mac plays. While nothing plays, sound goes
/// straight through.
final class EchoGuard: Sendable {
  private let playback: any PlaybackListening
  private let active = Mutex(false)
  /// Nil leaves the volume alone.
  private let ducker: SoundDucker?
  /// How much of what's played comes out of the loudspeaker at this moment.
  private let gain: @Sendable () -> Float
  private let isInTheRoom: @Sendable () -> Bool
  /// After listening begins, whoever opened it is about to speak.
  static let opening = Duration.seconds(5)
  static let speaking = Duration.milliseconds(2500)
  /// How long a bit of the microphone's sound waits for the played sound that belongs to it.
  private static let patience = Duration.milliseconds(120)

  init(
    playback: any PlaybackListening = SystemPlayback(), ducker: SoundDucker? = .shared,
    gain: @escaping @Sendable () -> Float = {
      (try? OutputVolume.level()).map(OutputVolume.gain) ?? 1
    },
    isInTheRoom: @escaping @Sendable () -> Bool = { OutputVolume.isInTheRoom }
  ) {
    (self.playback, self.ducker, self.gain) = (playback, ducker, gain)
    self.isInTheRoom = isInTheRoom
  }

  /// Somebody speaks, as far as anybody can tell: the music steps back until they've finished.
  func makeRoom(for time: Duration = EchoGuard.speaking) {
    if isActive { ducker?.lower(for: time) }
  }

  /// Something plays, and it's being taken out.
  var isActive: Bool { active.withLock { $0 } }

  func clean(_ audio: AsyncStream<AudioChunk>) -> AsyncStream<AudioChunk> {
    let (stream, output) = AsyncStream<AudioChunk>.makeStream(
      bufferingPolicy: .bufferingOldest(256))
    let work = Task { [self] in
      let sound = PlayedSound()
      var canceller: EchoCanceller?
      var starting: Task<Void, Never>?
      var (isPlaying, lookedAt, heardAt) = (false, MonotonicTime?.none, MonotonicTime.now())
      let began = MonotonicTime.now()
      for await chunk in audio {
        guard !Task.isCancelled else { break }
        let now = MonotonicTime.now()
        if lookedAt.map({ now - $0 > .milliseconds(250) }) ?? true {
          lookedAt = now
          // With something on the ears nothing of it reaches the microphone.
          isPlaying = playback.isPlaying && isInTheRoom()
          if isPlaying { heardAt = now }
        }
        if isPlaying, canceller == nil {
          canceller = EchoCanceller()
          active.withLock { $0 = true }
          ducker?.beginListening()
          if now - began < .seconds(2) { ducker?.lower(for: Self.opening) }
          starting = Task { try? await playback.start(into: sound) }
          Log.voice.notice("The Mac is playing something. It's taken out of what's heard.")
        } else if !isPlaying, canceller != nil, now - heardAt > .seconds(4) {
          active.withLock { $0 = false }
          ducker?.endListening()
          canceller = nil
          await starting?.value
          await playback.stop()
          sound.clear()
        }
        guard canceller != nil else {
          output.yield(chunk)
          continue
        }
        // What's recorded is the song before the volume. Told about the volume, the filter needn't learn the room
        // again each time somebody turns it.
        let loudness = gain()
        canceller?.isLowered = ducker?.isLow ?? false
        var cleaned: [Float] = []
        cleaned.reserveCapacity(chunk.samples.count)
        for start in stride(from: 0, to: chunk.samples.count, by: EchoCanceller.hop) {
          let end = min(start + EchoCanceller.hop, chunk.samples.count)
          let part = Array(chunk.samples[start..<end])
          guard part.count == EchoCanceller.hop else {
            cleaned += part
            continue
          }
          let time = chunk.startedAt + .seconds(Double(start) / AudioChunk.sampleRate)
          var played = sound.read(from: time, count: EchoCanceller.hop)
          while played == nil, MonotonicTime.now() - time < Self.patience, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(4))
            played = sound.read(from: time, count: EchoCanceller.hop)
          }
          cleaned += canceller!.process(
            microphone: part,
            played: played?.map { $0 * loudness }
              ?? [Float](repeating: 0, count: EchoCanceller.hop))
        }
        if canceller!.mayBeSomebody { ducker?.lower(for: Self.speaking) }
        output.yield(AudioChunk(samples: cleaned, startedAt: chunk.startedAt))
      }
      output.finish()
      active.withLock { $0 = false }
      if canceller != nil { ducker?.endListening() }
      await starting?.value
      await playback.stop()
    }
    output.onTermination = { _ in work.cancel() }
    return stream
  }
}

/// "Oh", "yeah", "la la la": what recognition makes of the faint rest of a song. Only sounds nobody asks for anything with.
/// Everything else counts, however short: "hang up" that isn't heard is worse than a scrap of a song that is.
enum SongScraps {
  private static let fillers: Set<String> = [
    "oh", "ooh", "uh", "um", "yeah", "yeh", "hmm", "mm", "mmm", "ah", "la", "na", "hey", "and",
    "the",
    "a", "i", "you", "okay", "ok", "well", "so", "but", "it's",
  ]

  static func isOne(_ text: String) -> Bool {
    let words = text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "'" && $0 != "’" }
    return words.allSatisfy { fillers.contains(String($0)) }
  }
}
