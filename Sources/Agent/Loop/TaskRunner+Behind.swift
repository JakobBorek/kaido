import WingsuitCore

// Windows that aren't on the screen: on another desktop, behind others, minimized. The user works in front, and nothing of theirs moves.
extension TaskRunner {
  /// What it looks like there, and what can be pressed.
  func look(at wish: LookRequest, saying words: String? = nil) async throws -> CallOutcome {
    let moves = dependencies.moves
    let seen = try await moves.run(.look(wish))
    behind = seen.window
    var data = seen.data ?? ""
    if let window = seen.window?.controls, let region = window.windowFrame {
      let size = PixelSize(width: Int(region.width), height: Int(region.height))
      let list = dependencies.compactor.compact(
        window,
        geometry: seen.picture?.geometry
          ?? FrameGeometry(displayID: 0, region: region, imageSize: size),
        options: AXCompactOptions(maxTokens: tuning.elementTokens))
      if !list.isEmpty {
        data +=
          "\ncontrols. `ax_press` with its ID opens or presses one right there, `ax_set_value` fills one in:\n\(list)"
      }
    }
    suspicions += dependencies.safety.scanForInjection([data], task: request)
    var result = ActionResult.text(
      (words ?? seen.said) + (data.isEmpty ? "" : QuotedData.wrap(data)))
    if let picture = seen.picture { result.content.append(.image(picture)) }
    return CallOutcome(result: result)
  }

  /// A small model, and sometimes a big one, wants to "go to" a row it has seen in that window. Nothing on the Mac is called that, but the row is.
  func seenBehind(_ action: AgentAction) -> AgentAction? {
    guard case .direct(.go(let name, let kind)) = action, kind == nil || kind == .window,
      let controls = behind?.controls
    else { return nil }
    let wanted = Wording.normalized(name)
    let same = controls.elements.filter {
      $0.isPressable && $0.isEnabled && Wording.normalized($0.label) == wanted
    }
    // The window itself is brought to the front, as it says.
    guard same.count == 1, wanted != Wording.normalized(controls.windowTitle ?? "") else {
      return nil
    }
    return .axPress(same[0].id)
  }

  /// The control an action is about, when it's in the window that was looked at and not in the one in front.
  func behindTheFront(_ action: AgentAction) -> (AXElement, DirectMoveResult.SeenWindow)? {
    let id: AXElementID
    switch action {
    case .axPress(let one), .axSetValue(let one, _): id = one
    default: return nil
    }
    guard sent?.scene?[id] == nil, let behind, let element = behind.controls?[id] else {
      return nil
    }
    return (element, behind)
  }

  /// Presses it there or fills it in, and looks again. Only what needs nobody's yes: whoever approves something has to see it.
  func reach(
    _ element: AXElement, in window: DirectMoveResult.SeenWindow, _ action: AgentAction,
    with tool: any AgentTool, _ call: ToolCall
  ) async throws -> CallOutcome {
    guard let scene = window.controls else { throw ActionStop.failed("Look at the window first.") }
    var target = ActionTarget(app: scene.app, windowTitle: scene.windowTitle, url: scene.url)
    target.element = element
    let proposal = ProposedAction(
      taskID: id, action: action, target: element, nearbyText: [], app: scene.app,
      windowTitle: scene.windowTitle, url: scene.url, pendingText: nil)
    guard case .allow = dependencies.safety.evaluate(proposal, declared: nil),
      whatThePageMayWant(action) == nil
    else {
      throw ActionStop.failed(
        "Not done in the background: the user has to see this one. Bring the window to the front with `go_to` \(ContextWriter.quoted(scene.windowTitle ?? scene.app.name, limit: 60)) and do it there."
      )
    }
    _ = try await clear(action, input: nil, target: target, call)
    guard !dependencies.session.suspended else {
      throw ActionStop.refused("The session is suspended. Nothing was pressed.")
    }
    try gate.pass()
    let result = try await run(tool, action)
    guard !result.isError else { return CallOutcome(result: result, record: .failed) }
    // Whatever it opens needs a moment, and nobody sees when it's there.
    try await clock.sleep(tuning.behind)
    return try await look(
      at: LookRequest(window: window.id),
      saying: "Done in the background, nothing has moved. This is the window now.")
  }
}
