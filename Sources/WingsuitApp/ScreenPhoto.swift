import AppKit
import ScreenCaptureKit

/// The screen for somebody who's looking at their phone: all of it, with Kaido's own drawings, unlike the pictures a model gets.
enum ScreenPhoto {
  @MainActor
  static func take() async -> URL? {
    let number = NSScreen.main?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
    let wanted = (number as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    guard
      let content = try? await SCShareableContent.excludingDesktopWindows(
        false, onScreenWindowsOnly: true),
      let display = content.displays.first(where: { $0.displayID == wanted })
        ?? content.displays.first
    else { return nil }
    let setup = SCStreamConfiguration()
    // Sharp enough to read on a phone, and small enough to be there at once.
    let width = min(Double(display.width) * 2, 2200)
    setup.width = Int(width)
    setup.height = Int(width * Double(display.height) / Double(max(display.width, 1)))
    let filter = SCContentFilter(display: display, excludingWindows: [])
    guard
      let image = try? await SCScreenshotManager.captureImage(
        contentFilter: filter, configuration: setup),
      let data = NSBitmapImageRep(cgImage: image).representation(
        using: .jpeg, properties: [.compressionFactor: 0.82])
    else { return nil }
    let file = FileManager.default.temporaryDirectory
      .appending(path: "kaido-\(UUID().uuidString).jpg")
    return (try? data.write(to: file, options: .atomic)) == nil ? nil : file
  }
}
