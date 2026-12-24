import Foundation
import WingsuitCore

/// How loud and how high the voice is, for the interface.
struct SoundMeter {
  struct Reading: Equatable {
    var level: Float
    /// Nil while there's no clear tone, as in "s" and "f" or in silence.
    var pitch: Float?
  }

  /// 32 ms, enough for two periods of the lowest voice.
  private static let window = 512
  private static let lowest = 75.0
  private static let highest = 420.0

  private var pending: [Float] = []
  /// The noise of the room in decibels.
  private var floor: Float = -58
  private var smoothed: Float = 0
  private var tone: Float?

  /// A reading each time enough sound has come in.
  mutating func measure(_ frame: AudioChunk) -> Reading? {
    pending += frame.samples
    guard pending.count >= Self.window else { return nil }
    let sound = Array(pending.suffix(Self.window))
    pending.removeAll(keepingCapacity: true)
    let power = sound.reduce(Float.zero) { $0 + $1 * $1 } / Float(sound.count)
    let decibels = max(-90, 10 * log10(max(power, 1e-9)))
    // Down at once, up slowly: a sentence isn't noise, a fan that starts is.
    floor += (decibels - floor) * (decibels < floor ? 0.25 : 0.004)
    floor = min(max(floor, -75), -36)
    let value = min(max((decibels - floor - 7) / 27, 0), 1)
    smoothed += (value - smoothed) * (value > smoothed ? 0.65 : 0.25)
    if smoothed < 0.01 { smoothed = 0 }
    let heard = value > 0.12 ? Self.pitch(of: sound) : nil
    if let heard { tone = (tone ?? heard) + (heard - (tone ?? heard)) * 0.45 }
    return Reading(level: smoothed, pitch: heard == nil ? nil : tone)
  }

  /// The strongest repetition in the sound, between a very low and a child's voice.
  private static func pitch(of sound: [Float]) -> Float? {
    let mean = sound.reduce(0, +) / Float(sound.count)
    let wave = sound.map { $0 - mean }
    let rate = AudioChunk.sampleRate
    let shortest = Int(rate / highest)
    let longest = min(Int(rate / lowest), wave.count / 2)
    let half = wave.count - longest
    let energy = wave[0..<half].reduce(Float.zero) { $0 + $1 * $1 }
    guard energy > 0 else { return nil }
    var best = (lag: 0, match: Float.zero)
    for lag in shortest...longest {
      var (product, other) = (Float.zero, Float.zero)
      for index in 0..<half {
        product += wave[index] * wave[index + lag]
        other += wave[index + lag] * wave[index + lag]
      }
      let match = product / max((energy * other).squareRoot(), 1e-9)
      // A little better isn't enough: twice the period always fits as well.
      if match > best.match + 0.03 { best = (lag, match) }
    }
    guard best.match > 0.55 else { return nil }
    let place = log2(rate / Double(best.lag) / lowest) / log2(highest / lowest)
    return Float(min(max(place, 0), 1))
  }
}
