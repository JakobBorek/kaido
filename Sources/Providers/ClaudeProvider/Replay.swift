import Foundation
import WingsuitCore

extension ClaudeModelProvider {
  /// Only the port varies. The benchmark cannot select an external host, read a real key,
  /// retry a dropped sample or let a speed probe affect the user's model cache.
  package convenience init(
    replayPort: UInt16, willSend: @escaping @Sendable (MonotonicTime) -> Void
  ) throws {
    guard replayPort > 0, let url = URL(string: "http://127.0.0.1:\(replayPort)") else {
      throw ProviderError.badRequest("Invalid replay port.")
    }
    let options = HTTPTransport.Options(
      idleTimeout: .seconds(3), replyTimeout: .seconds(5), retries: .never, willSend: willSend)
    let transport = HTTPTransport(
      secrets: ReplayCredentials(), endpoint: try APIEndpoint(url), options: options)
    self.init(transport: transport, catalog: ReplayCatalog(), retries: ReplyRetries(limit: 0))
  }
}

private struct ReplayCredentials: SecretStoring {
  func read(_ secret: SecretName) -> String? { "sk-ant-test-replay" }
  func save(_ value: String, as secret: SecretName) throws { throw ProviderError.invalidCredential }
  func delete(_ secret: SecretName) throws { throw ProviderError.invalidCredential }
}

private struct ReplayCatalog: ModelCatalog {
  func model(for speed: ModelSpeed, override: String?) -> String {
    AnthropicModelCatalog.standardModel
  }

  func speedOptions(for speed: ModelSpeed, model: String) -> (
    body: [String: JSONValue], headers: [String: String]
  ) { ([:], [:]) }

  func price(of model: String) -> ModelPrice { PriceTable.price(of: model) }
  func availableModels() -> [ModelInfo] { [] }
}
