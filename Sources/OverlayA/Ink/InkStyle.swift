import CoreGraphics
import Foundation
import WingsuitCore

/// The user's settings that change how the overlay looks and moves.
struct DisplayOptions: Equatable, Sendable {
  var reduceMotion = false
  var reduceTransparency = false
  var increaseContrast = false
}

/// The colours a mark is really drawn in, so it can be read on anything.
struct InkStyle: Equatable {
  var ink: RGBAColor
  /// A hairline of the opposite brightness around the ink.
  var halo: RGBAColor
  var haloWidth: CGFloat
  /// Text also gets a soft veil, or it would drown in the text below it.
  var veil: Float
  var paper: RGBAColor?
  var opacity: Float
  /// Paper under text lies a little above the screen. A filled shape is just paint.
  var isLifted = true

  static let nearBlack = RGBAColor(hex: 0x1C1C1E)

  init(
    kind: AnnotationKind, color: AnnotationColor, background: AnnotationColor?,
    options: DisplayOptions, isDark: Bool
  ) {
    var ink = color.rgba
    let isText = kind == .note || kind == .text
    paper = isText || kind == .shape ? background?.rgba : nil
    isLifted = kind != .shape
    if kind == .note, paper == nil { paper = Self.sheet(for: ink, options, isDark: isDark) }
    if isText, let paper, ink.contrast(with: paper) < 2.6 {
      // Red on red was never what anybody meant.
      ink = paper.readableInk
    }
    self.ink = ink
    // Light ink needs a dark edge and dark ink a light one. Colours in between show up on both, and
    // then the edge matches what's probably around it: dark in dark mode, light in light mode.
    let showsOnWhite = ink.contrast(with: DesignTokens.Palette.inkWhite) >= 3
    let showsOnBlack = ink.contrast(with: Self.nearBlack) >= 3
    let isLightHalo = showsOnWhite && !(showsOnBlack && isDark)
    let strength = options.increaseContrast ? 1 : (isLightHalo ? 0.92 : 0.72)
    halo = (isLightHalo ? DesignTokens.Palette.inkWhite : Self.nearBlack).opacity(strength)
    haloWidth = options.increaseContrast ? 2 : 1
    veil = isText ? 0.74 : 0
    opacity = 1
    if kind == .pencil {
      // Graphite lies right on the page: no edge, no veil, and the paper shows through a little.
      paper = background?.rgba
      haloWidth = options.increaseContrast ? 1 : 0
      opacity = options.increaseContrast ? 1 : 0.86
    }
    if let paper {
      // The paper already does what halo and veil are for.
      veil = 0
      if ink.contrast(with: paper) >= 3 { haloWidth = 0 }
    }
    if kind == .highlight {
      opacity = options.increaseContrast ? 0.55 : 0.42
      haloWidth = 0
    }
  }
}

extension InkStyle {
  /// A handwritten sentence on top of printed text makes both hard to read. So a note brings its own
  /// sheet, light or dark like the system unless the ink couldn't be read on it.
  private static func sheet(
    for ink: RGBAColor, _ options: DisplayOptions, isDark: Bool
  ) -> RGBAColor {
    let light = DesignTokens.Palette.inkWhite
    let dark = RGBAColor(hex: 0x2C2C2E)
    let (usual, other) = isDark ? (dark, light) : (light, dark)
    return (ink.contrast(with: usual) >= 3 ? usual : other)
      .opacity(options.reduceTransparency || options.increaseContrast ? 1 : 0.96)
  }
}

extension RGBAColor {
  /// Relative luminance as WCAG defines it.
  var luminance: Double {
    func linear(_ part: Double) -> Double {
      part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
  }

  func contrast(with other: RGBAColor) -> Double {
    let (a, b) = (luminance, other.luminance)
    return (max(a, b) + 0.05) / (min(a, b) + 0.05)
  }

  /// White or near-black for text on this colour. Prefers white while it can be read.
  var readableInk: RGBAColor {
    contrast(with: DesignTokens.Palette.inkWhite) >= 3
      ? DesignTokens.Palette.inkWhite : InkStyle.nearBlack
  }
}
