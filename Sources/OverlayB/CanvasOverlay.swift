import AppKit
import WingsuitCore

/// The overlay drawn by one renderer of its own: a simulated pen, letters, cursor and review frame on
/// a canvas of tiles.
///
/// Everything on the canvas is a function of time. A display link asks for frames only while
/// something moves.
@MainActor
public final class CanvasOverlay: OverlayPresenting {
  public var onUserDismiss: ((AnnotationID) -> Void)?

  private let time: any Timekeeping
  private let user: any PointerFollowing
  private let makePump: (NSView) -> any FramePumping
  private let showsWindows: Bool
  private let readComfort: () -> Comfort
  private(set) var comfort: Comfort
  private var comfortObserver: (any NSObjectProtocol)?

  private var displays: [DisplayInfo] = []
  /// Where each display was last, also while it's unplugged. Its marks still use those coordinates.
  private var lastFrames: [DisplayID: ScreenRect] = [:]
  private(set) var screens: [DisplayID: CanvasScreen] = [:]
  private(set) var entries: [Entry] = []

  private var mode = AgentCursorMode.hidden
  private(set) var pointer: AgentPointer?
  private var typing: (plate: Plate, screen: CanvasScreen)?
  private var driving: (plate: Plate, screen: CanvasScreen)?
  private(set) var caption: (plate: Plate, text: String, rect: ScreenRect?)?
  private var review: (rect: ScreenRect, sprites: [(ReviewSprite, CanvasScreen)])?
  private var hovered: Entry?
  private var farewell: Task<Void, Never>?

  public convenience init() {
    self.init(
      time: HostTime(), user: UserPointer(), showsWindows: true, pump: { DisplayPump(view: $0) },
      comfort: {
        let system = NSWorkspace.shared
        return Comfort(
          reduceMotion: system.accessibilityDisplayShouldReduceMotion,
          reduceTransparency: system.accessibilityDisplayShouldReduceTransparency,
          increaseContrast: system.accessibilityDisplayShouldIncreaseContrast)
      })
  }

  init(
    time: any Timekeeping, user: any PointerFollowing, showsWindows: Bool,
    pump: @escaping (NSView) -> any FramePumping, comfort: @escaping () -> Comfort
  ) {
    self.time = time
    self.user = user
    self.showsWindows = showsWindows
    makePump = pump
    readComfort = comfort
    self.comfort = comfort()
    comfortObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil,
      queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.comfortChanged() }
    }
  }

  isolated deinit {
    if let comfortObserver { NSWorkspace.shared.notificationCenter.removeObserver(comfortObserver) }
    user.follower = nil
    farewell?.cancel()
    for entry in entries { entry.button?.window.orderOut(nil) }
    for screen in screens.values { screen.close() }
  }

  private var mainHeight: Double {
    (displays.first { $0.isMain } ?? displays.first)?.frame.height ?? 0
  }

  // MARK: Displays

  public func configure(displays new: [DisplayInfo]) {
    guard new != displays || screens.isEmpty else { return }
    let (old, oldHeight) = (displays, mainHeight)
    displays = new
    let isShifted = mainHeight != oldHeight
    for display in old where isShifted || !new.contains(display) {
      screens.removeValue(forKey: display.id)?.close()
    }
    for display in new where screens[display.id] == nil {
      if let before = lastFrames[display.id] { carry(display, from: before) }
      lastFrames[display.id] = display.frame
      open(display)
    }
    if let caption { showCaption(caption.text, near: caption.rect) }
    if let review { highlightReviewTarget(review.rect) }
    if mode == .userDriving { showDriving() }
    followUser()
  }

  private func open(_ display: DisplayInfo) {
    let screen = CanvasScreen(
      display, mainHeight: mainHeight, isShown: showsWindows, time: time, pump: makePump)
    screens[display.id] = screen
    screen.root.describe = { [weak self] in self?.descriptions(on: display.id) ?? [] }
    // What was there before is simply there again, without being drawn a second time.
    for entry in entries where entry.annotation.displayID == display.id {
      entry.button?.hide()
      entry.begin = -.greatestFiniteMagnitude
      place(entry, on: screen)
    }
    if let pointer { showPointer(pointer, on: screen) }
  }

  /// A display moved in the arrangement takes its marks along.
  private func carry(_ display: DisplayInfo, from before: ScreenRect) {
    let (dx, dy) = (display.frame.minX - before.minX, display.frame.minY - before.minY)
    guard dx != 0 || dy != 0 else { return }
    func moved(_ point: ScreenPoint) -> ScreenPoint {
      ScreenPoint(x: point.x + dx, y: point.y + dy)
    }
    for entry in entries where entry.annotation.displayID == display.id {
      entry.annotation.transform = entry.annotation.transform.carried(dx: dx, dy: dy)
      switch entry.annotation.geometry {
      case .rect(let rect):
        entry.annotation.geometry = .rect(
          ScreenRect(x: rect.x + dx, y: rect.y + dy, width: rect.width, height: rect.height))
      case .line(let from, let to):
        entry.annotation.geometry = .line(from: moved(from), to: moved(to))
      case .path(let points): entry.annotation.geometry = .path(points.map(moved))
      case .anchor(let point): entry.annotation.geometry = .anchor(moved(point))
      }
    }
  }

  public func tearDown() {
    user.follower = nil
    farewell?.cancel()
    farewell = nil
    hovered = nil
    for entry in entries { entry.button?.window.orderOut(nil) }
    entries = []
    for screen in screens.values { screen.close() }
    screens = [:]
    displays = []
    lastFrames = [:]
    (pointer, typing, driving, caption, review) = (nil, nil, nil, nil, nil)
    mode = .hidden
  }

  private func screen(at point: ScreenPoint) -> CanvasScreen? {
    screens.values.first { $0.display.frame.contains(point) }
  }

  // MARK: Marks

  /// Without those on a display that's unplugged. They return with it.
  public var annotations: [Annotation] {
    entries.map(\.annotation).filter { screens.isEmpty || screens[$0.displayID] != nil }
  }

  public func add(_ annotations: [Annotation]) {
    let now = time.now
    var new: [Entry] = []
    for var annotation in annotations {
      if !displays.contains(where: { $0.id == annotation.displayID }),
        let home = displays.first(where: { $0.frame.contains(annotation.geometryBounds.center) })
          ?? displays.first(where: \.isMain) ?? displays.first
      {
        annotation.displayID = home.id
      }
      if let old = entries.first(where: { $0.annotation.id == annotation.id }) {
        var recolored = old.annotation
        recolored.color = annotation.color
        recolored.background = annotation.background
        recolored.taskID = annotation.taskID
        if recolored == annotation {
          // Nothing but perhaps the colour is new, so it isn't drawn again.
          old.annotation = annotation
          refresh(old, animated: true)
          continue
        }
        entries.removeAll { $0 === old }
        new.removeAll { $0 === old }
        erase(old, at: now)
      }
      let entry = Entry(annotation)
      entries.append(entry)
      new.append(entry)
    }
    // Shapes first, so words can keep clear of them. The drawing order stays as given.
    for entry in new.filter({ !$0.isWriting }) + new.filter(\.isWriting) {
      if let screen = screens[entry.annotation.displayID] { prepare(entry, on: screen) }
    }
    var start = now
    for entry in new {
      entry.begin = start
      if let screen = screens[entry.annotation.displayID] { place(entry, on: screen) }
      if !comfort.reduceMotion { start = min(entry.end, start + 0.28) }
    }
    marksChanged()
  }

  /// Works out where a mark goes, without showing it yet.
  private func prepare(_ entry: Entry, on screen: CanvasScreen) {
    entry.plate = nil
    entry.sprite = nil
    entry.object = nil
    let annotation = entry.annotation
    let begin = entry.begin
    if annotation.kind == .badge {
      let plate = Plate(entry.badge, comfort: comfort, start: begin)
      plate.move(to: badgeOrigin(annotation, plate, on: screen))
      entry.plate = plate
      return
    }
    if annotation.kind == .model {
      guard let model = annotation.model, case .rect(let rect) = annotation.geometry else { return }
      entry.object = ObjectSprite(
        model, in: screen.local(rect), height: screen.bounds.height, scale: screen.display.scale,
        comfort: comfort)
      return
    }
    guard entry.isWriting else {
      let touches = Figures.touches(
        annotation.kind, annotation.geometry, origin: ScreenPoint(screen.origin.point),
        id: annotation.id, isSmooth: annotation.isSmooth)
      entry.sprite = InkSprite(
        touches: touches, isClosed: annotation.kind == .shape, ink: entry.ink(comfort),
        comfort: comfort, start: begin)
      return
    }
    let (page, room) = (screen.page, InkSprite.paperRoom)
    let script = Script(
      annotation.text ?? "", face: annotation.kind == .text ? .print : .handwriting,
      id: annotation.id,
      room: CGSize(width: page.width - 2 * room.width, height: page.height - 2 * room.height),
      scale: screen.display.scale)
    let corner = screen.local(annotation.anchorPoint)
    let sheet = CGRect(origin: corner.point, size: script.size)
      .insetBy(dx: -room.width, dy: -room.height)
    let taken = entries.filter {
      $0 !== entry && $0.annotation.displayID == annotation.displayID
    }.flatMap { $0.obstacles(on: screen.bounds.size) }
    let spot = Layout.free(sheet, on: page, avoiding: taken)
    entry.sprite = InkSprite(
      script: script, at: CGPoint(x: spot.minX + room.width, y: spot.minY + room.height),
      ink: entry.ink(comfort), comfort: comfort, start: begin)
  }

  /// A badge is centred on its point, wherever that has been moved to. It never turns or grows.
  private func badgeOrigin(
    _ annotation: Annotation, _ plate: Plate, on screen: CanvasScreen
  ) -> CGPoint {
    let center = screen.local(annotation.transform.apply(to: annotation.anchorPoint))
    let box = CGRect(center: center, radius: 0)
      .insetBy(dx: -plate.size.width / 2, dy: -plate.size.height / 2)
    return Layout.inside(box, screen.bounds.insetBy(dx: 4, dy: 4)).origin
  }

  private func place(_ entry: Entry, on screen: CanvasScreen) {
    let isBack = entry.begin < 0
    if isBack || entry.bounds.isNull { prepare(entry, on: screen) }
    let begin = isBack ? time.now - 60 : entry.begin
    if let sprite = entry.sprite {
      sprite.travel(to: entry.annotation.transform.local(to: screen.origin), at: nil)
      sprite.start(at: begin)
      entry.end = sprite.end(from: begin)
      screen.add(sprite)
    }
    if let object = entry.object {
      object.travel(to: entry.annotation.transform.local(to: screen.origin), at: nil)
      object.start(at: begin)
      entry.end = begin + 0.35
      screen.add(object)
    }
    if let plate = entry.plate {
      plate.start(at: begin)
      entry.end = begin + DesignTokens.Motion.springResponse
      screen.add(plate)
    }
  }

  public func remove(_ ids: [AnnotationID]?) {
    let now = time.now
    let gone = entries.filter { entry in ids?.contains(entry.annotation.id) ?? true }
    entries.removeAll { entry in gone.contains { $0 === entry } }
    for entry in gone { erase(entry, at: now) }
    marksChanged()
  }

  private func erase(_ entry: Entry, at now: Double) {
    entry.button?.hide()
    if hovered === entry { hovered = nil }
    entry.sprite?.erase(at: now)
    entry.plate?.leave(at: now)
    entry.object?.leave(at: now)
    screens[entry.annotation.displayID]?.wake()
  }

  public func restyle(
    _ ids: [AnnotationID]?, color: AnnotationColor?, background: AnnotationColor?
  ) {
    for entry in entries where ids?.contains(entry.annotation.id) ?? true {
      if let color {
        entry.annotation.color = color
        entry.isColorChosen = true
      }
      if let background { entry.annotation.background = background }
      refresh(entry, animated: true)
    }
  }

  public func transform(_ changes: [AnnotationID: DrawingTransform]) {
    // One moment for all, so the parts of an object set off together.
    let now = comfort.reduceMotion ? nil : Optional(time.now)
    for entry in entries {
      guard let new = changes[entry.annotation.id], new != entry.annotation.transform else {
        continue
      }
      entry.annotation.transform = new
      // Its X would stay behind. It comes back with the pointer.
      if hovered === entry { stopHovering() }
      guard let screen = screens[entry.annotation.displayID] else { continue }
      entry.sprite?.travel(to: new.local(to: screen.origin), at: now)
      entry.object?.travel(to: new.local(to: screen.origin), at: now)
      if let plate = entry.plate {
        let origin = badgeOrigin(entry.annotation, plate, on: screen)
        if let now { plate.travel(to: origin, at: now) } else { plate.move(to: origin) }
      }
      screen.wake()
    }
    marksChanged()
  }

  public func reshape(_ models: [AnnotationID: SpatialModel]) {
    for entry in entries {
      guard let new = models[entry.annotation.id] else { continue }
      entry.annotation.model = entry.object?.reshape(new, at: time.now) ?? new
      screens[entry.annotation.displayID]?.wake()
    }
  }

  private func refresh(_ entry: Entry, animated: Bool) {
    entry.sprite?.recolor(entry.ink(comfort), at: time.now, animated: animated)
    entry.plate?.change(to: entry.badge)
    screens[entry.annotation.displayID]?.wake()
  }

  public func waitUntilDrawn() async {
    while let end = entries.map(\.end).max(), end > time.now, !Task.isCancelled {
      await time.wait(until: end)
    }
  }

  private func marksChanged() {
    followUser()
    for screen in screens.values {
      NSAccessibility.post(element: screen.root, notification: .layoutChanged)
    }
  }

  private func comfortChanged() {
    let new = readComfort()
    guard new != comfort else { return }
    comfort = new
    // Edges and glass are built for one setting, so everything is built again.
    let all = displays
    for screen in screens.values { screen.close() }
    screens = [:]
    displays = []
    configure(displays: all)
  }

  // MARK: The X

  private func followUser() {
    let isNeeded = !screens.isEmpty && (!entries.isEmpty || mode == .userDriving)
    if isNeeded, user.follower == nil {
      user.follower = { [weak self] in self?.userMoved(to: $0) }
    } else if !isNeeded {
      user.follower = nil
    }
  }

  private func userMoved(to point: ScreenPoint) {
    if mode == .userDriving { moveDriving(to: point) }
    guard let screen = screen(at: point) else { return }
    let spot = screen.local(point)
    let here = entries.filter { $0.annotation.displayID == screen.display.id }
    if let touched = here.last(where: { $0.isTouched(at: spot) }), touched !== hovered {
      stopHovering()
      startHovering(touched, on: screen)
    } else if let hovered {
      if hovered.annotation.displayID == screen.display.id, hovered.isNear(spot) {
        farewell?.cancel()
        farewell = nil
      } else if farewell == nil {
        // The way to the X may lead past the mark.
        farewell = Task { [weak self, time] in
          await time.wait(until: time.now + 0.35)
          if !Task.isCancelled { self?.stopHovering() }
        }
      }
    }
  }

  private func startHovering(_ entry: Entry, on screen: CanvasScreen) {
    hovered = entry
    let button =
      entry.button
      ?? RemoveButton(removing: entry.spokenName, comfort: comfort) { [weak self, weak entry] in
        if let entry { self?.userRemoved(entry.annotation.id) }
      }
    entry.button = button
    let frame = screen.global(entry.buttonFrame(on: screen))
    button.show(at: frame.appKitRect(mainDisplayHeight: mainHeight), onScreen: showsWindows)
  }

  private func stopHovering() {
    farewell?.cancel()
    farewell = nil
    hovered?.button?.hide()
    hovered = nil
  }

  func userRemoved(_ id: AnnotationID) {
    guard entries.contains(where: { $0.annotation.id == id }) else { return }
    remove([id])
    onUserDismiss?(id)
  }

  /// A click by the agent is meant for the app below, never for an X.
  private func clear(_ point: ScreenPoint) {
    guard let hovered, let screen = screens[hovered.annotation.displayID],
      hovered.buttonFrame(on: screen).grown(4).contains(screen.local(point).point)
    else { return }
    stopHovering()
  }

  func descriptions(on display: DisplayID) -> [NSAccessibilityElement] {
    guard let screen = screens[display] else { return [] }
    return entries.filter { $0.annotation.displayID == display }.map { entry in
      let element = NSAccessibilityElement()
      element.setAccessibilityRole(.image)
      element.setAccessibilityLabel(entry.spokenName)
      element.setAccessibilityParent(screen.root)
      element.setAccessibilityFrame(
        screen.global(entry.bounds).appKitRect(mainDisplayHeight: mainHeight))
      element.setAccessibilityCustomActions([
        NSAccessibilityCustomAction(name: "Remove") { [weak self, id = entry.annotation.id] in
          self?.userRemoved(id)
          return true
        }
      ])
      return element
    }
  }

  // MARK: Review and caption

  public func highlightReviewTarget(_ rect: ScreenRect?) {
    let now = time.now
    for (sprite, screen) in review?.sprites ?? [] {
      sprite.leave(at: now)
      screen.wake()
    }
    review = nil
    guard let rect else { return }
    let sprites = screens.values.filter { $0.display.frame.intersects(rect.insetBy(-12)) }
      .map { screen in
        let sprite = ReviewSprite(around: screen.local(rect), comfort: comfort, start: now)
        screen.add(sprite, onTop: true)
        return (sprite, screen)
      }
    review = (rect, sprites)
  }

  public func showCaption(_ text: String?, near rect: ScreenRect?) {
    let now = time.now
    caption?.plate.leave(at: now)
    caption = nil
    screens.values.forEach { $0.wake() }
    let words = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !words.isEmpty,
      let screen = rect.flatMap({ screen(at: $0.center) })
        ?? displays.first(where: \.isMain).flatMap({ screens[$0.id] }) ?? screens.values.first
    else { return }
    let plate = Plate(.caption(words), comfort: comfort, start: now)
    let page = screen.page
    let target =
      rect.map(screen.local)
      ?? CGRect(x: page.midX, y: page.maxY - plate.size.height - 12, width: 0, height: 0)
    let taken = entries.filter { $0.annotation.displayID == screen.display.id }
      .flatMap { $0.obstacles(on: screen.bounds.size) }
    plate.move(to: Layout.caption(plate.size, about: target, on: page, avoiding: taken).origin)
    screen.add(plate)
    caption = (plate, words, rect)
  }

  // MARK: The agent's cursor

  public var location: ScreenPoint? { pointer.map { ScreenPoint($0.target.point) } }

  private func showPointer(_ pointer: AgentPointer, on screen: CanvasScreen) {
    screen.add(
      PointerSprite(
        pointer, origin: screen.origin, scale: screen.display.scale, comfort: comfort), onTop: true)
  }

  /// The cursor, created where the user's pointer is if there's none yet.
  private func summon(at point: ScreenPoint?) -> AgentPointer? {
    if let pointer { return pointer }
    guard let start = point ?? user.location else { return nil }
    let pointer = AgentPointer(at: Vector(start.x, start.y))
    self.pointer = pointer
    for screen in screens.values { showPointer(pointer, on: screen) }
    pointer.shine(strength, at: time.now, over: 0.15)
    return pointer
  }

  private var strength: Double {
    switch mode {
    case .hidden: 0
    case .idle, .acting: 1
    case .userDriving: DesignTokens.Cursor.fadedOpacity
    }
  }

  public func setMode(_ mode: AgentCursorMode) {
    guard mode != self.mode else { return }
    self.mode = mode
    let now = time.now
    if mode != .hidden { _ = summon(at: nil) }
    // The user must feel at once that the Mac is theirs again.
    pointer?.shine(strength, at: now, over: mode == .userDriving ? 0.09 : 0.15)
    if let driving {
      driving.plate.leave(at: now)
      driving.screen.wake()
      self.driving = nil
    }
    if mode == .userDriving { showDriving() }
    if mode == .hidden || mode == .userDriving { showTyping(nil) }
    screens.values.forEach { $0.wake() }
    followUser()
  }

  public func glide(to point: ScreenPoint, over duration: Duration) async {
    clear(point)
    showTyping(nil)
    let now = time.now
    guard let pointer = summon(at: nil) else { return place(at: point) }
    let goal = Vector(point.x, point.y)
    guard !comfort.reduceMotion, duration > .zero, (pointer.place(at: now) - goal).length > 0.5
    else { return place(at: point) }
    pointer.fly(to: goal, at: now, over: duration.seconds)
    screens.values.forEach { $0.wake() }
    await time.wait(until: now + duration.seconds)
  }

  public func place(at point: ScreenPoint) {
    clear(point)
    summon(at: point)?.jump(to: Vector(point.x, point.y))
    screens.values.forEach { $0.wake() }
  }

  public func showClick(_ button: MouseButton, count: Int) {
    pointer?.click(isLeft: button == .left, count: count, at: time.now)
    screens.values.forEach { $0.wake() }
  }

  public func showScroll(_ direction: ScrollDirection) {
    pointer?.turnWheel(direction, at: time.now)
    screens.values.forEach { $0.wake() }
  }

  public func showTyping(_ text: String?) {
    guard let text, !text.isEmpty, let location, let screen = screen(at: location) else {
      typing?.plate.leave(at: time.now)
      typing?.screen.wake()
      typing = nil
      return
    }
    if let typing, typing.screen !== screen {
      typing.plate.leave(at: time.now)
      typing.screen.wake()
      self.typing = nil
    }
    let plate = typing?.plate ?? Plate(.typing(text), comfort: comfort, start: time.now)
    plate.change(to: .typing(text))
    plate.move(to: beside(screen.local(location), plate.size, on: screen))
    if typing == nil { screen.add(plate) }
    typing = (plate, screen)
  }

  private func showDriving() {
    guard let point = user.location, let screen = screen(at: point) else { return }
    let plate = Plate(.driving, comfort: comfort, start: time.now)
    plate.move(to: beside(screen.local(point), plate.size, on: screen))
    screen.add(plate)
    driving = (plate, screen)
  }

  private func moveDriving(to point: ScreenPoint) {
    guard let screen = screen(at: point) else { return }
    if let driving, driving.screen === screen {
      driving.plate.move(to: beside(screen.local(point), driving.plate.size, on: screen))
      return
    }
    // On to another display.
    driving?.plate.leave(at: time.now)
    driving?.screen.wake()
    driving = nil
    showDriving()
  }

  /// Right below a pointer, or on the other side where the display ends.
  private func beside(_ tip: Vector, _ size: CGSize, on screen: CanvasScreen) -> CGPoint {
    let page = screen.bounds.insetBy(dx: 6, dy: 6)
    let x = tip.x + 20 + size.width > page.maxX ? tip.x - 10 - size.width : tip.x + 20
    let y = tip.y + 27 + size.height > page.maxY ? tip.y - 10 - size.height : tip.y + 27
    return Layout.inside(CGRect(origin: CGPoint(x: x, y: y), size: size), page).origin
  }
}

extension Annotation {
  /// Where words or a badge belong.
  fileprivate var anchorPoint: ScreenPoint {
    switch geometry {
    case .anchor(let point): point
    case .rect(let rect): ScreenPoint(x: rect.x, y: rect.y)
    case .line(let from, _): from
    case .path(let points): points.first ?? ScreenPoint(x: 0, y: 0)
    }
  }
}
