import WingsuitCore

// Commands that need no model (§6). They're the first steps of a task, so they can be stopped,
// reviewed and followed by more like anything else.

extension InstantCommand {
  var safetyInput: (AgentAction, InputAction?)? {
    if let chord = shortcutChord {
      return (.computer(.key(chord: chord, count: 1)), .key(chord: chord, count: 1))
    }
    switch self {
    case .type(let text): return (.computer(.type(text: text)), .type(text))
    case .openApp(let app): return (.openApp(name: app.bundleID ?? app.name), nil)
    case .direct(let move): return (.direct(move), nil)
    default: return nil
    }
  }

  /// Changes what's in front or posts keys, so it can't run while another task is driving.
  var usesInput: Bool {
    switch self {
    case .volumeUp, .volumeDown, .setVolume, .changeVolume, .media, .mute, .unmute, .playPause,
      .clearDrawings, .sketch, .direct(.plan), .direct(.files), .direct(.read):
      false
    default: true
    }
  }
}

extension InstantCommand {
  /// Clicks or types. Bringing an app to the front doesn't, so nobody has to let go of the mouse first.
  var needsHands: Bool {
    switch self {
    case .openApp, .quitApp, .direct(.go): false
    default: usesInput
    }
  }
}

extension TaskRunner {
  /// Whether it's just what takes the last step back, and the user has asked for that.
  func isTakeback(_ move: DirectMove) -> Bool {
    move == environment.takeback(request)
  }

  func runCommands() {
    commandTask = Task {
      while machine.isRunning, let command = commands.first {
        guard await run(command) else { break }
      }
      commandTask = nil
      goOn()
    }
  }

  func add(_ command: InstantCommand) {
    guard !machine.isEnded else { return }
    commands.append(command)
    goOn()
  }

  /// Returns whether to go on with the next command.
  private func run(_ command: InstantCommand) async -> Bool {
    let started = clock.now()
    var record = ActionRecord(
      id: "instant-\(doneCommands.count + 1)", toolName: "instant",
      summary: StatusWords.doing(command), app: app, startedAt: started)
    isTouching = false
    setStatus(record.summary)
    events.send(.actionStarted(id, record))
    if let work = commandTask { gate.setAction { work.cancel() } }
    defer { gate.setAction(nil) }
    do {
      if command.usesInput { try await takeInput(for: nil) }
      if case .find(let query) = command {
        // Find changes focus. Check the actual destination after opening the search field.
        guard dependencies.safety.containsSecret(query) == nil else {
          throw ActionStop.refused("\(AppIdentity.name) cannot search for private credentials.")
        }
        let owner = await dependencies.accessibility.frontmostApp()
        try await performInstant(.press(chord: "super+f"))
        try await clock.sleep(.milliseconds(120))
        guard let owner, owner == (await dependencies.accessibility.frontmostApp()) else {
          throw ActionStop.refused("The search window changed. Nothing was typed.")
        }
        try await performInstant(.type(query))
      } else {
        try await performInstant(command)
      }
      finish(command, startedAt: started, &record)
      return true
    } catch {
      return fail(command, error, &record)
    }
  }

  private func performInstant(_ wanted: InstantCommand) async throws {
    var command = wanted
    var approved: (ApprovalReceipt, ReviewRequest)?
    var typing: (AgentAction, AXElementID?)?
    // Quitting needs no card: the user said so, and an app with unsaved work asks by itself.
    if case .quitApp(let candidate) = command, candidate.bundleID == AppIdentity.bundleID {
      events.send(.quitRequested)
      return
    }
    if let (asked, input) = command.safetyInput {
      let front = await dependencies.accessibility.frontmostApp()
      let (action, menuCommand) = try await named(asked)
      if case .direct(let move) = action { command = .direct(move) }
      var target = await finder.find(for: action, input: input, scene: nil)
      if let menuCommand { target.element = menuCommand }
      if input != nil, let known = target.app, known != front {
        throw ActionStop.refused("The active app changed. Nothing was posted.")
      }
      target.app = front
      let clearance = try await clear(action, input: input, target: target, nil)
      if case .approved(let permission) = clearance {
        guard await finder.isUnchanged(permission.target, for: action, input: input) else {
          throw ActionStop.refused("The target changed during review. Nothing was posted.")
        }
        approval = nil
        approved = (permission.receipt, permission.request)
      }
      if input != nil {
        guard let app = target.app, app == (await dependencies.accessibility.frontmostApp()) else {
          throw ActionStop.refused("The active app changed. Nothing was posted.")
        }
        typing = (action, target.element?.id)
      }
    }
    try Task.checkCancellation()
    guard !dependencies.session.suspended else {
      throw ActionStop.refused("The session is suspended. Nothing was posted.")
    }
    if command.usesInput {
      if command.needsHands { try await waitForHands() }
      isAtWork = true
      updateExposure()
    }
    defer { handsOff() }
    try gate.pass()
    if let (receipt, request) = approved { try receipt.redeem(for: request) }
    isTouching = true
    if command.usesInput {
      hasDriven = true
      environment.inputLog.note(id, at: clock.now())
    }
    if command == .clearDrawings {
      environment.overlay.send { $0.remove(nil) }
    } else if case .sketch(let sketches) = command {
      let displays = dependencies.displays
      guard let display = await displays.activeDisplay() ?? displays.displays().first else {
        throw ActionStop.failed("There's no screen to draw on.")
      }
      let color = dependencies.settings.current.annotationColor ?? .markerRed
      let marks = sketches.flatMap {
        $0.marks(in: display.visibleFrame, on: display.id, color: color, task: id)
      }
      environment.overlay.send { $0.add(marks) }
      hasDrawn = true
    } else if case .direct(let move) = command {
      // It says itself what came of it: "Playing Baile de Favela by MC João."
      deed = try await inTheirTongue { try await dependencies.moves.run(move) }
      environment.takeback.note(move, at: clock.now())
    } else {
      try await dependencies.instant.execute(command)
      if command.usesInput { environment.takeback.forget() }
    }
    if let (action, field) = typing { typed.record(action, in: field) }
  }

  private func finish(
    _ command: InstantCommand, startedAt start: MonotonicTime, _ record: inout ActionRecord
  ) {
    let now = clock.now()
    commands.removeFirst()
    doneCommands.append(command)
    switch command {
    // Opening an app takes as long as the app does, so its end isn't when the action was posted.
    case .openApp, .quitApp: break
    default: environment.latency.record(.instantCommand, from: recognizedAt, to: now)
    }
    events.send(.instantCommand(command, elapsed: now - recognizedAt))
    HearingTrace.shared.note(.action(record.summary), at: now)
    record.finishedAt = now
    record.outcome = .succeeded
    events.send(.actionFinished(id, record))
    let did = deed?.said ?? StatusWords.did(command)
    history.append(did)
    draft.note("\(AppIdentity.name) has already done this part: \(did)")
    draft.changesSince = draft.changesSince ?? start
    lastAction = SurpriseRules.LastAction(endedAt: now, effect: .newContent)
    // "Play cat videos on YouTube": the results are there, but nothing plays. Somebody has to choose one.
    if case .direct(.play) = command, deed?.isOnlyAStep == true,
      !draft.messages.contains(where: { $0.kind == .request })
    {
      draft.messages.insert(UserMessage(text: request, kind: .request), at: 0)
    }
  }

  private func fail(
    _ command: InstantCommand, _ error: any Error, _ record: inout ActionRecord
  ) -> Bool {
    record.finishedAt = clock.now()
    let isInterruption =
      error is CancellationError || error is InputGate.Closed
      || error as? ActuationError == .interrupted
    record.outcome = isInterruption && !isTouching ? .notExecuted : .failed
    record.detail = String(describing: error)
    events.send(.actionFinished(id, record))
    if gate.isClosed(by: .takeover), machine.isRunning { takeOver() }
    // Not begun: it runs when the task goes on.
    if isInterruption, !isTouching { return false }
    guard !machine.isEnded else { return false }
    commands.removeAll()
    switch error {
    // A blocked instant request may contain a secret. Never send it to the model as fallback.
    case ActionStop.userMustAct(let task, _):
      fail(task)
      return false
    case ActionStop.refused(let message), ActionStop.failed(let message):
      fail(message)
      return false
    case ActuationError.secureInputActive:
      fail("\(AppIdentity.name) cannot type in a secure field.")
      return false
    case ActionStop.declined:
      finish("Cancelled")
      return false
    case ActuationError.notPermitted:
      hold(.missingPermission(.accessibility))
    case DirectMoveError.needsPermission(let task):
      fail(task)
      return false
    default: break
    }
    // The model finds another way, or explains why there's none.
    let what = StatusWords.doing(command)
    let why = (error as? DirectMoveError).map { ": " + ProblemWords.describe($0) } ?? ""
    draft.note(
      isInterruption
        ? "\(what) was interrupted; part of it may have happened"
        : "\(what) didn't work directly\(why)")
    if !draft.messages.contains(where: { $0.kind == .request }) {
      draft.messages.insert(UserMessage(text: request, kind: .request), at: 0)
    }
    return false
  }
}
