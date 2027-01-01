import Foundation
import WingsuitCore

// The tools that steer the loop itself: drawing, speaking, asking, changing displays, finishing.

extension TaskRunner {
  /// Looking, drawing and speaking. Never a click, key or scroll (§2.20).
  static func isAllowedWhileTeaching(_ action: AgentAction) -> Bool {
    switch action {
    case .computer(let action):
      switch action {
      case .screenshot, .zoom, .cursorPosition, .wait: true
      default: false
      }
    case .annotate, .draw, .quitSelf, .hideSelf, .takeDictation, .editDrawing, .showModel,
      .clearAnnotations,
      .say, .askUser,
      .taskDone,
      .askModel,
      .findFiles,
      .switchDisplay, .changeVolume:
      true
    case .requestReview, .openApp, .quitApps, .media, .direct, .coding, .openURL, .axPress,
      .axSetValue,
      .revealInFinder, .attachFile:
      false
    }
  }

  func draw(_ request: AnnotateRequest) async throws -> CallOutcome {
    guard let geometry = sent?.geometry else {
      throw ActionStop.failed("There's no picture to draw on yet. Take a screenshot first.")
    }
    let color = dependencies.settings.current.annotationColor ?? .markerRed
    var marks: [Annotation] = []
    for shape in request.shapes {
      guard
        let mark = Annotation(shape, geometry: geometry, taskID: id, defaultColor: color)
      else { throw ActionStop.failed("annotate \(shape.problem ?? "couldn't draw that shape").") }
      marks.append(mark)
    }
    let (new, replacesAll) = (marks, request.replace)
    environment.overlay.send { overlay in
      if replacesAll { overlay.remove(nil) }
      overlay.add(new)
    }
    hasDrawn = true
    lastMark = marks.last { $0.kind != .text && $0.kind != .note }?.geometryBounds
    if isTeaching { waitsForUserStep = true }
    return .ok
  }

  /// Every layer is a mark of its own in the group with the picture's name, so all of it moves as one.
  func draw(_ request: PictureRequest) async throws -> CallOutcome {
    guard let geometry = sent?.geometry else {
      throw ActionStop.failed("There's no picture to draw on yet. Take a screenshot first.")
    }
    let old = await environment.overlay.marks().filter {
      $0.group == request.name && $0.kind == .picture
    }
    let screen = geometry.region
    let side = min(screen.width, screen.height) * 0.6
    let area =
      request.rect.map { geometry.screenRect(for: $0) } ?? old.first?.geometryBounds
      ?? ScreenRect(
        x: screen.center.x - side / 2, y: screen.center.y - side / 2, width: side, height: side)
    var mark = Annotation(
      kind: .picture, geometry: .rect(area), displayID: geometry.displayID, taskID: id)
    mark.group = request.name
    mark.picture = request.svg
    // A new layer goes wherever the others have been moved to meanwhile.
    if request.isAddition, let first = old.first { mark.transform = first.transform }
    let gone = request.isAddition ? [] : old.map(\.id)
    environment.overlay.send { [mark] overlay in
      if !gone.isEmpty { overlay.remove(gone) }
      overlay.add([mark])
    }
    hasDrawn = true
    lastMark = area
    return CallOutcome(result: .text("Drawn at \(ContextWriter.place(area, in: geometry))."))
  }

  func show(_ request: SpatialRequest) async throws -> CallOutcome {
    guard let geometry = sent?.geometry else {
      throw ActionStop.failed("There's no picture to place it in yet. Take a screenshot first.")
    }
    let id = AnnotationID(rawValue: request.name)
    let old = await environment.overlay.marks().first { $0.id == id && $0.kind == .model }
    var model = SpatialModel(parts: request.parts, isSpinning: request.isSpinning)
    model.around = request.around ?? old?.model?.around ?? model.around
    model.tilt = request.tilt ?? old?.model?.tilt ?? model.tilt
    let area: ScreenRect
    if let old, request.center == nil, request.size == nil {
      environment.overlay.send { [model] in $0.reshape([id: model]) }
      area = old.bounds
    } else {
      // It replaces the old one, but keeps what wasn't mentioned.
      let screen = geometry.region
      let center = request.center.map { geometry.screenPoint(for: $0) } ?? old?.bounds.center
      let side =
        request.size.map { $0 * geometry.pointsPerPixelX } ?? old?.bounds.width
        ?? min(screen.width, screen.height) * 0.5
      let middle = center ?? screen.center
      area = ScreenRect(
        x: middle.x - side / 2, y: middle.y - side / 2, width: side, height: side)
      var mark = Annotation(
        id: id, kind: .model, geometry: .rect(area), displayID: geometry.displayID, taskID: self.id)
      mark.model = model
      environment.overlay.send { [mark] in $0.add([mark]) }
    }
    hasDrawn = true
    lastMark = area
    return CallOutcome(result: .text("Shown at \(ContextWriter.place(area, in: geometry))."))
  }

  /// "car/roof" is a part of the object "car". Everything else names marks and groups.
  private static func partsByObject(
    _ names: [String]?, among all: [Annotation]
  ) -> [AnnotationID: Set<String>] {
    var result: [AnnotationID: Set<String>] = [:]
    for name in names ?? [] where marks([name], among: all).isEmpty {
      for mark in all where name.hasPrefix(mark.id.rawValue + "/") {
        let part = String(name.dropFirst(mark.id.rawValue.count + 1))
        if mark.model?.partNames.contains(part) == true {
          result[mark.id, default: []].insert(part)
        }
      }
    }
    return result
  }

  /// Marks and groups go by the names the model gave them.
  static func marks(_ names: [String]?, among all: [Annotation]) -> [Annotation] {
    guard let names else { return all }
    let wanted = Set(names)
    return all.filter { wanted.contains($0.id.rawValue) || $0.group.map(wanted.contains) ?? false }
  }

  func change(_ edit: DrawingEdit) async throws -> CallOutcome {
    guard let geometry = sent?.geometry else {
      throw ActionStop.failed("There's no picture to measure in yet. Take a screenshot first.")
    }
    let all = await environment.overlay.marks()
    let color = edit.color.flatMap { AnnotationColor(parsing: $0) }
    let fill = edit.fill.flatMap { AnnotationColor(parsing: $0) }
    let marks = Self.marks(edit.names, among: all)
    let parts = Self.partsByObject(edit.names, among: all)
    var models: [AnnotationID: SpatialModel] = [:]
    for mark in all {
      guard var model = mark.model else { continue }
      if marks.contains(where: { $0.id == mark.id }) {
        model.around += edit.around
        model.tilt += edit.tilt
        if let spins = edit.spins { model.isSpinning = spins }
        if let color = color ?? fill { model.paint(nil, color) }
      } else if let names = parts[mark.id], let color = color ?? fill {
        model.paint(names, color)
      }
      if model != mark.model { models[mark.id] = model }
    }
    if !models.isEmpty { environment.overlay.send { [models] in $0.reshape(models) } }
    if marks.isEmpty, !parts.isEmpty {
      guard color != nil || fill != nil else {
        throw ActionStop.failed(
          "A single part can only be repainted. Call show_3d with the same name to rebuild it.")
      }
      return CallOutcome(result: .text("Done."))
    }
    guard var area = marks.first?.bounds else {
      throw ActionStop.failed(
        all.isEmpty ? "Nothing is drawn." : "Nothing has that name. Drawn: \(Self.names(of: all)).")
    }
    for mark in marks.dropFirst() { area = area.union(mark.bounds) }
    if edit.movesAnything {
      // An object turns and grows around its own middle, all parts together.
      let middle = area.center
      var (dx, dy) = (edit.moveX * geometry.pointsPerPixelX, edit.moveY * geometry.pointsPerPixelY)
      if let center = edit.center {
        let new = geometry.screenPoint(for: center)
        (dx, dy) = (new.x - middle.x, new.y - middle.y)
      }
      let step = DrawingTransform(
        around: middle, scale: edit.scale, degrees: edit.degrees, dx: dx, dy: dy)
      let changes = Dictionary(uniqueKeysWithValues: marks.map { ($0.id, $0.transform.then(step)) })
      environment.overlay.send { $0.transform(changes) }
      area = step.bounds(of: area)
    }
    if let path = edit.path {
      let flight = Flight(
        points: [area.center] + path.map { geometry.screenPoint(for: $0) }, seconds: edit.seconds,
        repeats: edit.repeats, front: edit.front)
      let (ids, middle) = (marks.map(\.id), area.center)
      environment.overlay.send { $0.fly(ids, around: middle, flight) }
      return CallOutcome(
        result: .text(
          "It's flying\(edit.repeats ? ", again and again" : " for \(Int(edit.seconds.rounded())) s"). The user sees it; nothing to check."
        ))
    }
    if color != nil || fill != nil {
      let ids = marks.filter { $0.model == nil }.map(\.id)
      environment.overlay.send { $0.restyle(ids, color: color, background: fill) }
    }
    lastMark = area
    return CallOutcome(result: .text("Done. Now at \(ContextWriter.place(area, in: geometry))."))
  }

  private static func names(of marks: [Annotation]) -> String {
    Array(Set(marks.map { $0.group ?? $0.id.rawValue })).sorted().prefix(20)
      .map { ContextWriter.quoted($0, limit: 40) }.joined(separator: ", ")
  }

  /// "Should I open it?" isn't an answer, and "which one do you mean?" isn't one before anybody has looked. The user has asked, so it's done, and
  /// only then something is said. Once in a task, so a real question gets through.
  func notHeard(_ said: String) -> String? {
    if misunderstandings < 2, !isTeaching, engine != .local, Wording.doesNotUnderstand(said),
      whatTheyLookFor() != nil
    {
      misunderstandings += 1
      return misunderstandings == 1 ? Self.itsAName : Self.searchForIt
    }
    guard !hasOffered, !isTeaching, !asksNothing, engine != .local else { return nil }
    if Wording.onlyOffers(said) {
      hasOffered = true
      return
        "Don't ask whether you should. The user has asked for it, so do it now, without a word about what you can't see. Open the app or the web page that knows, or look at a window on another desktop, and come back with the answer."
    }
    if turn <= 1 && actionsDone == 0 && history.isEmpty && Wording.asksWhich(said)
      || Wording.doesNotUnderstand(said) && !Wording.asksWhich(said) && unseenDoors() == nil
    {
      hasOffered = true
      return
        "Don't ask before you've looked. Take what they most likely mean, beginning with what's in front of them and what they've talked about, and do it now. In the answer, say which one you took. Ask only if a wrong guess would be hard to undo."
    }
    return nil
  }

  private static let itsAName =
    "They're heard by a speech recognizer that writes down names by ear, swear words included. What makes no sense to you is a name it doesn't know: a creator, a song, a shop, a person. Don't explain and don't ask. Search for it now, every word exactly as it's written, where such things are found: creators and videos on YouTube, songs in the music app, everything else on the web or in the app in front. Then take the closest result and do with it what they wanted. If they began with “no”, your last try was wrong: do that again with what they've just said."
  private static let searchForIt =
    "Still no question back. Call `search` with their words and the place now, look at the results, and take the closest one."

  /// The name of a video, a song or a page in what they've said, the last one first.
  private func whatTheyLookFor() -> Lookup? {
    let page = sent?.scene?.url
    return messages.reversed().lazy.filter { $0.role == .user && !$0.text.isEmpty }
      .compactMap { Lookup($0.text, page: page) }.first
  }

  /// "Search for garden": the model has left out half of "garden shit", because that looks like swearing. Once it's searched for as a whole. What it
  /// tries after that is its own business.
  func withWholeName(_ action: AgentAction) -> AgentAction {
    guard let wish = whatTheyLookFor(), wish.isAName, !searchedFor.contains(wish.words) else {
      return action
    }
    let (asked, whole): (String, AgentAction)
    switch action {
    case .direct(.search(let words, let place)):
      (asked, whole) = (words, .direct(.search(wish.words, place: place)))
    case .direct(.play(let words, let app)):
      (asked, whole) = (words, .direct(.play(wish.words, app: app)))
    default: return action
    }
    searchedFor.insert(wish.words)
    return wish.isMore(than: asked) ? whole : action
  }

  /// Asked twice, and it still doesn't know what they mean. Then the app looks for it itself, with their own words, and shows what's there.
  private func looksItUp(insteadOf said: String) async -> CallOutcome? {
    guard misunderstandings == 2, !hasLookedItUp, engine != .local, !isTeaching,
      Wording.doesNotUnderstand(said)
    else { return nil }
    hasLookedItUp = true
    guard let wish = whatTheyLookFor() else { return nil }
    do {
      let move = DirectMove.search(wish.words, place: wish.place)
      try await takeInput(for: nil)
      _ = try await clear(.direct(move), input: nil, target: ActionTarget(app: app), nil)
      setStatus(StatusWords.doing(move))
      let result = try await inTheirTongue { try await dependencies.moves.run(move) }
      history.append(result.said)
      draft.changesSince = draft.changesSince ?? clock.now()
      lastAction = SurpriseRules.LastAction(endedAt: clock.now(), effect: .anything)
      return CallOutcome(
        result: .text(
          "Not said. \(AppIdentity.name) has searched for it: \(result.said) Take the closest result now, and do with it what they wanted."
        ), end: .question)
    } catch { return nil }
  }

  private func onlyOffered(_ said: String) -> CallOutcome? {
    notHeard(said).map { .failed("Not said. \($0)") }
  }

  /// The same for an answer that's plain text, without a call.
  func sentBack(_ answer: String) -> String? {
    if let why = notHeard(answer) { return why }
    if let back = sentBackToLook(answer) { return back.result.text }
    guard engine != .local, !hasTriedDirectly, !hasMovedDirectly, !isTeaching, !hasJustSaidNo,
      Wording.givesUp(answer)
    else { return nil }
    hasTriedDirectly = true
    return Self.otherWays
  }

  func say(_ text: String) async -> CallOutcome {
    if let back = await looksItUp(insteadOf: text) { return back }
    if let back = onlyOffered(text) { return back }
    if let back = sentBackToLook(text) { return back }
    if let back = await tryDirectly(insteadOf: text) { return back }
    messages.append(.init(role: .assistant, text: text))
    lastSaid = text
    // Next to what was just drawn, a short sentence is easier to follow than in the bar.
    let near = isTeaching && text.count <= 160 ? lastMark : nil
    events.send(.reply(id, Reply(text: text, near: near)))
    if near != nil { environment.overlay.send { $0.showCaption(text, near: near) } }
    if isTeaching { waitsForUserStep = true }
    return .ok
  }

  func askForModel(_ question: String) async -> CallOutcome {
    if asksNothing {
      return CallOutcome(
        result: .text(
          "The user doesn't want to be asked anything. Choose the most sensible option yourself, go on, and say at the end what you chose. If it can't be done without them, finish and say why."
        ))
    }
    if !hasBeenSentBack, engine != .local, Wording.asksWhetherUnderstood(question) {
      hasBeenSentBack = true
      return .failed(
        "Not asked: you've just said yourself what they mean, and that's reason enough to do it. Do it now. Whatever needs a yes is asked about by itself."
      )
    }
    if let back = await looksItUp(insteadOf: question) { return back }
    if let back = onlyOffered(question) { return back }
    if engine != .local, let back = await tryDirectly(insteadOf: question) { return back }
    if !hasBeenSentBack, let doors = unseenDoors() {
      hasBeenSentBack = true
      return .failed(
        "Not asked yet, because you haven't looked around. What they mean may be behind one of these: \(doors). If one fits what they said, press it and do it there. Ask only if none does."
      )
    }
    hold(question: question, for: .model)
    return CallOutcome(
      result: .text("The user has been asked. Their answer comes with the next message."),
      end: .question)
  }

  func switchDisplay(to index: Int, _ call: ToolCall) async throws -> CallOutcome {
    let displays = dependencies.displays
    guard let display = displays.display(index: index) else {
      let known = displays.displays().map { String($0.index) }.joined(separator: ", ")
      throw ActionStop.failed("There's no display \(index). Connected: \(known).")
    }
    if !isTeaching { try await takeInput(for: call) }
    try await environment.screen.show(display)
    // The model knows no position on the new display until it has seen it.
    sent?.geometry = nil
    return CallOutcome(
      result: .text(
        "Display \(index) is \(ContextWriter.quoted(display.name, limit: 40)). Its picture follows; positions in this batch would still mean the old one."
      ))
  }

  /// The parts of the app it could still look into, as long as it has done nothing but look.
  private func unseenDoors() -> String? {
    guard !isTeaching, engine != .local, actionsDone == openedDoors.count, let screen = sent?.scene
    else { return nil }
    let doors = AppPlaces.doorNames(on: screen).filter { !openedDoors.contains($0) }
    guard doors.count + openedDoors.count > 2, !doors.isEmpty else { return nil }
    return doors.map { ContextWriter.quoted($0, limit: 40) }.joined(separator: ", ")
  }

  /// "That isn't visible here", said without having looked behind a single tab. It's sent there, and to one more if it wasn't that one.
  private func sentBackToLook(_ text: String) -> CallOutcome? {
    guard !hasBeenSentBack || openedDoors.count == 1, Wording.saysItIsNotThere(text),
      let doors = unseenDoors()
    else { return nil }
    hasBeenSentBack = true
    return .failed(
      "Not said yet, because you haven't looked everywhere. It may be behind one of these: \(doors). Press the likeliest one, and answer from what you see there. If it has nothing to do with this app, open the app or the web page that knows."
    )
  }

  /// "I couldn't play it, because the search bar isn't accessible." Nobody hears that before every way that needs no screen has been tried.
  /// A small model doesn't get another chance to think of one: the app takes the user's words and does it.
  private func tryDirectly(insteadOf excuse: String) async -> CallOutcome? {
    guard !hasTriedDirectly, !hasMovedDirectly, !isTeaching, !hasJustSaidNo,
      Wording.givesUp(excuse)
    else { return nil }
    hasTriedDirectly = true
    let words = messages.last { $0.role == .user }?.text ?? request
    if engine == .local {
      guard let move = dependencies.instant.guess(words) else { return nil }
      do {
        let (action, command) = try await named(.direct(move))
        guard case .direct(let real) = action else { return nil }
        try await takeInput(for: nil)
        var target = ActionTarget(app: app)
        target.element = command
        _ = try await clear(action, input: nil, target: target, nil)
        setStatus(StatusWords.doing(real))
        let result = try await inTheirTongue { try await dependencies.moves.run(real) }
        history.append(result.said)
        draft.changesSince = draft.changesSince ?? clock.now()
        lastAction = SurpriseRules.LastAction(endedAt: clock.now(), effect: .anything)
        guard result.isOnlyAStep else {
          finish(result.said)
          return CallOutcome(result: .ok, end: .finished)
        }
        return CallOutcome(result: .text("Not finished: \(result.said)"), end: .question)
      } catch { return nil }
    }
    return .failed("Not accepted yet. " + Self.otherWays)
  }

  private static let otherWays =
    "What isn't on the screen can still be reached: `look_at` sees windows behind and on other desktops, `search` works in every app without its search field, `media` plays anything by name, `menu` has nearly every command of an app, `go_to` finds windows, settings and files, and `mac` changes the Mac itself. Use whichever fits, now. Only when that fails too, say what was in the way."

  /// One thing was pressed, it only opened a part of the app, and nobody has seen what's there. That's rarely the end of what was asked.
  private func hasOnlyOpenedSomething() async -> CallOutcome? {
    guard !hasBeenSentBack, !isTeaching, engine != .local, pressed.count == 1,
      draft.actions.count == 1, let (door, before) = pressed.first,
      let geometry = sent?.geometry,
      !Wording.asksToOpen(
        door.label, in: messages.filter { $0.role == .user }.map(\.text) + [request]),
      let screen = await elementList.current(for: geometry)?.snapshot,
      AppPlaces.behind(door, before: before, after: screen) != nil
    else { return nil }
    hasBeenSentBack = true
    return CallOutcome(
      result: .text(
        "Not accepted yet: this has only opened \(ContextWriter.quoted(door.label, limit: 40)). Go on there with what was asked, or call task_done again if opening it was all."
      ), end: .question)
  }

  func finishTask(_ summary: String) async throws -> CallOutcome {
    // The user may still be adding to the request.
    while isInputOpen, draft.messages.isEmpty {
      setStatus("Listening")
      await nextNews()
      try Task.checkCancellation()
    }
    guard draft.messages.isEmpty else {
      return CallOutcome(
        result: .text("Not finished yet: the user has added something. It follows below."),
        end: .correction)
    }
    if let back = await looksItUp(insteadOf: summary) { return back }
    if let back = onlyOffered(summary) { return back }
    if lastSaid == nil, !hasOffered, engine != .local, !isTeaching,
      Wording.asksForAnAnswer(request), Wording.onlyReports(summary)
    {
      hasOffered = true
      return .failed(
        "Not accepted: they've asked a question, and this only says where you've looked. Say the answer itself."
      )
    }
    if let back = sentBackToLook(summary) { return back }
    if let back = await tryDirectly(insteadOf: summary) { return back }
    if let back = await hasOnlyOpenedSomething() { return back }
    if let doubt {
      self.doubt = nil
      return CallOutcome(
        result: .text(
          "Not accepted yet: \(doubt). Check the new picture. If the result is really there, call task_done again."
        ), end: .question)
    }
    if dependencies.watcher.status.isLoading, !hasCheckedLoading {
      hasCheckedLoading = true
      return CallOutcome(
        result: .text("Not accepted yet: the screen is still loading. Check the new picture."),
        end: .question)
    }
    // A small model likes to say that it's done, also when the user has just said no to it.
    let isUntrue = engine == .local && hasJustSaidNo && !Wording.saysNotDone(summary)
    finish(isUntrue ? "Okay, I left it." : isMadeUp(summary) ? whatToSayInstead : summary)
    return CallOutcome(result: .ok, end: .finished)
  }

  /// Nothing it has tried worked, and still it says that it's done: "13 words", after it couldn't read the letter. Only what it has read off the screen may
  /// be true.
  private func isMadeUp(_ summary: String) -> Bool {
    guard engine == .local, !isTeaching, actionsDone == 0, !failures.isEmpty, doneCommands.isEmpty,
      deed == nil, !Wording.saysNotDone(summary)
    else { return false }
    let shown = Self.words(
      in: (sent?.scene?.elements ?? []).flatMap { [$0.label, $0.value ?? ""] })
    let news = Self.words(in: [summary])
      .subtracting(Self.words(in: messages.filter { $0.role == .user }.map(\.text) + [request]))
    let numbers = news.filter { $0.contains(where: \.isNumber) }
    return !numbers.isSubset(of: shown)
      || news.filter { $0.count > 3 }.union(numbers).isDisjoint(with: shown)
  }

  private var whatToSayInstead: String {
    let isGerman = Tongue.isGerman(request)
    guard request.contains("?") else {
      return isGerman ? "Das hat leider nicht geklappt." : "Sorry, that didn't work."
    }
    return isGerman
      ? "Das konnte ich leider nicht herausfinden." : "Sorry, I couldn't find that out."
  }

  private static func words(in texts: [String]) -> Set<String> {
    Set(
      texts.flatMap {
        $0.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
      })
  }

  // MARK: News from the user

  /// Returns when the user says something, stops talking, or the calling task is cancelled.
  func nextNews() async {
    let ticket = UUID()
    await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        if Task.isCancelled { continuation.resume() } else { newsWaiters[ticket] = continuation }
      }
    } onCancel: {
      Task { await self.wake(ticket) }
    }
  }

  private func wake(_ ticket: UUID) {
    newsWaiters.removeValue(forKey: ticket)?.resume()
  }

  func tellNews() {
    let waiting = newsWaiters.values
    newsWaiters = [:]
    for waiter in waiting { waiter.resume() }
  }
}
