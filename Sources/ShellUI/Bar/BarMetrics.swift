import AppKit
import SwiftUI
import WingsuitCore

/// The bar's sizes, which follow the user's text size.
///
/// macOS ignores `dynamicTypeSize` for text styles and `@ScaledMetric`. The bar therefore scales its
/// fonts itself, in the proportions of the published Dynamic Type table.
struct BarMetrics: Equatable {
  var typeSize = DynamicTypeSize.large

  // MARK: Fonts

  var fieldFont: NSFont { font(.title3, points: [17, 18, 19, 20, 22, 24, 26, 31, 37, 43, 49, 55]) }
  var statusFont: NSFont {
    font(.caption1, points: [11, 11, 11, 12, 14, 16, 18, 22, 26, 32, 37, 43])
  }
  var chipFont: NSFont { font(.callout, points: [13, 14, 15, 16, 18, 20, 22, 26, 32, 38, 44, 51]) }

  /// One height for typed text and live speech, whatever fallback font a script needs, so the pill
  /// doesn't twitch when Latin and Arabic text alternate.
  var lineHeight: CGFloat { Self.lineHeight(of: fieldFont) }

  /// From the top of a line to its baseline, with the letters in the middle of the line.
  var baseline: CGFloat {
    let font = fieldFont
    return (lineHeight - (font.ascender - font.descender)) / 2 + font.ascender
  }

  static func lineHeight(of font: NSFont) -> CGFloat {
    (font.ascender - font.descender + font.leading + 1).rounded(.up)
  }

  /// `points` are the style's sizes from xSmall to accessibility 5. The fourth is the default.
  private func font(_ style: NSFont.TextStyle, points: [CGFloat]) -> NSFont {
    let base = NSFont.preferredFont(forTextStyle: style)
    let index = DynamicTypeSize.allCases.firstIndex(of: typeSize) ?? 3
    let scale = points[min(index, points.count - 1)] / points[3]
    // Nothing on macOS is set smaller than 10 points.
    let size = max(base.pointSize * scale, min(base.pointSize, 10)).rounded()
    return NSFont(descriptor: base.fontDescriptor, size: size) ?? base
  }

  // MARK: Pill

  /// How much icons and buttons grow. Less than text: they're already easy to see and hit.
  var controlScale: CGFloat { min(max(lineHeight / BarMetrics().lineHeight, 1), 1.6) }
  /// Nearly fills the round bar. Only a thin ring stays around it.
  var orb: CGFloat { barHeight * DesignTokens.Size.orb / DesignTokens.Size.barHeight }
  var hitTarget: CGFloat { DesignTokens.Size.hitTarget * controlScale }
  var symbol: CGFloat { 15 * controlScale }
  var barHeight: CGFloat { max(DesignTokens.Size.barHeight, lineHeight + 22) }
  /// Space above and below the text. With one line the pill is exactly `barHeight`.
  var textInset: CGFloat { (barHeight - lineHeight) / 2 }
  var maximumTextHeight: CGFloat { lineHeight * CGFloat(DesignTokens.Size.barMaxLines) }

  /// The pill's height for text of `textHeight`: at least one line, at most four.
  func pillHeight(textHeight: CGFloat) -> CGFloat {
    min(max(textHeight, lineHeight), maximumTextHeight) + 2 * textInset
  }

  // MARK: Under the pill

  /// Between the pill, the status line and the chips.
  static let gap = 6.0
  static let recordingDot = 6.0
  var chipHeight: CGFloat { max(28, Self.lineHeight(of: chipFont) + 12) }
  /// The round button beside what's going on.
  var roundAction: CGFloat { 22 * chipScale }
  var chipIcon: CGFloat { 16 * chipScale }
  var chipRing: CGFloat { 14 * chipScale }
  private var chipScale: CGFloat { min(chipFont.pointSize / BarMetrics().chipFont.pointSize, 2) }

  // MARK: Panel

  /// Room around the bar for its shadow.
  static let shadowRoom = 2 * DesignTokens.Shadow.radius + DesignTokens.Space.xs
  /// How far the bar drops when it appears.
  static let drop = 6.0
}

/// The display options that change how the bar looks.
struct DisplayPreferences: Equatable, Sendable {
  var reduceMotion = false
  var reduceTransparency = false
  var increaseContrast = false

  /// The user's settings right now.
  @MainActor static var system: DisplayPreferences {
    let workspace = NSWorkspace.shared
    return DisplayPreferences(
      reduceMotion: workspace.accessibilityDisplayShouldReduceMotion,
      reduceTransparency: workspace.accessibilityDisplayShouldReduceTransparency,
      increaseContrast: workspace.accessibilityDisplayShouldIncreaseContrast)
  }

  var transition: Animation { DesignTokens.Motion.transition(reduceMotion: reduceMotion) }
}

private struct DisplayPreferencesKey: EnvironmentKey {
  static let defaultValue = DisplayPreferences()
}

private struct BarMetricsKey: EnvironmentKey {
  static let defaultValue = BarMetrics()
}

extension EnvironmentValues {
  /// SwiftUI's own keys for these can't be overridden, and the gallery has to show each variant.
  var displayPreferences: DisplayPreferences {
    get { self[DisplayPreferencesKey.self] }
    set { self[DisplayPreferencesKey.self] = newValue }
  }

  var barMetrics: BarMetrics {
    get { self[BarMetricsKey.self] }
    set { self[BarMetricsKey.self] = newValue }
  }
}

/// Fills in `displayPreferences` and `barMetrics` from the system, or from fixed values.
struct BarEnvironment: ViewModifier {
  var fixed: DisplayPreferences?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.dynamicTypeSize) private var typeSize

  func body(content: Content) -> some View {
    content
      .environment(
        \.displayPreferences,
        fixed
          ?? DisplayPreferences(
            reduceMotion: reduceMotion, reduceTransparency: reduceTransparency,
            increaseContrast: contrast == .increased)
      )
      .environment(\.barMetrics, BarMetrics(typeSize: typeSize))
  }
}
