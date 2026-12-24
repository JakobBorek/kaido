import Foundation
import WingsuitCore

/// Chooses the model for a request and knows what it costs (§2.22).
final class AnthropicModelCatalog: ModelCatalog {
  static let standardModel = "claude-opus-5-6"
  static let fastestModel = "claude-sonnet-5-6"

  private let transport: any WireTransport
  private let fastMode: FastMode

  /// - Parameter file: Remembers which models have a fast mode.
  convenience init(
    transport: any WireTransport, secrets: any SecretStoring,
    file: URL = AppPaths.home.appending(path: "fast-mode.json")
  ) {
    self.init(
      transport: transport,
      fastMode: FastMode(transport: transport, secrets: secrets, file: file))
  }

  init(transport: any WireTransport, fastMode: FastMode) {
    self.transport = transport
    self.fastMode = fastMode
  }

  /// Fastest is Opus in fast mode where the API offers that, and otherwise Sonnet.
  func model(for speed: ModelSpeed, override: String?) async -> String {
    let override = override?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if !override.isEmpty { return override }
    switch speed {
    case .standard: return Self.standardModel
    case .fastest:
      let isFast = await fastMode.isSupported(by: Self.standardModel)
      return isFast ? Self.standardModel : Self.fastestModel
    }
  }

  func speedOptions(
    for speed: ModelSpeed, model: String
  ) async -> (body: [String: JSONValue], headers: [String: String]) {
    guard speed == .fastest, await fastMode.isSupported(by: model) else { return ([:], [:]) }
    return (["speed": "fast"], FastMode.headers(for: model))
  }

  /// A reply whose `usage.speed` is `fast` costs `price(of: model + PriceTable.fastSuffix)`.
  func price(of model: String) -> ModelPrice { PriceTable.price(of: model) }

  func availableModels() async throws -> [ModelInfo] { try await ModelList.load(from: transport) }
}
