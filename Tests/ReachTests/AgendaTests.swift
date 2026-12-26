import Foundation
import Testing
import WingsuitCore

@testable import Reach

@Suite struct AgendaTests {
  private let calendar = Calendar.current
  /// Saturday, 26 December 2026, at noon.
  private var now: Date { day(26).addingTimeInterval(12 * 3600) }

  private func day(_ day: Int, month: Int = 12, year: Int = 2026) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day))!
  }

  private func event(_ title: String, _ start: String) -> Appointments.Row {
    Appointments.Row(id: "e", kind: "event", title: title, start: start)
  }

  private func reminder(_ title: String, _ start: String?) -> Appointments.Row {
    Appointments.Row(id: "r", kind: "reminder", title: title, start: start)
  }

  @Test func oneDay() {
    let rows = [
      event("Dentist", "2026-12-27T09:00"), event("Lunch\nwith Tom", "2026-12-27T13:00"),
      reminder("Water the plants", "2026-12-27"),
    ]
    #expect(
      Agenda.phrase(rows, from: day(27), to: day(28), now: now)
        == "Tomorrow: Dentist at 09:00, Lunch with Tom at 13:00 and Water the plants.")
    Tongue.$speaksGerman.withValue(true) {
      #expect(
        Agenda.phrase(rows, from: day(27), to: day(28), now: now)
          == "Morgen: Dentist um 09:00, Lunch with Tom um 13:00 und Water the plants.")
    }
  }

  @Test func aWholeWeekGoesDayByDay() {
    let rows = [
      event("Holiday", "2026-12-20"), event("Yoga", "2026-12-28T18:00"),
      event("Vet", "2026-12-28T19:30"), event("Party", "2027-01-01T20:00"),
      Appointments.Row(id: "t", kind: "timer", title: "Pasta", end: "2026-12-26T12:10"),
    ]
    #expect(
      Agenda.phrase(rows, from: day(28), to: day(4, month: 1, year: 2027), now: now)
        == "Monday 28 December: Holiday, Yoga at 18:00 and Vet at 19:30. Friday, 1 January 2027: Party at 20:00."
    )
  }

  @Test func nothingToDo() {
    #expect(
      Agenda.phrase([], from: day(28), to: day(29), now: now)
        == "There's nothing in your calendar on Monday 28 December.")
    #expect(
      Agenda.phrase([], from: day(26), to: day(28), now: now)
        == "There's nothing in your calendar from today to tomorrow.")
    Tongue.$speaksGerman.withValue(true) {
      #expect(
        Agenda.phrase([], from: day(27), to: day(28), now: now)
          == "Morgen steht nichts im Kalender.")
    }
  }

  @Test func whatComesNext() {
    let rows = [
      event("Breakfast", "2026-12-26T09:00"), reminder("Pay the rent", "2026-12-26T13:00"),
      event("Dentist", "2026-12-27T09:00"), event("Yoga", "2026-12-28T18:00"),
    ]
    #expect(Agenda.next(rows, now: now) == "Next is Dentist, tomorrow at 09:00.")
    #expect(Agenda.next([rows[0]], now: now).hasPrefix("There's nothing"))
  }

  /// Nobody wants to hear forty things, and what's late is only counted.
  @Test func longListsAreCut() {
    let many = (8...19).map { event("Call \($0)", "2026-12-27T\($0 < 10 ? "0" : "")\($0):00") }
    let said = Agenda.phrase(
      many + [reminder("Pay the rent", "2026-12-01"), reminder("Someday", nil)], from: day(27),
      to: day(28), now: now)
    #expect(said.hasSuffix("and Call 15 at 15:00. And 4 more. One reminder is overdue."), "\(said)")
  }
}

/// The calendar needs the user's yes, but the timers are the app's own.
@Suite struct TimerTests {
  private actor Clock: CountdownKeeping {
    var running: [Countdown] = []
    func add(_ countdown: Countdown) { running.append(countdown) }
    func remove(_ id: UUID) { running.removeAll { $0.id == id } }
    func all() -> [Countdown] { running }
    nonisolated func changes() -> AsyncStream<[Countdown]> { AsyncStream { $0.finish() } }
  }

  @Test func onlyTheOneThatsMeantIsStopped() async throws {
    let clock = Clock()
    let plans = Appointments(countdowns: clock)
    _ = try await plans.run(PlanRequest(.timer, title: "Tea", minutes: 5))
    _ = try await plans.run(PlanRequest(.timer, title: "Pasta", minutes: 12))
    await #expect(throws: DirectMoveError.self) {
      _ = try await plans.run(PlanRequest(.remove, title: "pizza timer"))
    }
    #expect(await clock.running.count == 2)
    _ = try await plans.run(PlanRequest(.remove, title: "pasta timer"))
    #expect(await clock.running.map(\.title) == ["Tea"])
    _ = try await plans.run(PlanRequest(.remove, title: "Timer"))
    #expect(await clock.running.isEmpty)
  }

  @Test func aLongOneSaysThatTheMacHasToBeAwake() async throws {
    let plans = Appointments(countdowns: Clock())
    let short = try await plans.run(PlanRequest(.timer, title: "Tea", minutes: 5)).said
    #expect(short.hasPrefix("“Tea” rings in 5 minutes") && !short.contains("awake"))
    let long = try await plans.run(
      PlanRequest(.timer, title: "Alarm", start: PlanTime(Date(timeIntervalSinceNow: 9 * 3600))))
    #expect(long.said.contains("The Mac has to be awake then"))
  }
}
