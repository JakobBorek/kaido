import Synchronization
import WingsuitCore

/// What was done last without the screen, so "undo that" needs nobody who thinks about it.
final class Takeback: Sendable {
  private let last = Mutex<(opposite: DirectMove, at: MonotonicTime)?>(nil)

  func note(_ move: DirectMove, at time: MonotonicTime) {
    // Looking something up changes nothing, so what came before can still be meant.
    guard !move.onlyLooks else { return }
    last.withLock { $0 = move.opposite.map { ($0, time) } }
  }

  /// Something was typed or clicked since. Now "undo" is about that, and the app in front knows how.
  func forget() { last.withLock { $0 = nil } }

  /// What takes the last step back. Whoever has gone on typing since means their own last word, unless they're looking at the files.
  /// After ten minutes nobody means it any more.
  func move(for text: String, at now: MonotonicTime, idle: Duration, app: String?) -> DirectMove? {
    guard Wording.takesBack(text) else { return nil }
    return last.withLock { last in
      guard let known = last, now - known.at < .seconds(600) else { return nil }
      var isMeant = now - known.at < .seconds(60) || idle >= now - known.at
      if case .files = known.opposite {
        let words = text.lowercased()
        isMeant =
          isMeant || app == "com.apple.finder" || words.contains("file") || words.contains("datei")
      }
      return isMeant ? known.opposite : nil
    }
  }
}

extension DirectMove {
  fileprivate var onlyLooks: Bool {
    switch self {
    case .read, .search, .look: true
    case .files(let job): job.deed == .list
    case .plan(let request): request.deed == .show
    default: false
    }
  }

  fileprivate var opposite: DirectMove? {
    switch self {
    case .files(let job): return job.deed == .undo ? nil : .files(FileJob(.undo))
    case .plan(let request):
      switch request.deed {
      case .timer: return .plan(PlanRequest(.remove, title: request.title ?? "timer"))
      // There may be a second one with this name, so it's the one at this time.
      case .addEvent, .addReminder:
        return request.title.map { .plan(PlanRequest(.remove, title: $0, start: request.start)) }
      default: return nil
      }
    case .change(let change, to: let value, let app):
      let other = ["on": "off", "off": "on", "toggle": "toggle"]
      return value.flatMap { other[$0] }.map { .change(change, to: $0, app: app) }
    default: return nil
    }
  }
}
