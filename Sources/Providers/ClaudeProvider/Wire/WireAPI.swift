import Foundation
import WingsuitCore

// The seam between the wire (transport, prices, credentials) and the conversation (requests, stream
// assembly). It's agreed in docs/briefs/claude-interface.md: change both or neither.

/// One HTTP request to the Messages API, body already serialized.
struct WireRequest: Sendable {
  /// `/v1/messages`
  var path: String
  /// Beta headers only: the transport adds authentication and the API version.
  var headers: [String: String]
  var body: Data
}

/// One server-sent event with its JSON payload.
struct WireEvent: Sendable {
  /// `content_block_delta`
  var type: String
  var data: JSONValue
  var receivedAt: MonotonicTime
}

protocol WireTransport: Sendable {
  /// Opens the connection ahead of time. Costs nothing.
  func warmUp() async throws

  /// Streams one response. Retries transient failures only until the first event was delivered.
  /// Throws `ProviderError`. In-stream `error` events are thrown too, never yielded.
  func stream(_ request: WireRequest) -> AsyncThrowingStream<WireEvent, any Error>

  /// A non-streaming call, e.g. GET /v1/models.
  func fetch(path: String, headers: [String: String]) async throws -> JSONValue

  /// Posts a request and returns the whole response.
  func send(_ request: WireRequest) async throws -> JSONValue
}

extension WireTransport {
  func send(_ request: WireRequest) async throws -> JSONValue {
    throw ProviderError.badRequest("This connection only streams.")
  }
}

/// Prices and the choice of model.
protocol ModelCatalog: Sendable {
  func model(for speed: ModelSpeed, override: String?) async -> String

  /// Extra body fields and beta headers that `speed` needs on `model`, e.g. fast mode.
  func speedOptions(
    for speed: ModelSpeed, model: String
  ) async -> (body: [String: JSONValue], headers: [String: String])

  func price(of model: String) -> ModelPrice

  func availableModels() async throws -> [ModelInfo]
}
