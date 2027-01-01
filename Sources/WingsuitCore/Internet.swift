import Foundation

/// Whether this Mac has a way to the internet. Implemented in `AppCore`.
public protocol InternetWatching: Sendable {
  var isThere: Bool { get }
  /// Sends whenever it goes or comes back.
  func changes() -> AsyncStream<Bool>
  /// Whether it's so slow right now that it's no wonder when an answer takes long. Takes two seconds at most.
  func isSlow() async -> Bool
}

extension InternetWatching {
  public func isSlow() async -> Bool { false }
}

/// Where nobody asks, as in most tests.
public struct AlwaysOnline: InternetWatching {
  public init() {}
  public var isThere: Bool { true }
  public func changes() -> AsyncStream<Bool> { AsyncStream { $0.finish() } }
}
