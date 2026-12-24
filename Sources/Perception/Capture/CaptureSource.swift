import CoreMedia
import Foundation
@preconcurrency import ScreenCaptureKit
import Synchronization
import WingsuitCore

/// The live picture of one display. Stays running between tasks, so looking never waits.
public final class CaptureSource: NSObject, FrameSource {
  private struct State {
    var configuration: CaptureConfiguration?
    var latest: Frame?
    var history = FrameHistory(seconds: 2)
    var taps: [Int: @Sendable (Frame) -> Void] = [:]
    var nextTap = 0
    var sequence: UInt64 = 0
    var session: Session?
    var firstFrameWaiters: [CheckedContinuation<Bool, Never>] = []
  }

  /// One running stream. A new one replaces it after an error.
  ///
  /// `@unchecked Sendable`: both are set once, and `SCStream` takes calls from any thread.
  private final class Session: @unchecked Sendable {
    let stream: SCStream
    let geometry: FrameGeometry
    init(stream: SCStream, geometry: FrameGeometry) {
      self.stream = stream
      self.geometry = geometry
    }
  }

  private let state = Mutex(State())
  private let frames = Broadcaster<Frame>()
  private let queue = DispatchQueue(label: "dev.wingsuit.capture", qos: .userInteractive)
  /// Only touched on `queue`.
  private nonisolated(unsafe) let copier = FrameCopier()
  private let upkeep = Mutex<Task<Void, Never>?>(nil)

  public override init() { super.init() }

  deinit { upkeep.withLock { $0 }?.cancel() }

  // MARK: FrameSource

  public var configuration: CaptureConfiguration? { state.withLock { $0.configuration } }
  public var latestFrame: Frame? { state.withLock { $0.latest } }

  public func frames(since time: MonotonicTime) -> [Frame] {
    state.withLock { $0.history.since(time) }
  }

  public func addTap(_ tap: @escaping @Sendable (Frame) -> Void) -> FrameTap {
    let id = state.withLock { state in
      defer { state.nextTap += 1 }
      state.taps[state.nextTap] = tap
      return state.nextTap
    }
    return FrameTap { [weak self] in self?.state.withLock { _ = $0.taps.removeValue(forKey: id) } }
  }

  public func frameStream() -> AsyncStream<Frame> {
    frames.subscribe(buffering: .bufferingNewest(1))
  }

  public func start(_ configuration: CaptureConfiguration) async throws {
    guard CGPreflightScreenCaptureAccess() else { throw CaptureError.permissionDenied }
    let (current, session) = state.withLock { ($0.configuration, $0.session) }
    if current == configuration, session != nil, latestFrame != nil { return }
    let began = MonotonicTime.now()
    try await open(configuration)
    guard await waitForFirstFrame() else {
      await stop()
      throw CaptureError.noFrameAvailable
    }
    LatencyRecorder.shared.record(.captureStart, from: began)
  }

  public func stop() async {
    upkeep.withLock { task in
      task?.cancel()
      task = nil
    }
    let (session, waiters) = state.withLock { state in
      defer {
        state.session = nil
        state.configuration = nil
        state.latest = nil
        state.history.removeAll()
        state.firstFrameWaiters = []
      }
      return (state.session, state.firstFrameWaiters)
    }
    for waiter in waiters { waiter.resume(returning: false) }
    try? await session?.stream.stopCapture()
  }

  // MARK: Stream

  private func open(_ configuration: CaptureConfiguration) async throws {
    let content: SCShareableContent
    do {
      content = try await SCShareableContent.excludingDesktopWindows(
        false, onScreenWindowsOnly: false)
    } catch {
      throw Self.translate(error)
    }
    guard let display = content.displays.first(where: { $0.displayID == configuration.displayID })
    else { throw CaptureError.displayNotFound(configuration.displayID) }
    let (filter, isSelfExcluded) = Self.filter(display, content, configuration)
    let geometry = Self.geometry(of: display)

    let settings = SCStreamConfiguration()
    settings.width = geometry.imageSize.width
    settings.height = geometry.imageSize.height
    settings.pixelFormat = kCVPixelFormatType_32BGRA
    settings.colorSpaceName = CGColorSpace.sRGB
    settings.minimumFrameInterval = CMTime(
      value: 1, timescale: CMTimeScale(max(1, configuration.framesPerSecond)))
    // One buffer is held as the newest frame, so the stream gets one more to work with.
    settings.queueDepth = max(3, configuration.queueDepth) + 1
    settings.showsCursor = configuration.showsPointer
    settings.capturesAudio = false

    let stream = SCStream(filter: filter, configuration: settings, delegate: self)
    do {
      try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
      let session = Session(stream: stream, geometry: geometry)
      let old = state.withLock { state in
        defer {
          state.session = session
          state.configuration = configuration
          state.latest = nil
          state.history = FrameHistory(seconds: configuration.historySeconds)
        }
        return state.session
      }
      try? await old?.stream.stopCapture()
      try await stream.startCapture()
    } catch {
      state.withLock { if $0.session?.stream === stream { $0.session = nil } }
      throw Self.translate(error)
    }
    if !isSelfExcluded { hideOwnWindowsOnceTheyExist(stream, configuration) }
  }

  /// The filter works by app. Until Wingsuit has a window, the system doesn't list it, so look again
  /// until it does. After that, every window it ever opens stays out of the picture.
  private func hideOwnWindowsOnceTheyExist(
    _ stream: SCStream, _ configuration: CaptureConfiguration
  ) {
    let task = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(500))
        guard let self, self.state.withLock({ $0.session?.stream === stream }) else { return }
        guard
          let content = try? await SCShareableContent.excludingDesktopWindows(
            false, onScreenWindowsOnly: false),
          let display = content.displays.first(where: { $0.displayID == configuration.displayID })
        else { continue }
        let (filter, isSelfExcluded) = Self.filter(display, content, configuration)
        guard isSelfExcluded else { continue }
        if (try? await stream.updateContentFilter(filter)) != nil { return }
      }
    }
    upkeep.withLock { current in
      current?.cancel()
      current = task
    }
  }

  private static func filter(
    _ display: SCDisplay, _ content: SCShareableContent, _ configuration: CaptureConfiguration
  ) -> (SCContentFilter, isSelfExcluded: Bool) {
    let ownPID = getpid()
    let excluded = content.applications.filter {
      configuration.excludedBundleIDs.contains($0.bundleIdentifier) || $0.processID == ownPID
    }
    let excludedPIDs = Set(excluded.map(\.processID))
    // An exception flips the rule for one window: shown if its app is excluded, hidden otherwise.
    let exceptions = content.windows.filter { window in
      let isAppExcluded =
        window.owningApplication.map { excludedPIDs.contains($0.processID) } ?? false
      return isAppExcluded
        ? configuration.exceptedWindowIDs.contains(window.windowID)
        : configuration.excludedWindowIDs.contains(window.windowID)
    }
    return (
      SCContentFilter(
        display: display, excludingApplications: excluded, exceptingWindows: exceptions),
      excludedPIDs.contains(ownPID)
    )
  }

  private static func geometry(of display: SCDisplay) -> FrameGeometry {
    let bounds = CGDisplayBounds(display.displayID)
    let mode = CGDisplayCopyDisplayMode(display.displayID)
    let scale = mode.map { Double($0.pixelWidth) / Double(max($0.width, 1)) } ?? 1
    return FrameGeometry(
      displayID: display.displayID,
      region: ScreenRect(
        x: bounds.minX, y: bounds.minY, width: bounds.width, height: bounds.height),
      imageSize: PixelSize(
        width: Int((bounds.width * scale).rounded()), height: Int((bounds.height * scale).rounded())
      ))
  }

  private func waitForFirstFrame() async -> Bool {
    let timeout = Task { [weak self] in
      try? await Task.sleep(for: .seconds(3))
      let waiters = self?.state.withLock { state in
        defer { state.firstFrameWaiters = [] }
        return state.firstFrameWaiters
      }
      for waiter in waiters ?? [] { waiter.resume(returning: false) }
    }
    defer { timeout.cancel() }
    return await withCheckedContinuation { continuation in
      let hasFrame = state.withLock { state in
        if state.latest == nil { state.firstFrameWaiters.append(continuation) }
        return state.latest != nil
      }
      if hasFrame { continuation.resume(returning: true) }
    }
  }

  /// Sleep, a new display arrangement or a system hiccup end the stream. Come back with growing
  /// pauses, unless the permission is gone or someone stopped it on purpose.
  private func recover(from stream: SCStream) {
    let configuration = state.withLock { state -> CaptureConfiguration? in
      guard state.session?.stream === stream else { return nil }
      state.session = nil
      return state.configuration
    }
    guard let configuration else { return }
    let task = Task { [weak self] in
      var pause = Duration.milliseconds(300)
      while !Task.isCancelled {
        try? await Task.sleep(for: pause)
        guard let self, !Task.isCancelled else { return }
        guard CGPreflightScreenCaptureAccess() else {
          await self.stop()
          return
        }
        if (try? await self.open(configuration)) != nil { return }
        pause = min(pause * 2, .seconds(10))
      }
    }
    upkeep.withLock { current in
      current?.cancel()
      current = task
    }
  }

  private static func translate(_ error: any Error) -> CaptureError {
    if let error = error as? CaptureError { return error }
    guard let error = error as? SCStreamError else {
      return .failed(error.localizedDescription)
    }
    switch error.code {
    case .userDeclined, .missingEntitlements: return .permissionDenied
    case .systemStoppedStream: return .systemStopped(error.localizedDescription)
    default: return .failed(error.localizedDescription)
    }
  }
}

extension CaptureSource: SCStreamOutput, SCStreamDelegate {
  /// Runs on the capture queue.
  public func stream(
    _ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
    of type: SCStreamOutputType
  ) {
    guard type == .screen, sampleBuffer.isValid, let pixels = sampleBuffer.imageBuffer,
      let attachments = CMSampleBufferGetSampleAttachmentsArray(
        sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
      let info = attachments.first, let raw = info[.status] as? Int,
      // Idle means nothing changed. Such buffers carry no new picture.
      SCFrameStatus(rawValue: raw) == .complete
    else { return }
    let capturedAt =
      (info[.displayTime] as? UInt64).map { MonotonicTime(machTicks: $0) } ?? .now()

    let (frame, taps, waiters, wantsCopy) = state.withLock {
      state -> (Frame?, [@Sendable (Frame) -> Void], [CheckedContinuation<Bool, Never>], Bool) in
      guard let session = state.session, session.stream === stream else {
        return (nil, [], [], false)
      }
      state.sequence += 1
      let picture = FramePixels(pixels)
      let geometry = session.geometry.resized(to: picture.size)
      let frame = Frame(
        sequence: state.sequence, capturedAt: capturedAt, geometry: geometry, pixels: picture,
        dirtyRects: Self.dirtyRects(info, geometry))
      state.latest = frame
      defer { state.firstFrameWaiters = [] }
      return (
        frame, Array(state.taps.values), state.firstFrameWaiters,
        state.history.wants(capturedAt)
      )
    }
    guard let frame else { return }
    for tap in taps { tap(frame) }
    for waiter in waiters { waiter.resume(returning: true) }
    frames.send(frame)
    if wantsCopy, let copy = copier.copy(frame, fitting: FrameHistory.copySize) {
      state.withLock { $0.history.append(copy) }
    }
  }

  public func stream(_ stream: SCStream, didStopWithError error: any Error) {
    if let error = error as? SCStreamError, error.code == .userStopped {
      Task { await stop() }
    } else {
      recover(from: stream)
    }
  }

  private static func dirtyRects(
    _ info: [SCStreamFrameInfo: Any], _ geometry: FrameGeometry
  ) -> [ScreenRect]? {
    guard let values = info[.dirtyRects] as? [NSValue] else { return nil }
    return values.map { value in
      let rect = value.rectValue
      return PixelCrop(
        x: Int(rect.minX), y: Int(rect.minY), width: Int(rect.width.rounded(.up)),
        height: Int(rect.height.rounded(.up))
      ).region(in: geometry)
    }
  }
}
