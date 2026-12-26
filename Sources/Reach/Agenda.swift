import Foundation
import WingsuitCore

/// The calendar in a sentence or two: "Tomorrow: Dentist at 09:00 and Lunch with Tom at 13:00." For questions no model has to think about.
enum Agenda {
  private static let most = 8

  static func phrase(
    _ rows: [Appointments.Row], from start: Date, to end: Date, now: Date = Date()
  ) -> String {
    let calendar = Calendar.current
    let first = calendar.startOfDay(for: start)
    var days: [Date: [String]] = [:]
    var overdue = 0
    var left = 0
    var told = 0
    for row in rows where row.kind != "timer" {
      guard let time = row.start.flatMap(PlanTime.init(written:)) else { continue }
      // A reminder from last week is still open. An event from yesterday can still be going on.
      if row.kind == "reminder", time.date < min(first, calendar.startOfDay(for: now)) {
        overdue += 1
        continue
      }
      guard time.date < end else { continue }
      guard told < most else {
        left += 1
        continue
      }
      told += 1
      let hasBegunBefore = time.date < first
      let day = max(calendar.startOfDay(for: time.date), first)
      let title = String(
        row.title.split(whereSeparator: \.isNewline).joined(separator: " ").prefix(70))
      let hour = PlanTime(time.date).written.suffix(5)
      days[day, default: []].append(
        time.hasTime && !hasBegunBefore ? title + say(" at \(hour)", " um \(hour)") : title)
    }
    var sentences = days.sorted { $0.key < $1.key }.map { day, all in
      "\(name(day, now)): \(all.formatted(.list(type: .and).locale(locale)))."
    }
    if sentences.isEmpty { sentences = [nothing(first, end, now)] }
    if left > 0 { sentences.append(say("And \(left) more.", "Und \(left) weitere.")) }
    if overdue > 0 {
      sentences.append(
        overdue == 1
          ? say("One reminder is overdue.", "Eine Erinnerung ist überfällig.")
          : say("\(overdue) reminders are overdue.", "\(overdue) Erinnerungen sind überfällig."))
    }
    return sentences.joined(separator: " ")
  }

  /// "Next is Dentist, tomorrow at 09:00."
  static func next(_ rows: [Appointments.Row], now: Date = Date()) -> String {
    let coming = rows.compactMap { row -> (title: String, start: PlanTime)? in
      guard row.kind == "event", let start = row.start.flatMap(PlanTime.init(written:)),
        start.date > now
      else { return nil }
      return (row.title, start)
    }
    guard let next = coming.min(by: { $0.start.date < $1.start.date }) else {
      return say(
        "There's nothing in your calendar for the next two months.",
        "In den nächsten zwei Monaten steht nichts im Kalender.")
    }
    let when = next.start.said(isGerman: Tongue.speaksGerman, now: now)
    return say("Next is \(next.title), \(when).", "Als Nächstes kommt \(next.title), \(when).")
  }

  private static var locale: Locale { Locale(identifier: say("en_GB", "de_DE")) }

  /// "Tomorrow", "Monday, 28 December"
  private static func name(_ day: Date, _ now: Date) -> String {
    let said = PlanTime(day, hasTime: false).said(isGerman: Tongue.speaksGerman, now: now)
    let bare = said.hasPrefix("on ") || said.hasPrefix("am ") ? String(said.dropFirst(3)) : said
    return bare.prefix(1).uppercased() + bare.dropFirst()
  }

  private static func nothing(_ first: Date, _ end: Date, _ now: Date) -> String {
    let calendar = Calendar.current
    let last = calendar.startOfDay(for: end.addingTimeInterval(-60))
    func said(_ day: Date) -> String {
      PlanTime(day, hasTime: false).said(isGerman: Tongue.speaksGerman, now: now)
    }
    if last <= first {
      let day = said(first)
      return say(
        "There's nothing in your calendar \(day).",
        "\(day.prefix(1).uppercased() + day.dropFirst()) steht nichts im Kalender.")
    }
    return say(
      "There's nothing in your calendar from \(name(first, now).lowercasedStart) to \(name(last, now).lowercasedStart).",
      "Von \(name(first, now).lowercasedStart) bis \(name(last, now).lowercasedStart) steht nichts im Kalender."
    )
  }
}

extension String {
  /// "Tomorrow" in the middle of a sentence. Names of days and months stay as they are.
  fileprivate var lowercasedStart: String {
    ["Today", "Tomorrow", "Heute", "Morgen"].contains(self) ? lowercased() : self
  }
}
