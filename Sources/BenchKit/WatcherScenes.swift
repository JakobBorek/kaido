import CoreGraphics
import Foundation
import WingsuitCore
import WingsuitMocks

/// Render one frame at a time outside the measured interval. Frame zero establishes the baseline.
/// Start the expectation immediately after that frame and allow quiet time after the last input.
struct WatcherScene: Sendable {
  enum Outcome: Equatable, Sendable {
    case unchanged, expected, abort(UnexpectedChange.Reason)
  }

  enum Scene: String, CaseIterable, Sendable {
    case still, caret, clock, noise, video, spinner
    case button, selection, text, menu, page, switchApp, scrollUp, scrollDown
    case spinnerThenPage, buttonWithVideo, selectionWithCaret
    case dialog, sheet, permission, wrongApp, closed, navigation, promptDuringLoad
  }

  static let all = Scene.allCases.flatMap { scene in
    [WatcherScene(scene: scene, display: .macBook), WatcherScene(scene: scene, display: .external)]
  }

  let scene: Scene
  let display: DisplayInfo
  var id: String { "\(scene.rawValue)-\(display.id)" }

  var offsetsMS: [Int] {
    switch scene {
    case .caret: [0, 450, 900, 1350, 1800]
    case .selectionWithCaret: [0, 55, 505, 955, 1405]
    case .clock: [0, 1000, 2000, 3000]
    case .spinner, .spinnerThenPage, .promptDuringLoad: (0...16).map { $0 * 66 }
    case .video, .buttonWithVideo, .noise: (0...24).map { $0 * 33 }
    case .scrollUp, .scrollDown: (0...8).map { $0 * 33 }
    case .text: [0, 50, 120, 195, 280]
    default: [0, 50]
    }
  }

  var outcome: Outcome {
    switch scene {
    case .still, .caret, .clock, .noise, .video, .spinner: .unchanged
    case .dialog, .sheet: .abort(.dialog)
    case .permission, .promptDuringLoad: .abort(.systemPrompt)
    case .wrongApp: .abort(.appSwitched)
    case .closed: .abort(.windowClosed)
    case .navigation: .abort(.largeChange)
    default: .expected
    }
  }

  /// Incidental animation can continue after the last meaningful screen change.
  var lastChangeMS: Int? {
    guard outcome != .unchanged else { return nil }
    return offsetsMS[changeIndex]
  }

  private var changeIndex: Int {
    switch scene {
    case .buttonWithVideo: 6
    case .selectionWithCaret: 1
    default: offsetsMS.count - 1
    }
  }

  private var target: ScreenRect {
    ScreenRect(
      x: display.frame.minX + (display.isMain ? 215 : 1250),
      y: display.isMain ? 230 : 660, width: 168, height: 48)
  }

  private var panel: ScreenRect {
    ScreenRect(
      x: display.frame.center.x - 240, y: display.frame.center.y - 145,
      width: 480, height: 290)
  }

  private static let editor = AppInfo(bundleID: "test.editor", name: "Editor", pid: 1)
  private static let reader = AppInfo(bundleID: "test.reader", name: "Reader", pid: 2)

  var effect: ExpectedEffect {
    switch scene {
    case .button, .buttonWithVideo, .selection, .selectionWithCaret, .wrongApp, .closed,
      .navigation:
      ExpectedEffect(kind: .nearTarget, target: target)
    case .text, .dialog, .sheet: ExpectedEffect(kind: .textEntry, target: target)
    case .menu: ExpectedEffect(kind: .menu, target: target)
    case .page, .spinnerThenPage, .promptDuringLoad: ExpectedEffect(kind: .newContent)
    case .switchApp: ExpectedEffect(kind: .appSwitch, appBundleID: Self.reader.bundleID)
    case .scrollUp, .scrollDown: ExpectedEffect(kind: .scroll)
    case .permission: ExpectedEffect(kind: .anything)
    default: ExpectedEffect(kind: .nothing)
    }
  }

  func accessibility(at index: Int, origin: MonotonicTime) -> AXEvent? {
    let time = origin + .milliseconds(offsetsMS[index])
    if index == 0 { return AXEvent(kind: .appActivated, app: Self.editor, at: time) }
    guard index == changeIndex else { return nil }
    let kind: AXEvent.Kind
    let frame: ScreenRect
    switch scene {
    case .dialog: kind = .dialogCreated; frame = panel
    case .sheet: kind = .sheetCreated; frame = panel
    case .permission, .promptDuringLoad: kind = .systemPromptAppeared; frame = panel
    case .menu: kind = .menuOpened; frame = menu
    case .closed: kind = .windowClosed; frame = display.frame
    case .selection, .selectionWithCaret: kind = .selectionChanged; frame = target
    case .text: kind = .valueChanged; frame = target
    case .switchApp, .wrongApp: return AXEvent(kind: .appActivated, app: Self.reader, at: time)
    default: return nil
    }
    return AXEvent(kind: kind, app: Self.editor, frame: frame, at: time)
  }

  private var menu: ScreenRect {
    ScreenRect(x: target.x, y: target.maxY, width: 224, height: 240)
  }

  func frame(at index: Int, origin: MonotonicTime, size: PixelSize? = nil) -> Frame {
    SyntheticFrame.make(
      display: display, sequence: UInt64(index + 1),
      at: origin + .milliseconds(offsetsMS[index]), pixelSize: size ?? display.pixelSize
    ) { context in
      // Drawing uses global coordinates, including the display to the right of the main one.
      let screen = display.frame
      context.translateBy(x: -screen.minX, y: -screen.minY)
      func fill(_ gray: Double, _ rect: ScreenRect) {
        context.setFillColor(CGColor(gray: display.isMain ? gray : 1 - gray, alpha: 1))
        context.fill(rect.cgRect)
      }
      func box(_ gray: Double, _ x: Double, _ y: Double, _ w: Double, _ h: Double) {
        fill(gray, ScreenRect(x: x, y: y, width: w, height: h))
      }

      let changed = index >= changeIndex
      let offset = scene == .scrollUp ? index * 12 : scene == .scrollDown ? -index * 12 : 0
      fill(0.94, screen)
      for row in 0..<18 {
        let y = Double(130 + row * 43 + offset)
        box(0.65, screen.minX + 55, y, Double(75 + row * 31 % 102), 16)
        box(0.78, screen.minX + 320, y, Double(360 + row * 117 % 685), 22)
      }
      fill(0.84, target)
      switch scene {
      case .still: break
      case .caret, .selectionWithCaret:
        if index % 2 == 1 { box(0.1, target.maxX + 20, target.y, 3, 32) }
      case .clock:
        box(0.32, screen.maxX - 100, 8, 52, 16)
        box(0.15, screen.maxX - 42, 8, Double(6 + index * 3), 16)
      case .noise:
        context.setAlpha(0.012)
        for i in 0..<350 {
          box(
            0.1, screen.minX + Double((i * 137 + 53 * index) % 1470),
            Double((i * 47 + 13 * index) % 950), 4, 4)
        }
      case .video, .buttonWithVideo:
        box(0.16, screen.maxX - 290, 40, 260, 145)
        box(0.71, screen.maxX - 280 + Double(index * 7), 64, 64, 98)
      case .spinner, .spinnerThenPage, .promptDuringLoad:
        if scene == .spinner || !changed {
          let angle = Double(index) * Double.pi / 4
          box(0.1, screen.center.x + cos(angle) * 18, 110 + sin(angle) * 18, 14, 14)
        }
      case .text: box(0.15, target.x + 8, target.y + 13, Double(index * 28), 21)
      default: break
      }
      guard changed else { return }
      switch scene {
      case .button, .buttonWithVideo: fill(0.16, target)
      case .selection, .selectionWithCaret:
        box(0.36, target.x - 60, target.y, target.width + 140, target.height)
      case .menu:
        fill(0.26, menu)
        for i in 0..<6 { box(0.84, menu.x + 10, menu.y + Double(38 * i + 12), 165, 16) }
      case .page, .spinnerThenPage, .navigation, .switchApp, .wrongApp:
        fill(0.15, screen)
        for i in 0..<6 { box(0.84, screen.minX + 80, Double(120 * i + 90), 850, 78) }
      case .closed: fill(0.5, screen)
      case .dialog, .sheet, .permission, .promptDuringLoad:
        fill(0.25, panel)
        box(0.92, panel.x + 28, panel.y + 38, 290, 26)
        box(0.8, panel.maxX - 116, panel.maxY - 54, 95, 32)
      default: break
      }
    }
  }
}
