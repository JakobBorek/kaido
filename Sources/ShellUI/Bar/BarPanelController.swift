import AppKit
import Observation
import SwiftUI
import WingsuitCore

/// The command bar's window: shows, hides, moves and snaps it, and decides when it has the keyboard.
///
/// Call `prepare()` at launch. After that `show(on:)` only orders a finished window in.
@MainActor
public final class BarPanelController {
  private let state: ShellState
  private let actions: ShellActions
  let model: BarModel
  let panel = BarPanel()
  private let motion: PanelMotion
  private var screen: BarScreen?
  private var drag: BarDrag?
  private var isPrepared = false
  /// Where the bar is for a moment instead of where the user wants it.
  private var detour: BarPlace?
  private var wayBack: Task<Void, Never>?
  /// Wingsuit's own window that had the keyboard, e.g. Settings.
  private weak var previousKeyWindow: NSWindow?
  private var tasks: [Task<Void, Never>] = []
  private var observers: [any NSObjectProtocol] = []
  private var clickMonitor: Any?

  // Replaced in tests, which have no second display.
  var screens: @MainActor () -> [BarScreen] = { NSScreen.screens.compactMap(BarScreen.init) }
  /// The display with the user's key window.
  var activeScreen: @MainActor () -> BarScreen? = {
    (NSScreen.main ?? NSScreen.screens.first).flatMap(BarScreen.init)
  }
  var preferences: @MainActor () -> DisplayPreferences = { .system }
  /// How long the bar stays aside after the agent's last click near it.
  var detourPause = Duration.milliseconds(1200)
  /// How long an empty field may keep the keyboard while the agent wants to act.
  var emptyFieldPatience = Duration.seconds(5)

  public init(state: ShellState, actions: ShellActions) {
    self.state = state
    self.actions = actions
    model = BarModel(state: state, actions: actions)
    motion = PanelMotion(panel: panel)
    model.host = self
    panel.onMouseDown = { [weak state] event in
      guard let state, let session = state.reviews.first else { return }
      state.reviewInteraction.noteMouseDown(event, session: session)
    }
    panel.onKey = { [weak model] event in
      guard let model else { return false }
      if model.focus == nil, model.state.isVisible, let session = model.state.reviews.first,
        model.state.reviewInteraction.handle(event, session: session)
      {
        return true
      }
      guard let key = BarKey(event) else { return false }
      return model.handle(key)
    }
    panel.onShortcut = { [weak model] event in
      guard let model, let shortcut = BarShortcut(event) else { return false }
      return model.handle(shortcut)
    }
  }

  isolated deinit {
    for task in tasks { task.cancel() }
    let centers = [NotificationCenter.default, NSWorkspace.shared.notificationCenter]
    for observer in observers {
      for center in centers { center.removeObserver(observer) }
    }
    if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
    motion.stop()
    panel.close()
  }

  // MARK: Showing

  public var isVisible: Bool { state.isVisible }

  /// Not only open, but there for the user to see. Whoever presses the shortcut without seeing it wants it to appear.
  public var isInSight: Bool {
    // Aside for a click of the agent, it's back in a moment.
    state.isVisible && (detour != nil || TopLayer.isOnScreen(panel))
  }

  /// Where the bar sits. Setting it moves the bar and doesn't call `moved`, which is only for
  /// the user's own moves.
  public var corner: BarCorner {
    get { state.corner }
    set {
      guard newValue != state.corner || state.spot != nil else { return }
      state.corner = newValue
      state.spot = nil
      settle()
    }
  }

  /// Builds and renders the bar out of sight, so the first `show` is as fast as every other.
  public func prepare() {
    guard !isPrepared else { return }
    isPrepared = true
    mount()
    panel.alphaValue = 0
    toTheFront()
    panel.contentView?.layoutSubtreeIfNeeded()
    panel.displayIfNeeded()
    CATransaction.flush()
    panel.orderOut(nil)
    observe()
  }

  /// Shows the bar on `display`, or on the active one. While it's visible, this moves it there. When nobody has asked for it, such as after the Mac was
  /// unlocked, it doesn't take the keyboard.
  public func show(on display: DisplayInfo? = nil, takingKeyboard: Bool = true) {
    prepare()
    guard let target = display.map(screen(for:)) ?? activeScreen() ?? screens().first else {
      return
    }
    let isMoving = state.isVisible && screen?.id != target.id
    screen = target
    endDetour()
    arrange()
    let frame = BarPlacement.panelFrame(for: rest(on: target), on: target)
    if isMoving { panel.orderOut(nil) }
    if panel.frame.size != frame.size { panel.setFrame(frame, display: false) }
    let wasVisible = state.isVisible
    state.isVisible = true
    motion.appear(at: frame.origin, reduceMotion: preferences().reduceMotion)
    toTheFront()
    // In typing mode the shortcut means "let me type".
    if !state.reviews.isEmpty {
      focusReviewIfIdle()
    } else if takingKeyboard, !wasVisible, state.inputMode == .typing {
      model.beginTyping()
    }
  }

  /// Hides the bar. The draft and everything else stay as they are.
  public func hide() {
    guard state.isVisible else { return }
    model.endTyping()
    endDetour()
    if let session = state.reviews.first { state.reviewInteraction.hide(session.id) }
    state.isVisible = false
    motion.disappear(reduceMotion: preferences().reduceMotion) { [weak panel] in
      panel?.orderOut(nil)
    }
  }

  public func toggle() {
    if isInSight { hide() } else { show() }
  }

  private func toTheFront() {
    // "Hide Others" in some other app hides this one, too.
    if NSApp?.isHidden == true { NSApp.unhideWithoutActivation() }
    panel.orderFrontRegardless()
    TopLayer.lift(panel)
  }

  /// ⌘H, and "Hide Others" in another app: Settings and the like go, the bar stays.
  private func hideOtherWindows() {
    guard state.isVisible else { return }
    for window in NSApp.windows
    where window !== panel && window.isVisible && window.styleMask.contains(.titled) {
      window.orderOut(nil)
    }
  }

  /// In front of everything until the user sends it away, whatever has been opened, switched to or hidden meanwhile.
  func stayInFront() {
    // Out of the agent's way for a moment. It comes back by itself.
    guard state.isVisible, detour == nil else { return }
    toTheFront()
  }

  /// Puts the caret in the field, e.g. when the agent asks something.
  public func focusField() {
    guard state.isVisible else { return }
    model.beginTyping()
  }

  /// Clears the way for a click the agent is about to make under the bar. It can't know: Wingsuit is
  /// left out of its pictures, and the bar ignores the agent's clicks.
  ///
  /// Returns at once when the point is free. Otherwise the bar glides aside to where it leaves it free, and comes back by itself soon after the last such click.
  public func stepAside(for point: ScreenPoint) async {
    guard state.isVisible, drag == nil, let screen, let main = NSScreen.screens.first else {
      return
    }
    let place = CGPoint(x: point.x, y: main.frame.height - point.y)
    let height = model.height
    let rest = rest(on: screen)
    if BarPlacement.occupied(detour ?? rest, on: screen, height: height)
      .insetBy(dx: -DesignTokens.Space.xs, dy: -DesignTokens.Space.xs).contains(place)
    {
      if let free = BarPlacement.place(clearing: place, from: rest, on: screen, height: height) {
        detour = free
        settle()
        // The glide has left the point long before it ends.
        var patience = 40
        while covers(place), patience > 0 {
          patience -= 1
          try? await Task.sleep(for: .milliseconds(10))
        }
      } else {
        detour = rest
        panel.orderOut(nil)
      }
    }
    if detour != nil { returnSoon() }
  }

  private func covers(_ place: CGPoint) -> Bool {
    NSWindow.windowNumber(at: place, belowWindowWithWindowNumber: 0) == panel.windowNumber
  }

  private func returnSoon() {
    wayBack?.cancel()
    wayBack = Task { [weak self, detourPause] in
      do { try await Task.sleep(for: detourPause) } catch { return }
      guard let self else { return }
      endDetour()
      settle()
      if state.isVisible, !panel.isVisible { toTheFront() }
    }
  }

  private func endDetour() {
    wayBack?.cancel()
    wayBack = nil
    detour = nil
  }

  /// For screenshots: the real panel on the gallery's backdrop and not under the menu bar.
  func showOnStage(
    _ stage: any GalleryStage, typeSize: DynamicTypeSize, preferences: DisplayPreferences?
  ) {
    let height = Double(NSScreen.screens.first?.frame.height ?? 0)
    let area = stage.region.appKitRect(mainDisplayHeight: height)
    let screen = BarScreen(id: 0, frame: area, visibleFrame: area, topInset: 40)
    screens = { [screen] }
    activeScreen = { screen }
    self.screen = screen
    state.isVisible = true
    install(BarView(model: model, preferences: preferences, typeSize: typeSize))
    arrange()
    panel.setFrame(BarPlacement.panelFrame(for: rest(on: screen), on: screen), display: true)
    stage.add(panel)
  }

  /// Puts the views into the panel and the panel into its place, without showing anything.
  func mount() {
    install(BarView(model: model))
    if let screen = activeScreen() { place(on: screen) }
    panel.contentView?.layoutSubtreeIfNeeded()
  }

  private func install(_ view: BarView) {
    var view = view
    if let screen = screen ?? activeScreen() { view.width = BarPlacement.width(on: screen) }
    panel.contentView = BarHostingView(rootView: view)
  }

  // MARK: Position

  /// Where the panel belongs in a corner of the current display.
  func home(_ corner: BarCorner) -> CGRect {
    screen.map { BarPlacement.panelFrame(for: corner, on: $0) } ?? panel.frame
  }

  /// Where the user wants the bar.
  private func rest(on screen: BarScreen) -> BarPlace {
    state.spot.map { BarPlacement.place(for: $0, on: screen) }
      ?? BarPlacement.place(for: state.corner, on: screen)
  }

  /// Lines the content up for the place it belongs to, before the panel moves there.
  private func arrange() {
    guard let screen else { return }
    let place = rest(on: screen)
    lineUp(place, on: screen)
  }

  private func lineUp(_ place: BarPlace, on screen: BarScreen) {
    let lean = BarPlacement.lean(of: place, on: screen)
    guard state.opensUp != place.opensUp || state.spotSide != place.side || state.lean != lean
    else { return }
    var transaction = Transaction()
    transaction.disablesAnimations = true
    withTransaction(transaction) {
      state.opensUp = place.opensUp
      state.spotSide = place.side
      state.lean = lean
    }
    panel.contentView?.layoutSubtreeIfNeeded()
  }

  private func place(on screen: BarScreen) {
    self.screen = screen
    arrange()
    let frame = BarPlacement.panelFrame(for: rest(on: screen), on: screen)
    if panel.frame.size != frame.size { panel.setFrame(frame, display: false) }
    motion.place(at: frame.origin)
  }

  /// Glides to where the bar belongs now.
  private func settle() {
    guard let screen else { return }
    arrange()
    let frame = BarPlacement.panelFrame(for: detour ?? rest(on: screen), on: screen)
    let start = panel.frame.origin
    if panel.frame.size != frame.size {
      panel.setFrame(CGRect(origin: start, size: frame.size), display: false)
    }
    guard state.isVisible else { return motion.place(at: frame.origin) }
    motion.glide(to: frame.origin, from: start, reduceMotion: preferences().reduceMotion)
  }

  private func screen(for display: DisplayInfo) -> BarScreen {
    if let known = screens().first(where: { $0.id == display.id }) { return known }
    return BarScreen(display, mainDisplayHeight: Double(NSScreen.screens.first?.frame.height ?? 0))
  }

  /// Moves to the display the user works on now. Not in the middle of typing or dragging.
  func followActiveScreen() {
    guard state.isVisible, !model.isTyping, drag == nil, let active = activeScreen(),
      active.id != screen?.id
    else { return }
    show()
  }

  /// A display was added, removed or changed size.
  func screensChanged() {
    guard screen != nil else { return }
    let current = screens()
    guard let new = current.first(where: { $0.id == screen?.id }) ?? activeScreen(), new != screen
    else { return }
    motion.stop()
    place(on: new)
    if state.isVisible { panel.alphaValue = 1 }
  }

  // MARK: What happens around it

  private func observe() {
    let workspace = NSWorkspace.shared.notificationCenter
    for name in [
      NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
    ] {
      observers.append(
        workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
          MainActor.assumeIsolated {
            self?.stayInFront()
            self?.followSoon()
          }
        })
    }
    let center = NotificationCenter.default
    observers.append(
      center.addObserver(forName: NSApplication.willHideNotification, object: nil, queue: .main) {
        [weak self] _ in MainActor.assumeIsolated { self?.hideOtherWindows() }
      })
    observers.append(
      center.addObserver(forName: NSApplication.didHideNotification, object: nil, queue: .main) {
        [weak self] _ in MainActor.assumeIsolated { self?.stayInFront() }
      })
    observers.append(
      center.addObserver(
        forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
      ) { [weak self] _ in MainActor.assumeIsolated { self?.screensChanged() } })
    observers.append(
      center.addObserver(
        forName: NSWindow.didResignKeyNotification, object: panel, queue: .main
      ) { [weak self] _ in MainActor.assumeIsolated { self?.panelLostKeyboard() } })
    // A click in a window of the same app on another display comes with no notification. Clicks need
    // no permission to watch, and cost nothing while nobody clicks.
    clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
      MainActor.assumeIsolated { self?.followSoon() }
    }

    // Settings can move it too.
    react(to: { [$0.state.corner.rawValue, "\($0.state.spot as Any)"] }) { controller, _ in
      if controller.drag == nil { controller.settle() }
    }
    react(to: { $0.state.inputMode }) { controller, mode in
      controller.inputModeChanged(to: mode)
    }
    react(to: { $0.state.reviews.isEmpty }) { controller, isEmpty in
      controller.panel.showsReview = !isEmpty
      if isEmpty { controller.reviewsEnded() } else { controller.focusReviewIfIdle() }
    }
    react(to: { $0.state.phase == .acting && $0.model.isTyping && $0.state.draft.isEmpty }) {
      if $1 { await $0.leaveEmptyField() }
    }
    react(to: { BarNews(phase: $0.state.phase, status: $0.state.statusLine) }) {
      guard $0.state.isVisible, let text = $1.announcement else { return }
      BarAnnouncer.post(text)
      // At most one a second. The next round starts from the newest state.
      try? await Task.sleep(for: .seconds(1))
    }
  }

  /// Runs `action` with each new value of something in the state. Skips the value it starts with.
  private func react<T: Equatable & Sendable>(
    to value: @escaping @MainActor @Sendable (BarPanelController) -> T,
    _ action: @escaping @MainActor (BarPanelController, T) async -> Void
  ) {
    // `Observations` would be shorter, but crashes here in optimized builds (Swift 6.3.3).
    var last = value(self)
    tasks.append(
      Task { [weak self] in
        while !Task.isCancelled {
          let (changes, signal) = AsyncStream.makeStream(
            of: Void.self, bufferingPolicy: .bufferingNewest(1))
          if let self {
            let new = withObservationTracking {
              value(self)
            } onChange: {
              signal.yield()
            }
            if new != last {
              last = new
              await action(self, new)
              continue
            }
          } else {
            return
          }
          // Waits without holding on to the controller.
          for await _ in changes { break }
        }
      })
  }

  /// The system needs a moment to say which display is active now.
  private func followSoon() {
    guard state.isVisible else { return }
    Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(80))
      self?.followActiveScreen()
    }
  }

  private func inputModeChanged(to mode: InputMode) {
    guard state.isVisible else { return }
    switch mode {
    case .typing: model.beginTyping()
    case .voice: model.endTyping()
    }
  }

  private func focusReviewIfIdle() {
    panel.showsReview = true
    // Do not steal Return from a draft or someone typing in another app.
    guard state.isVisible, model.focus == nil, state.draft.isEmpty,
      CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown) >= 1
    else { return }
    takeKeyboard(inField: false)
  }

  /// The review card may have had the keyboard. If nobody types now, it goes back.
  private func reviewsEnded() {
    if model.focus == nil, panel.isKeyWindow { releaseKeyboard() }
  }

  /// The agent acts again while the field is open but empty. Its keys would go nowhere, so after a
  /// while without a keystroke the user's app gets the keyboard back.
  private func leaveEmptyField() async {
    while true {
      let quiet = MonotonicTime.now() - model.lastKeystroke
      if quiet >= emptyFieldPatience { break }
      do { try await Task.sleep(for: emptyFieldPatience - quiet) } catch { return }
    }
    if state.phase == .acting, model.isTyping, state.draft.isEmpty { model.endTyping() }
  }

  private func panelLostKeyboard() {
    model.keyboardWasTaken()
    panel.makeFirstResponder(nil)
    panel.takesKeyboard = false
  }
}

// MARK: - Keyboard and dragging

extension BarPanelController: BarHost {
  func takeKeyboard(inField: Bool) {
    if !panel.isKeyWindow {
      previousKeyWindow = NSApp.keyWindow
      panel.takesKeyboard = true
      if panel.isVisible { panel.makeKey() }
    }
    guard inField else {
      panel.makeFirstResponder(nil)
      return
    }
    // The first layout creates the field.
    panel.contentView?.layoutSubtreeIfNeeded()
    guard let field = panel.draftView, !field.isEditing else { return }
    panel.makeFirstResponder(field)
    if let event = NSApp.currentEvent, event.type == .leftMouseUp, event.window === panel {
      field.placeCaret(at: event.locationInWindow)
    } else {
      field.setSelectedRange(NSRange(location: field.string.utf16.count, length: 0))
    }
  }

  /// Hands the keyboard back without leaving the screen for even a frame.
  func releaseKeyboard() {
    panel.makeFirstResponder(nil)
    // The review card needs Return and Esc.
    guard state.reviews.isEmpty else { return }
    panel.takesKeyboard = false
    guard panel.isKeyWindow else { return }
    let isWingsuitInFront =
      NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid()
    if isWingsuitInFront, let window = previousKeyWindow, window.isVisible, window !== panel {
      window.makeKey()
    } else {
      // With only a non-activating panel key, this returns the keyboard to the app in front.
      NSApp.deactivate()
    }
    previousKeyWindow = nil
  }

  func focusCards(backwards: Bool) -> Bool {
    let field = panel.draftView
    panel.makeFirstResponder(nil)
    if backwards { panel.selectPreviousKeyView(nil) } else { panel.selectNextKeyView(nil) }
    guard let view = panel.firstResponder as? NSView, view !== field, view !== panel.contentView
    else {
      panel.makeFirstResponder(nil)
      return false
    }
    return true
  }

  func performEditing(_ action: Selector) -> Bool {
    panel.firstResponder?.tryToPerform(action, with: nil) ?? false
  }

  private var icon: CGPoint {
    BarPlacement.icon(in: panel.frame, lean: state.lean ?? 0, opensUp: state.opensUp)
  }

  func dragMoved() {
    let pointer = NSEvent.mouseLocation
    if drag == nil {
      endDetour()
      motion.stop()
      panel.alphaValue = 1
      drag = BarDrag(pointer: pointer, origin: icon)
    }
    guard let moved = drag?.move(to: pointer) else { return }
    if let under = screens().first(where: { $0.frame.contains(pointer) }) { screen = under }
    guard let screen else { return }
    // Everything stays under the drop on the way, not only once it's let go.
    let place = BarPlace(icon: moved, side: state.side, opensUp: state.opensUp)
    lineUp(place, on: screen)
    panel.setFrameOrigin(BarPlacement.panelFrame(for: place, on: screen).origin)
  }

  func dragEnded() {
    guard drag != nil else { return }
    drag = nil
    drop(at: NSEvent.mouseLocation)
  }

  /// Stays where it was let go, on the display the pointer is on. Close to a corner it moves into it.
  func drop(at pointer: CGPoint) {
    if let under = screens().first(where: { $0.frame.contains(pointer) }) { screen = under }
    guard let screen else { return }
    let icon = icon
    let place = BarPlacement.place(at: icon, on: screen)
    let before = (state.corner, state.spot)
    if let corner = BarPlacement.corner(pulling: place, on: screen) {
      (state.corner, state.spot) = (corner, nil)
    } else {
      state.spot = BarPlacement.spot(of: place, on: screen)
    }
    // The content may line up another way now. The icon stays under the pointer all the same.
    arrange()
    let here = BarPlace(icon: icon, side: state.side, opensUp: state.opensUp)
    panel.setFrameOrigin(BarPlacement.panelFrame(for: here, on: screen).origin)
    settle()
    if before != (state.corner, state.spot) { actions.moved(state.corner, state.spot) }
  }
}
