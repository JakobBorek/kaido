import WingsuitCore

/// The calls of one reply in order, each with exactly one result.
struct CallLedger: Sendable {
  private struct Entry {
    var call: ToolCall
    var result: ActionResult?
  }

  private var entries: [Entry] = []
  private var positions: [String: Int] = [:]

  var isEmpty: Bool { entries.isEmpty }
  var count: Int { entries.count }
  var calls: [ToolCall] { entries.map(\.call) }
  var isComplete: Bool { entries.allSatisfy { $0.result != nil } }
  var nextUnanswered: ToolCall? { entries.first { $0.result == nil }?.call }

  /// The results so far, in the order of the calls.
  var results: [ToolResult] {
    entries.compactMap { entry in entry.result.map { ToolResult(entry.call, $0) } }
  }

  func result(of id: String) -> ActionResult? {
    positions[id].flatMap { entries[$0].result }
  }

  /// False when the call is known already. Running a repeated call would click twice.
  mutating func add(_ call: ToolCall) -> Bool {
    guard positions[call.id] == nil else { return false }
    positions[call.id] = entries.count
    entries.append(Entry(call: call))
    return true
  }

  /// False when the call is unknown or has its answer. The first answer stands.
  @discardableResult
  mutating func answer(_ id: String, with result: ActionResult) -> Bool {
    guard let position = positions[id], entries[position].result == nil else { return false }
    entries[position].result = result
    return true
  }

  /// Answers everything still open, except the call that's running, as not executed.
  mutating func skipRest(except runningID: String?) -> [ToolCall] {
    var skipped: [ToolCall] = []
    for index in entries.indices
    where entries[index].result == nil && entries[index].call.id != runningID {
      entries[index].result = .notExecuted
      skipped.append(entries[index].call)
    }
    return skipped
  }
}
