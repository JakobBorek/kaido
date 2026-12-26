import EventKit
import WingsuitCore

/// The user's calendar, reminders and timers, without opening an app. macOS asks the user once for the calendar and once for the reminders.
actor Appointments {
  struct Row: Codable, Hashable {
    var id: String
    var kind: String
    var title: String
    var start: String?
    var end: String?
    var place: String?
    var list: String?
    var notes: String?
  }

  private enum Entry: Hashable {
    case event(String, Date)
    case reminder(String)
    case timer(UUID)
  }

  private let store = EKEventStore()
  private let countdowns: any CountdownKeeping
  /// Short names for what has been shown. Nobody wants to repeat forty letters.
  private var shown: [String: Entry] = [:]

  init(countdowns: any CountdownKeeping) { self.countdowns = countdowns }

  func run(_ request: PlanRequest) async throws -> (said: String, rows: [Row], answer: String?) {
    switch request.deed {
    case .show: return try await show(request)
    case .timer: return (try await timer(request), [], nil)
    case .addEvent: return (try await addEvent(request), [], nil)
    case .addReminder: return (try await addReminder(request), [], nil)
    case .change: return (try await change(request), [], nil)
    case .remove: return (try await remove(request), [], nil)
    }
  }

  // MARK: The two doors

  private static func closed(_ what: String, _ page: String) -> DirectMoveError {
    .needsPermission(
      task:
        "macOS doesn't let \(AppIdentity.name) see your \(what) yet. Switch it on in System Settings, Privacy & Security, \(page)."
    )
  }

  private func openCalendar() async throws {
    guard (try? await store.requestFullAccessToEvents()) == true else {
      throw Self.closed("calendar", "Calendars")
    }
  }

  private func openReminders() async throws {
    guard (try? await store.requestFullAccessToReminders()) == true else {
      throw Self.closed("reminders", "Reminders")
    }
  }

  private func list(_ name: String?, for type: EKEntityType) throws -> EKCalendar {
    let all = store.calendars(for: type).filter(\.allowsContentModifications)
    guard let name, !name.isEmpty else {
      guard
        let usual = type == .event
          ? store.defaultCalendarForNewEvents : store.defaultCalendarForNewReminders()
      else {
        throw DirectMoveError.failed(
          type == .event ? "There's no calendar to write to." : "There's no list of reminders.")
      }
      return usual
    }
    guard let match = Names.best(name, among: all, name: \.title, atLeast: 0.5) else {
      throw DirectMoveError.notFound(name, near: all.map(\.title))
    }
    return match
  }

  // MARK: Looking

  private func name(_ entry: Entry) -> String {
    if let known = shown.first(where: { $0.value == entry })?.key { return known }
    let letter =
      switch entry {
      case .event: "e"
      case .reminder: "r"
      case .timer: "t"
      }
    let name = "\(letter)\(shown.count + 1)"
    shown[name] = entry
    return name
  }

  private func show(_ request: PlanRequest) async throws -> (String, [Row], String?) {
    let calendar = Calendar.current
    let start = request.start?.date ?? Date()
    let end: Date
    if let last = request.end {
      end = last.hasTime ? last.date : calendar.date(byAdding: .day, value: 1, to: last.date)!
    } else if request.start != nil {
      end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: start))!
    } else {
      end = calendar.date(byAdding: .day, value: 7, to: calendar.startOfDay(for: start))!
    }
    var rows: [Row] = []
    var refusal: (any Error)?
    do {
      try await openCalendar()
      let found = store.events(
        matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
      for event in found.sorted(by: { $0.startDate < $1.startDate }) where fits(event, request) {
        rows.append(row(event))
      }
    } catch { refusal = error }
    do {
      try await openReminders()
      for reminder in await reminders(until: end) where fits(reminder, request) {
        rows.append(row(reminder))
      }
    } catch { refusal = refusal ?? error }
    for one in await countdowns.all() {
      rows.append(
        Row(
          id: name(.timer(one.id)), kind: "timer", title: one.title ?? "Timer",
          end: PlanTime(one.endsAt).written, notes: "\(one.left()) left"))
    }
    if rows.isEmpty, let refusal { throw refusal }
    let days =
      "from \(PlanTime(start, hasTime: false).written) to \(PlanTime(end.addingTimeInterval(-60), hasTime: false).written)"
    return (
      rows.isEmpty
        ? "There's nothing \(days)."
        : "\(rows.count) \(rows.count == 1 ? "entry" : "entries") \(days)."
          + (rows.count > 100 ? " These are the first 100." : ""), Array(rows.prefix(100)),
      request.isOnlyNext ? Agenda.next(rows) : Agenda.phrase(rows, from: start, to: end)
    )
  }

  private func fits(_ item: EKCalendarItem, _ request: PlanRequest) -> Bool {
    guard let title = request.title, !title.isEmpty else { return true }
    return Names.fit(title, item.title ?? "") >= 0.4
  }

  private func reminders(until end: Date?) async -> [EKReminder] {
    let wanted = store.predicateForIncompleteReminders(
      withDueDateStarting: nil, ending: end, calendars: nil)
    return await withCheckedContinuation { continuation in
      store.fetchReminders(matching: wanted) { found in
        nonisolated(unsafe) let all = found ?? []
        continuation.resume(returning: all)
      }
    }
  }

  private func row(_ event: EKEvent) -> Row {
    Row(
      id: name(.event(event.eventIdentifier ?? "", event.startDate)), kind: "event",
      title: event.title ?? "", start: PlanTime(event.startDate, hasTime: !event.isAllDay).written,
      end: PlanTime(
        // A whole day ends at midnight. Nobody would say that it's still on the next day.
        event.isAllDay ? event.endDate.addingTimeInterval(-60) : event.endDate,
        hasTime: !event.isAllDay
      ).written, place: event.location.flatMap { $0.isEmpty ? nil : String($0.prefix(120)) },
      list: event.calendar?.title,
      notes: event.notes.flatMap { $0.isEmpty ? nil : String($0.prefix(200)) })
  }

  private func row(_ reminder: EKReminder) -> Row {
    let due = reminder.dueDateComponents.flatMap(Calendar.current.date(from:))
    return Row(
      id: name(.reminder(reminder.calendarItemIdentifier)), kind: "reminder",
      title: reminder.title ?? "",
      start: due.map { PlanTime($0, hasTime: reminder.dueDateComponents?.hour != nil).written },
      list: reminder.calendar?.title,
      notes: reminder.notes.flatMap { $0.isEmpty ? nil : String($0.prefix(200)) })
  }

  // MARK: Adding

  private func timer(_ request: PlanRequest) async throws -> String {
    let end =
      request.minutes.map { Date(timeIntervalSinceNow: $0 * 60) } ?? request.start?.date
      ?? request.end?.date
    guard let end, end > Date() else {
      throw DirectMoveError.failed("Say how long the timer should run.")
    }
    guard end.timeIntervalSinceNow <= 7 * 86_400 else {
      throw DirectMoveError.failed("That's more than a week. A reminder fits better.")
    }
    let one = Countdown(title: request.title, endsAt: end, isGerman: Tongue.speaksGerman)
    await countdowns.add(one)
    let left = Self.duration(end.timeIntervalSinceNow)
    // Nothing rings while it's asleep, and nobody should learn that in the morning.
    let isLong = end.timeIntervalSinceNow > 3 * 3600
    return say(
      "\(request.title.map { "“\($0)”" } ?? "The timer") rings in \(left), \(when(PlanTime(end)))."
        + (isLong ? " The Mac has to be awake then, otherwise it rings when it wakes up." : ""),
      "\(request.title.map { "„\($0)“" } ?? "Der Timer") klingelt in \(left), \(when(PlanTime(end)))."
        + (isLong
          ? " Der Mac muss dann wach sein, sonst klingelt es erst, wenn er aufwacht." : "")
    )
  }

  /// "10 minutes", "1 hour 30 minutes", "45 seconds"
  static func duration(_ seconds: TimeInterval) -> String {
    let all = Int(seconds.rounded())
    let units = [
      (all / 3600, "hour", "Stunde"), (all / 60 % 60, "minute", "Minute"),
      (all % 60, "second", "Sekunde"),
    ]
    let parts = units.filter { $0.0 > 0 }.prefix(2).map { number, english, german in
      "\(number) " + say(english + (number == 1 ? "" : "s"), german + (number == 1 ? "" : "n"))
    }
    return parts.isEmpty ? say("a moment", "einem Moment") : parts.joined(separator: " ")
  }

  private func addEvent(_ request: PlanRequest) async throws -> String {
    guard let title = request.title, let start = request.start else {
      throw DirectMoveError.failed("An event needs a title and a start.")
    }
    try await openCalendar()
    let event = EKEvent(eventStore: store)
    event.title = title
    event.calendar = try list(request.list, for: .event)
    set(start, request.end, request.minutes, of: event)
    (event.location, event.notes) = (request.place, request.notes)
    if let rule = Self.rule(request.repeats) { event.recurrenceRules = [rule] }
    // Before it's saved: afterwards it would find itself.
    let others = overlapping(event)
    do { try store.save(event, span: .futureEvents) } catch {
      throw DirectMoveError.failed("The calendar didn't take it.")
    }
    let often = Self.often(request.repeats)
    let same = others.prefix(2)
    return say(
      "“\(title)” is in your calendar \(when(start))\(often)."
        + (same.isEmpty
          ? ""
          : " At that time there's also \(same.map { "“\($0)”" }.joined(separator: " and "))."),
      "„\(title)“ steht im Kalender, \(when(start))\(often)."
        + (same.isEmpty
          ? "" : " Da ist auch schon \(same.map { "„\($0)“" }.joined(separator: " und ")).")
    )
  }

  private func set(_ start: PlanTime, _ end: PlanTime?, _ minutes: Double?, of event: EKEvent) {
    event.startDate = start.date
    event.isAllDay = !start.hasTime
    if let end, end.date >= start.date {
      event.endDate = end.date
    } else {
      event.endDate = start.date.addingTimeInterval((minutes ?? (start.hasTime ? 60 : 0)) * 60)
    }
  }

  private func overlapping(_ event: EKEvent) -> [String] {
    guard !event.isAllDay else { return [] }
    return store.events(
      matching: store.predicateForEvents(
        withStart: event.startDate, end: event.endDate, calendars: nil)
    ).filter { !$0.isAllDay && $0.endDate > event.startDate && $0.startDate < event.endDate }
      .compactMap(\.title)
  }

  /// "Tomorrow at 15:00", in the language they've asked in.
  private func when(_ time: PlanTime) -> String { time.said(isGerman: Tongue.speaksGerman) }

  private static func often(_ repeats: PlanRequest.Repeat?) -> String {
    switch repeats {
    case nil: ""
    case .daily: say(", daily", " und dann täglich")
    case .weekdays: say(", every weekday", " und dann an jedem Werktag")
    case .weekly: say(", weekly", " und dann jede Woche")
    case .monthly: say(", monthly", " und dann jeden Monat")
    case .yearly: say(", yearly", " und dann jedes Jahr")
    }
  }

  private static func rule(_ repeats: PlanRequest.Repeat?) -> EKRecurrenceRule? {
    switch repeats {
    case nil: nil
    case .daily: EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: nil)
    case .weekly: EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, end: nil)
    case .monthly: EKRecurrenceRule(recurrenceWith: .monthly, interval: 1, end: nil)
    case .yearly: EKRecurrenceRule(recurrenceWith: .yearly, interval: 1, end: nil)
    case .weekdays:
      EKRecurrenceRule(
        recurrenceWith: .weekly, interval: 1,
        daysOfTheWeek: [.monday, .tuesday, .wednesday, .thursday, .friday].map {
          EKRecurrenceDayOfWeek($0)
        }, daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil,
        setPositions: nil, end: nil)
    }
  }

  private func addReminder(_ request: PlanRequest) async throws -> String {
    guard let title = request.title else {
      throw DirectMoveError.failed("What should you be reminded of?")
    }
    try await openReminders()
    let reminder = EKReminder(eventStore: store)
    reminder.title = title
    reminder.calendar = try list(request.list, for: .reminder)
    reminder.notes = request.notes
    let due = request.start ?? request.minutes.map { PlanTime(Date(timeIntervalSinceNow: $0 * 60)) }
    if let due { remind(at: due, reminder) }
    if let rule = Self.rule(request.repeats) { reminder.recurrenceRules = [rule] }
    do { try store.save(reminder, commit: true) } catch {
      throw DirectMoveError.failed("Reminders didn't take it.")
    }
    guard let due else {
      return say(
        "“\(title)” is on your list “\(reminder.calendar.title)”.",
        "„\(title)“ steht auf deiner Liste „\(reminder.calendar.title)“.")
    }
    return say(
      "You'll be reminded \(when(due))\(Self.often(request.repeats)): “\(title)”.",
      "Ich erinnere dich \(when(due))\(Self.often(request.repeats)): „\(title)“.")
  }

  private func remind(at due: PlanTime, _ reminder: EKReminder) {
    reminder.dueDateComponents = Calendar.current.dateComponents(
      due.hasTime ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day], from: due.date)
    reminder.alarms?.forEach(reminder.removeAlarm)
    // Without an alarm it's only on the list.
    if due.hasTime { reminder.addAlarm(EKAlarm(absoluteDate: due.date)) }
  }

  // MARK: Changing

  private enum Found {
    case event(EKEvent), reminder(EKReminder), timer(Countdown)

    var title: String {
      switch self {
      case .event(let event): event.title ?? ""
      case .reminder(let reminder): reminder.title ?? ""
      case .timer(let timer): timer.title ?? "Timer"
      }
    }
  }

  /// By the short name it was shown with, else by what it's called: the timer first, then what comes next.
  private func find(_ request: PlanRequest) async throws -> Found {
    let timers = await countdowns.all()
    if let id = request.id, let entry = shown[id] {
      switch entry {
      case .timer(let id):
        if let timer = timers.first(where: { $0.id == id }) { return .timer(timer) }
      case .reminder(let id):
        try await openReminders()
        if let one = store.calendarItem(withIdentifier: id) as? EKReminder { return .reminder(one) }
      case .event(let id, let date):
        try await openCalendar()
        // One of a series is found by its day.
        let near = store.events(
          matching: store.predicateForEvents(
            withStart: date.addingTimeInterval(-60), end: date.addingTimeInterval(86_400),
            calendars: nil))
        if let one = near.first(where: { $0.eventIdentifier == id && $0.startDate == date })
          ?? store.event(withIdentifier: id)
        {
          return .event(one)
        }
      }
      throw DirectMoveError.failed("That isn't there any more.")
    }
    guard let title = request.title ?? request.id else {
      throw DirectMoveError.failed("Use show first, and then the id of the one that's meant.")
    }
    let words = Names.words(title)
    let names = words.filter { !["timer", "countdown", "wecker", "alarm", "the"].contains($0) }
    let isTimer = names.count < words.count
    if let timer = Names.best(title, among: timers, name: { $0.title ?? "Timer" })
      ?? (isTimer
        ? names.isEmpty
          ? timers.first
          : Names.best(names.joined(separator: " "), among: timers, name: { $0.title ?? "" }) : nil)
    {
      return .timer(timer)
    }
    if isTimer {
      // "The pasta timer" isn't the one for the tea.
      throw timers.isEmpty
        ? DirectMoveError.failed("No timer is running.")
        : .notFound(title, near: timers.map { $0.title ?? "Timer" })
    }
    var found: [(Found, Double)] = []
    if (try? await openCalendar()) != nil {
      let end = Date(timeIntervalSinceNow: 366 * 86_400)
      let events = store.events(
        matching: store.predicateForEvents(withStart: Date(), end: end, calendars: nil)
      ).sorted { $0.startDate < $1.startDate }
      for event in events where isMeant(event.startDate, request) {
        let fit = Names.fit(title, event.title ?? "")
        if fit >= 0.6, !found.contains(where: { $0.1 >= fit }) {
          found.append((.event(event), fit))
        }
      }
    }
    if (try? await openReminders()) != nil {
      for reminder in await reminders(until: nil)
      where isMeant(reminder.dueDateComponents.flatMap(Calendar.current.date(from:)), request) {
        let fit = Names.fit(title, reminder.title ?? "")
        if fit >= 0.6, !found.contains(where: { $0.1 >= fit }) {
          found.append((.reminder(reminder), fit))
        }
      }
    }
    guard let best = found.max(by: { $0.1 < $1.1 }) else {
      throw DirectMoveError.notFound(title, near: [])
    }
    return best.0
  }

  /// "Cancel the dentist on Friday" isn't about the one on Monday. For a change the start is the new one.
  private func isMeant(_ date: Date?, _ request: PlanRequest) -> Bool {
    guard request.deed == .remove, let start = request.start else { return true }
    guard let date else { return false }
    return start.hasTime
      ? abs(date.timeIntervalSince(start.date)) < 60
      : Calendar.current.isDate(date, inSameDayAs: start.date)
  }

  /// "“Dentist” tomorrow at 15:00", for whoever is asked whether it may go.
  func name(of request: PlanRequest) async -> String? {
    switch try? await find(request) {
    case .event(let event):
      "“\(event.title ?? "")” \(PlanTime(event.startDate, hasTime: !event.isAllDay).said())"
    case .reminder(let reminder): "the reminder “\(reminder.title ?? "")”"
    case .timer(let timer): "the timer\(timer.title.map { " “\($0)”" } ?? "")"
    case nil: nil
    }
  }

  /// "To 4 pm" stays on its day, and "to Friday" stays at its hour.
  private func moved(_ to: PlanTime, from old: Date?, _ isAllDay: Bool) -> PlanTime {
    let calendar = Calendar.current
    guard let old, to.isOnlyTime || !to.hasTime && !isAllDay else { return to }
    let (day, clock) = to.isOnlyTime ? (old, to.date) : (to.date, old)
    let hour = calendar.dateComponents([.hour, .minute], from: clock)
    return PlanTime(
      calendar.date(
        bySettingHour: hour.hour ?? 0, minute: hour.minute ?? 0, second: 0, of: day) ?? to.date)
  }

  private func change(_ request: PlanRequest) async throws -> String {
    var wanted = request
    // With an id the title is the new one.
    if request.id != nil { wanted.title = nil }
    let found = try await find(wanted)
    let newTitle = request.id != nil ? request.title : nil
    switch found {
    case .timer(let timer):
      guard
        let end = request.minutes.map({ Date(timeIntervalSinceNow: $0 * 60) })
          ?? request.start?.date ?? request.end?.date
      else { throw DirectMoveError.failed("Say how long it should run.") }
      await countdowns.remove(timer.id)
      return try await self.timer(
        PlanRequest(.timer, title: newTitle ?? timer.title, start: PlanTime(end)))
    case .event(let event):
      if let newTitle { event.title = newTitle }
      if let start = request.start.map({ moved($0, from: event.startDate, event.isAllDay) }) {
        let length = event.endDate.timeIntervalSince(event.startDate) / 60
        set(
          start, request.end, request.minutes ?? (start.hasTime == !event.isAllDay ? length : nil),
          of: event)
      } else if let end = request.end {
        event.endDate = end.date
      } else if let minutes = request.minutes {
        event.endDate = event.startDate.addingTimeInterval(minutes * 60)
      }
      if let place = request.place { event.location = place }
      if let notes = request.notes { event.notes = notes }
      if let list = request.list { event.calendar = try self.list(list, for: .event) }
      if let rule = Self.rule(request.repeats) { event.recurrenceRules = [rule] }
      do { try store.save(event, span: request.repeats == nil ? .thisEvent : .futureEvents) } catch
      {
        store.reset()
        throw DirectMoveError.failed("The calendar didn't take the change.")
      }
      let time = when(PlanTime(event.startDate, hasTime: !event.isAllDay))
      return say(
        "“\(event.title ?? "")” is \(time) now.", "„\(event.title ?? "")“ ist jetzt \(time).")
    case .reminder(let reminder):
      if let newTitle { reminder.title = newTitle }
      let due = reminder.dueDateComponents
      let start = request.start.map {
        moved($0, from: due.flatMap(Calendar.current.date(from:)), due?.hour == nil)
      }
      if let start { remind(at: start, reminder) }
      if let notes = request.notes { reminder.notes = notes }
      if let list = request.list { reminder.calendar = try self.list(list, for: .reminder) }
      if let isDone = request.isDone { reminder.isCompleted = isDone }
      do { try store.save(reminder, commit: true) } catch {
        store.reset()
        throw DirectMoveError.failed("Reminders didn't take the change.")
      }
      let title = reminder.title ?? ""
      if let isDone = request.isDone {
        return say(
          "“\(title)” is \(isDone ? "done" : "open again").",
          "„\(title)“ ist \(isDone ? "erledigt" : "wieder offen").")
      }
      return start.map {
        say(
          "You'll be reminded \(when($0)): “\(title)”.",
          "Ich erinnere dich \(when($0)): „\(title)“.")
      } ?? say("Changed “\(title)”.", "„\(title)“ ist geändert.")
    }
  }

  private func remove(_ request: PlanRequest) async throws -> String {
    let found = try await find(request)
    do {
      switch found {
      case .timer(let timer):
        await countdowns.remove(timer.id)
        return timer.title.map {
          say("The timer “\($0)” is off.", "Der Timer „\($0)“ ist aus.")
        } ?? say("The timer is off.", "Der Timer ist aus.")
      case .event(let event):
        let time = when(PlanTime(event.startDate, hasTime: !event.isAllDay))
        try store.remove(event, span: .thisEvent)
        return say("Removed “\(found.title)” \(time).", "„\(found.title)“ \(time) ist gestrichen.")
      case .reminder(let reminder):
        try store.remove(reminder, commit: true)
        return say(
          "Removed the reminder “\(found.title)”.", "Die Erinnerung „\(found.title)“ ist weg.")
      }
    } catch {
      store.reset()
      throw DirectMoveError.failed("“\(found.title)” couldn't be removed.")
    }
  }
}
