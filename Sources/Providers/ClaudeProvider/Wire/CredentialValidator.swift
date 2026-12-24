import Foundation
import WingsuitCore

/// Checks an API key before it's saved, with the free `GET /v1/models`.
public struct CredentialValidator: CredentialChecking {
  private let endpoint: APIEndpoint
  private let options: HTTPTransport.Options

  public init() { self.init(endpoint: .anthropic) }

  init(endpoint: APIEndpoint, options: HTTPTransport.Options = CredentialValidator.options) {
    self.endpoint = endpoint
    self.options = options
  }

  /// Someone is watching a spinner, so it gives up sooner than a request in the middle of a task.
  static let options = HTTPTransport.Options(
    idleTimeout: .seconds(15), replyTimeout: .seconds(30),
    retries: RetryPolicy(attempts: 3, longestRetryAfter: .seconds(5), patience: .seconds(15)))

  /// Throws `ProviderError.invalidCredential` for a bad key and `.missingCredential` for an empty
  /// one. Blanks around the key are ignored, as `KeychainStore.save` does.
  public func validate(apiKey: String) async throws -> [ModelInfo] {
    let transport = HTTPTransport(
      secrets: UnsavedKey(value: apiKey), endpoint: endpoint, options: options)
    return try await ModelList.load(from: transport)
  }
}

/// The key somebody just pasted. It isn't stored before it's known to work.
private struct UnsavedKey: SecretStoring {
  var value: String

  func read(_ secret: SecretName) -> String? { secret == .claudeAPIKey ? value : nil }
  func save(_ value: String, as secret: SecretName) {}
  func delete(_ secret: SecretName) {}
}
