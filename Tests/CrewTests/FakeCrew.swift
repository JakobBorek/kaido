import Foundation
import WingsuitCore

@testable import Crew

/// Answers like Codex and Claude would, and writes files where they work. What it does is decided by the test.
final class FakeCrew: Crewing {
  struct Call: Sendable {
    var job: Job
    var name: String
    var isMore = false
  }
  typealias Hand = @Sendable (Call) async throws -> String

  let calls = Note<[Call]>([])
  let hand: Hand
  let here: Note<Set<CodingWorker>>
  let left = Note<[CodingWorker: Allowance]>([:])
  let most = Note(0)
  private let now = Note(0)
  private let lock = NSLock()

  init(_ here: Set<CodingWorker> = [.codex, .claude], _ hand: @escaping Hand) {
    (self.here, self.hand) = (Note(here), hand)
  }

  func members() async -> Set<CodingWorker> { here.value }
  func allowances() async -> [CodingWorker: Allowance] { left.value }

  func run(
    _ job: Job, started: @escaping @Sendable (String) async -> Void
  ) async throws -> String {
    let name = lock.withLock {
      let name = "\(job.worker.rawValue)-job-\(calls.value.count + 1)"
      calls.value.append(Call(job: job, name: name))
      now.value += 1
      most.value = max(most.value, now.value)
      return name
    }
    defer { lock.withLock { now.value -= 1 } }
    await started(name)
    return try await hand(Call(job: job, name: name))
  }

  /// What jobs from before a restart have said meanwhile.
  let kept = Note<[String: String]>([:])
  func pickUp(_ name: String) async throws -> String? { kept.value[name] }

  func goOn(_ name: String, _ words: String) async throws -> String {
    guard let first = calls.value.first(where: { $0.name == name }) else {
      throw CrewError.refused("unknown")
    }
    var job = first.job
    job.prompt = words
    let call = Call(job: job, name: name, isMore: true)
    lock.withLock { calls.value.append(call) }
    return try await hand(call)
  }

  func cancel(_ name: String) async {}
  func steps() async -> [String: String] { [:] }

  func titles(_ worker: CodingWorker? = nil) -> [String] {
    calls.value.filter { !$0.isMore && (worker == nil || $0.job.worker == worker) }.map(\.job.title)
  }
}

struct FakeOwner: OwnerLine {
  let news = Note<[OwnerNews]>([])
  let questions = Note<[OwnerQuestion]>([])
  var answer: String?
  func tell(_ news: OwnerNews) async { self.news.value.append(news) }
  func ask(_ question: OwnerQuestion) async -> String? {
    questions.value.append(question)
    return answer
  }
}

struct FakeCamera: Photographing {
  func picture(of showing: CodingProject.Showing, in folder: URL, to file: URL) async -> Bool {
    (try? Data("png".utf8).write(to: file)) != nil
  }
}

extension Job {
  func write(_ name: String, _ text: String) {
    let file = folder.appending(path: name)
    try? FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? Data(text.utf8).write(to: file)
  }
  func read(_ name: String) -> String? {
    try? String(contentsOf: folder.appending(path: name), encoding: .utf8)
  }
  var isPlan: Bool { title == "Plan it" }
  var isChange: Bool { title == "Plan the change" }
  var isReview: Bool { title == "Review it" }
  var isReport: Bool { title == "Tell the owner" }
}

let done = #"{"done": true, "what": "It's there.", "decisions": [], "left": []}"#
let good = #"{"verdict": "good", "findings": []}"#
let report = #"{"summary": "Your page is there.", "howToStart": "open index.html"}"#
