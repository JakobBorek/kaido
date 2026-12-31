import Foundation
import WingsuitCore

/// The voice that was closest to the microphone lately, as numbers. Nobody has to teach it: it learns while the app listens. It's never
/// stored, no sound can be made from it, and it's gone when the app ends.
actor NearestVoice {
  private var sum: [Float] = []
  private(set) var count = 0
  /// How loud it was.
  private var level: Float = -100

  /// Whether it's the voice that's nearest now. Somebody who speaks much louder than all before isn't known yet.
  func isKnown(at decibels: Float) -> Bool { count > 0 && level > decibels - 8 }
  /// More than this doesn't make it any surer, and somebody else may sit down at the Mac.
  private static let most = 12

  /// What's clearly louder than all before is closer: then that was the television. What's clearly quieter isn't the nearest one.
  func learn(_ print: [Float], at decibels: Float) {
    guard decibels > level - 8 else { return }
    if sum.count != print.count || decibels > level + 8 {
      (sum, count) = ([Float](repeating: 0, count: print.count), 0)
    }
    level = count == 0 ? decibels : max(level - 0.5, decibels)
    let share = count < Self.most ? 1 : Float(Self.most - 1) / Float(Self.most)
    for index in sum.indices { sum[index] = sum[index] * share + print[index] }
    count = min(count + 1, Self.most)
  }

  /// 1 is the same voice, around 0.2 another one. Nil while nothing is known.
  func likeness(_ print: [Float]) -> Float? {
    guard count > 0, sum.count == print.count else { return nil }
    let length = max(sum.reduce(0) { $0 + $1 * $1 }.squareRoot(), 1e-9)
    return OwnVoice.likeness(print, sum.map { $0 / length })
  }

  /// Below this it's somebody else. It's where 1 of 100 seconds of the same voice would be mistaken, measured with recordings of a person
  /// and with twelve computer voices: the more it knows of the near voice, and the longer the other one speaks, the surer it is. As it's
  /// only asked about sound that's much quieter as well, hardly any word of the user's gets lost by it.
  static func limit(knowing pieces: Int, seconds: Int) -> Float {
    let known: [Float] = [0.15, 0.22, 0.3, 0.33, 0.35, 0.37, 0.39, 0.4]
    return known[min(max(pieces, 1), known.count) - 1] + [0, 0, 0.06, 0.08][min(seconds, 3)]
  }
}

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
  /// 0.8 seconds. What's left of a longer one belongs to the one before it below that.
  static let shortest = 40
  /// "Oh no" from the next room, with nothing around it.
  static let alone = 20
  /// A pause this long may be a change of speaker.
  static let pause = 14

  private let own: OwnVoice
  /// What the user has taught it. Without that, only what's quieter is compared, with whoever was closest.
  private let profile: [Float]?
  private let nearest: NearestVoice
  private var likeness: [Stretch: Float] = [:]
  private var pending: [Stretch: Task<Void, Never>] = [:]

  /// `isLenient`: with music in the room every voice sounds less like itself, so only a clear stranger is left out.
  init(
    own: OwnVoice, profile: [Float]?, nearest: NearestVoice = NearestVoice(),
    followsOther: Bool = false,
    isLenient: Bool = false
  ) {
    self.own = own
    self.profile = profile
    self.nearest = nearest
    strictness = isLenient ? -0.2 : followsOther ? 0.05 : 0
  }

  /// How alike a stretch has to be to be the user. Measured with ten recordings of a person: against the mean of their voice, 2 of 1000 pieces
  /// came below 0.54 at 1.5 seconds, 0.39 at one, 0.32 at 0.8, 0.29 at 0.6 and 0.23 at half a second. Of other voices 95 of 100 stay below
  /// 0.41 from 1.5 seconds on, and two out of three below these limits at 0.6. On the lenient side, because a word of the user's that gets
  /// lost is worse than one of somebody else's that gets in.
  static func limit(for seconds: Double) -> Float {
    switch seconds {
    case 1.5...: 0.46
    case 1.1...: 0.4
    case 0.95...: 0.37
    case 0.75...: 0.31
    case 0.58...: 0.27
    case 0.5...: 0.25
    default: 0.2
    }
  }
  /// Right after somebody else, it takes more to be the user.
  private let strictness: Float

  /// Cuts what's loud enough into stretches. `isOver`: the speaker has paused, so the last one is complete.
  static func stretches(
    _ levels: [Float], above limit: Float, offset: Int, isOver: Bool, whole: Bool = false,
    pause: Int = pause
  ) -> [Stretch] {
    var runs: [(start: Int, end: Int)] = []
    for (index, level) in levels.enumerated() where level > limit {
      if let last = runs.last, index - last.end <= pause {
        runs[runs.count - 1].end = index + 1
      } else {
        runs.append((index, index + 1))
      }
    }
    if whole { return runs.map { at($0.start, $0.end, offset) } }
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
      if isComplete, run.end - start >= (start == run.start ? alone : shortest) {
        result.append(at(start, run.end, offset))
      }
    }
    return result
  }

  private static func at(_ start: Int, _ end: Int, _ offset: Int) -> Stretch {
    Stretch(start: offset + start * NearVoice.frame, end: offset + end * NearVoice.frame)
  }

  /// A second each, which is enough to compare. What's still being spoken waits until there's that much of it.
  static func pieces(of stretch: Stretch, isComplete: Bool) -> [Stretch] {
    let second = 16_000
    var result: [Stretch] = []
    var start = stretch.start
    while stretch.end - start >= second {
      let end = stretch.end - start < second * 3 / 2 && isComplete ? stretch.end : start + second
      result.append(Stretch(start: start, end: end))
      start = end
    }
    if isComplete, stretch.end - start >= (start == stretch.start ? second / 2 : second * 3 / 4) {
      result.append(Stretch(start: start, end: stretch.end))
    }
    return result
  }

  // MARK: Quieter ones

  /// Whether there's a voice to compare with, when the near one is that loud.
  func canCompare(at level: Float) async -> Bool {
    if profile != nil { true } else { await nearest.isKnown(at: level) }
  }

  private var answers = 0
  private var asked = 0
  /// Something was decided since anybody asked last.
  var hasNews: Bool { profile != nil || answers != asked }

  private var prints: [Stretch: [Float]] = [:]
  private var learned: Set<Stretch> = []
  private var lessons = 0

  /// Learns the near voice from its complete stretches, for as long as it isn't sure of it.
  func learn(from stretches: [Stretch], at level: Float, in audio: [Float], offset: Int) async {
    guard profile == nil else { return }
    for stretch in stretches where stretch.seconds >= 0.8 && learned.insert(stretch).inserted {
      let (from, to) = (stretch.start - offset, min(stretch.end - offset, audio.count))
      guard from >= 0, to - from >= 8000 else { continue }
      let piece = Array(audio[from..<to])
      // Nobody waits for this one.
      lessons += 1
      Task { [own, nearest] in
        if let print = try? await own.print(of: piece) { await nearest.learn(print, at: level) }
        self.lessons -= 1
      }
    }
  }

  /// It takes half a second to compare. Something shorter is taken with the quiet around it.
  private static func piece(of audio: [Float], _ from: Int, _ to: Int) -> [Float]? {
    let missing = 8000 - (to - from)
    guard missing > 0 else { return Array(audio[from..<to]) }
    let start = max(0, from - missing / 2)
    let end = start + 8000
    return end <= audio.count ? Array(audio[start..<end]) : nil
  }

  private func print(
    of stretch: Stretch, in audio: [Float], offset: Int,
    then use: @escaping @Sendable ([Float]) async -> Void
  ) {
    let (from, to) = (stretch.start - offset, min(stretch.end - offset, audio.count))
    guard from >= 0, to - from >= 8000 else { return }
    let piece = Array(audio[from..<to])
    pending[stretch] = Task { [own] in
      if let print = try? await own.print(of: piece) { await use(print) }
      self.done(stretch)
    }
  }

  private func done(_ stretch: Stretch) { pending[stretch] = nil }
  private func keep(_ print: [Float], of stretch: Stretch) {
    prints[stretch] = print
    answers += 1
  }

  /// Whether something that's quieter than the near voice is somebody else. Nil as long as nobody can say, and then it stays.
  /// `isFar`: it's so much quieter that it takes less to be sure.
  func isSomebodyElse(
    _ pieces: [Stretch], in audio: [Float], offset: Int, isFar: Bool = false
  ) async -> Bool? {
    asked = answers
    for piece in pieces where prints[piece] == nil && pending[piece] == nil {
      print(of: piece, in: audio, offset: offset) { await self.keep($0, of: piece) }
    }
    var (sum, count) = (Float(0), Float(0))
    for piece in pieces {
      guard let print = prints[piece] else { continue }
      if let profile {
        sum += OwnVoice.likeness(print, profile)
      } else if let likeness = await nearest.likeness(print) {
        sum += likeness
      } else {
        continue
      }
      count += 1
    }
    guard count > 0 else { return nil }
    // Six sentences are as good as it gets.
    let known = profile == nil ? await nearest.count : 8
    // Less than a second says less.
    let isShort = pieces.count == 1 && pieces[0].seconds < 0.95
    let limit =
      (isShort
        ? Self.limit(for: pieces[0].seconds) - (profile == nil ? 0.08 : 0)
        : NearestVoice.limit(knowing: known, seconds: Int(count))) + (isFar ? 0.12 : 0)
    if sum / count < limit { return true }
    // In between nobody can say.
    return sum / count > limit + 0.15 ? false : nil
  }

  /// Whether somebody who has just begun to speak is the user, after the first 0.6 seconds. Nil until that's known.
  func isUser(from start: Int, in audio: [Float], offset: Int) async -> Bool? {
    let first = Stretch(start: start, end: start + 9600)
    guard first.end - offset <= audio.count else { return nil }
    if prints[first] == nil, pending[first] == nil {
      print(of: first, in: audio, offset: offset) { await self.keep($0, of: first) }
    }
    guard let print = prints[first] else { return nil }
    if let profile { return OwnVoice.likeness(print, profile) > 0.36 }
    return await nearest.likeness(print).map { $0 > 0.33 }
  }

  // MARK: All of them, once the user has taught their voice

  /// Begins to look at the ones that are new. Returns at once.
  func look(at stretches: [Stretch], in audio: [Float], offset: Int) {
    guard let profile else { return }
    for stretch in stretches where likeness[stretch] == nil && pending[stretch] == nil {
      let (from, to) = (stretch.start - offset, min(stretch.end - offset, audio.count))
      guard from >= 0, let piece = Self.piece(of: audio, from, to) else { continue }
      pending[stretch] = Task { [own] in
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

  /// For sound that comes faster than it was spoken: as if there had been time.
  func catchUp() async {
    let deadline = MonotonicTime.now() + .seconds(2)
    while !pending.isEmpty || lessons > 0, .now() < deadline {
      try? await Task.sleep(for: .milliseconds(2))
    }
  }

  /// The stretches somebody else spoke. One that begins or ends next to the user's words may hold some of them.
  /// Its halves are looked at on their own, and until that's done the one next to the user stays.
  ///
  /// Only of the stretches there are now. While somebody goes on speaking, the last one gets longer, and what was said about the shorter one
  /// no longer counts.
  func others(among stretches: [Stretch], in audio: [Float], offset: Int) -> Set<Stretch> {
    let known = stretches.filter { likeness[$0] != nil }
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
    guard profile != nil, let last = likeness.keys.max(by: { $0.end < $1.end }),
      let value = likeness[last],
      last.seconds >= 1.5
    else { return false }
    return value < Self.limit(for: last.seconds) + strictness - 0.04
  }
}
