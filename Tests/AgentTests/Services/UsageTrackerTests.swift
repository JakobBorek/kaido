import Foundation
import Synchronization
import Testing
import WingsuitCore

@testable import Agent

private final class World: Sendable {
  let date: Mutex<Date>
  let budget = Mutex(20.0)
  let file = FileManager.default.temporaryDirectory.appending(path: "usage-\(UUID()).jsonl")
  let calendar: Calendar

  init(_ iso: String = "2026-12-23T10:00:00Z", zone: String = "Europe/Berlin") throws {
    date = Mutex(try Date(iso, strategy: .iso8601))
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: zone))
    calendar.firstWeekday = 2
    self.calendar = calendar
  }

  deinit { try? FileManager.default.removeItem(at: file) }

  func tracker() -> UsageTracker {
    UsageTracker(
      file: file, budget: { self.budget.withLock { $0 } }, now: { self.date.withLock { $0 } },
      calendar: { self.calendar })
  }

  func go(to iso: String) throws {
    let next = try Date(iso, strategy: .iso8601)
    date.withLock { $0 = next }
  }

  func spend(_ usd: Double, on tracker: UsageTracker) async {
    let at = date.withLock { $0 }
    await tracker.record(
      UsageEvent(
        taskID: TaskID(), model: "claude-opus-5-6", usage: TokenUsage(), costUSD: usd, at: at))
  }
}

struct UsageTrackerTests {
  @Test func addsUpSessionDayAndWeek() async throws {
    let world = try World()
    let first = world.tracker()
    await world.spend(1, on: first)
    try world.go(to: "2026-12-24T10:00:00Z")
    await world.spend(2, on: first)
    let usage = await first.snapshot()
    #expect(usage.sessionUSD == 3 && usage.todayUSD == 2 && usage.weekUSD == 3)

    let relaunched = world.tracker()
    #expect(await relaunched.snapshot().sessionUSD == 0)
    #expect(await relaunched.snapshot().weekUSD == 3)
    // Monday, by local time.
    try world.go(to: "2026-12-27T23:30:00Z")
    #expect(await relaunched.snapshot().weekUSD == 0)
    #expect(await relaunched.weeklyTotals(weeks: 2).map(\.usd) == [3, 0])
  }

  @Test func theDayEndsAtLocalMidnightAlsoWhenClocksChange() async throws {
    let world = try World("2026-10-24T21:30:00Z")
    let tracker = world.tracker()
    await world.spend(1, on: tracker)
    try world.go(to: "2026-10-24T22:30:00Z")
    #expect(await tracker.snapshot().todayUSD == 0)
    await world.spend(2, on: tracker)
    // This Sunday has 25 hours.
    try world.go(to: "2026-10-25T22:30:00Z")
    #expect(await tracker.snapshot().todayUSD == 2)
    #expect(await tracker.snapshot().weekUSD == 3)
  }

  @Test func eachMarkIsReportedOnceAWeek() async throws {
    let world = try World()
    let tracker = world.tracker()
    var seen: [BudgetNotice] = []
    for _ in 0..<9 {
      await world.spend(2, on: tracker)
      if let notice = await tracker.checkBudget() { seen.append(notice) }
      #expect(await tracker.checkBudget() == nil)
    }
    #expect(seen.map(\.percent) == [10, 20, 30, 40, 50, 60, 70, 80, 90])
    #expect(seen.filter { $0.kind == .pauseAndAsk }.map(\.percent) == [50])
    #expect(await world.tracker().checkBudget() == nil)
    try world.go(to: "2026-12-28T10:00:00Z")
    await world.spend(2, on: tracker)
    #expect(await tracker.checkBudget()?.percent == 10)
  }

  @Test func jumpsShowTheHighestMarkButNeverSkipTheQuestion() async throws {
    let world = try World()
    let tracker = world.tracker()
    await world.spend(7, on: tracker)
    #expect(await tracker.checkBudget() == BudgetNotice(percent: 30, kind: .banner))
    await world.spend(6, on: tracker)
    #expect(await tracker.checkBudget() == BudgetNotice(percent: 50, kind: .pauseAndAsk))
    #expect(await tracker.checkBudget() == nil)
  }

  @Test func anEmptyBudgetStaysEmptyUntilItsRaised() async throws {
    let world = try World()
    let tracker = world.tracker()
    await world.spend(25, on: tracker)
    for _ in 0..<3 { #expect(await tracker.checkBudget()?.kind == .exhausted) }
    world.budget.withLock { $0 = 100 }
    #expect(await tracker.checkBudget() == nil)
    world.budget.withLock { $0 = 0 }
    #expect(await tracker.checkBudget()?.kind == .exhausted)
  }

  @Test func aDamagedFileLosesOnlyTheDamage() async throws {
    let world = try World()
    await world.spend(4, on: world.tracker())
    let handle = try FileHandle(forWritingTo: world.file)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data("{\"at\":17\n\u{FFFD}garbage\n\n".utf8))
    try handle.close()
    let tracker = world.tracker()
    #expect(await tracker.snapshot().weekUSD == 4)
    await world.spend(1, on: tracker)
    #expect(await world.tracker().snapshot().weekUSD == 5)
    let mode = try FileManager.default.attributesOfItem(atPath: world.file.path)[.posixPermissions]
    #expect(mode as? Int == 0o600)
  }

  @Test func nothingButAmountsAndModelsIsStored() async throws {
    let world = try World()
    await world.spend(1, on: world.tracker())
    let text = try String(contentsOf: world.file, encoding: .utf8)
    let line = try #require(text.split(separator: "\n").first)
    let object = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
    #expect(Set((object ?? [:]).keys) == ["at", "cost", "model"])
  }

  @Test func freeAndNonsenseAmountsAreIgnored() async throws {
    let world = try World()
    let tracker = world.tracker()
    for amount in [0, -1, .nan, .infinity] { await world.spend(amount, on: tracker) }
    #expect(await tracker.snapshot().sessionUSD == 0)
  }

  @Test func theDailyLimitStopsForTheDay() async throws {
    let world = try World()
    let limit = Mutex<Double?>(3)
    let tracker = UsageTracker(
      file: world.file, budget: { 100 }, dailyLimit: { limit.withLock { $0 } },
      now: { world.date.withLock { $0 } },
      calendar: { world.calendar })
    await world.spend(2.5, on: tracker)
    #expect(await tracker.checkBudget() == nil)
    #expect(await !tracker.snapshot().isUsedUp)
    await world.spend(1, on: tracker)
    #expect(await tracker.checkBudget() == BudgetNotice(percent: 3, kind: .exhausted))
    #expect(await tracker.snapshot().isUsedUp)
    limit.withLock { $0 = nil }
    #expect(await !tracker.snapshot().isUsedUp)
    limit.withLock { $0 = 3 }
    try world.go(to: "2026-12-24T10:00:00Z")
    #expect(await !tracker.snapshot().isUsedUp, "Tomorrow is another day")
  }
}
