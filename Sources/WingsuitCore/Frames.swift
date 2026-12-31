import CoreVideo
import Foundation

/// Shares a captured pixel buffer between threads. The buffer is IOSurface-backed and must be
/// treated as read-only: ScreenCaptureKit owns the memory.
public final class FramePixels: @unchecked Sendable {
  public let buffer: CVPixelBuffer

  public init(_ buffer: CVPixelBuffer) {
    self.buffer = buffer
  }

  public var size: PixelSize {
    PixelSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
  }
}

/// One video frame of a display. Cheap to copy: the pixels are shared, not duplicated.
///
/// Holding on to frames starves the capture stream, because it recycles a small pool of buffers.
/// Keep a frame only as long as it takes to read or encode it.
public struct Frame: Sendable {
  /// Counts up from 1 within a capture session.
  public var sequence: UInt64
  /// When the display showed this frame.
  public var capturedAt: MonotonicTime
  /// `imageSize` equals the pixel buffer's size.
  public var geometry: FrameGeometry
  /// BGRA, 8 bits per channel.
  public var pixels: FramePixels
  /// Areas that changed since the previous frame, as reported by the system. Nil when unknown.
  public var dirtyRects: [ScreenRect]?

  public init(
    sequence: UInt64, capturedAt: MonotonicTime, geometry: FrameGeometry, pixels: FramePixels,
    dirtyRects: [ScreenRect]? = nil
  ) {
    self.sequence = sequence
    self.capturedAt = capturedAt
    self.geometry = geometry
    self.pixels = pixels
    self.dirtyRects = dirtyRects
  }

  public var displayID: DisplayID { geometry.displayID }
}

public struct CaptureConfiguration: Sendable, Equatable {
  public var displayID: DisplayID
  public var framesPerSecond: Int
  public var queueDepth: Int
  /// Length of history kept for keyframes.
  public var historySeconds: Double
  /// Apps left out of the picture entirely. Wingsuit always adds itself, so it never sees its own
  /// bar, cards, cursor or drawings.
  public var excludedBundleIDs: Set<String>
  /// Windows left out one by one.
  public var excludedWindowIDs: Set<UInt32>
  /// Windows of an excluded app to capture anyway. Only the test fixture uses this.
  public var exceptedWindowIDs: Set<UInt32>
  /// Whether the user's pointer is drawn into frames.
  public var showsPointer: Bool

  public init(
    displayID: DisplayID, framesPerSecond: Int = 30, queueDepth: Int = 3,
    historySeconds: Double = 2, excludedBundleIDs: Set<String> = [AppIdentity.bundleID],
    excludedWindowIDs: Set<UInt32> = [], exceptedWindowIDs: Set<UInt32> = [],
    showsPointer: Bool = false
  ) {
    self.displayID = displayID
    self.framesPerSecond = framesPerSecond
    self.queueDepth = queueDepth
    self.historySeconds = historySeconds
    self.excludedBundleIDs = excludedBundleIDs
    self.excludedWindowIDs = excludedWindowIDs
    self.exceptedWindowIDs = exceptedWindowIDs
    self.showsPointer = showsPointer
  }
}

/// The live video feed of one display. Implemented in `Perception` on `SCStream`.
///
/// The stream stays warm between tasks, so reading a frame never waits for capture to start.
public protocol FrameSource: Sendable {
  /// Starts capturing, or reconfigures a running stream. Returns after the first frame arrived.
  /// Throws `CaptureError.permissionDenied` without Screen Recording permission.
  func start(_ configuration: CaptureConfiguration) async throws

  func stop() async

  /// What's being captured, or nil when stopped.
  var configuration: CaptureConfiguration? { get }

  /// The newest frame. Lock-free or nearly so, callable from any thread, never suspends.
  ///
  /// The system sends no new frame while nothing changes on screen, so an old `capturedAt` means
  /// the screen has been still since then, not that the frame is stale.
  var latestFrame: Frame? { get }

  /// Frames from the history buffer captured after `time`, oldest first.
  func frames(since time: MonotonicTime) -> [Frame]

  /// Calls `tap` for each frame, on the capture queue, before anything else sees it. Keep the work
  /// under 2 ms. The change watcher uses this. Capture stops calling it when the token is released.
  func addTap(_ tap: @escaping @Sendable (Frame) -> Void) -> FrameTap

  /// Each new frame, for consumers that can lag behind. Only the newest unread frame is kept.
  func frameStream() -> AsyncStream<Frame>
}

/// Keeps a frame tap registered. Releasing it, or calling `cancel()`, removes the tap.
public final class FrameTap: Sendable {
  private let onCancel: @Sendable () -> Void

  public init(onCancel: @escaping @Sendable () -> Void) {
    self.onCancel = onCancel
  }

  public func cancel() { onCancel() }

  deinit { onCancel() }
}

public enum CaptureError: Error, Sendable, Equatable {
  case permissionDenied
  case displayNotFound(DisplayID)
  case noFrameAvailable
  case systemStopped(String)
  case failed(String)
}

/// A compressed picture ready to send to a model.
public struct EncodedImage: Sendable, Hashable {
  public enum Format: String, Sendable, Hashable, Codable {
    case jpeg, png
    public var mediaType: String { "image/\(rawValue)" }
  }

  public var data: Data
  public var format: Format
  /// What the image shows. `geometry.imageSize` is the encoded size, so the model's coordinates
  /// convert with this geometry and no other.
  public var geometry: FrameGeometry
  public var frameSequence: UInt64
  public var capturedAt: MonotonicTime
  /// What it shows when it isn't the screen, such as a window on another desktop. No position in it is a place to click.
  public var caption: String?

  public init(
    data: Data, format: Format, geometry: FrameGeometry, frameSequence: UInt64,
    capturedAt: MonotonicTime, caption: String? = nil
  ) {
    self.data = data
    self.format = format
    self.geometry = geometry
    self.frameSequence = frameSequence
    self.capturedAt = capturedAt
    self.caption = caption
  }

  public var size: PixelSize { geometry.imageSize }
}

public struct ImageEncodeOptions: Sendable, Hashable {
  /// The image is scaled down to fit inside this. It's never scaled up.
  public var bounds: PixelSize
  /// JPEG quality, 0 to 1.
  public var quality: Double
  public var format: EncodedImage.Format
  /// Part of the desktop to crop to. Nil means the whole frame.
  public var region: ScreenRect?

  public init(
    bounds: PixelSize, quality: Double = 0.7, format: EncodedImage.Format = .jpeg,
    region: ScreenRect? = nil
  ) {
    self.bounds = bounds
    self.quality = quality
    self.format = format
    self.region = region
  }

  /// The full-screen picture sent each turn.
  public static let screenshot = ImageEncodeOptions(bounds: PixelSize(width: 1280, height: 800))
  /// The small in-between pictures that show motion.
  public static let keyframe = ImageEncodeOptions(
    bounds: PixelSize(width: 640, height: 400), quality: 0.6)

  /// A close-up at the best resolution the frame has, for the `zoom` action.
  public static func zoom(_ region: ScreenRect) -> ImageEncodeOptions {
    ImageEncodeOptions(
      bounds: PixelSize(width: 1280, height: 800), quality: 0.8, region: region)
  }
}

/// Scales, crops and compresses frames. Implemented in `Perception`.
public protocol FrameEncoding: Sendable {
  /// Synchronous and safe to call from any thread. Target: under 15 ms for a screenshot.
  func encode(_ frame: Frame, options: ImageEncodeOptions) throws -> EncodedImage
}

/// Keeps the newest screenshot encoded ahead of time (§5a.6), so a request can go out right after
/// the last tool result. Implemented in `Perception`.
public protocol ScreenshotPrefetching: Sendable {
  /// Turn on while the model is streaming its reply, off when idle.
  func setActive(_ active: Bool)

  /// The newest screenshot. Returns the prepared one when it shows the latest frame, and encodes on
  /// the spot otherwise.
  func latestScreenshot() throws -> EncodedImage
}
