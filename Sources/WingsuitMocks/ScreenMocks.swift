import CoreGraphics
import CoreVideo
import Foundation
import Synchronization
import WingsuitCore

/// A value behind a lock. Every mock keeps its state in one, so tests can read it from any thread.
public final class Locked<Value: Sendable>: Sendable {
  private let mutex: Mutex<Value>
  public init(_ value: Value) { mutex = Mutex(value) }
  public var value: Value {
    get { mutex.withLock { $0 } }
    set { mutex.withLock { $0 = newValue } }
  }
  @discardableResult
  public func update<T: Sendable>(_ change: (inout Value) -> T) -> T {
    mutex.withLock { value in change(&value) }
  }
}

extension DisplayInfo {
  /// The target Mac's built-in display.
  public static let macBook = DisplayInfo(
    id: 1, index: 0, name: "Built-in", frame: ScreenRect(x: 0, y: 0, width: 1512, height: 982),
    visibleFrame: ScreenRect(x: 0, y: 33, width: 1512, height: 870), scale: 2, isMain: true,
    refreshRate: 120)

  /// A 1× display to the right of `macBook`.
  public static let external = DisplayInfo(
    id: 2, index: 1, name: "External", frame: ScreenRect(x: 1512, y: 0, width: 1920, height: 1080),
    scale: 1, isMain: false)
}

public final class MockDisplayManager: DisplayManaging {
  public let list: Locked<[DisplayInfo]>
  public let active: Locked<DisplayID?>
  private let broadcaster = Broadcaster<[DisplayInfo]>()

  public init(_ displays: [DisplayInfo] = [.macBook], active: DisplayID? = nil) {
    list = Locked(displays)
    self.active = Locked(active)
  }

  public func displays() -> [DisplayInfo] { list.value }

  public func activeDisplay() async -> DisplayInfo? {
    active.value.flatMap { id in list.value.first { $0.id == id } } ?? list.value.first
  }

  public func changes() -> AsyncStream<[DisplayInfo]> { broadcaster.subscribe() }

  public func setDisplays(_ displays: [DisplayInfo]) {
    list.value = displays
    broadcaster.send(displays)
  }
}

/// Draws frames without a screen.
public enum SyntheticFrame {
  /// Renders `draw` into a BGRA buffer. The context's origin is the top-left corner, in points of
  /// the display.
  public static func make(
    display: DisplayInfo = .macBook, sequence: UInt64 = 1, at time: MonotonicTime = .now(),
    pixelSize: PixelSize? = nil, dirtyRects: [ScreenRect]? = nil,
    draw: (CGContext) -> Void = { _ in }
  ) -> Frame {
    let size = pixelSize ?? PixelSize(width: 756, height: 491)
    var buffer: CVPixelBuffer?
    let attributes: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]]
    let status = CVPixelBufferCreate(
      nil, size.width, size.height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer)
    guard status == kCVReturnSuccess, let buffer else {
      preconditionFailure("couldn't create a \(size) pixel buffer: \(status)")
    }
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    guard
      let context = CGContext(
        data: CVPixelBufferGetBaseAddress(buffer), width: size.width, height: size.height,
        bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
          | CGBitmapInfo.byteOrder32Little.rawValue)
    else { preconditionFailure("couldn't create a bitmap context") }
    context.setFillColor(CGColor(gray: 0.95, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height))
    context.translateBy(x: 0, y: Double(size.height))
    context.scaleBy(
      x: Double(size.width) / display.frame.width, y: -Double(size.height) / display.frame.height)
    draw(context)
    return Frame(
      sequence: sequence, capturedAt: time, geometry: display.geometry(imageSize: size),
      pixels: FramePixels(buffer), dirtyRects: dirtyRects)
  }
}

public final class MockFrameSource: FrameSource {
  private struct State {
    var configuration: CaptureConfiguration?
    var history: [Frame] = []
    var taps: [UUID: @Sendable (Frame) -> Void] = [:]
  }

  private let state = Mutex(State())
  private let broadcaster = Broadcaster<Frame>()
  public let startError: Locked<CaptureError?>
  /// The frame that `start` delivers.
  private let firstFrame: @Sendable (CaptureConfiguration) -> Frame

  public init(
    startError: CaptureError? = nil,
    firstFrame: @escaping @Sendable (CaptureConfiguration) -> Frame = { _ in
      SyntheticFrame.make()
    }
  ) {
    self.startError = Locked(startError)
    self.firstFrame = firstFrame
  }

  public func start(_ configuration: CaptureConfiguration) async throws {
    if let error = startError.value { throw error }
    state.withLock { $0.configuration = configuration }
    push(firstFrame(configuration))
  }

  public func stop() async { state.withLock { $0.configuration = nil } }

  public var configuration: CaptureConfiguration? { state.withLock { $0.configuration } }
  public var latestFrame: Frame? { state.withLock { $0.history.last } }

  public func frames(since time: MonotonicTime) -> [Frame] {
    state.withLock { $0.history.filter { $0.capturedAt > time } }
  }

  public func addTap(_ tap: @escaping @Sendable (Frame) -> Void) -> FrameTap {
    let id = UUID()
    state.withLock { $0.taps[id] = tap }
    return FrameTap { [weak self] in _ = self?.state.withLock { $0.taps.removeValue(forKey: id) } }
  }

  public func frameStream() -> AsyncStream<Frame> {
    broadcaster.subscribe(buffering: .bufferingNewest(1))
  }

  /// Delivers a frame as if the display had shown it.
  public func push(_ frame: Frame) {
    let taps = state.withLock { state in
      state.history = Array((state.history + [frame]).suffix(60))
      return Array(state.taps.values)
    }
    for tap in taps { tap(frame) }
    broadcaster.send(frame)
  }
}

/// Returns tiny placeholder data with the correct size and geometry.
public final class MockFrameEncoder: FrameEncoding {
  public let requests = Locked<[ImageEncodeOptions]>([])
  public init() {}

  public func encode(_ frame: Frame, options: ImageEncodeOptions) throws -> EncodedImage {
    requests.update { $0.append(options) }
    var geometry = frame.geometry
    if let region = options.region {
      let pixels = PixelSize(
        width: Int((region.width / frame.geometry.pointsPerPixelX).rounded()),
        height: Int((region.height / frame.geometry.pointsPerPixelY).rounded()))
      geometry = FrameGeometry(
        displayID: frame.displayID, region: region, imageSize: pixels.fitted(in: options.bounds))
    } else {
      geometry = geometry.resized(to: frame.geometry.imageSize.fitted(in: options.bounds))
    }
    return EncodedImage(
      data: Data("mock-\(frame.sequence)".utf8), format: options.format, geometry: geometry,
      frameSequence: frame.sequence, capturedAt: frame.capturedAt)
  }
}

public final class MockScreenshotPrefetcher: ScreenshotPrefetching {
  private let source: any FrameSource
  private let encoder: any FrameEncoding
  public let isActive = Locked(false)

  public init(source: any FrameSource, encoder: any FrameEncoding) {
    self.source = source
    self.encoder = encoder
  }

  public func setActive(_ active: Bool) { isActive.value = active }

  public func latestScreenshot() throws -> EncodedImage {
    guard let frame = source.latestFrame else { throw CaptureError.noFrameAvailable }
    return try encoder.encode(frame, options: .screenshot)
  }
}

/// Reads from and acts on a tree the test provides.
public final class MockAccessibility: AccessibilityReading, AccessibilityActing {
  public enum Action: Sendable, Hashable {
    case press(AXElementID)
    case setValue(AXElementID, String)
    case focus(AXElementID)
    case menu([String])
  }

  public let tree: Locked<AXSnapshot?>
  public let actions = Locked<[Action]>([])
  public let trusted = Locked(true)
  public let secureInput = Locked(false)
  public let menus = Locked<[[String]]>([])
  private let broadcaster = Broadcaster<AXEvent>()

  public init(_ snapshot: AXSnapshot? = nil) { tree = Locked(snapshot) }

  public var isTrusted: Bool { trusted.value }
  /// The real reader forgets its tree after 0.7 seconds.
  public let forgetsTree = Locked(false)
  public var cachedSnapshot: AXSnapshot? { forgetsTree.value ? nil : tree.value }
  public func frontmostApp() async -> AppInfo? { tree.value?.app }

  public func snapshot(_ options: AXSnapshotOptions) async throws -> AXSnapshot {
    guard trusted.value else { throw AccessibilityError.notTrusted }
    guard let snapshot = tree.value else { throw AccessibilityError.noFrontmostApp }
    return snapshot
  }

  public func element(at point: ScreenPoint) async -> AXElement? { tree.value?.element(at: point) }

  public func focusedElement() async -> AXElement? {
    tree.value.flatMap { tree in tree.elements.first { $0.isFocused || $0.id == tree.focusedID } }
  }

  public func isSecureInputActive() async -> Bool {
    if secureInput.value { return true }
    return await focusedElement()?.isSecure ?? false
  }

  public func events() -> AsyncStream<AXEvent> { broadcaster.subscribe() }
  public func startObserving() async {}
  public func stopObserving() async {}

  public func send(_ event: AXEvent) { broadcaster.send(event) }

  public func press(_ id: AXElementID) async throws {
    let element = try find(id)
    guard element.isPressable else { throw AccessibilityError.unsupported(id) }
    actions.update { $0.append(.press(id)) }
  }

  public func setValue(_ id: AXElementID, to text: String) async throws {
    let element = try find(id)
    guard !element.isSecure else { throw AccessibilityError.secureField(id) }
    guard element.isEditable else { throw AccessibilityError.unsupported(id) }
    actions.update { $0.append(.setValue(id, text)) }
    tree.update { tree in
      guard let index = tree?.elements.firstIndex(where: { $0.id == id }) else { return }
      tree?.elements[index].value = text
    }
  }

  public func focus(_ id: AXElementID) async throws {
    _ = try find(id)
    actions.update { $0.append(.focus(id)) }
  }

  public func chooseMenuItem(_ path: [String], pid: Int32?) async throws {
    actions.update { $0.append(.menu(path)) }
  }

  public func menuItems(pid: Int32?) async throws -> [[String]] { menus.value }

  private func find(_ id: AXElementID) throws -> AXElement {
    guard let element = tree.value?[id] else { throw AccessibilityError.elementNotFound(id) }
    return element
  }
}

public struct MockAXCompactor: AXCompacting {
  public init() {}

  public func compact(
    _ snapshot: AXSnapshot, geometry: FrameGeometry, options: AXCompactOptions
  ) -> String {
    let lines = snapshot.elements.map { element in
      let center = geometry.imagePoint(for: element.frame.center)
      return "\(element.id) \(element.role) \"\(element.label)\" \(Int(center.x)),\(Int(center.y))"
    }
    return (["app: \(snapshot.app.name)"] + lines).joined(separator: "\n")
  }
}

/// Settled by default, with every action turning out as expected. Tests script the exceptions.
public final class MockChangeWatcher: ChangeWatching {
  public let currentStatus = Locked(WatcherStatus())
  /// Consumed one per `verdict` call. When empty, actions go as expected.
  public let verdicts: Locked<[EffectVerdict]>
  public let settleOutcome = Locked<SettleOutcome>(.unchanged)
  public let nextKeyframes = Locked<[Keyframe]>([])
  public let expectations = Locked<[ExpectedEffect]>([])
  public let ingestedFrames = Locked(0)
  public let ingestedEvents = Locked<[AXEvent]>([])
  private let nextToken = Locked<UInt64>(0)
  private let broadcaster = Broadcaster<ScreenEvent>()

  public init(verdicts: [EffectVerdict] = []) { self.verdicts = Locked(verdicts) }

  public func ingest(_ frame: Frame) { ingestedFrames.update { $0 += 1 } }
  public func ingest(_ event: AXEvent) { ingestedEvents.update { $0.append(event) } }
  public func reset() {}
  public func events() -> AsyncStream<ScreenEvent> { broadcaster.subscribe() }
  public func send(_ event: ScreenEvent) { broadcaster.send(event) }
  public var status: WatcherStatus { currentStatus.value }

  public func predictEffect(of action: InputAction, target: AXElement?) -> ExpectedEffect {
    ExpectedEffect(kind: .nearTarget, target: target?.frame)
  }

  public func expect(_ effect: ExpectedEffect, from time: MonotonicTime) -> ExpectationToken {
    expectations.update { $0.append(effect) }
    return ExpectationToken(
      id: nextToken.update {
        $0 += 1; return $0
      })
  }

  public func verdict(for token: ExpectationToken, timeout: Duration) async -> EffectVerdict {
    verdicts.update { $0.isEmpty ? .asExpected(at: .now()) : $0.removeFirst() }
  }

  public func waitUntilSettled(since time: MonotonicTime, timeout: Duration) async -> SettleOutcome
  {
    settleOutcome.value
  }

  public func keyframes(since time: MonotonicTime, limit: Int) -> [Keyframe] {
    Array(nextKeyframes.value.suffix(limit))
  }
}
