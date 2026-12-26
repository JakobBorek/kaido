import AppKit
import WingsuitCore

/// A layer of its own above everything else on the screen: every window, the menu bar, the Dock, an app in full screen and Mission Control.
///
/// A window level isn't enough for that. A full-screen app, its menu bar and whatever slides in from an edge all have ways of their own to get in front.
/// macOS keeps such layers for itself, with the lock screen at 300 and its password dialogs at 200. This one stays below both.
@MainActor
enum TopLayer {
  private static let height: Int32 = 90
  /// Out of every desktop it was on. The layer is on all of them.
  private static let everySpace: Int32 = 7
  private typealias Add = @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32

  private static let place: (connection: Int32, layer: UInt64, add: Add)? = {
    // A test or a tool without a bundle has nothing to do in front of everything.
    let sky = SystemLibrary.skyLight
    guard Bundle.main.bundleURL.pathExtension == "app",
      let connection = sky.function(
        "SLSMainConnectionID", as: (@convention(c) () -> Int32).self)?(),
      let create = sky.function(
        "SLSSpaceCreate", as: (@convention(c) (Int32, Int32, CFDictionary?) -> UInt64).self),
      let setLevel = sky.function(
        "SLSSpaceSetAbsoluteLevel", as: (@convention(c) (Int32, UInt64, Int32) -> Int32).self),
      let show = sky.function(
        "SLSShowSpaces", as: (@convention(c) (Int32, CFArray) -> Int32).self),
      let add = sky.function("SLSSpaceAddWindowsAndRemoveFromSpaces", as: Add.self)
    else { return nil }
    let layer = create(connection, 1, nil)
    guard layer != 0 else { return nil }
    _ = setLevel(connection, layer, height)
    _ = show(connection, [layer] as CFArray)
    return (connection, layer, add)
  }()

  /// Does nothing where macOS has no such layer. The window's level has to do then.
  static func lift(_ window: NSWindow) {
    guard window.windowNumber > 0, let place else { return }
    _ = place.add(
      place.connection, place.layer, [window.windowNumber] as CFArray, everySpace)
  }

  /// Whether macOS has the window on the screen now, whatever the app believes.
  static func isOnScreen(_ window: NSWindow) -> Bool {
    guard window.isVisible, window.windowNumber > 0,
      let found = CGWindowListCopyWindowInfo(
        .optionIncludingWindow, CGWindowID(window.windowNumber)) as? [[String: Any]]
    else { return false }
    return found.first?[kCGWindowIsOnscreen as String] as? Bool ?? false
  }
}
