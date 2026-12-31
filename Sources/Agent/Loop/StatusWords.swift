import Foundation
import WingsuitCore

/// What Wingsuit is doing, in a few plain words for the status line.
///
/// Labels come from whatever is on screen, so they're shortened and cleaned first. Typed text never
/// appears here at all, so it can't leak a secret into the log.
enum StatusWords {
  /// "Open Safari and look up the weather" is "Opening Safari": the user sees at once whether they were understood.
  static func understood(_ request: String) -> String {
    let words = Wording.withoutCourtesy(request)
    guard let first = words.first else { return "On it" }
    let rest = words.dropFirst().joined(separator: " ")
    if let doing = verbs[first.lowercased()] {
      return short(rest.isEmpty ? doing : doing + " " + rest)
    }
    let said = words.joined(separator: " ")
    return short((Tongue.isGerman(request) ? "Verstanden: " : "On it: ") + said)
  }

  /// Between two steps. What has just been done stands above it, so this says what's going on now: it looks at what came of it.
  static func next(after done: String?, request: String) -> String {
    guard let done, let clean = clean(done) else { return understood(request) }
    let isReading = ["Reading", "Looking", "Searching"].contains { clean.hasPrefix($0) }
    return isReading ? "Reading what’s there" : "Checking the screen"
  }

  /// As much as fits into one line, cut between two words, and no further than the first thing to do.
  private static func short(_ text: String, _ limit: Int = 54) -> String {
    var text = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    for link in [" and then ", ", then ", ". ", " und dann "] {
      if let range = text.range(of: link), range.lowerBound > text.startIndex {
        text = String(text[..<range.lowerBound])
      }
    }
    guard text.count > limit else { return text }
    let cut = text.prefix(limit)
    return (cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut) + "…"
  }

  private static let verbs = [
    "open": "Opening", "launch": "Opening", "close": "Closing", "quit": "Quitting",
    "find": "Finding",
    "search": "Searching", "look": "Looking", "write": "Writing", "send": "Sending",
    "reply": "Replying", "answer": "Answering", "click": "Clicking", "press": "Pressing",
    "go": "Going", "show": "Showing", "read": "Reading", "create": "Creating", "make": "Making",
    "play": "Playing", "turn": "Turning", "set": "Setting", "rename": "Renaming",
    "move": "Moving", "delete": "Deleting", "draw": "Drawing", "check": "Checking",
    "copy": "Copying", "paste": "Pasting", "scroll": "Scrolling", "type": "Typing",
    "add": "Adding", "remove": "Removing", "change": "Changing", "download": "Downloading",
    "summarize": "Summing up", "translate": "Translating", "explain": "Explaining",
    "tell": "Telling", "put": "Putting", "switch": "Switching", "take": "Taking",
    "start": "Starting", "pause": "Pausing", "call": "Calling", "buy": "Buying",
    "order": "Ordering", "book": "Booking", "sort": "Sorting", "compare": "Comparing",
    "fill": "Filling in", "log": "Logging", "schedule": "Scheduling", "remind": "Reminding",
    "count": "Counting", "fix": "Fixing", "update": "Updating", "install": "Installing",
  ]

  static func doing(_ action: AgentAction, label: String? = nil) -> String {
    let name = label.flatMap(clean)
    func on(_ verb: String, _ link: String = "") -> String {
      name.map { link.isEmpty ? "\(verb) \($0)" : "\(verb) \(link) \($0)" } ?? verb
    }
    switch action {
    case .computer(let action):
      switch action {
      case .screenshot: return "Looking at the screen"
      case .zoom: return "Looking closer"
      case .leftClick: return on("Clicking")
      case .rightClick: return on("Right-clicking")
      case .middleClick: return on("Middle-clicking")
      case .doubleClick: return on("Double-clicking")
      case .tripleClick: return "Selecting text"
      case .leftClickDrag, .leftMouseDown, .leftMouseUp: return "Dragging"
      case .mouseMove: return name.map { "Pointing at \($0)" } ?? "Moving the pointer"
      case .cursorPosition: return "Checking the pointer"
      case .scroll(let direction, _, _, _): return "Scrolling \(direction.rawValue)"
      case .type: return name.map { "Typing in \($0)" } ?? "Typing"
      case .key(let chord, _): return "Pressing \(symbols(for: chord))"
      case .holdKey(let chord, _): return "Holding \(symbols(for: chord))"
      case .wait: return "Waiting for the screen"
      }
    case .annotate: return "Drawing"
    case .editDrawing: return "Changing the drawing"
    case .showModel: return "Building it in 3D"
    case .draw: return "Drawing"
    case .quitSelf: return "Quitting"
    case .hideSelf: return "Hiding"
    case .coding(.start): return "Getting Codex and Claude to work"
    case .coding: return "Asking Codex and Claude"
    case .takeDictation: return "Ready to write"
    case .quitApps(let request):
      return request.isAll
        ? "Closing your apps" : "Quitting \(request.names.first.flatMap(clean) ?? "an app")"
    case .media(let command): return doing(.media(command))
    case .direct(let move): return doing(move)
    case .changeVolume(.to(let percent)): return "Setting the volume to \(percent) %"
    case .changeVolume(.by(let points)): return points > 0 ? "Turning it up" : "Turning it down"
    case .changeVolume(.muted(let isMuted)): return isMuted ? "Muting" : "Unmuting"
    case .clearAnnotations: return "Clearing the drawings"
    case .requestReview: return "Waiting for your OK"
    case .say: return "Answering"
    case .askUser: return "Asking you"
    case .openApp(let app): return "Opening \(clean(app) ?? "an app")"
    case .openURL(let address): return "Opening \(host(of: address) ?? "a page")"
    case .axPress: return on("Pressing")
    case .axSetValue: return name.map { "Filling in \($0)" } ?? "Filling in a field"
    case .switchDisplay: return "Looking at another display"
    case .taskDone: return "Finishing"
    case .findFiles: return "Searching your files"
    case .revealInFinder(let path): return "Showing \(file(path)) in Finder"
    case .attachFile(let path, _): return on("Attaching \(file(path))", "to")
    case .askModel: return "Thinking it through"
    }
  }

  /// While a call's input is still arriving, only its name is known.
  static func upcoming(_ toolName: String) -> String? {
    switch toolName {
    case "left_click", "double_click", "right_click", "middle_click", "ax_press": "Clicking"
    case "type", "ax_set_value": "Typing"
    case "scroll": "Scrolling"
    case "open_app", "open_url": "Opening"
    case "annotate": "Drawing"
    case "edit_drawing": "Changing the drawing"
    case "show_3d": "Building it in 3D"
    case "find_files": "Searching your files"
    case "search": "Searching"
    case "go_to": "Going there"
    case "look_at": "Looking at your windows"
    case "read": "Reading"
    case "files": "Working on the files"
    case "calendar": "Looking at your calendar"
    default: nil
    }
  }

  static func doing(_ command: InstantCommand) -> String {
    switch command {
    case .openApp(let app): "Opening \(clean(app.name) ?? "an app")"
    case .quitApp(let app): "Quitting \(clean(app.name) ?? "an app")"
    case .quitAll: "Closing your apps"
    case .closeTab: "Closing the tab"
    case .closeWindow: "Closing the window"
    case .newTab: "Opening a tab"
    case .newWindow: "Opening a window"
    case .reload: "Reloading"
    case .goBack: "Going back"
    case .goForward: "Going forward"
    case .scroll(let direction, _): "Scrolling \(direction.rawValue)"
    case .scrollToTop: "Scrolling to the top"
    case .scrollToBottom: "Scrolling to the bottom"
    case .find: "Finding text"
    case .zoomIn: "Zooming in"
    case .zoomOut: "Zooming out"
    case .actualSize: "Showing the actual size"
    case .toggleFullScreen: "Switching full screen"
    case .minimizeWindow: "Minimizing the window"
    case .volumeUp: "Turning it up"
    case .volumeDown: "Turning it down"
    case .media(.next): "Next song"
    case .media(.previous): "Previous song"
    case .media(.playPause): "Play or pause"
    case .media(.seek(let seconds)): "Skipping to \(time(seconds))"
    case .media(.skip(let seconds)): seconds > 0 ? "Skipping ahead" : "Going back"
    case .direct(let move): doing(move)
    case .setVolume(let percent): "Setting the volume to \(percent) %"
    case .changeVolume(let points): points > 0 ? "Turning it up" : "Turning it down"
    case .mute: "Muting"
    case .unmute: "Unmuting"
    case .playPause: "Play or pause"
    case .type: "Typing"
    case .press(let chord): "Pressing \(symbols(for: chord))"
    case .takeScreenshot: "Taking a screenshot"
    case .clearDrawings: "Clearing the drawings"
    case .sketch: "Drawing"
    }
  }

  static func doing(_ move: DirectMove) -> String {
    switch move {
    case .change(.window, _, _): "Moving the window"
    case .change(.lockScreen, _, _): "Locking the screen"
    case .change(.screenshot, _, _): "Taking a screenshot"
    case .change(.newFolder, _, _): "Making a folder"
    case .change(.copyText, _, _): "Copying"
    case .change(.emptyTrash, _, _): "Emptying the Trash"
    case .change(let change, let value, _):
      [change.name.prefix(1).uppercased() + change.name.dropFirst(), value.flatMap(clean)]
        .compactMap(\.self).joined(separator: " ")
    case .search(let words, let place):
      "Searching for \(clean(words) ?? "it")" + (place.flatMap(clean).map { " in \($0)" } ?? "")
    case .play(let words, _): "Playing \(clean(words) ?? "music")"
    case .go(let name, _): "Going to \(clean(name) ?? "it")"
    case .look(let request): "Looking at \(request.name.flatMap(clean) ?? "your windows")"
    case .menu(let name, _):
      "Choosing \(name.split(separator: ">").last.flatMap { clean(String($0)) } ?? "a command")"
    case .read(let request): "Reading \(request.file.map(file) ?? "it")"
    case .files(let job):
      switch job.deed {
      case .list: "Looking into \(job.folder.map(file) ?? "the folder")"
      case .rename: "Renaming files"
      case .move: "Moving files"
      case .copy: "Copying files"
      case .newFolder: "Making a folder"
      case .zip: "Packing files"
      case .unzip: "Unpacking"
      case .trash: "Putting files into the Trash"
      case .undo: "Undoing it"
      }
    case .plan(let request):
      switch request.deed {
      case .show: "Looking at your calendar"
      case .addEvent: "Adding it to your calendar"
      case .addReminder: "Making a reminder"
      case .timer: "Setting a timer"
      case .change: "Changing it"
      case .remove: "Removing it"
      }
    }
  }

  static func did(_ command: InstantCommand) -> String {
    switch command {
    case .openApp(let app): "Opened \(clean(app.name) ?? "the app")"
    case .quitApp(let app): "Quit \(clean(app.name) ?? "the app")"
    case .quitAll(let kept): kept.isEmpty ? "Closed all apps" : "Closed all the others"
    case .closeTab: "Closed the tab"
    case .closeWindow: "Closed the window"
    case .newTab: "Opened a tab"
    case .newWindow: "Opened a window"
    case .takeScreenshot: "Took a screenshot"
    case .media(.seek(let seconds)): "At \(time(seconds))"
    case .setVolume(let percent): "Volume at \(percent) %"
    case .changeVolume(let points): points > 0 ? "\(points) % louder" : "\(-points) % quieter"
    case .volumeUp: "Louder"
    case .volumeDown: "Quieter"
    case .mute: "Muted"
    case .unmute: "Sound is on"
    case .clearDrawings: "Cleared the drawings"
    case .sketch: "It's on your screen."
    default: "Done"
    }
  }

  private static func time(_ seconds: Double) -> String {
    let whole = Int(seconds.rounded())
    return "\(whole / 60):\(whole % 60 < 10 ? "0" : "")\(whole % 60)"
  }

  static func paused(_ reason: PauseReason) -> String {
    switch reason {
    case .userTookOver: "Waiting for you"
    case .listening: "Listening"
    case .userPaused: "Paused"
    case .budget: "Half of this week's budget is used"
    case .waitingForAnswer: "Waiting for your answer"
    case .missingPermission(.screenRecording): "Needs Screen Recording permission"
    case .missingPermission(.accessibility): "Needs Accessibility permission"
    case .missingPermission(.microphone): "Needs Microphone permission"
    case .userMustAct(let message): message
    case .connection(let message): message
    }
  }

  /// `super+shift+4` as `⇧⌘4`.
  static func symbols(for chord: String) -> String {
    var modifiers: KeyModifiers = []
    var keys: [String] = []
    for part in chord.split(separator: "+", omittingEmptySubsequences: true).map(String.init) {
      if let modifier = KeyModifiers(name: part) {
        modifiers.insert(modifier)
      } else {
        keys.append(keySymbols[part.lowercased()] ?? (part.count == 1 ? part.uppercased() : part))
      }
    }
    if chord.hasSuffix("++") || chord == "+" { keys.append("+") }
    return modifiers.symbols + keys.joined(separator: " ")
  }

  /// One short line without control characters. Right-to-left text is isolated, so it can't turn
  /// the rest of the line around.
  static func clean(_ text: String) -> String? {
    var visible = String.UnicodeScalarView()
    for scalar in text.unicodeScalars {
      if scalar.properties.isWhitespace {
        visible.append(" ")
      } else if !CharacterSet.controlCharacters.contains(scalar) {
        // Marks that reorder or hide text are format characters, which count as controls here.
        visible.append(scalar)
      }
    }
    let line = String(visible).split(separator: " ").joined(separator: " ")
    guard !line.isEmpty else { return nil }
    let short = line.count > 40 ? line.prefix(39).trimmingCharacters(in: .whitespaces) + "…" : line
    let isRightToLeft = short.unicodeScalars.contains {
      (0x0590...0x08FF).contains($0.value) || (0xFB1D...0xFEFC).contains($0.value)
    }
    return isRightToLeft ? "\u{2068}\(short)\u{2069}" : short
  }

  private static func host(of address: String) -> String? {
    guard let host = URL(string: address)?.host() else { return nil }
    return clean(host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)
  }

  private static func file(_ path: String) -> String {
    clean((path as NSString).lastPathComponent) ?? "the file"
  }

  private static let keySymbols = [
    "return": "↩", "enter": "↩", "kp_enter": "↩", "escape": "⎋", "esc": "⎋", "tab": "⇥",
    "backspace": "⌫", "delete": "⌦", "space": "Space", "up": "↑", "down": "↓", "left": "←",
    "right": "→", "page_up": "⇞", "prior": "⇞", "page_down": "⇟", "next": "⇟", "home": "↖",
    "end": "↘", "plus": "+", "minus": "-", "comma": ",", "period": ".", "slash": "/",
  ]
}
