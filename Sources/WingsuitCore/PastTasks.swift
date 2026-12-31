import Foundation

/// A task from before. It's kept on this Mac and comes to mind when the user gets near it again.
public struct PastTask: Sendable, Hashable, Codable, Identifiable {
  public var id: UUID
  /// What the user asked for, in their words.
  public var request: String
  /// How it ended, in the words the user heard.
  public var answer: String
  public var app: String?
  public var at: Date
  /// What had been done when the user stopped it. Nil for one that was finished.
  public var done: [String]?

  public init(
    id: UUID = UUID(), request: String, answer: String, app: String? = nil, at: Date = Date(),
    done: [String]? = nil
  ) {
    self.done = done.map { Array($0.suffix(12)) }
    self.id = id
    self.request = String(request.prefix(Self.length))
    self.answer = String(answer.prefix(Self.length))
    self.app = app
    self.at = at
  }

  static let length = 600
}

/// Remembers tasks for as long as the user wants. Implemented in `Learning`.
///
/// Nothing of it is in a request unless it has to do with what the user is saying, so a long memory costs nothing.
public protocol TaskRemembering: Sendable {
  func keep(_ task: PastTask) async
  /// What comes to mind at these words, best first. `before` is what the user said last: "And the other one?" means nothing alone.
  func recall(_ words: String, before: String?, limit: Int) async -> [PastTask]
  /// Newest first.
  func all() async -> [PastTask]
  /// Nil forgets everything.
  func forget(_ tasks: Set<UUID>?) async
  /// Gets ready, so the first question doesn't wait.
  func warmUp() async
  /// What stood behind a tab of an app (`AppPlaces`). Forgotten together with all tasks.
  func keep(_ names: [String], behind door: String, in app: String) async
  /// The doors of an app with the names behind them. First those that have most to do with what the user has said.
  func places(in app: String, about words: String) async -> [AppPlaces.Door]
}

extension TaskRemembering {
  public func keep(_ names: [String], behind door: String, in app: String) async {}
  public func places(in app: String, about words: String) async -> [AppPlaces.Door] { [] }
}

public struct NoPastTasks: TaskRemembering {
  public init() {}
  public func keep(_ task: PastTask) async {}
  public func recall(_ words: String, before: String?, limit: Int) async -> [PastTask] { [] }
  public func all() async -> [PastTask] { [] }
  public func forget(_ tasks: Set<UUID>?) async {}
  public func warmUp() async {}
}

/// "What did we do yesterday?" asks for a time, not for a subject.
public enum PastTime {
  /// The time the words are about, when they ask for what happened in it.
  public static func asked(_ words: String, now: Date = Date(), calendar: Calendar = .current)
    -> DateInterval?
  {
    guard words.firstMatch(of: looksBack) != nil else { return nil }
    let today = calendar.startOfDay(for: now)
    func days(_ from: Int, _ count: Int) -> DateInterval? {
      guard let start = calendar.date(byAdding: .day, value: from, to: today),
        let end = calendar.date(byAdding: .day, value: count, to: start)
      else { return nil }
      return DateInterval(start: start, end: end)
    }
    if words.firstMatch(of: dayBefore) != nil { return days(-2, 1) }
    if words.firstMatch(of: yesterday) != nil { return days(-1, 1) }
    if words.firstMatch(of: thisDay) != nil { return days(0, 1) }
    guard words.firstMatch(of: lastWeek) != nil,
      let week = calendar.dateInterval(of: .weekOfYear, for: now),
      let start = calendar.date(byAdding: .weekOfYear, value: -1, to: week.start)
    else { return nil }
    return DateInterval(start: start, end: week.start)
  }

  // Regexes aren't Sendable, though these never change.
  nonisolated(unsafe) private static let looksBack =
    /\b(?:did (?:we|i|you)|have (?:we|i|you)|we (?:did|do)|haben wir|hab(?:e)? ich|hast du|wollte ich|war(?:en)? wir|was (?:i|that)|were we)\b/
    .ignoresCase()
  nonisolated(unsafe) private static let dayBefore = /\b(?:the day before yesterday|vorgestern)\b/
    .ignoresCase()
  nonisolated(unsafe) private static let yesterday = /\b(?:yesterday|gestern|last night)\b/
    .ignoresCase()
  nonisolated(unsafe) private static let thisDay = /\b(?:today|this morning|heute|heute morgen)\b/
    .ignoresCase()
  nonisolated(unsafe) private static let lastWeek =
    /\b(?:last week|letzte(?:n|r)? woche|vorige woche)\b/.ignoresCase()
}
