import Foundation
import Synchronization
import WingsuitCore

// Running one call: rules, review, secrets, cursor, action, verdict (§5a.3).

/// Why an action didn't go ahead.
enum ActionStop: Error {
  /// Goes back to the model, which can do something about it.
  case failed(String)
  /// A rule forbids it.
  case refused(String)
  /// The user said no.
  case declined(String)
  /// Only the user may do this part. `task` tells them what, `message` tells the model why.
  case userMustAct(task: String, message: String)
  case missingPermission(PermissionKind)
}

extension TaskRunner {
  struct CallOutcome: Sendable {
    var result: ActionResult
    var end: BatchEnd?
    var record = ActionRecord.Outcome.succeeded

    static let ok = CallOutcome(result: .ok)

    static func failed(_ message: String) -> CallOutcome {
      CallOutcome(result: .failure(message), record: .failed)
    }
  }

  // MARK: Running a call

  func start(_ call: ToolCall) {
    isTouching = false
    if usesInput(call) { lastSaid = nil }
    let work = Task { await run(call) }
    callTask = work
    // Background work goes on while the user has the mouse. Everything else ends at once.
    if usesInput(call) { gate.setAction { work.cancel() } }
  }

  func usesInput(_ call: ToolCall) -> Bool {
    guard case .success(let action) = call.action else { return false }
    if case .computer(let action) = action {
      switch action {
      case .screenshot, .zoom, .cursorPosition: return false
      default: return true
      }
    }
    return Self.needsHands(action, ToolCatalog.definition(named: action.toolName)?.access)
  }

  /// Playing something by its name presses keys in the player. Everything else that tool does works in the background.
  static func needsHands(_ action: AgentAction, _ access: ToolDefinition.Access?) -> Bool {
    if case .direct(.play) = action { return true }
    return access == .input
  }

  private func isBackground(_ call: ToolCall) -> Bool {
    ToolCatalog.definition(named: call.name)?.access == .background
  }

  func interruptCall() {
    guard let call = machine.exchange?.runningCall else {
      callTask?.cancel()
      return
    }
    // A search or a question to the model can finish while the user has the mouse.
    guard machine.isEnded || !isBackground(call) else { return }
    gate.close(.batch)
    if isTouching { dependencies.actuator.interrupt() }
    callTask?.cancel()
  }

  private func run(_ call: ToolCall) async {
    var record = ActionRecord(
      id: call.id, toolName: call.name, summary: call.name, app: app, startedAt: clock.now())
    if case .success(let action) = call.action {
      record.summary = StatusWords.doing(action, label: label(for: action))
    }
    // It isn't announced before it's done. While they may still go on speaking, nothing is.
    let isSpoken = await isSpoken()
    if isSpoken {
      record.startedAt = clock.now()
      status = record.summary
      events.send(.actionStarted(id, record))
      publish()
    }

    var outcome = isSpoken ? await perform(call) : interrupted()
    if outcome.result.isError, outcome.end == nil, isGoingInCircles(call) {
      fail(
        Tongue.isGerman(request)
          ? "Das klappt so nicht. Sag es bitte mit anderen Worten, oder wie der Knopf heißt."
          : "That doesn't work like this. Please say it in other words, or what the button is called."
      )
      outcome.end = .finished
    }
    gate.setAction(nil)
    // The interruption can get here before the news about its cause.
    if gate.isClosed(by: .takeover), machine.isRunning { takeOver() }

    record.finishedAt = clock.now()
    record.outcome = outcome.record
    if outcome.result.isError { record.detail = String(outcome.result.text.prefix(300)) }
    record.app = app
    history.append("\(record.summary): \(outcome.record.rawValue)")
    if case .surprise(let change)? = outcome.end { noteSurprise(change) }
    events.send(.actionFinished(id, record))
    apply(machine.completed(call.id, with: outcome.result, ending: outcome.end))
  }

  /// A small model that has been told that something isn't there may ask for just that again, twenty times.
  private func isGoingInCircles(_ call: ToolCall) -> Bool {
    guard engine == .local, !isTeaching else { return false }
    let key = call.name + call.inputText
    failures[key, default: 0] += 1
    return failures[key, default: 0] >= 3
  }

  /// Waits until the user has finished their sentence. False when they said something else instead.
  private func isSpoken() async -> Bool {
    while thinksAhead, !Task.isCancelled { await nextNews() }
    return !Task.isCancelled
  }

  func reportSkipped(_ call: ToolCall) {
    let now = clock.now()
    var summary = call.name
    if case .success(let action) = call.action { summary = StatusWords.doing(action) }
    events.send(
      .actionFinished(
        id,
        ActionRecord(
          id: call.id, toolName: call.name, summary: summary, app: app, startedAt: now,
          finishedAt: now, outcome: .notExecuted)))
  }

  func noteSurprise(_ change: UnexpectedChange) {
    draft.note("unexpected: \(change.summary) The rest of the batch wasn't run.")
    draft.changesSince = min(draft.changesSince ?? change.at, change.at)
    events.send(.batchAborted(id, change))
  }

  private func label(for action: AgentAction) -> String? {
    var input: InputAction?
    if case .computer(let action) = action, let geometry = sent?.geometry {
      input = try? action.input(in: geometry)
    }
    return finder.quickLabel(for: action, input: input, scene: sent?.scene)
      ?? behindTheFront(action).map { ActionTarget(element: $0.0).label } ?? nil
  }

  private func perform(_ call: ToolCall) async -> CallOutcome {
    var action: AgentAction
    switch call.action {
    case .success(let parsed): action = parsed
    case .failure(.notOnScreen(let name)):
      // It can't be seen, but the app may still have a command for it.
      guard let command = await hiddenCommand(for: name) else {
        return .failed(ToolInputError.notOnScreen(name: name).modelMessage)
      }
      action = command
    case .failure(let error): return .failed(error.modelMessage)
    }
    if engine == .local, let command = await commandInstead(of: action) { action = command }
    // It can't be closed like the others, and a small model doesn't know another word for it.
    if case .quitApps(let request) = action, !request.isAll, !request.names.isEmpty,
      request.names.allSatisfy(QuitWish.isTheApp)
    {
      action = .quitSelf
    }
    if let press = seenBehind(action) { action = press }
    guard !isTeaching || Self.isAllowedWhileTeaching(action) else {
      return .failed(
        "Not done: this is a lesson, so clicks, keys and typing are off. Point with annotate and explain with say; the user does each step."
      )
    }
    do {
      switch action {
      case .computer(let computer): return try await perform(computer, as: action, call)
      case .annotate(let request): return try await draw(request)
      case .editDrawing(let edit): return try await change(edit)
      case .showModel(let request): return try await show(request)
      case .draw(let request): return try await draw(request)
      case .quitSelf:
        // "That's enough, unplug it", said to the app of a car, made it disappear.
        let said = [request] + messages.filter { $0.role == .user }.map(\.text)
        if !hasBeenSentBack, !said.contains(where: Wording.mayBeAboutLeaving) {
          hasBeenSentBack = true
          return .failed(
            "Not quit: they said nothing about you leaving. It's about the app in front of them. Do what they want there."
          )
        }
        events.send(.quitRequested)
        finish("")
        return CallOutcome(result: .ok, end: .finished)
      case .hideSelf:
        events.send(.hideRequested)
        return .ok
      case .takeDictation:
        // Ended first: dictation waits for every task that's still under way.
        finish("")
        events.send(.dictationRequested)
        return CallOutcome(result: .ok, end: .finished)
      case .clearAnnotations(let ids):
        // A group's name stands for all its parts.
        let named = ids.map { $0.map(\.rawValue) }
        let parts = Self.marks(named, among: await environment.overlay.marks()).map(\.id)
        environment.overlay.send { $0.remove(ids == nil ? nil : parts) }
        if ids == nil { hasDrawn = false }
        return .ok
      case .requestReview(let declaration): return try await declareReview(declaration, call)
      case .say(let text): return await say(text)
      case .askUser(let question): return await askForModel(question)
      case .switchDisplay(let index): return try await switchDisplay(to: index, call)
      case .direct(.look(let request)): return try await look(at: request)
      case .taskDone(let summary): return try await finishTask(summary)
      default: return try await use(action, call)
      }
    } catch {
      return outcome(for: error)
    }
  }

  private func outcome(for error: any Error) -> CallOutcome {
    switch error {
    case is CancellationError, is InputGate.Closed, ActuationError.interrupted:
      return interrupted()
    case let error as ToolInputError: return .failed(error.modelMessage)
    case ActionStop.failed(let message): return .failed(message)
    case ActionStop.refused(let message):
      return CallOutcome(result: .failure(message), record: .blocked)
    case ActionStop.declined(let message):
      return CallOutcome(result: .failure(message), record: .blocked)
    case ActionStop.userMustAct(let task, let message):
      hold(.userMustAct(task))
      return CallOutcome(result: .failure(message), record: .blocked)
    case ActionStop.missingPermission(let kind):
      hold(.missingPermission(kind))
      return .failed(
        "\(AppIdentity.name) lacks a macOS permission for this. The user has been told.")
    case ActuationError.notPermitted:
      return outcome(for: ActionStop.missingPermission(.accessibility))
    case ActuationError.secureInputActive:
      return outcome(for: Self.passwordStop)
    case ActuationError.unknownKey(let key): return .failed("Unknown key \"\(key)\".")
    case ActuationError.failed(let message): return .failed(message)
    case let error as DirectMoveError: return .failed(ProblemWords.describe(error))
    case CaptureError.permissionDenied:
      return outcome(for: ActionStop.missingPermission(.screenRecording))
    case let error as ReviewError:
      Log.agent.error("a review couldn't be used: \(String(describing: error), privacy: .public)")
      return .failed("The approval couldn't be used, so nothing was done. Ask again.")
    default: return .failed("That didn't work: \(error.localizedDescription)")
    }
  }

  private func interrupted() -> CallOutcome {
    guard isTouching else {
      return CallOutcome(result: .notExecuted, record: .notExecuted)
    }
    let cause =
      switch machine.exchange?.end {
      case .surprise(let change): "something unexpected happened: \(change.summary)"
      case .pause: "the user paused the task."
      case .correction: "the user changed the plan."
      default:
        gate.isClosed(by: .takeover)
          ? "the user took over the mouse and keyboard." : "the task was stopped."
      }
    return CallOutcome(
      result: .failure("Interrupted: \(cause) Part of this action may have happened."),
      record: .failed)
  }

  // MARK: The computer toolset

  private func perform(
    _ computer: ComputerAction, as action: AgentAction, _ call: ToolCall
  ) async throws -> CallOutcome {
    switch computer {
    case .screenshot:
      if let outcome = lookedTooOften() { return outcome }
      _ = await dependencies.watcher.waitUntilSettled(
        since: draft.changesSince ?? sent?.readyAt ?? clock.now(), timeout: tuning.settle)
      try Task.checkCancellation()
      return CallOutcome(result: .image(try await newestPicture()))
    case .zoom(let region):
      if let outcome = lookedTooOften() { return outcome }
      guard let geometry = sent?.geometry, let frame = dependencies.frames.latestFrame else {
        throw ActionStop.failed("There's no picture to zoom into. Take a screenshot first.")
      }
      let area = geometry.screenRect(for: region)
      guard area.intersection(geometry.region) != nil else {
        throw ActionStop.failed("That area is outside the picture.")
      }
      let encoder = dependencies.encoder
      var image = try await Task { try encoder.encode(frame, options: .zoom(area)) }.value
      image.caption = "Close-up"
      return CallOutcome(result: .image(image))
    case .cursorPosition:
      guard let point = dependencies.actuator.cursorLocation, let geometry = sent?.geometry else {
        return CallOutcome(result: .text("The cursor hasn't been used yet."))
      }
      let position = geometry.imagePoint(for: point)
      return CallOutcome(
        result: .text("X=\(Int(position.x.rounded())),Y=\(Int(position.y.rounded()))"))
    case .wait(let duration):
      repetition.wait()
      try await wait(atMost: duration)
      return .ok
    default: break
    }

    let input = try input(for: computer)
    try await takeInput(for: call)
    // The cursor sets off while everything else is being checked.
    async let arrival: Void = glide(to: input.location)
    let target = await finder.find(for: action, input: input, scene: sent?.scene)
    try Task.checkCancellation()
    let clearance = try await clear(action, input: input, target: target, call)
    await arrival
    let effect = dependencies.watcher.predictEffect(of: input, target: target.element)
    return try await touch(
      action, .input(input), target: target, effect: effect, clearance: clearance)
  }

  /// Some models look again and again and never act, above all small ones that don't find what they need. Nothing else would end that.
  private func lookedTooOften() -> CallOutcome? {
    switch repetition.look() {
    case .none: return nil
    case .tryAnotherWay:
      return .failed(
        "You've looked several times in a row without doing anything, so nothing new will show. Act on what you see, ask the user, or finish and say what's missing."
      )
    case .askUser where asksNothing:
      fail("I looked several times and didn't find what I need for this.")
      return .failed("The task has ended, because looking again led nowhere.")
    case .askUser:
      hold(
        question:
          "I've looked several times and don't find what I need for this. How should I go on?",
        for: .model)
      return .failed("Looking again has led nowhere. The user has been asked how to go on.")
    }
  }

  private func input(for computer: ComputerAction) throws -> InputAction {
    // Only positions need a picture. Keys and typing work without.
    let anywhere = FrameGeometry(
      displayID: 0, region: .zero, imageSize: PixelSize(width: 1, height: 1))
    let hasPosition =
      switch computer {
      case .leftClick(let at, _), .rightClick(let at, _), .middleClick(let at, _),
        .doubleClick(let at, _), .tripleClick(let at, _), .scroll(_, _, let at, _):
        at != nil
      case .leftClickDrag, .mouseMove: true
      default: false
      }
    if hasPosition { _ = try seenGeometry() }
    guard let input = try computer.input(in: sent?.geometry ?? anywhere) else {
      throw ActionStop.failed("\(computer.name) can't be posted.")
    }
    return input
  }

  /// The picture that the model's positions refer to, if they still mean the same places.
  private func seenGeometry() throws -> FrameGeometry {
    guard let geometry = sent?.geometry else {
      throw ActionStop.failed(
        "You haven't seen this display yet, so positions on it are unknown. The new picture follows."
      )
    }
    guard dependencies.displays.display(id: geometry.displayID)?.frame == geometry.region else {
      throw ActionStop.failed("The display has changed since the last picture. Look again.")
    }
    return geometry
  }

  /// Where a file would be dropped. Nil for a paste, and for every other tool.
  private func dropPoint(for action: AgentAction) throws -> ScreenPoint? {
    guard case .attachFile(_, let at?) = action else { return nil }
    return try seenGeometry().validatedScreenPoint(for: at)
  }

  /// The model asks for time, usually for something to load. It ends as soon as something has
  /// changed and settled.
  private func wait(atMost duration: Duration) async throws {
    let watcher = dependencies.watcher
    let start = clock.now()
    let news = watcher.events()
    let limit = tuning.settle
    // After an action in the same reply the change is usually over before the wait begins. Waiting for
    // another one took the full second, three times in a task of twelve.
    if let changed = draft.changesSince, !draft.actions.isEmpty, !watcher.status.isLoading {
      _ = await watcher.waitUntilSettled(since: changed, timeout: min(duration, limit))
      try Task.checkCancellation()
      if !watcher.status.isLoading { return }
    }
    _ = await clock.within(duration) {
      for await event in news {
        switch event {
        case .changed, .loading(_, isActive: false, _): break
        default: continue
        }
        _ = await watcher.waitUntilSettled(since: start, timeout: limit)
        if !watcher.status.isLoading { return }
      }
    }
    draft.changesSince = min(draft.changesSince ?? start, start)
    try Task.checkCancellation()
  }

  // MARK: Tools

  private func use(_ wanted: AgentAction, _ call: ToolCall) async throws -> CallOutcome {
    guard let tool = environment.tools[wanted.toolName] else {
      throw ActionStop.failed("\(wanted.toolName) isn't available here.")
    }
    let (action, command) = try await named(withWholeName(wanted))
    guard Self.needsHands(action, tool.definition.access) else {
      let target = ActionTarget(app: app)
      _ = try await clear(action, input: nil, target: target, call)
      let result = try await run(tool, action)
      suspicions += dependencies.safety.scanForInjection([result.text], task: request)
      return CallOutcome(result: result, record: result.isError ? .failed : .succeeded)
    }
    if let (element, window) = behindTheFront(action) {
      return try await reach(element, in: window, action, with: tool, call)
    }
    let place = try dropPoint(for: action)
    let isBehind = await worksBehindTheFrontApp(action)
    if !isBehind { try await takeInput(for: call) }
    var target = await finder.find(for: action, input: nil, at: place, scene: sent?.scene)
    if let command { target.element = command }
    try Task.checkCancellation()
    async let arrival: Void = glide(to: isBehind ? nil : target.point)
    let clearance = try await clear(action, input: nil, target: target, call)
    await arrival
    return try await touch(
      action, .tool(tool, isBehind: isBehind), target: target,
      effect: effect(of: action, target: target), clearance: clearance)
  }

  /// A command of a menu goes by its real name before anybody judges it: "get rid of it" may turn out to be "Delete Account…".
  func named(_ action: AgentAction) async throws -> (AgentAction, AXElement?) {
    guard case .direct(.menu(let name, let app)) = action else { return (action, nil) }
    let moves = dependencies.moves
    let path: [String]
    do {
      path = try await moves.command(named: name, app: app)
    } catch DirectMoveError.notFound(let said, let near) {
      // Told which commands there are, a small model says the same once more. The user's own words decide between them.
      let words = messages.filter { $0.role == .user }.map(\.text) + [request, name]
      guard engine == .local, let best = MenuHints.clearest(of: near, for: words),
        let found = try? await moves.command(named: best, app: app)
      else { throw DirectMoveError.notFound(said, near: near) }
      path = found
    }
    return (
      .direct(.menu(path.joined(separator: " > "), app: app)),
      AXElement(
        id: "menu", role: "MenuCommand", label: path.last ?? name, frame: .zero, isPressable: true)
    )
  }

  /// What a small model wanted to press and couldn't see, if the app has a command that's called just that.
  private func hiddenCommand(for name: String) async -> AgentAction? {
    let moves = dependencies.moves
    let path = await clock.within(tuning.hiddenCommand) {
      try? await moves.command(named: name, app: nil)
    }
    guard let last = (path ?? nil)?.last,
      Wording.normalized(last) == Wording.normalized(name)
    else { return nil }
    return .direct(.menu((path ?? nil)?.joined(separator: " > ") ?? name, app: nil))
  }

  /// "Open private window": there's no app of that name, but the one in front has a command for it.
  private func commandInstead(of action: AgentAction) async -> AgentAction? {
    guard case .openApp(let name) = action, dependencies.apps.resolve(name) == nil else {
      return nil
    }
    let moves = dependencies.moves
    let path = await clock.within(tuning.hiddenCommand) {
      try? await moves.command(named: name, app: nil)
    }
    return (path ?? nil).map { .direct(.menu($0.joined(separator: " > "), app: nil)) }
  }

  // MARK: One button, without the model

  /// "Click send": the button is found by its name and pressed at once, through the same safety rules and
  /// approvals as anything the model does. Whatever isn't perfectly clear goes to the model instead.
  func pressDirectly(_ names: [String]) async {
    await pressDirectly { scene in
      let buttons = scene.elements.filter { element in
        element.isPressable && element.isEnabled && !element.isSecure && !element.frame.isEmpty
      }
      let exact = buttons.filter { names.contains(Wording.normalized($0.label)) }
      let matches =
        exact.isEmpty ? buttons.filter { names.contains(Wording.spokenLabel($0.label)) } : exact
      return matches.count == 1 ? matches.first : nil
    }
  }

  /// "Click on that one": what was under the user's own mouse when they said it. Nothing is guessed: when nothing there can be pressed,
  /// the model gets to see it.
  func pressPointed(_ pointed: Task<Pointing?, Never>) async {
    guard let element = await pointed.value?.element, element.isPressable, element.isEnabled,
      !element.isSecure
    else { return }
    await pressDirectly { scene in scene[element.id] ?? element }
  }

  private func pressDirectly(find: (AXSnapshot) -> AXElement?) async {
    let start = clock.now()
    var record = ActionRecord(
      id: "direct-1", toolName: "ax_press", summary: "Looking for the button", app: app,
      startedAt: start)
    if let work = commandTask { gate.setAction { work.cancel() } }
    defer { gate.setAction(nil) }
    do {
      guard let tool = environment.tools["ax_press"] else { return }
      async let screen: Void = environment.screen.prepare()
      let scene = try await dependencies.accessibility.snapshot(
        AXSnapshotOptions(timeLimit: tuning.snapshot))
      guard let button = find(scene) else { return }
      try await screen
      app = scene.app
      record.app = scene.app
      record.summary = "Clicking \(button.label.isEmpty ? "it" : button.label)"
      setStatus(record.summary)
      events.send(.actionStarted(id, record))
      let action = AgentAction.axPress(button.id)
      try await takeInput(for: nil)
      let target = await finder.find(for: action, input: nil, at: nil, scene: scene)
      try Task.checkCancellation()
      async let arrival: Void = glide(to: target.point)
      let clearance = try await clear(action, input: nil, target: target, nil)
      await arrival
      let outcome = try await touch(
        action, .tool(tool, isBehind: false), target: target,
        effect: effect(of: action, target: target), clearance: clearance)
      record.finishedAt = clock.now()
      record.outcome = outcome.result.isError ? .failed : .succeeded
      events.send(.actionFinished(id, record))
      if outcome.result.isError {
        draft.note("pressed “\(button.label)” already, but nothing visible changed")
      } else {
        history.append("pressed \(button.label)")
        environment.latency.record(.instantCommand, from: recognizedAt, to: clock.now())
        finish(button.label.isEmpty ? "Clicked it." : "Clicked “\(button.label)”.")
      }
    } catch {
      if record.finishedAt == nil, record.summary.hasPrefix("Clicking") {
        record.finishedAt = clock.now()
        record.outcome = .failed
        events.send(.actionFinished(id, record))
      }
      if gate.isClosed(by: .takeover), machine.isRunning { takeOver() }
      switch error {
      case ActionStop.declined: finish("Cancelled")
      case ActionStop.refused(let message): fail(message)
      case ActionStop.userMustAct(let task, _): fail(task)
      default: break
      }
    }
  }

  /// Another task has the mouse and keyboard, but this control is in an app that isn't in front.
  /// Accessibility reaches it without getting in the way (§2.21b).
  private func worksBehindTheFrontApp(_ action: AgentAction) async -> Bool {
    guard !holdsInput, let holder = environment.inputLock.holder, holder != id else { return false }
    switch action {
    case .axPress(let id), .axSetValue(let id, _):
      guard let scene = sent?.scene, scene[id] != nil else { return false }
      guard let front = await dependencies.accessibility.frontmostApp() else { return false }
      return front.pid != scene.app.pid
    default: return false
    }
  }

  private func effect(of action: AgentAction, target: ActionTarget) -> ExpectedEffect {
    switch action {
    case .axPress:
      return dependencies.watcher.predictEffect(
        of: .click(.left, count: 1, at: target.point, modifiers: []), target: target.element)
    case .axSetValue: return ExpectedEffect(kind: .textEntry, target: target.rect)
    case .openApp(let name):
      return ExpectedEffect(
        kind: .appSwitch, appBundleID: dependencies.apps.resolve(name)?.bundleID)
    case .revealInFinder:
      return ExpectedEffect(kind: .appSwitch, appBundleID: "com.apple.finder")
    case .attachFile: return ExpectedEffect(kind: .newContent, target: target.rect)
    case .direct: return ExpectedEffect(kind: .anything)
    default: return ExpectedEffect(kind: .anything)
    }
  }

  func run(_ tool: any AgentTool, _ action: AgentAction) async throws -> ActionResult {
    let host = host
    let context = ToolContext(
      taskID: id, geometry: sent?.geometry, app: app, provider: provider, speed: speed,
      reportStatus: { [weak self] line in
        Task { await self?.setStatus(StatusWords.clean(line) ?? line) }
      },
      reportUsage: { [weak self] event in
        Task {
          guard let self else { return host.charge(event) }
          await self.charge(event)
        }
      })
    let isGerman = Tongue.isGerman(request)
    let result = await clock.within(nil) {
      await Tongue.$speaksGerman.withValue(isGerman) { await tool.run(action, context: context) }
    }
    guard let result else { throw CancellationError() }
    return result
  }

  /// What a move says by itself is in the language it was asked for in.
  func inTheirTongue<T: Sendable>(_ work: @Sendable () async throws -> T) async throws -> T {
    try await Tongue.$speaksGerman.withValue(Tongue.isGerman(request)) { try await work() }
  }

  // MARK: Touching the Mac

  /// The user is clicking or typing right now, so its own hands wait until they've let go. Everything else has gone on
  /// meanwhile. If they changed what's on the screen, the step was planned on an old picture, and it looks again.
  func waitForHands() async throws {
    let takeover = dependencies.takeover
    let began = clock.now()
    var line: String?
    while takeover.idleTime < tuning.quietAfterTakeover {
      if line == nil, clock.now() - began >= tuning.handsNotice {
        line = status
        setStatus("Waiting for you")
      }
      let rest = tuning.quietAfterTakeover - takeover.idleTime
      try await clock.sleep(min(max(rest, .milliseconds(5)), .milliseconds(100)))
    }
    if let line { setStatus(line) }
    // Touched since the picture was taken?
    guard let sent, takeover.idleTime < clock.now() - sent.pictureAt else { return }
    if draft.actions.isEmpty {
      if let scene = sent.scene, await isStillThere(scene) { return }
    } else if await dependencies.accessibility.frontmostApp()?.pid == frontAfterAction {
      // Its own steps have changed the picture since. What matters is that it's still in the same app.
      return
    }
    try Task.checkCancellation()
    gate.close(.takeover)
    host.touched()
    throw CancellationError()
  }

  private func isStillThere(_ scene: AXSnapshot) async -> Bool {
    let accessibility = dependencies.accessibility
    let now = await clock.within(tuning.snapshot) {
      try? await accessibility.snapshot(AXSnapshotOptions(allowsCached: false))
    }
    guard let now = now ?? nil else { return false }
    return SceneFingerprint(scene).matches(SceneFingerprint(now))
  }

  func handsOff() {
    guard isAtWork else { return }
    isAtWork = false
    updateExposure()
  }

  enum Deed: Sendable {
    case input(InputAction)
    case tool(any AgentTool, isBehind: Bool)
  }

  /// The one place where anything is done to the Mac. The last checks come right before it, with
  /// nothing to wait for in between.
  private func touch(
    _ action: AgentAction, _ deed: Deed, target: ActionTarget, effect: ExpectedEffect,
    clearance: Clearance
  ) async throws -> CallOutcome {
    let speed = dependencies.settings.current.actionSpeed
    let isBehind = if case .tool(_, isBehind: true) = deed { true } else { false }
    if let time = nextActionAt, time > clock.now() { try await clock.sleep(time - clock.now()) }
    if !isBehind { try await waitForHands() }
    var input: InputAction?
    if case .input(let posted) = deed { input = posted }
    if case .approved(let approval) = clearance {
      guard
        await finder.isUnchanged(approval.target, for: action, input: input, at: target.point)
      else {
        self.approval = nil
        lapsed[Self.reviewKey(approval.request, approval.target, for: action), default: 0] += 1
        throw ActionStop.failed(
          "The control has changed since the user approved, so nothing was done. Look again, and ask again if it's still right."
        )
      }
    }
    let watcher = dependencies.watcher
    let actuator = dependencies.actuator
    let before = episode.isWanted ? dependencies.frames.latestFrame : nil

    try Task.checkCancellation()
    guard !dependencies.session.suspended else {
      throw ActionStop.refused("The session is suspended. Nothing was posted.")
    }
    isAtWork = !isBehind
    updateExposure()
    defer { handsOff() }
    try gate.pass()
    if case .approved(let approval) = clearance {
      self.approval = nil
      try approval.receipt.redeem(for: approval.request)
    }
    let start = clock.now()
    let token = watcher.expect(effect, from: start)
    isTouching = true
    isJudged = true
    if !isBehind {
      hasDriven = true
      environment.inputLog.note(id, at: start)
    }
    show(action, input)

    // The verdict runs alongside, so a surprise stops even a long text in the middle.
    let isActing = SharedFlag(true)
    let limit = tuning.verdict(for: effect.kind) + duration(of: input, at: speed)
    let judging = Task { () -> EffectVerdict in
      // What's told to do something says itself what came of it.
      if isBehind || action.isDirect { return .asExpected(at: start) }
      let verdict = await watcher.verdict(for: token, timeout: limit)
      if case .unexpected = verdict, isActing.value { actuator.interrupt() }
      return verdict
    }
    defer { isJudged = false }
    func verdict() async -> EffectVerdict {
      await withTaskCancellationHandler {
        await judging.value
      } onCancel: {
        judging.cancel()
      }
    }

    var result = ActionResult.ok
    var postedAt = start
    var endedAt = start
    do {
      switch deed {
      case .input(let input):
        if case .type = input, await replacesOldText() {
          _ = try await actuator.perform(.key(chord: "super+a", count: 1), speed: speed)
          try gate.pass()
        }
        let receipt = try await actuator.perform(input, speed: speed)
        if case .type = input {
          hasTyped = true
        } else if case .key = input {
        } else {
          hasTyped = false
        }
        (postedAt, endedAt) = (receipt.firstEventAt, receipt.lastEventAt)
        if input == .mouseDown { isButtonHeld = true }
        if input == .mouseUp { isButtonHeld = false }
      case .tool(let tool, _):
        result = try await run(tool, action)
        endedAt = clock.now()
      }
      isActing.value = false
    } catch {
      isActing.value = false
      environment.overlay.send { $0.showTyping(nil) }
      if !Task.isCancelled, case .unexpected(let change) = await verdict() {
        return CallOutcome(
          result: .failure(
            "Interrupted: something unexpected happened: \(change.summary) Part of this action may have happened."
          ), end: .surprise(change), record: .failed)
      }
      judging.cancel()
      throw error
    }

    handsOff()
    noteFirstAction(at: postedAt)
    let seen = result.isError ? .noVisibleChange : await verdict()
    if result.isError { judging.cancel() }
    environment.overlay.send { $0.showTyping(nil) }
    lastAction = SurpriseRules.LastAction(endedAt: endedAt, effect: effect.kind)
    nextActionAt = endedAt + speed.pauseAfterAction
    draft.changesSince = min(draft.changesSince ?? start, start)
    draft.actions.append((Self.name(of: action), postedAt))
    if !isBehind { frontAfterAction = await dependencies.accessibility.frontmostApp()?.pid }
    typed.record(action, in: target.element?.id)
    if let geometry = sent?.geometry { Task { await elementList.refresh(for: geometry) } }
    let outcome = judge(seen, result, action, effect: effect, target: target)
    if !outcome.result.isError {
      (hasJustSaidNo, actionsDone) = (false, actionsDone + 1)
      if case .direct(let move) = action {
        hasMovedDirectly = true
        environment.takeback.note(move, at: endedAt)
      } else if !isBehind {
        environment.takeback.forget()
      }
    }
    // What needed a yes is no door.
    if !outcome.result.isError, case .unrestricted = clearance, let element = target.element,
      let scene = sent?.scene
    {
      switch action {
      case .axPress, .computer(.leftClick): pressed.append((element, scene))
      default: break
      }
    }
    if before != nil {
      episode.record(
        before: before, after: dependencies.frames.latestFrame,
        keyframes: watcher.keyframes(since: start, limit: tuning.keyframes).map(\.frame),
        elements: sent?.elements ?? "", action: action,
        outcome: outcome.result.isError ? .failed : .success)
    }
    return outcome
  }

  /// Turns what was seen into an answer for the model.
  private func judge(
    _ verdict: EffectVerdict, _ result: ActionResult, _ action: AgentAction,
    effect: ExpectedEffect, target: ActionTarget
  ) -> CallOutcome {
    if result.isError { return CallOutcome(result: result, record: .failed) }
    var hadEffect = true
    if case .noVisibleChange = verdict { hadEffect = effect.kind == .nothing }
    let scene = sent?.scene.map { SceneFingerprint($0).key }
    let advice = repetition.record(action, hadEffect: hadEffect, scene: scene)
    if advice == .askUser, !asksNothing {
      hold(
        question:
          "I keep trying the same thing (\(StatusWords.doing(action, label: target.label))) and it leads nowhere. How should I go on?",
        for: .model)
      return .failed("This has led nowhere several times. The user has been asked how to go on.")
    }
    if advice != .none {
      needsThought = true
      noteMenus()
      return .failed(
        "This is the third time this has done nothing. Don't repeat it. Try another way: a keyboard shortcut, a menu, ax_press or another control. If you don't know the app, look in its Help menu."
      )
    }
    switch verdict {
    case .asExpected:
      doubt = nil
      return CallOutcome(result: result)
    case .unexpected(let change):
      doubt = nil
      return CallOutcome(result: result, end: .surprise(change))
    case .noVisibleChange:
      guard !hadEffect else { return CallOutcome(result: result) }
      let name = Self.name(of: action)
      switch effect.kind {
      case .menu, .newContent:
        if case .computer = action {
          return .failed("The \(name) went out, but nothing changed on screen.")
        }
      default: break
      }
      doubt = "the \(name) changed nothing visible"
      draft.note("the \(name) changed nothing visible")
      return CallOutcome(result: result)
    }
  }

  /// What the app's menus offer for this task, for when clicking around doesn't help (§2.21f).
  private func noteMenus() {
    let (actions, pid, words) = (dependencies.accessibilityActions, app?.pid, request)
    Task { [clock, tuning] in
      let paths = await clock.within(tuning.snapshot) { try? await actions.menuItems(pid: pid) }
      let fitting = MenuHints.fitting(words, in: (paths ?? nil) ?? [])
      if !fitting.isEmpty {
        draft.note("menu commands that may help: " + fitting.joined(separator: "; "))
      }
    }
  }

  /// Whether what's about to be typed takes the place of what's there. A search or address field holds one thing:
  /// "chill music" after "Last Christmas" is a new search, not a longer one. In every other field, and right
  /// after typing, text is added.
  private func replacesOldText() async -> Bool {
    guard !hasTyped, let field = await dependencies.accessibility.focusedElement(), !field.isSecure,
      let old = field.value, !old.isEmpty
    else { return false }
    return Self.holdsOneThing(field)
  }

  static func holdsOneThing(_ field: AXElement) -> Bool {
    guard ["TextField", "ComboBox", "SearchField"].contains(field.role) else { return false }
    if field.subrole == "SearchField" || field.role == "SearchField" { return true }
    let words = "\(field.label) \(field.placeholder ?? "")".lowercased()
    return ["search", "address", "url", "suche", "adresse", "find", "what do you want"]
      .contains(where: words.contains)
  }

  private func duration(of input: InputAction?, at speed: ActionSpeed) -> Duration {
    switch input {
    case .type(let text): speed.typingInterval * Double(text.count) * 1.5
    case .holdKey(_, let duration): duration
    case .drag: speed.glide
    case .key(_, let count): speed.typingInterval * Double(count)
    default: .zero
    }
  }

  private func noteFirstAction(at time: MonotonicTime) {
    HearingTrace.shared.note(.action(status), at: time)
    guard var sent, sent.firstActionAt == nil else { return }
    sent.firstActionAt = time
    self.sent = sent
    let latency = environment.latency
    switch engine {
    case .claude:
      latency.record(
        speed == .fastest ? .apiFirstToolFastest : .apiFirstToolStandard, from: sent.sentAt,
        to: time)
      if speed == .fastest, turn > 0 {
        latency.record(.apiStepFastest, from: sent.readyAt, to: time)
      }
    case .local, .custom: latency.record(.localStep, from: sent.readyAt, to: time)
    }
  }

  // MARK: The input lock

  /// Waits for the mouse and keyboard. Throws when the screen isn't what the model saw any more,
  /// because another task has used it.
  func takeInput(for call: ToolCall?) async throws {
    guard !holdsInput else { return }
    await lockWork?.value
    func showWaiting() {
      guard !holdsInput, machine.isRunning, let holder = environment.inputLock.holder, holder != id
      else { return }
      machine.setCallPhase(.queued, of: call?.id)
      setStatus("Waiting for another task")
    }
    showWaiting()
    // Another task that starts at the same moment may get it first. The user should see that, too.
    let notice = Task { [clock] in
      try? await clock.sleep(.milliseconds(50))
      if !Task.isCancelled { showWaiting() }
    }
    defer { notice.cancel() }
    try await environment.inputLock.acquire(for: id)
    guard !Task.isCancelled, machine.isRunning else {
      await environment.inputLock.release(by: id)
      throw CancellationError()
    }
    holdsInput = true
    machine.setCallPhase(.acting, of: call?.id)
    updateExposure()
    publish()
    if let sent, environment.inputLog.wasUsed(byOtherThan: id, since: sent.readyAt) {
      throw ActionStop.failed(
        "Another task has used the screen meanwhile, so nothing was done. Look at the new picture.")
    }
  }

  /// A new task takes the lock when nobody has it. One that has been driving waits for it, because
  /// its next picture must show its own work.
  func takeInputIfFree() async throws {
    guard !isTeaching, !holdsInput else { return }
    await lockWork?.value
    if hasDriven || environment.inputLock.holder == nil { try await takeInput(for: nil) }
  }

  func releaseInput() {
    guard holdsInput else { return }
    holdsInput = false
    updateExposure()
    let moving = callTask
    lockWork = Task { [clock, tuning, id, lock = environment.inputLock] in
      if let moving { _ = await clock.within(tuning.stop) { await moving.value } }
      await lock.release(by: id)
    }
  }

  // MARK: Showing it

  func glide(to point: ScreenPoint?) async {
    guard let point else { return }
    let duration = dependencies.settings.current.actionSpeed.glide
    let overlay = environment.overlay
    overlay.send { $0.setMode(.acting) }
    _ = await clock.within(duration + tuning.glideSlack) {
      await overlay.glide(to: point, over: duration)
    }
  }

  private func show(_ action: AgentAction, _ input: InputAction?) {
    let overlay = environment.overlay
    switch input {
    case .click(let button, let count, _, _):
      overlay.send { $0.showClick(button, count: count) }
    case .scroll(let direction, _, _, _): overlay.send { $0.showScroll(direction) }
    case .type(let text): overlay.send { $0.showTyping(String(text.suffix(24))) }
    case .drag(_, let to, _):
      let duration = dependencies.settings.current.actionSpeed.glide
      overlay.send { overlay in Task { await overlay.glide(to: to, over: duration) } }
    default:
      if case .axPress = action { overlay.send { $0.showClick(.left, count: 1) } }
    }
  }

  /// How an action is called in notes and picture captions.
  static func name(of action: AgentAction) -> String {
    switch action {
    case .computer(let action):
      switch action {
      case .leftClick, .rightClick, .middleClick, .doubleClick, .tripleClick: "click"
      case .leftClickDrag, .leftMouseDown, .leftMouseUp: "drag"
      case .mouseMove: "pointer move"
      case .scroll: "scroll"
      case .type: "typing"
      case .key, .holdKey: "key press"
      default: action.name
      }
    case .openApp: "open_app call"
    default: "\(action.toolName) call"
    }
  }
}

extension AgentAction {
  var isDirect: Bool { if case .direct = self { true } else { false } }
}

extension TaskMachine.Exchange {
  var runningCall: ToolCall? {
    runningID.flatMap { id in ledger.calls.first { $0.id == id } }
  }
}

/// A flag that two tasks share.
final class SharedFlag: Sendable {
  private let state: Mutex<Bool>
  init(_ value: Bool) { state = Mutex(value) }
  var value: Bool {
    get { state.withLock { $0 } }
    set { state.withLock { $0 = newValue } }
  }
}

/// Picks the menu commands that have to do with the task.
enum MenuHints {
  /// "Combine Windows" isn't there, but "Window > Merge All Windows" is, and the user has said "all these windows". Nil unless one of them clearly fits best.
  static func clearest(of near: [String], for said: [String]) -> String? {
    let small: Set = [
      "the", "this", "that", "and", "with", "into", "for", "from", "make", "please", "can", "you",
      "der", "die", "das", "den", "und", "mit", "bitte", "mach", "als", "von", "ein", "eine",
    ]
    let wanted = Set(
      said.flatMap { Wording.normalized($0).split(separator: " ").map(String.init) }
        .filter { $0.count > 2 && !small.contains($0) })
    func fits(_ word: String) -> Bool {
      wanted.contains {
        $0 == word
          || min($0.count, word.count) >= 4 && ($0.hasPrefix(word) || word.hasPrefix($0))
            && abs($0.count - word.count) <= 3
      }
    }
    let scored = near.map { path -> (path: String, score: Double) in
      let parts = path.components(separatedBy: " > ").map {
        Wording.normalized($0).split { !$0.isLetter && !$0.isNumber }.map(String.init)
          .filter { $0.count > 2 && !small.contains($0) }
      }
      let last = parts.last ?? []
      let own = last.reduce(0) { $0 + (fits($1) ? 2 : -0.3) }
      return (path, own + parts.dropLast().joined().reduce(0) { $0 + (fits($1) ? 1 : 0) })
    }.sorted { $0.score > $1.score }
    guard let best = scored.first, best.score >= 2.5,
      scored.dropFirst().allSatisfy({ best.score >= $0.score + 1 })
    else { return nil }
    return best.path
  }

  static func fitting(_ request: String, in paths: [[String]]) -> [String] {
    let words = Set(
      Wording.normalized(request).split(separator: " ").map(String.init).filter { $0.count > 3 })
    // The Apple menu lists what the user has opened lately, which is nobody's business.
    let scored = paths.filter { $0.first != "Apple" }.compactMap {
      path -> (score: Int, text: String)? in
      let title = Set(
        Wording.normalized(path.joined(separator: " ")).split(separator: " ").map(String.init))
      let isHelp = ["help", "hilfe", "ajuda", "aide", "ayuda"].contains(
        path.first?.lowercased() ?? "")
      let score = title.intersection(words).count * 2 + (isHelp ? 1 : 0)
      return score > 0
        ? (score, ContextWriter.quoted(path.joined(separator: " > "), limit: 80)) : nil
    }
    return scored.sorted { $0.score > $1.score }.prefix(10).map(\.text)
  }
}
