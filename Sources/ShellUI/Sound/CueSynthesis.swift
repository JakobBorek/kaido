import Foundation
import WingsuitCore

/// The four sounds, computed. Short, soft and never louder than −18 dBFS.
enum CueSynthesis {
  static let rate = 48_000.0
  /// −18 dBFS, and a hair less so that no rounding goes over it.
  static let peak: Float = 0.1255

  static func samples(for cue: SoundCue) -> [Float] {
    switch cue {
    // Up a fourth: D, then G. Open, like a question.
    case .listen: notes([(587.33, 0), (783.99, 0.075)], length: 0.34, fall: 0.085)
    // Up a major third: C, then E. Settled.
    case .success: notes([(523.25, 0), (659.26, 0.11)], length: 0.46, fall: 0.12)
    // A small bell: E, G sharp, B.
    case .ring: notes([(659.26, 0), (830.61, 0.1), (987.77, 0.2)], length: 0.49, fall: 0.12)
    case .tick: tick()
    case .stop: thud()
    }
  }

  /// Two soft sine partials for each note, the upper one an octave higher and barely there.
  private static func notes(
    _ notes: [(pitch: Double, start: Double)], length: Double, fall: Double
  ) -> [Float] {
    render(length) { time in
      notes.reduce(0) { sum, note in
        let age = time - note.start
        guard age > 0 else { return sum }
        let rise = age < 0.012 ? 0.5 - 0.5 * cos(.pi * age / 0.012) : 1
        let angle = 2 * .pi * note.pitch * age
        return sum + rise * exp(-age / fall)
          * (sin(angle) + 0.14 * exp(-age / 0.03) * sin(2 * angle))
      }
    }
  }

  /// 12 ms of filtered noise, more felt than heard. Always the same noise, so it's one sound.
  private static func tick() -> [Float] {
    var seed: UInt32 = 0x5EED
    var (low, band) = (0.0, 0.0)
    let tension = 2 * sin(.pi * 2_100 / rate)
    let sound = render(0.012) { time in
      seed = seed &* 1_664_525 &+ 1_013_904_223
      let noise = Double(seed) / Double(UInt32.max) * 2 - 1
      low += tension * band
      band += tension * (noise - low - 0.7 * band)
      let rise = min(1, time / 0.001)
      return rise * band * exp(-time / 0.0032)
    }
    // There's one for every action. It stays well below the others.
    return sound.map { $0 * 0.6 }
  }

  /// A soft landing at 80 Hz. The small overtones are what a laptop's speakers can play of it.
  private static func thud() -> [Float] {
    var angle = 0.0
    return render(0.24) { time in
      angle += 2 * .pi * (80 + 45 * exp(-time / 0.018)) / rate
      let rise = time < 0.004 ? 0.5 - 0.5 * cos(.pi * time / 0.004) : 1
      return rise * exp(-time / 0.062)
        * (sin(angle) + 0.3 * exp(-time / 0.04) * sin(2 * angle)
          + 0.16 * exp(-time / 0.025) * sin(3 * angle))
    }
  }

  /// Starts and ends in silence, so nothing clicks.
  private static func render(_ length: Double, _ value: (Double) -> Double) -> [Float] {
    let count = Int((length * rate).rounded())
    let fade = min(0.02, length * 0.25)
    let raw = (0..<count).map { index -> Double in
      let left = length - Double(index + 1) / rate
      let close = left < fade ? 0.5 - 0.5 * cos(.pi * left / fade) : 1
      return value(Double(index) / rate) * close
    }
    let loudest = raw.map(abs).max() ?? 1
    return raw.map { Float($0 / max(loudest, 1e-9)) * peak }
  }
}
