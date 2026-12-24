import Accelerate
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import WingsuitCore

/// Scales, crops and compresses frames for the model.
public struct FrameEncoder: FrameEncoding {
  public init() {}

  public func encode(_ frame: Frame, options: ImageEncodeOptions) throws -> EncodedImage {
    let start = MonotonicTime.now()
    var crop: PixelCrop?
    if let region = options.region {
      guard let pixels = PixelCrop(region, in: frame.geometry) else {
        throw CaptureError.failed("That area isn't on this display.")
      }
      crop = pixels
    }
    let sourceSize =
      crop.map { PixelSize(width: $0.width, height: $0.height) } ?? frame.geometry.imageSize
    let size = sourceSize.fitted(in: options.bounds)
    let image = try scaled(frame, crop: crop, to: size)
    let data = try compress(image, options)
    LatencyRecorder.shared.record(.frameEncode, from: start)
    return EncodedImage(
      data: data, format: options.format,
      geometry: FrameGeometry(
        displayID: frame.displayID,
        region: crop?.region(in: frame.geometry) ?? frame.geometry.region,
        imageSize: size),
      frameSequence: frame.sequence, capturedAt: frame.capturedAt)
  }

  private func scaled(_ frame: Frame, crop: PixelCrop?, to size: PixelSize) throws -> CGImage {
    // The screen is opaque, so the fourth byte is ignored.
    let info =
      CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(
        data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: info),
      let base = context.data
    else { throw CaptureError.failed("Not enough memory for a picture of the screen.") }
    let target = vImage_Buffer(
      data: base, height: vImagePixelCount(size.height), width: vImagePixelCount(size.width),
      rowBytes: context.bytesPerRow)
    guard PixelScaler.scale(frame.pixels.buffer, crop: crop, into: target),
      let image = context.makeImage()
    else { throw CaptureError.failed("The picture of the screen couldn't be read.") }
    return image
  }

  private func compress(_ image: CGImage, _ options: ImageEncodeOptions) throws -> Data {
    let data = NSMutableData()
    let type = options.format == .jpeg ? UTType.jpeg : UTType.png
    guard
      let destination = CGImageDestinationCreateWithData(
        data, type.identifier as CFString, 1, nil)
    else { throw CaptureError.failed("The picture of the screen couldn't be compressed.") }
    CGImageDestinationAddImage(
      destination, image,
      [kCGImageDestinationLossyCompressionQuality: options.quality] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else {
      throw CaptureError.failed("The picture of the screen couldn't be compressed.")
    }
    return data as Data
  }
}
