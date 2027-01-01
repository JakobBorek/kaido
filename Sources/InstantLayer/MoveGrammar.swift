import WingsuitCore

/// "Play Brazilian funk", "go to desktop 3", "turn on dark mode", "put Safari on the left", "search YouTube for lo-fi": what macOS or an app can
/// be told in one step, read without a model. Every word has to belong to it. When one doesn't, it's for the model.
struct MoveGrammar {
  /// The words of the sentence and what was really said.
  let words: [Words.Word]
  let sentence: Words
  let resolve: (String) -> AppCandidate?

  private var texts: [String] { words.map(\.text) }

  func move() -> DirectMove? {
    let texts = texts
    guard let first = texts.first, texts.count <= 16, !hasSecondWish(texts) else { return nil }
    if let move = play(texts) { return move }
    if let move = search(texts) { return move }
    // "Turn on Wi-Fi in System Settings": where the switch is, is no matter.
    let core = Words.droppingTrailing(words[...], Self.inSettings).map(\.text)
    let plain = core.filter { !Self.empty.contains($0) }
    if let move = Self.fixed[plain.joined(separator: " ")] { return move }
    if let move = desktop(plain) { return move }
    // "Schalt Bluetooth ein": here "ein" is no article.
    if let move = switches(core.filter { $0 == "ein" || !Self.empty.contains($0) }) { return move }
    if let move = levels(plain) { return move }
    if let move = awake(plain) { return move }
    if let move = window(texts) { return move }
    if let move = sound(texts) { return move }
    if let move = folder(texts) { return move }
    // "Switch the option on" goes nowhere.
    if first == "switch", texts.count > 1, !["to", "over", "back"].contains(texts[1]) {
      return nil
    }
    // "Take me to the Safari window", but not "take a picture of the window".
    if first == "take", texts.count > 1, !["me", "us"].contains(texts[1]) { return nil }
    if [
      "open", "show", "go", "take", "bring", "switch", "offne", "zeig", "zeige", "geh", "wechsel",
      "wechsle",
    ].contains(first) {
      return place(texts)
    }
    return shortcut(texts)
  }

  private func said(_ range: Range<Int>) -> String { sentence.text(of: words[range]) }

  private static let inSettings = [
    ["in", "system", "settings"], ["in", "the", "system", "settings"], ["in", "settings"],
    ["in", "the", "settings"], ["in", "systemeinstellungen"], ["in", "den", "systemeinstellungen"],
    ["in", "den", "einstellungen"],
  ]

  // MARK: One wish or two

  private static let joins: Set = ["and", "then", "und", "dann", ","]
  /// What another wish begins with.
  static let orders: Set<String> = [
    "open", "play", "click", "press", "read", "send", "write", "tell", "show", "save", "copy",
    "paste", "buy", "add", "put", "book", "download", "close", "scroll", "select", "choose", "pick",
    "watch", "give", "make", "turn", "set", "search", "find", "type", "reply", "delete", "print",
    "share", "translate", "summarize", "summarise", "compare", "take", "start", "call", "message",
    "offne", "spiel", "spiele", "klick", "klicke", "druck", "drucke", "lies", "schick", "schicke",
    "sende", "schreib", "schreibe", "sag", "zeig", "zeige", "speicher", "speichere", "kopier",
    "kopiere", "kauf", "kaufe", "leg", "lege", "buch", "buche", "lad", "lade", "schliess",
    "schliesse", "wahl", "wahle", "nimm", "mach", "stell", "such", "suche", "tipp", "tippe",
    "antworte", "losch", "losche", "teil", "teile", "ubersetz", "ubersetze", "vergleich",
    "vergleiche",
  ]

  /// "Google winter tyres and open the first one": the second half isn't what's searched for. "Search and Destroy" is only a name.
  private func hasSecondWish(_ texts: [String]) -> Bool {
    for (index, word) in texts.enumerated() where index > 0 && Self.joins.contains(word) {
      let next = texts[index...].firstIndex {
        !Self.joins.contains($0) && !["please", "bitte", "mal", "just", "also"].contains($0)
      }
      if let next, next + 1 < texts.count, Self.orders.contains(texts[next]) { return true }
    }
    return false
  }

  /// Words that change nothing about what's meant.
  private static let empty: Set<String> = [
    "the", "my", "this", "a", "an", "of", "please", "mac", "macs", "mac's", "computer", "laptop",
    "der",
    "die", "das", "den", "dem", "mein", "meinen", "meinem", "bitte", "mal", "einen", "ein",
  ]

  // MARK: Playing

  private static let playVerbs: Set<String> = ["play", "spiel", "spiele"]
  private static let players: [String: String] = [
    "spotify": "Spotify", "music": "Music", "youtube": "YouTube", "soundcloud": "SoundCloud",
  ]
  /// What people play besides music, and what only the screen can explain.
  private static let noMusic: Set<String> = [
    "video", "videos", "movie", "film", "trailer", "clip", "episode", "game", "games", "chess",
    "level",
    "round", "turn", "card", "cards", "hand", "ace", "king", "queen", "jack", "it", "that", "this",
    "these", "those", "one", "first", "second", "third", "last", "next", "previous", "pause",
    "again",
    "here", "back", "spiel", "folge", "karte", "karten", "schach", "es", "sie", "ihn", "nochmal",
    "weiter", "zuruck", "with", "against", "around", "recording", "message", "voicemail",
    "slideshow",
    "presentation", "animation", "sound", "demo", "beat", "sample", "nachste", "nachstes",
    "nachsten",
    "erste", "ersten", "knight", "bishop", "rook", "pawn", "scissors", "trump", "heads", "tails",
    "tile", "springer",
    "laufer", "turm", "bauer", "letzte", "letzten", "aufnahme", "nachricht", "playlist", "album",
    "song",
    "track",
    "lied",
  ]

  private static let small = [
    ["a", "little", "bit", "of"], ["a", "bit", "of"], ["ein", "bisschen"], ["ein", "wenig"],
    ["me"], ["us"], ["some"], ["mir"], ["uns"], ["etwas"], ["mal"], ["bitte"], ["gerne"], ["gern"],
  ]
  private static let bySomebody =
    ["something", "anything", "stuff", "songs", "music", "tracks"].map { [$0, "by"] }
    + [["a", "song", "by"], ["a", "track", "by"], ["something", "from"]]
    + ["was", "etwas", "musik", "lieder", "songs"].map { [$0, "von"] }
    + [["ein", "lied", "von"], ["ein", "song", "von"], ["einen", "song", "von"]]

  private func play(_ texts: [String]) -> DirectMove? {
    var start = 0
    if Self.playVerbs.contains(texts[0]) {
      start = 1
    } else if texts.starts(with: ["put", "on"]) || texts.starts(with: ["listen", "to"]) {
      start = 2
    } else if texts[0] == "hear" {
      start = 1
    } else if texts.starts(with: ["let", "me", "hear"]) {
      start = 3
    } else if texts.starts(with: ["ich", "will"]) || texts.starts(with: ["ich", "mochte"]),
      texts.last == "horen"
    {
      start = 2
    } else {
      return nil
    }
    var end = texts.count
    if texts.last == "horen" { end -= 1 }
    // "… on YouTube in Arc": the browser is only where it happens. "… in Arc" alone is about what's there.
    if let link = texts[..<end].lastIndex(of: "in"), link > start, link + 1 < end,
      !Self.players.keys.contains(texts[end - 1]),
      resolve(said((link + 1)..<end))?.confidence == 1
    {
      guard Self.players.keys.contains(texts[link - 1]) else { return nil }
      end = link
    }
    var app: String?
    // "… on Spotify", "auf Spotify", "in Apple Music"
    for name in Self.players.keys where end > start + 2 && texts[end - 1] == name {
      let isApple = name == "music" && texts[end - 2] == "apple"
      let link = end - (isApple ? 3 : 2)
      guard link > start,
        ["on", "in", "with", "auf", "bei", "mit", "von", "from"].contains(texts[link])
      else {
        continue
      }
      (app, end) = (Self.players[name], link)
      break
    }
    // "Something by Drake", "was von Nina Chuba": the name is enough, and it's certainly music.
    var isBySomebody = false
    func drops(_ phrases: [[String]]) -> Bool {
      guard
        let phrase = phrases.first(where: {
          start + $0.count < end && texts[start..<end].starts(with: $0)
        })
      else { return false }
      start += phrase.count
      return true
    }
    while !isBySomebody {
      if drops(Self.bySomebody) { isBySomebody = true } else if !drops(Self.small) { break }
    }
    guard start < end else { return nil }
    let what = texts[start..<end]
    // "Put on" and "I want to hear" may be about anything, so there they need the player's name.
    let isCertain =
      Self.playVerbs.contains(texts[0]) || texts[0] == "listen" || app != nil || isBySomebody
    guard isCertain, what.count <= 10 else { return nil }
    // "Play the music in Spotify", "spiel weiter", "spiel ab", "play something": nothing is named.
    let named = what.filter { !["the", "die", "my", "meine"].contains($0) }
    if named.count < 2,
      [
        "music", "musik", "pause", "playback", "ab", "weiter", "on", "los", "something", "anything",
        "was", "etwas", "stuff", "songs", "lieder",
      ].contains(named.first ?? "music")
    {
      return nil
    }
    if ["them", "him", "her", "these", "those", "both", "everything", "alles", "beide"]
      .contains(what.first)
    {
      return nil
    }
    // "Play e4", said to a chess board.
    if app == nil, what.count == 1, let square = what.first, square.count == 2,
      "abcdefgh".contains(square.first ?? " "), square.last?.isNumber == true
    {
      return nil
    }
    // A song may be called anything once the player is named. Without that, "the second video" is on the screen.
    let isOnScreen = !isBySomebody && what.contains { Self.noMusic.contains($0) }
    if isOnScreen, app == nil {
      // "Play the album Thriller", "play my playlist Summer"
      let kinds: Set = ["album", "song", "track", "playlist", "lied"]
      let rest = what.drop {
        kinds.contains($0) || ["the", "my", "das", "die", "meine"].contains($0)
      }
      guard !rest.isEmpty, rest.count < what.count, rest.allSatisfy({ !Self.noMusic.contains($0) }),
        what.first.map({ kinds.contains($0) || ["the", "my", "das", "die", "meine"].contains($0) })
          == true
      else { return nil }
      return .play(said(rest.startIndex..<end), app: nil)
    }
    if app == nil, resolve(said(start..<end))?.confidence == 1 { return nil }
    return .play(said(start..<end), app: app)
  }

  // MARK: Searching

  private static let searchVerbs: [[String]] = [
    ["search", "for"], ["search", "up"], ["look", "for"], ["look", "up"], ["pull", "up"], ["find"],
    ["search"], ["suche", "nach"],
    ["such", "nach"], ["suche"], ["such"], ["finde"],
  ]
  private static let sites: Set<String> = [
    "youtube", "google", "amazon", "ebay", "wikipedia", "github", "reddit", "twitter", "netflix",
    "linkedin",
    "pinterest", "tiktok", "instagram", "facebook", "imdb", "twitch", "soundcloud", "etsy", "ikea",
    "zalando",
    "airbnb", "booking", "kleinanzeigen", "idealo", "deepl", "duckduckgo", "bing", "gmail",
  ]

  private func isPlace(_ range: Range<Int>) -> Bool {
    let name = texts[range].joined(separator: " ")
    if Self.sites.contains(name)
      || [
        "google maps", "google images", "google drive", "stack overflow", "the web", "the internet",
        "app store", "the app store",
      ].contains(name)
    {
      return true
    }
    // "My mail" is an app. "My books" may just as well be a part of the one in front.
    if ["my", "meine", "meinen", "meinem"].contains(texts[range.lowerBound]), range.count == 2,
      ![
        "mail", "mails", "emails", "notes", "messages", "calendar", "photos", "reminders",
        "contacts", "files", "notizen", "nachrichten", "kalender", "fotos", "erinnerungen",
        "kontakte", "dateien",
      ].contains(texts[range.upperBound - 1])
    {
      return false
    }
    return (resolve(said(range))?.confidence ?? 0) >= 0.97
  }

  private func search(_ texts: [String]) -> DirectMove? {
    // "Google cheap flights", "google mal nach billigen Flügen"
    if ["google", "googel", "googele"].contains(texts[0]), texts.count > 1 {
      let start =
        texts.firstIndex {
          !["google", "googel", "googele", "mal", "nach", "for", "bitte"].contains($0)
        } ?? texts.count
      // "Google Maps", "Google Chrome"
      guard start < texts.count, !(start == 1 && isPlace(0..<min(2, texts.count))) else {
        return nil
      }
      if texts[start] == "maps" || texts[start] == "chrome" { return nil }
      return .search(said(start..<texts.count), place: "Google")
    }
    // "Search YouTube for lo-fi", "durchsuche Mail nach Rechnungen"
    if ["search", "durchsuche"].contains(texts[0]), texts.count > 3 {
      for link in 2..<(texts.count - 1)
      where ["for", "nach"].contains(texts[link]) && isPlace(1..<link) {
        return .search(said((link + 1)..<texts.count), place: said(1..<link))
      }
    }
    guard let verb = Self.searchVerbs.first(where: { texts.starts(with: $0) }),
      texts.count > verb.count + 1
    else { return nil }
    // "… on Amazon", "auf YouTube", "in Mail"
    for start in stride(from: texts.count - 1, to: verb.count + 1, by: -1)
    where ["on", "in", "at", "auf", "bei", "in", "im"].contains(texts[start - 1])
      && isPlace(start..<texts.count)
    {
      let end = start - 1
      guard end > verb.count else { return nil }
      return .search(said(verb.count..<end), place: said(start..<texts.count))
    }
    return nil
  }

  // MARK: Desktops

  private static let numbers: [String: Int] = [
    "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
    "first": 1,
    "second": 2, "third": 3, "fourth": 4, "fifth": 5, "eins": 1, "zwei": 2, "drei": 3, "vier": 4,
    "funf": 5,
    "ersten": 1, "zweiten": 2, "dritten": 3, "vierten": 4, "erste": 1, "zweite": 2, "dritte": 3,
    "vierte": 4,
    "erster": 1, "zweiter": 2, "dritter": 3,
  ]

  private func desktop(_ plain: [String]) -> DirectMove? {
    let names: Set = ["desktop", "desktops", "space", "schreibtisch"]
    guard !names.isDisjoint(with: plain), plain.count <= 7 else { return nil }
    let going: Set = [
      "go", "to", "switch", "move", "jump", "take", "me", "show", "back", "over", "zu", "zum",
      "auf", "geh",
      "gehe", "wechsel", "wechsle", "spring", "zeig", "zeige", "mir", "desktop", "desktops",
      "space",
      "schreibtisch", "number", "nummer", "on", "ins", "in", "nach", "one",
    ]
    var way: String?
    for word in plain where !going.contains(word) || word == "one" && way == nil {
      let found: String?
      if let number = Int(word) ?? Self.numbers[word], (1...16).contains(number) {
        found = "\(number)"
      } else if [
        "next", "right", "nachsten", "nachster", "nachste", "rechts", "rechten", "other", "anderen",
      ].contains(word) {
        found = "right"
      } else if [
        "previous", "left", "last", "vorigen", "vorheriger", "vorherigen", "links", "linken",
        "letzten",
      ].contains(word) {
        found = "left"
      } else {
        return nil
      }
      // "One desktop to the right"
      if let way, way != found, way != "1" { return nil }
      way = found
    }
    guard let way else { return nil }
    return .go(
      way == "left" ? "previous desktop" : way == "right" ? "next desktop" : "desktop \(way)",
      kind: .desktop)
  }

  // MARK: Switches

  private static let switchNames: [String: (MacChange, isReversed: Bool)] = [
    "dark mode": (.darkMode, false), "dark theme": (.darkMode, false),
    "dunkelmodus": (.darkMode, false),
    "darkmode": (.darkMode, false), "light mode": (.darkMode, true),
    "light theme": (.darkMode, true),
    "hellmodus": (.darkMode, true), "night shift": (.nightShift, false),
    "nightshift": (.nightShift, false),
    "true tone": (.trueTone, false), "wifi": (.wifi, false), "wi - fi": (.wifi, false),
    "wi fi": (.wifi, false),
    "wlan": (.wifi, false), "w - lan": (.wifi, false), "bluetooth": (.bluetooth, false),
    "stage manager": (.stageManager, false), "keyboard light": (.keyboardLight, false),
    "keyboard backlight": (.keyboardLight, false), "tastaturbeleuchtung": (.keyboardLight, false),
    "dock magnification": (.dockMagnification, false),
  ]
  private static let onWords: Set<String> = [
    "on", "an", "ein", "einschalten", "anschalten", "anmachen", "aktivieren", "aktiviere", "enable",
    "activate",
  ]
  private static let offWords: Set<String> = [
    "off", "aus", "ausschalten", "abschalten", "ausmachen", "deaktivieren", "deaktiviere",
    "disable",
    "deactivate", "ab",
  ]
  private static let switchVerbs: Set<String> = [
    "turn", "switch", "set", "put", "make", "go", "mach", "mache", "schalt", "schalte", "stell",
    "stelle",
    "to", "auf", "use", "back", "wieder",
  ]

  private func switches(_ plain: [String]) -> DirectMove? {
    var state: Bool?
    var isToggle = false
    var rest: [String] = []
    for word in plain {
      if Self.onWords.contains(word) {
        guard state != false else { return nil }
        state = true
      } else if Self.offWords.contains(word) {
        guard state != true else { return nil }
        state = false
      } else if word == "toggle" {
        isToggle = true
      } else if !Self.switchVerbs.contains(word) {
        rest.append(word)
      }
    }
    guard let (change, isReversed) = Self.switchNames[rest.joined(separator: " ")] else {
      return nil
    }
    if isToggle { return .change(change, to: "toggle", app: nil) }
    // "Dark mode, please" and "switch to dark mode" need no "on". "Bluetooth" alone says too little.
    guard var isOn = state ?? (change == .darkMode ? true : nil) else { return nil }
    if isReversed { isOn.toggle() }
    if change == .keyboardLight { return .change(change, to: isOn ? "100" : "0", app: nil) }
    return .change(change, to: isOn ? "on" : "off", app: nil)
  }

  // MARK: Brightness

  private func levels(_ plain: [String]) -> DirectMove? {
    let screen: Set = ["screen", "display", "bildschirm", "monitor"]
    var change: MacChange?
    var way: String?
    var number: Int?
    var hasScreen = false
    for word in plain {
      switch word {
      case "brightness", "helligkeit", "bildschirmhelligkeit": change = change ?? .brightness
      case "keyboard", "tastatur": change = .keyboardLight
      case "backlight", "tastaturbeleuchtung", "tastaturhelligkeit": change = .keyboardLight
      case "brighter", "heller": (change, way) = (change ?? .brightness, "up")
      case "darker", "dimmer", "dunkler": (change, way) = (change ?? .brightness, "down")
      case "dim": (change, way) = (change ?? .brightness, "down")
      case "up", "raise", "increase", "hoch", "rauf", "erhohe", "hoher": way = "up"
      case "down", "lower", "decrease", "reduce", "runter", "senke", "verringere": way = "down"
      case "max", "maximum", "full", "voll", "volle", "maximal": number = 100
      case "min", "minimum": number = 0
      case "half", "halb", "halbe": number = 50
      case "to", "at", "auf", "turn", "set", "make", "put", "percent", "%", "prozent", "bit",
        "little", "etwas",
        "bisschen", "stell", "stelle", "mach", "mache", "light", "on", "level", "it":
        break
      default:
        if screen.contains(word) {
          hasScreen = true
        } else if let value = Int(word), (0...100).contains(value) {
          number = value
        } else {
          return nil
        }
      }
    }
    guard let change, number != nil || way != nil else { return nil }
    // "Make it brighter" may well be about the photo in front.
    guard
      change == .keyboardLight || hasScreen
        || plain.contains(where: { $0.contains("brightness") || $0.contains("helligkeit") })
    else { return nil }
    return .change(change, to: number.map(String.init) ?? way, app: nil)
  }

  private func awake(_ plain: [String]) -> DirectMove? {
    let text = plain.joined(separator: " ")
    for (opening, value) in [
      ("keep awake", "on"), ("stay awake", "on"), ("don't sleep", "on"), ("don't let sleep", "on"),
      ("don't go to sleep", "on"), ("let sleep", "off"), ("halt wach", "on"), ("bleib wach", "on"),
      ("let sleep again", "off"),
      ("stop staying awake", "off"),
    ]
    where text == opening || text.hasPrefix(opening + " for ") || text.hasPrefix(opening + " fur ")
    {
      guard text != opening else { return .change(.stayAwake, to: value, app: nil) }
      let rest = plain.drop { $0 != "for" && $0 != "fur" }.dropFirst()
      guard let count = rest.first.flatMap({ Int($0) ?? Self.numbers[$0] }), rest.count == 2,
        let unit = rest.last
      else { return nil }
      if unit.hasPrefix("min") { return .change(.stayAwake, to: "\(count)", app: nil) }
      if unit.hasPrefix("hour") || unit.hasPrefix("stunde") {
        return .change(.stayAwake, to: "\(count * 60)", app: nil)
      }
      return nil
    }
    return nil
  }

  // MARK: Windows

  private static let sides: [([String], WindowPlace)] = [
    (["top", "left"], .topLeft), (["top", "right"], .topRight), (["bottom", "left"], .bottomLeft),
    (["bottom", "right"], .bottomRight), (["left", "third"], .leftThird),
    (["right", "third"], .rightThird),
    (["middle", "third"], .middleThird), (["left"], .left), (["right"], .right), (["top"], .top),
    (["bottom"], .bottom), (["center"], .center), (["centre"], .center), (["middle"], .center),
    (["links"], .left), (["rechts"], .right), (["linke"], .left), (["rechte"], .right),
    (["oben"], .top),
    (["unten"], .bottom), (["mitte"], .center),
  ]

  private func window(_ texts: [String]) -> DirectMove? {
    if let first = texts.first,
      [
        "maximize", "maximise", "maximiere", "center", "centre", "zentriere", "restore",
        "unminimize",
      ].contains(first)
    {
      let place: WindowPlace =
        first.hasPrefix("max")
        ? .full : first.hasPrefix("cent") || first.hasPrefix("zent") ? .center : .restore
      guard let app = subject(1..<texts.count) else { return nil }
      return .change(.window, to: place.rawValue, app: app.name)
    }
    if ["minimize", "minimise", "minimiere"].contains(texts[0]), texts.count > 1,
      let app = subject(1..<texts.count), let name = app.name
    {
      return .change(.window, to: WindowPlace.minimize.rawValue, app: name)
    }
    let verbs: Set = [
      "put", "move", "snap", "tile", "place", "make", "set", "setz", "setze", "schieb", "schiebe",
      "stell", "stelle", "mach", "mache", "pack",
    ]
    // "Make this window full", "mach das Fenster ganz groß"
    if ["make", "mach", "mache"].contains(texts[0]), texts.count > 2,
      ["window", "fenster"].contains(where: texts.contains)
    {
      let sizes = [["full"], ["as", "big", "as", "possible"], ["ganz", "gross"], ["maximal"]]
      if let size = sizes.first(where: { texts.suffix($0.count) == $0 }),
        let app = subject(1..<(texts.count - size.count))
      {
        return .change(.window, to: WindowPlace.full.rawValue, app: app.name)
      }
    }
    let start = verbs.contains(texts[0]) ? 1 : 0
    // "Notes on the right" alone is only an order after "put Safari on the left and …", which the caller sees to.
    let links: Set = ["on", "to", "in", "at", "onto", "into", "auf", "nach", "in", "an"]
    guard let link = texts.indices.first(where: { $0 >= start && links.contains(texts[$0]) }),
      link > start || start == 1,
      let app = subject(start..<link), start == 1 || app.name != nil
    else { return nil }
    let rest = texts[(link + 1)...].filter {
      ![
        "the", "die", "der", "side", "half", "halfte", "seite", "of", "screen", "corner",
        "bildschirms", "des", "bildschirm", "my", "hand",
      ].contains($0)
    }
    if [
      "other display", "next display", "second display", "other monitor", "external display",
      "anderen", "other", "second", "zweiten",
    ].contains(rest.joined(separator: " ")),
      texts.contains(where: { ["screen", "display", "monitor", "bildschirm"].contains($0) })
    {
      return .change(.window, to: WindowPlace.nextDisplay.rawValue, app: app.name)
    }
    guard let place = Self.sides.first(where: { $0.0 == rest })?.1 else { return nil }
    return .change(.window, to: place.rawValue, app: app.name)
  }

  /// "this window" is the one in front, "Safari" and "the Safari window" are Safari's. Nil when it's something else, such as a picture.
  private func subject(_ range: Range<Int>) -> (name: String?, isWindow: Bool)? {
    let filler: Set = [
      "the", "this", "my", "current", "das", "dieses", "die", "mein", "fenster", "window", "app",
    ]
    let named = range.filter { !filler.contains(texts[$0]) }
    guard let first = named.first, let last = named.last else {
      // "It" could be anything. "This window" can't.
      return texts[range].contains { ["window", "fenster", "app"].contains($0) } ? (nil, true) : nil
    }
    guard let app = resolve(said(first..<(last + 1))), app.confidence >= 0.97 else { return nil }
    return (app.name, true)
  }

  // MARK: Sound

  private func sound(_ texts: [String]) -> DirectMove? {
    let openings: [[String]] = [
      ["switch", "the", "sound", "to"], ["switch", "sound", "to"],
      ["switch", "the", "audio", "to"],
      ["switch", "audio", "to"], ["switch", "output", "to"], ["switch", "the", "output", "to"],
      ["play", "the", "sound", "through"], ["play", "sound", "through"],
      ["play", "audio", "through"],
      ["output", "to"], ["sound", "to"], ["audio", "to"], ["ton", "auf"], ["ton", "uber"],
      ["stell", "den", "ton", "auf"],
      ["schalte", "den", "ton", "auf"], ["set", "the", "output", "to"], ["set", "output", "to"],
    ]
    let worn: Set = ["airpods", "speakers", "headphones", "lautsprecher", "kopfhorer", "headset"]
    if let opening = openings.first(where: { texts.starts(with: $0) }), texts.count > opening.count
    {
      var start = opening.count
      while start < texts.count - 1, ["my", "the", "die", "meine", "den"].contains(texts[start]) {
        start += 1
      }
      // "Sound to forty percent" is the volume.
      guard texts[start...].allSatisfy({ Int($0) == nil && $0 != "percent" && $0 != "max" }) else {
        return nil
      }
      return .change(.soundOutput, to: said(start..<texts.count), app: nil)
    }
    let rest = texts.filter {
      !["use", "switch", "to", "my", "the", "nimm", "die", "meine", "auf", "wechsel", "zu"]
        .contains($0)
    }
    guard ["use", "switch", "nimm", "wechsel"].contains(texts[0]), rest.count == 1,
      worn.contains(rest[0])
    else {
      return nil
    }
    return .change(.soundOutput, to: rest[0] == "airpods" ? "AirPods" : rest[0], app: nil)
  }

  // MARK: Folders, settings, windows by name

  private func folder(_ texts: [String]) -> DirectMove? {
    let openings: [[String]] = [
      ["make", "a", "new", "folder"], ["create", "a", "new", "folder"], ["make", "a", "folder"],
      ["create", "a", "folder"], ["new", "folder"], ["create", "folder"], ["neuer", "ordner"],
      ["erstell", "einen", "ordner"], ["erstelle", "einen", "ordner"],
      ["erstelle", "einen", "neuen", "ordner"],
      ["mach", "einen", "ordner"], ["mach", "einen", "neuen", "ordner"],
    ]
    guard let opening = openings.first(where: { texts.starts(with: $0) }) else { return nil }
    var start = opening.count
    let place: Set = ["on", "my", "the", "desktop", "auf", "dem", "schreibtisch", "meinem"]
    var end = texts.count
    while start < end, place.contains(texts[start]) { start += 1 }
    let isNamed = start < end && ["called", "named", "namens", "with"].contains(texts[start])
    guard isNamed else { return nil }
    start += 1
    if start + 1 < end, texts[start] == "name" { start += 1 }
    if start + 2 < end, texts[start] == "the", texts[start + 1] == "name" { start += 2 }
    while end > start + 1, place.contains(texts[end - 1]) { end -= 1 }
    guard start < end, end - start <= 6 else { return nil }
    return .change(.newFolder, to: said(start..<end), app: nil)
  }

  private static let folders: Set<String> = [
    "downloads", "documents", "pictures", "movies", "applications", "dokumente", "bilder",
    "programme", "icloud drive",
  ]

  private func place(_ texts: [String]) -> DirectMove? {
    var start = 1
    let small: Set = [
      "me", "to", "up", "the", "my", "mir", "die", "den", "das", "meine", "meinen", "zu", "zur",
      "zum", "of", "for", "fur",
    ]
    while start < texts.count - 1, small.contains(texts[start]) { start += 1 }
    var end = texts.count
    guard start < end else { return nil }
    let last = texts[end - 1]
    if ["folder", "ordner"].contains(last) { end -= 1 }
    guard start < end else { return nil }
    let rest = texts[start..<end].joined(separator: " ")
    if Self.folders.contains(rest) {
      // "Open Documents": an app may be called that, too.
      return resolve(said(start..<end))?.confidence == 1 && last == texts[end - 1]
        ? nil : .go(said(start..<end), kind: .folder)
    }
    let settings: Set = ["settings", "preferences", "einstellungen", "systemeinstellungen"]
    let isSettings = settings.contains(last) || last.hasSuffix("einstellungen") && last.count > 14
    if isSettings {
      let name = settings.contains(last) ? start..<(end - 1) : start..<end
      let words = texts[name].filter { !["system", "mac", "macos", "app"].contains($0) }
      // The settings of an app are the app's own business.
      guard !words.isEmpty,
        (resolve(said(name))?.confidence ?? 0) < 0.97
          || ["display", "sound", "keyboard", "network"].contains(words.joined(separator: " "))
      else { return nil }
      return .go(said(name) + (settings.contains(last) ? " settings" : ""), kind: .setting)
    }
    // "Safari in a private window" and "the other window" are no names.
    let unnamed: Set = [
      "in", "with", "new", "private", "incognito", "other", "another", "next", "second", "last",
      "same",
      "neues", "anderes", "andere", "nachste",
    ]
    if ["window", "fenster"].contains(last), end - start > 1,
      unnamed.isDisjoint(with: texts[start..<end])
    {
      return .go(said(start..<(end - 1)), kind: .window)
    }
    return nil
  }

  private func shortcut(_ texts: [String]) -> DirectMove? {
    guard ["run", "start", "fuhre", "starte"].contains(texts[0]), texts.count > 2 else {
      return nil
    }
    let names: Set = ["shortcut", "kurzbefehl"]
    let small: Set = ["the", "my", "den", "meinen", "aus"]
    let named = (1..<texts.count).filter {
      !names.contains(texts[$0]) && !small.contains(texts[$0])
    }
    guard texts.contains(where: names.contains), let first = named.first, let last = named.last,
      last - first == named.count - 1
    else { return nil }
    return .change(.shortcut, to: said(first..<(last + 1)), app: nil)
  }

  // MARK: Whole sentences

  private static let fixed: [String: DirectMove] = {
    let table: [(DirectMove, [String])] = [
      (
        .change(.lockScreen, to: nil, app: nil),
        [
          "lock", "lock screen", "lock it", "sperr bildschirm", "sperre bildschirm",
          "bildschirm sperren", "sperre", "sperr",
        ]
      ),
      (
        .change(.displayOff, to: nil, app: nil),
        [
          "turn off screen", "turn screen off", "turn off display", "turn display off",
          "screen off", "display off", "bildschirm aus", "mach bildschirm aus",
          "schalte bildschirm aus", "bildschirm ausschalten",
        ]
      ),
      (
        .change(.sleep, to: nil, app: nil),
        ["put to sleep", "sleep", "ruhezustand", "in ruhezustand", "versetz in ruhezustand"]
      ),
      (
        .change(.screenSaver, to: nil, app: nil),
        [
          "start screen saver", "screen saver", "start screensaver", "screensaver",
          "bildschirmschoner", "starte bildschirmschoner",
        ]
      ),
      (
        .change(.missionControl, to: nil, app: nil),
        [
          "mission control", "open mission control", "show all windows", "show me all windows",
          "show all open windows", "show me all open windows", "zeig alle fenster",
          "zeig mir alle fenster", "alle fenster zeigen",
        ]
      ),
      (
        .change(.showDesktop, to: nil, app: nil),
        [
          "show desktop", "show me desktop", "zeig schreibtisch", "zeig mir schreibtisch",
          "schreibtisch zeigen",
        ]
      ),
      (
        .change(.appWindows, to: nil, app: nil),
        ["show all windows app", "show all windows in app", "app expose", "app windows"]
      ),
      (
        .change(.hideApp, to: nil, app: nil),
        ["hide app", "hide it", "hide window", "blende app aus"]
      ),
      (
        .change(.hideOthers, to: nil, app: nil),
        [
          "hide everything else", "hide all others", "hide other apps", "hide other windows",
          "hide others", "hide all other windows", "hide all other apps", "blende alles andere aus",
          "alles andere ausblenden",
        ]
      ),
      (
        .change(.hideDock, to: "on", app: nil), ["hide dock", "dock ausblenden", "blende dock aus"]
      ),
      (
        .change(.hideDock, to: "off", app: nil),
        [
          "show dock", "always show dock", "keep dock visible", "dock einblenden",
          "blende dock ein",
        ]
      ),
      (
        .change(.dockPosition, to: "left", app: nil),
        ["put dock on left", "move dock to left", "dock on left", "dock nach links"]
      ),
      (
        .change(.dockPosition, to: "right", app: nil),
        ["put dock on right", "move dock to right", "dock on right", "dock nach rechts"]
      ),
      (
        .change(.dockPosition, to: "bottom", app: nil),
        [
          "put dock at bottom", "move dock to bottom", "put dock on bottom", "dock at bottom",
          "dock nach unten",
        ]
      ),
      (
        .change(.screenshot, to: "window", app: nil),
        [
          "take screenshot window", "screenshot window", "take window screenshot",
          "screenshot vom fenster", "mach screenshot vom fenster", "take picture window",
          "take picture just window", "take picture only window", "capture window",
          "mach bild vom fenster", "mach foto vom fenster", "fotografier fenster",
        ]
      ),
      (
        .change(.screenshot, to: "area", app: nil),
        [
          "take screenshot area", "take screenshot selection", "take screenshot part screen",
          "screenshot area", "screenshot selection",
        ]
      ),
      (
        .change(.screenshot, to: "clipboard", app: nil),
        [
          "copy screenshot", "take screenshot to clipboard", "screenshot to clipboard",
          "copy screen", "copy screenshot to clipboard",
        ]
      ),
      (
        .change(.screenshot, to: "screen", app: nil),
        [
          "mach screenshot", "mach bildschirmfoto", "bildschirmfoto", "take picture screen",
          "take picture whole screen", "capture screen", "mach bild vom bildschirm",
          "mach foto vom bildschirm",
        ]
      ),
      (
        .change(.eject, to: nil, app: nil),
        [
          "eject disk", "eject drive", "eject usb stick", "eject usb drive", "eject all disks",
          "eject all drives", "eject everything", "wirf usb stick aus", "wirf festplatte aus",
        ]
      ),
      (
        .change(.emptyTrash, to: nil, app: nil),
        [
          "empty trash", "empty bin", "empty trash can", "leere papierkorb", "leer papierkorb",
          "papierkorb leeren",
        ]
      ),
    ]
    return Dictionary(
      table.flatMap { move, phrases in phrases.map { ($0, move) } },
      uniquingKeysWith: { first, _ in first })
  }()

  // MARK: Better than nothing

  /// What a sentence comes closest to, for a task that would otherwise end with an excuse.
  func guess() -> DirectMove? {
    if let move = move() { return move }
    let texts = texts
    func rest(
      after index: Int,
      dropping small: Set<String> = [
        "the", "a", "an", "some", "me", "my", "for", "nach", "die", "das", "den", "etwas", "mir",
        "that", "this",
      ]
    ) -> Range<Int>? {
      var start = index + 1
      while start < texts.count, small.contains(texts[start]) { start += 1 }
      return start < texts.count ? start..<texts.count : nil
    }
    for (index, word) in texts.enumerated() {
      switch word {
      case "play", "spiel", "spiele":
        guard let range = rest(after: index),
          !["it", "that", "this", "music", "musik"].contains(texts[range.lowerBound])
        else { continue }
        return MoveGrammar(words: Array(words[index...]), sentence: sentence, resolve: resolve)
          .play(Array(texts[index...]))
          ?? .play(said(range), app: nil)
      case "search", "find", "look", "suche", "such", "finde":
        let tail = MoveGrammar(words: Array(words[index...]), sentence: sentence, resolve: resolve)
        if let move = tail.search(Array(texts[index...])) { return move }
        guard let range = rest(after: index, dropping: ["for", "up", "nach", "me", "mir", "mal"])
        else { continue }
        return .search(said(range), place: nil)
      case "open", "offne", "show", "zeig", "zeige":
        guard let range = rest(after: index) else { continue }
        return .go(said(range), kind: nil)
      case "go" where texts.indices.contains(index + 1) && texts[index + 1] == "to",
        "switch" where texts.indices.contains(index + 1) && texts[index + 1] == "to":
        guard let range = rest(after: index + 1) else { continue }
        return .go(said(range), kind: nil)
      default: continue
      }
    }
    return nil
  }
}
