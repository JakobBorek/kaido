import Foundation
import WingsuitCore

/// Recognizes the commands that need no model. It only says yes when the whole first part of the
/// sentence is one of them: "open the file Anna sent" is not "open" plus something it ignored.
struct InstantGrammar: Sendable {
  /// Finds an app by name. Only certain matches count here.
  var resolve: @Sendable (String) -> AppCandidate?
  /// Whether "skip to 1:20" is about a player that can be told so.
  var canSeek: @Sendable () -> Bool = { false }
  /// What the user has in front of them, if it has been read.
  var screen: @Sendable () -> AXSnapshot? = { nil }

  func parse(_ text: String) -> InstantParse? {
    guard text.count <= 400 else { return nil }
    var words = Words(text)
    words.dropLeading(Self.leadingFillers)
    words.dropTrailing(Self.trailingFillers)
    guard !words.isEmpty else { return nil }
    if let typing = parseQuoted(words) { return typing }

    // The longest first part that is a command wins, so an "and" inside a name isn't cut.
    for cut in cuts(in: words.all) {
      let first = Words.droppingTrailing(words.all[..<cut.end], Self.trailingFillers)
      guard var command = command(first, in: words), !isAboutTheScreen(command) else { continue }
      let rest = words.all[cut.next...]
      // "Find Slow River and play it" isn't looked up on the page. It's searched for, and the rest is about what comes.
      if case .find(let what) = command, let next = rest.first,
        MoveGrammar.orders.contains(next.text)
      {
        command = .direct(.search(what, place: nil))
      }
      // "What's on tomorrow, and write it to Tom": whoever writes has to know what's on.
      if case .direct(.plan(let plan)) = command, plan.deed == .show, !rest.isEmpty { return nil }
      // "scroll up and down" is one wish, not two.
      if case .scroll = command, let next = rest.first, ScrollDirection(rawValue: next.text) != nil
      {
        return nil
      }
      return InstantParse(command: command, remainder: remainder(rest, of: words, after: command))
    }
    return nil
  }

  /// Less certain than `parse`, for when nothing else has worked.
  func guess(_ text: String) -> DirectMove? {
    if case .direct(let move)? = parse(text)?.command { return move }
    var words = Words(String(text.prefix(400)))
    words.dropLeading(Self.leadingFillers)
    words.dropTrailing(Self.trailingFillers)
    guard !words.isEmpty else { return nil }
    return MoveGrammar(words: words.all, sentence: words, resolve: resolve).guess()
  }

  // MARK: Parts of a sentence

  private struct Cut {
    /// The first part ends here…
    var end: Int
    /// …and the next one starts here.
    var next: Int
  }

  private func cuts(in words: [Words.Word]) -> [Cut] {
    var result = [Cut(end: words.count, next: words.count)]
    var index = words.count - 1
    while index > 0 {
      guard Self.connectors.contains(words[index].text) else {
        index -= 1
        continue
      }
      var start = index
      while start > 1, Self.connectors.contains(words[start - 1].text) { start -= 1 }
      result.append(Cut(end: start, next: index + 1))
      index = start - 1
    }
    return result
  }

  /// "open Notes and Calendar" leaves "Calendar", which only makes sense with its verb.
  private func remainder(
    _ rest: ArraySlice<Words.Word>, of words: Words, after command: InstantCommand
  ) -> String? {
    guard !rest.isEmpty else { return nil }
    let text = words.text(of: rest)
    if case .openApp = command, resolve(text)?.confidence == 1 { return "open \(text)" }
    // "Put Safari on the left and Notes on the right"
    if case .direct(.change(.window, _, _)) = command,
      !["put", "move"].contains(rest.first?.text ?? ""),
      parse("put \(text)")?.remainder == nil,
      case .direct(.change(.window, _, _))? = parse("put \(text)")?.command
    {
      return "put \(text)"
    }
    return text
  }

  // MARK: Commands

  private func command(_ words: [Words.Word], in sentence: Words) -> InstantCommand? {
    let texts = words.map(\.text)
    let essential = texts.filter { !Self.articles.contains($0) }
    if let fixed = Self.phrases[essential.joined(separator: " ")] { return fixed }
    if let volume = VolumeGrammar.command(essential) { return volume }
    if let volume = VolumeGrammar.command(about: essential, isPlaying: canSeek) { return volume }
    if let media = MediaGrammar.command(essential) {
      // "Next song" is a key on the keyboard. A time, or only "next", may be about something else.
      let isKey = [.next, .previous].contains(media) && essential.count > 1
      if isKey || canSeek() { return .media(media) }
    }
    if let kept = keptApps(texts, words, in: sentence) { return .quitAll(except: kept) }
    if let move = MoveGrammar(words: words, sentence: sentence, resolve: resolve).move() {
      return .direct(move)
    }
    if let plan = PlanGrammar(words: words, sentence: sentence).request() {
      return .direct(.plan(plan))
    }
    if let job = FileGrammar(words: words, sentence: sentence).job() { return .direct(.files(job)) }
    if let sketches = SketchGrammar.sketches(texts) { return .sketch(sketches) }
    guard let verb = texts.first else { return nil }
    switch verb {
    case "scroll": return scroll(Array(essential.dropFirst()))
    case "press", "hit", "druck", "drucke", "pressiona", "aperta":
      return press(Array(texts.dropFirst()))
    case "find": return find(words, in: sentence)
    case "search": return searchPage(words, in: sentence)
    case "type": return type(words, in: sentence)
    default: return app(words, texts, in: sentence)
    }
  }

  /// "Close every app", "quit everything except Spotify and Mail". Nil when it's about something else.
  private func keptApps(
    _ texts: [String], _ words: [Words.Word], in sentence: Words
  ) -> [AppCandidate]? {
    guard let verb = texts.first,
      ["close", "quit", "exit", "kill", "beende", "schliesse"].contains(verb)
    else { return nil }
    let split = texts.firstIndex { ["except", "but", "apart", "besides", "ausser"].contains($0) }
    let what = texts[1..<(split ?? texts.count)].filter {
      ![
        "of", "my", "the", "open", "running", "other", "down", "out", "at", "once", "these",
        "those",
      ].contains($0)
    }
    guard
      [
        ["everything"], ["all"], ["all", "apps"], ["every", "app"], ["every", "single", "app"],
        ["all", "applications"], ["every", "application"], ["all", "programs"], ["apps"], ["alles"],
        ["alle", "apps"], ["alle", "programme"],
      ].contains(what)
    else { return nil }
    guard let split else { return [] }
    var kept: [AppCandidate] = []
    var start = split + 1
    while start < texts.count, ["for", "from"].contains(texts[start]) { start += 1 }
    var end = start
    while end <= texts.count {
      if end == texts.count || Self.connectors.contains(texts[end]) || texts[end] == "or" {
        if end > start {
          // An app it doesn't know must not be closed by mistake.
          guard let app = resolve(sentence.text(of: words[start..<end])) else { return nil }
          kept.append(app)
        }
        start = end + 1
      }
      end += 1
    }
    return kept.isEmpty ? nil : kept
  }

  private func app(
    _ words: [Words.Word], _ texts: [String], in sentence: Words
  ) -> InstantCommand? {
    for (verb, use) in Self.appVerbs
    where texts.count > verb.count && Array(texts.prefix(verb.count)) == verb {
      let object = words[verb.count...]
      guard let app = resolve(sentence.text(of: object)) else { return nil }
      switch use {
      case .open: return app.confidence >= 0.85 ? .openApp(app) : nil
      // "start the music" and "show my messages" may well mean something else.
      case .openIfCertain:
        let hasArticle = object.first.map { Self.articles.contains($0.text) } ?? false
        return app.confidence == 1 && !hasArticle ? .openApp(app) : nil
      case .quit: return app.confidence == 1 ? .quitApp(app) : nil
      }
    }
    return nil
  }

  private func scroll(_ words: [String]) -> InstantCommand? {
    var direction: ScrollDirection?
    var pages = 0.8
    for word in words {
      if let match = ScrollDirection(rawValue: word) {
        guard direction == nil else { return nil }
        direction = match
      } else if let number = Self.numbers[word] ?? Double(word) {
        guard (0.1...50).contains(number) else { return nil }
        pages = number
      } else if let amount = Self.amounts[word] {
        pages = amount
      } else if !["page", "pages", "time", "times", "by", "further", "more"].contains(word) {
        return nil
      } else if word.hasPrefix("page"), pages == 0.8 {
        pages = 1
      }
    }
    return direction.map { .scroll($0, pages: pages) }
  }

  /// All words must be keys. "Press Send" is a button, not a key.
  private func press(_ words: [String]) -> InstantCommand? {
    var modifiers: KeyModifiers = []
    var key: String?
    var pending = words.filter { !["the", "+", "-", "key", "button", "bar"].contains($0) }[...]
    while let word = pending.popFirst() {
      if let modifier = Self.modifierSymbols[word] ?? KeyModifiers(name: word) {
        guard key == nil else { return nil }
        modifiers.insert(modifier)
        continue
      }
      guard key == nil else { return nil }
      if let next = pending.first, let name = Self.keys["\(word) \(next)"] {
        pending.removeFirst()
        key = name
      } else if let name = Self.keys[word] {
        key = name
      } else if word.count == 1, let character = word.first,
        character.isLetter || character.isNumber
      {
        key = word
      } else {
        return nil
      }
    }
    guard let key, key.count > 1 || !modifiers.isEmpty else { return nil }
    return .press(chord: (modifiers.names + [key]).joined(separator: "+"))
  }

  private func find(_ words: [Words.Word], in sentence: Words) -> InstantCommand? {
    var object = Array(words.dropFirst())
    let onPage = [["on", "this", "page"], ["on", "the", "page"], ["in", "this", "page"]]
    let stripped = Words.droppingTrailing(object[...], onPage)
    let isOnPage = stripped.count < object.count
    object = Array(stripped.drop { ["hier", "here", "mal", "mir", "me"].contains($0.text) })
    guard let first = object.first, !object.isEmpty else { return nil }
    if !isOnPage {
      guard object.count <= 3, !Self.vagueStarts.contains(first.text) else { return nil }
    }
    return .find(sentence.text(of: object[...]))
  }

  /// "search this page for invoices"
  private func searchPage(_ words: [Words.Word], in sentence: Words) -> InstantCommand? {
    let texts = words.map(\.text)
    guard texts.count > 4, ["this", "the"].contains(texts[1]), texts[2] == "page",
      texts[3] == "for"
    else { return nil }
    return .find(sentence.text(of: words[4...]))
  }

  private func type(_ words: [Words.Word], in sentence: Words) -> InstantCommand? {
    let object = words.dropFirst()
    guard let first = object.first, object.count <= 6, !Self.describedTexts.contains(first.text)
    else { return nil }
    return .type(sentence.text(of: object))
  }

  /// Quotes say exactly what to type or find, so anything may be inside them.
  private func parseQuoted(_ words: Words) -> InstantParse? {
    guard let verb = words.all.first?.text, ["type", "write", "find"].contains(verb),
      let opening = words.all.dropFirst().first, let close = Self.quotes[opening.text],
      let end = words.original.range(
        of: close, range: opening.range.upperBound..<words.original.endIndex)
    else { return nil }
    let quoted = String(words.original[opening.range.upperBound..<end.lowerBound])
    guard !quoted.isEmpty else { return nil }
    var rest = Words(String(words.original[end.upperBound...]))
    rest.dropLeading(Self.connectors.map { [$0] })
    rest.dropTrailing(Self.trailingFillers)
    let texts = rest.all.map(\.text)
    let isOnlyFiller =
      texts.allSatisfy { Self.connectors.contains($0) }
      || Self.trailingFillers.contains(texts) || texts == ["on", "this", "page"]
    // "type 'hello' into the search field" needs the model to find the field.
    if !isOnlyFiller,
      let first = words.original[end.upperBound...].first(where: { !$0.isWhitespace })
    {
      let next = Words(String(words.original[end.upperBound...])).all.first?.text ?? ""
      guard Self.connectors.contains(next) || Self.connectors.contains(String(first)) else {
        return nil
      }
    }
    return InstantParse(
      command: verb == "find" ? .find(quoted) : .type(quoted),
      remainder: isOnlyFiller ? nil : rest.text(of: rest.all[...]))
  }
}
