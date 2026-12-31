import Foundation

/// A text somebody dictates. It's collected here and written down in one go when they say they're done, so nobody has to
/// fear a pause: thinking for a minute changes nothing. What they say to the app in between never ends up in the text.
public struct Dictation: Sendable, Equatable {
  /// What a sentence did to the dictation.
  public enum Step: Sendable, Equatable {
    case goOn
    /// "Kaido, stop dictating and send it": `then` is "send it".
    case end(then: String)
    /// Nothing gets written.
    case cancel
  }

  /// What was said between two pauses, in order. Line breaks are pieces of their own.
  private var pieces: [String] = []

  public init() {}

  public var isEmpty: Bool { text.isEmpty }

  /// All of it, the way it's written down.
  public var text: String {
    var text = ""
    for piece in pieces {
      if piece.allSatisfy(\.isNewline) {
        while text.last == " " { text.removeLast() }
        text += piece
      } else {
        if let last = text.last, !last.isWhitespace { text += " " }
        text += piece
      }
    }
    return text.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// The end of it, for a small box. It moves on by half a box at a time, so lines don't jump about with every word.
  public func ending(_ limit: Int = 360) -> String {
    let text = text
    guard text.count > limit else { return text }
    let step = limit / 2
    let left = (text.count - limit + step - 1) / step * step
    let rest = text.dropFirst(left)
    return "… "
      + (rest.firstIndex(where: \.isWhitespace).map { rest[rest.index(after: $0)...] } ?? rest)
  }

  /// `isCommon` tells real words from names. After an unfinished sentence, "The" goes on as "the", but "Anna" stays.
  public mutating func hear(_ words: String, isCommon: (String) -> Bool = { _ in true }) -> Step {
    let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !words.isEmpty else { return .goOn }
    let tokens = Token.split(words)
    if let end = Self.end(in: tokens, of: words) {
      add(String(words[..<end.start]), isCommon)
      return end.isCancel ? .cancel : .end(then: end.then)
    }
    switch Self.bare(tokens) {
    case "new line", "next line", "neue zeile", "nächste zeile": pieces.append("\n")
    case "new paragraph", "next paragraph", "neuer absatz", "nächster absatz": pieces.append("\n\n")
    case "scratch that", "delete that", "strike that", "undo that", "remove that", "scratch it",
      "streich das", "lösch das", "lösche das", "nimm das zurück":
      if !pieces.isEmpty { pieces.removeLast() }
    case "start over", "start again", "delete everything", "scratch everything",
      "nochmal von vorne",
      "alles löschen", "lösch alles", "fang nochmal an":
      pieces = []
    default: add(words, isCommon)
    }
    return .goOn
  }

  /// Whether these words end it, so nobody has to wait for the end of a long pause.
  public static func isEnding(_ words: String) -> Bool {
    end(in: Token.split(words), of: words) != nil
  }

  /// Whether they end with "click send".
  public static func isSending(_ words: String) -> Bool {
    end(in: Token.split(words), of: words).map { SendWish.isMeant(by: $0.then) } ?? false
  }

  // MARK: The beginning

  /// "Hey Kaido, please dictate the following: Dear Anna" returns "Dear Anna", and nothing said yet is "". Nil when it's
  /// something else, such as "dictate a message to Anna", which takes more than writing.
  public static func start(_ words: String) -> String? {
    let tokens = Token.split(words)
    var index = 0
    // "Hey Cairo" is the app, "Cairo" alone may be the city.
    while index < tokens.count,
      tokens[index].isName || courtesies.contains(tokens[index].plain)
        || index > 0 && tokens[index - 1].isGreeting
          && AppIdentity.heardAfterHey.contains(tokens[index].plain)
    { index += 1 }
    if let length = longest(writingDown, at: index, in: tokens) {
      return rest(index + length, tokens, words)
    }
    // "Write the following" and then a pause. "Write the following people" is a request.
    if let length = longest(
      [
        "write the following", "type the following", "write down the following",
        "write this down", "schreib folgendes", "schreibe folgendes", "schreib das folgende",
      ],
      at: index, in: tokens)
    {
      let end = index + length
      guard end == tokens.count || tokens[end - 1].isFollowedByMark else { return nil }
      return rest(end, tokens, words)
    }
    var verb = index
    while verb < tokens.count, before.contains(tokens[verb].plain) { verb += 1 }
    guard verb < tokens.count else { return nil }
    let isMisheard = ["dictated", "dictates", "dictator"].contains(tokens[verb].plain)
    let isNoun = nouns.contains(tokens[verb].plain)
    guard isNoun || isMisheard || verbs.contains(tokens[verb].plain) else { return nil }
    var next = verb + 1
    if !tokens[verb].endsSentence {
      while next < tokens.count, next == verb + 1 || !tokens[next - 1].isFollowedByMark,
        let length = announcement(at: next, in: tokens)
      { next += length }
    }
    // "The following, please."
    var end = next
    while end < tokens.count, let length = announcement(at: end, in: tokens) { end += length }
    if end == tokens.count { next = end }
    let hasAnnounced = next > verb + 1
    if isMisheard, !hasAnnounced { return nil }
    if next < tokens.count, !tokens[next - 1].isFollowedByMark {
      guard !elsewhere.contains(tokens[next].plain), !isNoun || hasAnnounced else { return nil }
    }
    return rest(next, tokens, words)
  }

  /// How a dictation begins: where the text should go, if they've said that, and what of it was said already.
  public struct Opening: Equatable, Sendable {
    public var place: String?
    public var words: String
    /// It should also be improved before it's written: "dictate and enhance the following".
    public var isPolished = false

    public init(place: String? = nil, words: String = "", isPolished: Bool = false) {
      (self.place, self.words, self.isPolished) = (place, words, isPolished)
    }
  }

  public static func opening(_ text: String) -> Opening? {
    let isPolished = text.contains(
      #/(?i)\b(?:dictat\w*|diktier\w*)\b.{0,12}\b(?:enhance|improve|polish|clean (?:it |this )?up|refine|verbesser\w*|überarbeite\w*)\b/#
    )
    if let (place, words) = place(text) {
      return Opening(place: place.isEmpty ? nil : place, words: words, isPolished: isPolished)
    }
    return start(text).map { Opening(place: nil, words: $0, isPolished: isPolished) }
  }

  /// It's certain before the sentence is over that somebody dictates, and what they say about it is over: "… and start dictating".
  public static func isAnnounced(_ text: String) -> Bool {
    let words = text.lowercased()
    return [
      "start dictating", "start dictation", "start the dictation", "start to dictate",
      "the following",
      "let me dictate", "dictation mode", "begin dictating", "folgendes", "das folgende",
      "fang an zu diktieren", "starte das diktat", "starte diktat",
    ].contains { words.contains($0) }
  }

  /// "Go to the prompt box and start dictating", "dictate the following into Notes: …": where it should go. Empty when they mean the field where the
  /// cursor is, and nil when they don't say.
  static func place(_ words: String) -> (place: String, words: String)? {
    let tokens = Token.split(words)
    var index = 0
    while index < tokens.count,
      tokens[index].isName || courtesies.contains(tokens[index].plain)
        || ["can", "could", "you", "kannst", "du", "mal"].contains(tokens[index].plain)
        || index > 0 && tokens[index - 1].isGreeting
          && AppIdentity.heardAfterHey.contains(tokens[index].plain)
    { index += 1 }
    guard index < tokens.count else { return nil }
    let rest = String(words[tokens[index].range.lowerBound...])
    let going =
      #/(?i)^(?:go (?:to|into|in)|open(?: up)?|click (?:on|into|in)|click|jump (?:to|into)|switch to|focus(?: on)?|select|put the cursor (?:in|into)|move (?:in)?to|geh(?:e)? (?:mal )?(?:in|ins|zu|zum|zur|auf|an)|öffne|klick(?:e)? (?:mal )?(?:in|ins|auf))\s+(?:the |my |den |die |das |dem )?(.{2,60}?)[,.]?\s+(?:and then|and|then|und dann|und|dann)\s+(?:please |bitte )?(?:start (?:the )?(?:dictating|dictation|to dictate)|begin (?:dictating|the dictation|to dictate)|dictate(?: the following| this)?(?: thing)?|let me dictate|take (?:a |the )?dictation|fang(?:e)? an zu diktieren|starte (?:das |ein )?diktat|diktier(?:e|en)?(?: folgendes| das folgende)?)(?: there| in there| into it| in it)?\s*[:.,?!]*\s*(.*)$/#
      .dotMatchesNewlines()
    let into =
      #/(?i)^(?:(?:start dictating|start dictation|begin dictating|dictate|diktier(?:e)?)(?: and \w+)?(?:\s+(?:the following(?: things?| text| message)?|this|something|a text|folgendes|das folgende|den folgenden text))?|(?:type|write|schreib(?:e)?)\s+(?:the following|this|folgendes))\s+(?:into|in|inside|ins|in den|in die|in das)\s+(?:the |my |a |den |die |das |dem )?([^:.?!]{2,50}?)\s*(?:[:.?!]+\s*(.*))?$/#
      .dotMatchesNewlines()
    var found: (String, String)?
    if let match = rest.wholeMatch(of: going) {
      found = (String(match.1), String(match.2))
    } else if let match = rest.wholeMatch(of: into) {
      found = (String(match.1), match.2.map(String.init) ?? "")
    }
    guard var (place, said) = found else { return nil }
    // "The following prompt box", "this text field": the one in front of them.
    var isThis = false
    if let word = place.split(separator: " ").first, place.count > word.count + 1,
      pointing.contains(word.lowercased())
    {
      isThis = true
      place = String(place.dropFirst(word.count + 1))
    }
    let plain = place.lowercased()
    if ["here", "there", "hier", "it"].contains(plain) || isThis && !fields.contains(plain) {
      return ("", said)
    }
    // "Dictate this in German" is no place to go to.
    guard place.split(separator: " ").count <= 6, !notAPlace.contains(plain) else { return nil }
    return (place, said)
  }

  private static let pointing: Set = [
    "this", "following", "current", "same", "dieses", "diese", "diesen", "folgendes", "folgende",
    "aktuelle",
  ]
  /// The one big field of a window, as people call it.
  public static let fields: Set = [
    "prompt", "prompt box", "prompt field", "prompt bar", "text box", "textbox", "text field",
    "input", "input field", "input box", "chat box", "chat field", "message box", "message field",
    "prompt window", "eingabefeld", "textfeld", "chatfeld", "nachrichtenfeld", "chat",
  ]
  private static let notAPlace: Set = [
    "english", "german", "french", "spanish", "italian", "portuguese",
    "deutsch", "englisch", "bold", "capitals", "quotes", "a moment", "a minute", "general",
  ]

  private static func rest(_ index: Int, _ tokens: [Token], _ words: String) -> String {
    guard index < tokens.count else { return "" }
    return String(words[tokens[index].range.lowerBound...])
  }

  private static let courtesies: Set<String> = [
    "hey", "hei", "hay", "hi", "hello", "ok", "okay", "so", "um", "uh", "oh", "ah", "well",
    "please", "now",
    "just",
    "and", "then", "actually", "alright", "right", "great", "yeah", "yes", "cool", "perfect",
    "bitte",
    "jetzt", "also", "gut", "ja", "äh", "ähm", "super",
  ]

  /// All that may come before the verb. "Don't", "how" and "he" aren't in it, so those stay what they are.
  private static let before: Set<String> = courtesies.union([
    "i", "i'd", "i'll", "i'm", "want", "wanted", "wanna", "would", "like", "love", "to", "need",
    "have", "will",
    "going", "gonna", "gotta", "let", "let's", "me", "us", "we", "can", "could", "may", "you",
    "help", "start", "begin",
    "take", "turn", "switch", "go", "into", "on", "enter", "activate", "enable", "open", "the", "a",
    "my",
    "some", "something", "quickly", "maybe", "think", "ready",
    "ich", "möchte", "will", "würde", "gern", "gerne", "dir", "was", "etwas", "das", "folgende",
    "folgendes",
    "folgenden", "mal", "kurz", "einen", "text", "lass", "mich", "eine", "ein", "nachricht",
    "kannst", "könntest",
    "du", "den", "starte", "beginne", "muss", "einfach",
  ])

  private static let verbs: Set<String> = [
    "dictate", "dictating", "diktieren", "diktiere", "diktier",
  ]
  private static let nouns: Set<String> = ["dictation", "diktat", "diktiermodus"]

  private static let writingDown = [
    "write down what i say", "write down what i'm saying", "write down everything i say",
    "write what i say", "write what i'm saying", "write exactly what i say",
    "write everything i say",
    "type what i say", "type what i'm saying", "type everything i say", "type exactly what i say",
    "schreib auf was ich sage", "schreib was ich sage", "schreibe was ich sage", "schreib mit",
    "schreib alles auf was ich sage", "tipp was ich sage",
  ]

  /// What people say about the text before it begins: "the following", "something for me", "this:".
  private static func announcement(at index: Int, in tokens: [Token]) -> Int? {
    if let length = longest(
      [
        "the following text", "the following message", "the following sentence",
        "the following email",
        "the following thing", "the following things", "and enhance", "and improve", "and polish",
        "and clean up", "and correct", "and refine", "and fix", "und verbessere", "und korrigiere",
        "the following", "following", "something", "some text", "a text", "a message", "a note",
        "an email",
        "a letter", "a sentence", "a paragraph", "what i say", "what i'm saying",
        "what i'm going to say",
        "what i say now", "everything i say", "text", "mode", "for me", "to you", "in here",
        "into this field", "in this field", "into this", "real quick",
        "folgendes", "das folgende", "den folgenden text", "folgenden text", "etwas",
        "für mich", "starten", "an", "beginnen", "einen text", "eine nachricht", "was ich sage",
      ],
      at: index, in: tokens)
    {
      return length
    }
    // "Dictate this." is an announcement, "dictate this is great" isn't.
    guard
      [
        "this", "that", "it", "das", "was", "please", "now", "here", "okay", "ok", "quickly",
        "bitte", "jetzt",
      ]
      .contains(tokens[index].plain)
    else { return nil }
    return index + 1 == tokens.count || tokens[index].isFollowedByMark
      || announcement(at: index + 1, in: tokens) != nil ? 1 : nil
  }

  /// "Dictate a message to Anna", "dictation in Notes": somewhere has to be opened first.
  private static let elsewhere: Set<String> = [
    "to", "in", "into", "about", "for", "with", "using", "is", "settings", "feature", "works",
    "software", "app",
    "an", "für", "über", "mit", "ist",
  ]

  // MARK: The end

  private struct End {
    var start: String.Index
    var then = ""
    var isCancel = false
  }

  /// Whatever stops it, at the end of a sentence or in the middle of what was said. With the app's name in front it always
  /// counts. Without, only where a new sentence begins, so "I told him to stop dictating" is just text.
  private static func end(in tokens: [Token], of words: String) -> End? {
    // From the front: "stop dictating and stop the music" has two of them.
    for index in tokens.indices {
      if let end = sending(at: index, in: tokens, of: words) { return end }
      if let end = parting(at: index, in: tokens) { return end }
      guard let (length, isStrong, isCancel) = ending(at: index, in: tokens) else { continue }
      var first = index
      while first > 0, between.contains(tokens[first - 1].plain) { first -= 1 }
      var isNamed =
        first > 0
        && (tokens[first - 1].isName
          || isStrong && AppIdentity.heardAfterHey.contains(tokens[first - 1].plain))
      if isNamed {
        first -= 1
        while first > 0, calling(at: first - 1, in: tokens) { first -= 1 }
      } else if first > 0, !tokens[first - 1].endsSentence {
        // "See you now stop dictating": the "now" belongs to the text.
        first = index
      }
      // "Haido, stop dictating": one word where the name belongs is the name, only misheard.
      if !isNamed, isStrong, first > 0, first == 1 || tokens[first - 2].endsSentence,
        !notACommand.contains(tokens[first - 1].plain), !tokens[first - 1].endsSentence
      {
        (first, isNamed) = (first - 1, true)
      }
      var next = index + length
      var isNamedAfter = false
      while next < tokens.count, tokens[next].isName || trailing.contains(tokens[next].plain) {
        if tokens[next].isName { isNamedAfter = true }
        next += 1
      }
      let isBeginning = first == 0 || tokens[first - 1].endsSentence
      if !isNamed, !(isNamedAfter && isBeginning) {
        guard isStrong else { continue }
        let isLast =
          next == tokens.count
          || SendWish.isMeant(by: String(words[tokens[next].range.lowerBound...]))
        guard isBeginning || isLast && !notACommand.contains(tokens[first - 1].plain)
        else { continue }
      }
      var then = ""
      if next < tokens.count {
        // Something more: "and send it". Anything else means that it was no command after all.
        guard connectives.contains(tokens[next].plain) || tokens[next - 1].isFollowedByMark
        else { continue }
        while next < tokens.count, connectives.contains(tokens[next].plain) { next += 1 }
        if next < tokens.count { then = String(words[tokens[next].range.lowerBound...]) }
      }
      return End(start: tokens[first].range.lowerBound, then: then, isCancel: isCancel)
    }
    return nil
  }

  /// "See you tomorrow. Click send." It ends there, and off it goes. "Then you just click send" is about somebody else, and "fill in your name and press
  /// enter" as well.
  private static func sending(at index: Int, in tokens: [Token], of words: String) -> End? {
    let isSend = longest(SendWish.sending, at: index, in: tokens) != nil
    guard isSend || longest(SendWish.entering, at: index, in: tokens) != nil,
      SendWish.rest(after: String(words[tokens[index].range.lowerBound...])) != nil
    else { return nil }
    var first = index
    while first > 0, between.contains(tokens[first - 1].plain) || tokens[first - 1].isName {
      first -= 1
    }
    let isOnItsOwn = first == 0 || tokens[first - 1].endsSentence
    if !isOnItsOwn {
      let isNamed = tokens[first..<index].contains(where: \.isName)
      guard isNamed || isSend, !notACommand.contains(tokens[first - 1].plain) else { return nil }
    }
    return End(
      start: tokens[first].range.lowerBound, then: String(words[tokens[index].range.lowerBound...]))
  }

  /// "Goodbye, Kaido": it's written down, and the app goes out of sight.
  private static func parting(at index: Int, in tokens: [Token]) -> End? {
    guard let length = longest(Farewell.phrases, at: index, in: tokens),
      index + length == tokens.count - 1,
      tokens[index + length].isName || Farewell.isTheApp(tokens[index + length].plain)
    else { return nil }
    var first = index
    while first > 0, between.contains(tokens[first - 1].plain) { first -= 1 }
    return End(start: tokens[first].range.lowerBound, then: "hide")
  }

  /// The "hey" and "okay" before the name. In "that's okay Kaido, stop dictating" it belongs to the text.
  private static func calling(at index: Int, in tokens: [Token]) -> Bool {
    let word = tokens[index].plain
    if ["hey", "hei", "hay", "um", "uh", "äh", "ähm"].contains(word) || tokens[index].isName {
      return true
    }
    guard ["ok", "okay", "so", "alright", "and", "und"].contains(word) else { return false }
    return index == 0 || tokens[index - 1].isFollowedByMark
  }

  private static func ending(at index: Int, in tokens: [Token]) -> (
    Int, isStrong: Bool, isCancel: Bool
  )? {
    if let length = longest(cancelling, at: index, in: tokens) { return (length, true, true) }
    // "Catastrop dictating": the name and "stop", heard as one word.
    if index + 1 < tokens.count,
      ["dictating", "dictation", "dictate"].contains(tokens[index + 1].plain),
      tokens[index].plain.contains(#/^\w{2,8}st?r?op+(?:ed|s)?$/#), tokens[index].plain != "nonstop"
    {
      return (2, true, false)
    }
    if let length = longest(strong, at: index, in: tokens) { return (length, true, false) }
    if let length = longest(
      [
        "cancel", "cancel that", "forget it", "never mind", "discard", "discard that", "discard it",
        "vergiss es", "verwerfen", "abbrechen",
      ], at: index, in: tokens)
    {
      return (length, false, true)
    }
    return longest(weak, at: index, in: tokens).map { ($0, false, false) }
  }

  private static let cancelling = [
    "cancel dictation", "cancel the dictation", "cancel dictating", "discard dictation",
    "discard the dictation",
    "diktat abbrechen", "diktat verwerfen",
  ]
  private static let strong = [
    "stop dictating", "stop dictation", "stop the dictation", "stop dictate", "stop the dictating",
    "stopped dictating",
    "end dictation", "end the dictation", "end dictating", "finish dictating", "finish dictation",
    "finish the dictation",
    "quit dictation", "dictation off", "dictation over", "turn off dictation", "i'm done dictating",
    "done dictating",
    "diktat beenden", "diktat stoppen", "diktat ende", "diktat aus", "stopp diktat",
    "stoppe das diktat",
    "stopp das diktat", "beende das diktat", "beende diktat", "hör auf zu diktieren",
    "ende des diktats",
  ]
  /// Things people say all the time. They need the name.
  private static let weak = [
    "stop", "stop writing", "stop typing", "stop recording", "stop listening", "stop it",
    "stop now", "done", "i'm done",
    "that's it", "that's all", "finish", "finished", "i'm finished", "end", "write it",
    "write it down", "insert it",
    "put it in", "stopp", "fertig", "ich bin fertig", "das war's", "das wars", "ende", "aufhören",
    "hör auf",
  ]
  private static let between: Set<String> = [
    "hey", "ok", "okay", "please", "now", "um", "uh", "so", "alright", "bitte", "jetzt", "and",
    "und", "äh", "ähm",
  ]
  private static let trailing: Set<String> = [
    "please", "now", "thanks", "thank", "you", "bitte", "danke", "jetzt", "here",
  ]
  private static let connectives: Set<String> = ["and", "then", "und", "dann"]
  /// "I asked them to stop dictating."
  private static let notACommand: Set<String> = [
    "to", "not", "don't", "never", "would", "will", "should", "must", "can", "can't", "cannot",
    "could", "didn't", "won't",
    "they", "he", "she", "we", "you", "i", "just", "that", "who", "people", "nicht", "zu",
  ]

  // MARK: Writing it well

  private mutating func add(_ words: String, _ isCommon: (String) -> Bool) {
    var words = Self.withoutHesitation(words)
    words = MathNotation.dictated(words)
    guard words.contains(where: { $0.isLetter || $0.isNumber || $0.isSymbol }) else { return }
    if let last = pieces.last, last.last?.isNewline == false {
      // A pause in the middle of a sentence. The recognizer has ended it and begun a new one.
      if Self.isUnfinished(last) {
        pieces[pieces.count - 1] = last.trimmingCharacters(in: CharacterSet(charactersIn: ".…"))
        words = Self.continuing(words, isCommon)
      }
    } else {
      words = words.prefix(1).uppercased() + words.dropFirst()
    }
    pieces += Self.broken(words)
  }

  /// "Dear Anna, new line, thank you" has a line break in it. "A new line of shoes" hasn't.
  private static func broken(_ words: String) -> [String] {
    let tokens = Token.split(words)
    var result: [String] = []
    var from = words.startIndex
    var index = 0
    while index < tokens.count {
      guard
        let length = longest(
          ["new line", "new paragraph", "neue zeile", "neuer absatz"], at: index, in: tokens),
        index == 0 || tokens[index - 1].isFollowedByMark
          || !determiners.contains(tokens[index - 1].plain),
        index + length == tokens.count
          || !["of", "for", "in", "von"].contains(tokens[index + length].plain)
      else {
        index += 1
        continue
      }
      let before = words[from..<tokens[index].range.lowerBound].trimmingCharacters(in: .whitespaces)
      if !before.isEmpty { result.append(before) }
      result.append(["paragraph", "absatz"].contains(tokens[index + 1].plain) ? "\n\n" : "\n")
      index += length
      from = index < tokens.count ? tokens[index].range.lowerBound : words.endIndex
    }
    let rest = words[from...].trimmingCharacters(in: .whitespaces)
    if !rest.isEmpty {
      result.append(result.isEmpty ? rest : rest.prefix(1).uppercased() + rest.dropFirst())
    }
    return result
  }

  private static let determiners: Set<String> = [
    "a", "the", "this", "that", "our", "my", "your", "their", "his", "her", "whole", "every",
    "another", "one", "entire",
    "each", "brand", "eine", "einer", "die", "der", "diese", "unsere",
  ]

  /// "Um, I think, uh, we should" is "I think, we should". A German "um acht" keeps its "um".
  static func withoutHesitation(_ words: String) -> String {
    var text = words
    text.replace(/(?i)(^|[\s])(?:uh|uhm|erm|ähm|äh|hmm)(?:[,.…]+|(?=\s)|$)/) { $0.output.1 }
    text.replace(/(?i)(^|[\s])um[,.…]+(?=\s|$)/) { $0.output.1 }
    text.replace(/[ \t]{2,}/, with: " ")
    text = text.trimmingCharacters(in: .whitespaces)
    guard text != words, let first = text.first, first.isLowercase, words.first?.isUppercase == true
    else { return text }
    return first.uppercased() + text.dropFirst()
  }

  private static func isUnfinished(_ piece: String) -> Bool {
    guard let last = Token.split(piece).last, !piece.hasSuffix("?"), !piece.hasSuffix("!") else {
      return false
    }
    return piece.last == "," || piece.hasSuffix("…") || piece.hasSuffix("...")
      || openEnds.contains(last.plain)
  }

  private static func continuing(_ words: String, _ isCommon: (String) -> Bool) -> String {
    guard let first = Token.split(words).first, first.plain != "i", !first.plain.hasPrefix("i'")
    else { return words }
    let word = String(words[first.range])
    let isAcronym = word.count > 1 && word == word.uppercased()
    guard !isAcronym, isCommon(word.lowercased()) else { return words }
    return words.prefix(1).lowercased() + words.dropFirst()
  }

  /// A sentence doesn't end with these.
  private static let openEnds: Set<String> = [
    "and", "or", "with", "for", "to", "a", "an", "the", "of", "into", "from", "but", "because",
    "if", "my", "your", "our",
    "their", "about", "is", "are", "was", "were", "at", "by", "than", "very", "really", "when",
    "where", "which",
    "und", "oder", "aber", "weil", "mit", "für", "den", "dem", "der", "die", "das", "ein", "eine",
    "einen", "mein", "meine",
    "dass", "wenn", "im", "am", "zum", "zur", "von", "ist", "sind", "sehr",
  ]

  // MARK: Words

  struct Token {
    var plain: String
    var range: Range<String.Index>
    /// What stands between this word and the next.
    var mark: Substring

    var isFollowedByMark: Bool { mark.contains { ",.:;!?…–—\n".contains($0) } }
    var endsSentence: Bool { mark.contains { ".:;!?…\n".contains($0) } }
    /// Said quickly, "hey Kaido" is one word: "Heikido".
    var isName: Bool {
      let names = AppIdentity.spokenNames.union(AppIdentity.heardAs)
      if names.contains(plain) { return true }
      return ["hey", "hei", "hay", "he"].contains {
        plain.hasPrefix($0) && names.contains(String(plain.dropFirst($0.count)))
      }
    }
    var isGreeting: Bool { ["hey", "hei", "hay", "hi", "ok", "okay"].contains(plain) }

    static func split(_ words: String) -> [Token] {
      var tokens: [Token] = []
      var index = words.startIndex
      func isPart(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "'" || character == "’"
          || character == "-"
      }
      while index < words.endIndex {
        guard isPart(words[index]) else {
          index = words.index(after: index)
          continue
        }
        var end = index
        while end < words.endIndex, isPart(words[end]) { end = words.index(after: end) }
        let word = words[index..<end].lowercased().replacingOccurrences(of: "’", with: "'")
        if let last = tokens.indices.last {
          tokens[last].mark = words[tokens[last].range.upperBound..<index]
        }
        tokens.append(Token(plain: word, range: index..<end, mark: words[end...]))
        index = end
      }
      return tokens
    }
  }

  private static func bare(_ tokens: [Token]) -> String {
    var tokens = tokens[...]
    while tokens.count > 1, let first = tokens.first, first.isName || between.contains(first.plain)
    { tokens.removeFirst() }
    while tokens.count > 1, let last = tokens.last, last.isName || trailing.contains(last.plain) {
      tokens.removeLast()
    }
    return tokens.map(\.plain).joined(separator: " ")
  }

  /// How many words the longest of these phrases takes here.
  static func longest(_ phrases: [String], at index: Int, in tokens: [Token]) -> Int? {
    var best: Int?
    for phrase in phrases {
      let words = phrase.split(separator: " ")
      guard index + words.count <= tokens.count, words.count > best ?? 0,
        zip(words, tokens[index...]).allSatisfy({ $0 == $1.plain })
      else { continue }
      best = words.count
    }
    return best
  }
}
