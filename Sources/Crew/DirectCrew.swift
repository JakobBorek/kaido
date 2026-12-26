import Foundation
import WingsuitCore

/// Codex and Claude without agent-bridge: each job is one run of the command line tool.
actor DirectCrew: Crewing {
  private struct Session: Sendable {
    var worker: CodingWorker
    var id: String
    var job: Job
  }

  private let toolbox: Toolbox
  private var sessions: [String: Session] = [:]
  private var running: [String: Task<(answer: String, session: String), any Error>] = [:]
  private var since: [String: Date] = [:]

  init(toolbox: Toolbox) { self.toolbox = toolbox }

  func members() async -> Set<CodingWorker> {
    Set(CodingWorker.allCases.filter { toolbox.program($0.rawValue) != nil })
  }

  /// They only say it when it's too late.
  func allowances() async -> [CodingWorker: Allowance] { [:] }

  func run(
    _ job: Job, started: @escaping @Sendable (String) async -> Void
  ) async throws -> String {
    let name = "\(job.worker.rawValue)-\(UUID().uuidString.prefix(8).lowercased())"
    await started(name)
    return try await work(name, job, words: job.prompt, session: nil)
  }

  /// These end together with the app.
  func pickUp(_ name: String) async throws -> String? { nil }

  func goOn(_ name: String, _ words: String) async throws -> String {
    guard let known = sessions[name] else { throw CrewError.refused("Nobody knows \(name).") }
    return try await work(name, known.job, words: words, session: known.id)
  }

  func cancel(_ name: String) async { running[name]?.cancel() }

  func steps() async -> [String: String] {
    since.mapValues { "working for \(Int(-$0.timeIntervalSinceNow / 60)) minutes" }
  }

  private func work(
    _ name: String, _ job: Job, words: String, session: String?
  ) async throws -> String {
    guard let program = toolbox.program(job.worker.rawValue) else {
      throw CrewError.refused("\(job.worker.name) isn't installed.")
    }
    let environment = toolbox.environment
    let arguments = Self.arguments(for: job, words: words, session: session)
    let task = Task {
      let result = try await Shell.run(
        program, arguments, in: job.folder, environment: environment, limit: .seconds(5400))
      if result.isTimedOut { throw CrewError.stalled }
      guard let answer = Self.answer(of: job.worker, in: result.output), result.code == 0 else {
        let why = result.tail(600)
        throw CrewError.isLimit(why) ? CrewError.limit(job.worker) : .failed(why)
      }
      return answer
    }
    (running[name], since[name]) = (task, Date())
    defer { (running[name], since[name]) = (nil, nil) }
    let done = try await withTaskCancellationHandler {
      try await task.value
    } onCancel: {
      task.cancel()
    }
    sessions[name] = Session(worker: job.worker, id: done.session, job: job)
    return done.answer
  }

  static func arguments(for job: Job, words: String, session: String?) -> [String] {
    switch job.worker {
    case .codex:
      let effort = job.weight == .heavy ? "high" : job.weight == .light ? "low" : "medium"
      return ["exec", "--json", "--skip-git-repo-check"]
        + ["--sandbox", job.mayWrite ? "workspace-write" : "read-only"]
        + ["-c", "model_reasoning_effort=\"\(effort)\""] + (session.map { ["resume", $0] } ?? [])
        + [words]
    case .claude:
      return ["-p", "--output-format", "json"]
        + ["--permission-mode", job.mayWrite ? "auto" : "plan"]
        + ["--model", job.weight == .heavy ? "opus" : "sonnet"]
        + (session.map { ["--resume", $0] } ?? []) + [words]
    }
  }

  /// The last words, and the name of the session to go on with. Nil when it ended without any.
  static func answer(
    of worker: CodingWorker, in output: String
  ) -> (answer: String, session: String)? {
    let lines = output.split(separator: "\n").compactMap { try? JSONValue(parsing: String($0)) }
    switch worker {
    case .codex:
      let thread = lines.lazy.compactMap { $0["thread_id"]?.stringValue }.first
      let said = lines.last {
        $0["item"]?["type"]?.stringValue == "agent_message"
      }?["item"]?["text"]?.stringValue
      return said.map { ($0, thread ?? "") }
    case .claude:
      guard let last = lines.last(where: { $0["result"] != nil }),
        last["is_error"]?.boolValue != true, let said = last["result"]?.stringValue
      else { return nil }
      return (said, last["session_id"]?.stringValue ?? "")
    }
  }
}
