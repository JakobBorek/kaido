import WingsuitCore

/// "Skip to one minute twenty", "go back ten seconds", "next song", "search for chill music on Spotify".
enum MediaGrammar {
  private static let songs: Set<String> = ["song", "track", "title", "one", "lied", "titel"]
  private static let toward: Set<String> = [
    "skip", "jump", "go", "seek", "scrub", "forward", "fast", "ahead", "set", "move", "put",
    "spring", "springe",
    "geh", "spul", "spule",
  ]
  private static let filler: Set<String> = [
    "to", "it", "song", "track", "music", "video", "in", "of", "mark", "at", "second", "zu", "auf",
    "vor", "me",
    "player", "position", "playback", "by", "um", "for",
  ]

  static func command(_ words: [String]) -> MediaCommand? {
    let text = words.joined(separator: " ")
    switch text {
    case "next", "skip", "next song", "next track", "skip song", "skip track", "play next song",
      "play next track", "skip to next song", "nachster song", "nachstes lied", "nachster titel":
      return .next
    case "previous song", "previous track", "play previous song", "go back song",
      "go back one song",
      "last song again", "vorheriges lied", "letzter song":
      return .previous
    default: break
    }
    guard let verb = words.first else { return nil }
    let isBack =
      ["rewind", "back"].contains(verb) || words.starts(with: ["go", "back"])
      || words.starts(with: ["skip", "back"]) || words.starts(with: ["jump", "back"])
    guard isBack || toward.contains(verb) else { return nil }
    var rest = words[...]
    // Up to where the time begins, every word has to belong to it.
    while let word = rest.first, number(word) == nil {
      guard
        toward.contains(word) || filler.contains(word)
          || isBack && ["rewind", "back"].contains(word)
      else { return nil }
      rest.removeFirst()
    }
    let isTarget =
      words.dropLast(rest.count).last.map { ["to", "at", "zu", "auf"].contains($0) } ?? false
    var after = Array(rest)
    guard let seconds = time(&after), after.allSatisfy(filler.contains) else { return nil }
    if isTarget { return .seek(seconds) }
    return .skip(isBack ? -seconds : seconds)
  }

  /// "1 : 20", "one minute and twenty seconds", "90 seconds", "one minute twenty". Takes what it has read away.
  private static func time(_ words: inout [String]) -> Double? {
    var (minutes, seconds): (Double?, Double?) = (nil, nil)
    var index = 0
    func read() -> Double? {
      guard index < words.count, let first = number(words[index]) else { return nil }
      index += 1
      // "Twenty five"
      if first >= 20, first.truncatingRemainder(dividingBy: 10) == 0, index < words.count,
        let ones = number(words[index]), ones < 10, words[index].first?.isNumber == false
      {
        index += 1
        return first + ones
      }
      return first
    }
    guard let first = read() else { return nil }
    if index < words.count, words[index] == ":" {
      index += 1
      guard let more = read(), more < 60 else { return nil }
      (minutes, seconds) = (first, more)
    } else if index < words.count, ["minute", "minutes", "min", "minuten"].contains(words[index]) {
      minutes = first
      index += 1
      if index < words.count, ["and", "und"].contains(words[index]) { index += 1 }
      if let more = read() {
        seconds = more
        if index < words.count, isSecond(words[index]) { index += 1 }
      }
    } else if index < words.count, isSecond(words[index]) {
      seconds = first
      index += 1
    } else {
      return nil
    }
    words.removeFirst(index)
    return (minutes ?? 0) * 60 + (seconds ?? 0)
  }

  private static func isSecond(_ word: String) -> Bool {
    ["second", "seconds", "sec", "sekunde", "sekunden"].contains(word)
  }

  static func number(_ word: String) -> Double? {
    if let value = Double(word), value >= 0, value < 10_000 { return value }
    let names = [
      "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten",
      "eleven", "twelve",
      "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen",
    ]
    if let index = names.firstIndex(of: word) { return Double(index) }
    let tens = ["twenty", "thirty", "forty", "fifty"]
    return tens.firstIndex(of: word).map { Double($0 + 2) * 10 }
  }

  /// "search for chill music on Spotify": what to look for and where.
  static func search(_ words: [String]) -> (range: Range<Int>, app: String)? {
    guard words.count >= 4, let app = words.last, ["spotify", "music"].contains(app),
      ["on", "in"].contains(words[words.count - 2])
    else { return nil }
    for start in [["search", "for"], ["look", "for"], ["look", "up"], ["find"], ["search"]]
    where words.starts(with: start) && words.count > start.count + 2 {
      return (start.count..<(words.count - 2), app)
    }
    return nil
  }
}
