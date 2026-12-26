import WingsuitCore

extension InstantGrammar {
  enum AppVerb: Sendable { case open, openIfCertain, quit }

  /// Longer verbs first, so "switch over to" isn't read as something else.
  static let appVerbs: [([String], AppVerb)] = [
    (["switch", "over", "to"], .open), (["switch", "to"], .open), (["open", "up"], .open),
    (["fire", "up"], .open), (["open"], .open), (["launch"], .open),
    (["pull", "up"], .openIfCertain), (["bring", "up"], .openIfCertain),
    (["go", "to"], .openIfCertain), (["jump", "to"], .openIfCertain),
    (["start"], .openIfCertain), (["run"], .openIfCertain),
    (["offne"], .open), (["starte"], .openIfCertain), (["wechsle", "zu"], .open),
    (["abre"], .open), (["abra"], .open), (["abrir"], .open),
    (["quit"], .quit), (["exit"], .quit), (["close"], .quit), (["beende"], .quit),
    (["fecha"], .quit), (["feche"], .quit),
  ]

  static let articles: Set<String> = ["the", "this", "that", "my", "current", "a", "an"]
  static let connectors: Set<String> = [
    ",", ";", ".", "&", "and", "then", "und", "dann", "e", "depois",
  ]

  static let leadingFillers: [[String]] =
    [
      ["please"], ["hey"], ["hi"], ["ok"], ["okay"], ["so"], ["um"], ["uh"], ["uhm"], ["hm"],
      ["hmm"], ["well"], ["now"], ["just"], ["quickly"], [","], ["alright"],
      ["can", "you"], ["could", "you"], ["would", "you"], ["will", "you"],
      ["i", "want", "you", "to"],
      ["i", "want", "to"], ["i", "need", "you", "to"], ["i'd", "like", "you", "to"],
      ["i'd", "like", "to"], ["i", "would", "like", "you", "to"], ["let's"], ["lets"],
      ["go", "ahead", "and"], ["bitte"], ["kannst", "du"], ["por", "favor"],
    ] + AppIdentity.spokenNames.sorted().map { [$0] }

  static let trailingFillers: [[String]] = [
    ["please"], ["for", "me"], ["right", "now"], ["now"], ["thanks"], ["thank", "you"],
    ["quickly"], ["real", "quick"], ["again"], ["."], ["!"], ["?"], [","], ["bitte"],
    ["por", "favor"],
  ]

  /// After "type", these describe a text instead of being it.
  static let describedTexts: Set<String> = [
    "a", "an", "the", "my", "your", "his", "her", "our", "their", "some", "something", "up", "in",
    "into", "out", "it", "that", "this", "what", "whatever", "everything", "all",
  ]

  /// After "find", these start a request, not the words to find.
  static let vagueStarts: Set<String> = [
    "me", "a", "an", "the", "my", "out", "some", "something", "all", "every", "any", "where", "who",
    "what", "when", "how", "why", "files", "file", "it", "that", "this", "up", "in", "into", "your",
    "his", "her", "our", "their", "one", "two", "three", "cheap", "good", "best", "nearby",
    "everything", "whatever", "to", "for", "us", "him", "them", "if", "whether",
  ]

  static let quotes: [String: String] = [
    "\"": "\"", "“": "”", "„": "“", "«": "»", "'": "'", "‘": "’",
  ]

  static let numbers: [String: Double] = [
    "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
    "nine": 9, "ten": 10, "half": 0.5,
  ]
  static let amounts: [String: Double] = [
    "bit": 0.3, "little": 0.3, "slightly": 0.3, "lot": 3, "far": 3,
  ]

  static let modifierSymbols: [String: KeyModifiers] = [
    "⌘": .command, "⇧": .shift, "⌥": .option, "⌃": .control, "strg": .control,
  ]

  /// Spoken names to the toolset's names.
  static let keys: [String: String] = {
    var keys = [
      "enter": "Return", "return": "Return", "eingabe": "Return", "escape": "Escape",
      "esc": "Escape", "tab": "Tab", "space": "space", "spacebar": "space", "delete": "BackSpace",
      "backspace": "BackSpace", "forward delete": "Delete", "up": "Up", "down": "Down",
      "left": "Left", "right": "Right", "up arrow": "Up", "down arrow": "Down",
      "left arrow": "Left", "right arrow": "Right", "arrow up": "Up", "arrow down": "Down",
      "arrow left": "Left", "arrow right": "Right", "page up": "Page_Up", "page down": "Page_Down",
      "home": "Home", "end": "End", "plus": "plus", "minus": "minus", "comma": "comma",
      "period": "period", "slash": "slash",
    ]
    for number in 1...20 { keys["f\(number)"] = "F\(number)" }
    return keys
  }()

  /// Whole commands, without articles.
  static let phrases: [String: InstantCommand] = {
    let table: [(InstantCommand, [String])] = [
      (.closeTab, ["close tab", "close it tab"]),
      (.closeWindow, ["close window"]),
      (
        .press(chord: "alt+super+w"),
        ["close all windows", "close every window", "close all of windows"]
      ),
      (.newTab, ["new tab", "open new tab", "open tab", "add new tab"]),
      (.newWindow, ["new window", "open new window"]),
      (
        .reload,
        [
          "reload", "refresh", "reload page", "refresh page", "reload tab", "refresh tab",
          "reload it",
        ]
      ),
      (
        .goBack,
        [
          "go back", "back", "go back page", "go back one page", "previous page",
          "go to previous page",
        ]
      ),
      (.goForward, ["go forward", "forward", "go forward page", "go forward one page"]),
      (
        .scrollToTop,
        [
          "scroll to top", "scroll to top of page", "go to top", "go to top of page",
          "scroll all way up", "scroll back to top", "jump to top",
        ]
      ),
      (
        .scrollToBottom,
        [
          "scroll to bottom", "scroll to bottom of page", "go to bottom", "go to bottom of page",
          "scroll all way down", "scroll to end", "jump to bottom",
        ]
      ),
      (.scroll(.down, pages: 1), ["page down"]),
      (.scroll(.up, pages: 1), ["page up"]),
      (.zoomIn, ["zoom in"]),
      (.zoomOut, ["zoom out"]),
      (.actualSize, ["actual size", "reset zoom", "zoom to actual size", "zoom to 100"]),
      (
        .toggleFullScreen,
        [
          "full screen", "fullscreen", "enter full screen", "exit full screen", "leave full screen",
          "toggle full screen", "make it full screen", "make window full screen", "go full screen",
          "enter fullscreen", "exit fullscreen", "toggle fullscreen", "make it fullscreen",
        ]
      ),
      (
        .minimizeWindow,
        [
          "minimize", "minimise", "minimize window", "minimise window", "minimize it",
          "minimise it",
        ]
      ),
      (
        .volumeUp,
        [
          "volume up", "turn volume up", "turn up volume", "raise volume", "increase volume",
          "louder", "make it louder", "turn it up", "turn sound up", "turn up sound", "lauter",
          "turn up music", "turn music up",
        ]
      ),
      (
        .volumeDown,
        [
          "volume down", "turn volume down", "turn down volume", "lower volume", "decrease volume",
          "quieter", "make it quieter", "turn it down", "turn sound down", "turn down sound",
          "leiser", "turn down music", "turn music down",
        ]
      ),
      (
        .mute,
        [
          "mute", "mute sound", "mute volume", "mute mac", "mute audio", "turn sound off",
          "turn off sound", "stumm",
        ]
      ),
      (
        .unmute,
        [
          "unmute", "unmute sound", "unmute volume", "unmute mac", "unmute audio", "turn sound on",
          "turn on sound", "turn sound back on",
        ]
      ),
      // Bare "pause" is meant for Wingsuit itself.
      (
        .playPause,
        [
          "play", "play pause", "play / pause", "pause music", "pause song", "pause video",
          "pause playback", "resume music", "resume playback", "play music", "stop music",
          "stop playback", "unpause", "unpause music", "spiel ab", "spiel weiter", "spiele weiter",
          "musik weiter", "musik an", "musik aus", "mach musik an", "mach musik aus",
          "keep playing",
          "play on", "go on playing",
        ]
      ),
      (
        .takeScreenshot,
        [
          "take screenshot", "screenshot", "take screen shot", "capture screen", "grab screenshot",
          "take picture of screen", "make screenshot",
        ]
      ),
      (
        .clearDrawings,
        ["drawings", "annotations", "marks", "drawing", "notes on screen"].flatMap { thing in
          ["clear", "remove", "erase", "delete", "hide"].flatMap { verb in
            ["\(verb) \(thing)", "\(verb) all \(thing)"]
          }
        }
      ),
    ]
    return Dictionary(
      table.flatMap { command, phrases in phrases.map { ($0, command) } },
      uniquingKeysWith: { first, _ in first })
  }()
}
