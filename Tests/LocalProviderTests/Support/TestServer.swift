import Foundation
import Network
import Synchronization
import WingsuitMocks

/// A small web server on this Mac, for everything a real one can do wrong.
final class TestServer: Sendable {
  struct Request: Sendable {
    var method: String
    var path: String
    var headers: [String: String]
    var body: Data

    var rangeStart: Int? {
      headers["range"].flatMap { $0.split(whereSeparator: { "=-".contains($0) }).last }
        .flatMap { Int($0) }
    }
  }

  struct Reply: Sendable {
    var status = 200
    var headers: [String: String] = [:]
    /// Sent one after the other, with a pause between them.
    var chunks: [Data] = []
    var pause = Duration.zero
    /// Announces more than it sends, then hangs up.
    var breaksOff = false
    /// Hangs up only when this returns. What the system hasn't handed over by then is lost.
    var beforeBreaking: @Sendable () async -> Void = {}
    /// Never answers. The connection stays open.
    var isSilent = false

    static func data(_ data: Data, status: Int = 200, headers: [String: String] = [:]) -> Reply {
      Reply(status: status, headers: headers, chunks: [data])
    }
    static func json(_ text: String, status: Int = 200) -> Reply {
      data(Data(text.utf8), status: status, headers: ["Content-Type": "application/json"])
    }
  }

  let requests = Locked<[Request]>([])
  private let listener: NWListener
  private let queue = DispatchQueue(label: "test.server")
  private let handler: @Sendable (Request, Int) async -> Reply

  /// The handler gets each request and how many came before it.
  init(_ handler: @escaping @Sendable (Request, Int) async -> Reply) async throws {
    self.handler = handler
    let settings = NWParameters.tcp
    settings.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    listener = try NWListener(using: settings)
    let ready = AsyncStream<Void>.makeStream()
    listener.stateUpdateHandler = { if case .ready = $0 { ready.continuation.finish() } }
    listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
    listener.start(queue: queue)
    for await _ in ready.stream {}
  }

  deinit { listener.cancel() }

  var port: Int { Int(listener.port?.rawValue ?? 0) }
  func url(_ path: String) -> URL { URL(string: "http://127.0.0.1:\(port)/\(path)")! }

  private func serve(_ connection: NWConnection) {
    connection.start(queue: queue)
    read(connection, Data())
  }

  private func read(_ connection: NWConnection, _ buffer: Data) {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) {
      [self] data, _, end, _ in
      let buffer = buffer + (data ?? Data())
      if let request = Self.parse(buffer) {
        let count = requests.update { list in
          list.append(request)
          return list.count - 1
        }
        Task { await self.answer(request, count, connection) }
      } else if end {
        connection.cancel()
      } else {
        read(connection, buffer)
      }
    }
  }

  private func answer(_ request: Request, _ count: Int, _ connection: NWConnection) async {
    let reply = await handler(request, count)
    if reply.isSilent { return }
    var headers = reply.headers
    let length = reply.chunks.reduce(0) { $0 + $1.count } + (reply.breaksOff ? 1000 : 0)
    headers["Content-Length"] = headers["Content-Length"] ?? String(length)
    headers["Connection"] = "close"
    let head =
      "HTTP/1.1 \(reply.status) Test\r\n"
      + headers.map { "\($0): \($1)\r\n" }.joined() + "\r\n"
    await send(Data(head.utf8), on: connection)
    for chunk in reply.chunks {
      if reply.pause > .zero { try? await Task.sleep(for: reply.pause) }
      await send(chunk, on: connection)
    }
    if reply.breaksOff { await reply.beforeBreaking() }
    connection.send(
      content: nil, contentContext: .finalMessage, isComplete: true,
      completion: .contentProcessed { _ in connection.cancel() })
  }

  private func send(_ data: Data, on connection: NWConnection) async {
    await withCheckedContinuation { next in
      connection.send(content: data, completion: .contentProcessed { _ in next.resume() })
    }
  }

  private static func parse(_ data: Data) -> Request? {
    guard let split = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
    let lines = String(decoding: data[..<split.lowerBound], as: UTF8.self)
      .components(separatedBy: "\r\n")
    let first = lines[0].split(separator: " ")
    guard first.count >= 2 else { return nil }
    var headers: [String: String] = [:]
    for line in lines.dropFirst() {
      guard let colon = line.firstIndex(of: ":") else { continue }
      headers[line[..<colon].lowercased()] = line[line.index(after: colon)...]
        .trimmingCharacters(in: .whitespaces)
    }
    let body = data[split.upperBound...]
    guard body.count >= Int(headers["content-length"] ?? "0") ?? 0 else { return nil }
    return Request(
      method: String(first[0]), path: String(first[1].dropFirst()), headers: headers,
      body: Data(body))
  }
}
