import Accelerate
import Foundation

/// Keeps what's said close to the microphone and leaves out people talking further away. Somebody across the
/// room arrives clearly quieter than the person at the Mac. Both are measured in the same recording, so
/// neither a voice profile nor another model is needed, and nothing has to wait for it: the sound that has
/// already come in is simply looked at again before each reading.
enum NearVoice {
  /// 20 ms.
  static let frame = 320
  /// Anything this many decibels below the near voice is somebody else, or an echo.
  static let margin: Float = 11
  /// Quiet syllables of the near voice lie between loud ones. This much around a loud one always stays.
  private static let before = 9
  static let after = 12
  /// Whoever is this much quieter than the user was a moment ago is somebody else.
  static let change: Float = 11
  /// For how long the last sentence says how loud the user is. After that anybody may be the user.
  static let memory = Duration.seconds(60)
  /// The near voice has to reach its level for this long in total, so a cough or a clap doesn't set it.
  private static let evidence = 15

  /// Decibels of each 20 ms.
  static func levels(of audio: [Float]) -> [Float] {
    guard audio.count >= frame else { return [] }
    return audio.withUnsafeBufferPointer { samples in
      stride(from: 0, to: audio.count - frame + 1, by: frame).map { start in
        var power: Float = 0
        vDSP_measqv(samples.baseAddress! + start, 1, &power, vDSP_Length(frame))
        return level(ofPower: power)
      }
    }
  }

  static func level(ofPower power: Float) -> Float { max(-100, 10 * log10(max(power, 1e-10))) }

  /// How loud the nearest voice is. Nil while too little was said.
  static func reference(_ levels: [Float]) -> Float? {
    guard levels.count >= evidence * 2 else { return nil }
    return levels.sorted(by: >)[evidence - 1]
  }

  /// The recording with everything but the near voice silenced.
  static func only(_ audio: [Float], _ levels: [Float], reference: Float) -> [Float] {
    var keeps = [Bool](repeating: false, count: levels.count)
    for (index, level) in levels.enumerated() where level > reference - margin {
      for near in max(0, index - before)...min(levels.count - 1, index + after) {
        keeps[near] = true
      }
    }
    guard keeps.contains(false) else { return audio }
    var result = audio
    for (index, isKept) in keeps.enumerated() where !isKept {
      for sample in (index * frame)..<((index + 1) * frame) { result[sample] = 0 }
    }
    return result
  }
}
