import AppKit
import ApplicationServices
import WingsuitCore

extension AccessibilityService: PointerReading {
  /// Asked at the moment they say "that one". Takes a few milliseconds.
  public func pointing() async -> Pointing? {
    guard let place = CGEvent(source: nil)?.location else { return nil }
    let point = ScreenPoint(x: place.x, y: place.y)
    // Whoever types into the app's own bar has their mouse there.
    guard !Self.isOwnWindow(at: point) else { return nil }
    guard isTrusted else { return Pointing(point: point) }
    async let element = pointedElement(at: point)
    async let selection = selectedText()
    return Pointing(point: point, element: await element, selection: await selection)
  }
}
