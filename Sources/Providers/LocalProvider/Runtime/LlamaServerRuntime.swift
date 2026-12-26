import Darwin
import Foundation
import Synchronization
import WingsuitCore

/// Runs the bundled llama-server. It listens only on this Mac, on a port the system picks, and
/// answers only whoever knows a password that is new each time.
public actor LlamaServerRuntime: LocalRuntime, Reachable {
  private struct Running {
    var process: Process
    /// Held open as long as Wingsuit lives. When it closes, for whatever reason, the server ends.
    var lifeline: Pipe
    var server: ChatServer
    var pid: Int32
    var key: String
  }

  private let binary: URL
  private let options: [String]
  private let startLimit: Duration
  private var running: Running?
  private var loading: Task<Running, any Error>?
  private var generation = 0
  private nonisolated let loaded = Mutex(false)

  public init(binary: URL) {
    self.init(binary: binary, options: Self.standardOptions, startLimit: .seconds(120))
  }

  init(binary: URL, options: [String], startLimit: Duration) {
    self.binary = binary
    self.options = options
    self.startLimit = startLimit
  }

  /// Measured on an M1 Pro with 16 GB, see docs/progress/local.md.
  static let standardOptions = [
    "--ctx-size", "16384", "--parallel", "1", "--flash-attn", "on", "--no-context-shift",
    "--cache-ram", "0", "--no-slots", "--no-webui", "--offline", "--jinja",
    // From one step to the next most of the page stays the same. Holo's memory can't go back without a saved point, so it read everything
    // again; with one every 256 tokens (research/llama/checkpoints.patch) only from where the page has changed. 50 MB each.
    "--checkpoint-min-step", "256", "--ctx-checkpoints", "6",
  ]

  /// The one inside the app.
  public static func bundled(in bundle: Bundle = .main) -> URL? {
    let url = bundle.bundleURL.appending(path: "Contents/Helpers/llama-server")
    return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
  }

  public nonisolated var isLoaded: Bool { loaded.withLock { $0 } }

  public func load(_ model: LocalModelSpec, at folder: URL, adapters: [URL]) async throws {
    let key = ([model.id, model.revision, folder.path] + adapters.map(\.path))
      .joined(separator: "\n")
    if let running, running.key == key, running.process.isRunning { return }
    await unload()
    let ticket = generation
    let work = Task { try await start(model, at: folder, adapters: adapters, key: key) }
    loading = work
    let result: Running
    do {
      result = try await withTaskCancellationHandler {
        try await work.value
      } onCancel: {
        work.cancel()
      }
    } catch {
      if ticket == generation { loading = nil }
      throw error
    }
    guard ticket == generation else {
      Self.end(result)
      throw CancellationError()
    }
    loading = nil
    running = result
    loaded.withLock { $0 = true }
  }

  public func unload() async {
    generation += 1
    loaded.withLock { $0 = false }
    loading?.cancel()
    loading = nil
    if let running { Self.end(running) }
    running = nil
  }

  public nonisolated func generate(
    _ request: LocalGenerationRequest
  ) -> AsyncThrowingStream<LocalGenerationEvent, any Error> {
    AsyncThrowingStream { output in
      let work = Task {
        do {
          for try await event in try await self.server().generate(request) { output.yield(event) }
          output.finish()
        } catch {
          output.finish(throwing: error)
        }
      }
      output.onTermination = { _ in work.cancel() }
    }
  }

  public func residentMegabytes() async -> Int? {
    guard let running, running.process.isRunning else { return nil }
    var info = rusage_info_v4()
    let result = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
        proc_pid_rusage(running.pid, RUSAGE_INFO_V4, $0)
      }
    }
    return result == 0 ? Int(info.ri_phys_footprint / 1_000_000) : nil
  }

  func place() throws -> (base: URL, key: String?) {
    let server = try server()
    return (server.base, server.token)
  }

  private func server() throws -> ChatServer {
    guard let running, running.process.isRunning else {
      loaded.withLock { $0 = false }
      throw ProviderError.localModelNotReady("The local model isn't running.")
    }
    return running.server
  }

  // MARK: The process

  /// Starts the server and ends it when the lifeline breaks, even if Wingsuit was killed.
  private static let guardian = """
    exec 3<&0
    "$0" "$@" 3<&- </dev/null &
    server=$!
    echo "pid $server" >&2
    { read -r _ <&3; kill -9 $server 2>/dev/null; } &
    watcher=$!
    wait $server
    status=$?
    kill -9 $watcher 2>/dev/null
    exit $status
    """

  private func start(
    _ model: LocalModelSpec, at folder: URL, adapters: [URL], key: String
  ) async throws -> Running {
    let files = model.files.filter { !model.addOns.contains($0) }.map {
      folder.appending(path: $0.path)
    }
    guard let weights = files.first(where: { !$0.lastPathComponent.contains("mmproj") }),
      let vision = files.first(where: { $0.lastPathComponent.contains("mmproj") }),
      files.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) })
    else { throw ProviderError.localModelNotReady("The local model isn't completely installed.") }
    let token = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }
      .joined()
    var arguments = [
      "--model", weights.path, "--mmproj", vision.path, "--host", "127.0.0.1", "--port", "0",
    ]
    if !adapters.isEmpty {
      arguments += ["--lora", adapters.map(\.path).joined(separator: ",")]
    }
    let process = Process()
    process.executableURL = URL(filePath: "/bin/sh")
    // The later ones win. What two of them have read is kept apart, so that each request finds its page read ahead.
    let more =
      adapters.count > 1
      ? [
        "--parallel", "\(adapters.count)", "--kv-unified", "--ctx-size", "24576",
        "--ctx-checkpoints", "4", "--lora-init-without-apply",
      ] : []
    process.arguments = ["-c", Self.guardian, binary.path] + arguments + options + more
    // Not among the arguments: other programs can read those.
    process.environment = ["LLAMA_API_KEY": token, "HOME": NSTemporaryDirectory()]
    let lifeline = Pipe()
    let log = Pipe()
    process.standardInput = lifeline
    process.standardOutput = log
    process.standardError = log
    let reader = StartReader()
    log.fileHandleForReading.readabilityHandler = { handle in
      let data = handle.availableData
      if data.isEmpty {
        handle.readabilityHandler = nil
        reader.end()
      } else {
        reader.read(data)
      }
    }
    try process.run()
    do {
      let started = try await reader.wait(atMost: startLimit)
      guard let base = URL(string: "http://127.0.0.1:\(started.port)/v1") else {
        throw ProviderError.localModelNotReady("The local model couldn't be started.")
      }
      let server = try ChatServer(base: base, token: token, model: model.id)
      let deadline = ContinuousClock.now + startLimit
      while !(await server.isHealthy()) {
        try Task.checkCancellation()
        guard process.isRunning, ContinuousClock.now < deadline else {
          throw ProviderError.localModelNotReady("The local model couldn't be loaded.")
        }
        try await Task.sleep(for: .milliseconds(100))
      }
      return Running(
        process: process, lifeline: lifeline, server: server, pid: started.pid, key: key)
    } catch {
      try? lifeline.fileHandleForWriting.close()
      throw error
    }
  }

  private static func end(_ running: Running) {
    try? running.lifeline.fileHandleForWriting.close()
  }
}

/// Finds the process ID and the port in what the server prints while it starts. Nothing it prints is
/// kept or logged: it can contain parts of a request.
private final class StartReader: Sendable {
  private struct State {
    var text = ""
    var pid: Int32?
    var port: Int?
    var hasEnded = false
    var waiter: CheckedContinuation<(pid: Int32, port: Int), any Error>?
  }
  private let state = Mutex(State())

  func read(_ data: Data) {
    settle { state in
      guard state.pid == nil || state.port == nil else { return }
      state.text = String((state.text + String(decoding: data, as: UTF8.self)).suffix(4000))
      if let match = state.text.firstMatch(of: /pid (\d+)\n/) { state.pid = Int32(match.1) }
      if let match = state.text.firstMatch(of: /listening on http:\/\/127\.0\.0\.1:(\d+)/),
        state.text[match.range.upperBound...].contains("\n")
      {
        state.port = Int(match.1)
      }
    }
  }

  func end() { settle { $0.hasEnded = true } }

  func wait(atMost limit: Duration) async throws -> (pid: Int32, port: Int) {
    let timer = Task {
      try await Task.sleep(for: limit)
      end()
    }
    defer { timer.cancel() }
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { next in settle { $0.waiter = next } }
    } onCancel: {
      end()
    }
  }

  private func settle(_ change: (inout State) -> Void) {
    let (waiter, result) = state.withLock { state in
      change(&state)
      guard let waiter = state.waiter else {
        return (
          nil as CheckedContinuation<(pid: Int32, port: Int), any Error>?, nil as (Int32, Int)?
        )
      }
      if let pid = state.pid, let port = state.port {
        state.waiter = nil
        return (waiter, (pid, port))
      }
      guard state.hasEnded else { return (nil, nil) }
      state.waiter = nil
      return (waiter, nil)
    }
    guard let waiter else { return }
    if let result {
      waiter.resume(returning: (pid: result.0, port: result.1))
    } else {
      waiter.resume(
        throwing: Task.isCancelled
          ? CancellationError()
          : ProviderError.localModelNotReady("The local model couldn't be started."))
    }
  }
}
