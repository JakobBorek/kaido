import AppKit
import Observation
import WingsuitCore

/// The parts of the bar that can hold the keyboard.
enum BarFocus: Hashable {
  case field, microphone, resume, stop, minimize
  case chip(TaskID)
}

/// What the bar needs from its window. The panel controller does this for real.
@MainActor
protocol BarHost: AnyObject {
  /// Makes the panel key. `inField` puts the caret in the text field.
  func takeKeyboard(inField: Bool)
  /// Gives the keyboard back to the app that had it.
  func releaseKeyboard()
  /// Moves on to the cards' controls. False when there are none.
  func focusCards(backwards: Bool) -> Bool
  /// Sends a text command such as copy to whatever has the caret or selection.
  func performEditing(_ action: Selector) -> Bool
  /// The pointer moved, or let go, while dragging the bar.
  func dragMoved()
  func dragEnded()
}

/// What the bar does with keys and clicks, apart from any window or view.
@MainActor
@Observable
final class BarModel {
  let state: ShellState
  @ObservationIgnored let actions: ShellActions
  @ObservationIgnored weak var host: (any BarHost)?

  /// Nil while the user's app has the keyboard.
  private(set) var focus: BarFocus?
  /// The ring around a button shows only when the user got there with Tab.
  var focusedControl: BarFocus? { focus == .field ? nil : focus }
  var isTyping: Bool { focus == .field }

  @ObservationIgnored private(set) var lastKeystroke = MonotonicTime.now()
  /// From the top of the pill to the bottom of the last card.
  @ObservationIgnored var height = DesignTokens.Size.barHeight
  @ObservationIgnored private var reportedDraftFocus = false

  init(state: ShellState, actions: ShellActions) {
    self.state = state
    self.actions = actions
  }

  // MARK: What's shown

  enum FieldContent: Equatable {
    case placeholder, draft, transcript
  }

  /// Speech takes the field over, except while the user has text in it and is typing.
  /// The field is out of sight until someone wants to type: with the microphone off or not allowed, or
  /// after a click on the keyboard button.
  var showsField: Bool {
    state.inputMode == .typing || isTyping || (!state.draft.isEmpty && !isDraftAside)
  }
  /// The user went back to talking. What they had typed waits for the next time the field opens.
  private(set) var isDraftAside = false

  /// The user's own words: live while they speak, then the request that's being answered.
  var userWords: String? {
    if let live = liveWords { return live }
    guard let said = state.said, !said.isEmpty else { return nil }
    let isBusy = state.focusedTask.map { !$0.state.isTerminal } ?? false
    return isBusy || speech != nil ? said : nil
  }

  /// In the field, live speech is in the field itself.
  var liveWords: String? {
    guard !showsField, state.transcript != nil, !state.steadyWords.text.isEmpty else { return nil }
    return state.steadyWords.text
  }

  /// What the app says to the user right now.
  var speech: String? {
    guard state.phase != .needsReview else { return nil }
    if state.isWaitingForKeychain {
      return
        "macOS wants to know whether \(AppIdentity.name) may use your API key. It asks after every update. Type your **Mac password** in its window and choose **Always Allow**."
    }
    if let question = state.question { return question.text }
    if let problem = state.problem { return problem }
    guard let reply = state.reply?.text, !reply.isEmpty else { return nil }
    return reply
  }

  func dismissSpeech() {
    state.said = nil
    if state.problem != nil { state.problem = nil } else { actions.dismissReply() }
  }

  /// Whatever is dropped on the bar answers the open question, or belongs to what comes next.
  func drop(_ files: [URL]) -> Bool {
    guard let words = DroppedFiles.words(for: files, isAnswer: state.question != nil) else {
      return false
    }
    actions.submit(words)
    return true
  }

  /// How long an answer stays: enough to look over and read it. Questions and problems stay.
  var speechTime: Duration? {
    guard !state.isWaitingForKeychain, state.question == nil, state.problem == nil,
      let reply = state.reply?.text
    else {
      return nil
    }
    return .seconds(min(90, max(8, 6 + Double(reply.count) * 0.09)))
  }

  /// One short line under the icon: what's happening.
  var whisper: String {
    if state.phase == .needsReview || state.isDictating { return state.statusLine }
    if let task = state.focusedTask, !task.state.isTerminal {
      switch task.state {
      case .thinking where task.statusLine.isEmpty: return "Got it, on it now"
      case .thinking, .acting: return task.statusLine.isEmpty ? "Working" : task.statusLine
      default: return state.statusLine
      }
    }
    return state.isMuted && state.isListening ? "Muted. ⌥M or a click to talk" : state.statusLine
  }

  /// What a click on the icon does.
  var iconHelp: String {
    if showsField { return "Talk instead" }
    if state.showsContinue, state.question == nil { return "Continue" }
    return state.isListening && !state.isMuted ? "Mute" : "Talk to \(AppIdentity.name)"
  }

  var fieldContent: FieldContent {
    if let text = state.transcript?.text, !text.isEmpty, !(isTyping && !state.draft.isEmpty) {
      return .transcript
    }
    return state.draft.isEmpty ? .placeholder : .draft
  }

  var chips: [TaskSnapshot] {
    Self.chips(for: state.tasks, focused: state.focusedTask?.id)
  }

  /// One chip per task that isn't finished. A single task needs none, unless the bar is showing
  /// another, finished one and there would be no way back.
  static func chips(for tasks: [TaskSnapshot], focused: TaskID?) -> [TaskSnapshot] {
    let open = tasks.filter { !$0.state.isTerminal }
    if open.count == 1, open.first?.id == focused { return [] }
    return open
  }

  /// Everything Tab stops at, in reading order.
  var focusOrder: [BarFocus] {
    var order: [BarFocus] = [.field, .microphone]
    if state.showsContinue { order.append(.resume) }
    if state.showsStop { order.append(.stop) }
    order.append(.minimize)
    return order + chips.map { .chip($0.id) }
  }

  /// The buttons around the icon while the field is hidden. The icon never moves away from the pointer:
  /// in the middle it has them on both sides, and in a corner it stays in the corner.
  var compactButtons: (leading: [BarFocus], trailing: [BarFocus]) {
    let work: [BarFocus] =
      (state.showsContinue ? [.resume] : []) + (state.showsStop ? [.stop] : [])
    return switch state.side {
    case .topCenter: ([.field], work + [.minimize])
    case .topLeft: ([], [.field] + work + [.minimize])
    case .topRight: ([.field] + work + [.minimize], [])
    }
  }

  // MARK: Typing

  /// The sentence that's being corrected.
  private(set) var correcting: String?

  func beginTyping() {
    isDraftAside = false
    lastKeystroke = .now()
    setFocus(.field)
    host?.takeKeyboard(inField: true)
  }

  /// The draft stays. It's only cleared when it's sent.
  func endTyping() {
    if correcting != nil {
      correcting = nil
      state.draft = ""
    }
    guard focus != nil else { return }
    setFocus(nil)
    host?.releaseKeyboard()
  }

  /// The keyboard went elsewhere, e.g. the user clicked another window. Nothing to give back.
  func keyboardWasTaken() {
    setFocus(nil)
  }

  func draftChanged(to text: String) {
    lastKeystroke = .now()
    if state.draft != text { state.draft = text }
    reportDraftFocus()
  }

  /// What was heard moves into the field, to be put right.
  func correctHeard() {
    guard !showsField, let heard = state.heard, state.phase != .needsReview else { return }
    correcting = heard
    actions.typeInstead()
    state.draft = heard
    beginTyping()
  }

  /// Return: sends the text, or continues a paused task when there's none.
  func submit() {
    let text = state.draft.trimmingCharacters(in: .whitespacesAndNewlines)
    if let heard = correcting {
      correcting = nil
      state.draft = ""
      endTyping()
      // Back to talking, which is what was going on.
      pressMicrophone()
      if !text.isEmpty, text != heard { actions.correct(heard, text) }
      return
    }
    if text.isEmpty {
      guard state.showsContinue else { return }
      endTyping()
      actions.resume()
      return
    }
    state.draft = ""
    // First: the agent may type within milliseconds, and its keys must reach the user's app.
    endTyping()
    actions.submit(text)
  }

  // MARK: Keys

  func handle(_ shortcut: BarShortcut) -> Bool {
    switch shortcut {
    case .toggleVoice: actions.toggleVoice()
    case .openSettings: actions.openSettings()
    case .selectAll, .copy, .cut, .paste, .undo, .redo:
      guard let action = shortcut.editingAction else { return false }
      return host?.performEditing(action) ?? false
    }
    return true
  }

  /// Keys while a button has the ring. In the field, the text view handles them.
  func handle(_ key: BarKey) -> Bool {
    guard let control = focusedControl else { return false }
    switch key {
    case .next: moveFocus(backwards: false)
    case .previous: moveFocus(backwards: true)
    case .press: press(control)
    case .leave: endTyping()
    }
    return true
  }

  func moveFocus(backwards: Bool) {
    let order = focusOrder
    let current = focus.flatMap { order.firstIndex(of: $0) }
    let next = current.map { $0 + (backwards ? -1 : 1) } ?? (backwards ? order.count - 1 : 0)
    if order.indices.contains(next) {
      focus(on: order[next])
    } else if host?.focusCards(backwards: backwards) == true {
      setFocus(nil)
    } else {
      focus(on: backwards ? order[order.count - 1] : .field)
    }
  }

  func focus(on target: BarFocus) {
    setFocus(target)
    host?.takeKeyboard(inField: target == .field)
  }

  // MARK: Buttons

  func press(_ control: BarFocus) {
    switch control {
    case .field:
      beginTyping()
      actions.typeInstead()
    case .microphone: pressMicrophone()
    case .resume:
      endTyping()
      actions.resume()
    case .stop: actions.stop()
    case .minimize: actions.minimize()
    case .chip(let id): actions.focusTask(id)
    }
    // The button just pressed may be gone now, and the ring with it.
    if let focus, !focusOrder.contains(focus) { endTyping() }
  }

  /// A click on the drop. With the field open it goes back to talking: the field closes, the drop is alone
  /// again, and it stays that way until somebody wants to type.
  func pressIcon() {
    guard showsField else {
      // Paused by a click on the screen: a click on the drop goes on.
      if state.showsContinue, state.question == nil { return actions.resume() }
      return pressMicrophone()
    }
    isDraftAside = true
    endTyping()
    if state.inputMode == .typing || !state.isListening {
      actions.toggleVoice()
    } else if state.isMuted {
      actions.toggleMute()
    }
  }

  /// While the microphone is live, its button mutes and unmutes. Otherwise it turns voice on, which
  /// also continues a paused task (§2.21a).
  func pressMicrophone() {
    if state.isListening { actions.toggleMute() } else { actions.toggleVoice() }
  }

  // MARK: Private

  private func setFocus(_ new: BarFocus?) {
    if focus != new { focus = new }
    reportDraftFocus()
  }

  private func reportDraftFocus() {
    let hasDraft = isTyping && !state.draft.isEmpty
    guard hasDraft != reportedDraftFocus else { return }
    reportedDraftFocus = hasDraft
    actions.draftFocusChanged(hasDraft)
  }
}
