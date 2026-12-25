import Foundation
import WingsuitCore

/// A server on this Mac that speaks the OpenAI chat format: the bundled llama-server, or one the user
/// runs, such as LM Studio.
struct ChatServer: Sendable {
  let base: URL
  let token: String?
  let model: String

  /// `base` ends before `/chat/completions`. Only this Mac is allowed. Checked for every request, not
  /// only when the address was entered.
  init(base: URL, token: String?, model: String) throws {
    guard CustomEndpoint.isLoopback(base) else {
      throw ProviderError.modelUnavailable("Only a server on this Mac can be used.")
    }
    self.base = base
    self.token = token
    self.model = model
  }

  private static let session: URLSession = {
    let settings = URLSessionConfiguration.ephemeral
    // A proxy would send the picture of the screen through another machine.
    settings.connectionProxyDictionary = [:]
    settings.timeoutIntervalForRequest = 120
    settings.urlCache = nil
    settings.httpCookieStorage = nil
    return URLSession(configuration: settings, delegate: StayHere(), delegateQueue: nil)
  }()

  /// A server on this Mac could still point elsewhere. Nothing is sent after it.
  private final class StayHere: NSObject, URLSessionTaskDelegate {
    func urlSession(
      _ session: URLSession, task: URLSessionTask,
      willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? { nil }
  }

  private func request(_ path: String, body: JSONValue? = nil) -> URLRequest {
    var request = URLRequest(url: base.appending(path: path))
    if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
    if let body {
      request.httpMethod = "POST"
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = Data(body.jsonString.utf8)
    }
    return request
  }

  func isHealthy() async -> Bool {
    let health = base.deletingLastPathComponent().appending(path: "health")
    var request = URLRequest(url: health)
    request.timeoutInterval = 2
    guard let (_, response) = try? await Self.session.data(for: request) else { return false }
    return (response as? HTTPURLResponse)?.statusCode == 200
  }

  func models() async throws -> [ModelInfo] {
    let (data, response) = try await reach { try await Self.session.data(for: request("models")) }
    try Self.check(response, data)
    let list = try? JSONValue(parsing: data).objectValue?["data"]?.arrayValue
    return (list ?? []).compactMap { item in
      item.objectValue?["id"]?.stringValue.map { ModelInfo(id: $0, displayName: $0) }
    }
  }

  func generate(
    _ generation: LocalGenerationRequest
  ) -> AsyncThrowingStream<LocalGenerationEvent, any Error> {
    AsyncThrowingStream { output in
      let work = Task {
        do {
          try await stream(generation, into: output)
          output.finish()
        } catch let error as URLError where error.code == .cancelled {
          output.finish(throwing: CancellationError())
        } catch {
          output.finish(throwing: error)
        }
      }
      output.onTermination = { _ in work.cancel() }
    }
  }

  private func stream(
    _ generation: LocalGenerationRequest,
    into output: AsyncThrowingStream<LocalGenerationEvent, any Error>.Continuation
  ) async throws {
    let start = ContinuousClock.now
    var body: [String: JSONValue] = [
      "model": .string(model), "stream": .bool(true),
      "stream_options": .object(["include_usage": .bool(true)]),
      "messages": .array(generation.messages.map(Self.json)),
      "max_tokens": .int(generation.maxTokens), "temperature": .double(generation.temperature),
    ]
    if !generation.stop.isEmpty { body["stop"] = .array(generation.stop.map(JSONValue.string)) }
    let request = request("chat/completions", body: .object(body))
    let (bytes, response) = try await reach { try await Self.session.bytes(for: request) }
    if (response as? HTTPURLResponse)?.statusCode != 200 {
      var data = Data()
      for try await byte in bytes.prefix(4000) { data.append(byte) }
      try Self.check(response, data)
    }
    var first: Duration?
    var pieces = 0
    var usage: [String: JSONValue] = [:]
    var timings: [String: JSONValue] = [:]
    var isDone = false
    for try await line in bytes.lines {
      guard line.hasPrefix("data:") else { continue }
      let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
      if data == "[DONE]" {
        isDone = true
        break
      }
      guard let chunk = try? JSONValue(parsing: Data(data.utf8)).objectValue else { continue }
      if let error = chunk["error"]?.objectValue {
        throw ProviderError.streamInterrupted(error["message"]?.stringValue ?? "The model stopped.")
      }
      usage = chunk["usage"]?.objectValue ?? usage
      timings = chunk["timings"]?.objectValue ?? timings
      let choice = chunk["choices"]?.arrayValue?.first?.objectValue
      if choice?["finish_reason"]?.stringValue != nil { isDone = true }
      guard let text = choice?["delta"]?.objectValue?["content"]?.stringValue, !text.isEmpty
      else { continue }
      if first == nil { first = ContinuousClock.now - start }
      pieces += 1
      output.yield(.text(text))
    }
    try Task.checkCancellation()
    guard isDone else { throw ProviderError.streamInterrupted("The local model stopped early.") }
    let total = ContinuousClock.now - start
    let written = usage["completion_tokens"]?.intValue ?? pieces
    let seconds = (total - (first ?? total)) / .seconds(1)
    let details = usage["prompt_tokens_details"]?.objectValue
    output.yield(
      .finished(
        LocalGenerationStats(
          promptTokens: usage["prompt_tokens"]?.intValue ?? 0,
          cachedTokens: details?["cached_tokens"]?.intValue ?? timings["cache_n"]?.intValue ?? 0,
          outputTokens: written, timeToFirstToken: first ?? total,
          tokensPerSecond: timings["predicted_per_second"]?.doubleValue
            ?? (seconds > 0 ? Double(written) / seconds : 0))))
  }

  private func reach<T>(_ work: () async throws -> T) async throws -> T {
    do { return try await work() } catch let error as URLError where error.code != .cancelled {
      throw ProviderError.network("The local model doesn't answer.")
    }
  }

  private static func check(_ response: URLResponse, _ data: Data) throws {
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard status != 200 else { return }
    let body = try? JSONValue(parsing: data).objectValue?["error"]
    let message = body?.objectValue?["message"]?.stringValue ?? body?.stringValue ?? ""
    switch status {
    case 401, 403: throw ProviderError.invalidCredential
    case 404: throw ProviderError.modelUnavailable("The local server doesn't have this model.")
    case 503: throw ProviderError.localModelNotReady("The local model is still loading.")
    case 400 where message.contains("context") || message.contains("exceed"):
      throw ProviderError.contextTooLong
    default: throw ProviderError.server(status: status, message: String(message.prefix(200)))
    }
  }

  private static func json(_ message: LocalMessage) -> JSONValue {
    let parts = message.parts.map { part -> JSONValue in
      switch part {
      case .text(let text): return .object(["type": "text", "text": .string(text)])
      case .image(let image):
        let url = "data:\(image.format.mediaType);base64,\(image.data.base64EncodedString())"
        return .object([
          "type": "image_url", "image_url": .object(["url": .string(url)]),
        ])
      }
    }
    // Some servers understand a list of parts only from the user.
    if message.parts.count == 1, case .text(let text) = message.parts[0] {
      return .object(["role": .string(message.role.rawValue), "content": .string(text)])
    }
    return .object(["role": .string(message.role.rawValue), "content": .array(parts)])
  }
}
