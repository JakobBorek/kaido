import Darwin
import Foundation
import Synchronization
import WingsuitCore

/// A small HTTP/1.1 server on 127.0.0.1 that plays back what a test scripts, byte for byte.
///
/// Blocking sockets and one thread per connection give a script full control over which bytes leave
/// together, when, and how the connection ends. URLSession speaks HTTP/2 only over TLS, so it uses
/// HTTP/1.1 here.
package final class LoopbackServer: Sendable {
  package struct Request: Sendable {
    package var method: String
    package var path: String
    /// Names in lower case.
    package var headers: [String: String]
    package var body: Data
    /// Counts requests from 1, across all connections.
    package var number: Int
    /// Counts connections from 1.
    package var connection: Int
  }

  package enum Step: Sendable {
    case send([UInt8])
    case pause(Duration)
    /// Runs test code between two writes, e.g. to note the time.
    case run(@Sendable () -> Void)
    /// Ends the connection the regular way.
    case close
    /// Drops the connection with a TCP reset, like a crashed proxy.
    case reset
    /// Says nothing more until the client goes away.
    case hang
  }

  package typealias Script = @Sendable (Request) -> [Step]

  private struct State {
    var requests: [Request] = []
    var connections = 0
    var disconnects: [MonotonicTime] = []
    var isStopped = false
  }

  package let port: UInt16
  private let listener: Int32
  private let state = Mutex(State())
  private let script: Script

  package init(_ script: @escaping Script) throws {
    let listener = socket(AF_INET, SOCK_STREAM, 0)
    guard listener >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    Self.enable(SO_REUSEADDR, on: listener)
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = in_addr_t(0x7F00_0001).bigEndian
    var length = socklen_t(MemoryLayout<sockaddr_in>.size)
    let bound = withUnsafeMutablePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { generic in
        bind(listener, generic, length) == 0 && listen(listener, 64) == 0
          && getsockname(listener, generic, &length) == 0
      }
    }
    guard bound else {
      let code = errno
      Darwin.close(listener)
      throw POSIXError(.init(rawValue: code) ?? .EIO)
    }
    port = UInt16(bigEndian: address.sin_port)
    self.listener = listener
    self.script = script
    Thread.detachNewThread { [weak self] in
      while Self.waitForInput(on: listener, .milliseconds(50)) != .failed {
        guard let self, !self.isStopped else { break }
        self.acceptOne()
      }
      Darwin.close(listener)
    }
  }

  deinit { stop() }

  package var url: URL { URL(string: "http://127.0.0.1:\(port)")! }
  package var requests: [Request] { state.withLock { $0.requests } }
  /// How many connections clients have opened so far.
  package var connections: Int { state.withLock { $0.connections } }
  /// When clients closed a connection while a script was still running.
  package var disconnects: [MonotonicTime] { state.withLock { $0.disconnects } }
  private var isStopped: Bool { state.withLock { $0.isStopped } }

  package func stop() { state.withLock { $0.isStopped = true } }

  private func acceptOne() {
    var timeout = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
    guard poll(&timeout, 1, 0) == 1 else { return }
    let client = accept(listener, nil, nil)
    guard client >= 0 else { return }
    Self.enable(SO_NOSIGPIPE, on: client)
    var noDelay: Int32 = 1
    setsockopt(client, IPPROTO_TCP, TCP_NODELAY, &noDelay, socklen_t(MemoryLayout<Int32>.size))
    let connection = state.withLock { state in
      state.connections += 1
      return state.connections
    }
    Thread.detachNewThread { [weak self] in
      var pending: [UInt8] = []
      while let request = self?.readRequest(from: client, number: connection, pending: &pending) {
        guard let self, self.play(self.script(request), on: client) else { break }
      }
      Darwin.close(client)
    }
  }

  /// Plays the steps. False when the connection can't be used for another request.
  private func play(_ steps: [Step], on client: Int32) -> Bool {
    for step in steps {
      switch step {
      case .send(let bytes):
        guard Self.write(bytes, to: client) else {
          noteDisconnect()
          return false
        }
      case .pause(let duration):
        if Self.waitForInput(on: client, duration) != .timedOut {
          noteDisconnect()
          return false
        }
      case .run(let body): body()
      case .close: return false
      case .reset:
        var linger = linger(l_onoff: 1, l_linger: 0)
        setsockopt(client, SOL_SOCKET, SO_LINGER, &linger, socklen_t(MemoryLayout<linger>.size))
        return false
      case .hang:
        while !isStopped {
          if Self.waitForInput(on: client, .milliseconds(50)) != .timedOut {
            noteDisconnect()
            break
          }
        }
        return false
      }
    }
    return true
  }

  private func noteDisconnect() {
    state.withLock { $0.disconnects.append(.now()) }
  }

  private func readRequest(
    from client: Int32, number connection: Int, pending: inout [UInt8]
  ) -> Request? {
    let end = Array("\r\n\r\n".utf8)
    while pending.firstRange(of: end) == nil {
      guard !isStopped, Self.read(from: client, into: &pending) else { return nil }
    }
    guard let head = pending.firstRange(of: end) else { return nil }
    let lines = String(decoding: pending[..<head.lowerBound], as: UTF8.self)
      .components(separatedBy: "\r\n")
    let words = lines[0].split(separator: " ").map { String($0) }
    var headers: [String: String] = [:]
    for line in lines.dropFirst() {
      guard let colon = line.firstIndex(of: ":") else { continue }
      headers[line[..<colon].lowercased()] =
        line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
    }
    guard let length = Int(headers["content-length"] ?? "0"),
      (0...64 * 1024 * 1024).contains(length)
    else { return nil }
    while pending.count < head.upperBound + length {
      guard !isStopped, Self.read(from: client, into: &pending) else { return nil }
    }
    let body = Data(pending[head.upperBound..<head.upperBound + length])
    pending.removeFirst(head.upperBound + length)
    return state.withLock { state in
      let request = Request(
        method: words.first ?? "", path: words.count > 1 ? words[1] : "", headers: headers,
        body: body, number: state.requests.count + 1, connection: connection)
      state.requests.append(request)
      return request
    }
  }

  // MARK: Sockets

  private enum Readiness { case ready, timedOut, failed }

  private static func enable(_ option: Int32, on socket: Int32) {
    var on: Int32 = 1
    setsockopt(socket, SOL_SOCKET, option, &on, socklen_t(MemoryLayout<Int32>.size))
  }

  /// Waits until the peer sent something or went away.
  private static func waitForInput(on socket: Int32, _ duration: Duration) -> Readiness {
    let deadline = MonotonicTime.now() + duration
    while true {
      let left = max(0, deadline.milliseconds(since: .now()))
      // Waits of a few milliseconds have to be exact, and `poll` rounds to whole ones.
      if left > 0, left < 2 {
        usleep(useconds_t(left * 1000))
      }
      var descriptor = pollfd(fd: socket, events: Int16(POLLIN), revents: 0)
      let result = poll(&descriptor, 1, left < 2 ? 0 : Int32(left))
      if result > 0 { return .ready }
      if result < 0, errno != EINTR { return .failed }
      if MonotonicTime.now() >= deadline { return .timedOut }
    }
  }

  private static func read(from socket: Int32, into buffer: inout [UInt8]) -> Bool {
    var chunk = [UInt8](repeating: 0, count: 65_536)
    while true {
      let count = Darwin.read(socket, &chunk, chunk.count)
      if count > 0 {
        buffer.append(contentsOf: chunk[..<count])
        return true
      }
      if count == 0 || errno != EINTR { return false }
    }
  }

  private static func write(_ bytes: [UInt8], to socket: Int32) -> Bool {
    var sent = 0
    while sent < bytes.count {
      let count = bytes[sent...].withUnsafeBytes { Darwin.write(socket, $0.baseAddress, $0.count) }
      if count > 0 {
        sent += count
      } else if errno != EINTR {
        return false
      }
    }
    return true
  }
}

// MARK: - Responses

package extension LoopbackServer.Step {
  static func send(_ text: String) -> Self { .send(Array(text.utf8)) }

  /// One chunk of a chunked body.
  static func chunk(_ bytes: some Collection<UInt8>) -> Self {
    .send(Array("\(String(bytes.count, radix: 16))\r\n".utf8) + Array(bytes) + Array("\r\n".utf8))
  }

  static func chunk(_ text: String) -> Self { .chunk(Array(text.utf8)) }

  /// The end of a chunked body. The connection stays open for the next request.
  static let endOfBody = Self.send("0\r\n\r\n")

  static func head(_ status: Int, _ headers: [String: String]) -> Self {
    let lines = headers.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)\r\n" }
    return .send("HTTP/1.1 \(status) Status\r\n\(lines.joined())\r\n")
  }

  static let eventStreamHead = Self.head(
    200,
    [
      "content-type": "text/event-stream; charset=utf-8", "transfer-encoding": "chunked",
      "request-id": "req_test",
    ])
}

package extension [LoopbackServer.Step] {
  /// A whole event stream, cut into pieces of `size` bytes with a pause after each.
  static func eventStream(
    _ text: String, piecesOf size: Int = .max, pause: Duration = .zero
  ) -> Self {
    let bytes = Array<UInt8>(text.utf8)
    var steps: Self = [.eventStreamHead]
    var start = 0
    while start < bytes.count {
      let end = size < bytes.count - start ? start + size : bytes.count
      steps.append(.chunk(bytes[start..<end]))
      if pause > .zero { steps.append(.pause(pause)) }
      start = end
    }
    return steps + [.endOfBody]
  }

  static func json(_ status: Int, _ text: String, headers: [String: String] = [:]) -> Self {
    var all = headers
    all["content-type"] = all["content-type"] ?? "application/json"
    all["content-length"] = "\(text.utf8.count)"
    all["request-id"] = all["request-id"] ?? "req_test"
    return [.head(status, all), .send(text)]
  }

  /// An error the way the API reports it.
  static func apiError(
    _ status: Int, _ type: String, _ message: String = "Something went wrong", code: String? = nil,
    headers: [String: String] = [:]
  ) -> Self {
    var error: [String: JSONValue] = ["type": .string(type), "message": .string(message)]
    if let code { error["details"] = ["error_code": .string(code)] }
    let body: JSONValue = [
      "type": "error", "error": .object(error), "request_id": "req_test",
    ]
    return .json(status, body.jsonString, headers: headers)
  }
}
