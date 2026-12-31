import Actuation
import AppKit
import ClaudeProvider
import InstantLayer
import Perception
import Reach
import ScreenCaptureKit
import Security
import ShellUI
import WingsuitCore
import WingsuitMocks

/// `--look BUNDLE_ID`: what this app knows about another one, and what's on other desktops. It only reads. To find out why something wasn't found.
/// `--look front`: shows the bar for a few seconds and asks macOS whether anything is above it.
/// `--look picture`: whether the bar is left out of the app's own pictures. Looks at a patch at the top centre that a green window has to cover.
/// `--look read:PID`: how much of what's in a window `read` gets, also the part nobody has scrolled to.
/// `--look do:WORDS`: does what the quick commands make of these words, for real, and says how long it took.
/// `--look file:PATH`: what `read` gets out of a file.
/// `--look keeper:save`, `keeper:read`, `keeper:delete`: whether the helper that holds the keys answers.
/// `--look same`: gives every switch of the Mac the value it has already, to see which of them this macOS lets be changed.
@MainActor
enum LookAround {
  static let flag = "--look"

  /// With an entry of its own, and without a window of macOS: whoever isn't let in gets an error.
  private static func checkKeeper(_ words: String) -> Never {
    SecKeychainSetUserInteractionAllowed(false)
    let store = KeychainStore(service: AppIdentity.bundleID + ".keeper-try")
    let start = ContinuousClock.now
    do {
      switch words {
      case "keeper:save": try store.save("only a test", as: .phoneBotKey)
      case "keeper:delete": try store.delete(.phoneBotKey)
      default: print("it says:", try store.read(.phoneBotKey) ?? "nothing there")
      }
      print("\(words) went well [\(ContinuousClock.now - start)]")
    } catch { print("\(words):", error.localizedDescription) }
    exit(0)
  }

  static func run(_ bundleID: String?) -> Never {
    setlinebuf(stdout)
    if bundleID == "front" { checkFront() }
    if bundleID == "picture" { checkPicture() }
    if let words = bundleID, words.hasPrefix("keeper:") { checkKeeper(words) }
    #if DEBUG
      if let words = bundleID, words.hasPrefix("stage:") {
        WindowStage.show(String(words.dropFirst(6)))
      }
    #endif
    NSApplication.shared.setActivationPolicy(.prohibited)
    Task {
      let reader = AccessibilityService()
      print("permission:", reader.isTrusted)
      #if DEBUG
        if let words = bundleID, words.hasPrefix("at:") {
          await WindowStage.look(at: String(words.dropFirst(3)), reader)
          print("done")
          exit(0)
        }
      #endif
      let reach = Reach(
        apps: AppCatalog(), actuator: MockActuator(), controls: reader, reader: reader)
      print("elsewhere:", await reach.elsewhere().line ?? "nothing")
      if let bundleID, bundleID.hasPrefix("do:") {
        let catalog = AppCatalog()
        // It finds out which apps there are in the background.
        try? await Task.sleep(for: .seconds(2))
        let real = Reach(
          apps: catalog, actuator: EventActuator(), controls: reader, reader: reader)
        for words in bundleID.dropFirst(3).split(separator: ";").map(String.init) {
          let commands = InstantCommands(
            catalog: catalog, actuator: EventActuator(), moves: real, clearDrawings: {})
          let named =
            words.hasPrefix("menu ")
            ? InstantCommand.direct(.menu(String(words.dropFirst(5)), app: nil)) : nil
          guard let command = named ?? commands.parse(words)?.command else {
            print("\(words): that's for the model")
            continue
          }
          let start = ContinuousClock.now
          do {
            var said = "\(command)"
            if case .direct(let move) = command {
              said = try await real.run(move).said
            } else {
              try await commands.execute(command)
            }
            print("\(words): \(said) [\(ContinuousClock.now - start)]")
          } catch { print("\(words): \(error)") }
          try? await Task.sleep(for: .milliseconds(1500))
        }
        print("done")
        exit(0)
      }
      if let bundleID, bundleID.hasPrefix("spotify:") {
        await watchQuickSearch(String(bundleID.dropFirst(8)), reader)
        print("done")
        exit(0)
      }
      if let bundleID, bundleID.hasPrefix("file:") {
        for round in 1...2 {
          let start = ContinuousClock.now
          let words = await Reach.words(of: URL(filePath: String(bundleID.dropFirst(5))))
          print("round \(round): \(words?.count ?? 0) letters in \(ContinuousClock.now - start)")
          print(words?.prefix(200) ?? "nothing")
        }
        print("done")
        exit(0)
      }
      if let bundleID, bundleID.hasPrefix("read:"), let pid = Int32(bundleID.dropFirst(5)) {
        _ = try? await reader.snapshot(AXSnapshotOptions(target: .process(pid), maxElements: 30))
        let start = ContinuousClock.now
        let page = Reach.page(of: pid)
        print("read in \(ContinuousClock.now - start):", page?.title ?? "-", page?.address ?? "-")
        print("\(page?.text?.count ?? 0) letters, ends with:", page?.text?.suffix(80) ?? "-")
        exit(0)
      }
      if bundleID == "same" { for line in reach.rehearse() { print("  ", line) } }
      if let bundleID,
        let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
      {
        let pid = app.processIdentifier
        for round in 1...3 {
          // Apps made of web pages build their tree only after somebody has asked for it.
          if let tree = try? await reader.snapshot(
            AXSnapshotOptions(target: .process(pid), timeLimit: .seconds(2), allowsCached: false))
          {
            let named = tree.elements.filter { !$0.label.isEmpty }
            print(
              "look \(round): \(tree.elements.count) things, \(named.count) with a name, \(named.count(where: \.isPressable)) to press"
            )
            if round == 3 {
              for element in named.filter({ $0.isPressable || $0.isEditable }).prefix(24) {
                print("  ", element.role, element.label.prefix(50))
              }
            }
          }
          try? await Task.sleep(for: .milliseconds(700))
        }
        let start = ContinuousClock.now
        let menus = (try? await reader.menuItems(pid: pid)) ?? []
        print("menus: \(menus.count) commands in \(ContinuousClock.now - start)")
        for path in menus.prefix(60) { print("  ", path.joined(separator: " > ")) }
      }
      exit(0)
    }
    NSApplication.shared.run()
    exit(0)
  }

  /// What Spotify's quick search shows before and while something is looked for. Only what's new since it opened.
  private static func watchQuickSearch(_ words: String, _ reader: AccessibilityService) async {
    guard
      let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client")
        .first
    else { return print("Spotify isn't open") }
    let start = ContinuousClock.now
    func look() async -> [AXElement] {
      (try? await reader.snapshot(
        AXSnapshotOptions(
          target: .process(app.processIdentifier), maxElements: 900, timeLimit: .seconds(2),
          allowsCached: false)))?.elements ?? []
    }
    func say(_ what: String, _ all: [AXElement], _ known: Set<String>) {
      let new = all.filter { !known.contains("\($0.role)|\($0.label)") && !$0.label.isEmpty }
      print("\(ContinuousClock.now - start) \(what): \(all.count) things, new:")
      for one in new.prefix(9) {
        print(
          "    \(one.role) “\(one.label.prefix(60))” value \(one.value?.prefix(30) ?? "-") \(one.isFocused ? "focused" : "")"
        )
      }
    }
    app.activate()
    try? await Task.sleep(for: .milliseconds(900))
    let hands = EventActuator()
    let known = Set(await look().map { "\($0.role)|\($0.label)" })
    print("\(ContinuousClock.now - start) before: \(known.count)")
    _ = try? await hands.perform(.key(chord: "super+k", count: 1), speed: .fast)
    try? await Task.sleep(for: .milliseconds(200))
    say("opened", await look(), known)
    _ = try? await hands.perform(.type(words), speed: .fast)
    for round in 0..<9 {
      let all = await look()
      print("\(ContinuousClock.now - start) typed: \(all.count) things")
      if round == 8 {
        for one in all {
          print(
            "    \(one.id.rawValue) \(one.role)/\(one.subrole ?? "-") “\(one.label.prefix(70))” v=\(one.value?.prefix(40) ?? "-") \(Int(one.frame.y)) \(one.isFocused ? "F" : "")\(one.isSelected ? "S" : "")"
          )
        }
      }
      try? await Task.sleep(for: .milliseconds(150))
    }
    _ = try? await hands.perform(.key(chord: "escape", count: 1), speed: .fast)
  }

  private static func checkPicture() -> Never {
    NSApplication.shared.setActivationPolicy(.regular)
    let bar = BarPanelController(state: ShellState(), actions: ShellActions())
    Task {
      bar.show(takingKeyboard: false)
      try? await Task.sleep(for: .milliseconds(800))
      do {
        let content = try await SCShareableContent.excludingDesktopWindows(
          false, onScreenWindowsOnly: false)
        let own = content.applications.filter { $0.processID == getpid() }
        print("macOS knows the app:", !own.isEmpty, "| bar:", bar.isInSight)
        guard let display = content.displays.first else { exit(1) }
        let setup = SCStreamConfiguration()
        let width = CGFloat(display.width)
        setup.sourceRect = CGRect(x: width / 2 - 100, y: 44, width: 200, height: 60)
        (setup.width, setup.height, setup.showsCursor) = (200, 60, false)
        for (name, left) in [("with everything", []), ("without itself", own)] {
          let picture = try await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(
              display: display, excludingApplications: left, exceptingWindows: []),
            configuration: setup)
          print("\(name): \(share(of: picture)) % of the patch isn't green")
        }
      } catch { print("no picture:", error.localizedDescription) }
      bar.hide()
      try? await Task.sleep(for: .milliseconds(400))
      print("done")
      exit(0)
    }
    NSApplication.shared.run()
    exit(0)
  }

  private static func share(of picture: CGImage) -> Int {
    var bytes = [UInt8](repeating: 0, count: picture.width * picture.height * 4)
    guard
      let canvas = CGContext(
        data: &bytes, width: picture.width, height: picture.height, bitsPerComponent: 8,
        bytesPerRow: picture.width * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return -1 }
    canvas.draw(
      picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
    let other = stride(from: 0, to: bytes.count, by: 4).count { at in
      !(bytes[at + 1] > 150 && bytes[at] < 110 && bytes[at + 2] < 110)
    }
    return other * 100 / max(1, bytes.count / 4)
  }

  /// The real bar, in the app as it's installed. Everything that could put it behind something is done to it.
  private static func checkFront() -> Never {
    NSApplication.shared.setActivationPolicy(.regular)
    let state = ShellState()
    let bar = BarPanelController(state: state, actions: ShellActions())
    let other = NSWindow(
      contentRect: CGRect(x: 0, y: 0, width: 60, height: 40), styleMask: [.titled],
      backing: .buffered, defer: false)
    other.isReleasedWhenClosed = false
    func windowsAbove() -> String {
      let all =
        CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
      let mine = all.firstIndex {
        $0[kCGWindowOwnerPID as String] as? Int32 == getpid()
          && ($0[kCGWindowBounds as String] as? [String: Double])?["Height"] ?? 0 > 300
      }
      guard let mine else { return "not on the screen" }
      let above = all.prefix(mine).map { $0[kCGWindowOwnerName as String] as? String ?? "?" }
      return above.isEmpty ? "nothing is above it" : "above it: \(above.joined(separator: ", "))"
    }
    func say(_ what: String) {
      print(what + ":", windowsAbove(), "| in sight:", bar.isInSight)
    }
    Task {
      func wait(_ time: Duration) async { try? await Task.sleep(for: time) }
      bar.show(takingKeyboard: false)
      await wait(.milliseconds(700))
      say("shown")
      other.orderFrontRegardless()
      await wait(.milliseconds(300))
      NSApp.hide(nil)
      await wait(.milliseconds(500))
      say("after Hide Others")
      print("another window of the app is gone:", !other.isVisible)
      bar.hide()
      await wait(.milliseconds(700))
      say("sent away")
      bar.show(takingKeyboard: false)
      await wait(.milliseconds(500))
      say("called back")
      bar.hide()
      await wait(.milliseconds(400))
      print("done")
      exit(0)
    }
    NSApplication.shared.run()
    exit(0)
  }
}
