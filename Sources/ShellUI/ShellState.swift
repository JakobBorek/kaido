import Foundation
import Observation
import WingsuitCore

// Owned by the lead. The bar and card workers both read this file; neither edits it.

/// What the orb and the status show.
public enum ShellPhase: String, Sendable, Hashable, CaseIterable {
  case idle, listening, thinking, acting, paused, needsReview
}

public enum InputMode: String, Sendable, Hashable {
  case voice, typing
}

/// A question from the agent, waiting for the user's answer.
public struct PendingQuestion: Sendable, Hashable {
  public var task: TaskID
  public var text: String
  public init(task: TaskID, text: String) {
    self.task = task
    self.text = text
  }
}

/// Everything the bar, chips and cards show. Views only read it; changes come from `apply(_:)` and
/// from user actions through `ShellActions`.
@MainActor
@Observable
public final class ShellState {
  // Window
  public var isVisible = false
  public var corner = BarCorner.topCenter
  /// Where the user put the bar, if it isn't in one of the corners.
  public var spot: BarSpot?
  /// Which way a bar outside the corners has room for its buttons. The panel works it out.
  var spotSide = BarCorner.topCenter
  /// How far the drop is beside the middle of the panel, close to the edge of the display. Nil before there's a panel.
  var lean: CGFloat?
  /// In the lower half of the display, cards open upwards.
  var opensUp = false
  /// The side the drop is on, for its buttons.
  var side: BarCorner { spot == nil ? corner : spotSide }

  // Input
  public var inputMode = InputMode.voice
  /// Text being typed. Survives pausing and minimizing (§2.21a).
  public var draft = ""
  public var isListening = false
  public var isMuted = false
  /// "Kaido, mute" is being said.
  public var mayMute = false
  /// What the microphone looks like.
  public var showsMuted: Bool { isMuted || mayMute }
  /// What's said is written into the app in front instead of starting a task.
  public var isDictating = false
  /// The end of what was dictated so far. It's written down when the user says so.
  public var dictated = ""
  /// Where it will be written, if they've said that, and whether the cursor is there by now.
  public var dictationPlace: String?
  public var isPlaceReady = false
  /// The model is making a better text of it.
  public var isPolishing = false
  /// Somebody else is talking in the room and isn't written down.
  public var leavesOthersOut = false
  /// Microphone level, 0 to 1.
  public var micLevel: Float = 0
  /// How high the voice is, 0 to 1. Keeps the last tone while there's none.
  public var micPitch: Float = 0.4
  /// Live speech. Nil between utterances.
  public var transcript: TranscriptUpdate?
  /// The same, but calm enough to read along.
  var steadyWords = SteadyWords()
  /// The steps of the last task, so the user sees what it has understood and done.
  public private(set) var steps: [Step] = []
  private var stepsTask: TaskID?
  public func steps(of task: TaskID) -> [Step] { stepsTask == task ? steps : [] }
  /// What the box shows of it at this moment.
  public var liveText: String { steadyWords.text }
  /// The last whole sentence that was heard, to click on and correct.
  public var heard: String?
  /// What the user said or typed last. It stays on top of the answer, so it's clear what is being answered.
  public var said: String?
  /// How often the user has said or typed something, and how often they had when the answer came. An answer to older
  /// words goes as soon as something happens about the new ones.
  private var spoken = 0
  private var answered = 0
  /// Whether the user wants to see their own words at all (Settings → General).
  public var showsOwnWords = false

  // Tasks
  public var tasks: [TaskSnapshot] = []
  /// What Codex and Claude are building in the background. Not a task: nothing waits for it, and nobody has to say stop.
  public var projects: [CodingProject] = []
  /// Timers that are running, the next one first.
  public var countdowns: [Countdown] = []
  public var focusedTaskID: TaskID?

  /// The finished task whose result has been on the screen long enough.
  var readTaskID: TaskID?

  // Cards
  public var reply: Reply?
  public var question: PendingQuestion?
  /// Reviews in the order they came. The first one is on screen.
  public private(set) var reviews: [ReviewSession] = []
  let reviewInteraction = ReviewInteraction()
  public var budgetNotice: BudgetNotice?
  public var usage = UsageSnapshot()
  public var problem: String?
  /// The user is on the phone in another app and says the name first.
  public var isOnCall = false
  /// What the Mac plays is too loud to hear the user.
  public var isOverMusic = false
  /// What opens the app, to show it as the way to be heard.
  public var shortcutName = ""
  /// macOS has a question of its own open, and nothing goes on until the user has answered it.
  public var isWaitingForKeychain = false

  /// Learning is recording: show the red dot (§5b.1).
  public var isRecording = false
  /// The user holds the mouse or types while a task is under way.
  public var isUserDriving = false

  public init() {}

  public var focusedTask: TaskSnapshot? {
    tasks.first { $0.id == focusedTaskID } ?? tasks.last { !$0.state.isTerminal } ?? tasks.last
  }

  public var hasRunningTask: Bool { tasks.contains { $0.state.isRunning } }

  public var phase: ShellPhase {
    if !reviews.isEmpty { return .needsReview }
    if let state = focusedTask?.state, !state.isTerminal {
      switch state {
      case .queued, .thinking: return .thinking
      case .acting: return .acting
      // It listens for the answer, so it looks like it.
      case .paused(.waitingForAnswer) where isListening && !isMuted: return .listening
      // It stopped for what the user is saying, and shows that it hears it.
      case .paused(.listening): return .listening
      // It goes on by itself in a moment, so nothing about it looks stopped.
      case .paused(.userTookOver): return .acting
      case .paused: return .paused
      case .needsReview: return .needsReview
      case .finished, .stopped, .failed: break
      }
    }
    return isListening && !isMuted ? .listening : .idle
  }

  /// Stop is shown only while something runs.
  public var showsStop: Bool { hasRunningTask }

  /// While the user has the mouse it goes on by itself, so there's nothing to press.
  public var showsContinue: Bool {
    if case .paused(let reason) = focusedTask?.state { return !reason.endsByItself }
    return false
  }

  /// The thin line under the bar, e.g. `Opening Safari · Step 3`. Empty when there's nothing to say.
  public var statusLine: String {
    if isRecording { return "Watching you. Say “done” at the end" }
    if isDictating {
      if isPolishing { return "Polishing your text" }
      if isMuted { return "Muted. ⌥M goes on" }
      if let place = dictationPlace, !isPlaceReady { return "Keep talking, I’m opening \(place)" }
      if leavesOthersOut {
        return "I only write what you say. “\(AppIdentity.name), stop dictating” ends it"
      }
      if let place = dictationPlace {
        return "Goes into \(place). Say “\(AppIdentity.name), stop dictating”"
      }
      return "Take your time. Say “\(AppIdentity.name), stop dictating”"
    }
    guard let task = focusedTask, !(task.state.isTerminal && task.id == readTaskID) else {
      guard isListening, !isMuted else { return "" }
      if isOnCall { return "On a call. Say “\(AppIdentity.name)” first" }
      return isOverMusic ? "Loud music. Press \(shortcutName) to talk" : "Listening"
    }
    switch task.state {
    case .queued: return "Waiting for another task"
    case .thinking: return withStep(task.statusLine.isEmpty ? "Thinking" : task.statusLine, task)
    case .acting: return withStep(task.statusLine.isEmpty ? "Working" : task.statusLine, task)
    case .paused(let reason): return Self.describe(reason)
    case .needsReview:
      return isListening && !isMuted ? "Say “approve” or “cancel”" : "Waiting for your approval"
    case .finished(let summary): return summary
    case .stopped: return "Stopped. Say “go on” to pick it up again"
    case .failed(let message): return message
    }
  }

  public static func describe(_ reason: PauseReason) -> String {
    switch reason {
    case .userTookOver: "Waiting for you"
    case .listening: "Listening"
    case .userPaused: "Paused"
    case .budget: "Paused at half your weekly budget"
    case .waitingForAnswer: "Waiting for your answer"
    case .missingPermission(let kind):
      switch kind {
      case .screenRecording: "Needs Screen Recording permission"
      case .accessibility: "Needs Accessibility permission"
      case .microphone: "Needs Microphone permission"
      }
    case .userMustAct(let what): what
    case .connection(let message): message
    }
  }

  private func withStep(_ text: String, _ task: TaskSnapshot) -> String {
    task.step > 0 ? "\(text) · Step \(task.step)" : text
  }

  /// Folds one agent event into the state.
  public func apply(_ event: AgentEvent) {
    switch event {
    case .taskAdded(let task):
      tasks.removeAll { $0.id == task.id }
      tasks.append(task)
      focusedTaskID = task.id
      // A new task makes the last answer old news.
      reply = nil
      problem = nil
    case .taskChanged(let task):
      guard let index = tasks.firstIndex(where: { $0.id == task.id }) else { return }
      tasks[index] = task
      if task.state.isTerminal, question?.task == task.id { question = nil }
      if task.state.isRunning { clearOldAnswer() }
      // The words weren't meant for the app.
      if task.id == focusedTaskID, task.state == .finished(summary: "") { said = nil }
    case .taskRemoved(let id):
      tasks.removeAll { $0.id == id }
      if focusedTaskID == id { focusedTaskID = nil }
      if question?.task == id { question = nil }
    case .focusChanged(let id): focusedTaskID = id
    case .reply(_, let reply):
      self.reply = reply
      answered = spoken
      // "Somebody else does it for now" must not cover what came of it.
      problem = nil
    case .question(let id, let text): question = PendingQuestion(task: id, text: text)
    case .reviewOpened(let session):
      if session.outcomeIfResolved == nil && !reviews.contains(where: { $0.id == session.id }) {
        reviews.append(session)
      }
    case .reviewClosed(let id, _): reviews.removeAll { $0.id == id }
    case .resumed(let id):
      if question?.task == id { question = nil }
      isUserDriving = false
    case .userTookOver: isUserDriving = true
    case .userWentIdle: isUserDriving = false
    case .usage(let usage): self.usage = usage
    case .budgetNotice(let notice): budgetNotice = notice
    case .voice(let event): apply(event)
    case .problem(_, let message): problem = message
    case .actionFinished(let id, let action): noteStep(id, action)
    case .turnStarted, .turnFinished, .actionStarted, .batchAborted, .paused,
      .injectionSuspected, .speculation, .instantCommand,
      .quitRequested, .hideRequested, .muteRequested, .pageRequested, .dictationRequested:
      break
    case .muteExpected(let isExpected): mayMute = isExpected
    }
  }

  /// What has been done in the task that's under way, newest last.
  public struct Step: Identifiable, Equatable, Sendable {
    public var id: String
    public var text: String
    public var isDone: Bool
  }

  /// Looking and waiting isn't something that was done. Neither is what it says, which stands there anyway.
  private static let noSteps: Set = [
    "task_done", "say", "ask_user", "request_review", "screenshot", "zoom", "wait",
    "cursor_position", "mouse_move",
  ]

  private func noteStep(_ id: TaskID, _ action: ActionRecord) {
    guard !action.summary.isEmpty, !Self.noSteps.contains(action.toolName),
      action.outcome != .notExecuted
    else { return }
    if stepsTask != id { (steps, stepsTask) = ([], id) }
    // Ten clicks on the same thing are one line.
    if steps.last?.text == action.summary { steps.removeLast() }
    steps.append(
      Step(
        id: "\(id)-\(action.id)", text: action.summary, isDone: action.outcome == .succeeded))
    if steps.count > 20 { steps.removeFirst() }
  }

  /// Something new from the user, spoken or typed.
  public func userSaid(_ words: String) {
    said = words
    spoken += 1
  }

  private func clearOldAnswer() {
    guard spoken > answered, reply != nil else { return }
    reply = nil
  }

  private func apply(_ event: VoiceEvent) {
    switch event {
    case .listening(let isListening):
      self.isListening = isListening
      if !isListening {
        micLevel = 0
        (isOnCall, isOverMusic) = (false, false)
        transcript = nil
      }
    case .muted(let isMuted):
      (self.isMuted, mayMute) = (isMuted, false)
      if isMuted { micLevel = 0 }
    case .level(let level): micLevel = isMuted ? 0 : level
    case .pitch(let pitch): micPitch = pitch
    // The coordinator opens the bar.
    case .called: break
    case .onCall(let isOnCall): self.isOnCall = isOnCall
    case .overMusic(let isOverMusic): self.isOverMusic = isOverMusic
    case .transcript(let update):
      transcript = update
      steadyWords.hear(update)
      if update.isFinal {
        // From here on the words belong to the request. Left as live speech, they once hid every answer.
        transcript = nil
        if !update.text.isEmpty {
          heard = update.text
          userSaid(update.text)
        }
      }
    case .speechStarted, .speechEnded, .speaking, .bargeIn, .stopOverheard: break
    case .failed(let error):
      isListening = false
      micLevel = 0
      problem =
        switch error {
        case .microphoneDenied:
          "\(AppIdentity.name) can't use the microphone. Allow it in System Settings."
        case .noInputDevice: "No microphone found."
        case .modelNotInstalled: "The speech model isn't installed yet."
        case .engineFailed: "Speech recognition stopped working. Try turning the mic off and on."
        }
    }
  }
}

/// What the user can do in the bar and cards. The app connects these to the agent, voice and
/// windows; galleries and tests leave them empty.
@MainActor
public struct ShellActions {
  /// Return in the text field: a new task, a redirect, an answer or, with an empty field while
  /// paused, Continue.
  public var submit: (String) -> Void = { _ in }
  /// The user corrected what was heard. Teaches the words and does the right thing instead.
  public var correct: (_ heard: String, _ right: String) -> Void = { _, _ in }
  public var stop: () -> Void = {}
  public var resume: () -> Void = {}
  public var pause: () -> Void = {}
  public var minimize: () -> Void = {}
  /// ⌘D and the mic button.
  public var toggleVoice: () -> Void = {}
  public var toggleMute: () -> Void = {}
  public var focusTask: (TaskID) -> Void = { _ in }
  public var dismissReply: () -> Void = {}
  public var openProject: (UUID) -> Void = { _ in }
  public var cancelCountdown: (UUID) -> Void = { _ in }
  public var resolveBudget: (_ continuing: Bool) -> Void = { _ in }
  public var openSettings: () -> Void = {}
  /// Everything that was said and done before.
  public var openHistory: () -> Void = {}
  /// The user dragged the bar to a corner, or to any other spot.
  public var moved: (BarCorner, BarSpot?) -> Void = { _, _ in }
  /// The keyboard button: the field opens and the microphone goes off.
  public var typeInstead: () -> Void = {}
  /// Whether the text field has focus and text, so Esc clears focus instead of stopping (§2.15).
  public var draftFocusChanged: (_ hasDraft: Bool) -> Void = { _ in }

  public init() {}
}

/// Every state of the bar and cards, for screenshots. Each worker adds scenes in its own file.
public enum ShellUIGallery {
  public static var scenes: [GalleryScene] { BarGallery.scenes + CardGallery.scenes }
}
