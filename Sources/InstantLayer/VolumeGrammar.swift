import WingsuitCore

/// "Volume to 40 percent", "turn it up a bit", "Lautstärke um 20 Prozent runter". Every word has to belong to it:
/// "turn up the heating" and "turn up YouTube" aren't about the Mac.
enum VolumeGrammar {
  private static let topics: Set<String> = [
    "volume", "sound", "audio", "loudness", "music", "lautstarke", "ton", "musik",
  ]
  private static let loud: [String: Int] = [
    "louder": 1, "lauter": 1, "quieter": -1, "softer": -1, "leiser": -1,
  ]
  /// "100 percent loud". Without a number it says too little.
  private static let level: Set<String> = ["loud", "laut"]
  private static let directions: [String: Int] = [
    "up": 1, "raise": 1, "increase": 1, "higher": 1, "hoch": 1, "rauf": 1, "hoher": 1, "crank": 1,
    "down": -1, "lower": -1, "decrease": -1, "reduce": -1, "runter": -1, "niedriger": -1,
  ]
  private static let targets: Set<String> = ["to", "at", "auf"]
  private static let steps: Set<String> = ["by", "um"]
  private static let percents: Set<String> = ["percent", "%", "prozent"]
  private static let extremes: [String: Int] = [
    "max": 100, "maximum": 100, "full": 100, "maximal": 100, "half": 50, "halfway": 50,
    "minimum": 0, "min": 0, "zero": 0, "null": 0,
  ]
  private static let amounts: [String: Int] = [
    "bit": 5, "little": 5, "slightly": 5, "etwas": 5, "bisschen": 5, "lot": 25, "much": 25,
    "viel": 25,
  ]
  private static let neutral: Set<String> = [
    "turn", "make", "set", "put", "change", "adjust", "it", "mac", "mac's", "macs", "computer",
    "computer's", "system", "main", "master", "overall", "total", "whole", "of", "on", "mach",
    "mache", "stell", "stelle", "dreh", "drehe", "es", "die", "den", "das", "ein", "level", "der",
    "vom",
  ]
  private static let ones: [String: Int] = [
    "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
    "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14,
    "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19,
  ]
  private static let tens: [String: Int] = [
    "twenty": 20, "thirty": 30, "forty": 40, "fourty": 40, "fifty": 50, "sixty": 60,
    "seventy": 70, "eighty": 80, "ninety": 90,
  ]

  private static let verbs: Set<String> = [
    "make", "turn", "put", "set", "crank", "mach", "mache", "stell", "stelle", "dreh", "drehe",
  ]
  /// These can be louder on their own, in a film that's being cut or when the app speaks.
  private static let parts: Set<String> = [
    "voice", "voices", "vocals", "mic", "microphone", "bass", "drums", "guitar", "piano", "clip",
    "track", "tracks", "layer", "recording", "intro", "outro", "your", "yourself", "stimme",
    "mikrofon", "spur", "aufnahme", "deine",
  ]

  /// "Make Last Christmas 100 percent loud", "mach Last Christmas leiser": a verb, what's playing and how loud. The name in the middle can be
  /// anything. Nothing but sound is 100 percent loud, but "make the ending louder" is only about the Mac while music plays.
  static func command(about words: [String], isPlaying: () -> Bool) -> InstantCommand? {
    guard let verb = words.first, verbs.contains(verb), words.count > 2,
      parts.isDisjoint(with: words)
    else { return nil }
    for start in 2..<words.count {
      let end = Array(words[start...])
      let isLevel = !level.isDisjoint(with: end)
      guard isLevel || end.contains(where: { loud[$0] != nil }) else { return nil }
      if let command = command([verb, "it"] + end) {
        return isLevel || isPlaying() ? command : nil
      }
    }
    return nil
  }

  /// `words` are lower case and without articles.
  static func command(_ words: [String]) -> InstantCommand? {
    var (number, amount, direction): (Int?, Int?, Int?) = (nil, nil, nil)
    var (hasTopic, isLoud, isTarget, isStep, hasPercent) = (false, false, false, false, false)
    var (isWhole, isLevel) = (false, false)
    var lastWasTens = false
    var pending = words[...]

    func take(_ value: Int) -> Bool {
      guard number == nil else { return false }
      number = value
      return true
    }
    while let word = pending.popFirst() {
      let wasTens = lastWasTens
      lastWasTens = false
      if topics.contains(word) {
        hasTopic = true
      } else if let sign = loud[word] ?? directions[word] {
        guard direction == nil || direction == sign else { return nil }
        direction = sign
        if loud[word] != nil { isLoud = true }
      } else if level.contains(word) {
        isLevel = true
      } else if let value = Int(word) {
        guard take(value) else { return nil }
      } else if let value = tens[word] {
        guard take(value) else { return nil }
        lastWasTens = true
      } else if let value = ones[word] {
        if wasTens, value < 10, let base = number {
          number = base + value
        } else if word == "one", pending.first == "hundred" {
          continue
        } else if !take(value) {
          return nil
        }
      } else if word == "hundred" || word == "hundert" {
        guard take(100) else { return nil }
      } else if let value = extremes[word] {
        guard take(value) else { return nil }
        isTarget = true
      } else if word == "all", pending.first == "way" {
        pending.removeFirst()
        isWhole = true
      } else if word == "ganz" {
        isWhole = true
      } else if let value = amounts[word] {
        amount = value
      } else if targets.contains(word) {
        isTarget = true
      } else if steps.contains(word) {
        isStep = true
      } else if percents.contains(word) {
        hasPercent = true
      } else if !neutral.contains(word) {
        return nil
      }
    }
    // "Turn it up" is about sound, "raise it" may be about anything.
    let isAudible = hasTopic || isLoud || (words.contains("turn") && words.contains("it"))
    if let number {
      guard (0...100).contains(number), hasTopic || isLoud || isLevel || (hasPercent && isAudible)
      else { return nil }
      if let direction, !isTarget { return .changeVolume(points: direction * number) }
      return isStep ? nil : .setVolume(percent: number)
    }
    guard let direction, isAudible, !isTarget, !isStep, !hasPercent else { return nil }
    if isWhole { return .setVolume(percent: direction > 0 ? 100 : 0) }
    if let amount { return .changeVolume(points: direction * amount) }
    return direction > 0 ? .volumeUp : .volumeDown
  }
}
