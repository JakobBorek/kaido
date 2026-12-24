import AppKit
import SwiftUI
import WingsuitCore

/// The app's icon to drag into the list of System Settings, for when Wingsuit isn't in it (§2.21h).
struct DragHelper: View {
  var kind: PermissionKind

  var body: some View {
    HStack(spacing: DesignTokens.Space.m) {
      AppIconDragSource()
        .frame(width: 48, height: 48)
        .accessibilityElement()
        .accessibilityLabel("\(AppIdentity.name) app")
        .accessibilityHint("Drag it into the list in System Settings")
      VStack(alignment: .leading, spacing: 2) {
        Text("Not in the list?").setupFont(.headline)
        Text("Drag this icon into the \(kind.title) list, then switch it on.")
          .setupFont(.callout).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 0)
      // For everyone who can't drag: the + button of the list takes the app from there.
      Button("Show in Finder") {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
      }
      .controlSize(.small)
    }
  }
}

struct AppIconDragSource: NSViewRepresentable {
  func makeNSView(context: Context) -> DragSourceView { DragSourceView(app: Bundle.main.bundleURL) }
  func updateNSView(_ view: DragSourceView, context: Context) {}
}

/// Drags the app itself, as Finder does. System Settings accepts nothing else.
final class DragSourceView: NSImageView, NSDraggingSource {
  let app: URL

  init(app: URL) {
    self.app = app
    super.init(frame: .zero)
    image = WingsuitIcon.image(size: 128)
    imageScaling = .scaleProportionallyUpOrDown
    // Without this the picture's own size decides how large the view gets.
    for axis in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
      setContentCompressionResistancePriority(.defaultLow, for: axis)
      setContentHuggingPriority(.defaultLow, for: axis)
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("Made in code only") }

  /// The icon can be dragged at once, even while System Settings is in front.
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override var mouseDownCanMoveWindow: Bool { false }

  override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

  override func mouseDragged(with event: NSEvent) {
    beginDraggingSession(with: [draggingItem()], event: event, source: self)
  }

  func draggingItem() -> NSDraggingItem {
    let item = NSDraggingItem(pasteboardWriter: app as NSURL)
    item.setDraggingFrame(bounds, contents: image)
    return item
  }

  func draggingSession(
    _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
  ) -> NSDragOperation {
    // Nothing may move or delete the app.
    context == .outsideApplication ? [.copy, .link, .generic] : []
  }
}
