import Foundation
import WingsuitCore
import WingsuitMocks

public enum ComparisonData {
  public static var summary: String {
    "Independent inputs — \(WatcherScene.all.count) watcher scenes, "
      + "\(TranscriptCase.all.count) timed transcripts, "
      + "\(OverlayWorkload.allCases.count) overlay workloads"
  }
}

/// One fresh presenter per trial. The caller configures it, records frame/CPU samples and
/// tears it down. Only the dynamic scenarios issue commands during the observation window.
enum OverlayWorkload: CaseIterable, Sendable {
  case idle, drawing, cursor

  static func marks(on display: DisplayInfo) -> [Annotation] {
    (0..<10).map { index in
      let x = display.frame.minX + 90 + Double(index % 5) * 260
      let y = display.frame.minY + 120 + Double(index / 5) * 380
      let rect = ScreenRect(x: x, y: y, width: 170, height: 85)
      return Annotation(
        id: AnnotationID(rawValue: "bench-\(index)"),
        kind: index.isMultiple(of: 2) ? .circle : .rect, geometry: .rect(rect),
        displayID: display.id)
    }
  }

  @MainActor
  func prepare(_ overlay: any OverlayPresenting, display: DisplayInfo) async {
    overlay.setMode(.hidden)
    if self != .drawing {
      overlay.add(Self.marks(on: display))
      await overlay.waitUntilDrawn()
    }
    if self == .cursor {
      overlay.place(at: display.frame.center)
      overlay.setMode(.acting)
    }
  }

  @MainActor
  func exercise(_ overlay: any OverlayPresenting, display: DisplayInfo) async throws {
    switch self {
    case .idle: break
    case .drawing:
      overlay.add(Self.marks(on: display))
      await overlay.waitUntilDrawn()
    case .cursor:
      for mark in Self.marks(on: display) {
        try Task.checkCancellation()
        await overlay.glide(to: mark.geometryBounds.center, over: .milliseconds(260))
        overlay.showClick(.left, count: 1)
      }
    }
  }
}
