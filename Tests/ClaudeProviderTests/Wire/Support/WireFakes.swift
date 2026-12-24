import Foundation
import Synchronization
import WingsuitCore

@testable import ClaudeProvider

/// A transport that answers from memory and remembers what it was asked.
final class FakeTransport: WireTransport {
  typealias Reply = @Sendable (WireRequest) async throws -> [WireEvent]

  private let reply: Reply
  private let pages: Mutex<[String: Result<JSONValue, ProviderError>]>
  private let log = Mutex<[WireRequest]>([])

  init(
    pages: [String: Result<JSONValue, ProviderError>] = [:], reply: @escaping Reply = { _ in [] }
  ) {
    self.pages = Mutex(pages)
    self.reply = reply
  }

  var requests: [WireRequest] { log.withLock { $0 } }

  func warmUp() async throws {}

  func stream(_ request: WireRequest) -> AsyncThrowingStream<WireEvent, any Error> {
    log.withLock { $0.append(request) }
    return AsyncThrowingStream { continuation in
      Task {
        do {
          for event in try await self.reply(request) { continuation.yield(event) }
          continuation.finish()
        } catch {
          continuation.finish(throwing: error)
        }
      }
    }
  }

  func fetch(path: String, headers: [String: String]) async throws -> JSONValue {
    guard let page = pages.withLock({ $0[path] }) else { throw ProviderError.badRequest(path) }
    return try page.get()
  }
}

/// Doesn't wait, and records how long it was asked to.
final class InstantClock: Clock {
  typealias Instant = ContinuousClock.Instant

  private let log = Mutex<[Duration]>([])

  var waits: [Duration] { log.withLock { $0 } }
  var now: Instant { .now }
  var minimumResolution: Duration { .zero }

  func sleep(until deadline: Instant, tolerance: Duration?) async throws {
    try Task.checkCancellation()
    let wait = deadline - now
    log.withLock { $0.append(wait) }
  }
}

/// A secret store with one key, or none.
struct FixedKey: SecretStoring {
  var key: String? = "sk-ant-test-key"

  func read(_ secret: SecretName) -> String? { secret == .claudeAPIKey ? key : nil }
  func save(_ value: String, as secret: SecretName) {}
  func delete(_ secret: SecretName) {}
}

struct LockedKeychain: SecretStoring {
  func read(_ secret: SecretName) throws -> String? { throw KeychainError(status: -25308) }
  func save(_ value: String, as secret: SecretName) {}
  func delete(_ secret: SecretName) {}
}

extension AsyncThrowingStream where Element: Sendable {
  /// Everything that was delivered, and the error at the end.
  func collect(onFirst: @Sendable () -> Void = {}) async -> (
    elements: [Element], error: (any Error)?
  ) {
    var elements: [Element] = []
    do {
      for try await element in self {
        if elements.isEmpty { onFirst() }
        elements.append(element)
      }
      return (elements, nil)
    } catch {
      return (elements, error)
    }
  }
}

/// Waits for something another thread does, for up to ten seconds.
func eventually(_ condition: () -> Bool) async -> Bool {
  for _ in 0..<5000 {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(2))
  }
  return condition()
}
