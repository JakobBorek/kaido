import AppKit
import SwiftUI
import WingsuitCore

/// A small panel that stays above System Settings while the user looks for the switch. It holds the
/// icon to drag into the list, which the setup window can't when System Settings covers it.
@MainActor
final class PermissionHelperPanel {
  private var panel: NSPanel?
  private(set) var kind: PermissionKind?

  func show(_ next: PermissionKind, near window: NSWindow?, dismiss: @escaping () -> Void) {
    guard next != kind else { return }
    hide()
    kind = next
    let panel = Self.makePanel(PermissionHelper(kind: next, dismiss: dismiss))
    if let area = (window?.screen ?? NSScreen.main)?.visibleFrame {
      panel.setFrameOrigin(
        NSPoint(x: area.midX - panel.frame.width / 2, y: area.minY + DesignTokens.Space.xl))
    }
    panel.orderFrontRegardless()
    self.panel = panel
  }

  func hide() {
    panel?.close()
    panel = nil
    kind = nil
  }

  static func makePanel(_ content: some View) -> NSPanel {
    let host = NSHostingView(rootView: content)
    let panel = HelperPanel(
      contentRect: NSRect(origin: .zero, size: host.fittingSize),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.contentView = host
    panel.isReleasedWhenClosed = false
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.level = .floating
    panel.hidesOnDeactivate = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    return panel
  }

  /// Leaves the keyboard with System Settings.
  private final class HelperPanel: NSPanel {
    override var canBecomeKey: Bool { false }
  }
}

struct PermissionHelper: View {
  /// Room for the shadow, which would otherwise be cut off at the window's edge.
  static let margin = DesignTokens.Shadow.radius + DesignTokens.Shadow.y

  var kind: PermissionKind
  var dismiss: () -> Void
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  var body: some View {
    HStack(spacing: DesignTokens.Space.m) {
      AppIconDragSource().frame(width: 52, height: 52)
        .accessibilityElement()
        .accessibilityLabel("\(AppIdentity.name) app")
        .accessibilityHint("Drag it into the list in System Settings")
      VStack(alignment: .leading, spacing: 2) {
        Text("Switch on \(AppIdentity.name) in the list").setupFont(.headline)
        Text("Not there? Drag this icon into it.").setupFont(.body)
      }
      Button("Close", systemImage: "xmark", action: dismiss)
        .labelStyle(.iconOnly).buttonStyle(.plain)
        .frame(width: DesignTokens.Size.hitTarget, height: DesignTokens.Size.hitTarget)
        .contentShape(.rect)
    }
    .fixedSize()
    .padding(.leading, DesignTokens.Space.m)
    .padding(.trailing, DesignTokens.Space.s)
    .padding(.vertical, DesignTokens.Space.s)
    .background { if reduceTransparency { shape.fill(.windowBackground) } }
    .overlay { shape.strokeBorder(stroke, lineWidth: DesignTokens.Size.hairline) }
    .glassEffect(reduceTransparency ? .identity : .regular, in: shape)
    .shadow(
      color: DesignTokens.Palette.shadow.color, radius: DesignTokens.Shadow.radius,
      y: DesignTokens.Shadow.y
    )
    .padding(Self.margin)
  }

  private var shape: RoundedRectangle {
    RoundedRectangle(cornerRadius: DesignTokens.Radius.bar, style: .continuous)
  }

  private var stroke: Color {
    reduceTransparency
      ? Color(nsColor: .separatorColor) : DesignTokens.Palette.hairline.color
  }
}
