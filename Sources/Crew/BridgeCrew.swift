import Foundation
import WingsuitCore

/// Codex and Claude, started and led through agent-bridge. There they're visible, can be watched live, and know of each other.
actor BridgeCrew: Crewing {
  private let toolbox: Toolbox
  private let server: String
  private let node: String
  private let home: URL
  /// Asked when a worker wants to do something its own rules don't allow. True lets it.
  private let allows: @Sendable (_ job: String, _ question: String) async -> Bool
  private var link: BridgeLink?
  private var opening: Task<BridgeLink, any Error>?
  private var ear: Task<Void, Never>?
  private var waiting: [String: CheckedContinuation<String, any Error>] = [:]
  /// Over before anybody waited for it.
  private var early: [String: Swift.Result<String, any Error>] = [:]

  init?(
    toolbox: Toolbox, home: URL,
    allows: @escaping @Sendable (_ job: String, _ question: String) async -> Bool
  ) {
    guard let node = toolbox.program("node"), let server = Self.server(home: toolbox.home) else {
      return nil
    }
    (self.toolbox, self.home, self.allows) = (toolbox, home, allows)
    (self.node, self.server) = (node, server)
  }

  /// Where Claude Code has put it, else where it keeps its own versions.
  static func server(home: URL) -> String? {
    let list = home.appending(path: ".claude/plugins/installed_plugins.json")
    if let data = try? Data(contentsOf: list), let all = try? JSONValue(parsing: data),
      let plugins = all["plugins"]?.objectValue,
      let entry = plugins.first(where: { $0.key.hasPrefix("agent-bridge@") })?.value,
      let path = entry[0]?["installPath"]?.stringValue
    {
      let file = path + "/dist/server.mjs"
      if FileManager.default.fileExists(atPath: file) { return file }
    }
    let versions = home.appending(path: ".agent-bridge/plugin-versions/claude")
    let found = (try? FileManager.default.contentsOfDirectory(atPath: versions.path)) ?? []
    return found.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
      .map { versions.appending(path: "\($0)/dist/server.mjs").path }
      .first { FileManager.default.fileExists(atPath: $0) }
  }

  func members() async -> Set<CodingWorker> {
    Set(CodingWorker.allCases.filter { toolbox.program($0.rawValue) != nil })
  }

  func allowances() async -> [CodingWorker: Allowance] {
    guard let text = try? await connected().call("usage_limits", limit: .seconds(45)) else {
      return [:]
    }
    return Self.allowances(in: text)
  }

  func run(
    _ job: Job, started: @escaping @Sendable (String) async -> Void
  ) async throws -> String {
    var order: [String: JSONValue] = [
      "agent": .string(job.worker.rawValue), "title": .string(Self.title(job.title)),
      "prompt": .string(job.prompt), "cwd": .string(job.folder.path),
      "access": job.mayWrite ? "edit" : "read", "checklist": "none", "allow_tools": [],
      "timeout_sec": 5400, "effort": .string(job.worker.effort(job.weight)),
    ]
    if job.worker == .claude {
      order["model"] = .string(job.weight == .heavy ? "opus" : "sonnet")
      // Its own safety check says yes or no to every command. Nobody has to sit there, and nothing is switched off.
      if job.mayWrite { order["permission_mode"] = "auto" }
    }
    let answer = try await connected().call("spawn", order, limit: .seconds(90))
    guard let name = answer.firstMatch(of: /Subagent (\S+) (?:started|queued)/)?.1 else {
      throw CrewError.isLimit(answer) ? CrewError.limit(job.worker) : .refused(answer)
    }
    await started(String(name))
    return try await wait(for: String(name))
  }

  func pickUp(_ name: String) async throws -> String? {
    if early[name] == nil, await steps()[name] == nil {
      // Over since: what it said is waiting there.
      let text = try await connected().call(
        "wait_for_message", ["mode": "block", "timeout_sec": 1], limit: .seconds(30))
      for message in BridgeMessage.all(in: text) { await take(message) }
      guard early[name] != nil else { return nil }
    }
    return try await wait(for: name)
  }

  func goOn(_ name: String, _ words: String) async throws -> String {
    let answer = try await connected().call(
      "message_subagent", ["job": .string(name), "message": .string(words)], limit: .seconds(60))
    if answer.contains("No ") && answer.contains("named") { throw CrewError.refused(answer) }
    return try await wait(for: name)
  }

  func cancel(_ name: String) async {
    _ = try? await connected().call("cancel_subagent", ["job": .string(name)])
    waiting.removeValue(forKey: name)?.resume(throwing: CancellationError())
  }

  func steps() async -> [String: String] {
    guard let text = try? await connected().call("peers") else { return [:] }
    return Self.steps(in: text)
  }

  // MARK: The line

  private func connected() async throws -> BridgeLink {
    if let link { return link }
    if let opening { return try await opening.value }
    let task = Task {
      try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
      let link = BridgeLink(node: node, server: server, home: home, toolbox: toolbox)
      try await link.open()
      return link
    }
    opening = task
    defer { opening = nil }
    let new = try await task.value
    link = new
    return new
  }

  private func wait(for name: String) async throws -> String {
    if let done = early.removeValue(forKey: name) { return try done.get() }
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        waiting[name] = continuation
        listen()
      }
    } onCancel: {
      Task { await self.cancel(name) }
    }
  }

  /// Hears every message as long as somebody waits for one.
  private func listen() {
    guard ear == nil else { return }
    ear = Task { [weak self] in
      while let self, await !self.isIdle {
        do {
          let text = try await self.connected().call(
            "wait_for_message", ["mode": "block", "timeout_sec": 100], limit: .seconds(140))
          for message in BridgeMessage.all(in: text) { await self.take(message) }
        } catch {
          await self.reconnect()
          try? await Task.sleep(for: .seconds(3))
        }
      }
      await self?.rest()
    }
  }

  private var isIdle: Bool { waiting.isEmpty }

  private func rest() async {
    ear = nil
    // Somebody may have come in the meantime.
    if !waiting.isEmpty { return listen() }
    await link?.close()
    link = nil
  }

  private func reconnect() async {
    await link?.close()
    link = nil
  }

  private func take(_ message: BridgeMessage) async {
    switch message.kind {
    case .done(let answer): finish(message.job, .success(answer))
    case .failed(let why):
      let worker = CodingWorker.allCases.first { message.job.hasPrefix($0.rawValue) } ?? .codex
      finish(message.job, .failure(CrewError.isLimit(why) ? CrewError.limit(worker) : .failed(why)))
    case .asks(let approval, let question):
      // Outside of the row: the others go on while somebody thinks about it.
      Task {
        let isAllowed = await allows(message.job, question)
        _ = try? await connected().call(
          "decide",
          [
            "approval_id": .string(approval), "decision": isAllowed ? "allow" : "deny",
            "reason": isAllowed
              ? "The owner has said yes."
              : "Not allowed. Find a way that needs no permission, or leave it out and say so.",
          ])
      }
    case .other: break
    }
  }

  private func finish(_ job: String, _ result: Swift.Result<String, any Error>) {
    if let one = waiting.removeValue(forKey: job) {
      one.resume(with: result)
    } else {
      early[job] = result
    }
  }

  // MARK: What it says

  /// "claude (highest: 6% used):"
  static func allowances(in text: String) -> [CodingWorker: Allowance] {
    var found: [CodingWorker: Allowance] = [:]
    for line in text.split(separator: "\n") {
      guard let match = line.firstMatch(of: /^(codex|claude) \(highest: (\d+)% used\)/),
        let worker = CodingWorker(rawValue: String(match.1)), let used = Int(match.2)
      else { continue }
      found[worker] = Allowance(used: used)
    }
    return found
  }

  /// `- codex-job-1a2b3c4d "Login page" (model: …, running 25s): 4s · step 3 (2 cmds) · Bash: npm test`
  static func steps(in text: String) -> [String: String] {
    var found: [String: String] = [:]
    for line in text.split(separator: "\n") {
      guard let match = line.firstMatch(of: /^- (\S+-job-\S+) ".*" \(.*running.*?\): (.+)$/) else {
        continue
      }
      found[String(match.1)] = String(match.2)
    }
    return found
  }

  /// It wants three to seven words.
  private static func title(_ text: String) -> String {
    let words = text.split(separator: " ").prefix(7).joined(separator: " ")
    return String((words.split(separator: " ").count < 3 ? "Work on " + words : words).prefix(80))
  }
}

extension CodingWorker {
  fileprivate func effort(_ weight: Job.Weight) -> String {
    switch weight {
    case .light: "low"
    case .normal: "medium"
    case .heavy: "high"
    }
  }
}

/// One message of a job, out of what `wait_for_message` returns.
struct BridgeMessage: Sendable, Hashable {
  enum Kind: Sendable, Hashable {
    case done(String), failed(String)
    case asks(approval: String, question: String)
    case other(String)
  }

  var job: String
  var kind: Kind

  static func all(in text: String) -> [BridgeMessage] {
    text.matches(
      of: /<agent-bridge-message [^>]*from="([^"]+)"[^>]*>\n([\s\S]*?)\n<\/agent-bridge-message>/
    ).map { BridgeMessage(job: String($0.1), kind: kind(of: String($0.2))) }
  }

  private static func kind(of body: String) -> Kind {
    if let ask = body.firstMatch(of: /^Subagent \S+ asks for approval: ([\s\S]*?)\n\nDecide as/),
      let id = body.firstMatch(of: /approval_id="([^"]+)"/)
    {
      return .asks(approval: String(id.1), question: String(ask.1))
    }
    guard let head = body.firstMatch(of: /^Subagent \S+ \([^)]*\) ([a-z ()-]+?) after \d+s\.[^\n]*/)
    else { return .other(body) }
    var rest = String(body[head.range.upperBound...])
    // What agent-bridge adds about branches and logs is for somebody else.
    if let end = rest.range(of: "\n---\nBase:") ?? rest.range(of: "\n---\nStep-by-step log:") {
      rest = String(rest[..<end.lowerBound])
    }
    rest = rest.trimmingCharacters(in: .whitespacesAndNewlines)
    return head.1.hasPrefix("done") ? .done(rest) : .failed("\(head.1): \(rest)")
  }
}
