import Foundation

/// The words of a document or a page, all of them, also the ones nobody has scrolled to.
public struct ReadRequest: Sendable, Hashable {
  /// A path or a name. Nil reads what's in front.
  public var file: String?
  /// What somebody wants to know. Then only those places of a long text come back.
  public var about: String?
  /// Which part of a long text, counted from 1.
  public var part: Int?

  public init(file: String? = nil, about: String? = nil, part: Int? = nil) {
    (self.file, self.about, self.part) = (file, about, part)
  }
}

/// Work on files, any number of them in one step, without Finder. Nothing is overwritten or gone for good.
public struct FileJob: Sendable, Hashable {
  public enum Deed: String, Sendable, Hashable, Codable, CaseIterable {
    case list, rename, move, copy
    case newFolder = "new_folder"
    case zip, unzip, trash, undo
  }
  /// What they're counted by.
  public enum Order: String, Sendable, Hashable, Codable, CaseIterable { case name, date, size }

  public struct Pair: Sendable, Hashable {
    public var from: String
    public var to: String
    public init(from: String, to: String) { (self.from, self.to) = (from, to) }
  }

  public var deed: Deed
  /// Where: a path, or a name such as "Downloads". Nil is the folder that's open in Finder.
  public var folder: String?
  /// Names, or patterns such as "*.jpg".
  public var files: [String]
  /// The new name or the folder, with {n}, {name}, {ext}, {kind}, {year}, {month} and {day} for each file.
  public var to: String?
  /// `rename`: only this part of the name changes.
  public var find: String?
  /// When every file gets a name of its own.
  public var pairs: [Pair]
  public var order: Order

  public init(
    _ deed: Deed, folder: String? = nil, files: [String] = [], to: String? = nil,
    find: String? = nil, pairs: [Pair] = [], order: Order = .name
  ) {
    (self.deed, self.folder, self.files, self.to) = (deed, folder, files, to)
    (self.find, self.pairs, self.order) = (find, pairs, order)
  }
}

/// A day or a time of a day, where the user is: "2026-12-27" or "2026-12-27T15:00".
public struct PlanTime: Sendable, Hashable {
  public var date: Date
  public var hasTime: Bool
  /// "To 4 pm", without a day: whatever is moved stays on its own. Written as "16:00".
  public var isOnlyTime = false

  public init(_ date: Date, hasTime: Bool = true) { (self.date, self.hasTime) = (date, hasTime) }

  public init?(written text: String) {
    let text = text.trimmingCharacters(in: .whitespaces).replacing(" ", with: "T")
    if let match = text.wholeMatch(of: /(\d{1,2}):(\d{2})(?::\d{2})?/), let hour = Int(match.1),
      let minute = Int(match.2),
      let date = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date())
    {
      self.init(date)
      isOnlyTime = true
      return
    }
    guard
      let match = text.wholeMatch(
        of:
          /(\d{4})-(\d{1,2})-(\d{1,2})(?:T(\d{1,2}):(\d{2})(?::\d{2}(?:\.\d+)?)?)?(?:Z|[+-]\d{2}:?\d{2})?/
      )
    else { return nil }
    var parts = DateComponents()
    (parts.year, parts.month, parts.day) = (Int(match.1), Int(match.2), Int(match.3))
    (parts.hour, parts.minute) = (match.4.flatMap { Int($0) }, match.5.flatMap { Int($0) })
    let calendar = Calendar.current
    guard let date = calendar.date(from: parts),
      // The 31st of February would become a day in March.
      calendar.component(.day, from: date) == parts.day,
      calendar.component(.month, from: date) == parts.month
    else { return nil }
    self.init(date, hasTime: match.4 != nil)
  }

  public var written: String {
    let parts = Calendar.current.dateComponents(
      [.year, .month, .day, .hour, .minute], from: date)
    func two(_ number: Int?) -> String { String(format: "%02d", number ?? 0) }
    if isOnlyTime { return "\(two(parts.hour)):\(two(parts.minute))" }
    let day = "\(parts.year ?? 0)-\(two(parts.month))-\(two(parts.day))"
    return hasTime ? "\(day)T\(two(parts.hour)):\(two(parts.minute))" : day
  }

  /// "tomorrow at 15:00", "Tuesday, 5 January at 09:00": what somebody can check with one look.
  public func said(isGerman: Bool = false, now: Date = Date()) -> String {
    let calendar = Calendar.current
    let locale = Locale(identifier: isGerman ? "de_DE" : "en_GB")
    let days = calendar.dateComponents(
      [.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)
    ).day
    let day: String
    switch days {
    case 0: day = isGerman ? "heute" : "today"
    case 1: day = isGerman ? "morgen" : "tomorrow"
    default:
      var style = Date.FormatStyle(locale: locale).weekday(.wide).day().month(.wide)
      if calendar.component(.year, from: date) != calendar.component(.year, from: now) {
        style = style.year()
      }
      day = (isGerman ? "am " : "on ") + date.formatted(style)
    }
    guard hasTime else { return day }
    let time = date.formatted(
      Date.FormatStyle(locale: locale).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    return day + (isGerman ? " um \(time)" : " at \(time)")
  }
}

/// Something in the calendar, a reminder or a timer.
public struct PlanRequest: Sendable, Hashable {
  public enum Deed: String, Sendable, Hashable, Codable, CaseIterable {
    case show
    case addEvent = "add_event"
    case addReminder = "add_reminder"
    case timer, change, remove
  }
  public enum Repeat: String, Sendable, Hashable, Codable, CaseIterable {
    case daily, weekdays, weekly, monthly, yearly
  }

  public var deed: Deed
  public var title: String?
  public var start: PlanTime?
  public var end: PlanTime?
  /// How long: a timer, or an event without an end.
  public var minutes: Double?
  public var place: String?
  public var notes: String?
  /// The calendar or the list of reminders it belongs to.
  public var list: String?
  public var repeats: Repeat?
  /// `change` and `remove`: which one, as `show` has named it.
  public var id: String?
  /// `change`: a reminder that's done.
  public var isDone: Bool?
  /// `show`: only what comes next is the answer. "When is my next appointment?"
  public var isOnlyNext = false

  public init(
    _ deed: Deed, title: String? = nil, start: PlanTime? = nil, end: PlanTime? = nil,
    minutes: Double? = nil, place: String? = nil, notes: String? = nil, list: String? = nil,
    repeats: Repeat? = nil, id: String? = nil, isDone: Bool? = nil
  ) {
    (self.deed, self.title, self.start, self.end) = (deed, title, start, end)
    (self.minutes, self.place, self.notes, self.list) = (minutes, place, notes, list)
    (self.repeats, self.id, self.isDone) = (repeats, id, isDone)
  }
}

/// A timer that's running. It rings here, and on the phone when that's connected.
public struct Countdown: Sendable, Hashable, Codable, Identifiable {
  public var id: UUID
  /// "Pasta". Nil when nobody has said what it's for.
  public var title: String?
  public var startedAt: Date
  public var endsAt: Date
  /// Asked for in German, so it rings in German.
  public var isGerman: Bool?

  public init(
    id: UUID = UUID(), title: String? = nil, startedAt: Date = Date(), endsAt: Date,
    isGerman: Bool? = nil
  ) {
    (self.id, self.title, self.startedAt, self.endsAt) = (id, title, startedAt, endsAt)
    self.isGerman = isGerman
  }

  /// "9:41", "1:02:05"
  public func left(at now: Date = Date()) -> String {
    let seconds = max(0, Int(endsAt.timeIntervalSince(now).rounded(.up)))
    let (hours, minutes, rest) = (seconds / 3600, seconds / 60 % 60, seconds % 60)
    return hours > 0
      ? String(format: "%d:%02d:%02d", hours, minutes, rest)
      : String(format: "%d:%02d", minutes, rest)
  }
}

/// Keeps timers, also over a restart.
public protocol CountdownKeeping: Sendable {
  func add(_ countdown: Countdown) async
  func remove(_ id: UUID) async
  /// The one that ends first is first.
  func all() async -> [Countdown]
  /// Everything that's running, whenever that changes.
  func changes() -> AsyncStream<[Countdown]>
}

/// For tests, and wherever nothing should ring.
public struct NoCountdowns: CountdownKeeping {
  public init() {}
  public func add(_ countdown: Countdown) async {}
  public func remove(_ id: UUID) async {}
  public func all() async -> [Countdown] { [] }
  public func changes() -> AsyncStream<[Countdown]> { AsyncStream { $0.finish() } }
}
