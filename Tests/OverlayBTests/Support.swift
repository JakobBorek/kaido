import AppKit
import WingsuitCore

@testable import OverlayB

/// Time and frames that come only when the test asks for them.
@MainActor
final class HandTime: Timekeeping {
  private(set) var now = 5000.0
  private var waiting: [(id: UUID, time: Double, wake: CheckedContinuation<Void, Never>)] = []

  func wait(until time: Double) async {
    guard time > now, !Task.isCancelled else { return }
    let id = UUID()
    await withTaskCancellationHandler {
      await withCheckedContinuation { waiting.append((id, time, $0)) }
    } onCancel: {
      Task { @MainActor in
        guard let index = self.waiting.firstIndex(where: { $0.id == id }) else { return }
        self.waiting.remove(at: index).wake.resume()
      }
    }
  }

  func move(by seconds: Double) {
    now += seconds
    let due = waiting.filter { $0.time <= now + 1e-9 }
    waiting.removeAll { $0.time <= now + 1e-9 }
    for sleeper in due { sleeper.wake.resume() }
  }
}

@MainActor
final class HandPump: FramePumping {
  var onFrame: ((Double) -> Void)?
  var pace: Pace?
  func invalidate() { onFrame = nil }
}

@MainActor
final class HandPointer: PointerFollowing {
  var location: ScreenPoint?
  var follower: ((ScreenPoint) -> Void)?
  func move(to x: Double, _ y: Double) {
    location = ScreenPoint(x: x, y: y)
    follower?(ScreenPoint(x: x, y: y))
  }
}

@MainActor
final class Studio {
  let time = HandTime()
  let user = HandPointer()
  private(set) var pumps: [HandPump] = []
  private var made: () -> [HandPump] = { [] }
  let overlay: CanvasOverlay

  static let main = DisplayInfo(
    id: 1, index: 0, name: "Main", frame: ScreenRect(x: 0, y: 0, width: 1512, height: 982),
    visibleFrame: ScreenRect(x: 0, y: 38, width: 1512, height: 870), scale: 2, isMain: true,
    refreshRate: 120)
  static let left = DisplayInfo(
    id: 2, index: 1, name: "Left", frame: ScreenRect(x: -1920, y: -200, width: 1920, height: 1080),
    scale: 1, isMain: false)

  init(_ comfort: Comfort = .init(), displays: [DisplayInfo] = [main]) {
    _ = NSApplication.shared
    final class Shelf { var pumps: [HandPump] = [] }
    let shelf = Shelf()
    overlay = CanvasOverlay(
      time: time, user: user, showsWindows: false,
      pump: { _ in
        let pump = HandPump()
        shelf.pumps.append(pump)
        return pump
      }, comfort: { comfort })
    made = { shelf.pumps }
    overlay.configure(displays: displays)
  }

  /// Lets time pass and draws the frames somebody asked for. Returns how many there were.
  @discardableResult
  func play(_ seconds: Double, rate: Double = 60) async -> Int {
    await calm()
    var frames = 0
    for _ in 0..<max(1, Int((seconds * rate).rounded())) {
      time.move(by: 1 / rate)
      for pump in made() where pump.pace != nil {
        pump.onFrame?(time.now)
        frames += 1
      }
      await Task.yield()
    }
    await calm()
    return frames
  }

  func calm() async { for _ in 0..<20 { await Task.yield() } }
  var isResting: Bool { made().allSatisfy { $0.pace == nil } }
  func entry(_ id: String) -> Entry? {
    overlay.entries.first { $0.annotation.id.rawValue == id }
  }
}

func ring(_ id: String, _ rect: ScreenRect, on display: DisplayID = 1) -> Annotation {
  Annotation(
    id: AnnotationID(rawValue: id), kind: .circle, geometry: .rect(rect), displayID: display)
}

func words(
  _ id: String, _ text: String, at x: Double, _ y: Double, kind: AnnotationKind = .note
) -> Annotation {
  Annotation(
    id: AnnotationID(rawValue: id), kind: kind, geometry: .anchor(ScreenPoint(x: x, y: y)),
    text: text, displayID: 1)
}

let button = ScreenRect(x: 400, y: 300, width: 120, height: 40)
