import Foundation

/// Tokens one request used. `input` excludes everything that came from or went into the cache.
public struct TokenUsage: Sendable, Hashable, Codable {
  public var input: Int
  public var output: Int
  public var cacheRead: Int
  public var cacheWrite5m: Int
  public var cacheWrite1h: Int

  public init(
    input: Int = 0, output: Int = 0, cacheRead: Int = 0, cacheWrite5m: Int = 0,
    cacheWrite1h: Int = 0
  ) {
    self.input = input
    self.output = output
    self.cacheRead = cacheRead
    self.cacheWrite5m = cacheWrite5m
    self.cacheWrite1h = cacheWrite1h
  }

  /// The whole prompt, cached or not: how full the context window is.
  public var promptTokens: Int { input + cacheRead + cacheWrite5m + cacheWrite1h }

  public static func + (lhs: TokenUsage, rhs: TokenUsage) -> TokenUsage {
    TokenUsage(
      input: lhs.input + rhs.input, output: lhs.output + rhs.output,
      cacheRead: lhs.cacheRead + rhs.cacheRead, cacheWrite5m: lhs.cacheWrite5m + rhs.cacheWrite5m,
      cacheWrite1h: lhs.cacheWrite1h + rhs.cacheWrite1h)
  }
}

/// Dollars per million tokens.
public struct ModelPrice: Sendable, Hashable, Codable {
  public var input: Double
  public var output: Double
  public var cacheRead: Double
  public var cacheWrite5m: Double
  public var cacheWrite1h: Double

  public init(
    input: Double, output: Double, cacheRead: Double, cacheWrite5m: Double, cacheWrite1h: Double
  ) {
    self.input = input
    self.output = output
    self.cacheRead = cacheRead
    self.cacheWrite5m = cacheWrite5m
    self.cacheWrite1h = cacheWrite1h
  }

  public func cost(of usage: TokenUsage) -> Double {
    (Double(usage.input) * input + Double(usage.output) * output
      + Double(usage.cacheRead) * cacheRead + Double(usage.cacheWrite5m) * cacheWrite5m
      + Double(usage.cacheWrite1h) * cacheWrite1h) / 1_000_000
  }
}

/// One paid request.
public struct UsageEvent: Sendable, Hashable, Codable {
  public var taskID: TaskID
  public var model: String
  public var usage: TokenUsage
  public var costUSD: Double
  public var at: Date

  public init(
    taskID: TaskID, model: String, usage: TokenUsage, costUSD: Double, at: Date = Date()
  ) {
    self.taskID = taskID
    self.model = model
    self.usage = usage
    self.costUSD = costUSD
    self.at = at
  }
}

public struct UsageSnapshot: Sendable, Hashable {
  /// Since Wingsuit was opened.
  public var sessionUSD: Double
  public var todayUSD: Double
  /// Since the user's week began (their calendar's first weekday, local midnight).
  public var weekUSD: Double
  public var weeklyBudgetUSD: Double
  public var dailyLimitUSD: Double?

  public init(
    sessionUSD: Double = 0, todayUSD: Double = 0, weekUSD: Double = 0,
    weeklyBudgetUSD: Double = 20, dailyLimitUSD: Double? = nil
  ) {
    self.dailyLimitUSD = dailyLimitUSD
    self.sessionUSD = sessionUSD
    self.todayUSD = todayUSD
    self.weekUSD = weekUSD
    self.weeklyBudgetUSD = weeklyBudgetUSD
  }

  /// Share of the weekly budget used, 0 to 1 and beyond. 1 when the budget is zero.
  public var fractionUsed: Double { weeklyBudgetUSD > 0 ? weekUSD / weeklyBudgetUSD : 1 }
  public var isDayUsedUp: Bool { dailyLimitUSD.map { todayUSD >= $0 } ?? false }
  /// Nothing more may be spent for now.
  public var isUsedUp: Bool { fractionUsed >= 1 || isDayUsedUp }
}

/// A budget threshold the week just crossed (§2.23).
public struct BudgetNotice: Sendable, Hashable, Identifiable {
  public enum Kind: Sendable, Hashable {
    /// 10, 20, 30, 40, 60, 70, 80 and 90 %. Disappears after 20 seconds.
    case banner
    /// 50 %, once a week: pause, stop listening and ask.
    case pauseAndAsk
    /// 100 %: end the session.
    case exhausted
  }

  public static let bannerDuration = Duration.seconds(20)

  public var percent: Int
  public var kind: Kind
  public var id: Int { percent }

  public init(percent: Int, kind: Kind) {
    self.percent = percent
    self.kind = kind
  }
}

/// Adds up what API requests cost and watches the weekly budget. Implemented in `Agent`.
/// Stores amounts and model names only.
public protocol UsageTracking: Sendable {
  func record(_ event: UsageEvent) async

  func snapshot() async -> UsageSnapshot

  /// Checks the budget: at the start of a session, after each request and once a minute. Returns the
  /// highest threshold newly crossed. Each one is reported once per week, even across restarts.
  func checkBudget() async -> BudgetNotice?
}
