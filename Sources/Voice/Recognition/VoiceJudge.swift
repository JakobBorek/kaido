import Foundation
import WingsuitCore

/// Decides for each stretch of a recording whether the user is speaking. It works alongside speech recognition
/// and nobody waits for it: until there's an answer, a stretch counts as the user's.
actor VoiceJudge {
  /// A stretch of speech in samples since the start of the recording.
  struct Stretch: Hashable, Sendable {
    var start: Int
    var end: Int
    var seconds: Double { Double(end - start) / AudioChunk.sampleRate }
  }

  /// 1.6 seconds. Shorter ones say less, longer ones may hold two people.
  static let length = 80
  /// 0.8 seconds. Below that everybody sounds alike.
  static let shortest = 40
  /// A pause this long may be a change of speaker.
  private static let pause = 14

  private let own: OwnVoice
  private let profile: [Float]
  private var likeness: [Stretch: Float] = [:]
  private var pending: [Stretch: Task<Void, Never>] = [:]

  /// `isLenient`: with music in the room every voice sounds less like itself, so only a clear stranger is left out.
  init(own: OwnVoice, profile: [Float], followsOther: Bool = false, isLenient: Bool = false) {
    self.own = own
    self.profile = profile
    strictness = isLenient ? -0.2 : followsOther ? 0.15 : 0
  }

  /// How alike a stretch has to be to be the user. Measured with twelve computer voices: the same one never fell
  /// below 0.47 at 0.8 seconds and 0.67 at 1.6, others lie around 0.35. Two people at once land in between.
  /// On the lenient side, because a word of the user's that gets lost is worse than one of somebody
  /// else's that gets in.
  static func limit(for seconds: Double) -> Float {
    seconds >= 1.5 ? 0.44 : seconds >= 1.1 ? 0.4 : 0.32
  }
  /// Right after somebody else, it takes more to be the user.
  private let strictness: Float

  /// Cuts what's loud enough into stretches. `isOver`: the speaker has paused, so the last one is complete.
  static func stretches(
    _ levels: [Float], above limit: Float, offset: Int, isOver: Bool
  ) -> [Stretch] {
    var runs: [(start: Int, end: Int)] = []
    for (index, level) in levels.enumerated() where level > limit {
      if let last = runs.last, index - last.end <= pause {
        runs[runs.count - 1].end = index + 1
      } else {
        runs.append((index, index + 1))
      }
    }
    var result: [Stretch] = []
    for (number, run) in runs.enumerated() {
      let isComplete = isOver || number < runs.count - 1
      var start = run.start
      while run.end - start >= length {
        // What would be left alone is too short to tell: it goes with this one.
        let end = run.end - start - length < shortest && isComplete ? run.end : start + length
        result.append(at(start, end, offset))
        start = end
      }
      if isComplete, run.end - start >= shortest { result.append(at(start, run.end, offset)) }
    }
    return result
  }

  private static func at(_ start: Int, _ end: Int, _ offset: Int) -> Stretch {
    Stretch(start: offset + start * NearVoice.frame, end: offset + end * NearVoice.frame)
  }

  /// Begins to look at the ones that are new. Returns at once.
  func look(at stretches: [Stretch], in audio: [Float], offset: Int) {
    for stretch in stretches where likeness[stretch] == nil && pending[stretch] == nil {
      let (from, to) = (stretch.start - offset, min(stretch.end - offset, audio.count))
      guard from >= 0, to - from >= 8000 else { continue }
      let piece = Array(audio[from..<to])
      pending[stretch] = Task { [own, profile] in
        let print = try? await own.print(of: piece)
        self.note(stretch, print.map { OwnVoice.likeness($0, profile) } ?? 1)
      }
    }
  }

  private func note(_ stretch: Stretch, _ value: Float) {
    likeness[stretch] = value
    pending[stretch] = nil
  }

  /// Waits for what's still being looked at, but never long.
  func finish(within limit: Duration) async {
    let deadline = MonotonicTime.now() + limit
    while !pending.isEmpty, .now() < deadline { try? await Task.sleep(for: .milliseconds(5)) }
  }

  /// The stretches somebody else spoke. One that begins or ends next to the user's words may hold some of them.
  /// Its halves are looked at on their own, and until that's done the one next to the user stays.
  func others(in audio: [Float], offset: Int) -> Set<Stretch> {
    let known = likeness.keys.filter { $0.seconds >= 1.5 || !isHalf($0) }.sorted {
      $0.start < $1.start
    }
    var result: Set<Stretch> = []
    for stretch in known where isOther(stretch) {
      let touchesUser = known.contains { other in
        other != stretch && !isOther(other)
          && (abs(other.end - stretch.start) < 4000 || abs(other.start - stretch.end) < 4000)
      }
      guard touchesUser, stretch.seconds >= 1.5 else {
        result.insert(stretch)
        continue
      }
      let middle = (stretch.start + stretch.end) / 2
      let halves = [
        Stretch(start: stretch.start, end: middle), Stretch(start: middle, end: stretch.end),
      ]
      halfKeys.formUnion(halves)
      look(at: halves, in: audio, offset: offset)
      for half in halves where likeness[half] != nil && isOther(half) { result.insert(half) }
    }
    return result
  }

  private var halfKeys: Set<Stretch> = []
  private func isHalf(_ stretch: Stretch) -> Bool { halfKeys.contains(stretch) }
  private func isOther(_ stretch: Stretch) -> Bool {
    likeness[stretch].map { $0 < Self.limit(for: stretch.seconds) + strictness } ?? false
  }

  /// Somebody else is speaking right now, and has been for a while.
  var isOtherSpeaking: Bool {
    guard let last = likeness.keys.max(by: { $0.end < $1.end }), let value = likeness[last],
      last.seconds >= 1.5
    else { return false }
    return value < Self.limit(for: last.seconds) + strictness - 0.04
  }
}
