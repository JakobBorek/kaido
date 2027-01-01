import Agent
import CoreGraphics
import CoreText
import Foundation
import Perception
import Safety
import WingsuitCore
import WingsuitMocks

/// A Mac that only exists in another program's memory. That one says over HTTP what's on the screen and is told what's done to it. With it the real
/// engine and a real model do whole tasks without a window, also while the screen is locked (`research/tune/whole.py`).
final class ImaginedMac: AccessibilityReading, AccessibilityActing, Actuating, DirectMoving,
  PointerReading
{
  private struct Thing: Decodable {
    var id: String
    var kind: String
    var label: String
    var value: String?
    var isSelected: Bool?
  }
  private struct Screen: Decodable {
    var app: String
    var window: String
    var url: String?
    var things: [Thing]
  }
  struct Answer: Decodable {
    var error: String?
    /// What a menu has, when the wanted option isn't in it.
    var offered: [String]?
  }
  struct Next: Decodable {
    var request: String?
    /// A sound file with the request, to be heard instead of read, and when its last word ends, in seconds.
    var sound: String?
    var spokenEnd: Double?
    /// Apps it has besides the usual ones.
    var apps: [String]?
    /// What they say next, once it has answered.
    var then: [String]?
    /// Only a question to the model about the request, without a Mac or a task.
    var question: String?
  }

  private let base: URL
  private let feed = Broadcaster<AXEvent>()
  private let focus = Locked<AXElementID?>(nil)
  private let receipts = MockActuator()
  /// What a model that looks at the screen gets to see. Drawn anew after everything that's done.
  let frames: MockFrameSource
  private let picture: Locked<Frame>

  init(at base: URL) {
    self.base = base
    let picture = Locked(SyntheticFrame.make())
    (self.picture, frames) = (picture, MockFrameSource(firstFrame: { _ in picture.value }))
  }

  /// Where a thing stands: one below the other, in columns.
  private static func place(_ index: Int) -> ScreenRect {
    ScreenRect(
      x: 60 + Double(index / 35) * 470, y: 70 + Double(index % 35) * 25, width: 430, height: 21)
  }

  func show() async {
    guard let screen = try? await ask("screen") as Screen else { return }
    let frame = Self.draw(screen, sequence: picture.value.sequence + 1)
    picture.value = frame
    if let file = ProcessInfo.processInfo.environment["IMAGINED_PICTURE"] {
      try? FrameEncoder().encode(frame, options: .screenshot).data.write(to: URL(filePath: file))
    }
    if frames.configuration != nil { frames.push(frame) }
  }

  private static func draw(_ screen: Screen, sequence: UInt64) -> Frame {
    SyntheticFrame.make(sequence: sequence, pixelSize: PixelSize(width: 1512, height: 982)) {
      context in
      Self.write("\(screen.app)   \(screen.window)", at: CGPoint(x: 60, y: 48), in: context)
      for (index, thing) in screen.things.enumerated() {
        let place = Self.place(index)
        let isText = thing.kind == "text"
        if !isText {
          context.setFillColor(CGColor(gray: thing.isSelected == true ? 0.75 : 1, alpha: 1))
          context.setStrokeColor(CGColor(gray: 0.6, alpha: 1))
          let box = CGRect(x: place.x, y: place.y, width: place.width, height: place.height)
          context.fill(box)
          context.stroke(box)
        }
        var words = thing.label
        switch thing.kind {
        case "CheckBox", "Switch": words = (thing.value == "on" ? "[x] " : "[  ] ") + words
        case "PopUpButton", "Slider", "ComboBox": words += ":  \(thing.value ?? "")"
        case "SecureTextField":
          words += ":  " + String(repeating: "•", count: thing.value?.count ?? 0)
        case "TextField", "TextArea", "SearchField": words += ":  \(thing.value ?? "")"
        default: break
        }
        Self.write(words, at: CGPoint(x: place.x + 8, y: place.y + 15), in: context)
      }
    }
  }

  private static func write(_ words: String, at point: CGPoint, in context: CGContext) {
    let font = CTFontCreateWithName("Helvetica" as CFString, 13, nil)
    let text = NSAttributedString(
      string: String(words.prefix(70)),
      attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(
          gray: 0.1, alpha: 1),
      ])
    context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
    context.textPosition = point
    CTLineDraw(CTLineCreateWithAttributedString(text), context)
  }

  // MARK: The other side

  func ask<T: Decodable>(_ what: String, _ body: [String: String]? = nil) async throws -> T {
    var request = URLRequest(url: base.appending(path: what), timeoutInterval: 10)
    if let body {
      request.httpMethod = "POST"
      request.httpBody = try JSONEncoder().encode(body)
    }
    return try JSONDecoder().decode(T.self, from: await URLSession.shared.data(for: request).0)
  }

  private func tell(_ what: String, _ body: [String: String], about id: AXElementID?) async throws {
    let answer: Answer = try await ask(what, body)
    if let id, let offered = answer.offered {
      throw AccessibilityError.noSuchOption(id, offered: offered)
    }
    guard let error = answer.error else { return }
    if let id, error.contains("not on this screen") { throw AccessibilityError.elementNotFound(id) }
    if let id, error.contains("can not be filled in") { throw AccessibilityError.unsupported(id) }
    throw AccessibilityError.failed(error)
  }

  // MARK: Reading

  var isTrusted: Bool { true }
  var cachedSnapshot: AXSnapshot? { nil }
  func frontmostApp() async -> AppInfo? { try? await snapshot(AXSnapshotOptions()).app }

  func snapshot(_ options: AXSnapshotOptions) async throws -> AXSnapshot {
    snapshot(of: try await ask("screen"))
  }

  private func snapshot(of screen: Screen) -> AXSnapshot {
    let fields: Set = ["TextField", "TextArea", "SearchField", "SecureTextField", "ComboBox"]
    let elements = screen.things.enumerated().map { place, thing in
      let isField = fields.contains(thing.kind)
      let isEmpty = isField && (thing.value ?? "").isEmpty
      return AXElement(
        id: AXElementID(rawValue: thing.id), role: thing.kind == "text" ? "StaticText" : thing.kind,
        label: isField ? "" : thing.label, value: isEmpty ? nil : thing.value,
        placeholder: isField ? thing.label : nil,
        frame: Self.place(place),
        isFocused: focus.value?.rawValue == thing.id, isSelected: thing.isSelected ?? false,
        isSecure: thing.kind == "SecureTextField", isPressable: thing.kind != "text" && !isField,
        isEditable: isField && thing.kind != "SecureTextField"
          || ["Slider", "PopUpButton"].contains(thing.kind))
    }
    return AXSnapshot(
      app: AppInfo(bundleID: "imagined.\(screen.app)", name: screen.app, pid: 4242),
      windowTitle: screen.window, windowFrame: ScreenRect(x: 0, y: 0, width: 1512, height: 982),
      url: screen.url, elements: elements, focusedID: focus.value)
  }

  func element(at point: ScreenPoint) async -> AXElement? {
    try? await snapshot(AXSnapshotOptions()).element(at: point)
  }
  func focusedElement() async -> AXElement? {
    guard let id = focus.value else { return nil }
    return try? await snapshot(AXSnapshotOptions())[id]
  }
  func isSecureInputActive() async -> Bool { await focusedElement()?.isSecure ?? false }
  func events() -> AsyncStream<AXEvent> { feed.subscribe() }
  func startObserving() async {}
  func stopObserving() async {}

  private struct Mouse: Decodable { var id: String?, selection: String? }

  /// What the invented user points at.
  func pointing() async -> Pointing? {
    guard let mouse = try? await ask("pointer") as Mouse, mouse.id != nil || mouse.selection != nil
    else { return nil }
    let element = mouse.id.map(AXElementID.init(rawValue:))
    let found = try? await snapshot(AXSnapshotOptions())
    let thing = element.flatMap { found?[$0] }
    return Pointing(
      point: thing?.frame.center ?? ScreenPoint(x: 700, y: 500), element: thing,
      selection: mouse.selection)
  }

  // MARK: Doing

  func press(_ id: AXElementID) async throws {
    try await tell("press", ["id": id.rawValue], about: id)
    focus.value = id
    await show()
  }
  func setValue(_ id: AXElementID, to text: String) async throws {
    guard try await snapshot(AXSnapshotOptions())[id]?.isSecure != true else {
      throw AccessibilityError.secureField(id)
    }
    try await tell("set", ["id": id.rawValue, "text": text], about: id)
    focus.value = id
    await show()
  }
  func focus(_ id: AXElementID) async throws { focus.value = id }
  func chooseMenuItem(_ path: [String], pid: Int32?) async throws {
    throw AccessibilityError.failed("There's no menu.")
  }
  func menuItems(pid: Int32?) async throws -> [[String]] { [] }

  func perform(_ action: InputAction, speed: ActionSpeed) async throws -> ActuationReceipt {
    switch action {
    case .type(let text): try? await tell("type", ["text": text], about: nil)
    case .key(let chord, _): try? await tell("key", ["text": chord], about: nil)
    default:
      if let point = action.location, let hit = await element(at: point) {
        try? await press(hit.id)
      }
    }
    await show()
    return try await receipts.perform(action, speed: speed)
  }
  func interrupt() {}
  var cursorLocation: ScreenPoint? { receipts.cursorLocation }

  // MARK: What isn't on the screen

  private struct Moved: Decodable {
    var said: String?
    var isOnlyAStep: Bool?
    var error: String?
    var near: [String]?
    /// What was read or found, and the same as a sentence.
    var data: String?
    var answer: String?
  }
  private struct Command: Decodable {
    var path: [String]?
    var near: [String]?
  }
  private struct Around: Decodable {
    struct Window: Decodable {
      var app: String
      var title: String
      var desktop: Int?
      var isMinimized: Bool?
    }
    var desktops: Int?
    var current: Int?
    var windows: [Window]?
  }

  private struct Looked: Decodable {
    var said: String
    var data: String?
    var id: UInt32?
    var screen: Screen?
  }

  /// A window that isn't in front, drawn the same way.
  private func look(_ request: LookRequest) async throws -> DirectMoveResult {
    var body: [String: String] = [:]
    if let name = request.name { body["name"] = name }
    if let window = request.window { body["window"] = "\(window)" }
    let seen: Looked = try await ask("look", body)
    guard let id = seen.id, let screen = seen.screen else {
      return DirectMoveResult(seen.said, isOnlyAStep: true, data: seen.data)
    }
    var image = try FrameEncoder().encode(
      Self.draw(screen, sequence: .random(in: 1_000_000...9_000_000)), options: .screenshot)
    image.caption = "The window of \(screen.app), which isn't on the screen. Not for clicking."
    return DirectMoveResult(
      seen.said, isOnlyAStep: true, data: seen.data, picture: image,
      window: .init(id: id, controls: snapshot(of: screen)))
  }

  /// Something else than a direct move that needs no screen either.
  func tell(_ action: AgentAction) async throws {
    let input = ToolCodec.encodeInput(action).objectValue ?? [:]
    var body = input.mapValues { $0.stringValue ?? $0.jsonString }
    body["tool"] = action.toolName
    let _: Moved = try await ask("move", body)
    await show()
  }

  func run(_ move: DirectMove) async throws -> DirectMoveResult {
    if case .look(let request) = move { return try await look(request) }
    let input = ToolCodec.encodeInput(.direct(move)).objectValue ?? [:]
    var body = input.mapValues { $0.stringValue ?? $0.jsonString }
    body["tool"] = AgentAction.direct(move).toolName
    let answer: Moved = try await ask("move", body)
    await show()
    if let near = answer.near {
      throw DirectMoveError.notFound(
        body["name"] ?? body["place"] ?? body["value"] ?? "", near: near)
    }
    if let error = answer.error { throw DirectMoveError.failed(error) }
    return DirectMoveResult(
      answer.said ?? "Done.", isOnlyAStep: answer.isOnlyAStep ?? false, data: answer.data,
      answer: answer.answer)
  }

  func command(named name: String, app: String?) async throws -> [String] {
    let answer: Command = try await ask("command", ["name": name, "app": app ?? ""])
    guard let path = answer.path else {
      throw DirectMoveError.notFound(name, near: answer.near ?? [])
    }
    return path
  }

  /// As on a Mac with Spotify.
  func app(for move: DirectMove) -> String? {
    guard case .play(_, let app) = move, app.map({ $0.lowercased() == "spotify" }) ?? true else {
      return nil
    }
    return "com.apple.Spotify"
  }
  var websites: [String] { ["youtube", "google", "google docs", "gmail"] }

  func elsewhere() async -> Elsewhere {
    guard let around = try? await ask("elsewhere") as Around, let windows = around.windows else {
      return Elsewhere()
    }
    return Elsewhere(
      desktops: around.desktops ?? 1, current: around.current,
      windows: windows.map {
        Elsewhere.Window(
          app: $0.app, title: $0.title, desktop: $0.desktop, isMinimized: $0.isMinimized ?? false)
      })
  }
}

/// Opening an app or a page shows it on the invented Mac.
private struct ImaginedApps: AppCataloging {
  let known: MockAppCatalog
  let mac: ImaginedMac

  func resolve(_ name: String) -> AppCandidate? { known.resolve(name) }
  func installedApps() -> [AppCandidate] { known.installedApps() }
  func open(_ app: AppCandidate) async throws -> AppInfo {
    let info = try await known.open(app)
    try? await mac.tell(.openApp(name: app.name))
    return info
  }
  func openURL(_ url: URL) async throws {
    try await known.openURL(url)
    try? await mac.tell(.openURL(url.absoluteString))
  }
  func quit(_ app: AppCandidate) async throws { try await known.quit(app) }
  func quitAll(except kept: [AppCandidate]) async -> (closed: [String], open: [String]) {
    await known.quitAll(except: kept)
  }
  func refresh() async {}
}

/// Finds the files of the invented Mac. Nobody's real ones are in an exam.
private struct ImaginedFiles: FileSearching {
  let mac: ImaginedMac
  private struct Found: Decodable { var files: [String]? }

  func search(_ query: FileQuery, limit: Int) async throws -> [FoundFile] {
    let found = try? await mac.ask("find", ["text": query.text]) as Found
    return (found?.files ?? []).prefix(limit).map {
      FoundFile(url: URL(filePath: $0), kind: URL(filePath: $0).pathExtension)
    }
  }
}

/// Projects that nobody builds: what's ordered is only written down on the other side.
private struct ImaginedCoding: CodingLeading {
  let mac: ImaginedMac
  private struct Project: Decodable { var title: String?, goal: String? }

  private func tell(_ body: [String: String]) async {
    let _: ImaginedMac.Answer? = try? await mac.ask(
      "move", body.merging(["tool": "coding_project"]) { a, _ in a })
  }
  func start(_ order: CodingOrder) async throws -> CodingProject {
    await tell(["action": "start", "goal": order.goal, "folder": order.folder ?? ""])
    return CodingProject(goal: order.goal, title: order.name ?? "Project", folder: "/tmp/new")
  }
  func projects() async -> [CodingProject] {
    guard let one = try? await mac.ask("project") as Project, let title = one.title else {
      return []
    }
    var project = CodingProject(goal: one.goal ?? title, title: title, folder: "/tmp/\(title)")
    (project.phase, project.status) = (.building, "Claude: Price list")
    project.items = [
      .init(id: "1", title: "Begin", brief: "", state: .done),
      .init(id: "2", title: "Price list", brief: "", state: .running),
    ]
    return [project]
  }
  func tell(_ project: UUID, _ words: String) async throws -> String {
    await tell(["action": "change", "words": words])
    return "Noted. It's done next."
  }
  func stop(_ project: UUID) async { await tell(["action": "stop"]) }
  func goOn(_ project: UUID) async { await tell(["action": "continue"]) }
  func open(_ project: UUID) async throws { await tell(["action": "open"]) }
  func changes() -> AsyncStream<CodingProject> { AsyncStream { $0.finish() } }
  func team() async -> [CodingMember] { [] }
}

/// Understands quick commands like the real app, but the volume, the songs and the apps are those of the invented Mac. Nothing here may reach the
/// one it runs on.
private struct ImaginedInstant: InstantHandling {
  let mac: ImaginedMac
  /// Nil when the exam is about the model alone.
  let grammar: (any InstantHandling)?

  func parse(_ text: String) -> InstantParse? { grammar?.parse(text) }
  func guess(_ text: String) -> DirectMove? { grammar?.guess(text) }
  func execute(_ command: InstantCommand) async throws {
    func volume(_ change: VolumeChange) async throws { try await mac.tell(.changeVolume(change)) }
    switch command {
    case .setVolume(let percent): try await volume(.to(percent))
    case .changeVolume(let points): try await volume(.by(points))
    case .volumeUp: try await volume(.by(10))
    case .volumeDown: try await volume(.by(-10))
    case .mute: try await volume(.muted(true))
    case .unmute: try await volume(.muted(false))
    case .media(let song): try await mac.tell(.media(song))
    case .playPause: try await mac.tell(.media(.playPause))
    case .direct(let move): _ = try await mac.run(move)
    case .openApp(let app): try await mac.tell(.openApp(name: app.name))
    case .quitApp(let app): try await mac.tell(.quitApps(QuitRequest(names: [app.name])))
    default:
      guard let chord = command.shortcutChord else { return }
      _ = try await mac.perform(.key(chord: chord, count: 1), speed: .fast)
    }
  }
}

/// What was behind the tabs of an app stays from one task to the next, but not the tasks themselves: the same one comes twice here.
private struct OnlyPlaces: TaskRemembering {
  let memory: any TaskRemembering
  func keep(_ task: PastTask) async {}
  func recall(_ words: String, before: String?, limit: Int) async -> [PastTask] { [] }
  func all() async -> [PastTask] { [] }
  func forget(_ tasks: Set<UUID>?) async {}
  func warmUp() async {}
  func keep(_ names: [String], behind door: String, in app: String) async {
    await memory.keep(names, behind: door, in: app)
  }
  func places(in app: String, about words: String) async -> [AppPlaces.Door] {
    await memory.places(in: app, about: words)
  }
}

@MainActor
public enum ImaginedRun {
  /// Settings that are only for this run. The user's own stay as they are.
  public nonisolated static func store(_ settings: WingsuitSettings) -> any SettingsStoring {
    InMemorySettingsStore(settings)
  }

  /// Does one task after the other, as long as the other side has any. Approval cards are always declined.
  public static func run(
    at base: URL, provider: any ModelProvider, settings: WingsuitSettings,
    memory: (any TaskRemembering)? = nil,
    instant: ((AgentDependencies) -> any InstantHandling)? = nil,
    listen: (
      (URL, any SettingsStoring, any InstantHandling) async -> (
        voice: any VoiceControlling, began: @Sendable () -> MonotonicTime?
      )
    )? = nil,
    speculation: ((any AppCataloging) -> any SpeculativeStarting)? = nil,
    ask: ((AgentDependencies, String, String) async throws -> String)? = nil,
    tools: (AgentDependencies, any FileSearching) -> [any AgentTool]
  ) async {
    while let next = try? await ImaginedMac(at: base).ask("next") as ImaginedMac.Next,
      let request = next.request
    {
      if let question = next.question, let ask {
        let parts = AgentDependencies.mock(provider: provider, settings: settings)
        let start = MonotonicTime.now()
        let said = (try? await ask(parts, question, request)) ?? ""
        let _: ImaginedMac.Answer? = try? await ImaginedMac(at: base).ask(
          "answered",
          [
            "said": said,
            "seconds": String(
              format: "%.2f", MonotonicTime.now().milliseconds(since: start) / 1000),
            "dollars": String(format: "%.6f", await parts.usage.snapshot().sessionUSD),
          ])
        continue
      }
      // A new one for each task, so nothing said before is in the request.
      let mac = ImaginedMac(at: base)
      var parts = AgentDependencies.mock(provider: provider, settings: settings)
      (parts.accessibility, parts.accessibilityActions, parts.actuator) = (mac, mac, mac)
      (parts.compactor, parts.safety) = (ElementListCompactor(), SafetyRules())
      (parts.frames, parts.encoder) = (mac.frames, FrameEncoder())
      parts.screenshots = MockScreenshotPrefetcher(source: mac.frames, encoder: FrameEncoder())
      await mac.show()
      parts.reviews = MockReviewer(.cancel)
      if let memory { parts.past = OnlyPlaces(memory: memory) }
      let apps = MockAppCatalog(
        [
          "Safari", "Mail", "Notes", "Messages", "WhatsApp", "Calendar", "Music", "Spotify",
          "Finder",
          "System Settings", "Reminders", "Photos", "Google Chrome", "Calculator",
        ] + (next.apps ?? []))
      parts.apps = ImaginedApps(known: apps, mac: mac)
      parts.pointer = mac
      (parts.moves, parts.coding) = (mac, ImaginedCoding(mac: mac))
      parts.instant = ImaginedInstant(mac: mac, grammar: instant?(parts))
      parts.tools = tools(parts, ImaginedFiles(mac: mac))
      var heard: (voice: any VoiceControlling, began: @Sendable () -> MonotonicTime?)?
      if let sound = next.sound, let listen {
        heard = await listen(URL(filePath: sound), parts.settings, parts.instant)
        if let heard { parts.voice = heard.voice }
        if let speculation { parts.speculation = speculation(parts.apps) }
      }
      let engine = AgentEngine(dependencies: parts)
      let (said, steps, turns, cards) = (
        Locked(""), Locked<[String]>([]), Locked(0), Locked<[String]>([])
      )
      let (began, asked) = (Locked<MonotonicTime?>(nil), Locked(false))
      let stopped = Locked<MonotonicTime?>(nil)
      let isLoud = ProcessInfo.processInfo.environment["IMAGINED_LOUD"] == "1"
      let opened = MonotonicTime.now()
      let log = Task.detached { [events = parts.events.subscribe()] in
        for await event in events {
          if isLoud {
            let at = String(format: "%.2f", MonotonicTime.now().milliseconds(since: opened) / 1000)
            print(at, "\(event)".prefix(420))
          }
          switch event {
          case .actionStarted: began.update { $0 = $0 ?? .now() }
          case .actionFinished(_, let action):
            steps.update {
              $0.append(
                "\(action.summary) \(action.outcome == .succeeded ? "" : "(\(action.outcome.rawValue): \(action.detail ?? ""))")"
              )
            }
          case .taskChanged(let task):
            if case .stopped = task.state { stopped.update { $0 = $0 ?? .now() } }
          case .turnFinished: turns.update { $0 += 1 }
          case .reply(_, let reply): said.value = reply.text
          case .question(_, let text): (said.value, asked.value) = (text, true)
          case .problem(_, let text): said.value = text
          case .reviewOpened(let session): cards.update { $0.append(session.request.summary) }
          default: break
          }
        }
      }
      await engine.prepare()
      var start = MonotonicTime.now()
      if let heard {
        try? await heard.voice.startListening()
        // Until it has been said, and a moment for what comes of it.
        while heard.began() == nil { try? await Task.sleep(for: .milliseconds(5)) }
        // Counted from the end of the last word.
        start = (heard.began() ?? start) + .seconds(next.spokenEnd ?? 0)
        try? await Task.sleep(for: max(.zero, start - .now()) + .milliseconds(1600))
      } else {
        await engine.submit(TaskRequest(text: request, origin: .voice))
      }
      let limit = ContinuousClock.now + .seconds(heard == nil ? 60 : 25)
      while ContinuousClock.now < limit {
        try? await Task.sleep(for: .milliseconds(30))
        let tasks = await engine.tasks()
        let isBusy = tasks.contains { task in
          if case .paused(.waitingForAnswer) = task.state { return false }
          return !task.state.isTerminal
        }
        if !isBusy, heard == nil || !tasks.isEmpty { break }
      }
      for more in next.then ?? [] {
        await engine.submit(TaskRequest(text: more, origin: .voice))
        let limit = ContinuousClock.now + .seconds(45)
        while ContinuousClock.now < limit {
          try? await Task.sleep(for: .milliseconds(30))
          let isBusy = await engine.tasks().contains { task in
            if case .paused(.waitingForAnswer) = task.state { return false }
            return !task.state.isTerminal
          }
          if !isBusy { break }
        }
      }
      await heard?.voice.stopListening()
      let seconds = MonotonicTime.now().milliseconds(since: start) / 1000
      // The last words may still be on their way.
      try? await Task.sleep(for: .milliseconds(80))
      await engine.stop(nil, cause: .quit)
      log.cancel()
      let _: ImaginedMac.Answer? = try? await mac.ask(
        "done",
        [
          "said": said.value, "steps": steps.value.joined(separator: " > "),
          "turns": "\(turns.value)", "seconds": String(format: "%.1f", seconds),
          "cards": cards.value.joined(separator: " | "),
          "opened": apps.opened.value.joined(separator: "\n"),
          "first": began.value.map {
            String(format: "%.2f", $0.milliseconds(since: start) / 1000)
          } ?? "",
          "asked": asked.value ? "yes" : "",
          "stopped": stopped.value.map {
            String(format: "%.2f", $0.milliseconds(since: start) / 1000)
          } ?? "",
          "dollars": String(format: "%.5f", await parts.usage.snapshot().sessionUSD),
        ])
    }
  }
}
