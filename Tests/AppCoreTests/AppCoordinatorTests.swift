import AppKit
import Foundation
import Agent
import Safety
import ShellUI
import Testing
import WingsuitCore
import WingsuitMocks
@testable import AppCore

@MainActor
private final class Windows: AppWindows {
  let state = ShellState()
  var actions = ShellActions()
  var setup = 0
  var dock = false
  func install(actions: ShellActions) { self.actions = actions }
  func showBar() {
    state.isVisible = true
    shown()
  }
  /// Looks at the app at the moment its first window appears.
  var shown: () -> Void = {}
  /// How often it came back by itself, without taking the keyboard.
  var returns = 0
  func returnBar() {
    returns += 1
    showBar()
  }
  func hideBar() { state.isVisible = false }
  /// Behind something, or taken off the screen by macOS.
  var isCovered = false
  var isBarInSight: Bool { state.isVisible && !isCovered }
  func showOnboarding() { setup += 1 }
  var settingsOpened = 0
  var logsOpened = 0
  func openSettings() { settingsOpened += 1 }
  var pages: [OwnPage] = []
  func openPage(_ page: OwnPage) { pages.append(page) }
  var projectsOpened: [UUID?] = []
  func openProject(_ id: UUID?) { projectsOpened.append(id) }
  var history: [ChatTranscript]?
  func openHistory(_ recent: [ChatTranscript]) { history = recent }
  func openLogFolder() { logsOpened += 1 }
  func showDockIcon(_ visible: Bool) { dock = visible }
}

@MainActor
private final class Rig {
  let windows = Windows()
  let keys = MockHotkeys()
  let agent: MockAgentController
  let trainer = MockLearningTrainer()
  let dependencies: AgentDependencies
  let voice = MockVoice()
  let permissions = MockPermissions.allGranted()
  let log = MockActionLog()
  let sounds = MockSoundPlayer()
  let app: AppCoordinator
  var state: ShellState { windows.state }

  init(ready: Bool = true, voiceOnStart: Bool = true, learning: Bool = false) {
    var settings = WingsuitSettings()
    settings.hasCompletedOnboarding = ready
    settings.voiceOnStart = voiceOnStart
    settings.isLearningEnabled = learning
    settings.spokenReplies = true
    var d = AgentDependencies.mock(settings: settings)
    d.voice = voice
    d.permissions = permissions
    d.recorder = MockEpisodeRecorder(isEnabled: learning)
    d.log = log
    d.sounds = sounds
    dependencies = d
    agent = MockAgentController(events: d.events)
    app = AppCoordinator(
      dependencies: d, agent: agent, hotkeys: keys, learning: trainer, windows: windows)
  }

  func wait(_ condition: () -> Bool, at location: SourceLocation = #_sourceLocation) async {
    // Only a limit. The main thread is busy when every module's tests run at once.
    let end = ContinuousClock.now + .seconds(30)
    while !condition() && ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(1)) }
    #expect(condition(), sourceLocation: location)
  }
}

@MainActor
@Suite struct AppCoordinatorTests {
  @Test func shortcutTable() {
    for bits in 0..<64 {
      func bit(_ index: Int) -> Bool { bits & (1 << index) != 0 }
      let decision = ShortcutDecision.decide(
        blocked: bit(0), ready: bit(1), visible: bit(2),
        hasTask: bit(3), wantsVoice: bit(4), microphone: bit(5))
      switch decision {
      case .ignore: #expect(bit(0))
      case .show(let mode):
        #expect(
          !bit(0) && !bit(2), "what can't be seen is shown, also while something is being done")
        #expect((mode == .voice) == (bit(4) && bit(5)))
      case .minimize: #expect(!bit(0) && bit(2) && !bit(3))
      case .stopAndMinimize: #expect(!bit(0) && bit(2) && bit(3))
      }
    }
  }

  @Test func firstLaunchAndMissingMicrophoneDoNotRequestPermissions() async {
    let first = Rig(ready: false)
    first.app.start()
    first.app.start()
    #expect(first.windows.setup == 1)
    #expect(first.dependencies.session.suspended && !first.state.isVisible)
    #expect(first.permissions.requested.value.isEmpty)
    await first.app.shutdown()

    let rig = Rig()
    rig.permissions.set(.microphone, to: .denied)
    rig.keys.taken[.optionUp] = "Another app"
    rig.app.start()
    #expect(rig.keys.registered[.toggleBar] == .controlOptionUp)
    rig.keys.press(.toggleBar)
    #expect(rig.state.inputMode == .typing && !rig.voice.isListening)
    #expect(rig.keys.registered[.toggleVoice] != nil)
    rig.keys.press(.toggleBar)
    #expect(rig.keys.registered[.toggleVoice] == nil)
    await rig.app.shutdown()
    #expect(rig.keys.registered.isEmpty)
  }

  /// "Quit Kaido" comes from within a task, and until that's over no other one gets the main thread. The way out waited for one, forever.
  @Test func leavingNeedsNothingFromTheMainThread() async {
    let rig = Rig()
    rig.app.start()
    rig.app.openBar()
    await rig.wait { rig.state.isListening }
    let rest = rig.app.leave()
    #expect(!rig.state.isVisible && rig.keys.registered.isEmpty, "gone at once")
    #expect(Self.ends(rest))
  }

  /// Holds on to the main thread until it's over.
  private static func ends(_ work: @escaping @Sendable () async -> Void) -> Bool {
    let done = DispatchSemaphore(value: 0)
    Task.detached {
      await work()
      done.signal()
    }
    return done.wait(timeout: .now() + 10) == .success
  }

  /// "Kaido should always be in the front, unless you say hide. Then: hey Kaido, show again, or the shortcut."
  @Test func itGoesOnlyWhenItsSentAwayAndComesWhenItsCalled() async {
    let rig = Rig()
    rig.app.start()
    rig.app.openBar()
    await rig.wait { rig.state.isListening }
    #expect(!rig.dependencies.settings.current.listensForName)
    rig.dependencies.events.send(.hideRequested)
    // Whoever says "hide" can say "show", too, whatever is chosen in Settings.
    await rig.wait { !rig.state.isVisible && rig.voice.waitsForName.value }
    rig.app.set(.screenLocked, active: true)
    await rig.wait { !rig.voice.waitsForName.value }
    rig.app.set(.screenLocked, active: false)
    await rig.wait { rig.voice.waitsForName.value }
    #expect(!rig.state.isVisible, "sent away is sent away")
    rig.dependencies.events.send(.voice(.called))
    await rig.wait { rig.state.isVisible && rig.voice.isListening }
    // Put away by hand, it only listens for its name when that's switched on.
    rig.keys.press(.toggleBar)
    await rig.wait {
      !rig.state.isVisible && !rig.voice.isListening && !rig.voice.waitsForName.value
    }
    await rig.app.shutdown()
  }

  /// The way it was found: a project was finished behind the lock screen, and nobody ever heard of it.
  @Test func newsWaitUntilSomebodyIsThere() async {
    let rig = Rig()
    rig.app.start()
    rig.app.openBar()
    await rig.wait { rig.state.isListening }
    rig.app.set(.screenLocked, active: true)
    await rig.wait { !rig.state.isVisible }
    rig.app.showNews("Big Clock is finished.")
    #expect(!rig.state.isVisible && rig.state.reply == nil)
    rig.app.set(.screenLocked, active: false)
    await rig.wait { rig.state.isVisible && rig.state.reply?.text == "Big Clock is finished." }

    // It comes for that even when the bar was closed before, and only once.
    rig.state.reply = nil
    rig.app.minimize()
    rig.app.set(.sleep, active: true)
    rig.app.showNews("The shop is finished.")
    rig.app.set(.sleep, active: false)
    await rig.wait { rig.state.isVisible && rig.state.reply?.text == "The shop is finished." }
    rig.state.reply = nil
    rig.app.minimize()
    rig.app.set(.sleep, active: true)
    rig.app.set(.sleep, active: false)
    #expect(!rig.state.isVisible)

    // Sent away with "hide", it stays away. They hear it when they call.
    rig.app.openBar()
    await rig.wait { rig.state.isVisible && rig.state.isListening }
    rig.dependencies.events.send(.hideRequested)
    await rig.wait { !rig.state.isVisible }
    rig.app.showNews("The game is finished.")
    #expect(!rig.state.isVisible && rig.state.reply == nil)
    rig.app.openBar()
    await rig.wait { rig.state.isVisible && rig.state.reply?.text == "The game is finished." }
    await rig.app.shutdown()
  }

  @Test func afterTheLockScreenItsThereAgain() async {
    let rig = Rig()
    rig.app.start()
    rig.app.openBar()
    await rig.wait { rig.state.isListening }
    for interruption in [AppCoordinator.Interruption.screenLocked, .screensAsleep] {
      rig.app.set(interruption, active: true)
    }
    await rig.wait { !rig.state.isVisible && !rig.voice.isListening }
    rig.app.set(.screensAsleep, active: false)
    #expect(!rig.state.isVisible, "still locked")
    rig.app.set(.screenLocked, active: false)
    await rig.wait { rig.state.isVisible && rig.state.isListening }
    #expect(rig.windows.returns == 1)

    // With the microphone off it stays off, and what was closed stays closed.
    rig.app.toggleVoice()
    await rig.wait { !rig.voice.isListening }
    rig.app.set(.sleep, active: true)
    rig.app.set(.sleep, active: false)
    #expect(rig.state.isVisible && rig.windows.returns == 2 && !rig.voice.isListening)
    rig.app.minimize()
    rig.app.set(.sleep, active: true)
    rig.app.set(.sleep, active: false)
    #expect(!rig.state.isVisible && rig.windows.returns == 2)
    await rig.app.shutdown()
  }

  /// Out of sight the shortcut always brings it back, also in the middle of a task. The next press stops.
  @Test func theShortcutShowsWhatCantBeSeen() async {
    let rig = Rig()
    rig.app.start()
    rig.app.openBar()
    rig.windows.isCovered = true
    rig.windows.shown = { rig.windows.isCovered = false }
    rig.keys.press(.toggleBar)
    #expect(rig.windows.isBarInSight)
    rig.windows.actions.submit("sort my downloads")
    await rig.wait { rig.state.tasks.contains { !$0.state.isTerminal } }
    rig.dependencies.events.send(.hideRequested)
    await rig.wait { !rig.state.isVisible }
    rig.keys.press(.toggleBar)
    #expect(rig.state.isVisible && !rig.agent.calls.value.contains(.stop(nil, .hotkey)))
    rig.keys.press(.toggleBar)
    await rig.wait { rig.agent.calls.value.contains(.stop(nil, .hotkey)) }
    #expect(!rig.state.isVisible)
    await rig.app.shutdown()
  }

  @Test func itOpensWhereItBelongsWhereverItWasDragged() async {
    let rig = Rig()
    rig.app.start()
    rig.app.openBar()
    #expect(rig.state.corner == .topCenter && rig.state.spot == nil)
    (rig.state.corner, rig.state.spot) = (.topLeft, BarSpot(x: 0.1, y: 0.7))
    rig.app.applySettings(rig.dependencies.settings.current)
    #expect(rig.state.spot != nil, "it stays where it was dragged while it's open")
    rig.app.minimize()
    rig.app.openBar()
    #expect(rig.state.corner == .topCenter && rig.state.spot == nil)
    await rig.app.shutdown()
  }

  @Test func heyKaidoOpensItOnlyForWhoWantsThat() async {
    let rig = Rig()
    rig.app.start()
    rig.dependencies.events.send(.voice(.called))
    // Once what came after it has arrived, it has been heard, too.
    rig.dependencies.events.send(.voice(.muted(true)))
    await rig.wait { rig.state.isMuted }
    rig.dependencies.events.send(.voice(.muted(false)))
    await rig.wait { !rig.state.isMuted }
    #expect(!rig.state.isVisible && !rig.voice.waitsForName.value)

    rig.dependencies.settings.update { $0.listensForName = true }
    await rig.wait { rig.voice.waitsForName.value }
    rig.dependencies.events.send(.voice(.called))
    await rig.wait { rig.state.isVisible && rig.voice.isListening }
    rig.app.minimize()
    await rig.wait { !rig.voice.isListening && rig.voice.waitsForName.value }
    // Nobody is listened to behind a locked screen.
    rig.app.set(.screenLocked, active: true)
    await rig.wait { !rig.voice.waitsForName.value }
    rig.app.set(.screenLocked, active: false)
    await rig.wait { rig.voice.waitsForName.value }
    rig.dependencies.settings.update { $0.listensForName = false }
    await rig.wait { !rig.voice.waitsForName.value }
    await rig.app.shutdown()
  }

  /// The start is slow as soon as anything slips in front of the first window.
  @Test func theBarComesBeforeEverythingItDoesNotNeed() async {
    let rig = Rig()
    rig.dependencies.settings.update { $0.homeCorner = .topRight }
    var shortcuts: [HotkeyAction]?
    var corner: BarCorner?
    rig.windows.shown = {
      guard shortcuts == nil else { return }
      shortcuts = Array(rig.keys.registered.keys)
      corner = rig.state.corner
    }
    rig.app.start(openingBar: true)
    #expect(shortcuts == [] && corner == .topRight)
    // By the time the start returns, all of it is there.
    #expect(rig.state.isVisible)
    for action in [HotkeyAction.hardKill, .toggleBar, .toggleVoice] {
      #expect(rig.keys.registered[action] != nil, "\(action)")
    }
    // And what the bar has set in motion isn't lost.
    await rig.wait { rig.voice.isListening && rig.state.isListening }
    await rig.app.shutdown()
  }

  @Test func theFirstStartOffersSetupBehindTheBar() async {
    let rig = Rig(ready: false)
    var setupsBefore: Int?
    rig.windows.shown = { if setupsBefore == nil { setupsBefore = rig.windows.setup } }
    rig.app.start(openingBar: true)
    #expect(setupsBefore == 0 && rig.windows.setup == 1 && rig.state.isVisible)
    await rig.app.shutdown()
  }

  @Test func theMicrophoneGoesOffAfterALongSilence() async throws {
    let rig = Rig()
    rig.app.quietLimit = .milliseconds(150)
    rig.app.start()
    rig.app.openBar()
    await rig.wait { rig.state.isListening }
    await rig.wait { rig.voice.isMuted }
    #expect(rig.state.isMuted && rig.state.isVisible, "the icon stays where it is")
    rig.app.mute()
    await rig.wait { !rig.voice.isMuted }

    // While something runs, "stop" has to be heard.
    rig.windows.actions.submit("sort my downloads")
    await rig.wait { rig.state.tasks.contains { !$0.state.isTerminal } }
    try await Task.sleep(for: .milliseconds(500))
    #expect(!rig.voice.isMuted && !rig.state.isMuted)
    await rig.app.shutdown()
  }

  /// Closed after a long silence it can be called again, closed after ⌥M it can't.
  @Test func onlyMutingByHandKeepsTheNameUnheard() async {
    let rig = Rig()
    rig.dependencies.settings.update { $0.listensForName = true }
    rig.app.quietLimit = .milliseconds(100)
    rig.app.start()
    rig.app.openBar()
    await rig.wait { rig.voice.isMuted }
    rig.app.minimize()
    await rig.wait { rig.voice.waitsForName.value && !rig.voice.isMuted }

    rig.app.quietLimit = .seconds(600)
    rig.app.openBar()
    await rig.wait { rig.state.isListening }
    rig.app.mute()
    await rig.wait { rig.voice.isMuted }
    rig.app.minimize()
    await rig.wait { !rig.voice.isListening && rig.voice.waitsForName.value }
    #expect(rig.voice.isMuted)
    await rig.app.shutdown()
  }

  @Test func quickCommandsWorkBeforeSetupAndNothingElse() async throws {
    let rig = Rig(ready: false)
    rig.app.start()
    rig.app.openBar()
    // Listening at once, even before setup is finished.
    #expect(rig.state.isVisible && rig.state.inputMode == .voice)
    await rig.wait { rig.voice.isListening }
    let instant = try #require(rig.dependencies.instant as? MockInstantLayer)
    let app = AppCandidate(name: "Calculator", bundleID: "a", url: URL(filePath: "/a.app"))
    instant.commands.value = [
      "open calculator": InstantParse(command: .openApp(app)),
      "close tab": InstantParse(command: .closeTab),
    ]
    rig.windows.actions.submit("open calculator")
    await rig.wait { instant.executed.value == [.openApp(app)] }
    // The bar makes room for the app. Saying it works as well.
    await rig.wait { !rig.state.isVisible }
    rig.app.openBar()
    await rig.wait { rig.state.isListening }
    let spoken = TranscriptUpdate(utterance: 1, stableText: "open calculator", isFinal: true)
    // The engine passes on only what's routed to the coordinator.
    #expect(rig.dependencies.session.route(spoken) == .coordinator)
    rig.dependencies.events.send(.voice(.transcript(spoken)))
    await rig.wait { instant.executed.value.count == 2 && !rig.state.isVisible }
    rig.app.openBar()
    let shown = rig.windows.setup
    for text in ["close tab", "Book me a flight"] {
      rig.state.draft = ""
      rig.windows.actions.submit(text)
      #expect(rig.state.draft == text && rig.state.problem != nil)
    }
    #expect(rig.windows.setup == shown + 2 && instant.executed.value.count == 2)
    #expect(rig.agent.calls.value.isEmpty && rig.dependencies.session.suspended)
    await rig.app.shutdown()
  }

  @Test func theAppCanKeepRealWorkLocked() async {
    let rig = Rig(voiceOnStart: false)
    rig.app.isUnlocked = { false }
    rig.app.start()
    rig.app.openBar()
    rig.windows.actions.submit("Book me a flight")
    #expect(rig.dependencies.session.suspended && rig.windows.setup == 2)
    rig.app.isUnlocked = { true }
    rig.app.accessChanged()
    #expect(!rig.dependencies.session.suspended)
    rig.state.draft = ""
    rig.windows.actions.submit("Book me a flight")
    await rig.wait { rig.agent.calls.value.count == 1 }
    await rig.app.shutdown()
  }

  @Test func commandsAndEventsStayInOrder() async {
    let rig = Rig(voiceOnStart: false)
    rig.app.start()
    rig.keys.press(.toggleBar)
    rig.windows.actions.submit("Make a list")
    await rig.wait { rig.state.focusedTask != nil }
    guard var item = rig.state.focusedTask else { return }
    let id = item.id
    item.state = .paused(.waitingForAnswer("Which one?"))
    rig.dependencies.events.send(.taskChanged(item))
    rig.dependencies.events.send(.question(id, "Which one?"))
    await rig.wait { rig.state.question?.task == id }
    rig.windows.actions.submit("Blue")
    await rig.wait { rig.agent.calls.value.last == .answer(id, "Blue") }
    rig.windows.actions.submit("")
    await rig.wait { rig.agent.calls.value.last == .resume(id) }
    for i in 1...8 {
      let action = ActionRecord(
        id: "\(i)", toolName: "click", summary: "Button \(i)",
        outcome: .succeeded, detail: "private details")
      rig.dependencies.events.send(.actionFinished(id, action))
    }
    rig.dependencies.events.send(.reply(id, Reply(text: "Finished", isFinal: true)))
    await rig.wait { rig.voice.spoken.value == ["Which one?", "Finished"] }
    #expect(rig.log.entries.value.map(\.detail) == (1...8).map { "succeeded Button \($0)" })
    #expect(rig.sounds.played.value == Array(repeating: SoundCue.tick, count: 8))
    rig.keys.press(.toggleBar)
    await rig.wait { rig.agent.calls.value.last == .stop(nil, .hotkey) }
    #expect(!rig.state.isVisible)
    await rig.app.shutdown()
  }

  /// Turning on the microphone to answer must not send the task on without the answer.
  @Test func speakingTheAnswerDoesNotResumeFirst() async {
    let rig = Rig(voiceOnStart: false)
    rig.app.start()
    rig.keys.press(.toggleBar)
    rig.windows.actions.submit("Attach the file")
    await rig.wait { rig.state.focusedTask != nil }
    guard var item = rig.state.focusedTask else { return }
    let id = item.id
    item.state = .paused(.waitingForAnswer("Which one?"))
    rig.dependencies.events.send(.taskChanged(item))
    rig.dependencies.events.send(.question(id, "Which one?"))
    await rig.wait { rig.state.question?.task == id }
    rig.windows.actions.toggleVoice()
    await rig.wait { rig.voice.isListening }
    #expect(rig.state.inputMode == .voice && rig.state.question?.task == id)
    #expect(!rig.agent.calls.value.contains(.resume(id)))
    await rig.app.shutdown()
  }

  @Test(arguments: [
    ("Approve.", SpokenDecision.approve), ("yes, approve", .approve), ("Send it!", .agree),
    ("yes", .agree), ("ja", .agree), ("genehmigen", .approve),
    ("It prove.", .approve), ("Proof.", .approve), ("Council.", .cancel),
    ("Cancel", .cancel), ("no", .cancel), ("Don’t send it", .cancel),
  ])
  func oneWordDecides(_ words: String, _ decision: SpokenDecision) {
    #expect(SpokenDecision(words) == decision)
  }

  @Test(arguments: [
    "they didn't approve the plan", "should I approve this", "you can send it tomorrow to Anna", "",
    "approval", "I said no such thing",
  ])
  func aSentenceDecidesNothing(_ words: String) { #expect(SpokenDecision(words) == nil) }

  @Test func sayingApproveApprovesTheCardAndReachesNoTask() async throws {
    let rig = Rig()
    rig.app.start()
    rig.app.openBar()
    await rig.wait { rig.voice.isListening }
    let session = ReviewSession(
      request: ReviewRequest(
        taskID: TaskID(), summary: "Send", kind: .send, targetDescription: "Send", source: .model))
    rig.dependencies.events.send(.reviewOpened(session))
    await rig.wait { !rig.state.reviews.isEmpty }
    #expect(rig.voice.isListening, "it keeps listening")
    for (number, words) in ["what does this do", "approve"].enumerated() {
      let update = TranscriptUpdate(utterance: number + 1, stableText: words, isFinal: true)
      #expect(rig.dependencies.session.route(update) == .coordinator, "never to the model")
      rig.dependencies.events.send(.voice(.transcript(update)))
    }
    await rig.wait { session.outcomeIfResolved?.isApproved == true }
    rig.dependencies.events.send(.reviewClosed(session.id, isApproved: true))
    await rig.wait { rig.state.reviews.isEmpty }
    #expect(
      rig.dependencies.session.route(
        TranscriptUpdate(utterance: 9, stableText: "open Safari", isFinal: true)) == .engine)
    await rig.app.shutdown()
  }

  @Test func optionMMutesFromAnyApp() async {
    let rig = Rig()
    rig.app.start()
    #expect(rig.keys.registered[.toggleMute] == .optionM, "also while the bar is closed")
    rig.keys.press(.toggleMute)
    #expect(!rig.state.isMuted, "nothing listens yet")
    rig.app.openBar()
    await rig.wait { rig.voice.isListening }
    rig.keys.press(.toggleMute)
    await rig.wait { rig.voice.isMuted }
    #expect(rig.state.isMuted && rig.state.isVisible)
    rig.keys.press(.toggleMute)
    await rig.wait { !rig.voice.isMuted }
    #expect(!rig.state.isMuted)
    await rig.app.shutdown()
    #expect(rig.keys.registered[.toggleMute] == nil)
  }

  /// Says something the way the recognizer reports it.
  private func say(
    _ rig: Rig, _ number: Int, _ words: String, isFinal: Bool = true,
    to destination: SessionAccess.Destination = .coordinator,
    at location: SourceLocation = #_sourceLocation
  ) {
    let update = TranscriptUpdate(utterance: number, stableText: words, isFinal: isFinal)
    #expect(rig.dependencies.session.route(update) == destination, sourceLocation: location)
    rig.dependencies.events.send(.voice(.transcript(update)))
  }

  @Test func optionDCollectsWhatIsSaidAndWritesItAtTheEnd() async throws {
    let rig = Rig()
    let actuator = try #require(rig.dependencies.actuator as? MockActuator)
    rig.app.start()
    #expect(rig.keys.registered[.toggleDictation] == .optionD)
    rig.keys.press(.toggleDictation)
    await rig.wait { rig.voice.isListening }
    #expect(rig.state.isVisible && rig.state.isDictating)
    #expect(rig.state.statusLine.contains("stop dictating"))
    await rig.wait { rig.voice.context.value.isDictating }
    say(rig, 1, "Open Safari and buy some", isFinal: false)
    await rig.wait { rig.state.dictated.hasPrefix("Open Safari") }
    say(rig, 1, "Open Safari and buy some milk for.")
    say(rig, 2, "The cat.")
    say(rig, 3, "New line.")
    say(rig, 4, "Click save.")
    await rig.wait { rig.state.dictated.contains("Click") }
    #expect(rig.state.dictated == "Open Safari and buy some milk for the cat.\nClick save.")
    #expect(actuator.performed.value.isEmpty, "a pause writes nothing")

    // Still speaking when the shortcut comes: the last words arrive, then the bar goes again.
    say(rig, 5, "The last", isFinal: false)
    await rig.wait { rig.state.transcript != nil }
    rig.keys.press(.toggleDictation)
    await rig.wait { rig.voice.finishedSentences.value == 1 }
    say(rig, 5, "The last words.")
    await rig.wait { !rig.state.isDictating }
    #expect(
      actuator.performed.value == [
        .type("Open Safari and buy some milk for the cat."), .key(chord: "shift+Return", count: 1),
        .type("Click save. The last words. "),
      ])
    #expect(rig.agent.calls.value.isEmpty && rig.state.tasks.isEmpty)
    #expect(!rig.state.isVisible)
    #expect(
      rig.dependencies.session.route(
        TranscriptUpdate(utterance: 9, stableText: "open Safari", isFinal: true)) != .coordinator)
    await rig.app.shutdown()
  }

  /// The last word is worth waiting for, and when nobody says that it was the last one, it's still part of the text.
  @Test(arguments: [true, false])
  func noLastWordIsLost(_ comesLate: Bool) async throws {
    let rig = Rig()
    let actuator = try #require(rig.dependencies.actuator as? MockActuator)
    rig.app.lastWords = comesLate ? .seconds(5) : .milliseconds(400)
    rig.app.start()
    rig.keys.press(.toggleDictation)
    await rig.wait { rig.voice.context.value.isDictating }
    say(rig, 1, "Dear Anna,")
    say(rig, 2, "see you on", isFinal: false)
    await rig.wait { rig.state.transcript != nil }
    rig.keys.press(.toggleDictation)
    await rig.wait { rig.voice.finishedSentences.value == 1 }
    if comesLate {
      try await Task.sleep(for: .milliseconds(1700))
      #expect(rig.state.isDictating, "longer than it used to wait")
      say(rig, 2, "See you on Friday.")
    }
    await rig.wait { !rig.state.isDictating }
    let written = actuator.performed.value.compactMap { action -> String? in
      if case .type(let text) = action { text } else { nil }
    }.joined()
    #expect(written.lowercased().contains(comesLate ? "see you on friday" : "see you on"))
    await rig.app.shutdown()
  }

  @Test func askingForDictationIsEnough() async throws {
    let rig = Rig()
    let actuator = try #require(rig.dependencies.actuator as? MockActuator)
    let front = try #require(rig.dependencies.accessibility as? MockAccessibility)
    front.tree.update { $0?.app.bundleID = "net.whatsapp.WhatsApp" }
    rig.app.start()
    rig.app.openBar()
    await rig.wait { rig.voice.isListening }
    say(rig, 1, "Hey Kaido, I want to dictate the following", isFinal: false)
    await rig.wait { rig.state.isDictating }
    #expect(rig.state.dictated.isEmpty, "the order is no part of the text")
    say(rig, 1, "Hey Kaido, I want to dictate the following.")
    say(rig, 2, "Where is the video from yesterday?")
    say(rig, 3, "Kaido, stop dictating", isFinal: false)
    await rig.wait { rig.state.transcript?.text.contains("stop") == true }
    #expect(rig.state.dictated == "Where is the video from yesterday?", "commands aren't text")
    #expect(actuator.performed.value.isEmpty)
    say(rig, 3, "Kaido, stop dictating and send it.")
    await rig.wait { !rig.state.isDictating }
    // Right behind the text, with nobody to think about it.
    #expect(
      actuator.performed.value == [
        .type("Where is the video from yesterday?"), .key(chord: "Return", count: 1),
      ])
    #expect(rig.state.isVisible, "it was open before")
    #expect(rig.agent.calls.value.isEmpty, "none of it is a request")
    say(rig, 4, "Open Safari.", to: .engine)

    // The text can come in the same breath, and be thrown away.
    say(rig, 5, "Kaido, dictate the following: Dear Anna.")
    await rig.wait { rig.state.dictated == "Dear Anna." }
    say(rig, 6, "Kaido, never mind.")
    await rig.wait { !rig.state.isDictating }
    #expect(actuator.performed.value.count == 2)

    // "Click send" alone ends it, too, and what comes after that is done afterwards.
    say(rig, 7, "Dictate the following: On my way.")
    await rig.wait { rig.state.isDictating }
    say(rig, 8, "Click send and then open Safari.")
    await rig.wait { !rig.state.isDictating }
    #expect(
      actuator.performed.value.suffix(2) == [
        .type("On my way."), .key(chord: "Return", count: 1),
      ])
    await rig.wait { rig.agent.calls.value.contains { "\($0)".contains("open Safari.") } }
    #expect(rig.agent.calls.value.count == 1)
    await rig.app.shutdown()
  }

  /// "Go to the prompt box and start dictating": the box is there at once, and the cursor gets there meanwhile.
  @Test func dictatingWhileTheFieldIsBeingFound() async throws {
    let rig = Rig()
    let actuator = try #require(rig.dependencies.actuator as? MockActuator)
    let front = try #require(rig.dependencies.accessibility as? MockAccessibility)
    front.tree.update { $0?.app.bundleID = "net.whatsapp.WhatsApp" }
    rig.app.start()
    rig.app.openBar()
    await rig.wait { rig.voice.isListening }
    say(rig, 1, "Hey Kaido, go to the prompt box and start dictating", isFinal: false)
    await rig.wait { rig.state.isDictating }
    #expect(rig.state.dictationPlace == "prompt box" && rig.state.dictated.isEmpty)
    await rig.wait { rig.state.isPlaceReady }
    #expect(rig.agent.calls.value.isEmpty, "the field at the bottom needs no model")
    say(rig, 1, "Hey Kaido, go to the prompt box and start dictating. Make it blue.")
    await rig.wait { rig.state.dictated == "Make it blue." }
    say(rig, 2, "Catastrop dictating and send.")
    await rig.wait { !rig.state.isDictating }
    #expect(
      actuator.performed.value == [.type("Make it blue."), .key(chord: "Return", count: 1)])

    // Somewhere else needs somebody to go there, and they don't wait for that.
    say(rig, 3, "Dictate the following into my shopping list: Milk.")
    await rig.wait { rig.state.isDictating && rig.agent.calls.value.count == 1 }
    #expect("\(rig.agent.calls.value)".contains("Put the text cursor into shopping list"))
    #expect(
      rig.state.dictated == "Milk." && rig.state.statusLine.contains("I’m opening shopping list"))
    await rig.app.shutdown()
  }

  /// The box is there with the word "dictate", and nobody has to wait for the end of a sentence to see that they've been understood.
  @Test func theBoxOpensWithTheWord() async {
    let rig = Rig()
    rig.app.start()
    rig.app.openBar()
    await rig.wait { rig.voice.isListening }
    say(rig, 1, "Kaido, dictate", isFinal: false)
    await rig.wait { rig.state.isDictating }
    #expect(rig.state.dictated.isEmpty && rig.state.dictationPlace == nil)
    say(rig, 1, "Kaido, dictate the following. Dear Anna, see you tomorrow.")
    await rig.wait { rig.state.dictated == "Dear Anna, see you tomorrow." }
    say(rig, 2, "Kaido, cancel that")
    await rig.wait { !rig.state.isDictating }

    // It turned out to be something else: the box goes, and the sentence is heard like any other.
    say(rig, 3, "Dictate a message", isFinal: false)
    await rig.wait { rig.state.isDictating }
    say(rig, 3, "Dictate a message to", isFinal: false)
    say(rig, 3, "Dictate a message to Anna", isFinal: false)
    await rig.wait { !rig.state.isDictating }
    #expect(rig.state.dictated.isEmpty)
    await rig.app.shutdown()
  }

  /// "Mas Que Nada" was written down as "maskinada". Known once, it's known for good. Only for those who want it: the sentence goes to the model.
  @Test(arguments: [true, false]) func aNameNobodyKnowsIsLookedUp(_ isWanted: Bool) async throws {
    let rig = Rig()
    let actuator = try #require(rig.dependencies.actuator as? MockActuator)
    rig.dependencies.settings.update { $0.checksNames = isWanted }
    let asked = Locked<[String]>([])
    rig.app.lookUp = { words, sentence in
      asked.update { $0 += words.map(\.heard) + [sentence] }
      return ["Maskinada": "Mas Que Nada"]
    }
    rig.app.start()
    rig.app.openBar()
    await rig.wait { rig.voice.isListening }
    say(rig, 1, "Kaido, dictate")
    await rig.wait { rig.state.isDictating }
    say(rig, 2, "I'm home at eight.")
    var update = TranscriptUpdate(
      utterance: 3, stableText: "Then we listen to Maskinada.", isFinal: true)
    update.byEar = [WordsByEar("Maskinada", again: ["Mask nada"])]
    rig.dependencies.events.send(.voice(.transcript(update)))
    await rig.wait { rig.state.dictated.contains("Maskinada") }
    say(rig, 4, "Kaido, stop dictating")
    await rig.wait { !rig.state.isDictating }
    let name = isWanted ? "Mas Que Nada" : "Maskinada"
    #expect(actuator.performed.value == [.type("I'm home at eight. Then we listen to \(name). ")])
    #expect(
      asked.value == (isWanted ? ["Maskinada", "Then we listen to Maskinada."] : []),
      "nothing else of what was dictated")
    #expect(
      rig.dependencies.settings.current.vocabulary.contains { $0.text == "Mas Que Nada" }
        == isWanted
    )
    await rig.app.shutdown()
  }

  /// "Kaido, mute": the microphone is red with the word, and as before when it was "mute the music".
  @Test func theMicrophoneIsRedWithTheWord() async {
    let rig = Rig()
    rig.app.start()
    rig.app.openBar()
    await rig.wait { rig.voice.isListening }
    rig.dependencies.events.send(.muteExpected(true))
    await rig.wait { rig.state.showsMuted }
    #expect(!rig.state.isMuted && !rig.voice.isMuted)
    rig.dependencies.events.send(.muteExpected(false))
    await rig.wait { !rig.state.showsMuted }

    // In the middle of a dictation as well.
    say(rig, 1, "Kaido, dictate the following. Hello.")
    await rig.wait { rig.state.dictated == "Hello." }
    say(rig, 2, "Kaido, please mute", isFinal: false)
    await rig.wait { rig.state.showsMuted }
    #expect(!rig.voice.isMuted)
    say(rig, 2, "Kaido, please mute")
    await rig.wait { rig.voice.isMuted }
    #expect(rig.state.isMuted && rig.state.dictated == "Hello." && rig.state.isDictating)
    await rig.app.shutdown()
  }

  @Test func mutedByVoice() async {
    let rig = Rig()
    rig.app.start()
    rig.app.openBar()
    await rig.wait { rig.voice.isListening }
    rig.dependencies.events.send(.muteRequested)
    await rig.wait { rig.voice.isMuted }
    #expect(rig.state.isMuted && rig.state.isVisible)
    rig.dependencies.events.send(.pageRequested(.voice))
    await rig.wait { rig.windows.pages == [.voice] }
    await rig.app.shutdown()
  }

  @Test func theModelCanHandOverToDictation() async {
    let rig = Rig()
    rig.app.start()
    rig.app.openBar()
    await rig.wait { rig.voice.isListening }
    var task = TaskSnapshot(title: "x", request: "x", state: .acting)
    rig.dependencies.events.send(.taskAdded(task))
    rig.dependencies.events.send(.dictationRequested)
    await rig.wait { rig.state.isDictating }
    await rig.wait { rig.agent.calls.value.contains { "\($0)".contains("pause") } }
    #expect(!rig.agent.calls.value.contains { "\($0)".contains("resume") })
    task.state = .paused(.userPaused)
    rig.dependencies.events.send(.taskChanged(task))
    say(rig, 1, "Hello. Kaido, stop dictating.")
    await rig.wait { rig.agent.calls.value.contains { "\($0)".contains("resume") } }
    await rig.app.shutdown()
  }

  @Test func aDictatedTextIsNeverLost() async throws {
    let rig = Rig()
    let actuator = try #require(rig.dependencies.actuator as? MockActuator)
    let accessibility = try #require(rig.dependencies.accessibility as? MockAccessibility)
    var copied: [String] = []
    rig.app.copy = { copied.append($0) }
    rig.app.start()
    rig.app.openBar()
    rig.keys.press(.toggleDictation)
    await rig.wait { rig.voice.isListening && rig.state.isDictating }
    accessibility.secureInput.value = true
    say(rig, 1, "Hunter two. Kaido, stop dictating.")
    await rig.wait { rig.state.problem != nil && !rig.state.isDictating }
    #expect(actuator.performed.value.isEmpty, "never into a password field")
    #expect(copied == ["Hunter two."])

    // Stopped in the middle: what was said can still be pasted.
    accessibility.secureInput.value = false
    rig.keys.press(.toggleDictation)
    await rig.wait { rig.state.isDictating }
    say(rig, 2, "Dear Anna.")
    await rig.wait { rig.state.dictated == "Dear Anna." }
    rig.app.stop()
    #expect(!rig.state.isDictating && copied.last == "Dear Anna.")
    #expect(rig.state.problem?.contains("copied") == true)
    #expect(actuator.performed.value.isEmpty)
    await rig.app.shutdown()
  }

  @Test func theRecognizerIsToldWhatIsOnTheScreen() async throws {
    let rig = Rig()
    rig.app.start()
    rig.app.openBar()
    await rig.wait { rig.voice.isListening }
    let accessibility = try #require(rig.dependencies.accessibility as? MockAccessibility)
    func element(_ id: AXElementID, _ role: String, _ label: String) -> AXElement {
      AXElement(
        id: id, role: role, label: label, frame: ScreenRect(x: 0, y: 0, width: 80, height: 20),
        isPressable: role == "Button")
    }
    accessibility.tree.value = AXSnapshot(
      app: AppInfo(bundleID: "x", name: "X"),
      elements: [
        element("e1", "Button", "Send (⌘Enter)"),
        element("e2", "StaticText", "Call with Xhemil Today"),
      ])
    rig.dependencies.events.send(.voice(.speechStarted(at: .now())))
    await rig.wait { !rig.voice.context.value.buttons.isEmpty }
    #expect(rig.voice.context.value.buttons == ["Send"])
    #expect(rig.voice.context.value.names == ["Xhemil"], "real words aren't names")
    #expect(!rig.voice.context.value.isDeciding)
    let session = ReviewSession(
      request: ReviewRequest(
        taskID: TaskID(), summary: "Send", kind: .send, targetDescription: "Send", source: .model))
    rig.dependencies.events.send(.reviewOpened(session))
    await rig.wait { rig.voice.context.value.isDeciding }
    rig.dependencies.events.send(.reviewClosed(session.id, isApproved: false))
    await rig.wait { !rig.voice.context.value.isDeciding }
    await rig.app.shutdown()
  }

  @Test func talkInTheRoomMakesNoSound() async {
    let rig = Rig()
    rig.app.start()
    rig.app.openBar()
    for (summary, sounds) in [("", 0), ("Opened Safari", 1)] {
      let before = rig.sounds.played.value.filter { $0 == .success }.count
      var task = TaskSnapshot(title: "x", request: "x", state: .thinking)
      rig.dependencies.events.send(.taskAdded(task))
      task.state = .finished(summary: summary)
      rig.dependencies.events.send(.taskChanged(task))
      await rig.wait { rig.state.tasks.last?.state == task.state }
      try? await Task.sleep(for: .milliseconds(40))
      #expect(rig.sounds.played.value.filter { $0 == .success }.count - before == sounds)
    }
    await rig.app.shutdown()
  }

  @Test func theMenusDoWhatTheySay() async throws {
    let rig = Rig()
    rig.app.start()
    let bar = StatusItemController(app: rig.app)
    let dock = DockController()
    dock.configure(app: rig.app)
    func choose(_ title: String, in menu: NSMenu?) throws {
      let entry = try #require(menu?.items.first { $0.title.hasPrefix(title) }, "\(title)")
      _ = NSApplication.shared.sendAction(try #require(entry.action), to: entry.target, from: entry)
    }
    try choose("Open", in: bar.menu)
    await rig.wait { rig.state.isVisible }
    try choose("Settings", in: bar.menu)
    #expect(rig.windows.settingsOpened == 1)
    try choose("Stop", in: bar.menu)
    await rig.wait { rig.agent.calls.value.contains { "\($0)".contains("stop") } }
    try choose("Send Feedback", in: dock.menu)
    #expect(rig.windows.logsOpened == 1)
    #expect(bar.menu?.items.contains { $0.title.hasPrefix("Quit") } == true)
    #expect(dock.menu.items.contains { $0.title.hasPrefix("Quit") })
    await rig.app.shutdown()
  }

  /// Somebody else in the room says "yes" while a purchase waits for its approval.
  @Test(arguments: [(ReviewActionKind.purchase, false), (.delete, false), (.send, true)])
  func aYesInTheRoomBuysNothing(_ kind: ReviewActionKind, _ counts: Bool) async {
    let rig = Rig()
    rig.app.start()
    rig.app.openBar()
    await rig.wait { rig.voice.isListening }
    let session = ReviewSession(
      request: ReviewRequest(
        taskID: TaskID(), summary: "It", kind: kind, targetDescription: "It", source: .model))
    rig.dependencies.events.send(.reviewOpened(session))
    await rig.wait { !rig.state.reviews.isEmpty }
    rig.dependencies.events.send(
      .voice(.transcript(TranscriptUpdate(utterance: 1, stableText: "Yes.", isFinal: true))))
    if counts {
      await rig.wait { session.outcomeIfResolved?.isApproved == true }
    } else {
      try? await Task.sleep(for: ReviewSession.minimumWait + .milliseconds(300))
      #expect(session.outcomeIfResolved == nil)
    }
    session.cancel(.taskStopped)
    await rig.app.shutdown()
  }

  @Test func stopAndLockInvalidateQueuedWork() async {
    let rig = Rig()
    rig.app.start()
    rig.keys.press(.toggleBar)
    rig.app.submit("Do this")
    rig.keys.press(.hardKill)
    rig.app.set(.screenLocked, active: true)
    rig.app.set(.sleep, active: true)
    rig.app.set(.sleep, active: false)
    rig.app.submit("Save this draft")
    await rig.wait { rig.agent.calls.value.contains(.stop(nil, .hardKill)) }
    #expect(rig.dependencies.session.suspended)
    #expect(rig.state.draft == "Save this draft")
    #expect(!rig.state.isVisible && !rig.voice.isListening)
    rig.app.set(.screenLocked, active: false)
    #expect(!rig.dependencies.session.suspended)
    #expect(!rig.agent.calls.value.contains { if case .submit = $0 { true } else { false } })
    await rig.app.shutdown()
  }

  @Test func voiceRevocationAndBudget() async {
    let rig = Rig()
    rig.app.start()
    rig.app.openBar()
    // Mute while startListening may still be returning to the main actor.
    rig.windows.actions.toggleMute()
    await rig.wait { rig.voice.isMuted }
    #expect(
      rig.dependencies.session.route(.init(utterance: 1, stableText: "go", isFinal: true))
        == .discard)
    rig.permissions.set(.microphone, to: .denied)
    await rig.wait { !rig.voice.isListening && rig.state.inputMode == .typing }
    rig.dependencies.events.send(.budgetNotice(.init(percent: 50, kind: .pauseAndAsk)))
    await rig.wait { rig.app.budgetBlocksInput }
    rig.windows.actions.submit("Keep draft")
    #expect(rig.state.draft == "Keep draft")
    rig.windows.actions.resolveBudget(true)
    await rig.wait { rig.agent.calls.value.contains(.budget(continuing: true)) }
    rig.permissions.set(.accessibility, to: .denied)
    await rig.wait { !rig.state.isVisible && rig.windows.setup == 1 }
    #expect(rig.dependencies.session.suspended)
    await rig.app.shutdown()
  }

  /// "I tried telling it to learn from me, but it didn't do anything."
  @Test(arguments: [
    "Watch me do this: Edit a note", "Learn from me how to edit a note", "Let me show you",
  ])
  func demonstrationsStayLocal(_ words: String) async {
    let rig = Rig(learning: true)
    rig.app.start()
    rig.app.openBar()
    await rig.wait { rig.state.isListening }
    let start = TranscriptUpdate(utterance: 1, stableText: words, isFinal: true)
    #expect(rig.dependencies.session.route(start) == .coordinator)
    rig.dependencies.events.send(.voice(.transcript(start)))
    await rig.wait { rig.state.isRecording && rig.state.reply != nil }
    #expect(rig.state.statusLine.hasPrefix("Watching you"))
    for (number, said) in ["this is the important one", "Done."].enumerated() {
      let update = TranscriptUpdate(utterance: number + 2, stableText: said, isFinal: true)
      #expect(rig.dependencies.session.route(update) == .coordinator)
      rig.dependencies.events.send(.voice(.transcript(update)))
    }
    await rig.wait { !rig.state.isRecording && !rig.dependencies.recorder.isRecording }
    #expect(rig.agent.calls.value.isEmpty, "nothing of it becomes a task")
    await rig.app.shutdown()
  }

  @Test(
    arguments: [
      ("Learn from me how to play the game", "play the game"), ("watch me", ""),
      ("I’ll show you", ""),
      ("schau mir zu, wie ich das mache", ""), ("learn the word Kaido", nil),
      ("watch the video", nil), ("watch men in black", nil), ("open Safari", nil),
    ] as [(String, String?)])
  func hearsThatSomethingIsShown(_ words: String, _ about: String?) {
    #expect(SessionAccess.demonstration(words) == about)
  }
}

extension AppCoordinatorTests {
  @Test func aScriptedProviderCannotSkipTheRealReviewQueue() async throws {
    let windows = Windows()
    let provider = MockProvider([MockTurn(actions: [.axPress("e1")]), .done("Cancelled")])
    var settings = WingsuitSettings()
    settings.hasCompletedOnboarding = true
    settings.voiceOnStart = false
    var dependencies = AgentDependencies.mock(provider: provider, settings: settings)
    dependencies.safety = SafetyRules()
    let ax = try #require(dependencies.accessibility as? MockAccessibility)
    ax.tree.update { $0?.elements[0].label = "Send" }
    let frames = try #require(dependencies.frames as? MockFrameSource)
    frames.push(SyntheticFrame.make())
    dependencies.reviews = ReviewPresenter(state: windows.state, showBar: { windows.showBar() })
    let engine = AgentEngine(dependencies: dependencies)
    let app = AppCoordinator(
      dependencies: dependencies, agent: engine, hotkeys: MockHotkeys(),
      learning: MockLearningTrainer(), windows: windows)
    app.start()
    app.openBar()
    windows.actions.submit("Send the draft")
    // Only a limit. The main thread is busy when every module's tests run at once.
    let deadline = ContinuousClock.now + .seconds(30)
    while windows.state.reviews.isEmpty && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    let review = try #require(windows.state.reviews.first)
    #expect(windows.state.reviews.count == 1)
    #expect(review.request.kind == .send)
    #expect(review.request.targetDescription == "Send")
    #expect(!review.canApprove)
    let tool = try #require(
      dependencies.tools.compactMap { $0 as? MockTool }.first { $0.definition.name == "ax_press" })
    #expect(tool.runs.value.isEmpty)
    review.cancel(.cancelButton)
    while windows.state.focusedTask?.state.isTerminal != true && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(windows.state.reviews.isEmpty)
    #expect(windows.state.focusedTask?.state.isTerminal == true)
    #expect(tool.runs.value.isEmpty)
    #expect(ax.actions.value.isEmpty)
    await app.shutdown()
  }

  @Test func aThousandSessionSequences() async {
    let rig = Rig()
    rig.app.start()
    rig.state.draft = "unfinished draft"
    var seed: UInt64 = 317
    for _ in 0..<1000 {
      for _ in 0..<12 {
        seed = 6364136223846793005 &* seed &+ 1442695040888963407
        switch (seed >> 32) % 12 {
        case 0: rig.keys.press(.toggleBar)
        case 1: rig.windows.actions.stop()
        case 2: rig.app.set(.screenLocked, active: true)
        case 3: rig.app.set(.sleep, active: true)
        case 4: rig.app.set(.screenLocked, active: false)
        case 5: rig.app.set(.sleep, active: false)
        case 6: rig.windows.actions.minimize()
        case 7: rig.windows.actions.toggleVoice()
        case 8: rig.app.receive(.voice(.listening(true)))
        case 9: rig.windows.actions.pause()
        case 10:
          rig.app.receive(
            .voice(.transcript(.init(utterance: 1, stableText: "hello", isFinal: true))))
        default: rig.app.openBar()
        }
        if !rig.state.isVisible || rig.dependencies.session.suspended {
          #expect(!rig.state.isListening)
          #expect(
            rig.dependencies.session.route(.init(utterance: 1, stableText: "send", isFinal: true))
              == .discard)
        }
        #expect(rig.state.draft == "unfinished draft")
      }
      rig.app.set(.sleep, active: false)
      rig.app.set(.screenLocked, active: false)
      rig.app.minimize()
      await Task.yield()
    }
    await rig.app.shutdown()
    #expect(!rig.voice.isListening)
  }
}
