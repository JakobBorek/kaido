import CoreGraphics
import Foundation
import ImageIO
@preconcurrency import ScreenCaptureKit
import UniformTypeIdentifiers
import WingsuitCore

/// Pictures of what isn't on the screen: a window on another desktop, one behind others, another display. macOS draws every window
/// for itself, so none of it has to come to the front.
enum WindowCamera {
  /// As fine as the pictures of the screen, and tall enough for a window that is.
  static let bounds = PixelSize(width: 1280, height: 1080)

  /// Nil when macOS has none to give, or only an empty one, as for some minimized windows.
  static func picture(of window: CGWindowID) async throws -> CGImage? {
    let content = try await content()
    guard let found = content.windows.first(where: { $0.windowID == window }) else { return nil }
    let filter = SCContentFilter(desktopIndependentWindow: found)
    return try await take(filter, of: found.frame.size)
  }

  /// `leavesOut` says which apps aren't in the picture. This one never is.
  static func picture(
    ofDisplay display: DisplayID, leavesOut: (String) -> Bool
  ) async throws -> CGImage? {
    let content = try await content()
    guard let found = content.displays.first(where: { $0.displayID == display }) else { return nil }
    let hidden = content.applications.filter {
      $0.processID == getpid() || leavesOut($0.bundleIdentifier)
    }
    let filter = SCContentFilter(
      display: found, excludingApplications: hidden, exceptingWindows: [])
    return try await take(filter, of: CGDisplayBounds(display).size)
  }

  private static func content() async throws -> SCShareableContent {
    do {
      return try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
    } catch let error as SCStreamError where error.code == .userDeclined {
      throw CaptureError.permissionDenied
    }
  }

  private static func take(_ filter: SCContentFilter, of size: CGSize) async throws -> CGImage? {
    let scale = Double(max(1, filter.pointPixelScale))
    let pixels = PixelSize(
      width: max(1, Int(size.width * scale)), height: max(1, Int(size.height * scale))
    ).fitted(in: bounds)
    let settings = SCStreamConfiguration()
    (settings.width, settings.height) = (pixels.width, pixels.height)
    settings.showsCursor = false
    settings.scalesToFit = true
    settings.ignoreShadowsSingleWindow = true
    settings.colorSpaceName = CGColorSpace.sRGB
    let image = try await SCScreenshotManager.captureImage(
      contentFilter: filter, configuration: settings)
    return isEmpty(image) ? nil : image
  }

  /// One color all over, or nothing at all. Every real window has at least a bar at the top.
  static func isEmpty(_ image: CGImage) -> Bool {
    let side = 32
    var pixels = [UInt8](repeating: 0, count: side * side * 4)
    let isDrawn = pixels.withUnsafeMutableBytes { bytes in
      guard let space = CGColorSpace(name: CGColorSpace.sRGB),
        let context = CGContext(
          data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8,
          bytesPerRow: side * 4, space: space,
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return false }
      context.interpolationQuality = .medium
      context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
      return true
    }
    guard isDrawn else { return false }
    // The rim is left out: rounded corners are see-through, also in an empty one.
    var (least, most) = ([UInt8](repeating: 255, count: 4), [UInt8](repeating: 0, count: 4))
    for y in 1..<(side - 1) {
      for x in 1..<(side - 1) {
        for channel in 0..<4 {
          let value = pixels[(y * side + x) * 4 + channel]
          least[channel] = min(least[channel], value)
          most[channel] = max(most[channel], value)
        }
      }
    }
    return most[3] < 12 || zip(least, most).allSatisfy { $1 - $0 < 5 }
  }

  static func jpeg(_ image: CGImage) -> Data? {
    let data = NSMutableData()
    guard
      let file = CGImageDestinationCreateWithData(
        data, UTType.jpeg.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(
      file, image, [kCGImageDestinationLossyCompressionQuality: 0.72] as CFDictionary)
    return CGImageDestinationFinalize(file) ? data as Data : nil
  }
}
