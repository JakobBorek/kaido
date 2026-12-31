import AppKit
import IOKit.pwr_mgt
import WingsuitCore

/// Gets things done without looking for them: it tells macOS, an app, a menu or a website what's wanted. See `DirectMove`.
public final class Reach: DirectMoving {
  private let apps: any AppCataloging
  private let actuator: any Actuating
  private let controls: any AccessibilityActing
  private let reader: any AccessibilityReading
  private let hands = WindowHands()
  private let files: FileHands
  private let appointments: Appointments
  private let index = Shared<SettingsIndex?>(nil)
  /// What keeps the Mac awake, as long as it's wanted.
  private let vigil = Shared<IOPMAssertionID?>(nil)
  /// The commands of an app don't change much, and reading them all takes half a second.
  private let menus = Shared<[Int32: (paths: [[String]], at: MonotonicTime)]>([:])

  public init(
    apps: any AppCataloging, actuator: any Actuating, controls: any AccessibilityActing,
    reader: any AccessibilityReading, countdowns: any CountdownKeeping = NoCountdowns()
  ) {
    (self.apps, self.actuator, self.controls, self.reader) = (apps, actuator, controls, reader)
    (files, appointments) = (FileHands(), Appointments(countdowns: countdowns))
  }

  /// Reads the list of all settings, once, and the commands of the app in front.
  public func prepare() async {
    Texts.warmUp()
    _ = await settings()
    guard reader.isTrusted, let front = try? running(nil) else { return }
    _ = try? await commands(front.processIdentifier)
  }

  private func settings() async -> SettingsIndex {
    if let ready = index.value { return ready }
    let fresh = await Task.detached(priority: .utility) { SettingsIndex() }.value
    index.value = fresh
    return fresh
  }

  // MARK: Doing it

  public func run(_ move: DirectMove) async throws -> DirectMoveResult {
    switch move {
    case .change(let change, let value, let app): try await self.change(change, value, app)
    case .search(let words, let place): try await search(words, place)
    case .play(let words, let app): try await play(words, app)
    case .go(let name, let kind): try await go(name, kind)
    case .menu(let name, let app): try await menu(name, app)
    case .read(let request): try await read(request)
    case .files(let job): try await work(job)
    case .plan(let request): try await plan(request)
    case .look(let request): try await look(request)
    }
  }

  public func describe(_ move: DirectMove) async -> String? {
    switch move {
    case .files(let job) where job.deed == .trash:
      let (files, open) = (files, await openFolder())
      return await Task.detached { files.whatGoes(job, open: open) }.value
    case .plan(let request) where request.deed == .remove:
      return await appointments.name(of: request).map { "Remove \($0)." }
    default: return nil
    }
  }

  // MARK: Reading, files and the calendar

  /// Everything a file says, for trying it out.
  public static func words(of file: URL) async -> String? { await Texts.of(file) }

  /// Everything a window says, for trying it out.
  public static func page(of pid: Int32) -> (title: String?, address: String?, text: String?)? {
    let page = PageReader.front(pid)
    return (page.title, page.address, page.text)
  }

  private func read(_ request: ReadRequest) async throws -> DirectMoveResult {
    let (title, text): (String, String?)
    if let name = request.file, !name.isEmpty {
      let file = try await find(name)
      (title, text) = (file.lastPathComponent, await Texts.of(file))
    } else {
      guard let front = try running(nil) else {
        throw DirectMoveError.failed("There's nothing in front that could be read.")
      }
      let pid = front.processIdentifier
      // Browsers only say what's on a page once they've been asked for it.
      _ = try? await reader.snapshot(AXSnapshotOptions(maxElements: 30))
      var page = try await hands.run { PageReader.front(pid) }
      // The first time a page is asked for its words, it hasn't written them down yet.
      for _ in 0..<2 where page.file == nil && (page.text?.count ?? 0) < 200 {
        try await Task.sleep(for: .milliseconds(300))
        page = try await hands.run { PageReader.front(pid) }
      }
      if page.text == nil, let file = page.file, !Texts.isPrivate(file) {
        (title, text) = (file.lastPathComponent, await Texts.of(file))
      } else {
        (title, text) = (page.title ?? front.localizedName ?? "It", page.text)
      }
    }
    guard let text, !text.isEmpty else {
      throw DirectMoveError.failed("There are no words in it that can be read like this.")
    }
    let cut = Excerpt.of(text, about: request.about, part: request.part)
    return DirectMoveResult(
      "“\(title)”, \(text.count) letters." + (cut.note.map { " " + $0 } ?? ""), isOnlyAStep: true,
      data: cut.text)
  }

  /// A path, or a name as somebody would say it.
  private func find(_ name: String) async throws -> URL {
    let known = Folders.known(name)
    let file: URL
    if let known, name.hasPrefix("/") || name.hasPrefix("~") {
      file = known
    } else {
      let all = await Task.detached { Folders.files(name) }.value.filter { !FileHands.isFolder($0) }
      guard let best = all.first,
        Names.fit(name, best.deletingPathExtension().lastPathComponent) >= 0.5
          || best.lastPathComponent.lowercased() == name.lowercased()
      else { throw DirectMoveError.notFound(name, near: all.prefix(8).map(\.lastPathComponent)) }
      file = best
    }
    guard !FileHands.isFolder(file) || file.pathExtension == "rtfd" || !file.pathExtension.isEmpty
    else { throw DirectMoveError.failed("That's a folder. `files` with list shows what's in it.") }
    guard !Texts.isPrivate(file) else {
      throw DirectMoveError.failed("That file is private, so it isn't read.")
    }
    return file
  }

  /// The folder of the window in front, when that's Finder's.
  private func openFolder() async -> URL? {
    guard let front = NSWorkspace.shared.frontmostApplication,
      front.bundleIdentifier == "com.apple.finder"
    else { return nil }
    let pid = front.processIdentifier
    return try? await hands.run { PageReader.document(of: pid) }
  }

  private func work(_ job: FileJob) async throws -> DirectMoveResult {
    let (files, open) = (files, job.folder == nil ? await openFolder() : nil)
    let isGerman = Tongue.speaksGerman
    let report = try await Task.detached {
      try Tongue.$speaksGerman.withValue(isGerman) { try files.run(job, open: open) }
    }.value
    let rows = report.rows.map { row in
      [row.name, row.kind, row.size ?? "", row.date ?? ""].joined(separator: "\t")
    }
    let data = rows.isEmpty ? report.names : rows
    return DirectMoveResult(
      report.said, isOnlyAStep: job.deed == .list,
      data: data.isEmpty ? nil : data.joined(separator: "\n"))
  }

  private func plan(_ request: PlanRequest) async throws -> DirectMoveResult {
    let (said, rows, answer) = try await appointments.run(request)
    let lines = rows.map { row in
      ([row.id, row.kind, row.title, row.start.map { "from \($0)" }, row.end.map { "to \($0)" }]
        + [row.place.map { "at \($0)" }, row.list.map { "in \($0)" }, row.notes])
        .compactMap(\.self).joined(separator: " | ")
    }
    return DirectMoveResult(
      said, isOnlyAStep: request.deed == .show,
      data: lines.isEmpty ? nil : lines.joined(separator: "\n"), answer: answer)
  }

  // MARK: The Mac itself

  private func change(_ change: MacChange, _ value: String?, _ app: String?) async throws
    -> DirectMoveResult
  {
    let name = change.name
    do {
      switch change {
      case .darkMode where value == "auto":
        try Switches.setAppearanceAutomatic()
        return DirectMoveResult(
          say("Light by day and dark by night.", "Tagsüber hell und nachts dunkel."))
      case .darkMode, .nightShift, .trueTone, .wifi, .bluetooth, .hideDock, .dockMagnification,
        .stageManager:
        let isOn = value == "toggle" ? !(Switches.isOn(change) ?? false) : value == "on"
        let state = try Switches.set(change, on: isOn)
        guard state == isOn else {
          throw DirectMoveError.failed("macOS didn't switch \(name) \(isOn ? "on" : "off").")
        }
        return DirectMoveResult(Self.said(change, isOn))
      case .brightness, .keyboardLight, .dockSize: return try setLevel(change, value ?? "")
      case .dockPosition:
        try Switches.setDockPosition(value ?? "bottom")
        return DirectMoveResult(
          say(
            "The Dock is \(value == "bottom" ? "at the bottom" : "on the \(value ?? "")") now.",
            "Das Dock ist jetzt \(value == "left" ? "links" : value == "right" ? "rechts" : "unten")."
          ))
      case .soundOutput, .soundInput:
        let isInput = change == .soundInput
        let devices = SoundDevices.all(isInput: isInput)
        guard let device = SoundDevices.match(value ?? "", among: devices) else {
          throw DirectMoveError.notFound(value ?? "", near: devices.map(\.name))
        }
        guard SoundDevices.choose(device, isInput: isInput) else {
          throw DirectMoveError.failed("macOS didn't switch to \(device.name).")
        }
        return DirectMoveResult(
          isInput
            ? say("Listening through \(device.name).", "Ich höre jetzt über \(device.name).")
            : say(
              "Sound comes from \(device.name) now.", "Der Ton kommt jetzt aus \(device.name)."))
      case .stayAwake: return stayAwake(value ?? "on")
      case .lockScreen:
        try Switches.lockScreen()
        return DirectMoveResult(say("Locked.", "Gesperrt."))
      case .displayOff:
        try Self.start("/usr/bin/pmset", ["displaysleepnow"])
        return DirectMoveResult(say("The display is off.", "Der Bildschirm ist aus."))
      case .sleep:
        try Self.start("/usr/bin/pmset", ["sleepnow"])
        return DirectMoveResult(say("Good night.", "Gute Nacht."))
      case .screenSaver:
        let saver = URL(filePath: "/System/Library/CoreServices/ScreenSaverEngine.app")
        _ = try await NSWorkspace.shared.openApplication(
          at: saver, configuration: NSWorkspace.OpenConfiguration())
        return DirectMoveResult(say("The screen saver is on.", "Der Bildschirmschoner läuft."))
      case .missionControl:
        return try dock(
          "com.apple.expose.awake", say("All windows are on the screen.", "Hier sind alle Fenster.")
        )
      case .showDesktop:
        return try dock(
          "com.apple.showdesktop.awake", say("Here's the desktop.", "Hier ist der Schreibtisch."))
      case .appWindows:
        return try dock(
          "com.apple.expose.front.awake",
          say("All windows of this app.", "Alle Fenster dieser App."))
      case .window: return try await place(WindowPlace(written: value ?? "") ?? .full, app)
      case .hideApp:
        guard let target = try running(app) else {
          throw DirectMoveError.failed("There's no app in front.")
        }
        target.hide()
        return DirectMoveResult(
          say(
            "\(target.localizedName ?? "The app") is hidden.",
            "\(target.localizedName ?? "Die App") ist ausgeblendet."))
      case .hideOthers:
        for other in NSWorkspace.shared.runningApplications
        where other.activationPolicy == .regular && !other.isActive
          && other.processIdentifier != getpid()
        {
          other.hide()
        }
        return DirectMoveResult(say("Everything else is hidden.", "Alles andere ist ausgeblendet."))
      case .screenshot: return try await screenshot(value ?? "screen")
      case .eject: return try await eject()
      case .emptyTrash:
        return try await menu(
          "Finder > "
            + (["Papierkorb entleeren…", "Empty Trash…"].first { title in
              Locale.preferredLanguages.first?.hasPrefix("de") == title.hasPrefix("P")
            } ?? "Empty Trash…"), "com.apple.finder")
      case .newFolder: return try newFolder(value ?? "")
      case .copyText:
        let text = value ?? ""
        await MainActor.run {
          NSPasteboard.general.clearContents()
          NSPasteboard.general.setString(text, forType: .string)
        }
        return DirectMoveResult(say("Copied.", "Kopiert."))
      case .shortcut: return try await shortcut(value ?? "")
      }
    } catch is Switches.Missing {
      throw DirectMoveError.failed("This Mac doesn't let \(name) be changed like this.")
    }
  }

  private static func said(_ change: MacChange, _ isOn: Bool) -> String {
    let (state, now) = (isOn ? "on" : "off", isOn ? "an" : "aus")
    return switch change {
    case .darkMode:
      isOn
        ? say("Dark mode is on.", "Der Dunkelmodus ist an.")
        : say("Light mode is on.", "Der helle Modus ist an.")
    case .nightShift: say("Night Shift is \(state).", "Night Shift ist \(now).")
    case .trueTone: say("True Tone is \(state).", "True Tone ist \(now).")
    case .wifi: say("Wi-Fi is \(state).", "WLAN ist \(now).")
    case .bluetooth: say("Bluetooth is \(state).", "Bluetooth ist \(now).")
    case .hideDock:
      isOn
        ? say("The Dock hides by itself.", "Das Dock blendet sich aus.")
        : say("The Dock stays.", "Das Dock bleibt stehen.")
    case .dockMagnification:
      say("The Dock's magnification is \(state).", "Die Vergrößerung im Dock ist \(now).")
    case .stageManager: say("Stage Manager is \(state).", "Stage Manager ist \(now).")
    default: say("Done.", "Fertig.")
    }
  }

  private func setLevel(_ change: MacChange, _ value: String) throws -> DirectMoveResult {
    let now = Switches.level(of: change)
    let level: Float
    switch value {
    case "up": level = (now ?? 0.5) + 0.15
    case "down": level = (now ?? 0.5) - 0.15
    default:
      guard let percent = Float(value) else { throw Switches.Missing() }
      level = value.hasPrefix("+") || percent < 0 ? (now ?? 0.5) + percent / 100 : percent / 100
    }
    try Switches.set(change, to: level)
    let percent = Int((min(1, max(0, level)) * 100).rounded())
    let what =
      change == .brightness
      ? (english: "Brightness", german: "Die Helligkeit")
      : change == .keyboardLight
        ? (english: "The keyboard light", german: "Das Tastaturlicht")
        : (english: "The Dock's size", german: "Die Größe des Docks")
    return DirectMoveResult(
      say("\(what.english) is at \(percent) %.", "\(what.german) steht auf \(percent) %."))
  }

  private func stayAwake(_ value: String) -> DirectMoveResult {
    if let old = vigil.value { IOPMAssertionRelease(old) }
    vigil.value = nil
    guard value != "off" else {
      return DirectMoveResult(say("The Mac may sleep again.", "Der Mac darf wieder einschlafen."))
    }
    let minutes = Double(value.prefix { $0.isNumber || $0 == "." })
    var id: IOPMAssertionID = 0
    let isHeld = IOPMAssertionCreateWithDescription(
      kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
      "Kept awake on request" as CFString,
      nil, nil, nil, (minutes ?? 0) * 60, kIOPMAssertionTimeoutActionRelease as CFString, &id)
    guard isHeld == kIOReturnSuccess else { return DirectMoveResult("macOS didn't allow that.") }
    vigil.value = id
    return DirectMoveResult(
      minutes.map {
        say(
          "The Mac stays awake for \(Int($0)) minutes.", "Der Mac bleibt \(Int($0)) Minuten wach.")
      }
        ?? say(
          "The Mac stays awake until you say otherwise.",
          "Der Mac bleibt wach, bis du etwas anderes sagst."))
  }

  private func dock(_ message: String, _ said: String) throws -> DirectMoveResult {
    try Switches.tellDock(message)
    return DirectMoveResult(said, isOnlyAStep: true)
  }

  private func screenshot(_ what: String) async throws -> DirectMoveResult {
    // The numbers macOS has for its own screenshot keys, which the user may have changed.
    switch what {
    case "clipboard":
      try await press(Desktops.chord(29) ?? "ctrl+shift+super+3")
      return DirectMoveResult(say("The screenshot is copied.", "Das Bildschirmfoto ist kopiert."))
    case "area":
      try await press(Desktops.chord(30) ?? "shift+super+4")
      return DirectMoveResult(
        say("Drag over the part you want.", "Zieh über den Teil, den du willst."))
    case "window":
      guard let front = NSWorkspace.shared.frontmostApplication,
        let window = Desktops.windows(isApp: { $0 == front.processIdentifier }).first(
          where: \.isOnScreen)
      else { throw DirectMoveError.failed("There's no window in front.") }
      let folder =
        UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location").map {
          URL(filePath: ($0 as NSString).expandingTildeInPath)
        } ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Desktop")
      let time = Date().formatted(
        .verbatim(
          "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) at \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
          timeZone: .current, calendar: Calendar(identifier: .gregorian)))
      try Self.start(
        "/usr/sbin/screencapture",
        ["-l\(window.id)", folder.appending(path: "Screenshot \(time).png").path])
      return DirectMoveResult(
        say(
          "Took a screenshot of \(front.localizedName ?? "the window").",
          "Bildschirmfoto von \(front.localizedName ?? "dem Fenster") gemacht."))
    default:
      try await press(Desktops.chord(28) ?? "shift+super+3")
      return DirectMoveResult(say("Took a screenshot.", "Bildschirmfoto gemacht."))
    }
  }

  private func eject() async throws -> DirectMoveResult {
    let keys: [URLResourceKey] = [
      .volumeIsEjectableKey, .volumeIsRemovableKey, .volumeLocalizedNameKey,
    ]
    let volumes =
      FileManager.default.mountedVolumeURLs(
        includingResourceValuesForKeys: keys, options: .skipHiddenVolumes) ?? []
    var names: [String] = []
    for volume in volumes {
      let values = try? volume.resourceValues(forKeys: Set(keys))
      guard values?.volumeIsEjectable == true || values?.volumeIsRemovable == true else { continue }
      do { try NSWorkspace.shared.unmountAndEjectDevice(at: volume) } catch {
        throw DirectMoveError.failed("\(values?.volumeLocalizedName ?? "A disk") is still in use.")
      }
      names.append(values?.volumeLocalizedName ?? volume.lastPathComponent)
    }
    guard !names.isEmpty else { throw DirectMoveError.failed("There's no disk to eject.") }
    return DirectMoveResult(
      say(
        "Ejected \(names.joined(separator: ", ")).",
        "\(names.joined(separator: ", ")) ausgeworfen."))
  }

  private func newFolder(_ name: String) throws -> DirectMoveResult {
    let isPath = name.contains("/")
    let folder =
      isPath
      ? URL(filePath: (name as NSString).expandingTildeInPath)
      : FileManager.default.homeDirectoryForCurrentUser.appending(path: "Desktop").appending(
        path: name)
    guard !FileManager.default.fileExists(atPath: folder.path) else {
      throw DirectMoveError.failed(
        "There's already something called \(folder.lastPathComponent) there.")
    }
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: isPath)
    } catch { throw DirectMoveError.failed("The folder couldn't be made there.") }
    return DirectMoveResult(
      say(
        "Made the folder “\(folder.lastPathComponent)”\(isPath ? "" : " on your desktop").",
        "Ordner „\(folder.lastPathComponent)“\(isPath ? "" : " auf dem Schreibtisch") angelegt."))
  }

  private func shortcut(_ name: String) async throws -> DirectMoveResult {
    let list = try await Self.output("/usr/bin/shortcuts", ["list"])
    let names = list.split(separator: "\n").map(String.init)
    guard let match = Names.best(name, among: names, name: { $0 }) else {
      throw DirectMoveError.notFound(name, near: Names.near(name, among: names))
    }
    try Self.start("/usr/bin/shortcuts", ["run", match])
    return DirectMoveResult(say("Running “\(match)”.", "„\(match)“ läuft."))
  }

  private static func start(_ program: String, _ arguments: [String]) throws {
    let process = Process()
    process.executableURL = URL(filePath: program)
    process.arguments = arguments
    (process.standardOutput, process.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
    do { try process.run() } catch { throw DirectMoveError.failed("macOS didn't start it.") }
  }

  private static func output(_ program: String, _ arguments: [String]) async throws -> String {
    try await Task.detached {
      let process = Process()
      let pipe = Pipe()
      process.executableURL = URL(filePath: program)
      process.arguments = arguments
      (process.standardOutput, process.standardError) = (pipe, FileHandle.nullDevice)
      do { try process.run() } catch { throw DirectMoveError.failed("macOS didn't start it.") }
      let data = pipe.fileHandleForReading.readDataToEndOfFile()
      process.waitUntilExit()
      return String(decoding: data, as: UTF8.self)
    }.value
  }

  // MARK: Windows and desktops

  /// The app that's meant: by name, or the one in front. Never this one.
  private func running(_ name: String?) throws -> NSRunningApplication? {
    guard let name, !name.isEmpty else {
      let front = NSWorkspace.shared.frontmostApplication
      return front?.processIdentifier == getpid() ? nil : front
    }
    let all = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
    let known = apps.resolve(name)
    guard
      let app = all.first(where: {
        known?.bundleID != nil && $0.bundleIdentifier == known?.bundleID
      })
        ?? Names.best(name, among: all, name: { $0.localizedName ?? "" })
    else { throw DirectMoveError.failed("\(name) isn't open.") }
    return app
  }

  private func place(_ place: WindowPlace, _ name: String?) async throws -> DirectMoveResult {
    guard let app = try running(name) else {
      throw DirectMoveError.failed("There's no window in front.")
    }
    if name != nil, !app.isActive { app.activate() }
    try await hands.put(place, pid: app.processIdentifier, rooms: await WindowHands.rooms())
    let title = app.localizedName ?? say("The window", "Das Fenster")
    let sides = [
      "left": "links", "right": "rechts", "top": "oben", "bottom": "unten",
      "top left": "oben links", "top right": "oben rechts", "bottom left": "unten links",
      "bottom right": "unten rechts", "left third": "im linken Drittel",
      "middle third": "im mittleren Drittel", "right third": "im rechten Drittel",
    ]
    let side = place.rawValue.replacing("_", with: " ")
    let words =
      switch place {
      case .minimize: say("\(title) is minimized.", "\(title) ist im Dock.")
      case .restore: say("\(title) is back.", "\(title) ist wieder da.")
      case .close: say("Closed it.", "Geschlossen.")
      case .fullscreen: say("Switched full screen.", "Vollbild umgeschaltet.")
      case .full: say("\(title) fills the screen.", "\(title) füllt den Bildschirm.")
      case .center: say("\(title) is in the middle.", "\(title) ist in der Mitte.")
      case .nextDisplay:
        say("\(title) is on the other display.", "\(title) ist auf dem anderen Bildschirm.")
      default: say("\(title) is on the \(side).", "\(title) ist \(sides[side] ?? side).")
      }
    return DirectMoveResult(words)
  }

  public func elsewhere() async -> Elsewhere {
    let screens = Desktops.screens()
    return Elsewhere(
      desktops: screens.flatMap(\.spaces).count { $0.number != nil },
      current: screens.first.flatMap { screen in
        screen.spaces.first { $0.id == screen.current }?.number
      },
      windows: open().filter { !$0.isInThePicture }.map(\.place))
  }

  public func app(for move: DirectMove) -> String? {
    guard case .play(_, let app) = move else { return nil }
    // "Play … on YouTube" is a page.
    if let app, SongStarter.Player.named(app) == nil { return nil }
    return (SongStarter.Player.named(app) ?? SongStarter.Player.usual)?.rawValue
  }

  public var websites: [String] { Sites.names }

  // For looking at windows, which has a file of its own.
  var isTrustedToRead: Bool { reader.isTrusted }
  func snapshot(_ options: AXSnapshotOptions) async throws -> AXSnapshot {
    try await reader.snapshot(options)
  }
  func appID(of name: String) -> String? {
    apps.resolve(name).flatMap { $0.confidence >= 0.85 ? $0.bundleID : nil }
  }

  /// "3", "left", "next": which way and how far.
  private func goToDesktop(_ words: String) async throws -> DirectMoveResult {
    let screens = Desktops.screens()
    guard let screen = screens.first(where: { $0.spaces.count > 1 }) ?? screens.first,
      let here = screen.place
    else { throw DirectMoveError.failed("macOS doesn't say which desktops there are.") }
    let all = screen.spaces
    let target: Int
    switch DesktopWish(words) {
    case .left: target = here - 1
    case .right: target = here + 1
    case .number(let number):
      // The third desktop, or the third place in the row when there are fewer desktops and an app in full screen between them.
      target = all.firstIndex { $0.number == number } ?? number - 1
    case nil: throw DirectMoveError.notFound(words, near: [])
    }
    guard all.indices.contains(target) else {
      throw DirectMoveError.failed(
        all.count == 1
          ? "There's only one desktop."
          : "There are only \(all.count(where: { $0.number != nil })) desktops.")
    }
    try await slide(to: all[target].id, on: screen)
    return DirectMoveResult(
      all[target].number.map { say("Desktop \($0).", "Schreibtisch \($0).") }
        ?? say("Here it is.", "Hier ist es."), isOnlyAStep: true)
  }

  /// Uses the user's own keys for it, the quickest there are: straight to a desktop when that's switched on, else step by step.
  private func slide(to space: UInt64, on screen: Desktops.Screen) async throws {
    guard let here = screen.place, let there = screen.spaces.firstIndex(where: { $0.id == space }),
      here != there
    else { return }
    // macOS has keys that go straight there, but they're off until somebody switches them on. For this one press they are.
    if let number = screen.spaces[there].number, let shortcut = Desktops.Shortcut.desktop(number),
      let chord = Desktops.chord(shortcut)
    {
      let wasOn = Desktops.isEnabled(shortcut)
      if !wasOn { Desktops.setEnabled(shortcut, true) }
      defer { if !wasOn { Desktops.setEnabled(shortcut, false) } }
      try await press(chord)
      if await arrives(at: space, on: screen.name, within: .milliseconds(900)) { return }
    }
    let shortcut = there > here ? Desktops.Shortcut.right : Desktops.Shortcut.left
    let wasOn = Desktops.isEnabled(shortcut)
    if !wasOn { Desktops.setEnabled(shortcut, true) }
    defer { if !wasOn { Desktops.setEnabled(shortcut, false) } }
    let chord = Desktops.chord(shortcut) ?? (there > here ? "ctrl+Right" : "ctrl+Left")
    let steps = there > here ? Array((here + 1)...there) : Array((there..<here).reversed())
    for step in steps {
      try await press(chord)
      guard await arrives(at: screen.spaces[step].id, on: screen.name) else {
        throw DirectMoveError.failed("macOS didn't change the desktop.")
      }
    }
  }

  private func arrives(
    at space: UInt64, on screen: String, within time: Duration = .milliseconds(1600)
  ) async -> Bool {
    let end = ContinuousClock.now + time
    while ContinuousClock.now < end {
      if Desktops.screens().first(where: { $0.name == screen })?.current == space { return true }
      try? await Task.sleep(for: .milliseconds(15))
    }
    return false
  }

  private func press(_ chord: String) async throws {
    _ = try await actuator.perform(.key(chord: chord, count: 1), speed: .fast)
  }

  private func windows() -> [Desktops.Window] {
    let real = Set(
      NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        .map(\.processIdentifier))
    return Desktops.windows { real.contains($0) }
  }

  private func show(_ window: Desktops.Window) async throws -> DirectMoveResult {
    guard let app = NSRunningApplication(processIdentifier: window.pid) else {
      throw DirectMoveError.failed("\(window.app) isn't open any more.")
    }
    let screens = Desktops.screens()
    if !window.isOnScreen,
      let screen = screens.first(where: { screen in
        screen.spaces.contains { window.spaces.contains($0.id) }
      }),
      !window.spaces.contains(screen.current), let space = window.spaces.first
    {
      try await slide(to: space, on: screen)
    }
    app.unhide()
    app.activate()
    try await hands.raise(title: window.title, pid: window.pid)
    let end = ContinuousClock.now + .milliseconds(800)
    while !app.isActive, ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(15)) }
    return DirectMoveResult(
      window.title.isEmpty
        ? say("Here's \(window.app).", "Hier ist \(window.app).")
        : say("Here's “\(window.title)”.", "Hier ist „\(window.title)“."), isOnlyAStep: true)
  }

  // MARK: Going somewhere

  private func go(_ name: String, _ kind: PlaceKind?) async throws -> DirectMoveResult {
    let asks = { (one: PlaceKind) in kind == nil || kind == one }
    if asks(.desktop), DesktopWish(name) != nil { return try await goToDesktop(name) }
    if kind == nil, let site = Folders.website(name) {
      try await open(site, with: nil)
      return DirectMoveResult(
        say("Opened \(site.host() ?? name).", "\(site.host() ?? name) ist offen."),
        isOnlyAStep: true)
    }
    if kind == nil || kind == .folder || kind == .file, let folder = Folders.known(name) {
      return try await open(folder)
    }
    let settings = await settings()
    let isAboutSettings = SettingsIndex.subject(name) != Names.plain(name)
    if kind == .setting || kind == nil && isAboutSettings {
      if let entry = settings.find(name, atLeast: kind == .setting ? 0.5 : 0.6) {
        return try await open(entry)
      }
      if kind == .setting { throw DirectMoveError.notFound(name, near: settings.near(name)) }
    }
    let known = asks(.window) ? windows() : []
    if let window = Names.best(name, among: known, name: \.title, atLeast: 0.7) {
      return try await show(window)
    }
    if asks(.app) || asks(.window), let app = apps.resolve(name), app.confidence >= 0.9 {
      // Its window, wherever that is. Opening the app alone stays here when it has another one on this desktop.
      if let window = known.first(where: {
        NSRunningApplication(processIdentifier: $0.pid)?.bundleIdentifier == app.bundleID
      }) {
        return try await show(window)
      }
      if kind != .window {
        _ = try await apps.open(app)
        return DirectMoveResult(
          say("Opened \(app.name).", "\(app.name) ist offen."), isOnlyAStep: true)
      }
    }
    if kind == nil, let site = Sites.home(name) {
      try await open(site, with: nil)
      return DirectMoveResult(
        say("Opened \(name) in the browser.", "\(name) ist im Browser offen."), isOnlyAStep: true)
    }
    if kind == nil, let entry = settings.find(name, atLeast: 0.86) { return try await open(entry) }
    if kind == .tab || kind == nil && Names.words(name).contains("tab") {
      let tabs = try await BrowserTabs.all()
      if let tab = Names.best(name, among: tabs, name: \.name) {
        try await BrowserTabs.show(tab)
        return DirectMoveResult(
          say("Here's “\(tab.name)”.", "Hier ist „\(tab.name)“."), isOnlyAStep: true)
      }
      if kind == .tab {
        throw DirectMoveError.notFound(name, near: Names.near(name, among: tabs.map(\.name)))
      }
    }
    if kind == .file || kind == .folder || kind == nil {
      let files = await Task.detached { Folders.files(name) }.value.filter { file in
        kind != .folder
          || (try? file.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
      }
      if let file = files.first,
        Names.fit(name, file.deletingPathExtension().lastPathComponent) >= (kind == nil ? 0.8 : 0.6)
      {
        return try await open(file)
      }
      if kind == .file || kind == .folder {
        throw DirectMoveError.notFound(name, near: files.prefix(8).map(\.lastPathComponent))
      }
    }
    if let entry = settings.find(name, atLeast: 0.7) { return try await open(entry) }
    let names = known.map { $0.title.isEmpty ? $0.app : $0.title } + settings.near(name)
    throw DirectMoveError.notFound(name, near: Names.near(name, among: names))
  }

  private func open(_ entry: SettingsIndex.Entry) async throws -> DirectMoveResult {
    guard let address = entry.address, NSWorkspace.shared.open(address) else {
      throw DirectMoveError.failed("System Settings didn't open.")
    }
    return DirectMoveResult(
      say(
        "Here's “\(entry.title)” in System Settings.",
        "Hier ist „\(entry.title)“ in den Systemeinstellungen."), isOnlyAStep: true)
  }

  private func open(_ file: URL) async throws -> DirectMoveResult {
    guard Folders.isHarmless(file) else {
      NSWorkspace.shared.activateFileViewerSelecting([file])
      return DirectMoveResult(
        say(
          "“\(file.lastPathComponent)” is a program, so it's only shown in Finder.",
          "„\(file.lastPathComponent)“ ist ein Programm, deshalb zeige ich es nur im Finder."),
        isOnlyAStep: true
      )
    }
    guard NSWorkspace.shared.open(file) else {
      throw DirectMoveError.failed("“\(file.lastPathComponent)” couldn't be opened.")
    }
    return DirectMoveResult(
      say("Opened “\(file.lastPathComponent)”.", "„\(file.lastPathComponent)“ ist offen."),
      isOnlyAStep: true)
  }

  // MARK: Searching and playing

  private func play(_ words: String, _ app: String?) async throws -> DirectMoveResult {
    // Whoever asks for music wants to hear it, and as loud as they've set it.
    defer { SoundDucker.shared.end() }
    if let app, SongStarter.Player.named(app) == nil {
      // "Play … on YouTube": the results are the closest.
      let result = try await search(words, app)
      return DirectMoveResult(result.said, isOnlyAStep: true)
    }
    guard let player = SongStarter.Player.named(app) ?? SongStarter.Player.usual else {
      throw DirectMoveError.failed("Neither Spotify nor Music is installed.")
    }
    return try await SongStarter(actuator: actuator, reader: reader).play(words, in: player)
  }

  private func search(_ words: String, _ place: String?) async throws -> DirectMoveResult {
    let said = say(
      "The results for “\(words)” are on the screen.", "Hier sind die Treffer für „\(words)“.")
    let done = DirectMoveResult(said, isOnlyAStep: true)
    var front = NSWorkspace.shared.frontmostApplication
    if let place, !place.isEmpty {
      // The app when it's there, else the website of the same name.
      if let app = apps.resolve(place), app.confidence >= 0.9, let id = app.bundleID,
        !SearchRoute.isBrowser(id)
      {
        switch SearchRoute.app(id, for: words) {
        case .link(let url, let owner?): try await open(url, with: owner)
        case .link(let url, nil): try await open(url, with: nil)
        case .settings: return try await go(words, .setting)
        case .finder:
          await MainActor.run {
            _ = NSWorkspace.shared.showSearchResults(
              forQueryString: SearchRoute.keywords(words))
          }
        case .keys(let chord, let enters):
          _ = try await apps.open(app)
          try await type(
            SearchRoute.keywords(words), after: chord, enters: enters, isKnown: true)
        case .ask:
          _ = try await apps.open(app)
          try await searchByMenu(SearchRoute.keywords(words))
        }
        return done
      }
      if let url = SearchRoute.site(place, for: words) {
        try await open(url, with: Self.browser(front))
        return done
      }
      if apps.resolve(place).flatMap(\.bundleID).map(SearchRoute.isBrowser) == true {
        try await open(google(words), with: apps.resolve(place)?.bundleID)
        return done
      }
      throw DirectMoveError.notFound(place, near: [])
    }
    if front?.processIdentifier == getpid() { front = nil }
    guard let front, let id = front.bundleIdentifier else {
      try await open(google(words), with: nil)
      return done
    }
    if SearchRoute.isBrowser(id) {
      let page = try? await reader.snapshot(AXSnapshotOptions(maxElements: 30)).url
      let url = page.flatMap { SearchRoute.site(at: $0, for: words) } ?? google(words)
      try await open(url, with: id)
      return done
    }
    switch SearchRoute.app(id, for: words) {
    case .link(let url, let owner): try await open(url, with: owner)
    case .finder:
      await MainActor.run {
        _ = NSWorkspace.shared.showSearchResults(
          forQueryString: SearchRoute.keywords(words))
      }
    case .settings: return try await go(words, .setting)
    case .keys(let chord, let enters):
      try await type(SearchRoute.keywords(words), after: chord, enters: enters, isKnown: true)
    case .ask: try await searchByMenu(SearchRoute.keywords(words))
    }
    return done
  }

  private func google(_ words: String) -> URL {
    SearchRoute.site("google", for: words) ?? URL(string: "https://www.google.com")!
  }

  private static func browser(_ front: NSRunningApplication?) -> String? {
    guard let id = front?.bundleIdentifier, SearchRoute.isBrowser(id) else { return nil }
    return id
  }

  private func open(_ url: URL, with bundleID: String?) async throws {
    let setup = NSWorkspace.OpenConfiguration()
    setup.activates = true
    if let bundleID, let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    {
      _ = try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: setup)
    } else {
      _ = try await NSWorkspace.shared.open(url, configuration: setup)
    }
  }

  /// An app nobody knows: its own command for searching, else the key nearly every app has.
  private func searchByMenu(_ words: String) async throws {
    let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
    if let paths = try? await commands(pid), let path = SearchRoute.command(in: paths) {
      let before = await reader.focusedElement()
      try await controls.chooseMenuItem(path, pid: pid)
      try await Task.sleep(for: .milliseconds(180))
      try await fill(words, enters: true, before: before, isKnown: false)
    } else {
      try await type(words, after: "super+f", enters: true, isKnown: false)
    }
  }

  private func type(_ words: String, after chord: String, enters: Bool, isKnown: Bool) async throws
  {
    let before = await reader.focusedElement()
    try await press(chord)
    try await Task.sleep(for: .milliseconds(180))
    try await fill(words, enters: enters, before: before, isKnown: isKnown)
  }

  /// Writes into the search field that has just opened. When none did, nothing is typed: it would end up in a message.
  private func fill(_ words: String, enters: Bool, before: AXElement?, isKnown: Bool) async throws {
    guard await !reader.isSecureInputActive() else {
      throw DirectMoveError.failed("A password field has the keyboard, so nothing was typed.")
    }
    let field = await reader.focusedElement()
    let isSearch = field.map(Self.isSearchField) ?? isKnown
    let isNew = field != nil && field?.id != before?.id && field?.isEditable == true
    guard isSearch || isNew else {
      throw DirectMoveError.failed("This app didn't open a search field.")
    }
    if let old = field?.value, !old.isEmpty { try await press("super+a") }
    _ = try await actuator.perform(.type(words), speed: .fast)
    if enters, isSearch {
      try await Task.sleep(for: .milliseconds(60))
      try await press("Return")
    }
  }

  static func isSearchField(_ field: AXElement) -> Bool {
    guard field.isEditable else { return false }
    if field.role == "SearchField" || field.subrole == "SearchField" { return true }
    guard field.role != "TextArea" else { return false }
    let words = "\(field.label) \(field.placeholder ?? "")".lowercased()
    return ["search", "find", "such", "jump to", "filter", "go to"].contains(where: words.contains)
  }

  // MARK: Menus

  private func commands(_ pid: Int32?) async throws -> [[String]] {
    let key = pid ?? NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
    if let known = menus.value[key], .now() - known.at < .seconds(20) { return known.paths }
    let paths = MenuCommand.ofTheApp(try await controls.menuItems(pid: pid))
    menus.update { $0[key] = (paths, .now()) }
    return paths
  }

  public func command(named name: String, app: String?) async throws -> [String] {
    let target = try running(app)
    let paths = try await commands(target?.processIdentifier)
    guard let path = MenuCommand.find(name, in: paths) else {
      throw DirectMoveError.notFound(name, near: MenuCommand.near(name, in: paths))
    }
    return path
  }

  private func menu(_ name: String, _ app: String?) async throws -> DirectMoveResult {
    let target = try running(app)
    if app != nil, let target, !target.isActive {
      target.activate()
      let end = ContinuousClock.now + .milliseconds(800)
      while !target.isActive, ContinuousClock.now < end {
        try await Task.sleep(for: .milliseconds(15))
      }
    }
    let path = try await command(named: name, app: app)
    do {
      try await controls.chooseMenuItem(path, pid: target?.processIdentifier)
    } catch AccessibilityError.failed(let why) { throw DirectMoveError.failed(why) }
    return DirectMoveResult(
      say("Chose “\(path.last ?? name)”.", "„\(path.last ?? name)“ gewählt."), isOnlyAStep: true)
  }
}

/// "3", "desktop 3", "the left desktop", "Schreibtisch 2", "next desktop".
enum DesktopWish: Hashable {
  case number(Int), left, right

  init?(_ said: String) {
    let words = Names.words(said)
    let places: Set = [
      "desktop", "desktops", "space", "schreibtisch", "arbeitsflache", "bildschirmseite",
    ]
    guard !places.isDisjoint(with: words), words.count <= 6 else { return nil }
    let numbers = [
      "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8,
      "nine": 9, "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "eins": 1, "zwei": 2,
      "drei": 3, "vier": 4, "funf": 5, "erste": 1, "ersten": 1, "zweite": 2, "zweiten": 2,
      "dritte": 3, "dritten": 3, "vierte": 4, "vierten": 4,
    ]
    if let number = words.lazy.compactMap({ Int($0) ?? numbers[$0] }).first,
      (1...16).contains(number)
    {
      self = .number(number)
    } else if !Set([
      "left", "previous", "last", "linke", "linken", "links", "vorherige", "vorigen", "vorherigen",
    ]).isDisjoint(with: words) {
      self = .left
    } else if !Set([
      "right", "next", "other", "rechte", "rechten", "rechts", "nachste", "nachsten", "nachster",
      "nachstes", "andere", "anderer",
      "anderen",
    ]).isDisjoint(with: words) {
      self = .right
    } else {
      return nil
    }
  }
}

/// A command among the hundreds an app has.
enum MenuCommand {
  /// The Apple menu belongs to the Mac: it can shut it down, and it lists what the user has opened lately. Nothing in it is found by its name, and
  /// neither is what macOS adds for services.
  static func ofTheApp(_ paths: [[String]]) -> [[String]] {
    paths.filter { path in
      path.first != "Apple" && !path.dropFirst().contains { ["Services", "Dienste"].contains($0) }
    }
  }

  static func find(_ name: String, in paths: [[String]]) -> [String]? {
    let parts = name.split(separator: ">").map { Names.plain(String($0)) }.filter { !$0.isEmpty }
    guard let last = parts.last else { return nil }
    if parts.count > 1 {
      let exact = paths.first { path in
        path.count >= parts.count
          && zip(path.suffix(parts.count), parts).allSatisfy { Names.plain($0) == $1 }
      }
      if let exact { return exact }
    }
    if let exact = paths.first(where: { Names.plain($0.last ?? "") == last }) { return exact }
    // "Dark" in "View > Appearance > Dark" is one, "Appearance" alone is none.
    return Names.best(last, among: paths, name: { $0.last ?? "" }, atLeast: 0.72)
      ?? Names.best(
        parts.joined(separator: " "), among: paths, name: { $0.joined(separator: " ") },
        atLeast: 0.8)
  }

  static func near(_ name: String, in paths: [[String]]) -> [String] {
    Names.near(name.replacing(">", with: " "), among: paths.map { $0.joined(separator: " > ") })
  }
}
