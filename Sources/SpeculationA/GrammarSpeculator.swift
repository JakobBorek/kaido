import Foundation
import WingsuitCore

/// Starts the first step while the user is still talking, by grammar.
///
/// A sentence is cut into clauses. A clause may go to the agent once it can't grow any more, because
/// something else has begun after it, and once its words have settled. Everything the grammar can't
/// read, everything with consequences and every "don't" or "if" waits for the end.
///
/// It keeps nothing between two calls: the context says what the agent already has.
public final class GrammarSpeculator: SpeculativeStarting {
  private let apps: AppNames

  /// `apps` are the installed ones, as `AppCataloging` lists them.
  public init(apps: [AppCandidate]) {
    self.apps = AppNames(apps)
    // The word lists are built on first use. That shouldn't be while somebody is talking.
    let warmUp = TranscriptUpdate(
      utterance: 0, stableText: "please open it and then go", isFinal: true)
    _ = consider(warmUp, context: SpeculationContext())
    _ = consider(
      TranscriptUpdate(utterance: 0, stableText: "no and open it then", volatileText: "go"),
      context: SpeculationContext(consumedText: "open it"))
  }

  public func reset() {}

  public func consider(
    _ update: TranscriptUpdate, context: SpeculationContext
  ) -> SpeculationDecision {
    let speech = Speech(update, consumed: context.consumedText)
    let hasStarted = context.started != nil || !context.consumedText.isEmpty
    if update.isFinal { return finish(speech.rest, hasStarted, context) }
    guard speech.rest.first?.isSettled == true else { return .wait }
    return hasStarted ? goOn(speech.rest) : begin(speech.rest, context)
  }

  // MARK: The first step

  private func begin(
    _ words: ArraySlice<Token>, _ context: SpeculationContext
  ) -> SpeculationDecision {
    let clause = Grammar.firstClause(of: words, isContinued: false)
    guard case .request(let verb, let object) = clause.meaning else { return .wait }
    if verb.kind == .open { return open(object, clause, in: words) }
    guard isSettled(clause) else { return .wait }
    switch verb.kind {
    case .open: return .wait
    case .act: return clause.isClosed && !object.isEmpty ? hand(clause) : .wait
    case .alone: return clause.isClosed ? hand(clause) : .wait
    case .dictate, .risky: return .wait
    }
  }

  private func hand(_ clause: Clause) -> SpeculationDecision {
    .start(.model(Speech.text(clause.words)))
  }

  /// Opening an app is harmless and quick, so it doesn't have to wait for the next clause.
  private func open(
    _ object: ArraySlice<Token>, _ clause: Clause, in words: ArraySlice<Token>
  ) -> SpeculationDecision {
    let named = object.prefix(while: \.isSettled).drop { Lexicon.articles.contains($0.key) }
    // The longest beginning that is an app: "Safari in a new window".
    for end in stride(from: named.endIndex, to: named.startIndex, by: -1) {
      let name = named[named.startIndex..<end]
      let key = name.map(\.key).joined(separator: " ")
      let after = words[end...].dropFirst(words[end...].first?.key == "app" ? 1 : 0)
      let isClosed = end == clause.words.endIndex && clause.isClosed
      switch apps.match(name) {
      case .none: continue
      case .open(nil): return .wait
      case .open(let app?):
        // More words, and still not the longer name: then it was the short one.
        let isShort = after.first?.isSettled == true
        return isClosed || isShort ? start(app, words[words.startIndex..<end], after) : .wait
      case .certain(let app):
        // Without a break, "notes" may go on with "from yesterday".
        guard isClosed || !Lexicon.everydayNames.contains(key) else { return .wait }
        return start(app, words[words.startIndex..<end], after)
      }
    }
    return clause.isClosed && !named.isEmpty && isSettled(clause) ? hand(clause) : .wait
  }

  private func start(
    _ app: AppCandidate, _ said: ArraySlice<Token>, _ after: ArraySlice<Token>
  ) -> SpeculationDecision {
    // Nothing after the name, or a clean break: no model needed.
    if after.isEmpty || Grammar.joint(at: after) > 0 { return .start(.instant(.openApp(app))) }
    // The engine counts everything heard so far as part of an instant command, words that may still
    // change included. Naming the exact words keeps the others.
    return .start(.model(Speech.text(said)))
  }

  // MARK: What follows

  private func goOn(_ words: ArraySlice<Token>) -> SpeculationDecision {
    let clause = Grammar.firstClause(of: words, isContinued: true)
    guard clause.isClosed, isSettled(clause) else { return .wait }
    let text = Speech.text(clause.words)
    switch clause.meaning {
    case .request(let verb, let object):
      switch verb.kind {
      case .open, .act: return object.isEmpty ? .wait : .append(text)
      case .alone: return .append(text)
      case .dictate, .risky: return .wait
      }
    case .detail: return namesApps(clause) ? .append(text) : .detail(text)
    // How far a correction reaches only shows at the end.
    case .correction, .needsTheEnd, .empty: return .wait
    }
  }

  // MARK: The end

  private func finish(
    _ words: ArraySlice<Token>, _ hasStarted: Bool, _ context: SpeculationContext
  ) -> SpeculationDecision {
    guard !words.isEmpty else { return .finish(remainder: nil) }
    let text = Speech.text(words)
    guard hasStarted || context.hasRunningTask else { return .finish(remainder: text) }
    let clause = Grammar.firstClause(of: words, isContinued: true)
    switch clause.meaning {
    case .correction: return .correct(text)
    // More than one clause is more than a detail.
    case .detail:
      return clause.isClosed || namesApps(clause) ? .finish(remainder: text) : .detail(text)
    // "Please" and "thanks" change nothing.
    case .empty: return .detail(text)
    case .request, .needsTheEnd: return .finish(remainder: text)
    }
  }

  /// "Open Safari, Mail and Notes": the other two are more work, not more about Safari.
  private func namesApps(_ clause: Clause) -> Bool {
    let words = clause.core.filter { Lexicon.match(Lexicon.weakJoints, at: [$0]) == 0 }
    guard let first = words.indices.first else { return false }
    for end in (first + 1)...words.endIndex {
      if case .certain = apps.match(words[first..<end]) { return true }
    }
    return false
  }

  private func isSettled(_ clause: Clause) -> Bool { clause.words.allSatisfy(\.isSettled) }
}
