#if DEBUG
  import AppKit
  import InstantLayer
  import Perception
  import Reach
  import SwiftUI
  import WingsuitCore
  import WingsuitMocks

  /// Tries out `look_at` with a window of its own, so nobody's real one is needed.
  /// `--look stage:PLACE`: a window for half a minute that's "behind" the others, "minimized", or on another "desktop".
  /// `--look at:NAME`: looks at a window as the app does, says how long it took and whether anything moved. Never what's in it.
  @MainActor
  enum WindowStage {
    static let title = "Kaido test window"

    private struct Content: View {
      @State private var count = 0
      @State private var text = ""
      var body: some View {
        VStack(spacing: 24) {
          Text("Pressed \(count) times").font(.system(size: 44, weight: .bold))
          Button("Count up") { count += 1 }.controlSize(.large)
          TextField("Name", text: $text).frame(width: 260)
          Text(text.isEmpty ? "Nobody" : "Hello \(text)").font(.title)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
          LinearGradient(colors: [.indigo, .orange], startPoint: .top, endPoint: .bottom))
      }
    }

    static func show(_ place: String) -> Never {
      let app = NSApplication.shared
      app.setActivationPolicy(.regular)
      let window = NSWindow(
        contentRect: NSRect(x: 220, y: 180, width: 900, height: 560),
        styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered,
        defer: false)
      window.isReleasedWhenClosed = false
      window.title = title
      window.contentView = NSHostingView(rootView: Content())
      window.orderBack(nil)
      // First it's there like any other, and then it's put away.
      DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
        if place == "minimized" { window.miniaturize(nil) }
        if place == "desktop" { print("moved:", Reach.sendAway(UInt32(window.windowNumber))) }
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + 40) { exit(0) }
      withExtendedLifetime(window) { app.run() }
      exit(0)
    }

    static func look(at name: String, _ reader: AccessibilityService) async {
      let reach = Reach(
        apps: AppCatalog(), actuator: MockActuator(), controls: reader, reader: reader)
      func state() -> String {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
        let mouse = NSEvent.mouseLocation
        return "\(front) \(Reach.desktopNow) \(Int(mouse.x)),\(Int(mouse.y))"
      }
      print("line:", (await reach.elsewhere()).windows.count, "windows elsewhere")
      var times: [Duration] = []
      var last: DirectMoveResult?
      let before = state()
      for _ in 0..<7 {
        let start = ContinuousClock.now
        do { last = try await reach.run(.look(LookRequest(name))) } catch {
          print("no:", error)
          continue
        }
        times.append(ContinuousClock.now - start)
      }
      let sorted = times.sorted()
      if let most = sorted.last {
        print(
          "looked \(times.count) times, first \(times[0]), median \(sorted[sorted.count / 2]), longest \(most)"
        )
      }
      if let last {
        print(
          "picture:",
          last.picture.map { "\($0.size.width)x\($0.size.height), \($0.data.count / 1000) kB" }
            ?? "none")
        print("controls:", last.window?.controls?.elements.count ?? 0)
        if name == title {
          print(last.said)
          try? last.picture?.data.write(
            to: URL(filePath: NSTemporaryDirectory() + "kaido-window.jpg"))
          if let tree = last.window?.controls,
            let button = tree.elements.first(where: { $0.label == "Count up" })
          {
            try? await reader.press(button.id)
            try? await Task.sleep(for: .milliseconds(350))
            let after = try? await reach.run(.look(LookRequest(window: last.window?.id)))
            let texts = (after?.window?.controls?.elements ?? []).map {
              "\($0.label)\($0.value ?? "")"
            }
            print("after a press:", texts.first { $0.contains("Pressed") } ?? "nothing")
          }
        }
      }
      let after = state()
      print(before == after ? "nothing moved" : "moved: \(before) -> \(after)")
    }
  }
#endif
