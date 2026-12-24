import AppKit
import QuartzCore
import WingsuitCore

@testable import OverlayA

/// Time that moves only when the test says so.
@MainActor
final class ManualTime: OverlayTime {
  /// Far ahead of the real clock: Core Animation throws away animations whose time has passed.
  private(set) var now = CACurrentMediaTime() + 100_000
  private var sleepers: [UUID: (time: Double, wake: CheckedContinuation<Void, Never>)] = [:]

  func sleep(until time: Double) async {
    guard time > now, !Task.isCancelled else { return }
    let id = UUID()
    await withTaskCancellationHandler {
      await withCheckedContinuation { sleepers[id] = (time, $0) }
    } onCancel: {
      Task { @MainActor in self.sleepers.removeValue(forKey: id)?.wake.resume() }
    }
  }

  /// Moves on and lets everything that was waiting for this moment run.
  func advance(by seconds: Double) async {
    await settle()
    now += seconds
    for (id, sleeper) in sleepers where sleeper.time <= now + 1e-9 {
      sleepers.removeValue(forKey: id)
      sleeper.wake.resume()
    }
    await settle()
  }

  func settle() async { for _ in 0..<20 { await Task.yield() } }
}

@MainActor
final class ManualPointer: PointerWatching {
  var location: ScreenPoint?
  var onMove: ((ScreenPoint) -> Void)?
  func move(to x: Double, _ y: Double) {
    location = ScreenPoint(x: x, y: y)
    onMove?(ScreenPoint(x: x, y: y))
  }
}

@MainActor
final class Bench {
  let time = ManualTime()
  let pointer = ManualPointer()
  let overlay: InkOverlay

  static let main = DisplayInfo(
    id: 1, index: 0, name: "Main", frame: ScreenRect(x: 0, y: 0, width: 1512, height: 982),
    visibleFrame: ScreenRect(x: 0, y: 38, width: 1512, height: 870), scale: 2, isMain: true,
    refreshRate: 120)
  /// To the left and higher up, so its coordinates are negative.
  static let side = DisplayInfo(
    id: 2, index: 1, name: "Side", frame: ScreenRect(x: -1920, y: -200, width: 1920, height: 1080),
    scale: 1, isMain: false)

  init(_ options: DisplayOptions = .init(), displays: [DisplayInfo] = [main]) {
    _ = NSApplication.shared
    overlay = InkOverlay(
      time: time, pointer: pointer, showsWindows: false, options: { options })
    overlay.configure(displays: displays)
  }

  func mark(_ id: String) -> Mark? { overlay.marks.first { $0.annotation.id.rawValue == id } }
}

func circle(_ id: String, _ rect: ScreenRect, on display: DisplayID = 1) -> Annotation {
  Annotation(
    id: AnnotationID(rawValue: id), kind: .circle, geometry: .rect(rect), displayID: display)
}

func note(
  _ id: String, _ text: String, at x: Double, _ y: Double, kind: AnnotationKind = .note,
  on display: DisplayID = 1
) -> Annotation {
  Annotation(
    id: AnnotationID(rawValue: id), kind: kind, geometry: .anchor(ScreenPoint(x: x, y: y)),
    text: text, displayID: display)
}

let button = ScreenRect(x: 400, y: 300, width: 120, height: 40)
