/// What to do with the Mac's own volume, the one the keys on the keyboard change.
public enum VolumeChange: Sendable, Hashable {
  /// 0 to 100.
  case to(Int)
  /// Points up or, below zero, down.
  case by(Int)
  case muted(Bool)
}
