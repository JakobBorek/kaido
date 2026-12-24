import AppKit
import ScreenCaptureKit
import SwiftUI
import WingsuitCore

public enum SnapshotError: Error {
  case noDisplay
  case windowsNotVisible
}

/// The backdrop behind a gallery scene, and the camera that photographs it.
///
/// Glass samples what's behind its window, so scenes have to be real windows on the real screen.
/// The capture filter lists only the stage's own windows.
@MainActor
public final class Stage: GalleryStage {
  public let region: ScreenRect
  public let display: DisplayInfo
  private let backdrop: NSWindow
  private var windows: [NSWindow] = []
  private var ownedWindows: [NSWindow] = []
  private let appearance: NSAppearance?
  private let isEverywhere: Bool

  /// `isEverywhere` shows it on every desktop, also above another app in full screen. That works only
  /// for an app without a Dock icon.
  public init(size: CGSize, isDark: Bool, screen: NSScreen? = nil, isEverywhere: Bool = false)
    throws
  {
    self.isEverywhere = isEverywhere
    guard let screen = screen ?? NSScreen.main ?? NSScreen.screens.first,
      let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
      let mainHeight = NSScreen.screens.first?.frame.height
    else { throw SnapshotError.noDisplay }
    let size = CGSize(
      width: min(size.width, screen.frame.width), height: min(size.height, screen.frame.height))
    let frame = NSRect(
      x: screen.frame.midX - size.width / 2, y: screen.frame.midY - size.height / 2,
      width: size.width, height: size.height
    ).integral
    region = ScreenRect(appKitRect: frame, mainDisplayHeight: mainHeight)
    display = DisplayInfo(
      id: number.uint32Value, index: 0, name: screen.localizedName,
      frame: ScreenRect(appKitRect: screen.frame, mainDisplayHeight: mainHeight),
      visibleFrame: ScreenRect(appKitRect: screen.visibleFrame, mainDisplayHeight: mainHeight),
      scale: screen.backingScaleFactor, isMain: true)
    appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
    backdrop = NSWindow(
      contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    backdrop.isReleasedWhenClosed = false
    backdrop.level = .floating
    backdrop.isOpaque = true
    backdrop.appearance = appearance
    backdrop.contentView = NSHostingView(rootView: Backdrop(isDark: isDark))
    if isEverywhere { backdrop.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary] }
    backdrop.orderFrontRegardless()
  }

  public func show<Content: View>(_ view: Content, at origin: CGPoint?) {
    let host = NSHostingView(rootView: view)
    let size = host.fittingSize
    let stage = backdrop.frame
    let origin =
      origin ?? CGPoint(x: (stage.width - size.width) / 2, y: (stage.height - size.height) / 2)
    let window = NSWindow(
      contentRect: NSRect(
        x: stage.minX + origin.x, y: stage.maxY - origin.y - size.height, width: size.width,
        height: size.height),
      styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.isOpaque = false
    window.backgroundColor = .clear
    window.hasShadow = false
    window.contentView = host
    ownedWindows.append(window)
    add(window)
  }

  public func add(_ window: NSWindow) {
    window.appearance = appearance
    if isEverywhere { window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary] }
    if window.level.rawValue <= backdrop.level.rawValue {
      window.level = NSWindow.Level(rawValue: backdrop.level.rawValue + 1)
    }
    window.orderFrontRegardless()
    windows.append(window)
  }

  /// Photographs the stage at the display's full resolution.
  public func capture() async throws -> CGImage {
    let wanted = Set(([backdrop] + windows).filter(\.isVisible).map { CGWindowID($0.windowNumber) })
    let content = try await SCShareableContent.excludingDesktopWindows(
      false, onScreenWindowsOnly: true)
    let included = content.windows.filter { wanted.contains($0.windowID) }
    guard !included.isEmpty else { throw SnapshotError.windowsNotVisible }
    guard let target = content.displays.first(where: { $0.displayID == display.id }) else {
      throw SnapshotError.noDisplay
    }
    let configuration = SCStreamConfiguration()
    configuration.sourceRect = CGRect(
      x: region.minX - display.frame.minX, y: region.minY - display.frame.minY,
      width: region.width, height: region.height)
    configuration.width = Int(region.width * display.scale)
    configuration.height = Int(region.height * display.scale)
    configuration.showsCursor = false
    return try await SCScreenshotManager.captureImage(
      contentFilter: SCContentFilter(display: target, including: included),
      configuration: configuration)
  }

  public func close() {
    for window in windows { window.orderOut(nil) }
    for window in ownedWindows { window.close() }
    backdrop.close()
  }
}

/// Soft colours and a few shapes, so glass has something to refract.
private struct Backdrop: View {
  var isDark: Bool

  var body: some View {
    ZStack {
      LinearGradient(
        colors: isDark
          ? [Color(red: 0.05, green: 0.08, blue: 0.2), Color(red: 0.16, green: 0.1, blue: 0.24)]
          : [Color(red: 0.74, green: 0.86, blue: 0.97), Color(red: 0.97, green: 0.9, blue: 0.85)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
      Circle().fill(.blue.opacity(isDark ? 0.35 : 0.25)).frame(width: 320).blur(radius: 50)
        .offset(x: -220, y: -120)
      Circle().fill(.orange.opacity(isDark ? 0.25 : 0.3)).frame(width: 260).blur(radius: 50)
        .offset(x: 240, y: 140)
      VStack(alignment: .leading, spacing: 14) {
        ForEach(0..<9, id: \.self) { row in
          RoundedRectangle(cornerRadius: 4).fill(.primary.opacity(0.08))
            .frame(width: [420, 510, 360, 470][row % 4], height: 12)
        }
      }
    }
    .environment(\.colorScheme, isDark ? .dark : .light)
  }
}
