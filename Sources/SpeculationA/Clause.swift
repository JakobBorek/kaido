import Foundation
import WingsuitCore

/// One piece of a request, from a joint to the next one.
struct Clause {
  enum Meaning {
    /// Something to do, and what the grammar knows about it.
    case request(Lexicon.Verb, object: ArraySlice<Token>)
    /// A question, a condition, a prohibition, or dictated text: only the whole sentence counts.
    case needsTheEnd
    case correction
    /// "…the blue one", "with two columns".
    case detail
    /// Nothing but "um" and "please".
    case empty
  }

  /// Everything that belongs to it, joint and courtesies included.
  var words: ArraySlice<Token>
  /// Without the joint and the courtesies in front.
  var core: ArraySlice<Token>
  var meaning: Meaning
  /// Something else has begun after it, so nothing more will be added.
  var isClosed: Bool
}

enum Grammar {
  /// Reads the first clause. `isContinued` says that something was started before, so it may be a
  /// detail or a correction.
  static func firstClause(of words: ArraySlice<Token>, isContinued: Bool) -> Clause {
    var core = words
    core = core.dropFirst(joint(at: core))
    // "no, open Chrome": the correction counts, before any courtesy is taken away.
    if Lexicon.match(Lexicon.corrections, at: droppingHesitation(core)) > 0 {
      let end = isContinued ? core.endIndex : end(of: core, verb: nil)
      return Clause(
        words: words[words.startIndex..<end], core: core[core.startIndex..<end],
        meaning: .correction, isClosed: end < core.endIndex)
    }
    core = droppingCourtesies(core)
    guard !core.isEmpty else {
      return Clause(words: words, core: core, meaning: .empty, isClosed: false)
    }
    if startsOpenEnded(core) {
      return Clause(words: words, core: core, meaning: .needsTheEnd, isClosed: false)
    }
    guard let verb = Lexicon.verb(in: core) else {
      // "And then center it": new work with a verb nobody told the grammar about. It might be one with
      // consequences.
      if isContinued, Lexicon.match(Lexicon.strongJoints, at: words) > 0 {
        return Clause(words: words, core: core, meaning: .needsTheEnd, isClosed: false)
      }
      let end = end(of: core, verb: nil)
      let clause = core[core.startIndex..<end]
      let replaces = clause.contains { Lexicon.replacements.contains($0.key) }
      return Clause(
        words: words[words.startIndex..<end], core: clause,
        meaning: !isContinued ? .needsTheEnd : replaces ? .correction : .detail,
        isClosed: end < core.endIndex)
    }
    if verb.kind == .dictate {
      return Clause(words: words, core: core, meaning: .needsTheEnd, isClosed: false)
    }
    let end = end(of: core, verb: verb)
    let clause = core[core.startIndex..<end]
    let object = clause.dropFirst(verb.length)
    if isContinued, clause.contains(where: { Lexicon.replacements.contains($0.key) }) {
      return Clause(
        words: words[words.startIndex..<end], core: clause, meaning: .correction,
        isClosed: end < core.endIndex)
    }
    var known = verb
    if Lexicon.isGrave(clause.prefix(verb.length), object) { known.kind = .risky }
    // A doubt inside the clause: "open it if it's there", "find the one that's not blue".
    let isDoubtful = object.indices.contains {
      let tail = clause[$0...]
      return Lexicon.match(Lexicon.negations, at: tail) > 0
        || Lexicon.match(Lexicon.conditions, at: tail) > 0
        || Lexicon.match(Lexicon.corrections, at: tail) > 0
    }
    return Clause(
      words: words[words.startIndex..<end], core: clause,
      meaning: isDoubtful ? .needsTheEnd : .request(known, object: object),
      isClosed: end < core.endIndex)
  }

  /// Words that only join two clauses.
  static func joint(at words: ArraySlice<Token>) -> Int {
    max(
      Lexicon.match(Lexicon.strongJoints, at: words), Lexicon.match(Lexicon.weakJoints, at: words))
  }

  static func droppingCourtesies(_ words: ArraySlice<Token>) -> ArraySlice<Token> {
    var rest = words
    while case let count = Lexicon.match(Lexicon.courtesies, at: rest), count > 0 {
      rest = rest.dropFirst(count)
    }
    return rest
  }

  private static let hesitations: Set<String> = ["um", "uh", "uhm", "erm", "hmm", "hm", "ah", "oh"]

  private static func droppingHesitation(_ words: ArraySlice<Token>) -> ArraySlice<Token> {
    words.drop { hesitations.contains($0.key) }
  }

  private static func startsOpenEnded(_ words: ArraySlice<Token>) -> Bool {
    Lexicon.match(Lexicon.negations, at: words) > 0
      || Lexicon.match(Lexicon.conditions, at: words) > 0
      || Lexicon.match(Lexicon.questions, at: words) > 0
  }

  /// Where the clause ends: at a joint that starts something new, a full stop or a correction.
  private static func end(of words: ArraySlice<Token>, verb: Lexicon.Verb?) -> Int {
    var index = words.startIndex + max(1, verb?.length ?? 1)
    while index < words.endIndex {
      let tail = words[index...]
      if words[index - 1].endsSentence { return index }
      // A joint only counts once it can't turn into another word any more.
      let isSettled = words[index].isSettled
      let strong = Lexicon.match(Lexicon.strongJoints, at: tail)
      if strong > 0, tail.prefix(strong).allSatisfy(\.isSettled) { return index }
      if Lexicon.match(Lexicon.corrections, at: tail) > 0, words[index - 1].endsPhrase {
        return index
      }
      let weak = Lexicon.match(Lexicon.weakJoints, at: tail)
      if weak > 0, startsRequest(tail.dropFirst(weak)) { return index }
      // "Open Safari and": whatever comes next, the app is named.
      if weak > 0, isSettled, verb?.kind == .open { return index }
      if words[index - 1].endsPhrase, startsRequest(tail) { return index }
      index += 1
    }
    return words.endIndex
  }

  private static func startsRequest(_ words: ArraySlice<Token>) -> Bool {
    let core = droppingCourtesies(words)
    // A verb that hasn't settled might still become a noun.
    guard let first = core.first, first.isSettled else { return false }
    return Lexicon.verb(in: core) != nil || startsOpenEnded(core)
  }
}
