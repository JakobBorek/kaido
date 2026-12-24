import AppKit
import SwiftUI
import Testing
import WingsuitCore

@testable import ShellUI

/// Records what the bar asks of its window and of the app.
@MainActor
final class BarRecorder: BarHost {
  var calls: [String] = []
  var cardsHaveControls = false
  let state = ShellState()
  private(set) var model: BarModel!

  init() {
    var actions = ShellActions()
    actions.submit = { [unowned self] in calls.append("submit \($0)") }
    actions.stop = { [unowned self] in calls.append("stop") }
    actions.pause = { [unowned self] in calls.append("pause") }
    actions.openHistory = { [unowned self] in calls.append("history") }
    actions.resume = { [unowned self] in calls.append("resume") }
    actions.minimize = { [unowned self] in calls.append("minimize") }
    actions.toggleVoice = { [unowned self] in calls.append("voice") }
    actions.toggleMute = { [unowned self] in calls.append("mute") }
    actions.typeInstead = { [unowned self] in calls.append("type") }
    actions.focusTask = { [unowned self] _ in calls.append("task") }
    actions.openSettings = { [unowned self] in calls.append("settings") }
    actions.draftFocusChanged = { [unowned self] in calls.append("draft \($0)") }
    model = BarModel(state: state, actions: actions)
    model.host = self
  }

  func takeKeyboard(inField: Bool) { calls.append(inField ? "take field" : "take") }
  func releaseKeyboard() { calls.append("release") }
  func focusCards(backwards: Bool) -> Bool {
    calls.append("cards")
    return cardsHaveControls
  }
  func performEditing(_ action: Selector) -> Bool {
    calls.append("edit \(action)")
    return true
  }
  func dragMoved() {}
  func dragEnded() {}

  func take() -> [String] {
    defer { calls = [] }
    return calls
  }

  func run(_ states: TaskState...) {
    state.tasks = states.enumerated().map {
      TaskSnapshot(title: "Task \($0.offset)", request: "", state: $0.element)
    }
    state.focusedTaskID = state.tasks.last?.id
  }
}

@MainActor
struct BarModelTests {
  private let bar = BarRecorder()
  private var model: BarModel { bar.model }
  private var state: ShellState { bar.state }

  // MARK: Return

  @Test func returnSendsTheDraftAndGivesTheKeyboardBackFirst() {
    model.beginTyping()
    model.draftChanged(to: "  open Safari \n")
    #expect(bar.take() == ["take field", "draft true"])
    model.submit()
    // The order matters: the agent's own keys may follow within milliseconds.
    #expect(bar.take() == ["draft false", "release", "submit open Safari"])
    #expect(state.draft.isEmpty && !model.isTyping)
  }

  @Test func returnInAnEmptyFieldContinuesOnlyWhenPaused() {
    model.beginTyping()
    model.submit()
    #expect(bar.take() == ["take field"], "nothing to send, nothing to continue")
    #expect(model.isTyping)
    bar.run(.paused(.userPaused))
    model.submit()
    #expect(bar.take() == ["release", "resume"])
  }

  @Test func returnWithTextWhilePausedSendsTheText() {
    bar.run(.paused(.userTookOver))
    model.beginTyping()
    model.draftChanged(to: "use Firefox instead")
    _ = bar.take()
    model.submit()
    #expect(bar.take() == ["draft false", "release", "submit use Firefox instead"])
  }

  @Test func onlySpacesCountAsEmpty() {
    bar.run(.paused(.userPaused))
    model.beginTyping()
    model.draftChanged(to: " \n ")
    model.submit()
    #expect(bar.calls.last == "resume")
  }

  // MARK: Focus

  @Test func leavingTheFieldKeepsTheDraft() {
    model.beginTyping()
    model.draftChanged(to: "half a tho")
    _ = bar.take()
    model.endTyping()
    #expect(bar.take() == ["draft false", "release"])
    #expect(state.draft == "half a tho")
    model.beginTyping()
    #expect(bar.take() == ["draft true", "take field"], "Esc belongs to the field again")
  }

  @Test func draftFocusIsReportedOnceAndOnlyWithText() {
    model.beginTyping()
    model.draftChanged(to: "a")
    model.draftChanged(to: "ab")
    model.draftChanged(to: "")
    model.draftChanged(to: "c")
    #expect(bar.calls == ["take field", "draft true", "draft false", "draft true"])
  }

  @Test func aClickElsewhereLeavesNothingToGiveBack() {
    model.beginTyping()
    model.draftChanged(to: "a")
    _ = bar.take()
    model.keyboardWasTaken()
    #expect(bar.take() == ["draft false"], "no release: the other window already has the keyboard")
    #expect(!model.isTyping && state.draft == "a")
    model.endTyping()
    #expect(bar.take().isEmpty)
  }

  @Test func tabGoesThroughEverythingAndAround() {
    bar.run(.paused(.userPaused), .acting, .paused(.userPaused))
    let ids = state.tasks.map(\.id)
    let order: [BarFocus] =
      [.field, .microphone, .resume, .stop, .history, .minimize] + ids.map { .chip($0) }
    #expect(model.focusOrder == order)
    model.beginTyping()
    for next in order.dropFirst() {
      model.moveFocus(backwards: false)
      #expect(model.focus == next)
    }
    model.moveFocus(backwards: false)
    #expect(model.isTyping, "no cards, so around to the field")
    model.moveFocus(backwards: true)
    #expect(model.focus == order.last)
  }

  @Test func tabContinuesIntoTheCards() {
    bar.cardsHaveControls = true
    model.focus(on: .minimize)
    _ = bar.take()
    model.moveFocus(backwards: false)
    #expect(bar.take() == ["cards"])
    #expect(model.focus == nil)
  }

  @Test func keysReachOnlyAFocusedButton() {
    #expect(!model.handle(BarKey.press), "nobody has the keyboard")
    model.beginTyping()
    #expect(!model.handle(BarKey.press), "the field handles its own keys")
    bar.run(.acting)
    model.focus(on: .pause)
    _ = bar.take()
    #expect(model.handle(BarKey.press))
    #expect(bar.take() == ["pause"])
    #expect(model.handle(BarKey.leave) && model.focus == nil)
    #expect(bar.take() == ["release"])
  }

  @Test func aButtonThatDisappearsGivesTheKeyboardBack() {
    bar.run(.acting)
    model.focus(on: .stop)
    _ = bar.take()
    bar.state.tasks = []
    model.press(.stop)
    #expect(bar.take() == ["stop", "release"])
  }

  // MARK: Shortcuts and buttons

  @Test func shortcuts() {
    #expect(model.handle(BarShortcut.toggleVoice) && model.handle(BarShortcut.openSettings))
    #expect(bar.take() == ["voice", "settings"])
    #expect(model.handle(BarShortcut.copy) && model.handle(BarShortcut.paste))
    #expect(bar.take() == ["edit copy:", "edit paste:"])
  }

  @Test func theMicrophoneButtonMutesOnlyWhatIsLive() {
    model.pressMicrophone()
    #expect(bar.take() == ["voice"], "off: turn voice on")
    state.isListening = true
    model.pressMicrophone()
    #expect(bar.take() == ["mute"])
    state.isMuted = true
    model.pressMicrophone()
    #expect(bar.take() == ["mute"], "muted: the same button unmutes")
    state.isListening = false
    bar.run(.paused(.userPaused))
    model.pressMicrophone()
    #expect(bar.take() == ["voice"], "paused: resumes and listens")
  }

  @Test func theIconSaysWhatAClickDoes() {
    #expect(model.iconHelp == "Talk to \(AppIdentity.name)")
    state.isListening = true
    #expect(model.iconHelp == "Mute")
    state.isMuted = true
    #expect(
      model.iconHelp == "Unmute"
        && model.whisper == "Muted. ⌥M or a click to talk")
    model.press(.field)
    #expect(model.isTyping && model.showsField, "the keyboard button leads to typing")
  }

  @Test func theIconListensWhileAQuestionWaits() {
    bar.run(.paused(.waitingForAnswer("Which one?")))
    #expect(state.phase == .paused)
    state.isListening = true
    #expect(state.phase == .listening)
    state.isMuted = true
    #expect(state.phase == .paused)
    state.isMuted = false
    bar.run(.paused(.userPaused))
    #expect(state.phase == .paused)
  }

  /// Keyboard, then the drop: back to the drop alone, and it stays that way.
  @Test func theIconLeavesTyping() {
    state.isListening = true
    model.press(.field)
    #expect(bar.take().contains("type") && model.showsField)
    // The app turns the microphone off while the user types.
    state.inputMode = .typing
    state.isListening = false
    state.draft = "half a sentence"
    #expect(model.iconHelp == "Talk instead")
    model.pressIcon()
    #expect(bar.take().contains("voice") && !model.isTyping)
    state.inputMode = .voice
    state.isListening = true
    #expect(!model.showsField, "even with something typed")
    model.pressIcon()
    #expect(!model.showsField && bar.take() == ["mute"])
    model.press(.field)
    #expect(model.showsField && state.draft == "half a sentence", "it was kept")
  }

  @Test func theIconKeepsItsPlaceBetweenTheButtons() {
    #expect(model.compactButtons.leading == [.field, .history])
    #expect(model.compactButtons.trailing == [.minimize])
    bar.run(.acting)
    #expect(model.compactButtons.trailing == [.minimize], "nothing moves while it works")
    state.corner = .topLeft
    #expect(model.compactButtons.leading.isEmpty, "it stays in the corner")
    #expect(model.compactButtons.trailing == [.field, .history, .minimize])
    state.corner = .topRight
    #expect(model.compactButtons.trailing.isEmpty)
    #expect(model.compactButtons.leading == [.field, .history, .minimize])
  }

  @Test func oneButtonPausesAndGoesOn() {
    #expect(model.lineActions.isEmpty && !model.showsLine)
    bar.run(.thinking)
    #expect(model.lineActions == [.pause] && model.isWorking && model.showsLine)
    model.press(.pause)
    #expect(bar.take() == ["pause"])
    bar.run(.paused(.userPaused))
    #expect(model.lineActions == [.resume, .stop] && !model.isWorking && model.showsLine)
    #expect(model.whisper == "Paused")
    // The user clicks around. It goes on by itself, so it looks as if it were working.
    bar.run(.paused(.userTookOver))
    #expect(model.lineActions == [.pause] && model.isWorking)
    #expect(model.whisper == "Waiting for you")
    bar.run(.finished(summary: "Done"))
    #expect(!model.showsLine)
  }

  /// "It bugs left and right": the buttons come and go, and the drop stays where it is.
  @Test func theDropNeverMoves() {
    for corner in [BarCorner.topLeft, .topCenter, .topRight] {
      state.corner = corner
      let sizes = [false, true].map { isHovering in
        let host = NSHostingView(
          rootView: BarPill(model: model, isHovering: .constant(isHovering)))
        return host.fittingSize
      }
      #expect(sizes[0] == sizes[1], "\(corner)")
      #expect(sizes[0].width == sizes[0].height && sizes[0].width == BarMetrics().barHeight)
    }
  }

  /// Every step on the way, not only the ends: a red mark that's fastened to the drop, in pixels.
  @Test func theDropStaysWhileThePillOpens() throws {
    for corner in [BarCorner.topLeft, .topCenter, .topRight] {
      state.corner = corner
      let places = try stride(from: 0.0, through: 1.0, by: 0.1).map { open in
        let row = PillRow(
          open: open, model: model, isHovering: false,
          recordingDot: Color(red: 1, green: 0, blue: 0).frame(width: 10, height: 10))
        let renderer = ImageRenderer(
          content: row.frame(width: 500, height: 60).background(.white))
        renderer.scale = 2
        let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        var (sum, count) = (0.0, 0.0)
        for x in 0..<bitmap.pixelsWide {
          for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
            guard let color = bitmap.colorAt(x: x, y: y) else { continue }
            if color.redComponent - color.blueComponent > 0.6 {
              (sum, count) = (sum + Double(x), count + 1)
            }
          }
        }
        try #require(count > 100, "the mark is there")
        return sum / count
      }
      let (least, most) = (try #require(places.min()), try #require(places.max()))
      #expect(most - least < 1, "\(corner): \(places)")
    }
  }

  @Test func ownWordsStayHiddenUnlessWanted() {
    state.said = "how is the weather"
    bar.run(.thinking)
    #expect(model.userWords == nil)
    state.showsOwnWords = true
    #expect(model.userWords == "how is the weather")
  }

  @Test func quickStepsStayLongEnoughToRead() {
    var line = CalmLine()
    let start = MonotonicTime(nanoseconds: 5_000_000_000)
    #expect(line.wait(for: "Thinking", at: start) == .zero, "the first one is there at once")
    line.show("Thinking", at: start)
    #expect(line.wait(for: "Thinking", at: start) == .zero)
    #expect(line.wait(for: "Opening Safari", at: start + .milliseconds(100)) == .milliseconds(420))
    #expect(line.wait(for: "Clicking Play", at: start + .seconds(1)) == .zero)
  }

  @Test func everyButtonDoesItsJob() {
    bar.run(.acting, .paused(.userPaused))
    model.press(.resume)
    model.press(.stop)
    model.press(.minimize)
    model.press(.history)
    model.press(.chip(state.tasks[0].id))
    #expect(bar.take() == ["resume", "stop", "minimize", "history", "task"])
  }

  // MARK: What the field shows

  @Test func speechTakesOverUnlessTheUserIsTyping() {
    #expect(model.fieldContent == .placeholder)
    state.draft = "half"
    #expect(model.fieldContent == .draft)
    state.transcript = TranscriptUpdate(utterance: 1, stableText: "", volatileText: "open")
    #expect(model.fieldContent == .transcript)
    model.beginTyping()
    #expect(model.fieldContent == .draft, "never hide what's being typed")
    state.draft = ""
    #expect(model.fieldContent == .transcript)
    state.transcript = TranscriptUpdate(utterance: 2, stableText: "")
    #expect(model.fieldContent == .placeholder)
    state.transcript = nil
    state.draft = "half"
    model.endTyping()
    #expect(model.fieldContent == .draft, "the draft is back after speech")
  }

  // MARK: Chips

  @Test func oneTaskNeedsNoChip() {
    bar.run(.acting)
    #expect(model.chips.isEmpty)
    bar.run(.acting, .thinking)
    #expect(model.chips.count == 2)
    bar.run(.finished(summary: "Done"), .stopped(.stopButton), .acting)
    #expect(model.chips.isEmpty, "finished tasks don't count")
    bar.run(.failed("No"), .finished(summary: "Done"))
    #expect(model.chips.isEmpty)
  }

  @Test func aRunningTaskBehindAFinishedOneKeepsItsChip() {
    bar.run(.acting, .finished(summary: "Done"))
    #expect(model.chips.map(\.id) == [state.tasks[0].id], "the only way back to it")
  }
}

/// "I'm directly asking the AI for an answer, but it doesn't react."
@MainActor @Suite struct ConversationTests {
  @Test func theAnswerIsShownUnderTheQuestion() {
    let state = ShellState()
    state.showsOwnWords = true
    let model = BarModel(state: state, actions: ShellActions())
    state.inputMode = .voice
    func say(_ text: String, isFinal: Bool) {
      state.apply(.voice(.transcript(.init(utterance: 1, stableText: text, isFinal: isFinal))))
    }
    say("how is", isFinal: false)
    say("how is", isFinal: false)
    #expect(model.liveWords == "how is" && model.userWords == "how is")
    say("how is the weather", isFinal: true)
    #expect(model.liveWords == nil, "the words are no longer live")
    var task = TaskSnapshot(title: "Weather", request: "Weather", state: .thinking)
    state.apply(.taskAdded(task))
    #expect(model.userWords == "how is the weather" && model.speech == nil)
    #expect(model.whisper == "Got it, on it now" || model.whisper == "Thinking")
    state.apply(.reply(task.id, Reply(text: "Sunny, 21 degrees.")))
    task.state = .finished(summary: "Sunny, 21 degrees.")
    state.apply(.taskChanged(task))
    #expect(model.speech == "Sunny, 21 degrees.")
    #expect(model.userWords == "how is the weather", "it's clear what the answer is about")
    #expect(model.speechTime != nil)
    say("someone else in the room", isFinal: false)
    #expect(model.speech == "Sunny, 21 degrees.", "talking doesn't hide the answer")
    model.dismissSpeech()
    #expect(state.said == nil)
  }

  /// "The box that answers you just doesn't disappear after some time."
  @Test func anAnswerGoesByItselfAndDoesNotComeBack() throws {
    let state = ShellState()
    var actions = ShellActions()
    actions.dismissReply = { state.reply = nil }
    let model = BarModel(state: state, actions: actions)
    var task = TaskSnapshot(title: "Weather", request: "Weather", state: .thinking)
    state.apply(.taskAdded(task))
    state.apply(.reply(task.id, Reply(text: "Sunny, 21 degrees.")))
    #expect(model.speechTime == nil, "it's still at work")
    task.state = .finished(summary: "Sunny, 21 degrees.")
    state.apply(.taskChanged(task))
    let short = try #require(model.speechTime)
    #expect(short <= .seconds(5))
    #expect(model.passingResult == nil, "the answer is there already")
    model.dismissSpeech()
    #expect(model.speech == nil && model.whisper.isEmpty, "not once more as a small line")
    state.apply(.reply(task.id, Reply(text: String(repeating: "word ", count: 400))))
    #expect(try #require(model.speechTime) <= .seconds(30))
  }

  @Test func aResultWithoutAnAnswerIsNewsForAMoment() throws {
    let state = ShellState()
    let model = BarModel(state: state, actions: ShellActions())
    var task = TaskSnapshot(title: "Safari", request: "Safari", state: .acting)
    state.apply(.taskAdded(task))
    #expect(model.passingResult == nil)
    task.state = .finished(summary: "Opened Safari")
    state.apply(.taskChanged(task))
    #expect(model.whisper == "Opened Safari")
    model.resultWasSeen(try #require(model.passingResult))
    #expect(model.whisper.isEmpty && model.passingResult == nil)
  }

  @Test func itSaysThatMacOSIsAsking() {
    let state = ShellState()
    let model = BarModel(state: state, actions: ShellActions())
    state.isWaitingForKeychain = true
    #expect(model.speech?.contains("Always Allow") == true && model.speechTime == nil)
    state.isWaitingForKeychain = false
    #expect(model.speech == nil)
  }

  @Test func aQuestionStaysUntilItsAnswered() {
    let state = ShellState()
    let model = BarModel(state: state, actions: ShellActions())
    state.apply(.question(TaskID(), "What should I write?"))
    #expect(model.speech == "What should I write?" && model.speechTime == nil)
  }

  @Test func wordsForSomebodyElseDisappear() {
    let state = ShellState()
    let model = BarModel(state: state, actions: ShellActions())
    state.inputMode = .voice
    state.apply(
      .voice(.transcript(.init(utterance: 1, stableText: "pass the salt", isFinal: true))))
    var task = TaskSnapshot(title: "Salt", request: "Salt", state: .thinking)
    state.apply(.taskAdded(task))
    task.state = .finished(summary: "")
    state.apply(.taskChanged(task))
    #expect(model.userWords == nil && model.speech == nil && model.whisper.isEmpty)
  }
}

/// "It changes words way too quickly … the box gets smaller and bigger and wider and taller."
@Suite struct SteadyWordsTests {
  private func shown(_ guesses: [String]) -> [String] {
    var words = SteadyWords()
    return guesses.map { guess in
      words.hear(TranscriptUpdate(utterance: 1, stableText: "", volatileText: guess))
      return words.text
    }
  }

  /// Written down from the real recognizer, one reading every 0.2 s.
  private static let readings = [
    "Please.", "Please.", "Please open.", "Please open the", "Please open the bra.",
    "Please open the browser.", "Please open the browser and", "Please open the browser and look.",
    "Please open the browser and look for a", "Please open the browser and look for a trick.",
    "Please open the browser and look for a train.",
    "Please open the browser and look for a train to be",
    "Please open the browser and look for a train to VN.",
    "Please open the browser and look for a train to Vienna that",
    "Please open the browser and look for a train to Vienna that leads to the case.",
    "Please open the browser and look for a train to Vienna that leaves",
    "Please open the browser and look for a train to Vienna that leaves tomorrow.",
  ]

  @Test func wordsShowAtOnceOneAfterTheOther() {
    let seen = shown(Self.readings).map { $0.split(separator: " ").map(String.init) }
    var changes = 0
    for (index, reading) in Self.readings.enumerated() where index > 0 {
      let (before, now) = (seen[index - 1], seen[index])
      #expect(now.count >= before.count, "nothing that was shown goes away")
      #expect(now.count <= before.count + 2, "no lumps")
      #expect(reading.split(separator: " ").count - now.count <= 4, "no waiting")
      changes += zip(before, now).count { $0 != $1 }
    }
    #expect(changes <= 1, "what's shown keeps still")
    #expect(!seen.joined().contains { ["bra", "trick", "VN", "be"].contains($0) }, "no guesses")
  }

  @Test func aNewSentenceStartsEmptyAndTheFinalTextCounts() {
    #expect(shown(["send it", "send it"]).last == "send it", "a pause: the last word is over")
    #expect(shown(["sent it to", "send it to him"]).last == "send it to")
    var words = SteadyWords()
    words.hear(TranscriptUpdate(utterance: 1, stableText: "Hey Kaido, stop now", isFinal: true))
    #expect(words.shown.count == 4)
    words.hear(TranscriptUpdate(utterance: 2, stableText: "", volatileText: "next"))
    #expect(words.text.isEmpty)
  }

  /// The box keeps its width while somebody speaks, and never gets shorter.
  @Test @MainActor func theBoxOnlyGrowsDownwards() {
    let state = ShellState()
    state.showsOwnWords = true
    state.inputMode = .voice
    let model = BarModel(state: state, actions: ShellActions())
    let sentence =
      "Please open the browser and look for a train to Vienna that leaves tomorrow morning at eight"
    var sizes: [CGSize] = []
    let words = sentence.split(separator: " ")
    for count in 1...words.count {
      let guess = words.prefix(count).joined(separator: " ")
      for _ in 0..<2 {
        state.apply(.voice(.transcript(.init(utterance: 1, stableText: "", volatileText: guess))))
      }
      let renderer = ImageRenderer(content: SpeechPill(model: model, words: model.userWords))
      renderer.proposedSize = ProposedViewSize(width: 420, height: 900)
      sizes.append(renderer.nsImage?.size ?? .zero)
    }
    #expect(Set(sizes.map(\.width)) == [420])
    #expect(sizes.map(\.height) == sizes.map(\.height).sorted())
    #expect(sizes.last!.height > sizes[0].height)
  }
}
