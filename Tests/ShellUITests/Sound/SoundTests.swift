import Foundation
import Testing
import WingsuitCore
import os

@testable import ShellUI

@Suite struct SoundTests {
  @Test(arguments: SoundCue.allCases)
  func isQuietAndStartsAndEndsInSilence(cue: SoundCue) {
    let samples = CueSynthesis.samples(for: cue)
    let loudest = samples.map(abs).max() ?? 0
    #expect(loudest <= pow(10, -18.0 / 20) && loudest > 0.05)
    #expect(abs(samples[0]) < 0.002 && abs(samples[samples.count - 1]) < 0.001)
    // No jump inside either: nothing falls faster than the highest note could.
    if cue != .tick {
      let jump = zip(samples, samples.dropFirst()).map { abs($1 - $0) }.max() ?? 0
      #expect(jump < 0.02, "\(cue) jumps by \(jump)")
    }
  }

  @Test func lengthsAreAsDesigned() {
    func length(_ cue: SoundCue) -> Double {
      Double(CueSynthesis.samples(for: cue).count) / CueSynthesis.rate
    }
    #expect(abs(length(.tick) - 0.012) < 0.0001)
    #expect(SoundCue.allCases.allSatisfy { length($0) < 0.5 })
  }

  /// How strongly one pitch is in a stretch of sound.
  private func strength(_ pitch: Double, _ samples: ArraySlice<Float>) -> Double {
    var (real, imaginary) = (0.0, 0.0)
    for (index, sample) in samples.enumerated() {
      let angle = 2 * .pi * pitch * Double(index) / CueSynthesis.rate
      real += Double(sample) * cos(angle)
      imaginary += Double(sample) * sin(angle)
    }
    return hypot(real, imaginary) / Double(samples.count)
  }

  private func loudestPitch(_ samples: ArraySlice<Float>, from: Double, to: Double) -> Double {
    stride(from: from, through: to, by: 2).max {
      strength($0, samples) < strength($1, samples)
    } ?? 0
  }

  @Test(arguments: [(SoundCue.listen, 4.0 / 3, 0.075), (.success, 5.0 / 4, 0.11)])
  func risesByTheRightStep(cue: SoundCue, ratio: Double, second: Double) {
    let samples = CueSynthesis.samples(for: cue)
    let split = Int(second * CueSynthesis.rate)
    let first = loudestPitch(samples[..<split], from: 400, to: 1000)
    let later = loudestPitch(samples[(split * 2)...], from: 400, to: 1000)
    #expect(abs(later / first - ratio) < 0.03, "\(first) to \(later)")
  }

  @Test func theStopIsLow() {
    let samples = CueSynthesis.samples(for: .stop)
    let pitch = loudestPitch(samples[2_000...], from: 40, to: 400)
    #expect(abs(pitch - 80) < 8, "\(pitch)")
  }

  /// The real sound hardware, at volume zero.
  @Test func theHardwareWakesFastAndSleepsAgain() async throws {
    let output = EngineOutput(volume: 0)
    #expect(!output.isRunning)
    let start = ContinuousClock.now
    output.play(.listen)
    let isRunning = output.isRunning
    let cold = ContinuousClock.now - start
    // A Mac without any sound output has nothing to wake.
    guard isRunning else { return }
    // The best of three: how fast it can be, whatever else the Mac is doing at that moment.
    let warm = (0..<3).map { _ in
      let again = ContinuousClock.now
      output.play(.tick)
      _ = output.isRunning
      return ContinuousClock.now - again
    }.min()!
    print("sound hardware: \(cold) from sleep, \(warm) when warm")
    #expect(warm < .milliseconds(20))
    try await Task.sleep(for: SoundPlayer.warmth + .milliseconds(700))
    #expect(!output.isRunning)
  }

  private final class Heard: CueOutput {
    let cues = OSAllocatedUnfairLock(initialState: [SoundCue]())
    func play(_ cue: SoundCue) { cues.withLock { $0.append(cue) } }
  }

  @Test func ticksDontRattle() async throws {
    let heard = Heard()
    let player = SoundPlayer(output: heard) { true }
    for _ in 0..<50 { player.play(.tick) }
    player.play(.stop)
    #expect(heard.cues.withLock { $0 } == [.tick, .stop])
    try await Task.sleep(for: .milliseconds(70))
    player.play(.tick)
    #expect(heard.cues.withLock { $0 } == [.tick, .stop, .tick])
  }

  /// Except for a timer: somebody waits for that.
  @Test func staysSilentWhenSwitchedOff() {
    let heard = Heard()
    let isOn = OSAllocatedUnfairLock(initialState: false)
    let player = SoundPlayer(output: heard) { isOn.withLock { $0 } }
    for cue in SoundCue.allCases { player.play(cue) }
    #expect(heard.cues.withLock { $0 } == [.ring])
    isOn.withLock { $0 = true }
    player.play(.success)
    #expect(heard.cues.withLock { $0 } == [.ring, .success])
  }
}
