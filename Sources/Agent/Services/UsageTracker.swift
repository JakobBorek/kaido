import Foundation
import WingsuitCore

/// Adds up what requests cost, for the session, today and this week, and says when the weekly budget
/// passes a mark. Keeps amounts and model names in a small file, nothing else.
public actor UsageTracker: UsageTracking {
  private struct Entry: Codable {
    var at: Date
    var model: String?
    var cost: Double?
    /// A mark the user has already been told about.
    var notice: Int?
  }

  private let file: URL
  private let budget: @Sendable () -> Double
  private let dailyLimit: @Sendable () -> Double?
  private let now: @Sendable () -> Date
  private let calendar: @Sendable () -> Calendar
  private var sessionUSD = 0.0
  /// Loaded on first use, so launching never waits for the disk.
  private var entries: [Entry]?

  /// Enough for the weeks shown in Settings.
  public static let keptWeeks = 6
  private static let marks = stride(from: 10, through: 100, by: 10)

  public init(settings: any SettingsStoring) {
    self.init(
      file: AppPaths.usage.appending(path: "usage.jsonl"),
      budget: { settings.current.weeklyBudgetUSD },
      dailyLimit: { settings.current.dailyLimitUSD })
  }

  init(
    file: URL, budget: @escaping @Sendable () -> Double,
    dailyLimit: @escaping @Sendable () -> Double? = { nil },
    now: @escaping @Sendable () -> Date = { Date() },
    calendar: @escaping @Sendable () -> Calendar = { .autoupdatingCurrent }
  ) {
    self.file = file
    self.budget = budget
    self.dailyLimit = dailyLimit
    self.now = now
    self.calendar = calendar
  }

  public func record(_ event: UsageEvent) {
    guard event.costUSD.isFinite, event.costUSD > 0 else { return }
    sessionUSD += event.costUSD
    append(Entry(at: event.at, model: event.model, cost: event.costUSD))
  }

  public func snapshot() -> UsageSnapshot {
    let date = now()
    let calendar = calendar()
    let day = calendar.startOfDay(for: date)
    return UsageSnapshot(
      sessionUSD: sessionUSD, todayUSD: total(since: day), weekUSD: total(since: weekStart(date)),
      weeklyBudgetUSD: max(0, budget()), dailyLimitUSD: dailyLimit())
  }

  public func checkBudget() -> BudgetNotice? {
    let usage = snapshot()
    let percent = usage.fractionUsed * 100
    // Over budget means over budget, however often anyone asks.
    if percent >= 100 {
      markReported(upTo: 100)
      return BudgetNotice(percent: 100, kind: .exhausted)
    }
    if usage.isDayUsedUp { return BudgetNotice(percent: Int(percent), kind: .exhausted) }
    let start = weekStart(now())
    let reported = Set(loaded().filter { $0.at >= start }.compactMap(\.notice))
    let fresh = Self.marks.filter { Double($0) <= percent && !reported.contains($0) }
    guard let highest = fresh.last else { return nil }
    markReported(upTo: highest)
    // The question at half the budget is never skipped, not even when one request jumps past it.
    if fresh.contains(50) { return BudgetNotice(percent: 50, kind: .pauseAndAsk) }
    return BudgetNotice(percent: highest, kind: .banner)
  }

  /// Totals of the last weeks, oldest first, for the chart in Settings.
  public func weeklyTotals(weeks: Int = keptWeeks) -> [(start: Date, usd: Double)] {
    let calendar = calendar()
    let current = weekStart(now())
    return (0..<max(1, weeks)).reversed().compactMap { back in
      guard let start = calendar.date(byAdding: .weekOfYear, value: -back, to: current),
        let end = calendar.date(byAdding: .weekOfYear, value: 1, to: start)
      else { return nil }
      return (
        start, loaded().filter { $0.at >= start && $0.at < end }.reduce(0) { $0 + ($1.cost ?? 0) }
      )
    }
  }

  // MARK: Storage

  private func weekStart(_ date: Date) -> Date {
    let calendar = calendar()
    return calendar.dateInterval(of: .weekOfYear, for: date)?.start
      ?? calendar.startOfDay(for: date)
  }

  private func total(since start: Date) -> Double {
    loaded().filter { $0.at >= start }.reduce(0) { $0 + ($1.cost ?? 0) }
  }

  private func markReported(upTo mark: Int) {
    let date = now()
    let start = weekStart(date)
    let reported = Set(loaded().filter { $0.at >= start }.compactMap(\.notice))
    for value in Self.marks where value <= mark && !reported.contains(value) {
      append(Entry(at: date, notice: value))
    }
  }

  private func loaded() -> [Entry] {
    if let entries { return entries }
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .secondsSince1970
    let data = (try? Data(contentsOf: file)) ?? Data()
    let lines = data.split(separator: UInt8(ascii: "\n"))
    // A line cut off by a crash or a full disk costs that line only.
    var kept = lines.compactMap { try? decoder.decode(Entry.self, from: $0) }
    let limit =
      calendar().date(byAdding: .weekOfYear, value: -Self.keptWeeks, to: weekStart(now()))
      ?? .distantPast
    let isOutdated = kept.contains { $0.at < limit }
    kept.removeAll { $0.at < limit }
    entries = kept
    if isOutdated || kept.count != lines.count { rewrite(kept) }
    return kept
  }

  private func append(_ entry: Entry) {
    var all = loaded()
    all.append(entry)
    entries = all
    guard let line = Self.encode(entry) else { return }
    if let handle = try? FileHandle(forWritingTo: file) {
      defer { try? handle.close() }
      _ = try? handle.seekToEnd()
      try? handle.write(contentsOf: line)
    } else {
      rewrite(all)
    }
  }

  private func rewrite(_ entries: [Entry]) {
    let data = entries.compactMap(Self.encode).reduce(into: Data()) { $0.append($1) }
    try? FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: file, options: .atomic)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
  }

  private static func encode(_ entry: Entry) -> Data? {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .secondsSince1970
    encoder.outputFormatting = .sortedKeys
    return (try? encoder.encode(entry)).map { $0 + Data("\n".utf8) }
  }
}
