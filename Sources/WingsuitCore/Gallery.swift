import AppKit
import SwiftUI

/// One state of the interface, set up for a screenshot. Each interface module lists its states in a
/// public `<Module>Gallery.scenes`; `scripts/gallery.sh` photographs them in light and dark for the
/// design review and docs/screens.
public struct GalleryScene: Sendable, Identifiable {
  /// The file name, e.g. `bar-listening`.
  public var id: String
  /// Size of the stage in points.
  public var size: CGSize
  /// Time for animations to reach the state worth showing.
  public var settle: Duration
  /// Puts the state on the stage. Use fixed, made-up data: never anything of the user's.
  public var present: @MainActor @Sendable (any GalleryStage) async -> Void

  public init(
    id: String, size: CGSize = CGSize(width: 900, height: 560),
    settle: Duration = .milliseconds(700),
    present: @escaping @MainActor @Sendable (any GalleryStage) async -> Void
  ) {
    self.id = id
    self.size = size
    self.settle = settle
    self.present = present
  }

  /// A scene showing one view, centred.
  public init<Content: View>(
    id: String, size: CGSize = CGSize(width: 900, height: 560),
    settle: Duration = .milliseconds(700),
    @ViewBuilder view: @escaping @MainActor @Sendable () -> Content
  ) {
    self.init(id: id, size: size, settle: settle) { stage in stage.show(view(), at: nil) }
  }
}

/// A plain backdrop on the real screen. Only it and the windows added to it are photographed, so
/// nothing of the user's desktop ever gets into a screenshot.
@MainActor
public protocol GalleryStage: AnyObject {
  /// The stage's area on the desktop. Place overlay windows and marks inside it.
  var region: ScreenRect { get }
  var display: DisplayInfo { get }

  /// Shows a view in a transparent window. `origin` is relative to the stage's top-left corner; nil
  /// centres it.
  func show<Content: View>(_ view: Content, at origin: CGPoint?)

  /// Adds a window the module made itself, such as the real bar panel or an overlay window.
  func add(_ window: NSWindow)
}
