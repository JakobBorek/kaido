import AppKit
import QuartzCore
import Testing
import WingsuitCore

@testable import OverlayB

private let environment = ProcessInfo.processInfo.environment
private let runsLive = environment["WINGSUIT_LIVE_TESTS"] == "1"
private let runsTimings = environment["WINGSUIT_TIMING_TESTS"] == "1"

/// The display these tests really draw on.
@MainActor
private func realDisplay() throws -> DisplayInfo {
  _ = NSApplication.shared.setActivationPolicy(.accessory)
  let screen = try #require(NSScreen.screens.first)
  let key = NSDeviceDescriptionKey("NSScreenNumber")
  let height = screen.frame.height
  return DisplayInfo(
    id: (screen.deviceDescription[key] as? NSNumber)?.uint32Value ?? 1, index: 0, name: "Real",
    frame: ScreenRect(appKitRect: screen.frame, mainDisplayHeight: height),
    visibleFrame: ScreenRect(appKitRect: screen.visibleFrame, mainDisplayHeight: height),
    scale: screen.backingScaleFactor, isMain: true,
    refreshRate: Double(screen.maximumFramesPerSecond))
}

/// Puts the real overlay on the real screen for a moment. Posts no events.
@MainActor
@Suite(.serialized, .enabled(if: runsLive, "Set WINGSUIT_LIVE_TESTS=1 to show windows."))
struct LiveTests {
  private func window(at point: ScreenPoint, _ display: DisplayInfo) -> Int {
    NSWindow.windowNumber(
      at: CGPoint(x: point.x, y: display.frame.height - point.y), belowWindowWithWindowNumber: 0)
  }

  @Test func clicksGoThroughInkButNotThroughTheX() async throws {
    let display = try realDisplay()
    // A window of our own, so nothing of the user's is involved.
    let below = NSWindow(
      contentRect: CGRect(x: 300, y: 300, width: 600, height: 400), styleMask: .borderless,
      backing: .buffered, defer: false)
    below.isReleasedWhenClosed = false
    below.level = .floating
    below.orderFrontRegardless()
    defer { below.close() }
    let pointer = HandPointer()
    let overlay = CanvasOverlay(
      time: HostTime(), user: pointer, showsWindows: true, pump: { DisplayPump(view: $0) },
      comfort: { Comfort() })
    overlay.configure(displays: [display])
    defer { overlay.tearDown() }
    let top = display.frame.height - 700
    let target = ScreenRect(x: 500, y: top + 150, width: 160, height: 60)
    overlay.add([ring("live", target, on: display.id)])
    overlay.highlightReviewTarget(target)
    overlay.showCaption("Only a test", near: target)
    overlay.place(at: target.center)
    overlay.setMode(.acting)
    await overlay.waitUntilDrawn()
    try await Task.sleep(for: .milliseconds(400))
    let ink = ScreenPoint(try #require(overlay.entries.first?.sprite?.trace[20]).point)
    #expect(window(at: ink, display) == below.windowNumber)
    #expect(window(at: target.center, display) == below.windowNumber)
    #expect(overlay.screens[display.id]?.window.isVisible == true)

    overlay.setMode(.hidden)
    pointer.move(to: ink.x, ink.y)
    try await Task.sleep(for: .milliseconds(300))
    let panel = try #require(overlay.entries.first?.button?.window)
    let middle = ScreenPoint(x: panel.frame.midX, y: display.frame.height - panel.frame.midY)
    #expect(window(at: middle, display) == panel.windowNumber)
    pointer.move(to: 5, 5)
    try await Task.sleep(for: .milliseconds(800))
    #expect(window(at: middle, display) != panel.windowNumber)
  }
}

/// Seconds of processor time: of this process, and of the window server, which does the compositing.
private struct Load {
  var own: Double
  var server: Double

  static func ownTime() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1e6 }
    return seconds(usage.ru_utime) + seconds(usage.ru_stime)
  }

  static func serverTime() -> Double {
    let ask = Process()
    let answer = Pipe()
    ask.executableURL = URL(filePath: "/bin/sh")
    ask.arguments = ["-c", "ps -o time= -p $(pgrep -x WindowServer | head -1)"]
    ask.standardOutput = answer
    guard (try? ask.run()) != nil else { return 0 }
    ask.waitUntilExit()
    let text = String(decoding: answer.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    return text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":")
      .reduce(0) { $0 * 60 + (Double($1) ?? 0) }
  }
}

/// Measures the real overlay on the real screen. Run in release, on a quiet Mac.
@MainActor
@Suite(.serialized, .enabled(if: runsTimings, "Set WINGSUIT_TIMING_TESTS=1 to measure."))
struct TimingTests {
  private func marks(on display: DisplayInfo) -> [Annotation] {
    (0..<10).map { index in
      let (x, y) = (90 + Double(index % 5) * 260, 120 + Double(index / 5) * 380)
      return Annotation(
        id: AnnotationID(rawValue: "mark-\(index)"),
        kind: index.isMultiple(of: 2) ? .circle : .rect,
        geometry: .rect(ScreenRect(x: x, y: y, width: 170, height: 85)), displayID: display.id)
    }
  }

  private func measure(_ name: String, _ work: () async throws -> Void) async rethrows -> (
    own: Double, frames: [Double]
  ) {
    var frames: [Double] = []
    let watch = FrameWatch { frames.append($0) }
    // The window server is asked first: asking costs a little time of our own.
    let server = Load.serverTime()
    let (load, begin) = (Load(own: Load.ownTime(), server: server), CACurrentMediaTime())
    if name != "idle" { watch.start() }
    try await work()
    watch.stop()
    let (own, time) = (Load.ownTime(), CACurrentMediaTime() - begin)
    let end = Load(own: own, server: Load.serverTime())
    let share = (end.own - load.own) / time * 100
    let late = frames.filter { $0 > 0.025 }.count
    print(
      String(
        format: "%@ OverlayB: %.2f s, own CPU %.2f %%, window server %.1f %%, frames %d, late %d",
        name, time, share, (end.server - load.server) / time * 100, frames.count, late))
    return (share, frames)
  }

  @Test func restingMarksCostNothing() async throws {
    let display = try realDisplay()
    let overlay = CanvasOverlay()
    overlay.configure(displays: [display])
    defer { overlay.tearDown() }
    _ = try await measure("baseline") { try await Task.sleep(for: .seconds(3)) }
    overlay.add(marks(on: display))
    await overlay.waitUntilDrawn()
    try await Task.sleep(for: .seconds(1))
    let idle = try await measure("idle") { try await Task.sleep(for: .seconds(4)) }
    #expect(idle.own < 0.5)
  }

  @Test func drawingAndGlidingStayUnder8Milliseconds() async throws {
    let display = try realDisplay()
    let overlay = CanvasOverlay()
    overlay.configure(displays: [display])
    defer { overlay.tearDown() }
    var costs: [Double] = []
    func report(_ name: String) {
      let all = costs.sorted()
      costs = []
      guard !all.isEmpty else { return }
      let high = all[all.count * 99 / 100]
      print(
        String(
          format: "work per frame OverlayB, %@: median %.2f ms, 99 %% below %.2f ms, worst %.2f ms",
          name, all[all.count / 2], high, all[all.count - 1]))
      #expect(high < 8, "\(name)")
    }
    overlay.screens[display.id]?.onCost = { costs.append($0 * 1000) }
    try await Task.sleep(for: .milliseconds(500))
    let drawing = await measure("drawing") {
      overlay.add(marks(on: display))
      await overlay.waitUntilDrawn()
    }
    report("drawing")
    let writing = await measure("writing") {
      overlay.add([
        words(
          "text",
          "Paste the numbers in the second column, leave the first one as it is and press Return.",
          at: 500, 400)
      ])
      await overlay.waitUntilDrawn()
    }
    report("writing")
    overlay.place(at: display.frame.center)
    overlay.setMode(.acting)
    let gliding = await measure("gliding") {
      for _ in 0..<2 {
        for mark in marks(on: display) {
          await overlay.glide(to: mark.geometryBounds.center, over: .milliseconds(260))
          overlay.showClick(.left, count: 1)
        }
      }
    }
    report("gliding")
    // Processor time for one frame at the display's full rate.
    for run in [drawing, writing, gliding] {
      #expect(run.own / 100 / display.refreshRate * 1000 < 8)
    }
    var delays = [Double](repeating: 0, count: 10)
    for index in delays.indices {
      let start = CACurrentMediaTime()
      let x = index.isMultiple(of: 2) ? 200.0 : 1200
      await overlay.glide(to: ScreenPoint(x: x, y: 400), over: .milliseconds(220))
      delays[index] = (CACurrentMediaTime() - start - 0.22) * 1000
    }
    delays.sort()
    print(
      String(format: "arrival OverlayB: median %.2f ms late, worst %.2f ms", delays[5], delays[9]))
    #expect(delays[5] < 8)
  }
}

/// Time between the frames this process gets to see.
@MainActor
private final class FrameWatch: NSObject {
  private let report: (Double) -> Void
  private var link: CADisplayLink?
  private var last: Double?

  init(_ report: @escaping (Double) -> Void) { self.report = report }

  func start() {
    let link = NSScreen.screens.first?.displayLink(target: self, selector: #selector(tick))
    link?.add(to: .main, forMode: .common)
    self.link = link
  }

  func stop() { link?.invalidate() }

  @objc private func tick(_ link: CADisplayLink) {
    if let last { report(link.timestamp - last) }
    last = link.timestamp
  }
}
