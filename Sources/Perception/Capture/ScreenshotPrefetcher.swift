import Foundation
import Synchronization
import WingsuitCore

/// Compresses each new frame ahead of time while a request is about to go out.
public final class ScreenshotPrefetcher: ScreenshotPrefetching {
  private struct State {
    var tap: FrameTap?
    var ready: EncodedImage?
    var isEncoding = false
  }

  /// Something always moves on a screen. Preparing every single frame kept a whole processor core busy for
  /// as long as the model was thinking.
  static let rest = Duration.milliseconds(250)

  private let source: any FrameSource
  private let encoder: any FrameEncoding
  private let state = Mutex(State())
  /// Held while compressing, so nobody compresses the same frame at the same time.
  private let encoding = NSLock()
  private let queue = DispatchQueue(label: "dev.wingsuit.prefetch", qos: .userInitiated)

  public init(source: any FrameSource, encoder: any FrameEncoding) {
    self.source = source
    self.encoder = encoder
  }

  public func setActive(_ active: Bool) {
    if active {
      guard state.withLock({ $0.tap == nil }) else { return }
      let tap = source.addTap { [weak self] _ in self?.prepareNewest() }
      state.withLock { $0.tap = tap }
      prepareNewest()
    } else {
      let tap = state.withLock { state in
        defer { state.tap = nil }
        return state.tap
      }
      tap?.cancel()
    }
  }

  public func latestScreenshot() throws -> EncodedImage {
    guard let frame = source.latestFrame else { throw CaptureError.noFrameAvailable }
    return try image(of: frame)
  }

  /// Runs on the capture queue, so it only hands the work on. While one frame is being compressed,
  /// newer ones wait, and only the newest is taken next.
  private func prepareNewest() {
    let shouldStart = state.withLock { state in
      guard !state.isEncoding else { return false }
      state.isEncoding = true
      return true
    }
    guard shouldStart else { return }
    queue.async { [weak self] in
      guard let self else { return }
      var last: UInt64?
      while let frame = self.source.latestFrame, frame.sequence != last {
        last = frame.sequence
        _ = try? self.image(of: frame)
        if self.state.withLock({ $0.tap == nil }) { break }
        Thread.sleep(forTimeInterval: Self.rest.seconds)
        if self.state.withLock({ $0.tap == nil }) { break }
      }
      self.state.withLock { $0.isEncoding = false }
    }
  }

  private func image(of frame: Frame) throws -> EncodedImage {
    try encoding.withLock {
      if let ready = state.withLock({ $0.ready }), ready.frameSequence == frame.sequence,
        ready.capturedAt == frame.capturedAt
      {
        return ready
      }
      let image = try encoder.encode(frame, options: .screenshot)
      state.withLock { $0.ready = image }
      return image
    }
  }
}
