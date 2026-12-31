import Foundation

/// The first thing to do, found before the user has finished talking.
public enum FirstStep: Sendable, Hashable {
  /// Handled by the instant layer with no model call.
  case instant(InstantCommand)
  /// Needs the model. The text is the instruction so far.
  case model(String)
}

/// What to do with the latest speech (§2.6).
public enum SpeculationDecision: Sendable, Hashable {
  /// Not clear enough yet.
  case wait
  /// Begin a task now with this step. More may follow.
  case start(FirstStep)
  /// New work for the running task, to be done after the current step.
  case append(String)
  /// Only fills in the current step ("…the blue one"). Must not restart it.
  case detail(String)
  /// Contradicts what was started ("no, Chrome instead"). Replaces the current plan.
  case correct(String)
  /// The utterance is over. `remainder` is what hasn't been handed over yet, if anything.
  case finish(remainder: String?)
}

public struct SpeculationContext: Sendable, Hashable {
  /// What this session already started for the current utterance.
  public var started: FirstStep?
  /// Text already handed to the agent for the current utterance.
  public var consumedText: String
  public var hasRunningTask: Bool
  public var frontmostApp: AppInfo?

  public init(
    started: FirstStep? = nil, consumedText: String = "", hasRunningTask: Bool = false,
    frontmostApp: AppInfo? = nil
  ) {
    self.started = started
    self.consumedText = consumedText
    self.hasRunningTask = hasRunningTask
    self.frontmostApp = frontmostApp
  }
}

/// Decides, on each partial transcript, whether there's enough to act on.
///
/// Two teams implement this independently (`SpeculationA`, `SpeculationB`); the bench picks one on
/// a shared set of timed transcripts, scoring how early it starts, how often it starts the wrong
/// thing and how well it tells details from new work.
///
/// Rules that hold for every implementation:
/// - Never start anything that needs a review (send, delete, buy, quit) from unfinished speech.
/// - Never start from volatile words alone. "Open Saf…" isn't an app yet.
/// - Negations and conditions ("don't open…", "if it's open…") wait for the end of the utterance.
/// - Every word reaches the agent exactly once, whichever way the decisions fall.
public protocol SpeculativeStarting: Sendable {
  /// Synchronous and fast (under 5 ms), so it can run on every update.
  func consider(_ update: TranscriptUpdate, context: SpeculationContext) -> SpeculationDecision

  /// Forgets the current utterance.
  func reset()
}

/// Commands handled with no model at all (§6).
public enum InstantCommand: Sendable, Hashable {
  case openApp(AppCandidate)
  case quitApp(AppCandidate)
  /// Every app with a window or a Dock icon, apart from these.
  case quitAll(except: [AppCandidate])
  case closeTab, closeWindow, newTab, newWindow
  case reload, goBack, goForward
  case scroll(ScrollDirection, pages: Double)
  case scrollToTop, scrollToBottom
  case find(String)
  case zoomIn, zoomOut, actualSize
  case toggleFullScreen, minimizeWindow
  case volumeUp, volumeDown, mute, unmute
  /// 0 to 100, and points up or down.
  case setVolume(percent: Int)
  case changeVolume(points: Int)
  case media(MediaCommand)
  /// macOS or an app is told to do it, and nothing has to be found on the screen.
  case direct(DirectMove)
  case playPause
  case type(String)
  /// xdotool style, as in `ComputerAction.key`.
  case press(chord: String)
  case takeScreenshot
  case clearDrawings
  /// A circle, an arrow, a heart: drawn without asking anybody.
  case sketch([Sketch])

  /// Both safety checks and the actuator must see the same shortcut.
  package var shortcutChord: String? {
    switch self {
    case .closeTab: "super+w"
    case .closeWindow: "shift+super+w"
    case .newTab: "super+t"
    case .newWindow: "super+n"
    case .reload: "super+r"
    case .goBack: "super+bracketleft"
    case .goForward: "super+bracketright"
    case .scrollToTop: "super+Up"
    case .scrollToBottom: "super+Down"
    case .zoomIn: "super+plus"
    case .zoomOut: "super+minus"
    case .actualSize: "super+0"
    case .toggleFullScreen: "ctrl+super+f"
    case .minimizeWindow: "super+m"
    case .takeScreenshot: "shift+super+3"
    case .press(let chord): chord
    case .openApp, .quitApp, .quitAll, .scroll, .find, .type, .volumeUp, .volumeDown,
      .setVolume, .changeVolume, .media, .direct, .mute, .unmute, .playPause, .clearDrawings,
      .sketch:
      nil
    }
  }

  /// Works without any permission: it never touches another app's window or posts a key.
  package var worksDuringSetup: Bool {
    switch self {
    case .openApp, .volumeUp, .volumeDown, .setVolume, .changeVolume, .mute, .unmute, .playPause,
      .media:
      true
    default: false
    }
  }

  /// Arbitrary keys and text can have consequences even when no review was declared. And after "volume up" there
  /// may still come "to forty percent".
  /// Complete the moment it's said, and nothing is lost if they go on after all. "Close all apps" isn't: "except Safari" may follow.
  public var isQuick: Bool {
    switch self {
    case .quitApp, .quitAll, .type, .find, .press, .sketch: false
    case .direct(.change(let change, _, _)):
      [
        .darkMode, .nightShift, .trueTone, .brightness, .keyboardLight, .wifi, .bluetooth,
        .stayAwake, .hideDock, .stageManager, .missionControl, .showDesktop, .appWindows,
        .screenSaver,
      ].contains(change)
    case .direct: false
    default: true
    }
  }

  package var requiresFinalSpeech: Bool {
    switch self {
    case .press, .type, .find, .quitApp, .quitAll, .volumeUp, .volumeDown, .setVolume,
      .changeVolume, .media, .direct, .sketch:
      true
    default: false
    }
  }
}

/// An installed app that matches what the user said.
public struct AppCandidate: Sendable, Hashable {
  public var name: String
  public var bundleID: String?
  public var url: URL
  /// 1 for an exact name, lower for looser matches.
  public var confidence: Double

  public init(name: String, bundleID: String?, url: URL, confidence: Double = 1) {
    self.name = name
    self.bundleID = bundleID
    self.url = url
    self.confidence = confidence
  }
}

public struct InstantParse: Sendable, Hashable {
  public var command: InstantCommand
  /// What's left for the model: "add 2 and 2" in "open Calculator and add 2 and 2".
  public var remainder: String?

  public init(command: InstantCommand, remainder: String? = nil) {
    self.command = command
    self.remainder = remainder
  }
}

/// Recognizes and runs commands without a model. Implemented in `InstantLayer`.
public protocol InstantHandling: Sendable {
  /// Nil when the text doesn't *clearly* start with an instant command. When in doubt, leave it to
  /// the model: a wrong instant action is worse than a slower right one. Under 5 ms.
  func parse(_ text: String) -> InstantParse?

  /// Runs it. The caller has already cleared what `safetyInput` returns.
  func execute(_ command: InstantCommand) async throws

  /// What the words come closest to, for a task that would otherwise end with nothing done. Less certain than `parse`.
  func guess(_ text: String) -> DirectMove?
}

extension InstantHandling {
  public func guess(_ text: String) -> DirectMove? { nil }
}

public enum AppLaunchError: Error, Sendable, Equatable {
  case notFound(String)
  case failed(String)
}

/// Finds and opens apps. Implemented in `InstantLayer`, also used by the `open_app` tool.
public protocol AppCataloging: Sendable {
  /// The best match for a spoken or typed name or a bundle ID, or nil when nothing is close.
  /// Answers from memory, without touching the disk.
  func resolve(_ name: String) -> AppCandidate?

  func installedApps() -> [AppCandidate]

  /// Opens the app or brings it to the front. Returns once it's frontmost or after two seconds.
  @discardableResult
  func open(_ app: AppCandidate) async throws -> AppInfo

  /// Asks the app to quit, as ⌘Q would, so it can still ask about unsaved work.
  func quit(_ app: AppCandidate) async throws

  /// Asks every app to quit at once, whether it can be seen or not. The Finder and Wingsuit stay. Returns the
  /// names of those that are gone and of those still open, usually with a question about unsaved work.
  func quitAll(except kept: [AppCandidate]) async -> (closed: [String], open: [String])

  func openURL(_ url: URL) async throws

  /// Rebuilds the index, e.g. after an install.
  func refresh() async
}
