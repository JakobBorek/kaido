import Foundation
import WingsuitCore

// One turn: put the request together, send it, read the reply, store what came of it.

extension TaskRunner {
  // MARK: Putting it together

  func assemble(_ attempt: Int) async {
    do {
      async let mind: Void = bringToMind()
      try await prepareModel()
      try await takeInputIfFree()
      guard machine.isCurrent(attempt) else { return }
      let screenReadyAt = await waitForScreen(attempt)
      guard machine.isCurrent(attempt) else { return }

      let picture = try await newestPicture()
      let list = await elementList.current(for: picture.geometry)
      guard machine.isCurrent(attempt) else { return }
      noteSuspiciousText(in: list)
      let places = await whereThingsAre(list?.snapshot)

      let keyframes = await motionPictures(for: picture.geometry)
      // Also from earlier tasks: "a bit more to the right" is a new one.
      let marks = await environment.overlay.marks()
      let elsewhere = await whatElseIsOpen()
      await notePointed(in: picture.geometry)
      await mind
      guard machine.isCurrent(attempt) else { return }

      let userTurn = userTurn(
        picture: picture, list: list, places: places, elsewhere: elsewhere, keyframes: keyframes,
        marks: marks)
      var next = conversation
      if !resumesReply { next.append(userTurn) }
      let advice = needsCompaction
      if advice != .unnecessary {
        do {
          next = try await compacted(next, userTurn: userTurn, attempt: attempt)
        } catch {
          try Task.checkCancellation()
          guard advice == .recommended, !(error is CancellationError) else { throw error }
          // The original history still fits. Let the next reply refresh the estimate.
          needsCompaction = .unnecessary
        }
        guard machine.isCurrent(attempt) else { return }
      }
      send(next, picture: picture, list: list, readyAt: screenReadyAt, attempt: attempt)
    } catch {
      guard machine.isCurrent(attempt) else { return }
      machine.giveUpAssembly(attempt: attempt)
      handle(error)
    }
  }

  /// What "that one" is, so nobody has to ask.
  private func notePointed(in geometry: FrameGeometry) async {
    guard let pointed else { return }
    self.pointed = nil
    guard let found = await clock.within(tuning.pointing, { await pointed.value }) ?? nil else {
      return
    }
    var line: String
    if geometry.region.contains(found.point) {
      let place = geometry.imagePoint(for: found.point)
      line =
        "their own mouse was at \(Int(place.x.rounded())),\(Int(place.y.rounded())) when they said it"
    } else {
      let display = dependencies.displays.displays().first { $0.frame.contains(found.point) }
      line =
        "their own mouse was on \(display.map { "display \($0.index)" } ?? "another display") when they said it"
    }
    if let element = found.element, !element.isSecure {
      let name = [element.label, element.value ?? ""].first { !$0.isEmpty }
      line += ", on \(element.id) \(element.role)"
      if let name { line += " \(ContextWriter.quoted(name, limit: 100))" }
    }
    line += ". “That one”, “this” and “here” mean what's there: never ask which one"
    if let selection = found.selection {
      line += ". They've selected this text: \(ContextWriter.quoted(selection, limit: 1500))"
    }
    draft.note(line)
  }

  /// Keeps what the last press has brought to light, and says what's behind the other tabs, as far as earlier tasks have seen it.
  private func whereThingsAre(_ screen: AXSnapshot?) async -> String? {
    defer { pressed = [] }
    guard let screen else { return nil }
    let app = AppPlaces.key(screen)
    let past = dependencies.past
    if pressed.count == 1, let (door, before) = pressed.first,
      let names = AppPlaces.behind(door, before: before, after: screen),
      openedDoors.insert(door.label).inserted,
      dependencies.safety.scanForInjection(names + [door.label], task: request).isEmpty
    {
      await past.keep(names, behind: door.label, in: app)
    }
    let said = messages.filter { $0.role == .user }.map(\.text)
    let words = (said.first == request ? said : [request] + said).suffix(2).joined(separator: " ")
    // Where it has been in this task it has seen everything.
    // Useful, but nothing the user should wait for.
    let found = await clock.within(tuning.memory) { await past.places(in: app, about: words) } ?? []
    let known = found.filter { !openedDoors.contains($0.name) }
    let most = engine == .local ? 5 : 8
    guard let line = AppPlaces.line(known, on: screen, most: most) else { return nil }
    // A small model gets one page at a time. The others still have what they've been told.
    guard engine != .local, line == placesTold else {
      placesTold = line
      return line
    }
    return nil
  }

  /// The windows on other desktops and the software somebody builds for them, once at the beginning: "the headline should be green" may well be
  /// about that. The model on this Mac knows how to go there without being told.
  private func whatElseIsOpen() async -> String? {
    guard turn == 0, engine != .local, !isTeaching else { return nil }
    let (moves, coding) = (dependencies.moves, dependencies.coding)
    let found = await clock.within(tuning.elsewhere) { () -> [String] in
      async let windows = moves.elsewhere().line
      let projects = await coding.projects().filter {
        !$0.phase.isOver || -($0.finishedAt ?? .distantPast).timeIntervalSinceNow < 3 * 86_400
      }.prefix(3).map { "\($0.title) (\($0.phase.isOver ? "finished" : "being built"))" }
      let software =
        projects.isEmpty
        ? nil : "coding projects of the user: \(projects.joined(separator: ", "))"
      return [await windows, software].compactMap(\.self)
    }
    guard let found, !found.isEmpty else { return nil }
    return ContextWriter.quoted(found.joined(separator: "; "), limit: 500)
  }

  /// Gets everything a first request needs, all at the same time.
  private func prepareModel() async throws {
    guard provider == nil else {
      // While the task was paused nobody looked at the screen, so the last picture is old.
      if dependencies.frames.configuration == nil { try await environment.screen.prepare() }
      return
    }
    if dependencies.permissions.status(of: .screenRecording) == .denied {
      throw CaptureError.permissionDenied
    }
    async let screen: Void = environment.screen.prepare()
    async let made = dependencies.provider(engine)
    async let similar = similarTasks()
    let provider = try await made
    let front = await dependencies.accessibility.frontmostApp()
    if app == nil { app = front }
    if provider.descriptor.isMetered, await !host.maySpend() {
      try? await screen
      end(.stopped(.budgetExhausted))
      throw CancellationError()
    }
    try await screen
    if turn == 0, holdsInput || environment.inputLock.holder == nil {
      try await environment.screen.followActiveDisplay()
    }
    if turn == 0, draft.examples.isEmpty { draft.examples = await similar }
    if turn == 0 { episode.begin(task: request, app: app) }
    self.provider = provider
    if followers.isEmpty { follow() }
  }

  /// Tasks from earlier days that what the user just said has to do with. Looked up at every sentence, so one comes up as soon as the
  /// conversation heads there, and costs nothing until then.
  private func bringToMind() async {
    let words = draft.messages.filter { $0.kind != .detail }.map(\.text).joined(separator: " ")
    guard !words.isEmpty, words != recalledFor else { return }
    recalledFor = words
    let said = messages.filter { $0.role == .user }.map(\.text)
    let before = said.dropLast().last ?? earlier.last
    // A small model is easily led astray by something that only looks related.
    let limit = engine == .local ? 1 : 3
    let past = await clock.within(tuning.memory) { [dependencies] in
      await dependencies.past.recall(words, before: before, limit: limit)
    }
    for task in past ?? [] where recalled.insert(task.id).inserted {
      draft.note(Self.write(task))
    }
  }

  /// What stays of a task that's over.
  func left(_ ending: TaskEnding) -> (
    transcript: ChatTranscript, memory: PastTask?, done: [String], request: String
  ) {
    (transcript(), pastTask(ending), history, request)
  }

  /// What's worth remembering of this one. "Scroll down" and "open Mail" aren't: nobody comes back to them.
  private func pastTask(_ ending: TaskEnding) -> PastTask? {
    if case .stopped(let cause) = ending, cause.isByUser, !history.isEmpty {
      let said = messages.filter { $0.role == .user && !$0.text.isEmpty }.map(\.text)
      return PastTask(
        request: (said.isEmpty ? [request] : Array(said.prefix(4))).joined(separator: " Then: "),
        answer: "Not finished, the user stopped it. Done by then: "
          + history.suffix(6).joined(separator: "; "), app: app?.name, done: history)
    }
    guard turn > 0, case .finished(let summary) = ending, !summary.isEmpty else { return nil }
    let asked = messages.filter { $0.role == .user && !$0.text.isEmpty }.map(\.text)
    let answer = messages.last { $0.role == .assistant && !$0.text.isEmpty }?.text ?? summary
    guard !asked.isEmpty else { return nil }
    return PastTask(
      request: asked.prefix(4).joined(separator: " Then: "), answer: answer, app: app?.name)
  }

  static func write(_ task: PastTask) -> String {
    let day = task.at.formatted(
      .dateTime.day().month(.wide).year().locale(Locale(identifier: "en_GB")))
    var words =
      "from an earlier task on \(day), which matters only if this is about it: the user asked \(ContextWriter.quoted(task.request, limit: 300))"
    if !task.answer.isEmpty {
      words += ", you answered \(ContextWriter.quoted(task.answer, limit: 400))"
    }
    return words
  }

  private func similarTasks() async -> [FewShotExample] {
    let app = await dependencies.accessibility.frontmostApp()
    return await clock.within(tuning.examples) { [dependencies, request] in
      await dependencies.examples.examples(for: request, app: app, limit: 2)
    } ?? []
  }

  /// Returns once the screen is still, and since when that was so. The watcher decides: there's no
  /// fixed pause anywhere.
  private func waitForScreen(_ attempt: Int) async -> MonotonicTime {
    let watcher = dependencies.watcher
    let since = draft.changesSince ?? clock.now()
    let limit = turn == 0 && doneCommands.isEmpty ? tuning.firstSettle : tuning.settle
    // Meanwhile the element list and the pictures in between are made ready.
    if let geometry = latestGeometry() { Task { await elementList.refresh(for: geometry) } }
    var outcome = await watcher.waitUntilSettled(since: since, timeout: limit)
    if watcher.status.isLoading, machine.isCurrent(attempt) {
      setStatus("Waiting for the page")
      let news = watcher.events()
      _ = await clock.within(tuning.loading) {
        for await event in news {
          if case .loading(_, isActive: false, _) = event { return }
        }
      }
      outcome = await watcher.waitUntilSettled(since: clock.now(), timeout: tuning.firstSettle)
    }
    if case .settled(let settled) = outcome { return min(settled.at, clock.now()) }
    return clock.now()
  }

  func latestGeometry() -> FrameGeometry? {
    dependencies.frames.latestFrame.map { frame in
      frame.geometry.resized(
        to: frame.geometry.imageSize.fitted(in: ImageEncodeOptions.screenshot.bounds))
    }
  }

  func newestPicture() async throws -> EncodedImage {
    do {
      return try await Self.encode(dependencies.screenshots)
    } catch CaptureError.noFrameAvailable {
      try await environment.screen.prepare()
      return try await Self.encode(dependencies.screenshots)
    }
  }

  /// Encoding can take 15 ms, so it stays off the actor: a stop mustn't wait for it.
  private nonisolated static func encode(
    _ screenshots: any ScreenshotPrefetching
  ) async throws -> EncodedImage {
    try screenshots.latestScreenshot()
  }

  /// Up to three small pictures of what happened since the last request, oldest first (§5a.5).
  private func motionPictures(
    for geometry: FrameGeometry
  ) async -> [(image: EncodedImage, note: String)] {
    guard let since = draft.changesSince, provider?.descriptor.supportsKeyframes == true else {
      return []
    }
    let frames = dependencies.watcher.keyframes(since: since, limit: tuning.keyframes)
    let actions = draft.actions
    let encoder = dependencies.encoder
    guard !frames.isEmpty else { return [] }
    return await Task {
      frames.compactMap { keyframe in
        guard let image = try? encoder.encode(keyframe.frame, options: .keyframe) else {
          return nil
        }
        return (image, Self.caption(for: keyframe, actions: actions, geometry: geometry))
      }
    }.value
  }

  static func caption(
    for keyframe: Keyframe, actions: [(name: String, at: MonotonicTime)], geometry: FrameGeometry
  ) -> String {
    var words: String
    if let action = actions.last(where: { $0.at <= keyframe.frame.capturedAt }) {
      let delay = keyframe.frame.capturedAt.milliseconds(since: action.at)
      words = "\(Int(delay)) ms after \(action.name)"
    } else {
      words = "before the first action"
    }
    if let region = keyframe.changedRegion {
      words += ", changed: \(ContextWriter.place(region, in: geometry))"
    }
    return words
  }

  // MARK: The user turn

  /// "Thursday 24 December 2026 at 09:31 GMT+1"
  static func clockText(_ date: Date, in zone: TimeZone = .current) -> String {
    var style = Date.FormatStyle(locale: Locale(identifier: "en_GB"), timeZone: zone)
      .weekday(.wide).day().month(.wide).year().hour(.twoDigits(amPM: .omitted)).minute()
      .timeZone(.localizedGMT(.short))
    style.calendar = Calendar(identifier: .gregorian)
    return date.formatted(style)
  }

  private func userTurn(
    picture: EncodedImage, list: ElementList.Prepared?, places: String?, elsewhere: String?,
    keyframes: [(image: EncodedImage, note: String)], marks: [Annotation]
  ) -> UserTurn {
    var turn = UserTurn(results: draft.results)
    turn.content += draft.examples.map { .example(Self.write($0)) }
    turn.content += draft.said.map { .instruction($0.text) }

    var notes = draft.notes
    for message in draft.said {
      if let note = NamesByEar.note(for: message.text, byEar, page: list?.snapshot.url) {
        notes.append(note)
      }
    }
    if self.turn == 0 {
      // The menu bar's clock may be hidden, and no model knows the date.
      notes.append("it is \(Self.clockText(Date()))")
      notes += earlier.map { "earlier in this session: \($0)" }
      if let pages = KnownPages.line(for: request) { notes.append(pages) }
      if isOrdered(.send) {
        notes.append(
          "the user's request is the approval for sending it: type the message and send it in the same reply, without request_review"
        )
      }
    }
    if let holder = environment.inputLock.holder, holder != id {
      notes.append(
        "another task is using the mouse and keyboard; ax_press and background tools still work")
    }
    let displays = dependencies.displays.displays()
    let writer = ContextWriter(
      isTeaching: isTeaching, display: displays.first { $0.id == picture.geometry.displayID },
      displays: displays, picture: picture.size, url: list?.snapshot.url, notes: notes,
      marks: marks, geometry: picture.geometry, places: places, elsewhere: elsewhere,
      elements: list?.text)
    turn.content.append(.context(writer.text()))
    turn.content += keyframes.map { .image($0.image, note: $0.note) }

    // The current screen always comes last. It belongs on the last result, except on an error:
    // it isn't documented that those may hold pictures.
    if var last = turn.results.last, !last.result.isError {
      last.result.content.removeAll { content in
        // A screenshot from the end of the batch, unless it's still the newest.
        if case .image(let image) = content {
          image.caption == nil && image.geometry.region == picture.geometry.region
        } else {
          false
        }
      }
      last.result.content.append(.image(picture))
      turn.results[turn.results.count - 1] = last
    } else {
      turn.content.append(.image(picture, note: nil))
    }
    return turn
  }

  private static func write(_ example: FewShotExample) -> String {
    let app = example.appName.map { " (in \($0))" } ?? ""
    return "Task\(app): \(example.task)\n"
      + example.steps.enumerated().map { "\($0.offset + 1). \($0.element)" }
      .joined(separator: "\n")
  }

  // MARK: Compaction

  /// Swaps older turns for the provider's summary. `next` already holds this request.
  private func compacted(
    _ next: Conversation, userTurn: UserTurn, attempt: Int
  ) async throws -> Conversation {
    guard let provider else { return next }
    setStatus("Summing up the work so far")
    var (short, usage) = try await provider.compact(makeRequest(next))
    charge(usage, model: await provider.model(for: speed, override: modelOverride))
    guard machine.isCurrent(attempt) else { throw CancellationError() }
    needsCompaction = .unnecessary
    // Compaction has succeeded independently of the stream. If the stream is interrupted,
    // putBack restores the draft on top of this prefix, never the pre-compaction history.
    if resumesReply {
      conversation = short
      return short
    }
    if case .user(let last)? = short.items.last, last == userTurn {
      conversation = short.beforePendingTurn
      return short
    }
    conversation = short
    draft.results.removeAll()
    // The summary swallowed this request, results and all. What's new still has to be said.
    short.append(UserTurn(results: [], content: userTurn.content.filter(\.isNotExample)))
    if !userTurn.content.contains(where: \.isPicture),
      let picture = userTurn.results.last?.result.content.first(where: \.isPicture),
      case .image(let image) = picture
    {
      short.append(UserTurn(content: [.image(image, note: nil)]))
    }
    return short
  }

  // MARK: Sending

  func makeRequest(_ conversation: Conversation) -> ModelRequest {
    let isPlanning = turn == 0 && Wording.isComplex(request)
    return ModelRequest(
      taskID: id, turn: turn + 1, system: system, tools: environment.catalog,
      conversation: conversation, speed: speed,
      effort: isPlanning || needsThought || isPicture ? .medium : .low,
      // A rich picture is long, and half of one can't be shown.
      modelOverride: modelOverride, maxOutputTokens: isPicture ? 32_000 : 8192)
  }

  private func send(
    _ next: Conversation, picture: EncodedImage, list: ElementList.Prepared?,
    readyAt: MonotonicTime, attempt: Int
  ) {
    if dependencies.session.suspended {
      machine.giveUpAssembly(attempt: attempt)
      hold(.userPaused)
      return
    }
    guard dependencies.internet.isThere || !needsInternet else {
      machine.giveUpAssembly(attempt: attempt)
      return waitForInternet()
    }
    guard let provider, machine.send(attempt: attempt) else { return }
    let request = makeRequest(next)
    needsThought = false
    gate.open(.batch)
    let stream = provider.stream(request)
    let now = clock.now()
    environment.latency.record(.requestBuild, from: readyAt, to: now)
    sent = SentTurn(
      attempt: attempt, conversation: next, draft: draft, geometry: picture.geometry,
      scene: list?.snapshot, elements: list?.text ?? "", pictureAt: picture.capturedAt,
      readyAt: readyAt, sentAt: now)
    HearingTrace.shared.note(.request)
    draft = TurnDraft()
    app = list?.snapshot.app ?? app
    // What it's about, or what comes after what was just done. "Thinking" says nothing about whether it has understood.
    status = StatusWords.next(after: history.last, request: self.request)
    reply = Task { await read(stream, attempt: attempt) }
    waitingNote?.cancel()
    waitingNote = Task { [clock, tuning, internet = dependencies.internet] in
      do { try await clock.sleep(tuning.slowAnswer) } catch { return }
      guard sent?.attempt == attempt, sent?.firstEventAt == nil else { return }
      let isSlow = needsInternet ? await internet.isSlow() : false
      guard !Task.isCancelled, sent?.attempt == attempt, sent?.firstEventAt == nil else { return }
      setStatus(
        isSlow
          ? "Your internet is very slow right now, still waiting"
          : "The model takes its time, still waiting")
    }
    updateExposure()
    environment.overlay.send { $0.setMode(.idle) }
    events.send(.turnStarted(id, turn: turn + 1))
    publish()
    dependencies.log.attach(picture, task: id.description)
    let (screen, task) = (environment.screen, id)
    Task { await screen.setWaiting(true, for: task) }
  }

  // MARK: Without internet

  /// A model on this Mac, or on one in the same room, needs none.
  private var needsInternet: Bool {
    switch engine {
    case .local: return false
    case .custom:
      let host = dependencies.settings.current.customEndpoint?.baseURL.host() ?? ""
      return
        !(["localhost", "127.0.0.1", "::1"].contains(host) || host.hasSuffix(".local")
        || host.hasPrefix("192.168.") || host.hasPrefix("10."))
    default: return true
    }
  }

  private func waitForInternet() {
    let message = "No internet. I’ll go on as soon as it’s back."
    events.send(.problem(id, message))
    pause(.connection(message))
  }

  /// It goes on where it was, without anybody pressing anything.
  func internetIsBack() { lift { if case .connection = $0 { true } else { false } } }

  /// The connection broke off. Without internet it waits for that, otherwise it tries again after a moment.
  func lostConnection() {
    guard dependencies.internet.isThere || !needsInternet else { return waitForInternet() }
    let message = ProblemWords.describe(.network(""))
    guard reconnects < tuning.reconnects else {
      events.send(.problem(id, message))
      return pause(.connection(message))
    }
    reconnects += 1
    pause(.connection("The connection broke off. I’m trying again."))
    let count = reconnects
    Task { [clock, tuning] in
      try? await clock.sleep(tuning.reconnect)
      guard reconnects == count else { return }
      internetIsBack()
    }
  }

  // MARK: Reading the reply

  private func read(
    _ stream: AsyncThrowingStream<ModelStreamEvent, any Error>, attempt: Int
  ) async {
    do {
      for try await event in stream { receive(event, attempt: attempt) }
      // The last event ends the exchange, so there's nothing left to do unless it never came.
      if !Task.isCancelled {
        replyBroke(.streamInterrupted("The reply ended early."), attempt: attempt)
      }
    } catch is CancellationError {
    } catch {
      replyBroke(error as? ProviderError ?? .network(error.localizedDescription), attempt: attempt)
    }
  }

  private func receive(_ event: ModelStreamEvent, attempt: Int) {
    guard sent?.attempt == attempt, machine.isStreaming else { return }
    if sent?.firstEventAt == nil {
      sent?.firstEventAt = clock.now()
      waitingNote?.cancel()
    }
    let isIdle = machine.exchange?.runningID == nil && machine.exchange?.end == nil
    switch event {
    case .started(let model): sent?.model = model
    case .thinking: break
    case .progress(let words):
      if isIdle, let line = StatusWords.clean(words) { setStatus(line) }
    case .text(let text): sent?.text += text
    case .toolCallStarted(_, let name):
      if isIdle, let line = StatusWords.upcoming(name) { setStatus(line) }
    case .toolCall(let call):
      if sent?.firstCallAt == nil { sent?.firstCallAt = clock.now() }
      HearingTrace.shared.note(.tool(call.name))
      apply(machine.received(call, attempt: attempt))
    case .usage(let usage): sent?.usage = usage
    case .finished(let turn):
      sent?.model = turn.model
      (brokenReplies, reconnects) = (0, 0)
      apply(machine.replyCompleted(turn, attempt: attempt))
    }
  }

  private func replyBroke(_ error: ProviderError, attempt: Int) {
    guard sent?.attempt == attempt, machine.isStreaming else { return }
    let (wasUsed, effects) = machine.replyBroke(error, attempt: attempt)
    guard !wasUsed else {
      brokenReplies += 1
      return apply(effects)
    }
    // Nothing had been asked for, so the same request can go out again.
    putBack()
    handle(error)
  }

  /// Forgets the request that's out, but nothing it carried.
  private func putBack() {
    guard let sent else { return }
    self.sent = nil
    settleAccount(sent)
    let news = draft
    draft = sent.draft
    draft.results += news.results
    draft.messages += news.messages
    for note in news.notes { draft.note(note) }
    draft.changesSince = sent.draft.changesSince ?? news.changesSince
  }

  func dropRequest() {
    reply?.cancel()
    drain?.cancel()
    putBack()
  }

  /// The batch is over but the reply isn't. If it ends by itself while the screen settles, the
  /// model keeps its reasoning. Otherwise it's cut off, because waiting costs more.
  func drainReply() {
    guard let attempt = sent?.attempt else { return }
    drain?.cancel()
    let patience =
      switch machine.exchange?.end {
      case .finished: tuning.usageDrain
      // Nothing is gained by hurrying while the user is at it. Continuing cuts the reply off.
      case .takeover, .pause, .question: tuning.usageDrain
      default: tuning.drain
      }
    drain = Task { [clock] in
      do { try await clock.sleep(patience) } catch { return }
      guard machine.exchange?.attempt == attempt, machine.isStreaming else { return }
      reply?.cancel()
      apply(machine.replyCut(attempt: attempt))
    }
  }

  // MARK: Afterwards

  /// The reply is over and every call in it has its answer.
  func commit(_ exchange: TaskMachine.Exchange) {
    drain?.cancel()
    guard let sent, sent.attempt == exchange.attempt else { return goOn() }
    let calls = exchange.ledger.calls
    var review = ReplyReview.goOn
    var isUsable = true
    if case .complete(let turn) = exchange.reply {
      review = ReplyReview(turn, hasCalls: !calls.isEmpty)
      switch review {
      case .refused, .malformed, .contextFull: isUsable = false
      default: store(turn, results: exchange.ledger.results, sent)
      }
    } else {
      isUsable = false
    }
    if !isUsable {
      if calls.isEmpty {
        putBack()
      } else {
        // What ran has run. The model gets its calls and their results without the lost rest.
        store(
          .cutOff(text: sent.text, calls: calls, model: sent.model),
          results: exchange.ledger.results, sent)
        if case .broken = exchange.reply {
          draft.note("your last reply broke off; the calls above are all that arrived of it")
        }
      }
    }
    settleAccount(sent)
    self.sent = nil
    report(sent, calls: calls.count)
    let (screen, task) = (environment.screen, id)
    Task { await screen.setWaiting(false, for: task) }
    // An answer and nothing else: another round only to say "done" costs the user two seconds.
    let hasOnlyAnswered =
      !calls.isEmpty
      && calls.allSatisfy { if case .success(.say) = $0.action { true } else { false } }
    if review == .goOn, hasOnlyAnswered, isUsable, !isTeaching, !isInputOpen,
      draft.messages.isEmpty, machine.isRunning, let lastSaid, !Wording.announces(lastSaid)
    {
      return finish("")
    }
    // The same when one thing was told to the Mac and it has said that it's done.
    if review == .goOn, isUsable, !isTeaching, !isInputOpen, draft.messages.isEmpty,
      machine.isRunning, let said = whatWasAll(exchange)
    {
      return finish(said)
    }
    goOn(after: review, hadCalls: !calls.isEmpty)
  }

  /// "Dark mode is on.", when that was the whole request.
  private func whatWasAll(_ exchange: TaskMachine.Exchange) -> String? {
    let (calls, results) = (exchange.ledger.calls, exchange.ledger.results)
    guard calls.count == 1, turn == 1, let result = results.first?.result, !result.isError,
      messages.count(where: { $0.role == .user }) == 1, !Wording.hasSeveralParts(request)
    else { return nil }
    if result.saysItAll { return result.text }
    return engine == .local ? result.answer : nil
  }

  private func store(_ reply: AssistantTurn, results: [ToolResult], _ sent: SentTurn) {
    conversation = sent.conversation
    conversation.append(reply)
    // A result without its call in the conversation is an error, so nothing else goes back.
    let known = Set(reply.toolCalls.map(\.id))
    draft.results = results.filter { known.contains($0.callID) }
    turn += 1
    turnsSinceAsked += 1
    resumesReply = false
    needsCompaction =
      provider?.compactionAdvice(for: conversation, lastUsage: sent.usage) ?? .unnecessary
  }

  private func goOn(after review: ReplyReview, hadCalls: Bool) {
    guard !machine.isEnded else { return }
    if hadCalls { (emptyReplies, malformedReplies) = (0, 0) }
    switch review {
    case .goOn: break
    case .answer(let text):
      // The user may have said more while the model was writing.
      guard draft.messages.isEmpty, !isInputOpen else {
        messages.append(.init(role: .assistant, text: text))
        lastSaid = text
        events.send(.reply(id, Reply(text: text)))
        break
      }
      if let back = sentBack(text) {
        draft.needsReply = true
        draft.note("your last reply wasn't shown. \(back)")
        break
      }
      return finish(text)
    case .empty:
      emptyReplies += 1
      guard emptyReplies <= tuning.emptyReplies else {
        return fail("The model stopped without finishing the task.")
      }
      draft.needsReply = true
      draft.note("the task is still open: your last reply had no text and no tool call")
    case .resumeReply: resumesReply = true
    case .tooLong:
      emptyReplies += hadCalls ? 0 : 1
      guard emptyReplies <= tuning.emptyReplies else {
        return fail("The model's replies are too long to act on.")
      }
      draft.needsReply = true
      draft.note("your last reply was cut off at the length limit; shorter steps fit")
    case .refused(let reason): return offerOtherModel(after: reason)
    case .malformed:
      malformedReplies += 1
      guard malformedReplies <= tuning.emptyReplies else {
        return fail("The model's replies couldn't be read.")
      }
    case .contextFull:
      guard needsCompaction != .required else {
        return fail("The task has become too long to continue.")
      }
      needsCompaction = .required
    }
    if brokenReplies >= tuning.brokenReplies {
      brokenReplies = 0
      return pause(.connection("The connection keeps breaking off."))
    }
    if turnsSinceAsked >= tuning.turnsBeforeAsking {
      turnsSinceAsked = 0
      guard !asksNothing else { return goOn() }
      return ask("I've taken \(turn) steps so far. Should I keep going?", for: .longRun)
    }
    goOn()
  }

  private func report(_ sent: SentTurn, calls: Int) {
    let usage = sent.usage ?? TokenUsage()
    events.send(
      .turnFinished(
        id,
        TurnReport(
          turn: turn, model: sent.model, requestSentAt: sent.sentAt,
          firstEventAt: sent.firstEventAt, firstToolCallAt: sent.firstCallAt,
          firstActionPostedAt: sent.firstActionAt, finishedAt: clock.now(), toolCalls: calls,
          usage: usage, costUSD: provider?.cost(of: usage, model: sent.model) ?? 0)))
  }

  // MARK: Costs

  private func settleAccount(_ sent: SentTurn) {
    guard let usage = sent.usage else { return }
    charge(usage, model: sent.model)
  }

  func charge(_ usage: TokenUsage, model: String) {
    guard let provider else { return }
    charge(
      UsageEvent(
        taskID: id, model: model, usage: usage, costUSD: provider.cost(of: usage, model: model)))
  }

  func charge(_ event: UsageEvent) {
    guard provider?.descriptor.isMetered ?? true else { return }
    costUSD += event.costUSD
    host.charge(event)
  }
}

extension UserContent {
  var isPicture: Bool { if case .image = self { true } else { false } }
  var isNotExample: Bool { if case .example = self { false } else { true } }
}

extension ResultContent {
  var isPicture: Bool { if case .image = self { true } else { false } }
}
