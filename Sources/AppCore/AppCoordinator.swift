import AppKit
import Foundation
import ShellUI
import WingsuitCore

@MainActor
public protocol AppWindows: AnyObject {
  /// Share this instance with the review presenter and the bar controller.
  var state: ShellState { get }
  func install(actions: ShellActions)
  func showBar()
  func hideBar()
  func showOnboarding()
  func openSettings()
  /// Everything done before. The newest first.
  func openHistory(_ recent: [ChatTranscript])
  func openLogFolder()
  func showDockIcon(_ visible: Bool)
}

enum ShortcutDecision: Equatable {
  case ignore, show(InputMode), minimize, stopAndMinimize

  static func decide(
    blocked: Bool, ready: Bool, visible: Bool, hasTask: Bool,
    wantsVoice: Bool, microphone: Bool
  ) -> Self {
    if blocked { return .ignore }
    if hasTask { return .stopAndMinimize }
    if visible { return .minimize }
    // Quick commands work before setup is finished, by voice too.
    return .show(wantsVoice && microphone ? .voice : .typing)
  }
}

@MainActor
public final class AppCoordinator {
  public enum Interruption: Hashable, Sendable {
    case sleep, screensAsleep, screenLocked, inactiveSession, noDisplay
  }
  public let state: ShellState
  let dependencies: AgentDependencies
  private var home = BarCorner.topCenter
  private var listensForName = false
  /// Muted by itself after a long silence.
  private var wentQuiet = false
  let agent: any AgentControlling
  let hotkeys: any HotkeyRegistering
  let learning: any LearningTraining
  let windows: any AppWindows

  var observers: [Task<Void, Never>] = []
  var banner: Task<Void, Never>?
  var speech: Task<Void, Never>?
  var dictationEnd: Task<Void, Never>?
  var wasHiddenBeforeDictation = false
  var dictation = Dictation()
  /// Tasks that go on once the text is written.
  var waitingForDictation: [TaskID] = []
  /// Puts a text on the clipboard.
  var copy: (String) -> Void = {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString($0, forType: .string)
  }
  /// What the recognizer knows about the screen, and the last time it was told.
  var spokenContext = SpokenContext()
  var telling: Task<Void, Never>?
  /// Whether a word is in a dictionary. Asked once per word.
  var dictionary: [String: Bool] = [:]
  private var voiceWork: Task<Void, Never>?
  private var voiceGeneration = 0
  private var wantsVoice = false
  /// Mutes the microphone after this long without a word. One minute was too short: whoever read something
  /// first and then spoke got no reaction.
  var quietLimit = Duration.seconds(600)
  private var quiet: Task<Void, Never>?
  private(set) var commandGeneration = 0
  private var interruptions = Set<Interruption>()
  private var sessionObserver: MacSession?
  private var registeredShortcut: KeyCombo?
  private(set) var started = false
  var demonstrating = false
  /// Ends the app. The user asked for it.
  public var quit: () -> Void = { NSApplication.shared.terminate(nil) }
  /// The app's own condition for real work, on top of setup and permissions.
  public var isUnlocked: () -> Bool = { true }
  var ready: Bool {
    isUnlocked() && dependencies.settings.current.hasCompletedOnboarding
      && dependencies.permissions.status(of: .screenRecording) == .granted
      && dependencies.permissions.status(of: .accessibility) == .granted
  }
  /// Whether everything is there that tasks need.
  public var isSetUp: Bool { ready }
  var isSessionActive: Bool { started && interruptions.isEmpty }
  var canWork: Bool { isSessionActive && ready }
  private var hasMicrophone: Bool { dependencies.permissions.status(of: .microphone) == .granted }
  var budgetBlocksInput: Bool {
    guard dependencies.settings.current.isPaid, let notice = state.budgetNotice
    else { return false }
    return notice.kind != .banner
  }

  public init(
    dependencies: AgentDependencies, agent: any AgentControlling,
    hotkeys: any HotkeyRegistering, learning: any LearningTraining, windows: any AppWindows
  ) {
    self.dependencies = dependencies
    self.agent = agent
    self.hotkeys = hotkeys
    self.learning = learning
    self.windows = windows
    state = windows.state
    dependencies.session.listen(false)
  }

  isolated deinit {
    for observer in observers { observer.cancel() }
    banner?.cancel()
    voiceWork?.cancel()
    speech?.cancel()
    telling?.cancel()
  }

  /// Call when what `isUnlocked` looks at has changed.
  public func accessChanged() {
    dependencies.session.setSuspended(!canWork, isSettingUp: isSessionActive && !ready)
  }

  /// With `openingBar`, the bar is on screen before anything it doesn't need is set up.
  public func start(openingBar: Bool = false) {
    guard !started else { return }
    started = true
    accessChanged()
    sessionObserver = MacSession(coordinator: self)
    LaunchTrace.reached("session")
    windows.install(actions: actions)
    if openingBar {
      openBar()
      LaunchTrace.reached("bar opened")
    }
    // Nothing gets lost in between: whatever the bar has started runs after this function.
    observe()
    hotkeys.onPress = { [weak self] action, at in
      guard let self else { return }
      switch action {
      case .toggleBar: self.shortcut(at: at)
      case .toggleVoice: self.toggleVoice()
      case .hardKill: self.stop(.hardKill)
      case .toggleMute: self.muteFromAnywhere()
      case .toggleDictation: self.toggleDictation()
      }
    }
    do { try hotkeys.register(.shiftCommandEscape, for: .hardKill) } catch {
      state.problem = "The emergency shortcut is unavailable. Use Stop in the menu bar."
    }
    // Another app may have it. Then the menu and the microphone button still work.
    try? hotkeys.register(.optionM, for: .toggleMute)
    try? hotkeys.register(.optionD, for: .toggleDictation)
    applySettings(dependencies.settings.current)
    LaunchTrace.reached("shortcuts and settings")
    dependencies.overlay.configure(displays: dependencies.displays.displays())
    LaunchTrace.reached("overlay")
    if !ready { windows.showOnboarding() }
  }

  func applySettings(_ settings: WingsuitSettings) {
    // Chosen in Settings, it moves there at once.
    if settings.homeCorner != home || !state.isVisible {
      (state.corner, state.spot) = (settings.homeCorner, nil)
    }
    home = settings.homeCorner
    state.showsOwnWords = settings.showsOwnWords
    windows.showDockIcon(settings.showsDockIcon)
    if settings.shortcut != registeredShortcut {
      do {
        try hotkeys.register(settings.shortcut, for: .toggleBar)
        registeredShortcut = settings.shortcut
      } catch {
        if settings.shortcut == .optionUp, registeredShortcut == nil,
          (try? hotkeys.register(.controlOptionUp, for: .toggleBar)) != nil
        {
          registeredShortcut = .controlOptionUp
          state.problem =
            "Option-Up Arrow is in use. Control-Option-Up Arrow opens \(AppIdentity.name)."
        } else {
          state.problem = "That shortcut is in use. Choose another in Settings."
        }
      }
    }
    if let shortcut = registeredShortcut { state.shortcutName = hotkeys.displayName(for: shortcut) }
    if !settings.isLearningEnabled {
      if demonstrating { endDemonstration() }
      Task { [learning] in await learning.pause() }
    }
    accessChanged()
    if settings.listensForName != listensForName, !state.isVisible {
      listensForName = settings.listensForName
      setListening(false)
    }
  }

  public func shortcut(at time: MonotonicTime = .now()) {
    // Closing the bar ends the dictation like ⌥D does. Nothing that was said gets lost.
    if state.isDictating { return finishDictation(hiding: true) }
    // Over loud music nobody is heard. Whoever presses it then has something to say.
    if state.isVisible, state.isOverMusic, state.isListening, !state.isMuted {
      state.isOverMusic = false
      Task { [voice = dependencies.voice] in await voice.listenClosely() }
      return
    }
    let settings = dependencies.settings.current
    let decision = ShortcutDecision.decide(
      blocked: !started || !interruptions.isEmpty, ready: ready, visible: state.isVisible,
      hasTask: state.tasks.contains { !$0.state.isTerminal }, wantsVoice: settings.voiceOnStart,
      microphone: hasMicrophone)
    switch decision {
    case .ignore: break
    case .minimize: minimize()
    case .stopAndMinimize: stop(.hotkey); minimize()
    case .show(let mode):
      show(mode)
      LatencyRecorder.shared.record(.hotkeyToBar, from: time)
      if settings.voiceOnStart { askForMicrophone() }
    }
  }

  /// The first time someone opens Wingsuit to talk. macOS shows its question, the user answers.
  private func askForMicrophone() {
    guard dependencies.permissions.status(of: .microphone) == .notDetermined else { return }
    Task { [weak self] in
      guard let self, await self.dependencies.permissions.request(.microphone) == .granted,
        self.state.isVisible, self.state.draft.isEmpty
      else { return }
      self.show(.voice)
    }
  }

  public func openBar() {
    guard started, interruptions.isEmpty else { return }
    show(dependencies.settings.current.voiceOnStart && hasMicrophone ? .voice : .typing)
  }

  func startTalking() { show(.voice) }

  private func show(_ mode: InputMode) {
    state.inputMode = budgetBlocksInput ? .typing : mode
    // Always in the same place, wherever it was dragged the last time.
    if !state.isVisible {
      (state.corner, state.spot) = (dependencies.settings.current.homeCorner, nil)
    }
    windows.showBar()
    guard state.isVisible else { return }
    do { try hotkeys.register(KeyCombo(keyCode: 2, modifiers: .command), for: .toggleVoice) } catch
    { state.problem = "Command-D is unavailable. Use the microphone button." }
    if state.inputMode == .voice { setListening(true) }
  }

  public func minimize() {
    hotkeys.unregister(.toggleVoice)
    windows.hideBar()
    state.said = nil
    setListening(false)
    stopSpeaking()
    if demonstrating { endDemonstration() }
    endDictation()
  }

  public func stop(_ cause: StopCause = .stopButton) {
    commandGeneration += 1
    dependencies.actuator.interrupt()
    for review in state.reviews { review.cancel(.taskStopped) }
    if demonstrating { endDemonstration() }
    endDictation()
    setListening(false)
    stopSpeaking()
    Task { [agent] in await agent.stop(nil, cause: cause) }
  }

  /// Do not resume work merely because the display wakes or a different login ends.
  public func set(_ interruption: Interruption, active: Bool) {
    if active {
      guard interruptions.insert(interruption).inserted, interruptions.count == 1 else { return }
      dependencies.session.setSuspended(true)
      commandGeneration += 1
      dependencies.actuator.interrupt()
      for session in state.reviews { session.cancel(.taskStopped) }
      minimize()
      pauseAll(.userPaused)
      Task { [learning] in await learning.pause() }
    } else {
      interruptions.remove(interruption)
      accessChanged()
      if dependencies.settings.current.listensForName, !state.isVisible { setListening(false) }
    }
  }

  func pauseAll(_ reason: PauseReason) {
    let visible = state.tasks.filter { !$0.state.isTerminal }.map(\.id)
    Task { [agent] in
      let tasks = await agent.tasks()
      let ids = Set(visible + tasks.filter { !$0.state.isTerminal }.map(\.id))
      for id in ids { await agent.pause(id, reason: reason) }
    }
  }

  func typeInstead() {
    guard state.isVisible, state.inputMode == .voice else { return }
    if state.isDictating { return finishDictation() }
    state.inputMode = .typing
    setListening(false)
  }

  func toggleVoice() {
    guard state.isVisible, isSessionActive, !budgetBlocksInput else {
      return
    }
    if state.isDictating { return finishDictation() }
    if state.showsContinue, state.question == nil {
      resume()
    } else if state.inputMode == .voice && wantsVoice {
      state.inputMode = .typing
      setListening(false)
      return
    }
    guard hasMicrophone else {
      state.inputMode = .typing
      state.problem = "Allow microphone access in Settings to use voice."
      return
    }
    state.inputMode = .voice
    setListening(true)
  }

  /// Serialize start and stop. A delayed permission response cannot reopen a hidden mic.
  func setListening(_ enabled: Bool) {
    wantsVoice = enabled
    if enabled { (state.isMuted, wentQuiet) = (false, false) }
    voiceGeneration += 1
    let generation = voiceGeneration
    let previous = voiceWork
    let voice = dependencies.voice
    dependencies.session.listen(false)
    if !enabled {
      state.apply(.voice(.listening(false)))
      previous?.cancel()
    }
    voiceWork = Task { [weak self] in
      await previous?.value
      guard let self, self.voiceGeneration == generation else { return }
      guard enabled && self.canListen else {
        await voice.stopListening()
        // Off after a long silence isn't "don't listen to me". ⌥M is.
        if !enabled, self.wentQuiet, voice.isMuted { await voice.setMuted(false) }
        return await voice.listenForName(self.waitsForName)
      }
      do {
        if voice.isMuted { await voice.setMuted(false) }
        guard self.voiceGeneration == generation, self.canListen else { return }
        self.dependencies.session.listen(!self.state.isMuted)
        try await voice.startListening()
        guard self.voiceGeneration == generation, self.canListen else {
          self.dependencies.session.listen(false)
          return await voice.stopListening()
        }
        self.state.isListening = voice.isListening
        self.heardSomething()
      } catch {
        guard self.voiceGeneration == generation else { return }
        self.dependencies.session.listen(false)
        self.wantsVoice = false
        self.state.inputMode = .typing
        self.state.apply(
          .voice(.failed(error as? VoiceError ?? .engineFailed("Could not start listening"))))
        await voice.stopListening()
      }
    }
  }

  /// Closed, but there when it's called.
  var waitsForName: Bool {
    dependencies.settings.current.listensForName && canWork && !state.isVisible && !wantsVoice
  }

  /// Somebody said "Hey Kaido".
  func called() {
    guard waitsForName else { return }
    show(.voice)
  }

  var canListen: Bool {
    wantsVoice && isSessionActive && hasMicrophone && state.isVisible && state.inputMode == .voice
      && !budgetBlocksInput
  }

  /// An open bar would otherwise keep the microphone on for hours. A click or the shortcut brings it
  /// back. While a task runs it stays on, because the user must always be able to say stop.
  func heardSomething() {
    quiet?.cancel()
    quiet = Task { [weak self, quietLimit] in
      while true {
        do { try await Task.sleep(for: quietLimit) } catch { return }
        guard let self, self.canListen, !self.state.isMuted else { return }
        if self.state.tasks.allSatisfy({ $0.state.isTerminal }) {
          self.mute()
          return self.wentQuiet = true
        }
      }
    }
  }

  /// ⌥M in any app. With the microphone off there's nothing to mute, so it only says so.
  private func muteFromAnywhere() {
    guard canListen else { return play(.stop) }
    mute()
    play(state.isMuted ? .stop : .listen)
  }

  func mute() {
    guard canListen else { return }
    let muted = !state.isMuted
    state.isMuted = muted
    wentQuiet = false
    dependencies.session.listen(!muted)
    if !muted { heardSomething() }
    let previous = voiceWork
    voiceWork = Task { [voice = dependencies.voice] in
      await previous?.value
      if !Task.isCancelled { await voice.setMuted(muted) }
    }
  }

  public func shutdown() async {
    guard started else { return }
    started = false
    sessionObserver = nil
    dependencies.session.setSuspended(true)
    commandGeneration += 1
    dependencies.actuator.interrupt()
    for session in state.reviews { session.cancel(.taskStopped) }
    hotkeys.onPress = nil
    for action in HotkeyAction.allCases { hotkeys.unregister(action) }
    for observer in observers { observer.cancel() }
    observers.removeAll()
    banner?.cancel()
    quiet?.cancel()
    minimize()
    await agent.stop(nil, cause: .quit)
    await voiceWork?.value
    await dependencies.voice.stopSpeaking()
    await dependencies.takeover.stop()
    await learning.pause()
    dependencies.overlay.tearDown()
    await dependencies.log.flush()
  }
}
