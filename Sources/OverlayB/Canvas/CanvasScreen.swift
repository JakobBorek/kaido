import AppKit
import QuartzCore
import WingsuitCore

/// The overlay on one display: a window that lets everything through, and the renderer in it.
///
/// From back to front: ink, 3D objects, glass, and the agent's cursor with the review frame.
@MainActor
final class CanvasScreen {
  let window: SheetWindow
  let display: DisplayInfo
  let root: SheetView
  private let glass = FlippedView()
  private let inkPlane: TilePlane
  private let topPlane: TilePlane
  /// 3D objects, each on a layer of its own. In front of the ink, behind the glass.
  private let objects = CALayer()
  private(set) var ink: [any Sprite] = []
  private(set) var top: [any Sprite] = []
  private(set) var plates: [Plate] = []
  private let pump: any FramePumping
  private let time: any Timekeeping
  /// How long this process worked on the last frame, for the bench.
  var onCost: ((Double) -> Void)?

  init(
    _ display: DisplayInfo, mainHeight: Double, isShown: Bool, time: any Timekeeping,
    pump makePump: (NSView) -> any FramePumping
  ) {
    self.display = display
    self.time = time
    let frame = display.frame.appKitRect(mainDisplayHeight: mainHeight)
    let size = frame.size
    window = SheetWindow(frame: frame)
    root = SheetView(frame: CGRect(origin: .zero, size: size))
    inkPlane = TilePlane(size: size, scale: display.scale)
    topPlane = TilePlane(size: size, scale: display.scale)
    let (back, front) = (NSView(frame: root.bounds), NSView(frame: root.bounds))
    glass.frame = root.bounds
    for (view, plane) in [(back, inkPlane), (front, topPlane)] {
      view.layer = CALayer()
      view.wantsLayer = true
      view.layer?.addSublayer(plane.root)
    }
    objects.frame = root.bounds
    back.layer?.addSublayer(objects)
    for view in [back, glass, front] { root.addSubview(view) }
    window.contentView = root
    pump = makePump(root)
    pump.onFrame = { [weak self] in self?.drawFrame(for: $0) }
    if isShown { window.orderFrontRegardless() }
  }

  func close() {
    pump.pace = nil
    pump.invalidate()
    window.orderOut(nil)
    window.close()
  }

  // MARK: Contents

  func add(_ sprite: any Sprite, onTop: Bool = false) {
    if onTop { top.append(sprite) } else { ink.append(sprite) }
    wake()
  }

  func add(_ object: ObjectSprite) {
    objects.addSublayer(object.layer)
    ink.append(object)
    wake()
  }

  func add(_ plate: Plate) {
    plates.append(plate)
    glass.addSubview(plate.view)
    wake()
  }

  func wake() { if !isStopped { pump.pace = .full } }

  private var isStopped = false
  /// Keeps the picture as it is, for photographs.
  func stopFrames() {
    isStopped = true
    pump.pace = nil
  }

  // MARK: Frames

  func drawFrame(for now: Double) {
    let begun = CACurrentMediaTime()
    let changedInk = ink.flatMap { $0.changes(until: now) }
    let changedTop = top.flatMap { $0.changes(until: now) }
    ink.removeAll { $0.isOver(at: now) }
    top.removeAll { $0.isOver(at: now) }
    draw(ink, changedInk, on: inkPlane)
    draw(top, changedTop, on: topPlane)
    for plate in plates {
      plate.update(at: now)
      if plate.isOver(at: now) { plate.view.removeFromSuperview() }
    }
    plates.removeAll { $0.isOver(at: now) }
    let pace =
      ((ink + top).compactMap { $0.pace(at: now) } + plates.compactMap { $0.pace(at: now) })
      .max()
    if pace == nil {
      inkPlane.rest()
      topPlane.rest()
    }
    pump.pace = pace
    onCost?(CACurrentMediaTime() - begun)
  }

  private func draw(_ sprites: [any Sprite], _ areas: [CGRect], on plane: TilePlane) {
    guard !areas.isEmpty else { return }
    plane.redraw(areas) { context, clip in
      var isUsed = false
      for sprite in sprites {
        context.saveGState()
        if sprite.draw(in: context, clip: clip) { isUsed = true }
        context.restoreGState()
      }
      return isUsed
    }
  }

  var isResting: Bool { pump.pace == nil }
  var tileCount: Int { inkPlane.count + topPlane.count }
  var redrawnTiles: Int { inkPlane.redrawn + topPlane.redrawn }

  // MARK: Places

  var origin: Vector { Vector(display.frame.minX, display.frame.minY) }
  var bounds: CGRect { CGRect(origin: .zero, size: display.frame.cgRect.size) }

  /// Where words may be: not under the menu bar or the Dock.
  var page: CGRect {
    let visible = display.visibleFrame.intersection(display.frame) ?? display.frame
    return CGRect(
      x: visible.minX - display.frame.minX, y: visible.minY - display.frame.minY,
      width: visible.width, height: visible.height
    ).insetBy(dx: 8, dy: 8)
  }

  func local(_ rect: ScreenRect) -> CGRect {
    rect.cgRect.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
  }

  func local(_ point: ScreenPoint) -> Vector { Vector(point.x, point.y) - origin }

  func global(_ rect: CGRect) -> ScreenRect {
    ScreenRect(rect.offsetBy(dx: display.frame.minX, dy: display.frame.minY))
  }
}

/// Transparent, above everything, and invisible to clicks and the keyboard.
final class SheetWindow: NSPanel {
  init(frame: CGRect, takesClicks: Bool = false) {
    super.init(
      contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: takesClicks)
    isFloatingPanel = true
    level =
      takesClicks
      ? NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1) : .screenSaver
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    ignoresMouseEvents = !takesClicks
    isOpaque = false
    backgroundColor = .clear
    hasShadow = false
    hidesOnDeactivate = false
    isReleasedWhenClosed = false
    isExcludedFromWindowsMenu = true
    animationBehavior = .none
    title = "\(AppIdentity.name) Overlay"
    setAccessibilityLabel("Marks on screen")
    setFrame(frame, display: false)
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
  /// The menu bar's area belongs to the overlay too.
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    frameRect
  }
}

/// Reads the marks out to VoiceOver, which can't see pictures.
final class SheetView: NSView {
  var describe: () -> [NSAccessibilityElement] = { [] }
  override func isAccessibilityElement() -> Bool { false }
  override func accessibilityChildren() -> [Any]? { describe() }
}

final class FlippedView: NSView {
  override var isFlipped: Bool { true }
}
