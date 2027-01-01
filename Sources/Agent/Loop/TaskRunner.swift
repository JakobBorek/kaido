import Foundation
import WingsuitCore

/// Runs one task, from the request to its end.
///
/// `TaskMachine` decides what happens next and this actor carries it out. Every change of state
/// happens in a method without an `await`, so nothing can slip in halfway through one. Work that
/// takes time runs in tasks of its own, which report back when they're done.
actor TaskRunner {
  /// What the user asked for, and how.
  struct Brief: Sendable {
    var request: String
    var mode = TaskRequest.Mode.automatic
    /// The user is still talking, so the task doesn't end on its own.
    var isOpenEnded = false
    /// The speaker has only paused. The model may think about it, but nothing is done or said before they're
    /// really through.
    var thinksAhead = false
    /// The user wants something drawn, or a drawing changed.
    var isPicture = false
    /// Done at once, before any model is involved.
    var commands: [InstantCommand] = []
    /// What the model still has to do. Nil when the commands are all there is.
    var instruction: String?
    /// What earlier tasks of this session were about.
    var earlier: [String] = []
    /// When the request was understood, for measuring.
    var recognizedAt: MonotonicTime
    /// Where the user's own mouse was when they said "that one".
    var pointed: Task<Pointing?, Never>?
    /// What the recognizer has only written down by ear.
    var byEar: [WordsByEar] = []
  }

  /// How the task reaches the engine that owns it.
  struct Host: Sendable {
    var ended: @Sendable (TaskID, TaskEnding) -> Void = { _, _ in }
    var charge: @Sendable (UsageEvent) -> Void = { _ in }
    /// Whether the budget allows another paid task.
    var maySpend: @Sendable () async -> Bool = { true }
    /// The task can't go on until the user grants something.
    var needsPermission: @Sendable () -> Void = {}
    /// The task waits for the user, so nobody needs to look at the screen for it.
    var paused: @Sendable () -> Void = {}
    /// The user has changed something on the screen, so it looks again as soon as they have let go.
    var touched: @Sendable () -> Void = {}
  }

  /// The request that's out, and what's known about its reply.
  struct SentTurn {
    var attempt: Int
    /// The history including this request. It becomes the real one once the reply was used.
    var conversation: Conversation
    var draft: TurnDraft
    /// Converts the model's coordinates. Nil once they're void, e.g. on another display.
    var geometry: FrameGeometry?
    var scene: AXSnapshot?
    var elements = ""
    var pictureAt: MonotonicTime
    /// When the screen was ready for this turn.
    var readyAt: MonotonicTime
    var sentAt: MonotonicTime
    var firstEventAt: MonotonicTime?
    var firstCallAt: MonotonicTime?
    var firstActionAt: MonotonicTime?
    var text = ""
    var model = ""
    var usage: TokenUsage?
  }

  nonisolated let id: TaskID
  nonisolated let gate = InputGate()
  let environment: LoopEnvironment
  let host: Host
  let finder: TargetFinder
  let elementList: ElementList
  let episode: EpisodeWriter

  private(set) var request: String
  private(set) var title: String
  /// How often it has tried again on its own after the connection broke off.
  var reconnects = 0
  var waitingNote: Task<Void, Never>?
  /// Where the user's own mouse was when they said "that one". The model is told once.
  var pointed: Task<Pointing?, Never>?
  /// Counts the instructions of this task. One that's still being spoken keeps its number.
  var instruction = 0
  let system: SystemPrompt
  private(set) var engine: EngineKind
  /// Whether it counts against the spending limits.
  private(set) var isPaid: Bool
  /// Claude was chosen, and the plan does it for now.
  private(set) var isOnBackup: Bool
  /// The last thing it did was typing, so more text belongs behind it.
  var hasTyped = false
  let speed: ModelSpeed
  /// Teaching that was asked for outright can't be talked out of.
  let isTeachingFixed: Bool
  var isTeaching: Bool
  var modelOverride: String?
  let earlier: [String]
  let startedAt = Date()
  let recognizedAt: MonotonicTime

  var machine = TaskMachine()
  var conversation = Conversation()
  var draft = TurnDraft()
  var sent: SentTurn?
  var provider: (any ModelProvider)?
  var turn = 0
  /// What the user said when their earlier tasks were last looked through, and those that came up.
  var recalledFor = ""
  var recalled: Set<UUID> = []
  /// What was pressed since the last request, and on which screen. One thing alone shows what's behind it.
  var pressed: [(element: AXElement, scene: AXSnapshot)] = []
  /// The line about places that the model has already. It isn't told twice.
  var placesTold: String?

  var isInputOpen: Bool
  var thinksAhead: Bool
  var commands: [InstantCommand]
  var doneCommands: [InstantCommand] = []
  var openQuestion: OpenQuestion?

  // Work under way.
  var assembly: Task<Void, Never>?
  var reply: Task<Void, Never>?
  var callTask: Task<Void, Never>?
  var commandTask: Task<Void, Never>?
  var drain: Task<Void, Never>?
  var stepWait: Task<Void, Never>?
  var followers: [Task<Void, Never>] = []

  // The mouse and keyboard.
  var holdsInput = false
  var lockWork: Task<Void, Never>?
  var isTouching = false
  /// Its hands are on the mouse or keyboard at this moment. Only then does a touch of the user interrupt anything.
  var isAtWork = false
  /// The app that was in front after its last step.
  var frontAfterAction: Int32?
  var isButtonHeld = false
  var typed = TypedText()
  var repetition = RepetitionWatch()
  var approval: Approval?
  /// The window it has looked at last without bringing it to the front.
  var behind: DirectMoveResult.SeenWindow?
  var declined: [String: Int] = [:]
  /// It gave up, asked back or stopped too early and was sent on. Once is enough: after that it's taken at its word.
  var hasBeenSentBack = false
  /// It has asked whether it should do what was asked for.
  var hasOffered = false
  /// The tabs it has opened, and everything it has done. As long as that's the same number it has only looked around.
  var (openedDoors, actionsDone) = (Set<String>(), 0)
  /// The user said no to the last step, and nothing has been done since.
  var hasJustSaidNo = false
  /// Approvals that couldn't be used, because the control looked different afterwards.
  var lapsed: [String: Int] = [:]
  var lastAction: SurpriseRules.LastAction?
  var isJudged = false
  var nextActionAt: MonotonicTime?
  /// The screen as the user found it when they took over.
  var sceneBeforeTakeover: SceneFingerprint?
  var takeoverAt: MonotonicTime?

  // Limits.
  var emptyReplies = 0
  var brokenReplies = 0
  var malformedReplies = 0
  var turnsSinceAsked = 0
  var hasStartedOver = false
  var needsCompaction = CompactionAdvice.unnecessary
  var resumesReply = false
  var needsThought = false
  var hasDrawn = false
  var waitsForUserStep = false
  /// Why the result may not be what the model thinks, checked before the task counts as done.
  var doubt: String?
  var hasCheckedLoading = false
  var suspicions: [InjectionFinding] = []
  /// What was last drawn, for placing a caption beside it.
  var lastMark: ScreenRect?
  var hasDriven = false
  /// What the recognizer has only written down by ear.
  private(set) var byEar: [WordsByEar] = []
  /// Names that were searched for as a whole.
  var searchedFor: Set<String> = []
  /// How often it said that it didn't know what they meant.
  var misunderstandings = 0
  var hasLookedItUp = false
  /// This task has put something on the clipboard.
  var hasCopied = false
  var newsWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
  var reportedText: Set<String> = []
  /// Something on the screen has tried to give orders during this task.
  var sawOrders = false
  /// The user said "don't ask me anything", for this task or for all of them.
  var asksNothing = false
  /// The quick model was the app's choice, so the app may take the stronger one on its own.
  var isRoutine = false
  /// It's about a picture: a stronger model, more thought and more room.
  let isPicture: Bool
  /// Models that wouldn't do this task.
  var declinedModels: Set<String> = []
  /// The last thing it said, as long as it has done nothing since.
  var lastSaid: String?
  /// What the last thing done without the screen said about itself.
  var deed: DirectMoveResult?
  /// How often each call has failed.
  var failures: [String: Int] = [:]
  /// Something was done without the screen, so whoever says that it can't be done has tried.
  var hasMovedDirectly = false
  /// When the model gave up, the app has tried it on its own, once.
  var hasTriedDirectly = false
  /// "Click send" is tried without the model, once.
  var hasTriedButton = false
  /// Messages sent because the user said so.
  var messagesSent = 0
  /// How much had been done when the last one went out.
  var sentAt: Int?

  // What people see.
  var status = "Thinking"
  var app: AppInfo?
  var costUSD = 0.0
  var messages: [ChatTranscript.Message] = []
  var history: [String] = []
  private var published: TaskSnapshot?

  var state: TaskState { machine.state }
  var dependencies: AgentDependencies { environment.dependencies }
  var clock: LoopClock { environment.clock }
  var tuning: LoopTuning { environment.tuning }
  var events: AgentEventBus { environment.dependencies.events }

  init(id: TaskID, brief: Brief, environment: LoopEnvironment, host: Host) {
    self.id = id
    self.environment = environment
    self.host = host
    finder = TargetFinder(environment)
    elementList = ElementList(
      environment, task: brief.request, isToBeRead: environment.taskSettings.engine == .local)
    episode = EpisodeWriter(
      recorder: environment.dependencies.recorder, encoder: environment.dependencies.encoder)
    let settings = environment.taskSettings
    request = brief.request
    status = StatusWords.understood(brief.request)
    title = Wording.title(of: brief.request)
    system = SystemPrompt(base: "", customInstructions: settings.standingInstructions)
    engine = settings.engine
    isPaid = settings.isPaid
    isOnBackup = settings.engine != environment.dependencies.settings.current.engine
    speed = settings.modelSpeed
    // Most requests are a few plain steps, and there the user is waiting for every reply.
    let isRoutine =
      ModelDefaults.isAutomatic(settings) && !Wording.isComplex(brief.request)
      && !(brief.isPicture && settings.engine == .custom && settings.drawsWithBetterModel)
    self.isRoutine = isRoutine
    let standing = settings.memories.map(\.text) + [settings.customInstructions]
    asksNothing =
      !(Wording.wantsQuestions(brief.request)
      ?? standing.lazy.compactMap(Wording.wantsQuestions).last ?? true)
    isPicture = brief.isPicture
    modelOverride =
      (brief.isPicture ? ModelDefaults.forPicture(settings) : nil)
      ?? ModelDefaults.override(settings, isRoutine: isRoutine)
    isTeachingFixed = brief.mode == .teach
    isTeaching = brief.mode == .teach || Wording.asksToBeShown(brief.request)
    isInputOpen = brief.isOpenEnded
    thinksAhead = brief.thinksAhead
    commands = brief.commands
    earlier = brief.earlier
    recognizedAt = brief.recognizedAt
    pointed = brief.pointed
    byEar = brief.byEar
    if let instruction = brief.instruction {
      draft.messages = [UserMessage(text: instruction, kind: .request, instruction: 0)]
      if let note = settings.skillNote(for: instruction) { draft.note(note) }
    }
    messages = [.init(role: .user, text: brief.request)]
    if let first = brief.commands.first { status = StatusWords.doing(first) }
    // Known from the first moment, before the actor has run at all.
    let snapshot = TaskSnapshot(
      id: id, title: title, request: request, state: .thinking, statusLine: status,
      startedAt: startedAt)
    environment.board.post(snapshot)
    report(environment, .taskAdded(snapshot))
  }

  func heard(_ words: [WordsByEar]) { byEar = words }

  /// Begins. Everything after this happens on its own.
  func start() {
    if isOnBackup { tellBackup() }
    environment.relay.add(id, gate: gate) { [weak self] input in
      Task { await self?.userTookOver(input) }
    }
    goOn()
  }

  /// Claude's account can't pay, so the user's plan goes on from here.
  func goOnWithPlan(_ settings: WingsuitSettings) {
    environment.outage.begin(at: clock.now())
    (engine, isPaid, isOnBackup) = (settings.engine, settings.isPaid, true)
    modelOverride =
      (isPicture ? ModelDefaults.forPicture(settings) : nil)
      ?? ModelDefaults.override(settings, isRoutine: isRoutine)
    provider = nil
    tellBackup()
    // What was said belongs to the model it came from.
    if turn > 0 { startOver() }
    goOn()
  }

  private func tellBackup() {
    guard environment.outage.shouldTell() else { return }
    events.send(.problem(id, ProblemWords.backup))
  }

  // MARK: State

  /// Carries out what the machine decided. `commit` always comes last, because it may start the
  /// next turn.
  func apply(_ effects: [TaskMachine.Effect]) {
    for effect in effects {
      switch effect {
      case .assemble(let attempt): assembly = Task { await assemble(attempt) }
      case .cancelAssembly: assembly?.cancel()
      case .run(let call): start(call)
      case .skipped(let call): reportSkipped(call)
      case .interruptCall: interruptCall()
      case .cancelReply: reply?.cancel()
      case .dropRequest: dropRequest()
      case .drainReply: drainReply()
      case .commit(let exchange): commit(exchange)
      }
    }
    updateExposure()
    publish()
  }

  /// Starts whatever comes next, if the task is free to.
  func goOn() {
    defer { publish() }
    guard machine.isRunning, machine.step == .idle, commandTask == nil else { return }
    if !commands.isEmpty { return runCommands() }
    if waitsForUserStep {
      guard !draft.messages.isEmpty else { return waitForUserStep() }
      // A message queued during the explanation counts as the user's step.
      // Consume this wait now, before sending clears the draft.
      waitsForUserStep = false
    }
    if turn == 0, !hasTriedButton, !isTeaching, !isInputOpen, doneCommands.isEmpty,
      let names = Wording.button(in: request)
    {
      hasTriedButton = true
      commandTask = Task {
        await pressDirectly(names)
        commandTask = nil
        goOn()
      }
      return
    }
    // "Click on that one", with the mouse on it.
    if turn == 0, !hasTriedButton, !isTeaching, !isInputOpen, doneCommands.isEmpty,
      let pointed, Pointing.asksForAClick(request)
    {
      hasTriedButton = true
      commandTask = Task {
        await pressPointed(pointed)
        commandTask = nil
        goOn()
      }
      return
    }
    // It would look for a button instead, and press some.
    if turn == 0, engine == .local, isPicture, !isTeaching, !isInputOpen, doneCommands.isEmpty {
      let isGerman = Tongue.isGerman(request)
      return finish(
        isGerman
          ? "Die KI auf diesem Mac kann keine Bilder malen, nur einfache Formen wie einen Kreis, einen Pfeil oder ein Herz. Für Bilder wähle in den Einstellungen unter „AI Models“ eine größere KI."
          : "The AI on this Mac can't draw pictures, only simple shapes such as a circle, an arrow or a heart. For pictures choose a bigger AI in Settings, AI Models."
      )
    }
    if draft.hasWork || resumesReply {
      apply(machine.proceed())
    } else if isInputOpen {
      status = "Listening"
    } else {
      finish(deed?.answer ?? deed?.said ?? doneCommands.last.map(StatusWords.did) ?? "Done")
    }
  }

  func finish(_ summary: String) {
    guard !machine.isEnded else { return }
    let text = summary.trimmingCharacters(in: .whitespacesAndNewlines)
    // It has just answered. "Told the user the time" would take the answer's place.
    if let lastSaid { return end(.finished(summary: lastSaid)) }
    // Words that weren't meant for the app.
    if text.isEmpty, history.isEmpty, doneCommands.isEmpty { return end(.finished(summary: "")) }
    messages.append(.init(role: .assistant, text: text.isEmpty ? "Done" : text))
    events.send(
      .reply(id, Reply(text: text.isEmpty ? "Done" : text, near: nil, isFinal: true)))
    end(.finished(summary: text.isEmpty ? "Done" : text))
  }

  func fail(_ message: String) {
    guard !machine.isEnded else { return }
    events.send(.problem(id, message))
    end(.failed(message))
  }

  func end(_ ending: TaskEnding) {
    guard !machine.isEnded else { return }
    apply(machine.end(ending))
    if case .finished = ending {} else { gate.close(.stop) }
    environment.relay.remove(id)
    for follower in followers { follower.cancel() }
    followers = []
    stepWait?.cancel()
    commandTask?.cancel()
    letGoOfButtons()
    let screen = environment.screen
    let task = id
    Task { await screen.setWaiting(false, for: task) }
    environment.overlay.send { overlay in
      overlay.setMode(.hidden)
      overlay.showTyping(nil)
      overlay.showCaption(nil, near: nil)
      overlay.highlightReviewTarget(nil)
    }
    switch ending {
    case .finished: episode.finish(.success)
    case .stopped: episode.finish(takeoverAt == nil ? .abandoned : .corrected)
    case .failed: episode.finish(.failed)
    }
    // The lock goes to the next task only when nothing of this one can still be moving.
    let moving = [callTask, commandTask].compactMap { $0 }
    lockWork = Task { [clock, tuning, lock = environment.inputLock] in
      _ = await clock.within(tuning.stop) { for task in moving { await task.value } }
      await lock.release(by: task)
    }
    holdsInput = false
    publish()
    host.ended(id, ending)
  }

  /// Ends the task and returns when nothing of it is running any more.
  func stop(_ cause: StopCause) async {
    gate.close(.stop)
    let mayHoldKeys = holdsInput
    if mayHoldKeys { dependencies.actuator.interrupt() }
    end(.stopped(cause))
    let running = [assembly, reply, callTask, commandTask, drain, stepWait].compactMap { $0 }
    for task in running { task.cancel() }
    _ = await clock.within(tuning.stop) { for task in running { await task.value } }
    // An action that was just starting may have pressed something after the first interruption.
    if mayHoldKeys { dependencies.actuator.interrupt() }
    await lockWork?.value
  }

  /// Tells everybody about the task, if anything has changed.
  func publish() {
    let state = machine.state
    var line = status
    if case .paused(let reason) = state { line = StatusWords.paused(reason) }
    let snapshot = TaskSnapshot(
      id: id, title: title, request: request, state: state,
      statusLine: state.isTerminal ? "" : line, step: turn + (sent == nil ? 0 : 1), app: app,
      costUSD: costUSD, startedAt: startedAt)
    guard snapshot != published else { return }
    published = snapshot
    environment.board.post(snapshot)
    events.send(.taskChanged(snapshot))
  }

  /// The user has started to say more, so the task doesn't end before they're through.
  /// They've pointed at something while they said it.
  func notice(_ pointed: Task<Pointing?, Never>?) {
    if let pointed { self.pointed = pointed }
  }

  func openInput() {
    guard !machine.isEnded else { return }
    isInputOpen = true
  }

  /// All of an instruction in one piece, as often as more of it comes. They've only paused, and what was understood of its beginning doesn't
  /// count any more. What has been done of it does. `isAhead`: they may still go on, so the model thinks and does nothing.
  func hear(whole: String, isAhead: Bool) {
    let whole = whole.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !machine.isEnded, !whole.isEmpty,
      let last = messages.lastIndex(where: { $0.role == .user })
    else { return }
    // A step may be under way at this very moment. It isn't in the history yet, and all the same it's done.
    let hasBegun =
      turn > 0 || !history.isEmpty || !doneCommands.isEmpty
      || !thinksAhead && sent?.firstCallAt != nil
    (isInputOpen, thinksAhead) = (isAhead, isAhead)
    let isSame = Wording.normalized(messages[last].text) == Wording.normalized(whole)
    messages[last].text = whole
    if last == messages.firstIndex(where: { $0.role == .user }) {
      (request, title) = (whole, Wording.title(of: whole))
      if turn == 0 { chooseModel(for: whole) }
    }
    guard !isSame else {
      tellNews()
      return goOn()
    }
    draft.messages.append(UserMessage(text: whole, kind: .request, instruction: instruction))
    if hasBegun {
      draft.note(
        "they had only paused while speaking. This is their whole instruction now. What you've already done of it stays done: do the rest, and change what doesn't fit any more"
      )
    }
    settle(on: whole)
    if !hasBegun { status = StatusWords.understood(whole) }
    tellNews()
    apply(machine.interrupt(.correction))
    goOn()
  }

  /// Most requests are a few plain steps, and there the user is waiting for every reply.
  private func chooseModel(for text: String) {
    let settings = environment.taskSettings
    guard !isPicture, isRoutine, ModelDefaults.isAutomatic(settings), Wording.isComplex(text) else {
      return
    }
    isRoutine = false
    modelOverride = ModelDefaults.override(settings, isRoutine: false)
  }

  func budgetResolved() { lift { $0 == .budget } }

  /// Only thought so far, so it can begin anew without doing anything twice.
  var hasDoneNothing: Bool {
    let isOnlyThought = history.allSatisfy {
      $0.hasSuffix(": " + ActionRecord.Outcome.notExecuted.rawValue)
    }
    return isOnlyThought && doneCommands.isEmpty && commands.isEmpty
  }

  /// All that was said. What's quick is done without a model, and should one be needed after all, it knows the whole of it.
  func hears(all text: String) {
    guard !machine.isEnded, !text.isEmpty else { return }
    (request, title) = (text, Wording.title(of: text))
    if let first = messages.firstIndex(where: { $0.role == .user }) { messages[first].text = text }
  }

  func setStatus(_ text: String) {
    status = text
    publish()
  }

  func updateExposure() {
    gate.setExposed(
      machine.isRunning && isAtWork && !isTeaching && !machine.isReviewing)
  }

  func letGoOfButtons() {
    guard isButtonHeld else { return }
    isButtonHeld = false
    dependencies.actuator.interrupt()
  }

  func transcript() -> ChatTranscript {
    ChatTranscript(id: id.uuid, title: title, messages: messages)
  }
}

/// `self.events` isn't available before the actor is initialized.
private func report(_ environment: LoopEnvironment, _ event: AgentEvent) {
  environment.dependencies.events.send(event)
}

/// A question the user hasn't answered yet, and what the answer is for.
struct OpenQuestion: Sendable, Hashable {
  enum Purpose: Sendable, Hashable {
    /// The model or the loop asked. The answer goes to the model as the user's words.
    case model
    /// Try again with another model. Carries its ID.
    case otherModel(String)
    /// The task has taken many steps.
    case longRun
  }

  var text: String
  var purpose: Purpose
}
