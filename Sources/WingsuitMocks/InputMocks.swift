import Foundation
import Synchronization
import WingsuitCore

/// Records actions instead of posting them. Takes `duration` per action, so tests can interrupt it.
public final class MockActuator: Actuating {
  public let performed = Locked<[InputAction]>([])
  public let duration: Locked<Duration>
  /// Thrown by the next actions, one each.
  public let errors = Locked<[ActuationError]>([])
  public let interruptions = Locked(0)
  /// Counts up as each action begins.
  public let begun = Locked(0)
  private let location = Locked<ScreenPoint?>(nil)

  public init(duration: Duration = .zero) { self.duration = Locked(duration) }

  public func perform(_ action: InputAction, speed: ActionSpeed) async throws -> ActuationReceipt {
    let start = MonotonicTime.now()
    begun.update { $0 += 1 }
    if let error = errors.update({ $0.isEmpty ? nil : $0.removeFirst() }) { throw error }
    let before = interruptions.value
    let end = start + duration.value
    while MonotonicTime.now() < end {
      try await Task.sleep(for: .milliseconds(1))
      if interruptions.value != before { throw ActuationError.interrupted }
    }
    if let point = action.location { location.value = point }
    if case .drag(_, let to, _) = action { location.value = to }
    performed.update { $0.append(action) }
    return ActuationReceipt(firstEventAt: start, lastEventAt: .now())
  }

  public func interrupt() { interruptions.update { $0 += 1 } }
  public var cursorLocation: ScreenPoint? { location.value }
}

/// Lets tests play the user.
public final class MockTakeoverMonitor: TakeoverMonitoring {
  public let isRunning = Locked(false)
  public let startError: Locked<ActuationError?>
  public let hasDraft = Locked(false)
  /// How long nobody has touched the Mac. It doesn't grow with the clock, and in tests a minute is over in 0.6 s: on a busy Mac the last
  /// touch would suddenly be newer than the picture.
  public let idle = Locked<Duration>(.seconds(86_400))
  private let handler = Mutex<(@Sendable (UserInput) -> Void)?>(nil)
  private let inputBroadcaster = Broadcaster<UserInput>()
  private let stopBroadcaster = Broadcaster<StopSignal>()

  public init(startError: ActuationError? = nil) { self.startError = Locked(startError) }

  public func start() async throws {
    if let error = startError.value { throw error }
    isRunning.value = true
  }

  public func stop() async { isRunning.value = false }

  public func onTakeover(_ handler: @escaping @Sendable (UserInput) -> Void) {
    self.handler.withLock { $0 = handler }
  }

  public func inputs() -> AsyncStream<UserInput> { inputBroadcaster.subscribe() }
  public func stopSignals() -> AsyncStream<StopSignal> { stopBroadcaster.subscribe() }
  public var idleTime: Duration { idle.value }
  public func setTextFieldHasDraft(_ hasDraft: Bool) { self.hasDraft.value = hasDraft }

  /// The user touches the mouse or keyboard.
  public func simulate(_ input: UserInput) {
    // As in the real monitor: moving the pointer isn't touching anything.
    if input.kind != .mouseMoved { idle.value = .zero }
    // As in the real monitor: only a press takes over.
    switch input.kind {
    case .mouseDown, .mouseDragged, .keyDown(_, _, isRepeat: false): handler.withLock { $0 }?(input)
    default: break
    }
    inputBroadcaster.send(input)
  }

  public func simulate(_ signal: StopSignal) { stopBroadcaster.send(signal) }
}

@MainActor
public final class MockHotkeys: HotkeyRegistering {
  public private(set) var registered: [HotkeyAction: KeyCombo] = [:]
  public var taken: [KeyCombo: String] = [:]
  public var onPress: ((HotkeyAction, MonotonicTime) -> Void)?

  public nonisolated init() {}

  public func register(_ combo: KeyCombo, for action: HotkeyAction) throws {
    if let owner = taken[combo] { throw HotkeyError.taken(by: owner) }
    registered[action] = combo
  }

  public func unregister(_ action: HotkeyAction) { registered[action] = nil }
  public func systemConflict(for combo: KeyCombo) -> String? { taken[combo] }

  public func displayName(for combo: KeyCombo) -> String {
    combo.modifiers.symbols + (combo.keyCode == 49 ? "Space" : combo.keyCode == 53 ? "⎋" : "?")
  }

  public func press(_ action: HotkeyAction) { onPress?(action, .now()) }
}

/// Keeps marks in memory and finishes every animation at once.
@MainActor
public final class MockOverlay: OverlayPresenting {
  public enum Call: Sendable, Hashable {
    case configure(Int), tearDown
    case add([AnnotationID]), remove([AnnotationID]?), restyle
    case highlight(ScreenRect?), caption(String?)
    case mode(AgentCursorMode), glide(ScreenPoint), place(ScreenPoint), click(MouseButton, Int)
    case typing(String?), scroll(ScrollDirection)
  }

  public private(set) var calls: [Call] = []
  public private(set) var annotations: [Annotation] = []
  public private(set) var location: ScreenPoint?
  public private(set) var mode = AgentCursorMode.hidden
  public var onUserDismiss: ((AnnotationID) -> Void)?

  public nonisolated init() {}

  public func configure(displays: [DisplayInfo]) { calls.append(.configure(displays.count)) }
  public func tearDown() { calls.append(.tearDown) }

  public func add(_ annotations: [Annotation]) {
    calls.append(.add(annotations.map(\.id)))
    let new = Set(annotations.map(\.id))
    self.annotations.removeAll { new.contains($0.id) }
    self.annotations += annotations
  }

  public func remove(_ ids: [AnnotationID]?) {
    calls.append(.remove(ids))
    annotations.removeAll { ids?.contains($0.id) ?? true }
  }

  public func restyle(
    _ ids: [AnnotationID]?, color: AnnotationColor?, background: AnnotationColor?
  ) {
    calls.append(.restyle)
    for index in annotations.indices where ids?.contains(annotations[index].id) ?? true {
      if let color { annotations[index].color = color }
      if let background { annotations[index].background = background }
    }
  }

  public private(set) var reshapes: [[AnnotationID: SpatialModel]] = []
  public func reshape(_ models: [AnnotationID: SpatialModel]) {
    reshapes.append(models)
    for index in annotations.indices {
      if let new = models[annotations[index].id] { annotations[index].model = new }
    }
  }

  public private(set) var transforms: [[AnnotationID: DrawingTransform]] = []
  public func transform(_ changes: [AnnotationID: DrawingTransform]) {
    transforms.append(changes)
    for index in annotations.indices {
      if let new = changes[annotations[index].id] { annotations[index].transform = new }
    }
  }

  public func waitUntilDrawn() async {}
  public func highlightReviewTarget(_ rect: ScreenRect?) { calls.append(.highlight(rect)) }
  public func showCaption(_ text: String?, near rect: ScreenRect?) { calls.append(.caption(text)) }

  public func setMode(_ mode: AgentCursorMode) {
    self.mode = mode
    calls.append(.mode(mode))
  }

  public func glide(to point: ScreenPoint, over duration: Duration) async {
    location = point
    calls.append(.glide(point))
  }

  public func place(at point: ScreenPoint) {
    location = point
    calls.append(.place(point))
  }

  public func showClick(_ button: MouseButton, count: Int) { calls.append(.click(button, count)) }
  public func showTyping(_ text: String?) { calls.append(.typing(text)) }
  public func showScroll(_ direction: ScrollDirection) { calls.append(.scroll(direction)) }

  /// The user clicks a mark's X.
  public func dismissAsUser(_ id: AnnotationID) {
    annotations.removeAll { $0.id == id }
    onUserDismiss?(id)
  }
}

public final class MockSoundPlayer: SoundPlaying {
  public let played = Locked<[SoundCue]>([])
  public init() {}
  public func play(_ cue: SoundCue) { played.update { $0.append(cue) } }
}
