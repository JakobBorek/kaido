import WingsuitCore

/// When a failed request is tried again: exponential backoff with jitter, or what the server asks.
struct RetryPolicy: Sendable, Hashable {
  /// All attempts, the first one included.
  var attempts = 4
  var firstDelay = Duration.milliseconds(500)
  var longestDelay = Duration.seconds(8)
  /// The longest `retry-after` that's waited out in silence. A longer one goes to the caller, who
  /// can tell the user.
  var longestRetryAfter = Duration.seconds(20)
  /// No new attempt starts later than this, so a user never stares at a timeout several times over.
  var patience = Duration.seconds(45)

  static let never = RetryPolicy(attempts: 1)

  /// The wait before the next attempt, or nil to give up.
  ///
  /// - Parameters:
  ///   - attempt: The attempt that failed, counted from 1.
  ///   - elapsed: Time since the first attempt began.
  ///   - random: Between 0 and 1. Spreads out clients that failed at the same moment.
  func delay(
    after failure: WireFailure, attempt: Int, elapsed: Duration, random: Double
  ) -> Duration? {
    guard failure.isRetryable, attempt < attempts else { return nil }
    let delay: Duration
    if let asked = failure.retryAfter {
      guard asked <= longestRetryAfter else { return nil }
      delay = asked + .milliseconds(250) * random
    } else if failure.brokeConnection, attempt == 1 {
      // Mostly a connection the server had closed while it was idle. A new one works right away.
      delay = .zero
    } else {
      let backoff = firstDelay * (1 << min(attempt - 1, 16))
      delay = min(backoff, longestDelay) * (0.5 + random / 2)
    }
    return elapsed + delay <= patience ? delay : nil
  }
}
