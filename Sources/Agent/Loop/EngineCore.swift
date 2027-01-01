import Foundation
import WingsuitCore

/// Keeps the tasks: starts and finds them, passes on what the user says and does, and watches the
/// budget they share.
actor EngineCore {
  let environment: LoopEnvironment
  private var runners: [TaskID: TaskRunner] = [:]
  private var order: [TaskID] = []
  private var focused: TaskID?
  private var transcripts: [TaskID: ChatTranscript] = [:]
  /// Requests and results of the last few tasks, so "now send it to Anna" makes sense.
  private var earlier: [String] = []
  var notes: [String] { earlier }
  /// Tasks that are over and written down.
  private var ended: Set<TaskID> = []

  /// What the user stopped last, and what had been done by then. "Go on" picks it up.
  private var stopped: (request: String, done: [String], at: Date)?

  private var speech = SpeechSession()
  /// The user hasn't answered the question at half the budget yet.
  private var isBudgetOpen = false

  private let accounts = SerialWork()
  /// A skill whose text is still to come, and until when.
  private var awaited: (name: String?, until: MonotonicTime)?
  /// What the user said or typed last, for "no, I said …".
  private var lastWords: String?
  /// Something was ordered out loud a moment ago, and they may not be done describing it.
  private var ordered: (words: String, until: MonotonicTime)?
  /// The last thing they've said to do, in full, and until when more words belong to it.
  private var instruction: Instruction?
  /// When they've begun to speak.
  private var speaksSince: MonotonicTime?
  /// Words of the last sentence that were only written down by ear.
  private var byEar: [WordsByEar] = []
  /// What this sentence read like a moment ago.
  private var lastReading: (utterance: Int, text: String)?
  /// The task that ended last, and what it did.
  private var lastEnded: (id: TaskID, done: [String], at: MonotonicTime)?
  /// What the user pointed at when they said "that one", in the sentence that's being spoken or was just typed.
  private var pointed: Task<Pointing?, Never>?
  private var quiet: Task<Void, Never>?
  private var budgetTicker: Task<Void, Never>?
  private var permissionWatch: Task<Void, Never>?
  private var internetWatch: Task<Void, Never>?
  private var screenRest: Task<Void, Never>?

  private var dependencies: AgentDependencies { environment.dependencies }
  private var clock: LoopClock { environment.clock }
  private var tuning: LoopTuning { environment.tuning }

  init(_ environment: LoopEnvironment) { self.environment = environment }

  deinit {
    quiet?.cancel()
    budgetTicker?.cancel()
    permissionWatch?.cancel()
    internetWatch?.cancel()
    screenRest?.cancel()
  }

  // MARK: Tasks

  func submit(_ request: TaskRequest) async -> TaskID {
    var text = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return focused ?? TaskID() }
    if request.origin != .voice { pointed = nil }
    notePointing(text)
    if !request.isOpenEnded, asksToQuit(text) {
      dependencies.events.send(.quitRequested)
      return focused ?? TaskID()
    }
    if !request.isOpenEnded, Wording.asksToHide(text) {
      dependencies.events.send(.hideRequested)
      return focused ?? TaskID()
    }
    if !request.isOpenEnded, MuteWish.isMeant(by: text) {
      dependencies.events.send(.muteRequested)
      return focused ?? TaskID()
    }
    if !request.isOpenEnded, let page = OwnPage.asked(for: text) {
      dependencies.events.send(.pageRequested(page))
      return focused ?? TaskID()
    }
    if !request.isOpenEnded, focused.map({ !isActive($0) }) ?? true {
      if Wording.callsStop(text) {
        await dependencies.voice.stopSpeaking()
        return focused ?? TaskID()
      }
      if let brief = await pickedUp(text, at: request.createdAt) { return await begin(brief) }
    }
    // It's there already. Nobody has to think about that.
    if !request.isOpenEnded, Wording.asksToShow(text) { return focused ?? TaskID() }
    if !request.isOpenEnded, request.mode != .teach, let key = await sendingKey(text) {
      return await begin(
        TaskRunner.Brief(
          request: text, commands: [key], earlier: earlier, recognizedAt: request.createdAt))
    }
    if !request.isOpenEnded, request.mode != .teach {
      let pause = request.origin == .voice ? tuning.orderPause : tuning.typedOrderPause
      if let ordered, clock.now() < ordered.until, Self.callsOff(text),
        focused.map({ !isActive($0) }) ?? true
      {
        await callOff()
        return focused ?? TaskID()
      }
      if let ordered, clock.now() < ordered.until, belongs(text, to: ordered.words) {
        await add(text, toOrder: ordered.words, pause: pause)
        return focused ?? TaskID()
      }
      if await code(text, pause: pause) { return focused ?? TaskID() }
    }
    let current = runner(for: request.placement, text: text)
    // Someone who's still talking may be about to say something else.
    if !request.isOpenEnded {
      text = await remember(text, during: current)
      guard !text.isEmpty else { return focused ?? TaskID() }
    }
    if let runner = current {
      if !request.isOpenEnded, let new = await pushAside(runner, for: text) {
        text = new
      } else {
        await steer(runner, text)
        if request.isOpenEnded { await runner.openInput() }
        return runner.id
      }
    }
    var commands: [InstantCommand] = []
    var rest: String? = text
    if request.mode != .teach, let back = environment.takeback(text) {
      (commands, rest) = ([.direct(back)], nil)
    } else if request.mode != .teach, !Wording.asksToBeShown(text) {
      while let words = rest, commands.count < 4, let parsed = dependencies.instant.parse(words),
        isWellHeard(parsed.command)
      {
        commands.append(parsed.command)
        rest = parsed.remainder
      }
      if !commands.isEmpty, let reason = rest, Wording.isOnlyAReason(reason) { rest = nil }
    }
    return await begin(
      TaskRunner.Brief(
        request: text, mode: request.mode, isOpenEnded: request.isOpenEnded, commands: commands,
        instruction: rest == nil ? nil : text, earlier: earlier,
        recognizedAt: request.createdAt))
  }

  /// Handles "Remember that …" and its relatives without a model, and returns what's left to do: all of
  /// it when it isn't about the memory. When in doubt it isn't, because a correction that gets lost
  /// lets a task go on with the wrong thing. Only the user's own words get here, never the screen's.
  private func remember(_ text: String, during runner: TaskRunner?) async -> String {
    if await learnSkill(text, during: runner) { return "" }
    if let rest = learnWord(text) { return rest }
    var text = text
    if let request = ModelWish(text), dependencies.safety.containsSecret(text) == nil {
      let answer = changeModel(request.kind)
      guard !request.rest.isEmpty else {
        dependencies.events.send(.reply(focused ?? TaskID(), Reply(text: answer)))
        return ""
      }
      text = request.rest
    }
    lastWords = text
    guard var wish = MemoryRequest(text) else { return text }
    var settings = dependencies.settings.current
    var rest = ""
    switch wish {
    case .remember(let note):
      // "Remember that Anna is my sister and open Mail"
      for separator in [" and then ", ", then ", " and ", " und dann ", " und "] {
        guard let range = note.range(of: separator, options: [.backwards, .caseInsensitive]) else {
          continue
        }
        let tail = String(note[range.upperBound...])
        if let parsed = dependencies.instant.parse(tail), parsed.remainder == nil {
          wish = .remember(String(note[..<range.lowerBound]))
          rest = tail
          break
        }
      }
    case .fromNowOn: rest = runner == nil ? "" : text
    case .forget(let words):
      if !settings.remembers(words, isStrict: runner != nil) {
        let isMore = [",", " and ", " then ", " instead", " und ", " dann ", " stattdessen"]
          .contains { words.lowercased().contains($0) }
        guard runner == nil, !isMore, dependencies.instant.parse(words) == nil else { return text }
      }
    case .unclear, .forgetEverything, .list: break
    }
    let answer: String
    if dependencies.safety.containsSecret(text) != nil {
      answer = "I don't keep passwords, numbers of cards or codes."
    } else {
      answer = settings.apply(wish)
      let memories = settings.memories
      if memories != dependencies.settings.current.memories {
        dependencies.settings.update { $0.memories = memories }
      }
      // A running task read its instructions when it began.
      if case .remember = wish { await runner?.add(text, kind: .detail) }
    }
    dependencies.events.send(.reply(focused ?? TaskID(), Reply(text: answer)))
    return rest
  }

  /// The user's own words, so it's their change to the settings. Whatever begins from now on uses it.
  private func changeModel(_ wish: ModelWish.Kind) -> String {
    var settings = dependencies.settings.current
    let answer = settings.applyModel(wish)
    let model = settings.chosenModel
    if model != dependencies.settings.current.chosenModel {
      dependencies.settings.update { $0.chosenModel = model }
    }
    return answer
  }

  /// "Compare these hotels, and use a better model for it."
  private func hear(_ request: ModelWish, _ update: TranscriptUpdate) async {
    let answer = changeModel(request.kind)
    var begun = speech.task
    // What was begun before the sentence was over begins anew, with the new model.
    if let id = begun, let runner = runners[id], await runner.hasDoneNothing {
      begun = nil
      await runner.stop(.replaced)
    }
    let isNew = begun == nil
    speech.task = begun
    if isNew, !request.rest.isEmpty {
      let id = await submit(
        TaskRequest(text: request.rest, origin: .voice, createdAt: update.at))
      await runners[id]?.setStatus(answer)
    } else {
      dependencies.events.send(.reply(focused ?? TaskID(), Reply(text: answer)))
    }
    await endSpeech()
  }

  /// "Learn the word Kaido", "no, I said Kaido". Nil when it's about something else, otherwise what's left to
  /// do: the last request once more, now with the right word.
  private func learnWord(_ text: String) -> String? {
    guard let wish = VocabularyRequest(text, before: lastWords),
      dependencies.safety.containsSecret(text) == nil
    else { return nil }
    var settings = dependencies.settings.current
    let answer = settings.applyWord(wish)
    let vocabulary = settings.vocabulary
    if vocabulary != dependencies.settings.current.vocabulary {
      dependencies.settings.update { $0.vocabulary = vocabulary }
    }
    // So "it's spelled …" knows which word is meant.
    if case .learn = wish { lastWords = text }
    if case .correct(_, _, let again?) = wish {
      lastWords = again
      return again
    }
    dependencies.events.send(.reply(focused ?? TaskID(), Reply(text: answer)))
    return ""
  }

  /// "Learn a new skill called …", its text, "forget the … skill". True when that's what the words were.
  private func learnSkill(_ text: String, during runner: TaskRunner?) async -> Bool {
    var wish = SkillRequest(text)
    if let expected = awaited, wish == nil {
      awaited = nil
      let isOff = Wording.isStop(text) || Wording.agreement(text) == false
      // "Open Safari" is no explanation of anything.
      let isCommand = dependencies.instant.parse(text).map { $0.remainder == nil } ?? false
      guard clock.now() < expected.until, !isCommand else { return false }
      if isOff {
        dependencies.events.send(.reply(focused ?? TaskID(), Reply(text: "Okay, no new skill.")))
        return true
      }
      wish = .learn(name: expected.name, text: text)
    }
    guard let wish else { return false }
    awaited = nil
    guard dependencies.safety.containsSecret(text) == nil else {
      dependencies.events.send(
        .reply(
          focused ?? TaskID(), Reply(text: "I don't keep passwords, numbers of cards or codes.")))
      return true
    }
    var settings = dependencies.settings.current
    guard let answer = settings.apply(wish) else { return false }
    let skills = settings.skills
    if skills != dependencies.settings.current.skills {
      dependencies.settings.update { $0.skills = skills }
      // A running task read its instructions when it began.
      if case .learn(_, let text) = wish { await runner?.add(text, kind: .detail) }
    } else if case .learn(let name, "") = wish {
      awaited = (name, clock.now() + .seconds(180))
    }
    dependencies.events.send(.reply(focused ?? TaskID(), Reply(text: answer)))
    return true
  }

  /// The task that takes the words, or nil for a new one.
  private func runner(for placement: TaskRequest.Placement, text: String) -> TaskRunner? {
    switch placement {
    case .newTask: return nil
    case .redirect(let id): return isActive(id) ? runners[id] : nil
    case .automatic:
      guard let focused, isActive(focused), !Wording.asksForParallelTask(text) else { return nil }
      return runners[focused]
    }
  }

  private func begin(_ brief: TaskRunner.Brief) async -> TaskID {
    let id = TaskID()
    var brief = brief
    (brief.pointed, brief.byEar) = (pointed, byEar)
    if let lastEnded, clock.now() - lastEnded.at < .seconds(120), Wording.putsRight(brief.request) {
      brief.earlier.append(
        "what they say now puts right what you did last. So do the last request again, with this in place of what was wrong, at once and without a question"
      )
    }
    brief.isPicture = Wording.asksForPicture(brief.request)
    if !brief.isPicture, Wording.asksForBetterPicture(brief.request) {
      brief.isPicture = await environment.overlay.marks().contains { $0.kind == .picture }
    }
    let runner = TaskRunner(
      id: id, brief: brief, environment: environment,
      host: TaskRunner.Host(
        ended: { [weak self] id, ending in Task { await self?.taskEnded(id, ending) } },
        charge: { [weak self] event in Task { await self?.charge(event) } },
        maySpend: { [weak self] in await self?.maySpend() ?? true },
        needsPermission: { [weak self] in Task { await self?.watchPermissions() } },
        paused: { [weak self] in Task { await self?.restScreenSoon() } },
        touched: { [weak self] in Task { await self?.userTookOver() } }))
    runners[id] = runner
    order.append(id)
    setFocus(id)
    startWatching()
    watchInternet()
    await runner.start()
    if isBudgetOpen, dependencies.settings.current.isPaid {
      await runner.pause(.budget)
    }
    return id
  }

  /// "Kaido, open Safari instead": the old task ends at once, whatever it's doing. Returns what to begin, which knows what came
  /// before. Nil when the words belong to the old one.
  private func pushAside(_ runner: TaskRunner, for text: String) async -> String? {
    guard let new = Wording.replacement(text) else { return nil }
    switch await runner.state {
    // What's waiting there is for the user to decide.
    case .needsReview, .paused(.waitingForAnswer): return nil
    default: break
    }
    await runner.stop(.replaced)
    await taskEnded(runner.id, .stopped(.replaced))
    return new
  }

  /// Passes typed or finished speech on to a task that's under way.
  private func steer(_ runner: TaskRunner, _ text: String) async {
    if case .paused(.waitingForAnswer) = await runner.state { return await runner.answer(text) }
    if Wording.isStop(text) { return await runner.stop(.stopButton) }
    // An open card stays until it's decided or the user takes the plan back.
    let isWaiting = if case .needsReview = await runner.state { true } else { false }
    await runner.notice(pointed)
    await runner.add(
      text, kind: .addition,
      isCorrection: isWaiting ? Wording.isCorrection(text) : !Wording.isForLater(text))
    // Whoever says what to do next wants it to go on.
    await runner.resume(isExplicit: false)
  }

  func extend(_ id: TaskID, with text: String, isDetailOnly: Bool) async {
    await runners[id]?.add(
      text, kind: isDetailOnly ? .detail : .addition,
      isCorrection: !isDetailOnly && Wording.isCorrection(text))
  }

  func closeInput(of id: TaskID) async { await runners[id]?.closeInput() }

  func pause(_ id: TaskID, reason: PauseReason) async { await runners[id]?.pause(reason) }

  func resume(_ id: TaskID?) async {
    guard !dependencies.session.suspended else { return }
    if let id {
      if isBudgetOpen, case .paused(.budget)? = await runners[id]?.state { isBudgetOpen = false }
      setFocus(id)
      await runners[id]?.resume(isExplicit: true)
    } else {
      for id in order { await runners[id]?.resume(isExplicit: false) }
    }
  }

  func stop(_ id: TaskID?, _ cause: StopCause) async {
    let stopping = (id.map { [$0] } ?? order).compactMap { runners[$0] }
    await withTaskGroup { group in
      for runner in stopping { group.addTask { await runner.stop(cause) } }
    }
  }

  func answer(_ id: TaskID, with text: String) async {
    await runners[id]?.answer(text)
  }

  func focus(_ id: TaskID) {
    guard isActive(id) else { return }
    setFocus(id)
  }

  func transcript(of id: TaskID) async -> ChatTranscript? {
    if let runner = runners[id] { return await runner.transcript() }
    return transcripts[id]
  }

  /// Everything since the start, the newest first.
  func allTranscripts() async -> [ChatTranscript] {
    var all = transcripts
    for (id, runner) in runners { all[id] = await runner.transcript() }
    return all.values.sorted { Self.lastWord($0) > Self.lastWord($1) }
  }

  private static func lastWord(_ transcript: ChatTranscript) -> Date {
    transcript.messages.last?.at ?? .distantPast
  }

  private func isActive(_ id: TaskID) -> Bool {
    guard runners[id] != nil else { return false }
    return environment.board[id].map { !$0.state.isTerminal } ?? false
  }

  private func isWorking(_ id: TaskID) -> Bool {
    guard runners[id] != nil, let state = environment.board[id]?.state else { return false }
    if case .paused = state { return false }
    return !state.isTerminal
  }

  private func setFocus(_ id: TaskID?) {
    guard focused != id else { return }
    focused = id
    (environment.inputLock as? any FocusAwareLocking)?.setFocus(id)
    dependencies.events.send(.focusChanged(id))
  }

  /// What was said on both sides, whatever came of it. Whoever says "quit it" or "yes" means what was just
  /// talked about, also when it failed or was cut short.
  static func exchange(
    _ transcript: ChatTranscript?, request: String, _ ending: TaskEnding, _ done: [String] = []
  ) -> String? {
    var said = (transcript?.messages ?? []).filter { !$0.text.isEmpty }.suffix(6).map { message in
      (message.role == .user ? "the user said " : "you said ")
        + ContextWriter.quoted(message.text, limit: 400)
    }
    if said.isEmpty { said = ["the user said \(ContextWriter.quoted(request, limit: 400))"] }
    let last = transcript?.messages.last { $0.role == .assistant }?.text
    switch ending {
    case .finished(let summary):
      // The words weren't meant for the app.
      guard !summary.isEmpty else { return nil }
      if summary != last { said.append("you said \(ContextWriter.quoted(summary, limit: 400))") }
    case .failed(let message):
      said.append("that failed: \(ContextWriter.quoted(message, limit: 300))")
    case .stopped:
      said.append(
        "the user stopped you before it was done"
          + (done.isEmpty ? "" : ". By then you had: " + done.suffix(8).joined(separator: "; ")))
    }
    return said.joined(separator: ", ")
  }

  /// The task that goes on with a stopped one.
  private var isPickedUp: TaskID?

  /// "Go on": what the user stopped goes on, with everything that was done and said by then. After a restart as well, from what the app remembers.
  private func pickedUp(_ text: String, at time: MonotonicTime) async -> TaskRunner.Brief? {
    guard let new = Wording.goesOn(text), let last = await unfinished() else { return nil }
    let request = new.isEmpty ? last.request : last.request + ". " + new
    return TaskRunner.Brief(
      request: request, instruction: request,
      earlier: earlier + [
        "you had begun with exactly this, the user stopped you, and now they want you to go on with it. "
          + (last.done.isEmpty
            ? "Nothing had been done yet." : "Done by then: \(last.done.joined(separator: "; ")).")
          + " Look at the screen, do what's missing, and do nothing twice"
      ], recognizedAt: time)
  }

  private func unfinished() async -> (request: String, done: [String])? {
    if let stopped, -stopped.at.timeIntervalSinceNow < 86_400 {
      return (stopped.request, stopped.done)
    }
    guard let last = await dependencies.past.all().first, let done = last.done,
      -last.at.timeIntervalSinceNow < 7 * 86_400
    else { return nil }
    return (last.request, done)
  }

  private func taskEnded(_ id: TaskID, _ ending: TaskEnding) async {
    guard let runner = runners[id], ended.insert(id).inserted else { return }
    // Asked for once and together: the next request may come at any await, and has to find this task either running or over.
    let left = await runner.left(ending)
    transcripts[id] = left.transcript
    lastEnded = (id, left.done, clock.now())
    if instruction?.task == id { instruction?.done = left.done }
    if case .stopped(let cause) = ending, cause.isByUser {
      stopped = (left.request, left.done, Date())
    } else if case .finished(let summary) = ending, !summary.isEmpty, isPickedUp == id {
      stopped = nil
    }
    if let exchange = Self.exchange(
      left.transcript, request: left.request, ending, left.done)
    {
      earlier.append(exchange)
      earlier = earlier.suffix(8)
    }
    if let task = left.memory {
      let past = dependencies.past
      Task(priority: .utility) { await past.keep(task) }
    }
    if focused == id { setFocus(order.last { isActive($0) }) }
    if !order.contains(where: isActive) { stopWatching() }
    restScreenSoon()
    let clock = clock
    let delay = tuning.keepFinished
    Task { [weak self] in
      try? await clock.sleep(delay)
      await self?.forget(id)
    }
  }

  /// Nobody watches the screen while there's nothing to do. Each call starts the wait again.
  private func restScreenSoon() {
    screenRest?.cancel()
    let delay = tuning.screenRest
    screenRest = Task { [weak self] in
      do { try await Task.sleep(for: delay) } catch { return }
      await self?.restScreen(after: delay)
    }
  }

  private func restScreen(after delay: Duration) async {
    // The end of the task asks again. A paused one looks again when it goes on.
    guard !order.contains(where: isWorking) else { return }
    if await !environment.screen.rest(unusedFor: delay) { restScreenSoon() }
  }

  private func forget(_ id: TaskID) {
    guard runners.removeValue(forKey: id) != nil else { return }
    ended.remove(id)
    order.removeAll { $0 == id }
    environment.board.remove(id)
    dependencies.events.send(.taskRemoved(id))
    // Text only, but it shouldn't pile up either.
    if transcripts.count > 50 {
      let oldest = transcripts.sorted { Self.lastWord($0.value) < Self.lastWord($1.value) }
      for (old, _) in oldest.prefix(transcripts.count - 50) where runners[old] == nil {
        transcripts[old] = nil
      }
    }
  }

  // MARK: The user at the mouse and keyboard

  /// Waits until the user has let go, then tells the tasks.
  func userTookOver() {
    guard quiet == nil else { return }
    let takeover = dependencies.takeover
    let needed = tuning.quietAfterTakeover
    quiet = Task { [weak self, clock] in
      while takeover.idleTime < needed {
        do { try await clock.sleep(needed - takeover.idleTime) } catch { return }
      }
      await self?.userWentQuiet()
    }
  }

  private func userWentQuiet() async {
    quiet = nil
    guard dependencies.takeover.idleTime >= tuning.quietAfterTakeover else {
      return userTookOver()
    }
    dependencies.events.send(.userWentIdle)
    for id in order { await runners[id]?.userWentQuiet() }
    // A second touch during a snapshot finds the gate already closed, so the relay
    // won't start another timer. Keep watching until the new quiet period ends.
    if dependencies.takeover.idleTime < tuning.quietAfterTakeover { userTookOver() }
  }

  private func startWatching() {
    if budgetTicker == nil {
      let interval = tuning.budgetInterval
      budgetTicker = Task { [weak self, clock] in
        while true {
          do { try await clock.sleep(interval) } catch { return }
          await self?.checkBudget()
        }
      }
    }
  }

  private func stopWatching() {
    budgetTicker?.cancel()
    budgetTicker = nil
    permissionWatch?.cancel()
    permissionWatch = nil
  }

  /// Permissions are only polled while a task waits for one.
  private func watchPermissions() {
    guard permissionWatch == nil else { return }
    let changes = dependencies.permissions.changes()
    permissionWatch = Task { [weak self] in
      for await (kind, status) in changes where status == .granted {
        await self?.permissionGranted(kind)
      }
    }
  }

  private func watchInternet() {
    guard internetWatch == nil else { return }
    let changes = dependencies.internet.changes()
    internetWatch = Task { [weak self] in
      for await isThere in changes where isThere {
        // It's announced a moment before anything gets through.
        try? await Task.sleep(for: .milliseconds(300))
        await self?.internetIsBack()
      }
    }
  }

  private func internetIsBack() async {
    for id in order { await runners[id]?.internetIsBack() }
  }

  private func permissionGranted(_ kind: PermissionKind) async {
    for id in order { await runners[id]?.permissionGranted(kind) }
  }

  // MARK: Budget

  private func charge(_ event: UsageEvent) {
    accounts.add { [weak self, usage = dependencies.usage] in
      await usage.record(event)
      await self?.checkBudget()
    }
  }

  private func checkBudget() async {
    dependencies.events.send(.usage(await dependencies.usage.snapshot()))
    if let notice = await dependencies.usage.checkBudget() { await handle(notice) }
  }

  /// Checked before a task's first paid request.
  private func maySpend() async -> Bool {
    let snapshot = await dependencies.usage.snapshot()
    guard !snapshot.isUsedUp else {
      let words =
        snapshot.fractionUsed >= 1
        ? "This week's budget is used up. You can raise it in Settings."
        : "Today's limit is used up. You can raise it in Settings."
      dependencies.events.send(.problem(nil, words))
      return false
    }
    // The asking task can't wait for itself, so the consequences follow separately.
    if let notice = await dependencies.usage.checkBudget() {
      Task { await self.handle(notice) }
    }
    return true
  }

  private func handle(_ notice: BudgetNotice) async {
    dependencies.events.send(.budgetNotice(notice))
    switch notice.kind {
    case .banner: break
    case .pauseAndAsk:
      isBudgetOpen = true
      await dependencies.voice.stopListening()
      for runner in await paidRunners() { await runner.pause(.budget) }
    case .exhausted:
      isBudgetOpen = false
      await dependencies.voice.stopListening()
      for runner in await paidRunners() { await runner.stop(.budgetExhausted) }
    }
  }

  private func paidRunners() async -> [TaskRunner] {
    var paid: [TaskRunner] = []
    for runner in order.compactMap({ runners[$0] }) where isActive(runner.id) {
      if await runner.isPaid { paid.append(runner) }
    }
    return paid
  }

  func resolveBudgetPause(continuing: Bool) async {
    isBudgetOpen = false
    for runner in await paidRunners() {
      if continuing {
        await runner.budgetResolved()
      } else if case .paused(.budget) = await runner.state {
        await runner.stop(.stopButton)
      }
    }
  }

  // MARK: Speech

  func hear(_ event: VoiceEvent) async {
    if case .transcript(let update) = event {
      switch dependencies.session.route(update) {
      case .discard: return
      case .coordinator:
        dependencies.events.send(.voice(event))
        return
      case .engine: break
      }
    }
    dependencies.events.send(.voice(event))
    switch event {
    case .transcript(let update):
      restScreenSoon()
      await hear(update)
    case .stopOverheard:
      if order.contains(where: isActive) { await stopAll() }
    case .listening(true), .muted(false):
      Task { [environment] in await environment.connect() }
    case .speechStarted(let at):
      speaksSince = at
      // Whoever starts talking wants something done in a moment. Only listening isn't a reason to look at
      // the screen: the microphone is on for a minute each time the bar opens.
      Task { [environment] in await environment.warmUp() }
      restScreenSoon()
    case .speechEnded:
      // The last words follow within a moment. When they were left out, nothing may go on waiting for them: a task that
      // had paused on "stop" or "wait" once stood still for good.
      let utterance = speech.utterance
      Task { [weak self, clock] in
        try? await clock.sleep(.milliseconds(1200))
        await self?.closeSpeech(utterance)
      }
    case .listening(false), .muted(true), .failed: await endSpeech()
    default: break
    }
  }

  /// Until the sentence is over, or nothing more comes.
  private func holdStill(_ runner: TaskRunner) async {
    guard !speech.isHolding, await runner.state.isRunning else { return }
    if case .needsReview = await runner.state { return }
    speech.isHolding = true
    await runner.pause(.listening)
    let utterance = speech.utterance
    Task { [weak self, clock, tuning] in
      try? await clock.sleep(tuning.longestSentence)
      await self?.closeHold(utterance)
    }
  }

  /// A film in the background talks without end. The task doesn't wait for that.
  private func closeHold(_ utterance: Int?) async {
    guard speech.utterance == utterance, speech.isHolding else { return }
    speech.isHolding = false
    if let focused { await runners[focused]?.stopListening() }
  }

  private func closeSpeech(_ utterance: Int?) async {
    guard speech.utterance == utterance, !speech.isClosed else { return }
    await endSpeech()
  }

  /// "Click on that one": where the mouse is now is what they mean, not where it is once they've finished.
  private func notePointing(_ text: String) {
    guard pointed == nil, Pointing.isMeant(by: text) else { return }
    let reader = dependencies.pointer
    pointed = Task { await reader.pointing() }
  }

  /// Everything that's under way ends, at once and without a word about it.
  private func stopAll() async {
    speech.isHolding = false
    (awaited, instruction) = (nil, nil)
    await dependencies.voice.stopSpeaking()
    let running = order.filter(isActive)
    await stop(nil, .stopButton)
    // "Go on" may come right behind it.
    for id in running { await taskEnded(id, .stopped(.stopButton)) }
  }

  /// "Stop" comes before everything else, whatever is said around it. Returns what's left to do, and nil when that was all.
  private func withoutStop(_ update: TranscriptUpdate) async -> TranscriptUpdate? {
    guard let stop = StopWish.find(in: update.text), ordered == nil || speech.hasStopped else {
      // "Stop … the music": it went on.
      speech.stopSeenAt = nil
      return update
    }
    if !speech.hasStopped {
      let now = clock.now()
      // The recognizer reads five times a second. Twice "stop" and nothing behind it is a stop. Waiting for the end of the sentence never ends with
      // other people in the room.
      let isSettled =
        update.isFinal || update.isLikelyOver || stop.isCertain
        || speech.stopSeenAt.map { now - $0 >= .milliseconds(150) } ?? false
      guard isSettled else {
        speech.stopSeenAt = speech.stopSeenAt ?? now
        if let focused, isActive(focused), let running = runners[focused] {
          await holdStill(running)
        }
        return nil
      }
      await stopAll()
      speech = SpeechSession(utterance: update.utterance)
      speech.hasStopped = true
    }
    // "No wait, stop it. Can you open …": what they want instead, and nothing else that's only talk.
    guard let start = OrderWords.start(in: stop.rest) else {
      if update.isFinal { await endSpeech() }
      return nil
    }
    var rest = update
    (rest.stableText, rest.volatileText) = (String(stop.rest[start...]), "")
    return rest
  }

  /// Somebody else in the room, most likely: their voice isn't certainly the user's, nobody has called the app, and it's no order either.
  private func isOnlyTalk(_ update: TranscriptUpdate) async -> Bool {
    guard update.speaker.isInDoubt, awaited == nil, !Wording.namesTheApp(update.text),
      !OrderWords.isOne(update.text), Wording.agreement(update.text) == nil
    else { return false }
    return await !isAnswer(update.text)
  }

  private func hear(_ heard: TranscriptUpdate) async {
    if heard.utterance != speech.utterance {
      pointed = nil
      await endSpeech()
      speech = SpeechSession(utterance: heard.utterance)
      if let instruction, (speaksSince ?? heard.at) <= instruction.until {
        speech.before = instruction
      }
      instruction = nil
      // It counts when they begin to speak. The sentence itself may take a while.
      if let ordered, clock.now() > ordered.until { self.ordered = nil }
    }
    byEar = heard.byEar
    if !byEar.isEmpty, let task = speech.task ?? focused { await runners[task]?.heard(byEar) }
    if heard.isFinal, heard.text.isEmpty { return await endSpeech() }
    guard !speech.isClosed, !heard.text.isEmpty, let update = await withoutStop(heard) else {
      return
    }
    if await isOnlyTalk(update) {
      // "And then …": it takes a second to know whose voice it is, and until then the user may be going on. Holding still costs nothing.
      if !update.isFinal, Self.isMore(update.text), let focused, isActive(focused),
        let running = runners[focused]
      {
        await holdStill(running)
      }
      if update.isFinal { await endSpeech() }
      return
    }
    notePointing(update.text)
    // Ahead of everything else, whatever is open, asked or begun.
    if asksToQuit(update.text) {
      guard update.isFinal else { return }
      speech.isClosed = true
      dependencies.events.send(.quitRequested)
      return
    }
    if !update.isFinal, speech.started == nil, QuitWish.mayBegin(update.text) { return }
    if MuteWish.isMeant(by: update.text) {
      guard update.isFinal else {
        // Seen at once. It only counts when nothing follows: "mute the music" is something else.
        if !speech.mayMute { dependencies.events.send(.muteExpected(true)) }
        speech.mayMute = true
        return
      }
      speech.mayMute = false
      dependencies.events.send(.muteRequested)
      return await endSpeech()
    }
    if speech.mayMute {
      speech.mayMute = false
      dependencies.events.send(.muteExpected(false))
    }
    if speech.started == nil, let page = OwnPage.asked(for: update.text) {
      guard update.isFinal else { return }
      dependencies.events.send(.pageRequested(page))
      return await endSpeech()
    }
    if speech.started == nil, focused.map({ !isActive($0) }) ?? true {
      // With nothing under way there's nothing to stop, and nothing to say about it either.
      if Wording.callsStop(update.text) {
        guard update.isFinal else { return }
        await dependencies.voice.stopSpeaking()
        return await endSpeech()
      }
      if Wording.goesOn(update.text) != nil, await unfinished() != nil {
        guard update.isFinal else { return }
        if let brief = await pickedUp(update.text, at: update.at) {
          speech.task = await begin(brief)
          isPickedUp = speech.task
          return await endSpeech()
        }
      }
    }
    // A skill is explained in whole sentences. Nothing in it is a command.
    if speech.started == nil, awaited != nil || SkillRequest.mayBegin(update.text) {
      guard update.isFinal else { return }
      if await learnSkill(update.text, during: focused.flatMap { isActive($0) ? runners[$0] : nil })
      {
        return await endSpeech()
      }
    }
    if speech.started == nil, ordered != nil, Self.callsOff(update.text),
      focused.map({ !isActive($0) }) ?? true
    {
      guard update.isFinal else { return }
      await callOff()
      return await endSpeech()
    }
    if speech.started == nil, let ordered, belongs(update.text, to: ordered.words) {
      guard update.isFinal else { return }
      await add(update.text, toOrder: ordered.words, pause: tuning.orderPause)
      return await endSpeech()
    }
    if update.isFinal, speech.started == nil, await !isAnswer(update.text) {
      if Wording.asksToHide(update.text) {
        dependencies.events.send(.hideRequested)
        return await endSpeech()
      }
      if Wording.asksToShow(update.text) { return await endSpeech() }
      if let key = await sendingKey(update.text) {
        speech.task = await begin(
          TaskRunner.Brief(
            request: update.text, commands: [key], earlier: earlier, recognizedAt: update.at))
        return await endSpeech()
      }
      if await code(update.text, pause: tuning.orderPause) { return await endSpeech() }
      // "Undo that" is about what was just done, and the keyboard shortcut would undo something else.
      if environment.takeback(update.text) != nil,
        focused.map({ !isActive($0) }) ?? true
      {
        speech.task = await submit(
          TaskRequest(text: update.text, origin: .voice, placement: .newTask, createdAt: update.at))
        return await endSpeech()
      }
    }
    // Whether that's all is only known at the end of the sentence.
    if !update.isFinal, speech.started == nil, environment.takeback(update.text) != nil { return }
    if let request = ModelWish(update.text),
      dependencies.safety.containsSecret(update.text) == nil
    {
      guard update.isFinal else { return }
      return await hear(request, update)
    }
    if speech.started == nil, !update.isFinal, ModelWish.mayBegin(update.text) { return }
    defer { lastReading = (update.utterance, update.text) }
    await openUp(for: update)
    let running = focused.flatMap { isActive($0) ? runners[$0] : nil }

    if let running, speech.started == nil {
      // "Stop!" can't wait for the end of a sentence. If it turns out to be the start of one, the
      // task simply goes on.
      if Wording.isStop(update.text) {
        if update.isFinal {
          speech.isClosed = true
          return await running.stop(.stopButton)
        }
        await holdStill(running)
        return
      }
      // Whoever talks while it works wants something. It holds still at the second word and hears them out: working on
      // meanwhile is what made people feel ignored.
      if !update.isFinal, Wording.isTalk(update.text),
        !update.speaker.isInDoubt || Self.isMore(update.text) || Wording.namesTheApp(update.text)
          || OrderWords.isOne(update.text)
      {
        await holdStill(running)
      }
      if case .paused(.waitingForAnswer) = await running.state {
        guard update.isFinal else { return }
        speech.isClosed = true
        return await running.answer(update.text)
      }
    }

    // Words about words count as a whole sentence, or "learn the word …" would already start a task.
    if speech.started == nil, VocabularyRequest.mayBegin(update.text) {
      guard update.isFinal else { return }
      if let rest = learnWord(update.text) {
        if let running, !rest.isEmpty {
          await steer(running, rest)
        } else if !rest.isEmpty {
          _ = await submit(
            TaskRequest(text: rest, origin: .voice, placement: .newTask, createdAt: update.at))
        }
        return await endSpeech()
      }
    }
    defer { if update.isFinal { lastWords = update.text } }

    if !update.isFinal, speech.started == nil, running == nil, awaited == nil,
      await openEarly(update)
    {
      return
    }

    // An order for software counts as a whole, at the end of the sentence. Whoever thought ahead about its beginning would have that built.
    if !update.isFinal, speech.started == nil, await codingWish(in: update.text) != nil { return }

    // They had only paused, so it's all one instruction. The task has held still since the second word.
    if let before = speech.before {
      if let running, before.task == running.id, speech.isAhead || goesOn(update.text) {
        return await hear(before.text + " " + update.text, for: running, update)
      }
      // Heard halfway, "no wait" may still be something else, so it's asked anew each time.
      if !isActive(before.task), speech.followsUp || refersBack(update.text) {
        return await followUp(before, update)
      }
    }
    // The same when they've paused within a sentence, and the model has thought about its beginning or an app was opened already.
    if let own = speech.task.flatMap({ isActive($0) ? runners[$0] : nil }) {
      if speech.isAhead { return await hear(update.text, for: own, update) }
      if await finishCommands(of: own, update) { return }
    }
    if update.isLikelyOver, !update.isFinal, speech.started == nil, running == nil,
      Self.isForTheModel(update.text, dependencies.instant)
    {
      // Most pauses after a whole sentence are its end. Thinking begins now instead of half a second later.
      (speech.started, speech.isAhead) = (.model(update.text), true)
      speech.consume(update.text)
      speech.task = await begin(
        TaskRunner.Brief(
          request: update.text, isOpenEnded: true, thinksAhead: true, instruction: update.text,
          earlier: earlier, recognizedAt: update.at))
      return
    }

    let context = SpeculationContext(
      started: speech.started, consumedText: speech.consumed, hasRunningTask: running != nil,
      frontmostApp: dependencies.accessibility.cachedSnapshot?.app)
    let decision = environment.latency.measure(.speculationDecision) {
      dependencies.speculation.consider(update, context: context)
    }
    if decision != .wait { dependencies.events.send(.speculation(decision)) }
    await act(on: decision, update, running)
    if update.isFinal { keepInstruction(update.text) }
  }

  // MARK: While they're still speaking

  /// "Can you play … Blinding Lights on Spotify": they had paused, and the model has thought about the beginning. That mustn't keep Spotify from coming
  /// up, or make a quick command wait for the model. Thinking begins anew where it's needed.
  private func openUp(for update: TranscriptUpdate) async {
    guard speech.isAhead, speech.before == nil, !speech.followsUp, let task = speech.task,
      isActive(task), let runner = runners[task], await runner.hasDoneNothing
    else { return }
    if update.isFinal {
      guard let parsed = dependencies.instant.parse(Wording.withoutCallings(update.text)),
        parsed.remainder == nil, isWellHeard(parsed.command)
      else { return }
    } else {
      guard await earlyCommand(update) != nil else { return }
    }
    await runner.stop(.replaced)
    await taskEnded(task, .stopped(.replaced))
    (speech.started, speech.task, speech.isAhead, speech.consumed) = (nil, nil, false, "")
  }

  /// The app or page a sentence is about, as soon as that's certain, and the words that are done with it.
  private func earlyCommand(_ update: TranscriptUpdate) async -> (InstantCommand, String)? {
    let before = lastReading?.utterance == update.utterance ? lastReading?.text : nil
    let (apps, moves) = (dependencies.apps, dependencies.moves)
    let early = EarlyApp(resolve: apps.resolve, sites: moves.websites, apps: apps.installedApps)
    var (command, consumed): (InstantCommand?, String) = (nil, "")
    if let found = early.find(
      in: update.text, before: before, isOver: update.isLikelyOver)
    {
      consumed = found.consumed
      command = found.app.map(InstantCommand.openApp) ?? .direct(.go(found.name, kind: nil))
    } else if let before, let id = player(for: before), player(for: update.text) == id,
      let app = apps.resolve(id)
    {
      // "Play Brazilian funk": the player comes up while they say what.
      command = .openApp(app)
    }
    guard let command, !speech.commands.contains(command) else { return nil }
    if case .openApp(let app) = command {
      // This app is never opened, and one that's in front already needn't be.
      guard app.bundleID != AppIdentity.bundleID,
        await dependencies.accessibility.frontmostApp()?.bundleID != app.bundleID
      else { return nil }
    }
    return (command, consumed)
  }

  /// Brings up the app they've named, and nothing else. What's to be done in it waits for the end of the sentence.
  private func openEarly(_ update: TranscriptUpdate) async -> Bool {
    guard let (command, consumed) = await earlyCommand(update),
      speech.commands.insert(command).inserted
    else { return false }
    speech.started = .instant(command)
    speech.consume(consumed)
    speech.task = await begin(
      TaskRunner.Brief(
        request: consumed.isEmpty ? update.text : consumed, isOpenEnded: true, commands: [command],
        earlier: earlier, recognizedAt: update.at))
    return true
  }

  private func player(for words: String) -> String? {
    guard case .direct(let move)? = dependencies.instant.parse(words)?.command else { return nil }
    return dependencies.moves.app(for: move)
  }

  /// "Open YouTube and play lo-fi beats": on YouTube, and not in the app that usually plays music. Nil when that takes somebody who thinks.
  private func within(_ command: InstantCommand) -> InstantCommand? {
    var site: String?
    var isPlayer = true
    for one in speech.commands {
      if case .direct(.go(let name, nil)) = one { site = name }
      if case .openApp(let app) = one, let id = app.bundleID {
        isPlayer = dependencies.moves.app(for: .play("", app: app.name)) == id
      }
    }
    switch command {
    case .direct(.play(let words, nil)):
      if let site { return .direct(.play(words, app: site)) }
      return isPlayer ? command : nil
    case .direct(.search(let words, nil)):
      return site.map { .direct(.search(words, place: $0)) } ?? command
    default: return command
    }
  }

  // MARK: One instruction, however often they pause

  /// The model gets all of it each time. In a pause it may think, and only when it's over something is done.
  private func hear(_ whole: String, for runner: TaskRunner, _ update: TranscriptUpdate) async {
    guard update.isFinal || update.isLikelyOver else { return }
    speech.started = speech.started ?? .model(whole)
    (speech.task, speech.isAhead) = (runner.id, true)
    await runner.notice(pointed)
    await runner.hear(whole: whole, isAhead: !update.isFinal)
    speech.isHolding = false
    await runner.resume(isExplicit: false)
    guard update.isFinal else { return }
    keepInstruction(whole)
    await endSpeech()
  }

  /// "Open Mail." is done at once, and then comes "and find the last one from Anna". The model hears both, and what's done already.
  private func followUp(_ before: Instruction, _ update: TranscriptUpdate) async {
    guard update.isFinal || update.isLikelyOver else { return }
    let whole = before.text + " " + update.text
    speech.followsUp = true
    if let own = speech.task.flatMap({ isActive($0) ? runners[$0] : nil }) {
      return await hear(whole, for: own, update)
    }
    (speech.started, speech.isAhead) = (.model(whole), true)
    let done = before.done ?? []
    speech.task = await begin(
      TaskRunner.Brief(
        request: whole, isOpenEnded: !update.isFinal, thinksAhead: !update.isFinal,
        instruction: whole,
        earlier: earlier + [
          "they had only paused while speaking, and the first part of what they want is over"
            + (done.isEmpty ? "" : ": \(done.joined(separator: "; "))")
            + ". Do the rest, and nothing twice"
        ], recognizedAt: update.at))
    guard update.isFinal else { return }
    keepInstruction(whole)
    await endSpeech()
  }

  /// "And …", "no, …": words that need what came before.
  private func refersBack(_ text: String) -> Bool {
    guard let first = Wording.normalized(text).split(separator: " ").first.map(String.init) else {
      return false
    }
    let isCommand =
      dependencies.instant.parse(Wording.withoutCallings(text)).map { $0.remainder == nil } ?? false
    return !isCommand && Wording.agreement(text) != true
      && (Self.links.contains(first) || Self.corrections.contains(first)
        || Wording.isCorrection(text))
  }

  private static let links: Set = [
    "and", "then", "or", "but", "also", "with", "plus", "because", "after", "afterwards", "next",
    "und", "dann", "oder", "aber", "auch", "mit", "weil", "danach", "außerdem", "anschließend",
  ]
  private static let corrections: Set = [
    "no", "nope", "wait", "sorry", "actually", "rather", "nein", "nee", "warte", "doch",
    "sondern",
  ]

  /// Begins like something that goes on: "and then", "also", "it should have a pool".
  private static func isMore(_ text: String) -> Bool {
    Wording.normalized(text).split(separator: " ").first.map {
      links.contains(String($0)) || ["it", "it's", "they", "es", "sie", "er"].contains(String($0))
    } ?? false
  }

  /// Whether that still belongs to what they said a moment ago. A quick command, the app called by its name and a thank-you don't.
  private func goesOn(_ text: String) -> Bool {
    if let first = Wording.normalized(text).split(separator: " ").first,
      Self.links.contains(String(first))
    {
      return true
    }
    let isCommand = dependencies.instant.parse(text).map { $0.remainder == nil } ?? false
    return !isCommand && Wording.replacement(text) == nil && !Wording.asksForParallelTask(text)
      && Wording.agreement(text) == nil && !SmallTalk.isThanks(text)
      && Wording.button(in: text) == nil
      && MemoryRequest(text) == nil
  }

  /// "Open Mail" is done already. What comes behind it is done the same way, or the model gets the whole sentence. False when nothing does.
  private func finishCommands(of runner: TaskRunner, _ update: TranscriptUpdate) async -> Bool {
    guard !speech.commands.isEmpty, update.isFinal || update.isLikelyOver else { return false }
    var rest = speech.unconsumed(in: update.text)
    guard !rest.isEmpty, !isOnlyAReason(rest) else { return false }
    var commands: [InstantCommand] = []
    while commands.count < 4,
      let parsed = dependencies.instant.parse(Wording.withoutCallings(rest)),
      let command = within(parsed.command), isWellHeard(command)
    {
      commands.append(command)
      rest = parsed.remainder ?? ""
    }
    if rest.isEmpty {
      // Whether that's all is only known at the end.
      guard update.isFinal else { return true }
      await runner.hears(all: update.text)
      for command in commands { await runner.add(command) }
      keepInstruction(update.text)
      await endSpeech()
    } else {
      await hear(update.text, for: runner, update)
    }
    return true
  }

  private func keepInstruction(_ text: String) {
    guard let task = speech.task else { return }
    instruction = Instruction(
      text: text, task: task, until: clock.now() + tuning.thinkingPause,
      done: lastEnded?.id == task ? lastEnded?.done : nil)
  }

  /// "… and a contact form", after a pause to think. "And open Mail" is something new.
  private func belongs(_ text: String, to order: String) -> Bool {
    guard OrderTail.goesOn(text, after: order), !Wording.isStop(text) else { return false }
    let rest = OrderTail.withoutStart(text)
    return dependencies.instant.parse(rest) == nil && !Wording.asksToHide(rest)
      && !Wording.asksToQuit(rest) && dependencies.safety.containsSecret(text) == nil
  }

  private static func callsOff(_ text: String) -> Bool {
    Wording.isStop(text) || Wording.takesBack(text)
  }

  /// "Never mind", right after an order: it was a slip, or misheard.
  private func callOff() async {
    ordered = nil
    let isGerman = lastWords.map(Tongue.isGerman) ?? false
    if let answer = try? await dependencies.coding.answer(.stop(project: nil), isGerman: isGerman) {
      dependencies.events.send(.reply(focused ?? TaskID(), Reply(text: answer)))
    }
  }

  private func add(_ text: String, toOrder order: String, pause: Duration) async {
    guard let project = await dependencies.coding.projects().first,
      let answer = try? await dependencies.coding.tell(project.id, text)
    else { return }
    ordered = (order + " " + text, clock.now() + pause)
    dependencies.events.send(.reply(focused ?? TaskID(), Reply(text: answer)))
  }

  /// "Build me a website", "how far are Codex and Claude?" Nobody has to think about that, and whatever is under way isn't disturbed by it.
  private func code(_ text: String, pause: Duration) async -> Bool {
    guard let wish = await codingWish(in: text) else { return false }
    let coding = dependencies.coding
    let request: CodingRequest =
      switch wish {
      case .build(let goal):
        .start(CodingOrder(goal: goal, only: CodingWish.worker(in: text)))
      case .repair(let goal, let folder): .start(CodingOrder(goal: goal, folder: folder))
      case .change(let words): .change(project: nil, words: words)
      case .status: .status(project: nil)
      case .stop: .stop(project: nil)
      case .goOn: .goOn(project: nil)
      case .open: .open(project: nil)
      }
    do {
      let answer = try await coding.answer(request, isGerman: Tongue.isGerman(text))
      if case .start = request { ordered = (text, clock.now() + pause) }
      dependencies.events.send(.reply(focused ?? TaskID(), Reply(text: answer)))
    } catch {
      dependencies.events.send(
        .problem(nil, (error as? CodingError)?.message ?? "That didn't work. Please try again."))
    }
    return true
  }

  private func codingWish(in text: String) async -> CodingWish? {
    let (coding, apps) = (dependencies.coding, dependencies.apps)
    guard !(coding is NoCoding), dependencies.safety.containsSecret(text) == nil else {
      return nil
    }
    // What was finished yesterday can still be asked about.
    let projects = await coding.projects()
    let isBusy = projects.contains {
      !$0.phase.isOver || -($0.finishedAt ?? .distantPast).timeIntervalSinceNow < 86_400
    }
    let isFresh = projects.contains(where: \.isNews)
    return CodingWish(
      text, isBusy: isBusy, isFresh: isFresh, folders: { coding.places() },
      isApp: { apps.resolve($0)?.confidence == 1 })
  }

  /// The name is heard in many ways. Something close to it is the app, as long as no other one is called that.
  private func asksToQuit(_ text: String) -> Bool {
    let apps = dependencies.apps
    return QuitWish.isMeant(by: text) {
      apps.resolve($0).map { $0.confidence == 1 && $0.bundleID != AppIdentity.bundleID } ?? false
    }
  }

  /// "Click send", with the cursor in something that's written: Return sends it, now. Nil when the button has to be found.
  private func sendingKey(_ text: String) async -> InstantCommand? {
    guard SendWish.isMeant(by: text), focused.map({ !isActive($0) }) ?? true else { return nil }
    let app = await dependencies.accessibility.frontmostApp()
    guard let chord = SendWish.chord(in: app?.bundleID) else { return nil }
    // Many apps don't tell where the cursor is. Where that's known, it has to be a field, and not an empty one.
    let field = await dependencies.accessibility.focusedElement()
    if let field, !field.isEditable || field.value?.isEmpty == true { return nil }
    return .press(chord: chord)
  }

  /// "Shall I hide the sidebar or show it?" "Hide." The app itself is only meant when it's called by its name.
  private func isAnswer(_ text: String) async -> Bool {
    guard !Wording.namesTheApp(text), let focused, isActive(focused), let runner = runners[focused],
      case .paused(.waitingForAnswer) = await runner.state
    else { return false }
    return true
  }

  /// "Play Maskinada": the recognizer has only written down how it sounded. Nothing is called that, and the model knows which song it is.
  private func isWellHeard(_ command: InstantCommand) -> Bool {
    let words: String
    switch command {
    case .direct(.play(let what, _)), .direct(.search(let what, _)): words = what.lowercased()
    default: return true
    }
    return !dependencies.internet.isThere
      || !byEar.contains { part in
        part.heard.lowercased().split(separator: " ").contains { words.contains($0) }
      }
  }

  /// Not for the memory, the vocabulary, a single button or anything else that needs no model.
  private static func isForTheModel(_ text: String, _ instant: any InstantHandling) -> Bool {
    MemoryRequest(text) == nil && instant.parse(text) == nil && Wording.button(in: text) == nil
      && !Wording.isStop(text) && !Wording.asksToQuit(text) && !Wording.asksToHide(text)
      && !Wording.asksToShow(text) && CodingWish(text, isBusy: true) == nil
      // A picture costs more than most requests. It's only begun once.
      && !Wording.asksForPicture(text)
  }

  private func act(
    on decision: SpeculationDecision, _ update: TranscriptUpdate, _ running: TaskRunner?
  ) async {
    let target = speech.task.flatMap { isActive($0) ? runners[$0] : nil } ?? running
    // Opening an app does no harm. Everything else waits until they've said all of it: whoever begins with the first half of a sentence
    // misses the second.
    guard update.isFinal || decision.isCommand else { return }
    switch decision {
    case .wait: break
    case .start(.instant(let command)):
      // Never from unfinished speech, whatever the speculator thinks.
      guard !command.requiresFinalSpeech || update.isFinal else { return }
      // What's under way gets the whole sentence, not its first words.
      guard update.isFinal || target == nil || target?.id == speech.task else { return }
      guard speech.commands.insert(command).inserted else {
        // Done already, while they were still speaking.
        if update.isFinal { await endSpeech() }
        return
      }
      let words = speech.words(of: update.text, parsedBy: dependencies.instant)
      speech.started = speech.started ?? .instant(command)
      speech.consume(words)
      if let target, target.id != speech.task {
        // The task has the mouse, so it does this as well.
        if command.usesInput { return await hand(words, to: target, .addition) }
      } else if let target {
        return await target.add(command)
      }
      speech.task = await begin(
        TaskRunner.Brief(
          request: words, isOpenEnded: !update.isFinal, commands: [command], earlier: earlier,
          recognizedAt: update.at))
    case .start(.model(let text)):
      let new = speech.unconsumed(in: text)
      guard !new.isEmpty, !isOnlyAReason(new) else { return }
      // What needs no model waits for the end of the sentence: "set a timer for 12 minutes, for the pasta" is one timer with a name.
      if !update.isFinal, speech.started == nil, dependencies.instant.parse(new) != nil { return }
      speech.started = speech.started ?? .model(text)
      speech.consume(new)
      if let target, target.id == speech.task || !Wording.asksForParallelTask(new) {
        return await hand(new, to: target, .addition)
      }
      speech.task = await begin(
        TaskRunner.Brief(
          request: new, isOpenEnded: !update.isFinal, instruction: new, earlier: earlier,
          recognizedAt: update.at))
    case .append(let text): await passOn(text, .addition, to: target, update)
    case .detail(let text): await passOn(text, .detail, to: target, update)
    case .correct(let text):
      let new = speech.unconsumed(in: text)
      speech.consume(new)
      guard let target else { return await startOver(with: new, update) }
      speech.task = target.id
      await target.openInput()
      await target.notice(pointed)
      await target.add(new, kind: .addition, isCorrection: true)
      await target.resume(isExplicit: false)
    case .finish(let remainder):
      if let remainder {
        var new = speech.unconsumed(in: remainder)
        if !new.isEmpty, !isOnlyAReason(new) {
          speech.consume(new)
          if let target {
            // "Remember that…" counts in the middle of a task, too. A new task looks for it itself.
            new = await remember(new, during: target)
            if !new.isEmpty, target.id != speech.task,
              let next = await pushAside(target, for: new)
            {
              speech.isHolding = false
              speech.task = await submit(
                TaskRequest(
                  text: next, origin: .voice, placement: .newTask, createdAt: update.at))
            } else if !new.isEmpty {
              await steer(target, new)
              speech.task = target.id
            }
          } else {
            speech.task = await submit(
              TaskRequest(
                text: new, origin: .voice, placement: .newTask, createdAt: update.at))
          }
        }
      }
      await endSpeech()
    }
    if update.isFinal, !speech.isClosed { await endSpeech() }
  }

  private func passOn(
    _ text: String, _ kind: UserMessage.Kind, to target: TaskRunner?, _ update: TranscriptUpdate
  ) async {
    let new = speech.unconsumed(in: text)
    guard !new.isEmpty, !isOnlyAReason(new) else { return }
    speech.consume(new)
    if let target {
      await hand(new, to: target, kind)
    } else {
      await startOver(with: new, update)
    }
  }

  /// What follows a command that's done already, and only says what it was for.
  private func isOnlyAReason(_ text: String) -> Bool {
    !speech.commands.isEmpty && Wording.isOnlyAReason(text)
  }

  /// More speech, but the task it was for is over already.
  private func startOver(with text: String, _ update: TranscriptUpdate) async {
    guard !text.isEmpty else { return }
    speech.started = speech.started ?? .model(text)
    speech.task = await begin(
      TaskRunner.Brief(
        request: text, isOpenEnded: !update.isFinal, instruction: text, earlier: earlier,
        recognizedAt: update.at))
  }

  private func hand(_ text: String, to target: TaskRunner, _ kind: UserMessage.Kind) async {
    // Somebody speaks while it works: that changes its course now, not after the current steps.
    let isNew = speech.task != target.id && kind != .detail && !Wording.isForLater(text)
    let isWaiting = if case .needsReview = await target.state { true } else { false }
    speech.task = target.id
    await target.openInput()
    await target.notice(pointed)
    await target.add(text, kind: kind, isCorrection: isNew && !isWaiting)
    await target.resume(isExplicit: false)
  }

  /// The utterance is over: nothing more will come for its task.
  private func endSpeech() async {
    if speech.mayMute {
      speech.mayMute = false
      dependencies.events.send(.muteExpected(false))
    }
    if speech.isHolding, !dependencies.session.suspended, let focused {
      await runners[focused]?.stopListening()
    }
    let task = speech.task
    let wasOpen = !speech.isClosed && speech.utterance != nil
    speech.isClosed = true
    speech.isHolding = false
    if wasOpen { dependencies.speculation.reset() }
    if let task { await runners[task]?.closeInput() }
  }
}

/// What somebody wants done, in full, and who does it.
struct Instruction: Sendable {
  var text: String
  var task: TaskID
  var until: MonotonicTime
  /// What came of it, once it's over.
  var done: [String]?
}

extension SpeculationDecision {
  fileprivate var isCommand: Bool { if case .start(.instant) = self { true } else { false } }
}

/// What has become of the current utterance, so that every word is used once.
struct SpeechSession: Sendable {
  var utterance: Int?
  var started: FirstStep?
  var consumed = ""
  var commands: Set<InstantCommand> = []
  /// The task the words go to.
  var task: TaskID?
  /// The model has all the words so far, and gets all of them again when more come.
  var isAhead = false
  /// It goes on with what a task before this one was about.
  var followsUp = false
  /// What they said right before, when this may still belong to it.
  var before: Instruction?
  /// Paused on the word "stop", until it's clear whether that was all.
  var isHolding = false
  /// The microphone is shown as muted already, until it's clear that this was all.
  var mayMute = false
  /// When "stop" was read for the first time, as long as it may still become "stop the music".
  var stopSeenAt: MonotonicTime?
  /// Everything was stopped in this sentence. Only what comes behind it counts.
  var hasStopped = false
  var isClosed = false

  mutating func consume(_ words: String) {
    consumed = consumed.isEmpty ? words : consumed + " " + words
  }

  /// Leaves out what was handed over before, in case the same words come again.
  func unconsumed(in text: String) -> String {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !consumed.isEmpty else { return text }
    let used = Wording.normalized(consumed)
    let all = Wording.normalized(text)
    // The start of the utterance once more. A single word could be a new one.
    if used.hasPrefix(all + " "), all.contains(" ") { return "" }
    let count = used.split(separator: " ").count
    // The last reading may write a word differently: "open kito", then "open Kaido and …".
    let start = all.split(separator: " ").prefix(count).joined(separator: " ")
    guard start == used || count > 1 && Vocabulary.soundsLike(start, used) else { return text }
    // Counted on the original, which still has its punctuation.
    var words = text.split(whereSeparator: \.isWhitespace)
    var dropped = 0
    while dropped < count, let first = words.first {
      dropped += Wording.normalized(String(first)).split(separator: " ").count
      words.removeFirst()
    }
    return words.joined(separator: " ")
  }

  /// The part of an utterance an instant command took up. The rest is still to come.
  func words(of text: String, parsedBy instant: any InstantHandling) -> String {
    let fresh = unconsumed(in: text)
    guard let rest = instant.parse(fresh)?.remainder, fresh.hasSuffix(rest) else { return fresh }
    return String(fresh.dropLast(rest.count)).trimmingCharacters(in: .whitespaces)
  }
}
