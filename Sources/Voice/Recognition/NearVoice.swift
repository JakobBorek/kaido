import Accelerate
import Foundation

/// How loud somebody is, and what beside them is clearly quieter. That can be their own voice: people begin softly, let the end of a
/// sentence drop, and speak lower when they lean back. So being quieter alone removes nothing any more (D-191). It only says where to
/// look closer: `VoiceJudge` compares the voice, and what can't be told apart stays.
enum NearVoice {
  /// 20 ms.
  static let frame = 320
  /// Anything this many decibels below the near voice may be somebody else, or an echo.
  static let margin: Float = 11
  /// This much quieter, for longer than a word, is somebody else also when nobody can compare the voices. In the recordings of a person no
  /// word lay that far below the loudest ones of its sentence, only breath and the room.
  static let far: Float = 16
  /// Quiet syllables of the near voice lie between loud ones. This much around a loud one always belongs to it.
  private static let before = 9
  static let after = 12
  /// For how long the last sentence says how loud the user is.
  static let memory = Duration.seconds(60)
  /// The near voice has to reach its level for this long in total, so a cough or a clap doesn't set it.
  private static let evidence = 15
  /// Sound this far above the hum of the room is something.
  private static let something: Float = 9
  /// A pause this long ends a stretch.
  private static let pause = 14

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

  /// How loud a single word is. "Stop" is hardly loud for 0.3 seconds in total, so measured like a sentence it was 18 decibels quieter than the sentence
  /// before, and somebody across the room. Nil when it's more than a word.
  static func ofOneWord(_ levels: [Float]) -> Float? {
    let sorted = levels.sorted(by: >)
    guard sorted.count >= 5, sorted.count(where: { $0 > sorted[2] - 14 }) < 32 else { return nil }
    return sorted[4]
  }

  /// The hum of the room.
  static func hum(_ levels: [Float]) -> Float {
    levels.isEmpty ? -100 : levels.sorted()[levels.count / 10]
  }

  /// Something that's clearly quieter than the near voice and not right beside its syllables.
  struct Quieter: Equatable {
    /// In frames.
    var start: Int
    var end: Int
    var level: Float
    /// Without a gap to the near voice.
    var isBeside: Bool
    /// It's going on at this moment.
    var isLast: Bool
    var seconds: Double { Double((end - start) * frame) / 16_000 }
  }

  /// Loud moments, together with those close to them. One that stands alone and is over at once was a key or a door, not a syllable.
  private static func syllables(_ levels: [Float], above limit: Float) -> [[Int]] {
    var groups: [[Int]] = []
    for index in levels.indices where levels[index] > limit {
      if let last = groups.last?.last, index - last <= before + after {
        groups[groups.count - 1].append(index)
      } else {
        groups.append([index])
      }
    }
    return groups.filter { $0.count >= 5 }
  }

  static func quieter(_ levels: [Float], reference: Float) -> [Quieter] {
    var isNear = [Bool](repeating: false, count: levels.count)
    for syllables in syllables(levels, above: reference - margin) {
      for index in syllables {
        for near in max(0, index - before)...min(levels.count - 1, index + after) {
          isNear[near] = true
        }
      }
    }
    guard isNear.contains(false) else { return [] }
    let least = max(hum(levels) + something, -62)
    var runs: [(start: Int, end: Int)] = []
    for index in levels.indices where !isNear[index] && levels[index] > least {
      if let last = runs.last, index - last.end <= pause, !isNear[last.end..<index].contains(true) {
        runs[runs.count - 1].end = index + 1
      } else {
        runs.append((index, index + 1))
      }
    }
    // A click or a breath is nobody.
    return runs.filter { $0.end - $0.start >= 6 }.map { run in
      let loud = levels[run.start..<run.end].sorted(by: >)
      return Quieter(
        start: run.start, end: run.end, level: loud[loud.count / 5],
        isBeside: isNear[max(0, run.start - 4)...min(levels.count - 1, run.end + 3)].contains(true),
        isLast: run.end + pause >= levels.count)
    }
  }

  /// Where somebody began to speak, in samples from the start of `sound`, whose end was loud enough to notice: the end of the last real
  /// quiet before it, and never less than `lead` before the end.
  static func beginning(of sound: [Float], lead: Int) -> Int {
    let levels = levels(of: sound)
    let latest = max(0, sound.count - lead)
    guard levels.count > pause else { return latest }
    let least = hum(levels) + 4
    var quiet = 0
    for index in levels.indices.reversed() {
      quiet = levels[index] < least ? quiet + 1 : 0
      // A third of a second of nothing. A little of it stays, because the first sound of a word is often hardly there.
      if quiet > pause { return min(latest, (index + pause - 5) * frame) }
    }
    return 0
  }
}

extension Array {
  /// What there is of it.
  subscript(clamped range: Range<Int>) -> ArraySlice<Element> {
    self[range.clamped(to: startIndex..<endIndex)]
  }
}
