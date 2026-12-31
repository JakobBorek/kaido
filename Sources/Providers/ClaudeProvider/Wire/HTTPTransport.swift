import Foundation
import Synchronization
import WingsuitCore

/// Talks to the Claude API over one warm HTTP/2 connection.
///
/// URLSession shares a connection between all requests to a host, also when several start at once.
/// Opening one takes about 60 ms plus a round trip, so `warmUp` does that before the user has
/// finished speaking. Events are parsed in the delegate callback that delivers their bytes:
/// `URLSession.bytes` hands them over about a millisecond later.
final class HTTPTransport: WireTransport {
  struct Options: Sendable {
    /// How long the server may be silent. While it works it sends a ping at least every 30 seconds.
    var idleTimeout = Duration.seconds(60)
    /// How long it may take until the server says anything at all. It answers within seconds, before the model has begun to write. A connection
    /// that died while the Mac changed networks says nothing for a minute.
    var headTimeout = Duration.seconds(15)
    /// How long a whole reply may take.
    var replyTimeout = Duration.seconds(600)
    var retries = RetryPolicy()
    /// For how long an unused connection counts as open. The API closes idle ones after about four
    /// minutes.
    var connectionLifetime = Duration.seconds(90)
    /// The local benchmark timestamps the handoff to URLSession, before any server delay.
    var willSend: (@Sendable (MonotonicTime) -> Void)?
  }

  static let apiVersion = "2026-10-21"

  private struct Connection {
    var session: URLSession
    var lastUse: MonotonicTime?
    var sleepAtLastUse: Duration
    var warmingUp: Task<Void, any Error>?
  }

  private let secrets: any SecretStoring
  private let endpoint: APIEndpoint
  private let options: Options
  private let clock: any Clock<Duration>
  private let timeAsleep: @Sendable () -> Duration
  private let connection: Mutex<Connection>

  /// - Parameters:
  ///   - clock: Times the waits between attempts.
  ///   - timeAsleep: How long the Mac has slept in total. No connection survives sleep.
  init(
    secrets: any SecretStoring, endpoint: APIEndpoint = .anthropic, options: Options = Options(),
    clock: any Clock<Duration> = ContinuousClock(),
    timeAsleep: @escaping @Sendable () -> Duration = HTTPTransport.timeAsleep
  ) {
    self.secrets = secrets
    self.endpoint = endpoint
    self.options = options
    self.clock = clock
    self.timeAsleep = timeAsleep
    connection = Mutex(
      Connection(session: Self.makeSession(options), sleepAtLastUse: timeAsleep()))
  }

  deinit { connection.withLock { $0.session.finishTasksAndInvalidate() } }

  // MARK: WireTransport

  /// Asks for one entry of the free model list, which also shows early that a key was revoked. Does
  /// nothing while the connection is in use or was a moment ago.
  func warmUp() async throws {
    let task: Task<Void, any Error>? = connection.withLock { connection in
      if let running = connection.warmingUp { return running }
      if let lastUse = connection.lastUse, !hasSlept(since: connection),
        MonotonicTime.now() - lastUse < options.connectionLifetime
      {
        return nil
      }
      let task = Task {
        defer { self.connection.withLock { $0.warmingUp = nil } }
        do {
          _ = try await self.fetch(
            path: "/v1/models?limit=1", headers: [:], apiKey: self.apiKey(), retries: .never)
        } catch let error as ProviderError where error.isTransient && self.isWarm {
          // The server answered, if only to say it's busy. The connection is open.
        }
      }
      connection.warmingUp = task
      return task
    }
    try await task?.value
  }

  func stream(_ request: WireRequest) -> AsyncThrowingStream<WireEvent, any Error> {
    AsyncThrowingStream { continuation in
      let work = Task(priority: .userInitiated) {
        do {
          try await self.retrying(self.options.retries) { session in
            var post = try self.request(
              request.path, headers: request.headers, apiKey: self.apiKey())
            post.httpMethod = "POST"
            post.httpBody = request.body
            post.setValue("application/json", forHTTPHeaderField: "Content-Type")
            post.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            // Decompression would hold events back until a block is full.
            post.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
            let reply = StreamedReply(
              deliver: { continuation.yield($0) }, onUse: { self.noteUse(of: session) })
            try await reply.receive(
              session.dataTask(with: post), willSend: self.options.willSend,
              within: self.options.headTimeout)
          }
          continuation.finish()
        } catch {
          continuation.finish(throwing: error)
        }
      }
      // Runs in the thread that cancels, all the way down to the socket.
      continuation.onTermination = { _ in work.cancel() }
    }
  }

  func fetch(path: String, headers: [String: String]) async throws -> JSONValue {
    try await fetch(path: path, headers: headers, apiKey: apiKey(), retries: options.retries)
  }

  func send(_ request: WireRequest) async throws -> JSONValue {
    try await retrying(.never) { session in
      var post = try self.request(request.path, headers: request.headers, apiKey: self.apiKey())
      post.httpMethod = "POST"
      post.httpBody = request.body
      post.setValue("application/json", forHTTPHeaderField: "Content-Type")
      let (body, response) = try await session.data(for: post, delegate: NoRedirects.shared)
      self.noteUse(of: session)
      guard let response = response as? HTTPURLResponse else { throw WireFailure.unexpectedReply }
      guard response.statusCode == 200 else { throw response.failure(body: body) }
      guard let value = try? JSONReader.parse(body) else { throw WireFailure.unexpectedReply }
      return value
    }
  }

  private func fetch(
    path: String, headers: [String: String], apiKey: String, retries: RetryPolicy
  ) async throws -> JSONValue {
    try await retrying(retries) { session in
      let request = try self.request(path, headers: headers, apiKey: apiKey)
      let (body, response) = try await session.data(for: request, delegate: NoRedirects.shared)
      self.noteUse(of: session)
      guard let response = response as? HTTPURLResponse else { throw WireFailure.unexpectedReply }
      guard response.statusCode == 200 else { throw response.failure(body: body) }
      guard let value = try? JSONReader.parse(body) else { throw WireFailure.unexpectedReply }
      return value
    }
  }

  // MARK: Requests

  private func apiKey() throws(ProviderError) -> String {
    let stored: String?
    do {
      stored = try secrets.read(.claudeAPIKey)
    } catch {
      Log.provider.error(
        "Reading the API key failed: \(error.localizedDescription, privacy: .public)")
      throw .missingCredential
    }
    let key = stored?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !key.isEmpty else { throw .missingCredential }
    // Anything else can't be part of a header, so it was never a key.
    guard key.utf8.allSatisfy({ (0x21...0x7E).contains($0) }) else { throw .invalidCredential }
    return key
  }

  private func request(
    _ path: String, headers: [String: String], apiKey: String
  ) throws -> URLRequest {
    var request = URLRequest(url: try endpoint.url(for: path))
    for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
    request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
    request.setValue(Self.apiVersion, forHTTPHeaderField: "anthropic-version")
    return request
  }

  /// Runs `attempt` until it succeeds, fails for good or the policy gives up. Throws `ProviderError`.
  private func retrying<Value>(
    _ policy: RetryPolicy, _ attempt: (URLSession) async throws -> Value
  ) async throws -> Value {
    let start = MonotonicTime.now()
    var count = 1
    while true {
      let session = currentSession()
      let failure: WireFailure
      do {
        return try await attempt(session)
      } catch let error as WireFailure {
        failure = error
      } catch let error as ProviderError {
        throw error
      } catch {
        try Task.checkCancellation()
        failure = WireFailure(error, hasStarted: false)
      }
      try Task.checkCancellation()
      if failure.brokeConnection { replace(session) }
      let delay = policy.delay(
        after: failure, attempt: count, elapsed: .now() - start, random: .random(in: 0...1))
      guard let delay else { throw failure.error }
      Log.provider.notice("Attempt \(count) failed, next one in \(delay.milliseconds) ms")
      if delay > .zero { try await clock.sleep(for: delay) }
      count += 1
    }
  }

  // MARK: Connection

  /// Every callback runs here, one after the other. It lives as long as the process, because an
  /// operation queue doesn't retain it and a session may outlast its transport.
  private static let callbacks = DispatchQueue(
    label: "\(AppIdentity.bundleID).claude", qos: .userInteractive)

  private static func makeSession(_ options: Options) -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.urlCache = nil
    configuration.httpCookieStorage = nil
    configuration.waitsForConnectivity = false
    configuration.networkServiceType = .responsiveData
    configuration.timeoutIntervalForRequest = options.idleTimeout.seconds
    configuration.timeoutIntervalForResource = options.replyTimeout.seconds
    configuration.httpAdditionalHeaders = [
      "User-Agent": AppIdentity.name,
      // The system would send the user's languages.
      "Accept-Language": "en",
    ]
    let queue = OperationQueue()
    queue.maxConcurrentOperationCount = 1
    queue.underlyingQueue = callbacks
    return URLSession(configuration: configuration, delegate: nil, delegateQueue: queue)
  }

  private func currentSession() -> URLSession {
    connection.withLock { connection in
      if connection.lastUse != nil, hasSlept(since: connection) { renew(&connection) }
      return connection.session
    }
  }

  private func hasSlept(since connection: Connection) -> Bool {
    timeAsleep() - connection.sleepAtLastUse > .seconds(1)
  }

  /// Leaves a broken connection behind. Requests still running on it may finish.
  private func replace(_ session: URLSession) {
    connection.withLock { connection in
      if connection.session === session { renew(&connection) }
    }
  }

  private func renew(_ connection: inout Connection) {
    connection.session.finishTasksAndInvalidate()
    connection.session = Self.makeSession(options)
    connection.lastUse = nil
    connection.sleepAtLastUse = timeAsleep()
  }

  private func noteUse(of session: URLSession) {
    let asleep = timeAsleep()
    connection.withLock { connection in
      guard connection.session === session else { return }
      connection.lastUse = .now()
      connection.sleepAtLastUse = asleep
    }
  }

  private var isWarm: Bool { connection.withLock { $0.lastUse != nil } }

  /// How long the Mac has slept since it started: one clock stops during sleep, the other doesn't.
  static func timeAsleep() -> Duration {
    let awake = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    let total = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)
    return .nanoseconds(total - min(total, awake))
  }
}

extension HTTPURLResponse {
  fileprivate func failure(body: Data) -> WireFailure {
    guard statusCode >= 400 else { return .unexpectedReply }
    let error = APIError(
      status: statusCode, headers: { self.value(forHTTPHeaderField: $0) }, body: body)
    // The message can quote the request, so only its kind is logged.
    Log.provider.error(
      """
      HTTP \(self.statusCode) \(error.type ?? "-", privacy: .public) \
      \(error.code ?? "-", privacy: .public) \(error.requestID ?? "-", privacy: .public)
      """)
    return error.failure
  }
}

/// The API never redirects. Following one would send the key and the screen to someone else.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
  static let shared = NoRedirects()

  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}

/// Receives one streamed response. URLSession makes all calls on the session's serial queue, so the
/// events stay in order.
private final class StreamedReply: NSObject, URLSessionDataDelegate {
  private struct State {
    var decoder = EventStreamDecoder()
    var response: HTTPURLResponse?
    var isEventStream = false
    /// What came instead of events.
    var body = Data()
    var end: CheckedContinuation<Void, any Error>?
  }

  private static let longestErrorBody = 1 << 16

  private let state = Mutex(State())
  private let deliver: @Sendable (WireEvent) -> Void
  private let onUse: @Sendable () -> Void

  init(deliver: @escaping @Sendable (WireEvent) -> Void, onUse: @escaping @Sendable () -> Void) {
    self.deliver = deliver
    self.onUse = onUse
  }

  /// Returns once the reply is complete. Throws `WireFailure`.
  func receive(
    _ task: URLSessionDataTask, willSend: (@Sendable (MonotonicTime) -> Void)?,
    within limit: Duration
  ) async throws {
    task.delegate = self
    let watch = Task { [weak self] in
      try await Task.sleep(for: limit)
      guard let self, self.state.withLock({ $0.response == nil }) else { return }
      self.finish(.failure(WireFailure.broken("Claude didn't answer in time.", hasStarted: false)))
      task.cancel()
    }
    defer { watch.cancel() }
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        state.withLock { $0.end = continuation }
        willSend?(.now())
        task.resume()
      }
    } onCancel: {
      task.cancel()
    }
  }

  private func finish(_ result: Result<Void, any Error>) {
    let end = state.withLock { state in
      defer { state.end = nil }
      return state.end
    }
    end?.resume(with: result)
  }

  func urlSession(
    _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
  ) {
    onUse()
    state.withLock { state in
      state.response = response as? HTTPURLResponse
      state.isEventStream =
        state.response?.statusCode == 200 && response.mimeType == "text/event-stream"
    }
    completionHandler(.allow)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    let time = MonotonicTime.now()
    let result: Result<Void, any Error>? = state.withLock { state in
      guard state.end != nil else { return nil }
      guard state.isEventStream else {
        state.body.append(data.prefix(Self.longestErrorBody - state.body.count))
        return nil
      }
      do {
        try state.decoder.receive(data, at: time, deliver: deliver)
        // The reply is complete. Waiting for the server to close its side would only cost time.
        return state.decoder.isComplete ? .success(()) : nil
      } catch {
        return .failure(error)
      }
    }
    guard let result else { return }
    finish(result)
    if case .failure = result { dataTask.cancel() }
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?
  ) {
    onUse()
    let (response, body, isEventStream, hasStarted) = state.withLock {
      ($0.response, $0.body, $0.isEventStream, $0.decoder.hasStarted)
    }
    if let error {
      finish(.failure(WireFailure(error, hasStarted: hasStarted)))
    } else if isEventStream {
      finish(
        .failure(
          WireFailure.broken("Claude's reply stopped in the middle.", hasStarted: hasStarted)))
    } else {
      finish(.failure(response?.failure(body: body) ?? .unexpectedReply))
    }
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }
}
