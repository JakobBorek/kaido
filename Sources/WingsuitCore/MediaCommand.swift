/// What to do with the music player, without looking for its buttons.
public enum MediaCommand: Sendable, Hashable {
  case playPause, next, previous
  /// Seconds from the start.
  case seek(Double)
  /// Seconds on or, below zero, back.
  case skip(Double)
}
