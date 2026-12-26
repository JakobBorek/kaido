import Foundation
import WingsuitCore

/// One job for one worker.
struct Job: Sendable, Hashable {
  /// How much thought goes into it.
  enum Weight: String, Sendable, Hashable { case light, normal, heavy }

  var worker: CodingWorker
  /// A few words, for the lists of agent-bridge.
  var title: String
  var prompt: String
  /// Where it works. It may change nothing outside.
  var folder: URL
  var mayWrite: Bool
  var weight = Weight.normal
}

/// How much of a plan is used up, in percent of the window that's fullest.
struct Allowance: Sendable, Hashable {
  var used: Int
  var isLeft: Bool { used < 98 }
}

enum CrewError: Error, Sendable, Hashable {
  /// The plan of this worker is used up for now.
  case limit(CodingWorker)
  case failed(String)
  case refused(String)
  case unreachable
  case stalled

  var words: String {
    switch self {
    case .limit(let worker): "\(worker.name)'s allowance is used up."
    case .failed(let why), .refused(let why): why
    case .unreachable: "The connection to the worker broke off."
    case .stalled: "Nothing had moved for a long time."
    }
  }

  /// What a tool says when a plan is used up, in the words of either of them.
  static func isLimit(_ text: String) -> Bool {
    text.lowercased().firstMatch(
      of:
        /usage limit|hit your .{0,20}limit|limit reached|rate.?limit|too many requests|\b429\b|insufficient (credits|balance)|quota/
    ) != nil
  }
}

/// Gives jobs to Codex and Claude and brings back what they answer.
protocol Crewing: Sendable {
  /// Who's there: installed and signed in, as far as that can be told.
  func members() async -> Set<CodingWorker>
  func allowances() async -> [CodingWorker: Allowance]
  /// Works until the job is over and returns its last words. `started` hears its name.
  func run(_ job: Job, started: @escaping @Sendable (String) async -> Void) async throws -> String
  /// A job from before a restart: goes on waiting for it, or returns what it has said meanwhile. Nil when nobody knows it any more.
  func pickUp(_ name: String) async throws -> String?
  /// The same worker goes on, with everything it knows.
  func goOn(_ name: String, _ words: String) async throws -> String
  func cancel(_ name: String) async
  /// What each job is doing right now.
  func steps() async -> [String: String]
}
