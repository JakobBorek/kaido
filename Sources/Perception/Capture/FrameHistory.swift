import CoreVideo
import WingsuitCore

/// The last two seconds, as small copies.
///
/// The capture stream recycles only a few full-size buffers. Keeping them would stop the stream, so
/// history holds downscaled copies from its own pool. They're sharp enough for keyframes, which is
/// what history is for.
struct FrameHistory: Sendable {
  static let copySize = PixelSize(width: 960, height: 600)
  /// Plenty to pick keyframes from. Every copy costs several milliseconds.
  static let interval = Duration.milliseconds(150)

  var seconds: Double
  private var frames: [Frame] = []

  init(seconds: Double) { self.seconds = seconds }

  func wants(_ time: MonotonicTime) -> Bool {
    guard let last = frames.last else { return true }
    return time - last.capturedAt >= Self.interval
  }

  mutating func append(_ frame: Frame) {
    frames.append(frame)
    let limit = Duration.seconds(seconds)
    // The newest frame before the limit stays: it shows how the screen looked at that moment.
    while frames.count > 2, frame.capturedAt - frames[1].capturedAt > limit { frames.removeFirst() }
  }

  func since(_ time: MonotonicTime) -> [Frame] { frames.filter { $0.capturedAt > time } }

  mutating func removeAll() { frames.removeAll() }

  var count: Int { frames.count }
}

/// Makes the small copies. Used on the capture queue only.
final class FrameCopier {
  private var pool: CVPixelBufferPool?
  private var poolSize = PixelSize(width: 0, height: 0)

  func copy(_ frame: Frame, fitting bounds: PixelSize) -> Frame? {
    let size = frame.geometry.imageSize.fitted(in: bounds)
    guard let buffer = buffer(size),
      PixelScaler.scale(frame.pixels.buffer, crop: nil, into: buffer)
    else { return nil }
    var copy = frame
    copy.pixels = FramePixels(buffer)
    copy.geometry = frame.geometry.resized(to: size)
    return copy
  }

  private func buffer(_ size: PixelSize) -> CVPixelBuffer? {
    if pool == nil || poolSize != size {
      let attributes: [CFString: Any] = [
        kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey: size.width, kCVPixelBufferHeightKey: size.height,
        kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
      ]
      pool = nil
      CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
      poolSize = size
    }
    guard let pool else { return nil }
    var buffer: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
    return buffer
  }
}
