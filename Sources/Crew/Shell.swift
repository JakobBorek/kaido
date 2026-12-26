import Darwin
import Foundation

/// Runs a program and waits for it, with a limit on its time and on what it may print.
enum Shell {
  struct Result: Sendable {
    var code: Int32
    var output: String
    var isTimedOut = false
    var isGood: Bool { code == 0 && !isTimedOut }
    /// The end is where a test says what went wrong.
    func tail(_ most: Int = 4000) -> String {
      output.count > most ? "…" + output.suffix(most) : output
    }
  }

  static func run(
    _ program: String, _ arguments: [String], in folder: URL? = nil,
    environment: [String: String]? = nil, limit: Duration = .seconds(60)
  ) async throws -> Result {
    // A file takes everything at once. A pipe that nobody empties would stop the program.
    let log = FileManager.default.temporaryDirectory.appending(path: "crew-\(UUID().uuidString)")
    FileManager.default.createFile(atPath: log.path, contents: nil)
    defer { try? FileManager.default.removeItem(at: log) }
    let sink = try FileHandle(forWritingTo: log)
    defer { try? sink.close() }
    let process = Process()
    process.executableURL = URL(filePath: program)
    process.arguments = arguments
    process.currentDirectoryURL = folder
    if let environment { process.environment = environment }
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = sink
    process.standardError = sink
    let box = Box(process)
    try await withTaskCancellationHandler {
      try await withThrowingTaskGroup(of: Void.self) { group in
        group.addTask {
          try await withCheckedThrowingContinuation { continuation in
            box.process.terminationHandler = { _ in continuation.resume() }
            do { try box.run() } catch {
              box.process.terminationHandler = nil
              continuation.resume(throwing: error)
            }
          }
        }
        group.addTask {
          try await Task.sleep(for: limit)
          box.end(isTimedOut: true)
        }
        // After the limit this is the second one, and the group still waits until the program is gone.
        try await group.next()
        group.cancelAll()
      }
    } onCancel: {
      box.end()
    }
    try Task.checkCancellation()
    let output = String(decoding: (try? Data(contentsOf: log)) ?? Data(), as: UTF8.self)
    return Result(code: process.terminationStatus, output: output, isTimedOut: box.isTimedOut)
  }

  /// A program that goes on running, such as a server, until it's ended.
  static func start(
    _ program: String, _ arguments: [String], in folder: URL, environment: [String: String]
  ) throws -> Running {
    let process = Process()
    process.executableURL = URL(filePath: program)
    process.arguments = arguments
    process.currentDirectoryURL = folder
    process.environment = environment
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    return Running(box: Box(process))
  }

  struct Running: Sendable {
    fileprivate let box: Box
    var isAlive: Bool { box.process.isRunning }
    func end() { box.end() }
  }

  /// `npm run dev` starts others that start others. All of them have to go.
  fileprivate static func family(of pid: pid_t) -> [pid_t] {
    var found = [pid_t](repeating: 0, count: 256)
    let bytes = Int32(found.count * MemoryLayout<pid_t>.size)
    let count = proc_listchildpids(pid, &found, bytes)
    guard count > 0 else { return [pid] }
    return found.prefix(Int(count)).filter { $0 > 0 }.flatMap(family) + [pid]
  }

  fileprivate final class Box: @unchecked Sendable {
    let process: Process
    private let lock = NSLock()
    private var (hasBegun, isOver) = (false, false)
    private var hasTimedOut = false
    init(_ process: Process) { self.process = process }

    /// Said before anything is killed. Whoever only looks at who comes first sometimes sees a program that has ended by itself.
    var isTimedOut: Bool { lock.withLock { hasTimedOut } }

    /// On a busy Mac the time can be up before the program has begun.
    func run() throws {
      try process.run()
      let isLate = lock.withLock {
        hasBegun = true
        return isOver
      }
      if isLate { end() }
    }

    func end(isTimedOut: Bool = false) {
      let isRunning = process.isRunning
      lock.withLock {
        isOver = true
        // What has ended by itself in the last moment hasn't been stopped.
        if isTimedOut, isRunning || !hasBegun { hasTimedOut = true }
      }
      guard isRunning else { return }
      let all = Shell.family(of: process.processIdentifier)
      for pid in all { kill(pid, SIGTERM) }
      DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [process] in
        guard process.isRunning else { return }
        for pid in all { kill(pid, SIGKILL) }
      }
    }
  }
}

/// Where the command line tools are. An app that was opened from the Dock knows nothing of the folders the user has added in their shell.
struct Toolbox: Sendable {
  var path: String
  var home: URL = FileManager.default.homeDirectoryForCurrentUser

  static func find() async -> Toolbox {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    var folders: [String] = []
    if let shell = try? await Shell.run(
      "/bin/zsh", ["-lic", "echo KAIDO-PATH=$PATH"], limit: .seconds(6)),
      let line = shell.output.split(separator: "\n").last(where: { $0.contains("KAIDO-PATH=") })
    {
      folders =
        line.components(separatedBy: "KAIDO-PATH=").last?.split(separator: ":")
        .map(String.init) ?? []
    }
    folders += [
      "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin", "\(home)/.bun/bin",
      "\(home)/.cargo/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin",
    ]
    var seen: Set<String> = []
    return Toolbox(path: folders.filter { seen.insert($0).inserted }.joined(separator: ":"))
  }

  func program(_ name: String) -> String? {
    path.split(separator: ":").map { "\($0)/\(name)" }
      .first { FileManager.default.isExecutableFile(atPath: $0) }
  }

  var environment: [String: String] {
    var all = ProcessInfo.processInfo.environment
    all["PATH"] = path
    // Nobody is there to answer a question or to look at a page of a pager.
    (all["CI"], all["GIT_TERMINAL_PROMPT"], all["GIT_PAGER"], all["PAGER"]) = (
      "1", "0", "cat", "cat"
    )
    (all["TERM"], all["NO_COLOR"]) = ("dumb", "1")
    return all
  }
}
