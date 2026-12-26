import Foundation
import WingsuitCore

/// The project's folder, and a copy of it for every worker. Nothing in here ever talks to a server, and nothing of the user's is overwritten.
struct Repository: Sendable {
  /// Where the pieces come together.
  let folder: URL
  /// Where the workers' copies are.
  let desks: URL
  let toolbox: Toolbox
  /// Different for every project, so that two of them never use the same names.
  let mark: String
  /// Two that open a desk at the same moment get in each other's way: Git locks its files and turns the second one away instead of letting it wait.
  private let gate = Turnstile()

  init(folder: URL, desks: URL, toolbox: Toolbox, mark: String) {
    (self.folder, self.desks, self.toolbox, self.mark) = (folder, desks, toolbox, mark)
  }

  private static let git = "/usr/bin/git"
  /// Too big to copy, too slow to load again. On the Mac's own file system a second one costs nothing.
  private static let baggage = [
    "node_modules", ".venv", "venv", "vendor", "target", ".build", "Pods",
  ]
  /// Never part of a project. Add-ons of the workers' own tools write into every folder they work in, and what two of them write never fits together.
  private static let litter = [
    ".claude-flow", ".swarm", ".hive-mind", ".agent-bridge", ".playwright-mcp", ".DS_Store",
    "node_modules", ".venv", "__pycache__", ".pytest_cache",
  ]

  /// What's in a new project's folder before anybody has built something.
  static let empty = Set([".git"] + litter)

  @discardableResult
  private func run(_ arguments: [String], in place: URL? = nil) async throws -> Shell.Result {
    try await Self.run(arguments, in: place ?? folder, toolbox)
  }

  @discardableResult
  private static func run(
    _ arguments: [String], in place: URL, _ toolbox: Toolbox
  ) async throws -> Shell.Result {
    let git = toolbox.program("git") ?? git
    var wait = Duration.milliseconds(120)
    while true {
      let result = try await Shell.run(
        git, arguments, in: place, environment: toolbox.environment, limit: .seconds(120))
      // The user's editor or a worker's own Git is at it. That's over in a moment.
      guard !result.isGood, wait < .seconds(5), isLocked(result.output) else { return result }
      try await Task.sleep(for: wait)
      wait = wait * 2
    }
  }

  static func isLocked(_ output: String) -> Bool {
    output.contains(".lock'") || output.contains("could not lock")
      || output.contains("Another git process") || output.contains("cannot lock ref")
  }

  private static func must(
    _ arguments: [String], in place: URL, _ toolbox: Toolbox
  ) async throws {
    let result = try await run(arguments, in: place, toolbox)
    guard result.isGood else {
      throw CodingError.failed("Git couldn't \(arguments.first ?? "work"): \(result.tail(300))")
    }
  }

  // MARK: Beginning

  /// A folder that's empty or not there yet.
  static func new(at folder: URL, desks: URL, mark: String, _ toolbox: Toolbox) async throws
    -> Repository
  {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try await must(["init", "-q", "-b", "main"], in: folder, toolbox)
    let all = Repository(folder: folder, desks: desks, toolbox: toolbox, mark: mark)
    try await all.commit("Start", isEmptyAllowed: true, in: folder)
    return all
  }

  /// A project of the user's. Its folder stays as it is: the work is done on a branch, in a copy next to it.
  static func existing(
    at theirs: URL, copy: URL, desks: URL, branch: String, mark: String, _ toolbox: Toolbox
  ) async throws -> Repository {
    let all = Repository(folder: copy, desks: desks, toolbox: toolbox, mark: mark)
    if FileManager.default.fileExists(atPath: copy.path) { return all }
    if try await !run(["rev-parse", "--git-dir"], in: theirs, toolbox).isGood {
      guard await Task.detached(operation: { isSmall(theirs) }).value else {
        throw CodingError.failed(
          "\(theirs.lastPathComponent) has no Git history, and it's too big to begin one: that would copy everything in it."
        )
      }
      // Without a history nothing could be undone.
      try await must(["init", "-q", "-b", "main"], in: theirs, toolbox)
    }
    if try await !run(["rev-parse", "HEAD"], in: theirs, toolbox).isGood {
      let first = Repository(folder: theirs, desks: desks, toolbox: toolbox, mark: mark)
      try await first.commit("As it was", isEmptyAllowed: true, in: theirs)
    }
    try FileManager.default.createDirectory(
      at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
    try await must(["worktree", "add", "-q", "-b", branch, copy.path, "HEAD"], in: theirs, toolbox)
    await all.bringBaggage(from: theirs, to: copy)
    return all
  }

  /// Code is small. More than half a gigabyte are videos, or somebody's whole archive.
  private static func isSmall(_ folder: URL) -> Bool {
    let all = FileManager.default.enumerator(
      at: folder, includingPropertiesForKeys: [.fileSizeKey, .isDirectoryKey])
    var (bytes, files) = (0, 0)
    while let url = all?.nextObject() as? URL {
      if (baggage + litter).contains(url.lastPathComponent) {
        all?.skipDescendants()
        continue
      }
      files += 1
      bytes += (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
      if bytes > 500_000_000 || files > 40_000 { return false }
    }
    return true
  }

  /// Whether the user has changed something there that isn't in the history yet. New files of theirs are in nobody's way.
  static func hasChanges(at folder: URL, _ toolbox: Toolbox) async -> Bool {
    let result = try? await run(
      ["status", "--porcelain", "--untracked-files=no"], in: folder, toolbox)
    return result?.isGood == true && result?.output.isEmpty == false
  }

  // MARK: Working

  func desk(for item: String) -> URL { desks.appending(path: item) }
  private func branch(for item: String) -> String { "kaido-desk/\(mark)/\(item)" }

  /// A copy of how it is now. When somebody has begun there before, what they did is still on it.
  func openDesk(for item: String) async throws -> (place: URL, isUsed: Bool) {
    let place = desk(for: item)
    if FileManager.default.fileExists(atPath: place.path) { return (place, true) }
    try FileManager.default.createDirectory(at: desks, withIntermediateDirectories: true)
    try await gate.pass {
      try await run(["worktree", "prune"])
      try await run(["branch", "-D", branch(for: item)])
      try await Self.must(
        ["worktree", "add", "-q", "-b", branch(for: item), place.path, "HEAD"], in: folder, toolbox)
    }
    await bringBaggage(from: folder, to: place)
    return (place, false)
  }

  private func bringBaggage(from here: URL, to there: URL) async {
    for name in Self.baggage {
      let (old, new) = (here.appending(path: name), there.appending(path: name))
      guard FileManager.default.fileExists(atPath: old.path),
        !FileManager.default.fileExists(atPath: new.path)
      else { continue }
      _ = try? await Shell.run("/bin/cp", ["-cR", old.path, new.path], limit: .seconds(120))
    }
  }

  /// Keeps everything that has changed there. Returns whether there was anything.
  @discardableResult
  func commit(_ message: String, isEmptyAllowed: Bool = false, in place: URL) async throws -> Bool {
    try await run(
      ["add", "-A", "--", "."] + Self.litter.map { ":(exclude,glob)**/\($0)/**" }
        + Self.litter.map { ":(exclude,glob)**/\($0)" }, in: place)
    let isClean = try await run(["diff", "--cached", "--quiet"], in: place).code == 0
    guard !isClean || isEmptyAllowed else { return false }
    let hasName = try await run(["config", "user.email"], in: place).isGood
    let who = hasName ? [] : ["-c", "user.name=Kaido", "-c", "user.email=kaido@localhost"]
    let extra = isEmptyAllowed ? ["--allow-empty"] : []
    try await Self.must(
      who + ["commit", "-q", "--no-verify"] + extra + ["-m", message], in: place, toolbox)
    return true
  }

  /// Brings a finished piece in. False when somebody else has changed the same lines.
  func take(_ item: String, title: String) async throws -> Bool {
    try await gate.pass { try await merge(item, title: title) }
  }

  private func merge(_ item: String, title: String) async throws -> Bool {
    // Checks leave something behind, and in a new project the user may have changed something. Git brings nothing in on top of that.
    try await commit("Changed in the folder itself", in: folder)
    // What's left now is only litter that was in the history before.
    try await run(["checkout", "-q", "--", "."])
    let hasName = try await run(["config", "user.email"]).isGood
    let who = hasName ? [] : ["-c", "user.name=Kaido", "-c", "user.email=kaido@localhost"]
    let merged = try await run(
      who + ["merge", "--no-ff", "--no-verify", "-q", "-m", title, branch(for: item)])
    if merged.isGood { return true }
    let isTangled = try await !run(["diff", "--name-only", "--diff-filter=U"]).output.isEmpty
    try await run(["merge", "--abort"])
    guard isTangled else { throw CrewError.failed("Git couldn't merge: \(merged.tail(300))") }
    return false
  }

  /// Puts what the others have done meanwhile onto the desk, with marks where it doesn't fit. Returns the files that have some.
  func bringNews(to item: String) async throws -> [String] {
    let place = desk(for: item)
    let head = try await run(["rev-parse", "HEAD"]).output
      .trimmingCharacters(in: .whitespacesAndNewlines)
    try await run(
      ["-c", "user.name=Kaido", "-c", "user.email=kaido@localhost"]
        + ["merge", "--no-verify", "-q", "-m", "What the others did", head], in: place)
    return try await run(["diff", "--name-only", "--diff-filter=U"], in: place).output
      .split(separator: "\n").map(String.init)
  }

  func clearDesk(of item: String) async {
    try? await gate.pass {
      try await run(["worktree", "remove", "--force", desk(for: item).path])
      try await run(["branch", "-D", branch(for: item)])
    }
  }

  /// "14 files, 320 lines", for whoever reviews it.
  func size(since start: String?) async -> String {
    let result = try? await run(["diff", "--shortstat", start ?? "--root", "HEAD"])
    return result?.output.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
  }

  /// Puts the finished branch into the user's own folder. Only when nothing of theirs is in the way.
  static func hand(over branch: String, to theirs: URL, _ toolbox: Toolbox) async throws -> Bool {
    guard await !hasChanges(at: theirs, toolbox) else { return false }
    let merged = try await run(
      ["merge", "--no-ff", "--no-verify", "-q", "-m", "Merge \(branch)", branch], in: theirs,
      toolbox)
    if !merged.isGood { _ = try await run(["merge", "--abort"], in: theirs, toolbox) }
    return merged.isGood
  }
}

/// One after the other, in the order they came.
actor Turnstile {
  private var isTaken = false
  private var queue: [CheckedContinuation<Void, Never>] = []

  private func enter() async {
    guard isTaken else {
      isTaken = true
      return
    }
    await withCheckedContinuation { queue.append($0) }
  }

  private func leave() {
    // Whoever is next goes through without anybody slipping in between.
    if queue.isEmpty { isTaken = false } else { queue.removeFirst().resume() }
  }

  nonisolated func pass<Result: Sendable>(
    _ work: @Sendable () async throws -> Result
  ) async rethrows -> Result {
    await enter()
    do {
      let result = try await work()
      await leave()
      return result
    } catch {
      await leave()
      throw error
    }
  }
}
