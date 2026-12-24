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
    default: return nil
    }
  }

  /// Changes what's in front or posts keys, so it can't run while another task is driving.
  var usesInput: Bool {
    switch self {
    case .volumeUp, .volumeDown, .setVolume, .changeVolume, .mute, .unmute, .playPause,
      .clearDrawings:
      false
    default: true
    }
  }
}

extension TaskRunner {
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

  private func performInstant(_ command: InstantCommand) async throws {
    var approved: (ApprovalReceipt, ReviewRequest)?
    var typing: (AgentAction, AXElementID?)?
    if command.needsReview {
      if case .quitApp(let candidate) = command, candidate.bundleID == AppIdentity.bundleID {
        events.send(.quitRequested)
        return
      }
      approved = try await review(command)
    } else if let (action, input) = command.safetyInput {
      let front = await dependencies.accessibility.frontmostApp()
      var target = await finder.find(for: action, input: input, scene: nil)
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
    try gate.pass()
    if let (receipt, request) = approved { try receipt.redeem(for: request) }
    isTouching = true
    if command.usesInput {
      hasDriven = true
      environment.inputLog.note(id, at: clock.now())
    }
    if command == .clearDrawings {
      environment.overlay.send { $0.remove(nil) }
    } else {
      try await dependencies.instant.execute(command)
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
    record.finishedAt = now
    record.outcome = .succeeded
    events.send(.actionFinished(id, record))
    history.append(StatusWords.did(command))
    draft.note("\(AppIdentity.name) has already done this part: \(StatusWords.did(command))")
    draft.changesSince = draft.changesSince ?? start
    lastAction = SurpriseRules.LastAction(endedAt: now, effect: .newContent)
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
    default: break
    }
    // The model finds another way, or explains why there's none.
    let what = StatusWords.doing(command)
    draft.note(
      isInterruption
        ? "\(what) was interrupted; part of it may have happened" : "\(what) didn't work directly")
    if !draft.messages.contains(where: { $0.kind == .request }) {
      draft.messages.insert(UserMessage(text: request, kind: .request), at: 0)
    }
    return false
  }

  private func review(
    _ command: InstantCommand
  ) async throws -> (ApprovalReceipt, ReviewRequest) {
    var name = StatusWords.doing(command)
    if case .quitApp(let app) = command { name = "Quit \(app.name)" }
    let request = ReviewRequest(
      taskID: id, summary: "\(name). Unsaved work could be lost.", kind: .delete,
      targetDescription: name, app: app, source: .rule("instant command"))
    let receipt = try await review(
      request, of: ActionTarget(app: app), for: nil, input: nil, nil)
    return (receipt, request)
  }
}
