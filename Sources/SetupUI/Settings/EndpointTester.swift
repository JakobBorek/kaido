import Foundation
import WingsuitCore

public enum EndpointError: Error, Sendable, Hashable {
  /// Neither on this Mac nor encrypted.
  case notAllowed
  case unreachable
  case unauthorized
  /// Something answered, but not a model server.
  case unexpectedReply(status: Int)
}

/// Asks a model server what it offers.
public protocol EndpointTesting: Sendable {
  func models(at baseURL: URL, key: String?) async throws -> [OfferedModel]
}

/// Asks `GET <base>/models`, which costs nothing. Unencrypted only on this Mac, and redirects aren't followed.
public struct EndpointTester: EndpointTesting {
  private static let largestReply = 8_000_000

  public init() {}

  public func models(at baseURL: URL, key: String?) async throws -> [OfferedModel] {
    guard CustomEndpoint.isAllowed(baseURL) else { throw EndpointError.notAllowed }
    // One service shows its models to everybody, so only this tells whether the key works.
    if ModelService.at(baseURL)?.id == "openrouter" {
      _ = try await get(baseURL.appending(path: "key"), key: key)
    }
    let body = try await get(baseURL.appending(path: "models"), key: key)
    guard let list = (try? JSONValue(parsing: body))?["data"]?.arrayValue else {
      throw EndpointError.unexpectedReply(status: 200)
    }
    return list.compactMap(Self.model)
  }

  static func model(_ value: JSONValue) -> OfferedModel? {
    guard let id = value["id"]?.stringValue else { return nil }
    var model = OfferedModel(
      id: id.hasPrefix("models/") ? String(id.dropFirst(7)) : id,
      name: value["name"]?.stringValue, contextTokens: value["context_length"]?.intValue)
    // Dollars per token, written as text.
    func price(_ field: String) -> Double? {
      value["pricing"]?[field]?.stringValue.flatMap(Double.init).map { $0 * 1_000_000 }
    }
    if let input = price("prompt"), let output = price("completion"), input >= 0, output >= 0 {
      model.price = ModelPrice(input: input, output: output, cached: price("input_cache_read"))
    }
    if let kinds = value["architecture"]?["input_modalities"]?.arrayValue,
      let fields = value["supported_parameters"]?.arrayValue
    {
      model.isCapable = kinds.contains("image") && fields.contains("tools")
    }
    return model
  }

  private func get(_ url: URL, key: String?) async throws -> Data {
    var request = URLRequest(url: url)
    request.timeoutInterval = 10
    if let key, !key.isEmpty {
      request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
    }
    let configuration = URLSessionConfiguration.ephemeral
    if CustomEndpoint.isLoopback(url) { configuration.connectionProxyDictionary = [:] }
    configuration.httpCookieStorage = nil
    configuration.timeoutIntervalForResource = 20
    configuration.httpAdditionalHeaders = ["User-Agent": AppIdentity.name, "Accept-Language": "en"]
    let session = URLSession(
      configuration: configuration, delegate: RefuseRedirects(), delegateQueue: nil)
    defer { session.invalidateAndCancel() }

    let status: Int
    let body: Data
    do {
      let (data, response) = try await session.data(for: request)
      status = (response as? HTTPURLResponse)?.statusCode ?? 0
      body = data
    } catch {
      try Task.checkCancellation()
      throw EndpointError.unreachable
    }
    switch status {
    case 200 where body.count <= Self.largestReply: return body
    case 401, 403: throw EndpointError.unauthorized
    // One company answers a wrong key like this.
    case 400 where String(decoding: body.prefix(2000), as: UTF8.self).contains("API key"):
      throw EndpointError.unauthorized
    default: throw EndpointError.unexpectedReply(status: status)
    }
  }

  private final class RefuseRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
      _ session: URLSession, task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? { nil }
  }
}
