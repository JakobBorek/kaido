import CryptoKit
import Foundation
import WingsuitCore

/// Finds out which models this key may use in fast mode (§2.22), and remembers it for a day.
///
/// The docs change, and access depends on the organization, so the API itself is asked with the
/// smallest possible request. A no is free. A yes costs about a hundredth of a cent.
actor FastMode {
  struct Answer: Codable, Hashable {
    var isSupported: Bool
    var date: Date
  }

  /// Models with a fast mode somewhere. No other one is ever asked about.
  static let models: Set<String> = [
    "claude-fable-5-2", "claude-mythos-5-2", "claude-opus-5-6", "claude-opus-5-5", "claude-opus-5",
  ]

  static let lifetime: TimeInterval = 24 * 60 * 60

  private let transport: any WireTransport
  private let secrets: any SecretStoring
  private let file: URL
  private let patience: Duration
  private let now: @Sendable () -> Date
  private var answers: [String: Answer]?
  private var probes: [String: Task<Bool?, Never>] = [:]

  /// - Parameter patience: How long the very first request may wait for the answer.
  init(
    transport: any WireTransport, secrets: any SecretStoring, file: URL,
    patience: Duration = .seconds(1), now: @escaping @Sendable () -> Date = { Date() }
  ) {
    self.transport = transport
    self.secrets = secrets
    self.file = file
    self.patience = patience
    self.now = now
  }

  /// The beta header some models still need.
  static func headers(for model: String) -> [String: String] {
    model == "claude-opus-5" ? ["anthropic-beta": "fast-mode-2026-02-01"] : [:]
  }

  func isSupported(by model: String) async -> Bool {
    guard Self.models.contains(model), let owner = fingerprint() else { return false }
    let id = "\(owner)/\(model)"
    if let answer = loadedAnswers()[id] {
      let age = now().timeIntervalSince(answer.date)
      if age < 0 || age > Self.lifetime { _ = probe(model, id: id) }
      return answer.isSupported
    }
    let probe = probe(model, id: id)
    return await Self.value(of: probe, within: patience) ?? false
  }

  // MARK: Asking

  private func probe(_ model: String, id: String) -> Task<Bool?, Never> {
    if let running = probes[id] { return running }
    let task = Task {
      let isSupported = await ask(model)
      probes[id] = nil
      if let isSupported { remember(isSupported, id: id) }
      return isSupported
    }
    probes[id] = task
    return task
  }

  /// Nil when the reply says nothing about fast mode, e.g. without a network.
  private func ask(_ model: String) async -> Bool? {
    let body: JSONValue = [
      "model": .string(model), "max_tokens": 1, "speed": "fast", "stream": true,
      "messages": [["role": "user", "content": "Hi"]],
    ]
    let request = WireRequest(
      path: "/v1/messages", headers: Self.headers(for: model), body: body.serialized())
    do {
      for try await event in transport.stream(request) {
        let usage = event.data["message"]?["usage"] ?? event.data["usage"]
        // Some models accept the field and still run at normal speed.
        if let speed = usage?["speed"]?.stringValue { return speed == "fast" }
      }
      return Task.isCancelled ? nil : false
    } catch let error as ProviderError {
      switch error {
      case .badRequest, .modelUnavailable, .dataRetentionRequired, .server(400..<500, _):
        return false
      default: return nil
      }
    } catch {
      return nil
    }
  }

  private static func value(of task: Task<Bool?, Never>, within limit: Duration) async -> Bool? {
    let (results, continuation) = AsyncStream.makeStream(of: Bool?.self)
    let answer = Task { continuation.yield(await task.value) }
    let deadline = Task {
      try? await Task.sleep(for: limit)
      continuation.yield(nil)
    }
    defer {
      answer.cancel()
      deadline.cancel()
    }
    for await result in results { return result }
    return nil
  }

  // MARK: Remembering

  /// Access belongs to the key's organization, so a new key needs a new answer. Only a short part of
  /// a one-way hash is stored. It can't be turned back into the key.
  private func fingerprint() -> String? {
    guard let key = try? secrets.read(.claudeAPIKey) else { return nil }
    return SHA256.hash(data: Data(key.utf8)).prefix(8)
      .map { String($0 >> 4, radix: 16) + String($0 & 15, radix: 16) }.joined()
  }

  private func loadedAnswers() -> [String: Answer] {
    if let answers { return answers }
    let saved = (try? Data(contentsOf: file))
      .flatMap { try? JSONDecoder().decode([String: Answer].self, from: $0) }
    answers = saved ?? [:]
    return answers ?? [:]
  }

  private func remember(_ isSupported: Bool, id: String) {
    var known = loadedAnswers()
    let previous = known[id]
    known[id] = Answer(isSupported: isSupported, date: now())
    if let data = try? JSONEncoder().encode(known) { try? data.write(to: file, options: .atomic) }
    // A yes after a no counts from the next launch on. Changing the model in the middle of a task
    // would throw away its prompt cache.
    if previous?.isSupported == false { known[id]?.isSupported = false }
    answers = known
  }
}
