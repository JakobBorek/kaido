import AppKit
import Observation
import QuartzCore
import SwiftUI
import WingsuitCore

/// Glass, or a solid surface with Reduce Transparency.
struct GlassSurface<S: InsettableShape>: ViewModifier {
  var shape: S
  var tint: RGBAColor?
  var options: DisplayOptions
  /// How much of the window colour lies in the glass, so text stays readable on any desktop.
  var veil = 0.42

  func body(content: Content) -> some View {
    if options.reduceTransparency {
      content.overlay { edge }.background(solid, in: shape)
    } else if let tint {
      content.overlay { edge }.background(tint.opacity(0.9).color, in: shape)
        .glassEffect(.regular.tint(tint.opacity(0.85).color), in: shape)
    } else {
      content.overlay { edge }
        .background(Color(nsColor: .windowBackgroundColor).opacity(veil), in: shape)
        .glassEffect(.regular, in: shape)
    }
  }

  private var solid: Color { tint?.color ?? Color(nsColor: .windowBackgroundColor) }

  private var edge: some View {
    shape.strokeBorder(line, lineWidth: options.increaseContrast ? 1 : DesignTokens.Size.hairline)
  }

  private var line: AnyShapeStyle {
    if options.increaseContrast { return AnyShapeStyle(.primary) }
    if options.reduceTransparency { return AnyShapeStyle(.separator) }
    // A white disc needs a dark edge to be seen on a white page.
    if let tint, tint.luminance > 0.6 { return AnyShapeStyle(Color.black.opacity(0.22)) }
    return AnyShapeStyle(Color.white.opacity(tint == nil ? 0.12 : 0.45))
  }
}

/// Lets a piece of glass come and go with the same spring as the rest of the interface.
@MainActor @Observable
final class Presence {
  var isShown = false
}

private struct Entrance: ViewModifier {
  var presence: Presence
  var options: DisplayOptions
  var anchor: UnitPoint

  func body(content: Content) -> some View {
    content
      .scaleEffect(presence.isShown || options.reduceMotion ? 1 : 0.6, anchor: anchor)
      .opacity(presence.isShown ? 1 : 0)
      .animation(
        DesignTokens.Motion.transition(reduceMotion: options.reduceMotion),
        value: presence.isShown)
  }
}

/// One SwiftUI view on the overlay: a badge, caption, pill or typing badge.
@MainActor
final class GlassPiece {
  /// Room for the glass's own shadow and for springs that overshoot.
  static let margin: CGFloat = 16
  let host: NSHostingView<AnyView>
  private let presence = Presence()
  private let options: DisplayOptions
  private let anchor: UnitPoint
  private(set) var size: CGSize = .zero

  init(options: DisplayOptions, anchor: UnitPoint = .center) {
    self.options = options
    self.anchor = anchor
    host = NSHostingView(rootView: AnyView(EmptyView()))
    host.sizingOptions = []
    host.safeAreaRegions = []
  }

  /// Sets the content and measures it. Text wraps at `width`.
  func set(_ content: some View, width: CGFloat = 320) {
    let view = AnyView(content)
    let measured = NSHostingController(rootView: view).sizeThatFits(
      in: CGSize(width: width, height: 10_000))
    size = CGSize(width: measured.width.rounded(.up), height: measured.height.rounded(.up))
    host.rootView = AnyView(
      view.frame(width: size.width, height: size.height)
        .modifier(Entrance(presence: presence, options: options, anchor: anchor))
        .padding(Self.margin))
    host.setFrameSize(
      CGSize(width: size.width + 2 * Self.margin, height: size.height + 2 * Self.margin))
  }

  /// Moves the piece so its visible top left lies at `origin`.
  func move(to origin: CGPoint) {
    host.setFrameOrigin(CGPoint(x: origin.x - Self.margin, y: origin.y - Self.margin))
  }

  /// Moves with the same spring as the drawings around it.
  func glide(to origin: CGPoint, animated: Bool) {
    let old = host.frame.origin
    move(to: origin)
    guard animated, let layer = host.layer else { return }
    // Added to the final place, so it works whatever AppKit does with the layer's position.
    let way = CASpringAnimation(keyPath: "position")
    way.isAdditive = true
    way.fromValue = NSValue(
      point: CGPoint(x: old.x - host.frame.minX, y: old.y - host.frame.minY))
    way.toValue = NSValue(point: .zero)
    way.stiffness = MarkLayer.stiffness
    way.damping = MarkLayer.damping
    way.duration = way.settlingDuration
    layer.add(way, forKey: "glide")
  }

  func enter(in view: NSView) {
    if host.superview !== view { view.addSubview(host) }
    host.layoutSubtreeIfNeeded()
    presence.isShown = true
  }

  func leave() {
    presence.isShown = false
    Task { [host, presence] in
      try? await Task.sleep(for: .milliseconds(450))
      if !presence.isShown { host.removeFromSuperview() }
    }
  }
}

// MARK: - What's on the glass

/// A numbered disc.
struct BadgeFace: View {
  static let diameter: CGFloat = 26
  var text: String
  var color: RGBAColor
  var background: RGBAColor?
  var options: DisplayOptions

  var body: some View {
    let disc = background ?? color
    let ink = background == nil || color.contrast(with: disc) < 2.6 ? disc.readableInk : color
    Text(text)
      .font(.system(size: text.count > 2 ? 13 : 15, weight: .bold, design: .rounded))
      .monospacedDigit()
      .lineLimit(1)
      .foregroundStyle(ink.color)
      .padding(.horizontal, 7)
      .frame(minWidth: Self.diameter, minHeight: Self.diameter)
      .modifier(GlassSurface(shape: Capsule(), tint: disc, options: options))
  }
}

/// A sentence next to what it's about.
struct CaptionFace: View {
  static let width: CGFloat = 320
  var text: String
  var options: DisplayOptions

  var body: some View {
    Text(Self.styled(text))
      .font(.body)
      .foregroundStyle(.primary)
      .lineLimit(12)
      .multilineTextAlignment(.leading)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .modifier(
        GlassSurface(
          shape: RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous),
          options: options, veil: 0.55))
  }

  private static func styled(_ text: String) -> AttributedString {
    let reading = AttributedString.MarkdownParsingOptions(
      interpretedSyntax: .inlineOnlyPreservingWhitespace)
    return (try? AttributedString(markdown: text, options: reading)) ?? AttributedString(text)
  }
}

/// Appears beside the user's pointer when they take over.
struct DrivingFace: View {
  var options: DisplayOptions

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: "hand.raised.fill")
        .font(.caption)
        .foregroundStyle(DesignTokens.Palette.skySignal.color)
      Text("You're driving").font(.callout.weight(.medium)).foregroundStyle(.primary)
    }
    .padding(.horizontal, 11)
    .padding(.vertical, 6)
    .fixedSize()
    .modifier(GlassSurface(shape: Capsule(), options: options, veil: 0.55))
  }
}

/// The last characters the agent typed, with a caret.
struct TypingFace: View {
  var text: String
  var options: DisplayOptions

  /// Long text shows its end, control characters show as symbols.
  static func tail(of text: String) -> String {
    let line = String(
      text.map { character -> Character in
        if character.isNewline { return "⏎" }
        return character == "\t" ? "⇥" : character
      })
    return line.count > 24 ? "…" + line.suffix(23) : line
  }

  var body: some View {
    HStack(spacing: 2) {
      Text(Self.tail(of: text))
        .font(.system(.callout, design: .rounded, weight: .medium))
        .foregroundStyle(.primary)
        .lineLimit(1)
      Capsule().fill(DesignTokens.Palette.skySignal.color).frame(width: 2, height: 15)
    }
    .padding(.horizontal, 9)
    .padding(.vertical, 5)
    .fixedSize()
    .modifier(
      GlassSurface(
        shape: RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous),
        options: options, veil: 0.6))
  }
}

/// The disc that removes a mark.
struct DismissFace: View {
  var options: DisplayOptions
  var isPressed = false

  var body: some View {
    Image(systemName: "xmark")
      .font(.system(size: 9.5, weight: .bold))
      .foregroundStyle(.primary)
      .frame(width: DismissPanel.disc, height: DismissPanel.disc)
      .modifier(GlassSurface(shape: Circle(), options: options, veil: 0.6))
      .scaleEffect(isPressed ? 0.9 : 1)
  }
}
