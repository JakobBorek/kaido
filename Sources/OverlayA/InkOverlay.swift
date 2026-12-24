import AppKit
import QuartzCore
import SwiftUI
import WingsuitCore

/// The overlay drawn with Core Animation: marks, the agent's cursor, captions and the review target.
///
/// Every movement is handed over as a finished animation, so nothing runs in this process while the
/// screen changes, and nothing runs anywhere while it doesn't.
@MainActor
public final class InkOverlay: OverlayPresenting {
  public var onUserDismiss: ((AnnotationID) -> Void)?

  let time: any OverlayTime
  private let pointer: any PointerWatching
  /// Tests work with windows that never come on screen.
  private let showsWindows: Bool
  private let readOptions: @MainActor () -> DisplayOptions
  private(set) var options: DisplayOptions
  private var optionsObserver: (any NSObjectProtocol)?

  private var displays: [DisplayInfo] = []
  /// Where each display was last, also while it's unplugged. Its marks still use those coordinates.
  private var lastFrames: [DisplayID: ScreenRect] = [:]
  private(set) var screens: [DisplayID: OverlayScreen] = [:]
  private(set) var marks: [Mark] = []

  private var mode = AgentCursorMode.hidden
  /// The agent has pointed at something since it started. Until then there's no cursor to show: it would
  /// sit next to the user's own and mean nothing.
  private var hasPointed = false
  private var glide: Glide?
  private var typing: GlassPiece?
  private var driving: GlassPiece?
  private var caption: (piece: GlassPiece, text: String, rect: ScreenRect?)?
  private var review: (rect: ScreenRect, outlines: [ReviewOutline])?
  private var hoverEnd: Task<Void, Never>?
  private var hovered: AnnotationID?

  public convenience init() {
    self.init(
      time: SystemTime(), pointer: SystemPointer(), showsWindows: true,
      options: {
        let workspace = NSWorkspace.shared
        return DisplayOptions(
          reduceMotion: workspace.accessibilityDisplayShouldReduceMotion,
          reduceTransparency: workspace.accessibilityDisplayShouldReduceTransparency,
          increaseContrast: workspace.accessibilityDisplayShouldIncreaseContrast)
      })
  }

  init(
    time: any OverlayTime, pointer: any PointerWatching, showsWindows: Bool,
    options: @escaping @MainActor () -> DisplayOptions
  ) {
    self.time = time
    self.pointer = pointer
    self.showsWindows = showsWindows
    readOptions = options
    self.options = options()
    optionsObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil,
      queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.optionsChanged() }
    }
  }

  isolated deinit {
    if let optionsObserver { NSWorkspace.shared.notificationCenter.removeObserver(optionsObserver) }
    pointer.onMove = nil
    hoverEnd?.cancel()
    for mark in marks { mark.dismiss?.orderOut(nil) }
    for screen in screens.values { screen.close() }
  }

  // MARK: Displays

  public func configure(displays new: [DisplayInfo]) {
    guard new != displays || screens.isEmpty else { return }
    let old = displays
    displays = new
    let height = (new.first { $0.isMain } ?? new.first)?.frame.height ?? 0
    for display in old where !new.contains(display) {
      screens.removeValue(forKey: display.id)?.close()
    }
    let oldHeight = (old.first { $0.isMain } ?? old.first)?.frame.height
    for display in new where screens[display.id] == nil || oldHeight != height {
      screens.removeValue(forKey: display.id)?.close()
      let screen = OverlayScreen(display, mainHeight: height, isVisible: showsWindows)
      screens[display.id] = screen
      screen.content.marks = { [weak self] in self?.accessibilityMarks(on: display.id) ?? [] }
      screen.content.onAppearanceChange = { [weak self, weak screen] in
        guard let self, let screen else { return }
        for mark in self.marks where mark.annotation.displayID == display.id {
          mark.applyStyle(self.options, isDark: screen.isDark, animated: false)
        }
      }
      if let before = lastFrames[display.id] { follow(display, movedFrom: before) }
      lastFrames[display.id] = display.frame
      for mark in marks where mark.annotation.displayID == display.id {
        mark.withdrawDismiss()
        show(mark, on: screen, drawing: false)
      }
    }
    restoreCursor()
    if let caption { showCaption(caption.text, near: caption.rect) }
    if let review { highlightReviewTarget(review.rect) }
    watchPointer()
  }

  /// Marks belong to their display. When it moves in the arrangement, they move along.
  private func follow(_ display: DisplayInfo, movedFrom old: ScreenRect) {
    let (dx, dy) = (display.frame.minX - old.minX, display.frame.minY - old.minY)
    guard dx != 0 || dy != 0 else { return }
    for mark in marks where mark.annotation.displayID == display.id {
      mark.annotation.geometry = mark.annotation.geometry.moved(dx: dx, dy: dy)
      mark.annotation.transform = mark.annotation.transform.carried(dx: dx, dy: dy)
    }
  }

  public func tearDown() {
    pointer.onMove = nil
    hoverEnd?.cancel()
    hovered = nil
    for mark in marks { mark.dismiss?.orderOut(nil) }
    marks = []
    for screen in screens.values { screen.close() }
    screens = [:]
    displays = []
    lastFrames = [:]
    (caption, review, typing, driving, glide) = (nil, nil, nil, nil, nil)
    mode = .hidden
  }

  /// The display a mark says it's on, else the one it lies on, else the main one.
  private func home(of annotation: Annotation) -> DisplayInfo? {
    let middle = annotation.geometryBounds.center
    return displays.first { $0.id == annotation.displayID }
      ?? displays.first { $0.frame.contains(middle) } ?? displays.first { $0.isMain }
      ?? displays.first
  }

  // MARK: Marks

  /// Marks on displays that are unplugged right now come back with them.
  public var annotations: [Annotation] {
    marks.map(\.annotation).filter { screens.isEmpty || screens[$0.displayID] != nil }
  }

  public func add(_ annotations: [Annotation]) {
    let now = time.now
    var next = now
    var fresh: [Mark] = []
    for var annotation in annotations {
      if let display = home(of: annotation) { annotation.displayID = display.id }
      if let old = marks.first(where: { $0.annotation.id == annotation.id }) {
        if old.annotation.hasSameShape(as: annotation) {
          // The same mark again: at most its colours change. It isn't drawn a second time.
          old.annotation = annotation
          old.applyStyle(options, animated: true)
          continue
        }
        marks.removeAll { $0 === old }
        fresh.removeAll { $0 === old }
        erase(old, at: now)
      }
      let mark = Mark(annotation, options: options)
      marks.append(mark)
      fresh.append(mark)
    }
    for mark in fresh {
      mark.begin = next
      mark.end = next
      if let screen = screens[mark.annotation.displayID] { show(mark, on: screen, drawing: true) }
      // The next mark starts when this one is done, but nobody should wait for a long one.
      if !options.reduceMotion { next = min(mark.end, next + 0.28) }
    }
    marksChanged()
  }

  /// Lays a mark out and puts it on a screen.
  private func show(_ mark: Mark, on screen: OverlayScreen, drawing: Bool) {
    let id = mark.annotation.id
    let isPencil = mark.annotation.kind == .pencil
    let taken = isPencil ? handwriting(on: screen, except: id) : obstacles(on: screen, except: id)
    mark.layOut(on: screen, obstacles: taken, time: time)
    let draws = drawing && !options.reduceMotion
    if let badge = mark.badge {
      mark.end = mark.begin + (options.reduceMotion ? 0.15 : DesignTokens.Motion.springResponse)
      if draws, mark.begin > time.now {
        Task { [time, begin = mark.begin, weak self, weak screen] in
          await time.sleep(until: begin)
          guard let self, let screen, self.marks.contains(where: { $0.badge === badge }) else {
            return
          }
          badge.enter(in: screen.glass)
        }
      } else {
        badge.enter(in: screen.glass)
      }
      return
    }
    guard let layer = mark.layer, let art = mark.art else { return }
    MarkLayer.still { screen.ink.addSublayer(layer.root) }
    if let spatial = mark.spatial {
      guard drawing else { return }
      mark.end = mark.begin + 0.35
      layer.appear(at: mark.begin)
      if draws { spatial.enter(at: mark.begin) }
    } else if let picture = mark.picture {
      guard drawing else { return }
      mark.end = mark.begin + (draws ? 0.8 : 0.15)
      Task { [time, begin = mark.begin] in
        // Nothing to uncover before it's painted.
        MarkLayer.still { picture.layer.isHidden = true }
        await picture.waitUntilPainted()
        MarkLayer.still { picture.layer.isHidden = false }
        let start = max(begin, time.now)
        if draws { picture.enter(at: start, lasting: 0.8) } else { layer.appear(at: start) }
      }
    } else if draws {
      mark.end = mark.begin + art.duration
      layer.draw(from: mark.begin)
      Task { [time, end = mark.end] in
        await time.sleep(until: end + 0.05)
        layer.settle()
      }
    } else if drawing {
      mark.end = mark.begin + 0.15
      layer.appear(at: mark.begin)
    }
  }

  private func handwriting(on screen: OverlayScreen, except id: AnnotationID) -> [CGRect] {
    marks.filter {
      $0.annotation.kind == .pencil && $0.annotation.displayID == screen.display.id
        && $0.annotation.id != id
    }.compactMap { $0.art?.bounds }
  }

  /// What text on this display has to keep clear of.
  private func obstacles(on screen: OverlayScreen, except id: AnnotationID) -> [CGRect] {
    marks.filter { $0.annotation.displayID == screen.display.id && $0.annotation.id != id }
      .flatMap { mark -> [CGRect] in
        if mark.annotation.isText {
          return mark.art.map { [$0.bounds.insetBy(dx: -4, dy: -4)] } ?? []
        }
        if let badge = mark.badgeFrame { return [badge.insetBy(dx: -4, dy: -4)] }
        return Placement.obstacles(
          for: mark.annotation.kind,
          geometry: LocalGeometry(mark.annotation.placedGeometry, on: screen.display.frame),
          on: screen.display.frame.cgRect.size)
      }
  }

  public func remove(_ ids: [AnnotationID]?) {
    let now = time.now
    let chosen = ids.map(Set.init)
    let gone = marks.filter { chosen?.contains($0.annotation.id) ?? true }
    marks.removeAll { chosen?.contains($0.annotation.id) ?? true }
    for mark in gone { erase(mark, at: now) }
    marksChanged()
  }

  private func erase(_ mark: Mark, at now: Double) {
    mark.withdrawDismiss()
    if hovered == mark.annotation.id { hovered = nil }
    mark.badge?.leave()
    mark.spatial?.stop()
    guard let layer = mark.layer, let art = mark.art else { return }
    if options.reduceMotion || mark.spatial != nil {
      layer.disappear(at: now)
    } else {
      layer.erase(drawnFor: min(max(0, now - mark.begin), art.duration), start: now)
    }
    Task { [time] in
      await time.sleep(until: now + DesignTokens.Ink.eraseDuration)
      layer.root.removeFromSuperlayer()
    }
  }

  public func restyle(
    _ ids: [AnnotationID]?, color: AnnotationColor?, background: AnnotationColor?
  ) {
    let chosen = ids.map(Set.init)
    for mark in marks where chosen?.contains(mark.annotation.id) ?? true {
      if let color {
        mark.annotation.color = color
        mark.hasOwnColor = true
      }
      if let background { mark.annotation.background = background }
      mark.applyStyle(options, animated: !options.reduceMotion)
    }
  }

  public func transform(_ changes: [AnnotationID: DrawingTransform]) {
    for mark in marks {
      guard let new = changes[mark.annotation.id], new != mark.annotation.transform else {
        continue
      }
      // Its X would stay behind. It comes back with the pointer.
      mark.dismiss?.withdraw()
      if let screen = screens[mark.annotation.displayID] {
        mark.glide(to: new, on: screen, animated: !options.reduceMotion)
      } else {
        mark.annotation.transform = new
      }
    }
    marksChanged()
  }

  public func fly(_ ids: [AnnotationID], around middle: ScreenPoint, _ flight: Flight) {
    // Sixty a second, and no more pictures than a long flight needs.
    let places =
      options.reduceMotion
      ? Array(flight.places(2).suffix(1))
      : flight.places(min(900, max(2, Int(flight.seconds * 60))))
    let steps = places.map { place in
      DrawingTransform(
        around: middle, degrees: place.degrees, dx: place.center.x - middle.x,
        dy: place.center.y - middle.y)
    }
    for mark in marks where ids.contains(mark.annotation.id) {
      mark.dismiss?.withdraw()
      guard let screen = screens[mark.annotation.displayID] else { continue }
      mark.fly(steps, seconds: flight.seconds, repeats: flight.repeats, on: screen)
    }
    marksChanged()
  }

  public func reshape(_ models: [AnnotationID: SpatialModel]) {
    for mark in marks { if let new = models[mark.annotation.id] { mark.reshape(new) } }
  }

  public func waitUntilDrawn() async {
    while let end = marks.map(\.end).max(), end > time.now, !Task.isCancelled {
      await time.sleep(until: end)
    }
  }

  private func marksChanged() {
    watchPointer()
    for screen in screens.values {
      NSAccessibility.post(element: screen.content, notification: .layoutChanged)
    }
  }

  private func optionsChanged() {
    let new = readOptions()
    guard new != options else { return }
    options = new
    for mark in marks { mark.applyStyle(options, animated: false) }
    if let caption { showCaption(caption.text, near: caption.rect) }
    if let review { highlightReviewTarget(review.rect) }
  }

  // MARK: Hovering

  private func watchPointer() {
    let needed = !screens.isEmpty && (!marks.isEmpty || mode == .userDriving)
    if !needed {
      pointer.onMove = nil
    } else if pointer.onMove == nil {
      pointer.onMove = { [weak self] in self?.pointerMoved(to: $0) }
    }
  }

  private func pointerMoved(to point: ScreenPoint) {
    if mode == .userDriving { moveDrivingPill(to: point) }
    guard !marks.isEmpty else { return }
    if let hovered, let mark = marks.first(where: { $0.annotation.id == hovered }),
      let screen = screens[mark.annotation.displayID]
    {
      if mark.isHeld(by: screen.local(point)) {
        hoverEnd?.cancel()
        hoverEnd = nil
        return
      }
      if hoverEnd == nil {
        // A moment to find the way from the mark to its X.
        hoverEnd = Task { [weak self, time] in
          await time.sleep(until: time.now + 0.35)
          if !Task.isCancelled { self?.endHover() }
        }
      }
    }
    let under = marks.last { mark in
      guard let screen = screens[mark.annotation.displayID],
        screen.display.frame.contains(point)
      else { return false }
      return mark.isTouched(by: screen.local(point))
    }
    guard let under, under.annotation.id != hovered else { return }
    endHover()
    hover(over: under.annotation.id)
  }

  private func hover(over id: AnnotationID) {
    guard let mark = marks.first(where: { $0.annotation.id == id }),
      let screen = screens[mark.annotation.displayID]
    else { return }
    hovered = id
    let panel =
      mark.dismiss
      ?? DismissPanel(
        label: "Remove \(mark.annotation.spokenName)", options: options
      ) { [weak self] in self?.userDismissed(id) }
    mark.dismiss = panel
    let height = (displays.first { $0.isMain } ?? displays.first)?.frame.height ?? 0
    let frame = screen.global(mark.dismissFrame(on: screen))
    panel.offer(at: frame.appKitRect(mainDisplayHeight: height), isVisible: showsWindows)
  }

  private func endHover() {
    hoverEnd?.cancel()
    hoverEnd = nil
    guard let hovered else { return }
    self.hovered = nil
    marks.first { $0.annotation.id == hovered }?.dismiss?.withdraw()
  }

  func userDismissed(_ id: AnnotationID) {
    guard marks.contains(where: { $0.annotation.id == id }) else { return }
    remove([id])
    onUserDismiss?(id)
  }

  /// The agent is about to click here. Its click belongs to what's below, not to an X.
  private func stepAside(for point: ScreenPoint) {
    guard let hovered, let mark = marks.first(where: { $0.annotation.id == hovered }),
      let screen = screens[mark.annotation.displayID],
      mark.dismissFrame(on: screen).insetBy(dx: -4, dy: -4).contains(screen.local(point))
    else { return }
    endHover()
    mark.dismiss?.orderOut(nil)
  }

  // MARK: VoiceOver

  func accessibilityMarks(on display: DisplayID) -> [NSAccessibilityElement] {
    guard let screen = screens[display] else { return [] }
    let height = (displays.first { $0.isMain } ?? displays.first)?.frame.height ?? 0
    return marks.filter { $0.annotation.displayID == display }.map { mark in
      let element = NSAccessibilityElement()
      element.setAccessibilityRole(.image)
      element.setAccessibilityLabel(mark.annotation.spokenName)
      element.setAccessibilityParent(screen.content)
      element.setAccessibilityFrame(
        screen.global(mark.visibleBounds).appKitRect(mainDisplayHeight: height))
      let id = mark.annotation.id
      element.setAccessibilityCustomActions([
        NSAccessibilityCustomAction(name: "Remove") { [weak self] in
          self?.userDismissed(id)
          return true
        }
      ])
      return element
    }
  }

  // MARK: Review and captions

  public func highlightReviewTarget(_ rect: ScreenRect?) {
    if let review {
      for outline in review.outlines { outline.leave() }
      self.review = nil
    }
    guard let rect else { return }
    let outlines = screens.values
      .filter { $0.display.frame.intersects(rect.insetBy(-6)) }
      .map { screen in
        let outline = ReviewOutline(
          around: screen.local(rect), options: options, scale: screen.display.scale)
        MarkLayer.still { screen.ink.addSublayer(outline.root) }
        outline.root.zPosition = 1
        return outline
      }
    review = (rect, outlines)
  }

  public func showCaption(_ text: String?, near rect: ScreenRect?) {
    caption?.piece.leave()
    caption = nil
    guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    let display =
      rect.flatMap { rect in displays.first { $0.frame.contains(rect.center) } }
      ?? displays.first { $0.isMain } ?? displays.first
    guard let display, let screen = screens[display.id] else { return }
    let piece = GlassPiece(options: options)
    piece.set(CaptionFace(text: text, options: options), width: CaptionFace.width)
    let area = screen.textArea
    let target =
      rect.map(screen.local)
      ?? CGRect(x: area.midX, y: area.maxY - piece.size.height, width: 0, height: 0)
    piece.move(
      to: Placement.caption(
        size: piece.size, about: target, in: area,
        avoiding: obstacles(on: screen, except: AnnotationID(rawValue: ""))))
    piece.enter(in: screen.glass)
    caption = (piece, text, rect)
  }

  var captionFrame: CGRect? {
    caption.map { $0.piece.host.frame.insetBy(dx: GlassPiece.margin, dy: GlassPiece.margin) }
  }

  // MARK: Cursor

  public var location: ScreenPoint? { glide.map { ScreenPoint($0.target) } }

  /// Where the cursor is at this moment, on its way or not.
  var currentPosition: CGPoint? { glide?.position(at: time.now) }

  public func setMode(_ mode: AgentCursorMode) {
    guard mode != self.mode else { return }
    self.mode = mode
    if mode == .hidden { hasPointed = false }
    showMode()
    if mode == .userDriving {
      showDrivingPill()
    } else {
      driving?.leave()
      driving = nil
    }
    if mode == .hidden || mode == .userDriving { showTyping(nil) }
    watchPointer()
  }

  private func showMode() {
    let opacity: Float =
      switch mode {
      case .hidden: 0
      case .idle, .acting: hasPointed ? 1 : 0
      case .userDriving: Float(DesignTokens.Cursor.fadedOpacity)
      }
    for screen in screens.values {
      // Giving way has to be felt at once.
      screen.cursor.fade(to: opacity, duration: mode == .userDriving ? 0.09 : 0.15)
      screen.cursor.setActing(mode == .acting)
    }
  }

  private func restoreCursor() {
    if let glide {
      for screen in screens.values {
        screen.cursor.place(at: screen.local(ScreenPoint(glide.target)))
      }
    }
    showMode()
  }

  public func glide(to point: ScreenPoint, over duration: Duration) async {
    stepAside(for: point)
    typing?.leave()
    typing = nil
    let now = time.now
    let isFirst = !hasPointed
    guard
      let current = (isFirst ? pointer.location?.cgPoint : glide?.position(at: now))
        ?? pointer.location?.cgPoint,
      !options.reduceMotion, duration > .zero,
      current.distance(to: point.cgPoint) > 0.5
    else { return place(at: point) }
    var way = isFirst ? Glide(at: current) : glide ?? Glide(at: current)
    way.turn(to: point.cgPoint, at: now, over: duration.seconds)
    glide = way
    for screen in screens.values {
      let origin = screen.display.frame
      screen.cursor.follow(way, from: now, offset: CGVector(dx: -origin.minX, dy: -origin.minY))
    }
    startPointing()
    await time.sleep(until: way.end)
  }

  private func startPointing() {
    guard !hasPointed else { return }
    hasPointed = true
    showMode()
  }

  public func place(at point: ScreenPoint) {
    stepAside(for: point)
    glide = Glide(at: point.cgPoint)
    for screen in screens.values { screen.cursor.place(at: screen.local(point)) }
    startPointing()
  }

  private var cursorScreen: OverlayScreen? {
    guard let location else { return nil }
    return screens.values.first { $0.display.frame.contains(location) }
  }

  public func showClick(_ button: MouseButton, count: Int) {
    cursorScreen?.cursor.click(
      button, count: count, start: time.now, reduceMotion: options.reduceMotion)
  }

  public func showScroll(_ direction: ScrollDirection) {
    cursorScreen?.cursor.scroll(direction, start: time.now, reduceMotion: options.reduceMotion)
  }

  public func showTyping(_ text: String?) {
    guard let text, !text.isEmpty, let location, let screen = cursorScreen else {
      typing?.leave()
      typing = nil
      return
    }
    let piece = typing ?? GlassPiece(options: options, anchor: .topLeading)
    piece.set(TypingFace(text: text, options: options), width: 400)
    piece.move(to: beside(screen.local(location), piece.size, on: screen))
    if typing == nil { piece.enter(in: screen.glass) }
    typing = piece
  }

  private func showDrivingPill() {
    guard let point = pointer.location else { return }
    let piece = GlassPiece(options: options, anchor: .topLeading)
    piece.set(DrivingFace(options: options))
    driving = piece
    moveDrivingPill(to: point)
  }

  private func moveDrivingPill(to point: ScreenPoint) {
    guard let driving,
      let screen = screens.values.first(where: { $0.display.frame.contains(point) })
    else { return }
    driving.move(to: beside(screen.local(point), driving.size, on: screen))
    if driving.host.superview !== screen.glass { driving.enter(in: screen.glass) }
  }

  /// Below and right of a pointer, or on its other side at the display's edge.
  private func beside(_ point: CGPoint, _ size: CGSize, on screen: OverlayScreen) -> CGPoint {
    let area = CGRect(origin: .zero, size: screen.display.frame.cgRect.size).insetBy(dx: 6, dy: 6)
    var origin = CGPoint(x: point.x + 20, y: point.y + 26)
    if origin.x + size.width > area.maxX { origin.x = point.x - 10 - size.width }
    if origin.y + size.height > area.maxY { origin.y = point.y - 10 - size.height }
    return Placement.clamp(origin, size: size, to: area)
  }
}
