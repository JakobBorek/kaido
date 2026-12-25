import AppKit
import OverlayA
import SetupUI
import ShellUI
import SwiftUI
import WingsuitCore

// The set for the launch film: Kaido's real bar, pointer, marker and settings on a made-up desktop, recorded.
//   wingsuit-filmset --out DIR [--take dinner] [--still]
// It covers the screen while it runs. Only its own windows are recorded.

@MainActor
final class FilmSet: GalleryStage {
  let screen = NSScreen.main!
  let region: ScreenRect
  let display: DisplayInfo
  private let backdrop: NSWindow
  private var windows: [NSWindow] = []
  private(set) var state = ShellState()
  private(set) var bar: BarPanelController!
  private(set) var overlay = InkOverlay()
  private var voice: Task<Void, Never>?
  private var utterance = 0
  private let level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)

  init(app: String) {
    let height = screen.frame.height
    region = ScreenRect(appKitRect: screen.frame, mainDisplayHeight: height)
    display = DisplayInfo(
      id: screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! UInt32, index: 0,
      name: "Set", frame: region,
      visibleFrame: ScreenRect(appKitRect: screen.visibleFrame, mainDisplayHeight: height),
      scale: screen.backingScaleFactor, isMain: true)
    backdrop = NSWindow(
      contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
    backdrop.level = .floating
    backdrop.isReleasedWhenClosed = false
    // Also in front of an app that fills the screen.
    backdrop.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    backdrop.contentView = NSHostingView(rootView: Desktop(app: app))
    backdrop.setFrame(screen.frame, display: true)
    backdrop.orderFrontRegardless()
    bar = BarPanelController(state: state, actions: ShellActions())
    bar.prepare()
    overlay.configure(displays: [display])
  }

  func close() {
    voice?.cancel()
    bar.hide()
    overlay.tearDown()
    windows.forEach { $0.orderOut(nil) }
    backdrop.orderOut(nil)
  }

  // MARK: GalleryStage

  func show<Content: View>(_ view: Content, at origin: CGPoint?) {}
  func add(_ window: NSWindow) {
    window.level = level
    let size = window.frame.size
    window.setFrameOrigin(
      NSPoint(x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2 - 40))
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    drawLights(on: window)
    window.orderFrontRegardless()
    windows.append(window)
  }

  // MARK: Props

  /// `rect` counts from the top left.
  @discardableResult
  func put<Content: View>(
    _ view: Content, _ rect: CGRect, isOpen: Bool = true, isDark: Bool = false
  ) -> SetWindow {
    let window = SetWindow.make(
      view,
      NSRect(
        x: rect.minX, y: screen.frame.height - rect.maxY, width: rect.width, height: rect.height))
    window.level = level
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    if isDark { window.appearance = NSAppearance(named: .darkAqua) }
    if !isOpen { window.alphaValue = 0 }
    window.orderFrontRegardless()
    windows.append(window)
    return window
  }

  func open(_ window: NSWindow) async {
    let end = window.frame
    window.setFrame(end.insetBy(dx: 26, dy: 18).offsetBy(dx: 0, dy: -16), display: true)
    await NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.34
      context.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
      window.animator().alphaValue = 1
      window.animator().setFrame(end, display: true)
    }
  }

  func send(_ window: NSWindow) async {
    await NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.42
      context.timingFunction = CAMediaTimingFunction(controlPoints: 0.5, 0, 0.9, 0.4)
      window.animator().alphaValue = 0
      window.animator().setFrameOrigin(NSPoint(x: window.frame.minX, y: window.frame.minY + 260))
    }
    window.orderOut(nil)
  }

  /// All at once, the way windows close.
  func vanish(_ windows: [NSWindow]) async {
    await NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.26
      context.timingFunction = CAMediaTimingFunction(name: .easeIn)
      for window in windows {
        window.animator().alphaValue = 0
        window.animator().setFrame(window.frame.insetBy(dx: 40, dy: 28), display: true)
      }
    }
    windows.forEach { $0.orderOut(nil) }
  }

  // MARK: Kaido

  func listen() {
    bar.show()
    state.isListening = true
    voice = Task {
      var step = 0.0
      while !Task.isCancelled {
        step += 1
        state.micLevel = Float(
          isSpeaking ? 0.35 + 0.55 * abs(sin(step / 2.3) * cos(step / 5.1)) : 0.06)
        state.micPitch = Float(0.45 + 0.25 * sin(step / 7))
        try? await Task.sleep(for: .milliseconds(50))
      }
    }
  }
  private var isSpeaking = false
  func speak(_ isSpeaking: Bool) { self.isSpeaking = isSpeaking }

  /// It stopped for what's being said.
  func hold() {
    guard var next = task else { return }
    next.state = .paused(.listening)
    task = next
    state.tasks = [next]
  }

  /// Word by word, as recognition hands it over.
  func hear(_ sentence: String, pace: Int = 230) async {
    utterance += 1
    isSpeaking = true
    let words = sentence.split(separator: " ").map(String.init)
    for count in 1...words.count {
      let stable = words[..<count].joined(separator: " ")
      for _ in 0..<2 {
        state.apply(.voice(.transcript(.init(utterance: utterance, stableText: stable))))
      }
      await pause(pace)
    }
    isSpeaking = false
    await pause(260)
    state.apply(
      .voice(.transcript(.init(utterance: utterance, stableText: sentence, isFinal: true))))
    state.transcript = nil
    state.said = sentence
  }

  private var task: TaskSnapshot?
  func work(_ status: String) {
    var next =
      task
      ?? TaskSnapshot(
        title: "Task", request: "", state: .acting, statusLine: status, step: 0)
    next.state = .acting
    next.statusLine = status
    task = next
    state.tasks = [next]
    state.focusedTaskID = next.id
  }

  func say(_ text: String) {
    guard var last = task else { return }
    last.state = .finished(summary: text)
    state.tasks = [last]
    state.apply(.reply(last.id, Reply(text: text, isFinal: true)))
    task = nil
  }

  func point(_ x: Double, _ y: Double) -> ScreenPoint { ScreenPoint(x: x, y: y) }

  func glide(_ x: Double, _ y: Double, _ milliseconds: Int = 520) async {
    overlay.setMode(.acting)
    await overlay.glide(to: point(x, y), over: .milliseconds(milliseconds))
  }
  func click(_ x: Double, _ y: Double) async {
    await glide(x, y)
    overlay.showClick(.left, count: 1)
    await pause(120)
  }

  func mark(
    _ id: String, _ kind: AnnotationKind, _ geometry: Annotation.Geometry, _ text: String? = nil,
    _ color: AnnotationColor = .markerRed
  ) -> Annotation {
    Annotation(
      id: AnnotationID(rawValue: id), kind: kind, geometry: geometry, text: text, color: color,
      displayID: display.id)
  }

  func pause(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }
}

@MainActor
enum Take: String, CaseIterable {
  case launch, dinner, close, export, maths, ship, rocket, shortcut

  var app: String {
    switch self {
    case .launch: "Messages"
    case .dinner: "Mail"
    case .export: "Films"
    case .maths: "Preview"
    case .shortcut: "Kaido"
    default: "Finder"
    }
  }

  func prepare(_ set: FilmSet) async -> Any? {
    switch self {
    case .launch:
      let talk = Talk()
      let window = set.put(
        Chat(talk: talk), CGRect(x: 336, y: 300, width: 840, height: 430), isOpen: false)
      return (talk, window)
    case .dinner:
      let letter = Letter()
      let window = set.put(
        Compose(letter: letter), CGRect(x: 326, y: 250, width: 860, height: 520), isOpen: false)
      return (letter, window)
    case .export:
      set.put(FilmEditor(), CGRect(x: 156, y: 150, width: 1200, height: 780), isDark: true)
    case .maths: set.put(Worksheet(), CGRect(x: 236, y: 190, width: 1040, height: 720))
    case .close:
      let letter = Letter()
      letter.text = "Hello Anna,\nthe photos from Lisbon are in the folder."
      return [
        set.put(FilmEditor(), CGRect(x: 70, y: 130, width: 1010, height: 690), isDark: true),
        set.put(Worksheet(), CGRect(x: 640, y: 250, width: 800, height: 640)),
        set.put(Compose(letter: letter), CGRect(x: 300, y: 380, width: 760, height: 460)),
      ]
    case .shortcut:
      await SetupUIGallery.scenes.first { $0.id == "settings-general" }?.present(set)
    default: break
    }
    return nil
  }

  /// The launch film in one go, with the times of its voice in seconds (film/src/film.json).
  private func launch(_ set: FilmSet, _ talk: Talk, _ window: SetWindow) async {
    let start = ContinuousClock.now
    func at(_ seconds: Double) async {
      try? await Task.sleep(until: start + .seconds(seconds), tolerance: .milliseconds(2))
    }
    func type(_ text: String, from: Double, to: Double) async {
      talk.isTyping = true
      for (index, character) in text.enumerated() {
        await at(from + (to - from) * Double(index) / Double(text.count))
        talk.text.append(character)
      }
    }
    set.listen()
    await at(0.25)
    set.speak(true)
    await at(1.5)
    set.work("Writing to Anna")
    await set.open(window)
    Task {
      await at(3.05)
      set.speak(false)
    }
    await type(
      "Dear Anna, I would like to express my sincere gratitude for the", from: 2.1, to: 4.05)
    // "No, no": it holds still and listens.
    set.hold()
    set.speak(true)
    await at(5.12)
    set.speak(false)
    set.work("Writing the way you do")
    while !talk.text.isEmpty {
      talk.text.removeLast(min(7, talk.text.count))
      await set.pause(14)
    }
    await type(
      "dinner was SO good!! next time I’m cooking, no arguing :)", from: 5.36, to: 6.66)
    talk.isTyping = false
    await at(6.75)
    set.speak(true)
    await at(7.5)
    set.work("Sending it")
    Task { await set.glide(1122, 678, 480) }
    await at(8.02)
    set.speak(false)
    set.overlay.showClick(.left, count: 1)
    (talk.sent, talk.text) = (talk.text, "")
    await at(8.55)
    set.speak(true)
    set.overlay.setMode(.hidden)
    await at(9.2)
    set.work("Looking for your agents")
    await set.vanish([window])
    let runs = [
      AgentRun("Checkout page", ["48 tests passed"], isDone: true),
      AgentRun("Dark mode", ["12 screens changed"], isDone: true),
      AgentRun("New login", ["Delete the old login?"], isDone: false),
    ]
    let windows = runs.enumerated().map { index, run in
      set.put(
        AgentWindow(run: run, number: index + 1),
        CGRect(x: 46 + Double(index) * 480, y: 330, width: 460, height: 360), isOpen: false,
        isDark: true)
    }
    for (index, one) in windows.enumerated() {
      Task {
        await at(9.45 + Double(index) * 0.13)
        await set.open(one)
      }
    }
    await at(10.2)
    set.speak(false)
    for index in 0..<3 {
      await at(10.35 + Double(index) * 0.62)
      set.work("Reading agent \(index + 1) of 3")
      Task { await set.glide(276 + Double(index) * 480, index == 2 ? 520 : 560, 420) }
      try? await Task.sleep(for: .milliseconds(380))
      runs[index].isSeen = true
    }
    await at(12.3)
    set.say("Two are done. One wants to delete the old login.")
    await at(14.25)
    set.speak(true)
    await at(15.2)
    set.state.reply = nil
    set.work("Answering agent 3")
    Task { await set.click(1392, 612) }
    await at(15.55)
    set.speak(false)
    runs[2].isTyping = true
    let answer = "yes, but keep a backup"
    for (index, character) in answer.enumerated() {
      await at(15.6 + 0.62 * Double(index) / Double(answer.count))
      runs[2].typed.append(character)
    }
    await at(16.4)
    runs[2].isTyping = false
    runs[2].lines.append("Backup saved")
    await at(16.62)
    runs[2].isDone = true
    await at(16.9)
    set.speak(true)
    await at(17.45)
    set.overlay.setMode(.hidden)
    set.work("Drawing a rocket")
    await set.vanish(windows)
    await at(17.85)
    let file = FilmOptions.pictures.appending(path: "rocket.svg")
    guard let svg = try? String(contentsOf: file, encoding: .utf8) else { return }
    var mark = set.mark(
      "rocket", .picture, .rect(ScreenRect(x: 673, y: 430, width: 166, height: 290.5)))
    mark.picture = svg
    set.overlay.add([mark])
    await at(18.15)
    set.speak(false)
    await at(18.95)
    set.speak(true)
    await at(19.4)
    set.work("Making it 3D")
    await at(19.78)
    // From here on it's a real one, in front of the screen.
    set.overlay.remove(["rocket"])
    set.speak(false)
    await at(20.75)
    set.speak(true)
    await at(21.45)
    set.work("Letting it fly")
    await at(21.85)
    set.speak(false)
    await at(24.7)
    set.say("Up it goes.")
    await at(27.0)
  }

  func play(_ set: FilmSet, _ props: Any?) async {
    if self == .launch, let (talk, window) = props as? (Talk, SetWindow) {
      return await launch(set, talk, window)
    }
    await set.pause(500)
    switch self {
    case .launch: break
    case .dinner:
      guard let (letter, window) = props as? (Letter, SetWindow) else { return }
      set.listen()
      await set.pause(650)
      await set.hear("Thank Anna for dinner")
      set.work("Thinking")
      await set.pause(620)
      set.work("Opening a new message")
      await set.pause(260)
      await set.open(window)
      await set.click(690, 610)
      set.work("Writing the way you do")
      letter.isTyping = true
      for character
        in "hey Anna!! dinner was SO good, thank you.\nnext time I’m cooking, no arguing :)"
      {
        letter.text.append(character)
        await set.pause(24)
      }
      letter.isTyping = false
      await set.pause(620)
      set.work("Clicking Send")
      await set.click(1146, 276)
      await set.send(window)
      set.say("Sent to Anna.")
      set.overlay.setMode(.idle)
      await set.pause(1900)
    case .export:
      set.listen()
      await set.pause(500)
      await set.hear("How do I export this?")
      set.work("Looking at the screen")
      await set.pause(700)
      set.overlay.add([
        set.mark("share", .circle, .rect(ScreenRect(x: 1304, y: 152, width: 50, height: 48)))
      ])
      await set.pause(650)
      set.overlay.add([
        set.mark("way", .arrow, .line(from: set.point(1212, 330), to: set.point(1312, 214))),
        set.mark("note", .note, .anchor(set.point(1090, 336)), "Click here, then Export"),
      ])
      set.say("Click Share at the top right, then Export.")
      await set.pause(2900)
    case .maths:
      set.listen()
      await set.pause(500)
      await set.hear("Solve the first one in pencil")
      set.work("Working it out")
      await set.pause(500)
      set.overlay.add([
        set.mark(
          "a", .pencil, .rect(ScreenRect(x: 568, y: 451, width: 420, height: 66)),
          "2/4 + 3/4 = 5/4 = 1 1/4", .graphite)
      ])
      await set.pause(2600)
      set.say("One and a quarter.")
      await set.pause(1500)
    case .ship:
      set.listen()
      await set.pause(500)
      await set.hear("Draw me a ship in a storm")
      set.work("Drawing")
      await set.pause(700)
      let folder = URL(filePath: CommandLine.arguments[0]).deletingLastPathComponent()
      _ = folder
      for (index, name) in ["ship-1", "ship-2"].enumerated() {
        guard
          let svg = try? String(
            contentsOf: FilmOptions.pictures.appending(path: "\(name).svg"), encoding: .utf8)
        else { continue }
        var mark = set.mark(
          name, .picture, .rect(ScreenRect(x: 306, y: 270, width: 900, height: 573)))
        mark.group = "ship"
        mark.picture = svg
        set.overlay.add([mark])
        await set.pause(index == 0 ? 1500 : 1700)
      }
      set.say("Your ship is on the way.")
      await set.pause(1700)
    case .close:
      guard let windows = props as? [SetWindow] else { return }
      set.listen()
      await set.pause(500)
      await set.hear("Close every app")
      set.work("Closing your apps")
      await set.vanish(windows)
      await set.pause(500)
      set.say("Closed all apps.")
      await set.pause(1500)
    case .rocket:
      set.listen()
      await set.pause(500)
      await set.hear("Draw a rocket and let it fly")
      set.work("Drawing")
      await set.pause(900)
      let file = FilmOptions.pictures.appending(path: "rocket.svg")
      guard let svg = try? String(contentsOf: file, encoding: .utf8) else { return }
      var mark = set.mark(
        "rocket", .picture, .rect(ScreenRect(x: 177, y: 500, width: 206, height: 360)))
      mark.picture = svg
      set.overlay.add([mark])
      await set.pause(1700)
      set.work("Letting it fly")
      set.overlay.fly(
        ["rocket"], around: set.point(280, 680),
        Flight(
          points: [
            set.point(280, 680), set.point(430, 420), set.point(760, 520), set.point(1120, 330),
            set.point(1660, -260),
          ], seconds: 3.1, front: .up))
      await set.pause(1500)
      set.say("Up it goes.")
      await set.pause(2200)
    case .shortcut:
      await set.pause(2500)
    }
  }
}

enum FilmOptions {
  static func value(_ name: String) -> String? {
    let all = CommandLine.arguments
    guard let index = all.firstIndex(of: name), index + 1 < all.count else { return nil }
    return all[index + 1]
  }
  static let out = URL(filePath: value("--out") ?? "build/film", directoryHint: .isDirectory)
  static let pictures = URL(
    filePath: value("--pictures") ?? "film/public", directoryHint: .isDirectory)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.appearance = NSAppearance(named: .aqua)
app.finishLaunching()
// It covers the screen, so it never stays longer than it should, even if the main thread hangs.
let patience = Double(FilmOptions.value("--at-most") ?? "") ?? 75
DispatchQueue.global().asyncAfter(deadline: .now() + patience) {
  print("error: it took longer than \(patience) s")
  exit(2)
}
Task { @MainActor in
  try? FileManager.default.createDirectory(at: FilmOptions.out, withIntermediateDirectories: true)
  let wanted = FilmOptions.value("--take").flatMap(Take.init).map { [$0] } ?? Take.allCases
  for take in wanted {
    let set = FilmSet(app: take.app)
    let props = await take.prepare(set)
    try? await Task.sleep(for: .milliseconds(700))
    let recorder = Recorder()
    do {
      try await recorder.start(
        FilmOptions.out.appending(path: "\(take.rawValue).mov"), on: set.screen)
      await take.play(set, props)
      await recorder.stop()
      print(take.rawValue)
    } catch { print("error: \(take.rawValue): \(error)") }
    set.close()
  }
  exit(0)
}
app.run()
