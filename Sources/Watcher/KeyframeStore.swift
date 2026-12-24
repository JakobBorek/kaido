import Accelerate
import CoreVideo
import Foundation
import Synchronization
import WingsuitCore

/// Small copies of the frames in which something changed.
///
/// The capture stream recycles only a few buffers, so originals are let go within milliseconds. Copying
/// happens on its own queue, because it would take too long on the capture queue.
final class KeyframeStore: Sendable {
  private struct Entry {
    var keyframe: Keyframe
    /// Mean brightness per tile, to tell two pictures apart cheaply.
    var signature: [UInt8]
  }

  private let entries = Mutex<[Entry]>([])
  private let queue = DispatchQueue(label: "dev.wingsuit.watcher.keyframes", qos: .userInitiated)
  private static let capacity = 24
  private static let bounds = PixelSize(width: 640, height: 400)

  func add(_ frame: Frame, region: ScreenRect, signature: [UInt8]) {
    queue.async { [self] in
      guard let copy = Self.copy(frame) else { return }
      entries.withLock { entries in
        if entries.count >= Self.capacity { entries.removeFirst() }
        entries.append(
          Entry(keyframe: Keyframe(frame: copy, changedRegion: region), signature: signature))
      }
    }
  }

  func removeAll() { queue.async { [self] in entries.withLock { $0.removeAll() } } }

  /// The most different pictures, so three of them tell the story instead of showing one moment thrice.
  func best(since time: MonotonicTime, limit: Int, excluding newest: UInt64) -> [Keyframe] {
    guard limit > 0 else { return [] }
    queue.sync {}
    var candidates = entries.withLock { entries in
      entries.filter { $0.keyframe.frame.capturedAt > time && $0.keyframe.frame.sequence != newest }
    }
    guard !candidates.isEmpty else { return [] }
    // The first reaction always belongs to the story.
    var chosen = [candidates.removeFirst()]
    while chosen.count < limit, !candidates.isEmpty {
      let distances = candidates.map { candidate in
        chosen.map { Self.distance($0.signature, candidate.signature) }.min() ?? 0
      }
      guard let farthest = distances.max(), farthest > 40,
        let index = distances.firstIndex(of: farthest)
      else { break }
      chosen.append(candidates.remove(at: index))
    }
    return chosen.map(\.keyframe).sorted { $0.frame.capturedAt < $1.frame.capturedAt }
  }

  private static func distance(_ a: [UInt8], _ b: [UInt8]) -> Int {
    zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
  }

  private static func copy(_ frame: Frame) -> Frame? {
    let source = frame.pixels.buffer
    let size = frame.geometry.imageSize.fitted(in: bounds)
    var created: CVPixelBuffer?
    let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary
    CVPixelBufferCreate(
      nil, size.width, size.height, kCVPixelFormatType_32BGRA, attributes, &created)
    guard let target = created, CVPixelBufferLockBaseAddress(source, .readOnly) == kCVReturnSuccess
    else { return nil }
    defer { CVPixelBufferUnlockBaseAddress(source, .readOnly) }
    CVPixelBufferLockBaseAddress(target, [])
    defer { CVPixelBufferUnlockBaseAddress(target, []) }
    var input = buffer(source)
    var output = buffer(target)
    guard
      vImageScale_ARGB8888(&input, &output, nil, vImage_Flags(kvImageEdgeExtend)) == kvImageNoError
    else { return nil }
    var copy = frame
    copy.pixels = FramePixels(target)
    copy.geometry = frame.geometry.resized(to: size)
    return copy
  }

  private static func buffer(_ pixels: CVPixelBuffer) -> vImage_Buffer {
    vImage_Buffer(
      data: CVPixelBufferGetBaseAddress(pixels),
      height: vImagePixelCount(CVPixelBufferGetHeight(pixels)),
      width: vImagePixelCount(CVPixelBufferGetWidth(pixels)),
      rowBytes: CVPixelBufferGetBytesPerRow(pixels))
  }
}
