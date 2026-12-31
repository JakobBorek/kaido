import Foundation

/// Whether this Mac has a way to the internet. Implemented in `AppCore`.
public protocol InternetWatching: Sendable {
  var isThere: Bool { get }
  /// Sends whenever it goes or comes back.
  func changes() -> AsyncStream<Bool>
}

/// Where nobody asks, as in most tests.
public struct AlwaysOnline: InternetWatching {
  public init() {}
  public var isThere: Bool { true }
  public func changes() -> AsyncStream<Bool> { AsyncStream { $0.finish() } }
}
