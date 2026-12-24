import AppKit
import Synchronization
import WingsuitCore

/// The connected displays. Sizes and positions are always current; names and menu-bar insets come
/// from AppKit and are refreshed whenever the arrangement changes.
public final class DisplayManager: DisplayManaging {
  private struct Details: Sendable {
    var name: String
    var visibleFrame: ScreenRect
    var refreshRate: Double
  }

  private let details = Mutex<[DisplayID: Details]>([:])
  private let feed = Broadcaster<[DisplayInfo]>()

  @MainActor
  public init() {
    readDetails()
    // Lives as long as the app, like the displays themselves.
    NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.readDetails()
        self.feed.send(self.displays())
      }
    }
  }

  public func displays() -> [DisplayInfo] {
    var count: UInt32 = 0
    var ids = [CGDirectDisplayID](repeating: 0, count: 16)
    guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &count) == .success else { return [] }
    // A mirrored display shows what its master shows.
    let active = ids.prefix(Int(count)).filter {
      CGDisplayMirrorsDisplay($0) == kCGNullDirectDisplay
    }
    let known = details.withLock { $0 }
    let mainID = CGMainDisplayID()
    let unnumbered = active.map { id -> DisplayInfo in
      let bounds = CGDisplayBounds(id)
      let frame = ScreenRect(
        x: bounds.minX, y: bounds.minY, width: bounds.width, height: bounds.height)
      let mode = CGDisplayCopyDisplayMode(id)
      let scale = mode.map { Double($0.pixelWidth) / Double(max($0.width, 1)) } ?? 1
      return DisplayInfo(
        id: id, index: 0, name: known[id]?.name ?? "Display", frame: frame,
        visibleFrame: known[id]?.visibleFrame, scale: scale, isMain: id == mainID,
        refreshRate: known[id]?.refreshRate ?? 60)
    }
    return Self.numbered(unnumbered)
  }

  /// The main display is 0. The rest go left to right, then top to bottom.
  static func numbered(_ displays: [DisplayInfo]) -> [DisplayInfo] {
    displays.sorted {
      ($0.isMain ? 0 : 1, $0.frame.x, $0.frame.y) < ($1.isMain ? 0 : 1, $1.frame.x, $1.frame.y)
    }.enumerated().map { index, display in
      var display = display
      display.index = index
      return display
    }
  }

  public func activeDisplay() async -> DisplayInfo? {
    let displays = displays()
    if let window = Self.frontmostWindowFrame(),
      let best = Self.display(holding: window, among: displays)
    {
      return best
    }
    if let location = CGEvent(source: nil)?.location {
      let point = ScreenPoint(x: location.x, y: location.y)
      if let under = displays.first(where: { $0.frame.contains(point) }) { return under }
    }
    return displays.first
  }

  public func changes() -> AsyncStream<[DisplayInfo]> {
    feed.subscribe(buffering: .bufferingNewest(1))
  }

  /// The display showing most of the window.
  static func display(holding window: ScreenRect, among displays: [DisplayInfo]) -> DisplayInfo? {
    let shares = displays.map { ($0, $0.frame.intersection(window)?.area ?? 0) }
    guard let best = shares.max(by: { $0.1 < $1.1 }), best.1 > 0 else { return nil }
    return best.0
  }

  /// Window positions are public information, so this works without any permission.
  private static func frontmostWindowFrame() -> ScreenRect? {
    guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
      let windows = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
    else { return nil }
    for window in windows
    where window[kCGWindowOwnerPID as String] as? Int32 == pid
      && window[kCGWindowLayer as String] as? Int == 0
    {
      guard let bounds = window[kCGWindowBounds as String] as? NSDictionary,
        let rect = CGRect(dictionaryRepresentation: bounds), rect.width > 40, rect.height > 40
      else { continue }
      return ScreenRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
    }
    return nil
  }

  @MainActor
  private func readDetails() {
    guard let mainHeight = NSScreen.screens.first?.frame.height else { return }
    var fresh: [DisplayID: Details] = [:]
    for screen in NSScreen.screens {
      let key = NSDeviceDescriptionKey("NSScreenNumber")
      guard let id = (screen.deviceDescription[key] as? NSNumber)?.uint32Value else { continue }
      fresh[id] = Details(
        name: screen.localizedName,
        visibleFrame: ScreenRect(
          appKitRect: screen.visibleFrame, mainDisplayHeight: mainHeight),
        refreshRate: Double(screen.maximumFramesPerSecond))
    }
    details.withLock { $0 = fresh }
  }
}
