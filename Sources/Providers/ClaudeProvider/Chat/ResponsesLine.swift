import Foundation
import WingsuitCore

/// Connections to OpenAI that stay open between requests (https://developers.openai.com/api/docs/guides/websocket-mode).
///
/// A request of its own takes the service half a second longer before it says anything, and it sends the whole conversation
/// with all its pictures again. Over an open line only what's new goes out. Each line carries one reply at a time.
actor ResponsesLines {
  /// There's no line to be had. The caller asks the other way.
  struct Unavailable: Error {}

  private final class Line {
    let socket: URLSessionWebSocketTask
    let openedAt = MonotonicTime.now()
    var usedAt = MonotonicTime.now()
    var isBusy = false
    /// The last reply on this line and what led to it, for as long as the conversation goes on.
    var last: (id: String, head: JSONValue, input: [JSONValue])?

    init(_ socket: URLSessionWebSocketTask) { self.socket = socket }
  }

  private let session: URLSession
  private var lines: [Line] = []
  private var keeper: Task<Void, Never>?
  private var isPreparing = false
  /// They end after an hour at the latest.
  private static let longest = Duration.seconds(50 * 60)
  private static let idle = Duration.seconds(10 * 60)

  init() {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.networkServiceType = .responsiveData
    configuration.timeoutIntervalForRequest = 60
    session = URLSession(configuration: configuration)
  }

  // MARK: Asking

  /// Has a line open, and has it read the instructions and tools, so the first reply starts at once.
  func prepare(_ body: JSONValue, at url: URL, token: String) async {
    let head = Self.head(of: body)
    let isReady = lines.contains { line in
      !line.isBusy && isFresh(line) && line.last?.head == head && line.last?.input.isEmpty == true
    }
    guard !isReady, !isPreparing else { return }
    isPreparing = true
    defer { isPreparing = false }
    var ahead = body.objectValue ?? [:]
    ahead["generate"] = false
    ahead["input"] = .array([])
    guard let events = try? ask(.object(ahead), at: url, token: token) else { return }
    do { for try await _ in events {} } catch {}
  }

  /// The events of one reply. A caller that stops listening ends it.
  func ask(_ body: JSONValue, at url: URL, token: String) throws
    -> AsyncThrowingStream<JSONValue, any Error>
  {
    let head = Self.head(of: body)
    let input = body["input"]?.arrayValue ?? []
    let free = lines.filter { !$0.isBusy && isFresh($0) }
    // The line that knows most of this conversation. One that has only read the instructions fits every new one.
    let known = free.filter { Self.news(in: input, after: $0.last, head) != nil }
      .max { ($0.last?.input.count ?? 0) < ($1.last?.input.count ?? 0) }
    let line =
      known ?? free.first { $0.last == nil } ?? (lines.count < 4 ? nil : free.first)
      ?? open(url, token)
    let isNew = line.last?.input.isEmpty ?? true
    line.isBusy = true
    line.usedAt = .now()
    var object = body.objectValue ?? [:]
    object["type"] = "response.create"
    object["stream"] = nil
    if let news = Self.news(in: input, after: line.last, head) {
      object["previous_response_id"] = .string(line.last?.id ?? "")
      object["input"] = .array(news)
    }
    let isContinued = object["previous_response_id"] != nil
    line.last = nil
    let text = String(decoding: JSONValue.object(object).serialized(), as: UTF8.self)
    return AsyncThrowingStream { output in
      let task = Task {
        do {
          try await listen(line, text, isContinued: isContinued) { event in
            if event["type"]?.stringValue == "response.completed",
              let id = event["response"]?["id"]?.stringValue
            {
              line.last = (id, head, input)
            }
            output.yield(event)
          }
          release(line)
          output.finish()
          // The next task finds one that's ready, too.
          if isNew, body["generate"] == nil { await prepare(body, at: url, token: token) }
        } catch {
          drop(line)
          output.finish(throwing: error)
        }
      }
      output.onTermination = { reason in
        if case .cancelled = reason { task.cancel() }
      }
    }
  }

  private func listen(
    _ line: Line, _ text: String, isContinued: Bool, _ take: (JSONValue) -> Void
  ) async throws {
    var hasAnswered = false
    let socket = line.socket
    try await withTaskCancellationHandler {
      do {
        try await socket.send(.string(text))
        while true {
          let message = try await socket.receive()
          let data =
            switch message {
            case .data(let data): data
            case .string(let text): Data(text.utf8)
            @unknown default: Data()
            }
          guard let event = try? JSONValue(parsing: data) else { continue }
          let kind = event["type"]?.stringValue ?? ""
          // It forgot what came before. Then everything goes out again, the other way.
          if kind == "error", isContinued, !hasAnswered { throw Unavailable() }
          hasAnswered = true
          take(event)
          if ["response.completed", "response.failed", "response.incomplete", "error"].contains(
            kind)
          {
            // After an error the service may hang up.
            if kind != "response.completed" { throw Ended() }
            return
          }
        }
      } catch let error where !hasAnswered && !Task.isCancelled && !(error is Ended) {
        throw Unavailable()
      }
    } onCancel: {
      socket.cancel(with: .goingAway, reason: nil)
    }
  }

  /// The reply is over, and so is the line.
  private struct Ended: Error {}

  // MARK: Lines

  private func open(_ url: URL, _ token: String) -> Line {
    var request = URLRequest(url: url)
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    request.setValue(AppIdentity.name, forHTTPHeaderField: "User-Agent")
    let socket = session.webSocketTask(with: request)
    socket.maximumMessageSize = 1 << 25
    socket.resume()
    let line = Line(socket)
    lines.append(line)
    keep()
    return line
  }

  private func isFresh(_ line: Line) -> Bool {
    line.socket.closeCode == .invalid && line.socket.state == .running
      && MonotonicTime.now() - line.openedAt < Self.longest
  }

  private func release(_ line: Line) {
    line.isBusy = false
    line.usedAt = .now()
  }

  private func drop(_ line: Line) {
    line.socket.cancel(with: .goingAway, reason: nil)
    lines.removeAll { $0 === line }
  }

  /// Notices lines that are dead before somebody needs them, and gives up those nobody uses.
  private func keep() {
    guard keeper == nil else { return }
    keeper = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(20))
        guard await self?.look() == true else { return }
      }
    }
  }

  private func look() -> Bool {
    for line in lines where !line.isBusy {
      if !isFresh(line) || MonotonicTime.now() - line.usedAt > Self.idle {
        drop(line)
      } else {
        line.socket.sendPing { [weak self] error in
          if error != nil { Task { await self?.dropDead() } }
        }
      }
    }
    if lines.isEmpty { keeper = nil }
    return !lines.isEmpty
  }

  private func dropDead() {
    for line in lines where !line.isBusy && !isFresh(line) { drop(line) }
  }

  func close() { for line in lines { drop(line) } }

  // MARK: What's new

  /// What has to be the same for a conversation to go on.
  private static func head(of body: JSONValue) -> JSONValue {
    .object([
      "model": body["model"] ?? .null, "instructions": body["instructions"] ?? .null,
      "tools": body["tools"] ?? .null,
    ])
  }

  /// The part of `input` the service hasn't seen: everything after what it was asked last and what it said to that itself.
  /// Nil when this isn't the same conversation.
  static func news(
    in input: [JSONValue], after last: (id: String, head: JSONValue, input: [JSONValue])?,
    _ head: JSONValue
  ) -> [JSONValue]? {
    guard let last, last.head == head, input.count > last.input.count,
      input.starts(with: last.input)
    else { return nil }
    let news = input.dropFirst(last.input.count).drop { item in
      switch item["type"]?.stringValue {
      case "reasoning", "function_call": true
      case "message": item["role"]?.stringValue == "assistant"
      default: false
      }
    }
    return news.isEmpty ? nil : Array(news)
  }
}
