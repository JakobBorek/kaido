import Accelerate
import Foundation
import Synchronization
import Testing
import WingsuitCore

@testable import Voice

/// Sounds that are made up but behave like the real ones: a voice and music with changing tones and pauses, a
/// room with an echo, and a small loudspeaker that distorts.
struct Room {
  private(set) var response: [Float]
  var delay: Int

  init(delay: Int = 350) {
    self.delay = delay
    // The same room each time, or a test could fail by chance.
    var state = UInt64(delay) &* 977 &+ 13
    response = (0..<1600).map { index in
      state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      let bounce = Float(state >> 40) / Float(1 << 24) * 0.7 - 0.35
      return (index == 0 ? 1 : bounce) * exp(-Float(index) / 420)
    }
  }

  func echo(of sound: [Float], loudness: Float, distortion: Float = 0.6) -> [Float] {
    let bent = sound.map { tanh($0 * (1 + distortion)) / (1 + distortion) }
    // Each sample is the sum of what came before it through the room.
    let padded = [Float](repeating: 0, count: response.count - 1 + delay) + bent
    let result = vDSP.convolve(padded, withKernel: Array(response.reversed()))
    return result.prefix(sound.count).map { $0 * loudness }
  }

  /// Syllables of several overtones, with a new pitch each time.
  static func voice(seconds: Double, pitch: ClosedRange<Float>, seed: UInt64) -> [Float] {
    var (state, result) = (seed, [Float]())
    func next() -> Float {
      state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
      return Float(state >> 40) / Float(1 << 24)
    }
    while Double(result.count) < seconds * 16_000 {
      let length = Int(1600 + next() * 2400)
      let tone = pitch.lowerBound + next() * (pitch.upperBound - pitch.lowerBound)
      let colors = (1...14).map { _ in next() }
      for index in 0..<length {
        let time = Float(index) / 16_000
        let shape = sin(.pi * Float(index) / Float(length))
        var value: Float = 0
        for (number, color) in colors.enumerated() {
          value += sin(2 * .pi * tone * Float(number + 1) * time) * color / Float(number + 2)
        }
        result.append(value * shape * 0.22 + (next() - 0.5) * 0.02 * shape)
      }
      result += [Float](repeating: 0, count: Int(next() * 900))
    }
    return Array(result.prefix(Int(seconds * 16_000)))
  }
}

private func power(_ sound: ArraySlice<Float>) -> Float {
  sound.reduce(0) { $0 + $1 * $1 } / Float(max(sound.count, 1))
}
private func decibels(_ a: Float, _ b: Float) -> Float { 10 * log10(max(a, 1e-12) / max(b, 1e-12)) }

func clean(_ microphone: [Float], played: [Float]) -> [Float] {
  var canceller = EchoCanceller()
  var result: [Float] = []
  result.reserveCapacity(microphone.count)
  for start in stride(from: 0, to: microphone.count - 159, by: 160) {
    result += canceller.process(
      microphone: Array(microphone[start..<(start + 160)]),
      played: Array(played[start..<(start + 160)]))
  }
  // Compared at the moment it was said: what comes out is a little late.
  let late = EchoCanceller.delay * EchoCanceller.hop
  return Array(result.dropFirst(late)) + [Float](repeating: 0, count: late)
}

@Suite struct EchoTests {
  private func second(_ from: Double, _ to: Double, _ sound: [Float]) -> ArraySlice<Float> {
    sound[Int(from * 16_000)..<min(sound.count, Int(to * 16_000))]
  }

  @Test(arguments: [Float(0.25), 0.8, 1.6]) func theSongIsGoneAndTheUserStays(_ loudness: Float) {
    let song = Room.voice(seconds: 12, pitch: 160...420, seed: 11)
    let echo = Room().echo(of: song, loudness: loudness)
    var user = [Float](repeating: 0, count: song.count)
    let words = Room.voice(seconds: 2.5, pitch: 95...170, seed: 5)
    for (index, value) in words.enumerated() { user[index + 6 * 16_000] = value }
    let microphone = zip(echo, user).map { $0 + $1 + Float.random(in: -0.0004...0.0004) }
    let result = clean(microphone, played: song)

    let left = decibels(power(second(3, 6, result)), power(second(3, 6, echo)))
    // Not silence: a new note can pass for a moment. It's far below what somebody at the Mac sounds like.
    #expect(left < -10, "only the song: \(left) dB")
    let kept = decibels(power(second(6.1, 8.4, result)), power(second(6.1, 8.4, user)))
    #expect(abs(kept) < (loudness > 1 ? 6 : 3), "the user over the song: \(kept) dB")
    // How close what comes out is to the user alone.
    let error = zip(second(6.1, 8.4, result), second(6.1, 8.4, user)).map { $0 - $1 }
    let before = zip(second(6.1, 8.4, microphone), second(6.1, 8.4, user)).map { $0 - $1 }
    let gain = decibels(power(before[...]), power(error[...]))
    if loudness > 0.3 { #expect(gain > 8, "the song under the user's words: \(gain) dB less") }
    let after = decibels(power(second(9.2, 12, result)), power(second(9.2, 12, echo)))
    #expect(after < -10, "the song after the user has finished: \(after) dB")
  }

  @Test func headphonesAndSilenceChangeNothing() {
    let song = Room.voice(seconds: 3, pitch: 160...420, seed: 3)
    let user = Room.voice(seconds: 3, pitch: 95...170, seed: 4)
    let silent = clean(user, played: [Float](repeating: 0, count: user.count))
    let whole = silent.count - EchoCanceller.delay * EchoCanceller.hop
    let change = zip(silent.prefix(whole), user).map { abs($0 - $1) }.max() ?? 1
    #expect(change < 1e-4, "with nothing playing, nothing is changed")
    let kept = decibels(power(clean(user, played: song)[8000...]), power(user[8000...]))
    #expect(abs(kept) < 3, "with headphones: \(kept) dB")
  }

  @Test func onlyEmptySoundsAreNoRequest() {
    for text in ["Oh.", "Yeah", "la la la", "uh, oh", "", "Okay."] {
      #expect(SongScraps.isOne(text), "\(text)")
    }
    // Before, everything short that didn't begin like a request was thrown away, and "hang up" with it.
    for text in ["Hang up.", "Stop.", "next", "Friday", "end the call", "no", "louder", "Kaido"] {
      #expect(!SongScraps.isOne(text), "\(text)")
    }
  }

  @Test func whatWasPlayedIsFoundByItsTime() {
    let sound = PlayedSound()
    let start = MonotonicTime(nanoseconds: 1_000_000_000)
    sound.add([Float](repeating: 1, count: 320), at: start)
    #expect(sound.read(from: start + .milliseconds(10), count: 160)?.first == 1)
    #expect(
      sound.read(from: start + .milliseconds(15), count: 160) == nil, "not all of it is there")
    // A pause of 20 ms, then more.
    sound.add([Float](repeating: 2, count: 320), at: start + .milliseconds(40))
    #expect(sound.read(from: start + .milliseconds(25), count: 160)?.allSatisfy { $0 == 0 } == true)
    #expect(sound.read(from: start + .milliseconds(45), count: 160)?.first == 2)
    #expect(sound.read(from: MonotonicTime(nanoseconds: 900_000_000), count: 160)?.first == 0)
  }

  private final class Loudspeaker: PlaybackListening {
    let isOn = Mutex(true)
    let sound = Mutex<PlayedSound?>(nil)
    let isOnCall = Mutex(false)
    var apps: OtherApps {
      OtherApps(isPlaying: isOn.withLock { $0 }, isOnCall: isOnCall.withLock { $0 })
    }
    func start(into sound: PlayedSound) async throws { self.sound.withLock { $0 = sound } }
    func stop() async { sound.withLock { $0 = nil } }
  }

  @Test func theStreamStaysInOrderAndNeverHangs() async {
    let loudspeaker = Loudspeaker()
    let (audio, input) = AsyncStream<AudioChunk>.makeStream()
    let cleaned = EchoGuard(playback: loudspeaker, ducker: nil).clean(audio)
    let start = MonotonicTime.now()
    for index in 0..<6 {
      input.yield(
        AudioChunk(
          samples: [Float](repeating: 0.1, count: 480),
          startedAt: start + .milliseconds(30 * index)))
    }
    input.finish()
    var chunks: [AudioChunk] = []
    for await chunk in cleaned { chunks.append(chunk) }
    // The loudspeaker never said what it played, and still everything arrives.
    #expect(chunks.count == 6 && chunks.allSatisfy { $0.samples.count == 480 })
    #expect(chunks.map(\.startedAt) == chunks.map(\.startedAt).sorted())
    // It's switched off right behind the last bit of sound.
    let end = ContinuousClock.now + .seconds(5)
    while loudspeaker.sound.withLock({ $0 != nil }), ContinuousClock.now < end {
      try? await Task.sleep(for: .milliseconds(1))
    }
    #expect(loudspeaker.sound.withLock { $0 == nil })
  }
}
