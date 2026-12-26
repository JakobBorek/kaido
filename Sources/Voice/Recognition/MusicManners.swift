import WingsuitCore

/// When the Mac's own sound is held at the level of a voice so that the user is heard, and when it's left alone.
///
/// Over anything louder than a voice nothing is understood: the filter takes out 23 dB of a song, and at full volume it arrives 34 dB
/// louder than the person in front of the Mac. Held down the whole time the app is open, though, nobody ever gets to hear their music
/// the way they've set it. So it's held only while the two are talking, and never against the user's wish.
struct MusicManners: Sendable {
  /// This long after the last word somebody may want to add something.
  let afterwards: Duration
  /// Whoever opens the app is about to speak. If they don't, the music needn't wait any longer than this.
  let opening: Duration
  /// Between two words, and until it's sure that it was the last one.
  let speaking: Duration
  /// What plays by then was there before. What comes later was asked for.
  let already: Duration
  private var talkedAt: MonotonicTime?
  /// Whether anybody has said anything yet since it was opened.
  private var hasBegun = false
  private var timesTurned: Int?
  /// The user has set the volume, or asked for what's playing.
  private(set) var isTheirs = false
  /// Something is asked, or a text is being dictated. Whatever plays, the user has to be heard.
  var isUsersTurn = false

  init(
    afterwards: Duration = .seconds(8), opening: Duration = .seconds(5),
    speaking: Duration = .milliseconds(2500), already: Duration = .seconds(2)
  ) {
    (self.afterwards, self.opening) = (afterwards, opening)
    (self.speaking, self.already) = (speaking, already)
  }

  /// The app begins to listen. What's playing was there before.
  mutating func opened(at time: MonotonicTime, timesTurned: Int) {
    (talkedAt, self.timesTurned, isTheirs, hasBegun) = (time, timesTurned, false, false)
  }

  /// The user has said something, or wants to.
  mutating func talked(at time: MonotonicTime) { (talkedAt, hasBegun) = (time, true) }

  /// The app has answered, and they may want to add something. After a longer task the music is back already, and an answer doesn't
  /// take it away again.
  mutating func answered(at time: MonotonicTime) { if holds(at: time) { talked(at: time) } }

  /// It has begun to play while the app was listening, most likely because the user has asked for it.
  mutating func began() { isTheirs = true }

  mutating func noticed(timesTurned: Int) {
    if let before = self.timesTurned, before != timesTurned { isTheirs = true }
    self.timesTurned = timesTurned
  }

  func holds(at now: MonotonicTime) -> Bool {
    if isUsersTurn { return true }
    guard !isTheirs, let talkedAt else { return false }
    return now - talkedAt < (hasBegun ? afterwards : opening)
  }
}
