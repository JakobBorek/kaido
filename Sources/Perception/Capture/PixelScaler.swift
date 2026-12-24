import Accelerate
import CoreVideo
import WingsuitCore

/// Scales BGRA pixels on the CPU's vector units.
enum PixelScaler {
  /// `crop` is in the source's pixels. Returns false when the buffers can't be used.
  static func scale(_ source: CVPixelBuffer, crop: PixelCrop?, into target: CVPixelBuffer) -> Bool {
    CVPixelBufferLockBaseAddress(target, [])
    defer { CVPixelBufferUnlockBaseAddress(target, []) }
    guard let base = CVPixelBufferGetBaseAddress(target) else { return false }
    return scale(
      source, crop: crop,
      into: vImage_Buffer(
        data: base, height: vImagePixelCount(CVPixelBufferGetHeight(target)),
        width: vImagePixelCount(CVPixelBufferGetWidth(target)),
        rowBytes: CVPixelBufferGetBytesPerRow(target)))
  }

  static func scale(_ source: CVPixelBuffer, crop: PixelCrop?, into target: vImage_Buffer) -> Bool {
    guard CVPixelBufferGetPixelFormatType(source) == kCVPixelFormatType_32BGRA,
      CVPixelBufferLockBaseAddress(source, .readOnly) == kCVReturnSuccess
    else { return false }
    defer { CVPixelBufferUnlockBaseAddress(source, .readOnly) }
    guard let base = CVPixelBufferGetBaseAddress(source) else { return false }
    let rowBytes = CVPixelBufferGetBytesPerRow(source)
    let crop =
      crop
      ?? PixelCrop(
        x: 0, y: 0, width: CVPixelBufferGetWidth(source), height: CVPixelBufferGetHeight(source))
    var input = vImage_Buffer(
      data: base + crop.y * rowBytes + crop.x * 4, height: vImagePixelCount(crop.height),
      width: vImagePixelCount(crop.width), rowBytes: rowBytes)
    var output = target
    return vImageScale_ARGB8888(&input, &output, nil, vImage_Flags(kvImageEdgeExtend))
      == kvImageNoError
  }
}

struct PixelCrop: Equatable, Sendable {
  var x: Int
  var y: Int
  var width: Int
  var height: Int

  /// The pixels of `region`, grown to whole pixels and kept inside the picture. Nil when nothing of
  /// the region is in the picture.
  init?(_ region: ScreenRect, in geometry: FrameGeometry) {
    guard let visible = region.intersection(geometry.region), !visible.isEmpty else { return nil }
    let size = geometry.imageSize
    let left = (visible.minX - geometry.region.minX) / geometry.pointsPerPixelX
    let top = (visible.minY - geometry.region.minY) / geometry.pointsPerPixelY
    let right = (visible.maxX - geometry.region.minX) / geometry.pointsPerPixelX
    let bottom = (visible.maxY - geometry.region.minY) / geometry.pointsPerPixelY
    // Rounding noise must not add a whole row or column.
    x = max(0, Int((left + 0.001).rounded(.down)))
    y = max(0, Int((top + 0.001).rounded(.down)))
    width = min(size.width, Int((right - 0.001).rounded(.up))) - x
    height = min(size.height, Int((bottom - 0.001).rounded(.up))) - y
    guard width > 0, height > 0 else { return nil }
  }

  init(x: Int, y: Int, width: Int, height: Int) {
    self.x = x
    self.y = y
    self.width = width
    self.height = height
  }

  /// The part of the desktop these pixels show, exactly.
  func region(in geometry: FrameGeometry) -> ScreenRect {
    ScreenRect(
      x: geometry.region.minX + Double(x) * geometry.pointsPerPixelX,
      y: geometry.region.minY + Double(y) * geometry.pointsPerPixelY,
      width: Double(width) * geometry.pointsPerPixelX,
      height: Double(height) * geometry.pointsPerPixelY)
  }
}
