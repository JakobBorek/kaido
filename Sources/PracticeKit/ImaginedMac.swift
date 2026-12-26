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
final class ImaginedMac: AccessibilityReading, AccessibilityActing, Actuating {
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
  struct Next: Decodable { var request: String? }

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
    let frame = SyntheticFrame.make(
      sequence: picture.value.sequence + 1, pixelSize: PixelSize(width: 1512, height: 982)
    ) { context in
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
    picture.value = frame
    if let file = ProcessInfo.processInfo.environment["IMAGINED_PICTURE"] {
      try? FrameEncoder().encode(frame, options: .screenshot).data.write(to: URL(filePath: file))
    }
    if frames.configuration != nil { frames.push(frame) }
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
    let screen: Screen = try await ask("screen")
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
      windowTitle: screen.window, url: screen.url, elements: elements, focusedID: focus.value)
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
    tools: (AgentDependencies) -> [any AgentTool]
  ) async {
    while let request = (try? await ImaginedMac(at: base).ask("next") as ImaginedMac.Next)?.request
    {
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
      let apps = MockAppCatalog([
        "Safari", "Mail", "Notes", "Messages", "WhatsApp", "Calendar", "Music", "Spotify", "Finder",
        "System Settings", "Reminders", "Photos", "Google Chrome", "Calculator",
      ])
      parts.apps = apps
      parts.tools = tools(parts)
      let engine = AgentEngine(dependencies: parts)
      let (said, steps, turns, cards) = (
        Locked(""), Locked<[String]>([]), Locked(0), Locked<[String]>([])
      )
      let log = Task.detached { [events = parts.events.subscribe()] in
        for await event in events {
          switch event {
          case .actionFinished(_, let action):
            steps.update {
              $0.append(
                "\(action.summary) \(action.outcome == .succeeded ? "" : "(\(action.outcome.rawValue): \(action.detail ?? ""))")"
              )
            }
          case .turnFinished: turns.update { $0 += 1 }
          case .reply(_, let reply): said.value = reply.text
          case .question(_, let text): said.value = text
          case .problem(_, let text): said.value = text
          case .reviewOpened(let session): cards.update { $0.append(session.request.summary) }
          default: break
          }
        }
      }
      await engine.prepare()
      let start = MonotonicTime.now()
      await engine.submit(TaskRequest(text: request, origin: .voice))
      let limit = ContinuousClock.now + .seconds(60)
      while ContinuousClock.now < limit {
        try? await Task.sleep(for: .milliseconds(30))
        let isBusy = await engine.tasks().contains { task in
          if case .paused(.waitingForAnswer) = task.state { return false }
          return !task.state.isTerminal
        }
        if !isBusy { break }
      }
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
        ])
    }
  }
}
