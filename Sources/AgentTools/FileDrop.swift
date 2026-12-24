import AppKit
import WingsuitCore

/// AppKit owns the drag pasteboard. A short-lived nonactivating source receives only the
/// actuator's tagged press. Never fake a drop with a click into an unknown destination.
@MainActor
final class FileDrop: NSView, NSDraggingSource {
  private let url: URL
  private var result: Bool?
  private var started = false
  private var armed = true

  init(url: URL) {
    self.url = url
    super.init(frame: .zero)
  }

  required init?(coder: NSCoder) { nil }

  override func hitTest(_ point: NSPoint) -> NSView? { self }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func mouseDown(with event: NSEvent) {
    guard armed, !started, let cgEvent = event.cgEvent, SyntheticEvent.isSynthetic(cgEvent) else {
      return
    }
    started = true
    let item = NSDraggingItem(pasteboardWriter: url as NSURL)
    item.setDraggingFrame(
      bounds, contents: NSImage(systemSymbolName: "doc.fill", accessibilityDescription: "File"))
    let session = beginDraggingSession(with: [item], event: event, source: self)
    session.animatesToStartingPositionsOnCancelOrFail = false
  }

  func draggingSession(
    _ session: NSDraggingSession,
    sourceOperationMaskFor context: NSDraggingContext
  ) -> NSDragOperation {
    armed && context == .outsideApplication ? .copy : []
  }

  func draggingSession(
    _ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation
  ) {
    result = operation.contains(.copy)
  }

  nonisolated static func startPoint(for point: ScreenPoint, in region: ScreenRect) throws
    -> ScreenPoint
  {
    guard region.width >= 160, region.height >= 60, region.contains(point) else {
      throw FileFailure.destination
    }
    return ScreenPoint(
      x: point.x + (point.x > region.center.x ? -64 : 64),
      y: min(max(region.minY + 24, point.y), region.maxY - 24))
  }

  func deliver(
    at point: ScreenPoint, in region: ScreenRect, actuator: any Actuating, speed: ActionSpeed,
    permitted: @Sendable () -> Bool
  ) async throws {
    let start = try Self.startPoint(for: point, in: region)
    guard let screen = NSScreen.screens.first else { throw FileFailure.destination }
    let side = DesignTokens.Size.agentCursor
    let rect = ScreenRect(x: start.x - side / 2, y: start.y - side / 2, width: side, height: side)
    let panel = NSPanel(
      contentRect: rect.appKitRect(mainDisplayHeight: screen.frame.height),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isReleasedWhenClosed = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    let icon = NSImageView(frame: CGRect(origin: .zero, size: NSSize(width: side, height: side)))
    icon.image = NSImage(systemSymbolName: "doc.fill", accessibilityDescription: "Attachment")
    icon.contentTintColor = DesignTokens.Palette.skySignal.nsColor
    icon.imageScaling = .scaleProportionallyUpOrDown
    icon.autoresizingMask = [.width, .height]
    panel.hasShadow = false
    panel.level = .screenSaver
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.contentView = self
    addSubview(icon)
    panel.orderFrontRegardless()
    defer {
      armed = false
      panel.orderOut(nil)
      panel.contentView = nil
    }
    let location = NSPoint(x: start.x, y: screen.frame.height - start.y)
    guard permitted(),
      NSWindow.windowNumber(at: location, belowWindowWithWindowNumber: 0) == panel.windowNumber
    else {
      throw FileFailure.destination
    }
    try Task.checkCancellation()
    _ = try await actuator.perform(.drag(from: start, to: point, modifiers: []), speed: speed)
    let until = ContinuousClock.now.advanced(by: .seconds(2))
    while result == nil && ContinuousClock.now < until {
      try await Task.sleep(for: .milliseconds(10))
    }
    guard result == true else { throw FileFailure.drop }
  }
}
