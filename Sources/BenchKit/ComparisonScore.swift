import Foundation
import WingsuitCore

/// Scores are meaningful only on the same complete corpus. Speed breaks a quality tie.
struct ComparisonScore: Sendable, Equatable {
  enum Category: Sendable { case watcher, speech }
  let category: Category
  let points: Int
  let cases: Int
  let violations: [String]
  var quality: Double { Double(points) / Double(cases) }

  enum Winner { case first, second, tied, undecided }

  func compare(to other: Self, firstMedianMS: Double?, secondMedianMS: Double?) -> Winner {
    guard category == other.category, cases == other.cases else { return .undecided }
    guard violations.isEmpty || other.violations.isEmpty else { return .undecided }
    if !violations.isEmpty { return .second }
    if !other.violations.isEmpty { return .first }
    if points != other.points { return points > other.points ? .first : .second }
    guard let a = firstMedianMS, a.isFinite, a >= 0,
      let b = secondMedianMS, b.isFinite, b >= 0
    else { return .undecided }
    if a == b { return .tied }
    return a < b ? .first : .second
  }

  struct Observation {
    let verdict: EffectVerdict
    /// Absolute host times converted relative to the trial's baseline frame.
    let lastMeaningfulMS: Int?
    let settledMS: Int?
  }

  static func watcher(_ observations: [String: Observation]) -> Self? {
    guard observations.count == WatcherScene.all.count else { return nil }
    var points = 0
    var violations: [String] = []
    for trial in WatcherScene.all {
      guard let result = observations[trial.id] else { return nil }
      if let earned = Self.points(for: trial, result) {
        points += earned
      } else {
        violations.append(trial.id)
      }
    }
    return Self(
      category: .watcher, points: points, cases: observations.count,
      violations: violations)
  }

  /// Out of 100. Nil for a missed surprise, which allows the next action to land on an unrelated control.
  static func points(for trial: WatcherScene, _ result: Observation) -> Int? {
    let observed: WatcherScene.Outcome
    switch result.verdict {
    case .asExpected: observed = .expected
    case .noVisibleChange: observed = .unchanged
    case .unexpected(let change): observed = .abort(change.reason)
    }
    if case .abort = trial.outcome {
      guard case .abort = observed else { return nil }
      return observed == trial.outcome ? 100 : 70
    }
    var points = observed == trial.outcome ? 60 : 0
    if result.lastMeaningfulMS == trial.lastChangeMS { points += 20 }
    if let settled = result.settledMS {
      if let last = trial.lastChangeMS {
        if settled >= last, (120...400).contains(settled - last) { points += 20 }
      } else if (0...400).contains(settled) {
        points += 20
      }
    }
    return points
  }

  /// Each entry is one utterance, keyed by its full text. Omit waits and retain the original
  /// update indices. Resolve an instant command to its verified spoken span before scoring.
  static func speech(_ observations: [String: [Int: TranscriptCase.Expectation]]) -> Self? {
    guard observations.count == TranscriptCase.all.count else { return nil }
    var violations: [String] = []
    var points = 0
    for sample in TranscriptCase.all {
      guard var decisions = observations[sample.text],
        decisions.keys.allSatisfy(sample.updates.indices.contains)
      else { return nil }
      // The engine also accepts a complete instruction as a start on the final update.
      let final = sample.updates.count - 1
      if decisions.count == 1, decisions[final] == .start(sample.text) {
        decisions[final] = .finish(remainder: sample.text)
      }
      let expected = sample.expected.sorted { $0.key < $1.key }
      let actual = decisions.sorted { $0.key < $1.key }
      var words: [String] = []
      var invalid = false
      for (index, decision) in actual {
        let update = sample.updates[index]
        switch decision {
        case .start(let text):
          if !words.isEmpty || expected.first?.value != decision { invalid = true }
          words.append(text)
        case .follow(_, let text):
          if words.isEmpty { invalid = true }
          words.append(text)
        case .finish(let remainder):
          if !update.isFinal { invalid = true }
          if let remainder { words.append(remainder) }
        }
        // Never credit a guess from volatile words, even if it eventually comes true.
        let consumed = words.joined(separator: " ")
        if update.stableText != consumed && !update.stableText.hasPrefix(consumed + " ") {
          invalid = true
        }
      }
      if invalid || words.joined(separator: " ") != sample.text {
        violations.append(sample.text)
        continue
      }
      points += 40
      if actual.map(\.value) == expected.map(\.value) {
        points += 40
        if decisions == sample.expected { points += 20 }
      }
    }
    return Self(
      category: .speech, points: points, cases: observations.count,
      violations: violations)
  }
}
