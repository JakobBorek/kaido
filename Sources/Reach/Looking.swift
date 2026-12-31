import AppKit
import WingsuitCore

/// Looking at what isn't on the screen. Nothing comes to the front, no desktop changes, and nothing is pressed.
extension Reach {
  /// Every window that may be looked at, the frontmost first.
  func open() -> [OpenWindow] {
    let apps = Dictionary(
      NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0) },
      uniquingKeysWith: { a, _ in a })
    let screens = Desktops.screens()
    let numbers = Dictionary(
      screens.flatMap { $0.spaces.map { ($0.id, $0.number) } }, uniquingKeysWith: { a, _ in a })
    let shown = Set(screens.map(\.current))
    let windows = Desktops.windows { apps[$0]?.activationPolicy == .regular }
    let covered = Self.covered(windows)
    let displays = Self.displays()
    // The display with the window in front is the one in the picture.
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
    let here = windows.first { $0.isOnScreen && $0.pid == front }.flatMap {
      Self.display(of: $0.frame, among: displays)
    }
    return windows.compactMap { window in
      let app = apps[window.pid]
      guard !Discreet.leavesOut(app: app?.bundleIdentifier, title: window.title) else { return nil }
      var place = Elsewhere.Window(app: window.app, title: window.title)
      if window.isOnScreen {
        place.isBehind = covered.contains(window.id)
        if let its = Self.display(of: window.frame, among: displays), its != here {
          place.display = its
        }
      } else {
        // On a desktop that's shown and all the same not to be seen: minimized, or its app is hidden.
        let isHere = window.spaces.contains(where: shown.contains)
        if isHere, app?.isHidden == true { return nil }
        place.isMinimized = isHere
        place.desktop = window.spaces.lazy.compactMap { numbers[$0] ?? nil }.first
      }
      return OpenWindow(window: window, bundleID: app?.bundleIdentifier, place: place)
    }
  }

  struct OpenWindow: Sendable {
    var window: Desktops.Window
    var bundleID: String?
    var place: Elsewhere.Window
    /// It's there to be seen, so the picture of the screen has it already.
    var isInThePicture: Bool { window.isOnScreen && !place.isBehind && place.display == nil }
  }

  func look(_ request: LookRequest) async throws -> DirectMoveResult {
    if let name = request.name, let number = Self.displayNumber(name) {
      return try await look(atDisplay: number)
    }
    let all = open()
    if let id = request.window {
      guard let window = all.first(where: { $0.window.id == id }) else {
        throw DirectMoveError.failed("That window is closed.")
      }
      return try await look(at: window, others: [])
    }
    guard let name = request.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty
    else { return Self.list(all) }
    let matches = find(name, among: all)
    guard let best = matches.first else {
      let names = all.flatMap { [$0.window.app, $0.window.title] }.filter { !$0.isEmpty }
      var seen: Set<String> = []
      throw DirectMoveError.notFound(
        name, near: Names.near(name, among: names.filter { seen.insert($0).inserted }))
    }
    return try await look(at: best, others: Array(matches.dropFirst()))
  }

  /// The title says it best. Otherwise it's the app, and of its windows the one that was used last.
  private func find(_ name: String, among all: [OpenWindow]) -> [OpenWindow] {
    let fits = all.map { ($0, Names.fit(name, $0.window.title)) }
    if let best = fits.max(by: { $0.1 < $1.1 }), best.1 >= 0.7 {
      return [best.0] + fits.filter { $0.1 >= 0.7 && $0.0.window.id != best.0.window.id }.map(\.0)
    }
    let known = appID(of: name)
    let ofApp = all.filter { window in
      known != nil && window.bundleID == known || Names.fit(name, window.window.app) >= 0.8
    }
    if !ofApp.isEmpty { return ofApp }
    // "The usage page in Claude": a word of each.
    let mixed = all.map { ($0, Names.fit(name, "\($0.window.title) \($0.window.app)")) }
    return mixed.filter { $0.1 >= 0.55 }.sorted { $0.1 > $1.1 }.map(\.0)
  }

  private func look(
    at open: OpenWindow, others: [OpenWindow]
  ) async throws -> DirectMoveResult {
    let window = open.window
    async let controls = controls(of: open)
    let image = try await WindowCamera.picture(of: window.id)
    let seen = await controls
    let region = ScreenRect(
      x: window.frame.minX, y: window.frame.minY, width: window.frame.width,
      height: window.frame.height)
    var data = "window: \(Self.line(open))"
    if !others.isEmpty {
      data += "\nmore windows that fit: " + others.prefix(6).map(Self.line).joined(separator: "; ")
    }
    let place =
      open.isInThePicture
      ? "which is in your picture of the screen, too" : Self.words(for: open.place)
    var said = "This is \(window.app), \(place). Nothing has moved."
    if seen == nil {
      said += " Its controls can't be reached from here; `go_to` brings it to the front."
    }
    guard let image, let bytes = WindowCamera.jpeg(image) else {
      guard seen != nil else {
        throw DirectMoveError.failed(
          "macOS gives no picture of this window\(open.place.isMinimized ? ", because it's minimized" : ""). `go_to` brings it to the front."
        )
      }
      return DirectMoveResult(
        said + " macOS gives no picture of it, only what's in it.", isOnlyAStep: true, data: data,
        window: .init(id: window.id, controls: seen))
    }
    if open.place.isMinimized { said += " It may be an older picture, because it's minimized." }
    return DirectMoveResult(
      said, isOnlyAStep: true, data: data,
      picture: Self.encoded(
        image, bytes, region, display: 0,
        caption: "The window of \(window.app), which isn't on the screen. Not for clicking."),
      window: .init(id: window.id, controls: seen))
  }

  private func look(atDisplay number: Int) async throws -> DirectMoveResult {
    let displays = Self.displays()
    guard let display = displays.first(where: { $0.index == number }) else {
      throw DirectMoveError.failed(
        displays.count == 1
          ? "There's only one display."
          : "There's no display \(number). Connected: \(displays.map { String($0.index) }.joined(separator: ", "))."
      )
    }
    guard
      let image = try await WindowCamera.picture(
        ofDisplay: display.id, leavesOut: { Discreet.leavesOut(app: $0, title: "") }),
      let bytes = WindowCamera.jpeg(image)
    else { throw DirectMoveError.failed("macOS gives no picture of this display.") }
    return DirectMoveResult(
      "This is display \(number). Nothing has moved. To click there, use `switch_display`.",
      isOnlyAStep: true,
      picture: Self.encoded(
        image, bytes, display.frame, display: display.id,
        caption: "Display \(number), which isn't the one you're working on. Not for clicking."))
  }

  private static func encoded(
    _ image: CGImage, _ data: Data, _ region: ScreenRect, display: DisplayID, caption: String
  ) -> EncodedImage {
    EncodedImage(
      data: data, format: .jpeg,
      geometry: FrameGeometry(
        displayID: display, region: region,
        imageSize: PixelSize(width: image.width, height: image.height)),
      // A number of its own: providers take pictures with the same one for the same picture.
      frameSequence: .random(in: (UInt64.max / 2)...UInt64.max), capturedAt: .now(),
      caption: caption)
  }

  /// What can be pressed in it. Apps say so about windows on other desktops, too, but not all do, and then macOS answers with another window.
  private func controls(of open: OpenWindow) async -> AXSnapshot? {
    let window = open.window
    guard isTrustedToRead, !window.title.isEmpty,
      let tree = try? await snapshot(
        AXSnapshotOptions(
          target: .process(window.pid), timeLimit: .milliseconds(220), allowsCached: false,
          windowTitle: window.title)),
      tree.windowTitle == window.title, !tree.elements.isEmpty
    else { return nil }
    if let frame = tree.windowFrame {
      guard abs(frame.width - window.frame.width) < 4, abs(frame.height - window.frame.height) < 4
      else { return nil }
    }
    return tree
  }

  // MARK: For trying it out

  public static var desktopNow: UInt64 { Desktops.screens().first?.current ?? 0 }

  /// Puts one's own window on another desktop. False when there's only one.
  public static func sendAway(_ window: UInt32) -> Bool {
    guard let screen = Desktops.screens().first,
      let other = screen.spaces.first(where: { $0.id != screen.current && $0.number != nil })
    else { return false }
    Desktops.move(window, to: other.id)
    return Desktops.spaces(of: window) == [other.id]
  }

  // MARK: In words

  private static func list(_ all: [OpenWindow]) -> DirectMoveResult {
    guard !all.isEmpty else { return DirectMoveResult("No window is open.", isOnlyAStep: true) }
    return DirectMoveResult(
      "\(all.count) windows are open. Look at one by its title or app.", isOnlyAStep: true,
      data: all.prefix(40).map(line).joined(separator: "\n"))
  }

  private static func line(_ open: OpenWindow) -> String {
    let title = open.window.title.split(whereSeparator: \.isNewline).joined(separator: " ")
    let place = open.isInThePicture ? "in the picture" : open.place.place
    return "\(open.window.app)\(title.isEmpty ? "" : " “\(title.prefix(90))”") (\(place))"
  }

  private static func words(for place: Elsewhere.Window) -> String {
    if place.isMinimized { return "minimized" }
    if let display = place.display { return "on display \(display)" }
    if place.isBehind { return "behind other windows" }
    return place.desktop.map { "on desktop \($0)" } ?? "in full screen"
  }

  // MARK: Where things are

  /// Windows of which next to nothing can be seen, because others are in front of them.
  static func covered(_ windows: [Desktops.Window]) -> Set<CGWindowID> {
    var (front, result) = ([CGRect](), Set<CGWindowID>())
    for window in windows where window.isOnScreen {
      let frame = window.frame
      var seen = 0
      for row in 0..<9 {
        for column in 0..<9 {
          let spot = CGPoint(
            x: frame.minX + frame.width * (Double(column) + 0.5) / 9,
            y: frame.minY + frame.height * (Double(row) + 0.5) / 9)
          if !front.contains(where: { $0.contains(spot) }) { seen += 1 }
        }
      }
      if seen <= 24 { result.insert(window.id) }
      front.append(frame)
    }
    return result
  }

  static func displays() -> [DisplayInfo] {
    var count: UInt32 = 0
    var ids = [CGDirectDisplayID](repeating: 0, count: 16)
    guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &count) == .success else { return [] }
    return DisplayInfo.numbered(
      ids.prefix(Int(count)).filter { CGDisplayMirrorsDisplay($0) == kCGNullDirectDisplay }.map {
        let bounds = CGDisplayBounds($0)
        return DisplayInfo(
          id: $0, index: 0, name: "",
          frame: ScreenRect(
            x: bounds.minX, y: bounds.minY, width: bounds.width, height: bounds.height), scale: 1,
          isMain: $0 == CGMainDisplayID())
      })
  }

  static func display(of window: CGRect, among displays: [DisplayInfo]) -> Int? {
    let frame = ScreenRect(
      x: window.minX, y: window.minY, width: window.width, height: window.height)
    let shares = displays.map { ($0.index, $0.frame.intersection(frame)?.area ?? 0) }
    guard let best = shares.max(by: { $0.1 < $1.1 }), best.1 > 0 else { return nil }
    return best.0
  }

  /// "Display 1", "the other screen" when there are two.
  static func displayNumber(_ name: String) -> Int? {
    let words = Names.words(name)
    guard words.contains(where: { ["display", "screen", "monitor", "bildschirm"].contains($0) })
    else { return nil }
    if let number = words.lazy.compactMap(Int.init).first { return number }
    let isOther = words.contains {
      ["other", "second", "external", "zweiter", "zweite", "anderer", "andere", "externer"]
        .contains($0)
    }
    return isOther && displays().count > 1 ? 1 : nil
  }
}
