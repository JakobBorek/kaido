import SwiftUI
import WingsuitCore

/// The material of the pill, the status line and the chips: glass, or solid with Reduce Transparency.
struct BarSurface<S: InsettableShape>: ViewModifier {
  var shape: S
  @Environment(\.displayPreferences) private var preferences

  /// How much of the window colour lies in the glass. Without it, text in dark mode over a white
  /// desktop drops to 3.3:1. With it, every combination stays above 4.5:1.
  private static var veil: Double { 0.38 }

  func body(content: Content) -> some View {
    // Everything has to be inside the glass: its container draws glass above whatever is applied
    // after `glassEffect`.
    if preferences.reduceTransparency {
      content.overlay { edge }.background(windowColor, in: shape)
    } else {
      content.overlay { edge }
        .background(windowColor.opacity(Self.veil), in: shape)
        .glassEffect(.regular, in: shape)
    }
  }

  private var windowColor: Color { Color(nsColor: .windowBackgroundColor) }

  private var edge: some View {
    shape.strokeBorder(edgeStyle, lineWidth: preferences.increaseContrast ? 1 : hairline)
      .allowsHitTesting(false)
  }

  private var hairline: CGFloat { DesignTokens.Size.hairline }

  private var edgeStyle: AnyShapeStyle {
    if preferences.increaseContrast { return AnyShapeStyle(.primary) }
    if preferences.reduceTransparency { return AnyShapeStyle(.separator) }
    return AnyShapeStyle(DesignTokens.Palette.hairline.color)
  }
}

/// Quieter text that still reaches 4.5:1 on glass. The system's `.secondary` stays below 3:1 there.
struct QuietText: ShapeStyle {
  static let opacity = 0.74

  func resolve(in environment: EnvironmentValues) -> some ShapeStyle {
    Color.primary.opacity(environment.displayPreferences.increaseContrast ? 1 : Self.opacity)
  }
}

extension ShapeStyle where Self == QuietText {
  static var quiet: QuietText { QuietText() }
}

extension View {
  func barSurface(_ shape: some InsettableShape) -> some View {
    modifier(BarSurface(shape: shape))
  }
}
