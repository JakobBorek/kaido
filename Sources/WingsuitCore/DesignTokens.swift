import AppKit
import CoreText
import SwiftUI

public struct RGBAColor: Sendable, Hashable, Codable {
  public var red: Double
  public var green: Double
  public var blue: Double
  public var alpha: Double

  public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
    self.red = red
    self.green = green
    self.blue = blue
    self.alpha = alpha
  }

  public init(hex: UInt32, alpha: Double = 1) {
    self.init(
      red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
      blue: Double(hex & 0xFF) / 255, alpha: alpha)
  }

  /// Parses `#RGB`, `#RRGGBB` or `#RRGGBBAA`, with or without the `#`.
  public init?(hex text: String) {
    var digits = text.hasPrefix("#") ? String(text.dropFirst()) : text
    if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
    guard digits.count == 6 || digits.count == 8, let value = UInt32(digits, radix: 16) else {
      return nil
    }
    if digits.count == 8 {
      self.init(hex: value >> 8, alpha: Double(value & 0xFF) / 255)
    } else {
      self.init(hex: value)
    }
  }

  /// `#RRGGBB`, with the opacity added only when there is one.
  public var hexString: String {
    let parts = [red, green, blue] + (alpha < 1 ? [alpha] : [])
    return "#"
      + parts.map { String(format: "%02X", Int((min(max($0, 0), 1) * 255).rounded())) }.joined()
  }

  public func opacity(_ alpha: Double) -> RGBAColor {
    RGBAColor(red: red, green: green, blue: blue, alpha: alpha)
  }

  public var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }
  public var nsColor: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
  public var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
}

/// The design system in numbers (§2b). docs/DESIGN.md explains how to use it. Views take every
/// colour, size and duration from here or from the system, never from a literal.
public enum DesignTokens {
  public enum Palette {
    /// The one accent: agent cursor, active states, listening glow.
    public static let skySignal = RGBAColor(hex: 0x3D7BFF)
    public static let markerRed = RGBAColor(hex: 0xFF3B30)
    public static let highlighterYellow = RGBAColor(hex: 0xFFD60A)
    public static let inkWhite = RGBAColor(hex: 0xFFFFFF)
    /// Review card and the outline around its target.
    public static let reviewAmber = RGBAColor(hex: 0xFF9F0A)
    /// The dot shown while Learning records.
    public static let recordingRed = RGBAColor(hex: 0xFF3B30)
    /// Background of the app icon.
    public static let deepNavy = RGBAColor(hex: 0x0B1533)
    public static let hairline = RGBAColor(hex: 0xFFFFFF, alpha: 0.12)
    public static let shadow = RGBAColor(hex: 0x000000, alpha: 0.25)
  }

  public enum Radius {
    /// All corners are continuous.
    public static let bar = 22.0
    public static let card = 14.0
    public static let chip = 12.0
    public static let control = 8.0
  }

  public enum Size {
    public static let barWidth = 400.0
    public static let barHeight = 44.0
    public static let barMaxLines = 4
    public static let orb = 38.0
    public static let answerCardWidth = 420.0
    public static let reviewCardWidth = 420.0
    public static let onboardingWindow = CGSize(width: 720, height: 520)
    public static let settingsWindow = CGSize(width: 720, height: 520)
    public static let agentCursor = 28.0
    public static let hairline = 0.5
    /// Distance from the screen's edge or menu bar.
    public static let barMargin = 12.0
    /// Smallest clickable area of a control in the bar.
    public static let hitTarget = 28.0
  }

  public enum Space {
    public static let xs = 4.0
    public static let s = 8.0
    public static let m = 12.0
    public static let l = 16.0
    public static let xl = 24.0
    public static let xxl = 32.0
  }

  public enum Shadow {
    public static let radius = 30.0
    public static let y = 12.0
  }

  public enum Motion {
    public static let springResponse = 0.35
    public static let springDamping = 0.85
    /// Every transition in the interface.
    public static let spring = Animation.spring(
      response: springResponse, dampingFraction: springDamping)
    /// What Reduce Motion gets instead: a short cross-fade.
    public static let reduced = Animation.easeOut(duration: 0.15)
    public static let statusCrossFade = Animation.easeInOut(duration: 0.2)
    /// Nothing but annotation drawing takes longer.
    public static let longest = 0.4

    /// The right animation for the user's Reduce Motion setting.
    public static func transition(reduceMotion: Bool) -> Animation {
      reduceMotion ? reduced : spring
    }
  }

  public enum Cursor {
    public static let trailFrames = 6
    public static let rippleStartScale = 0.6
    public static let rippleEndScale = 1.6
    public static let rippleDuration = 0.25
    /// While the user drives.
    public static let fadedOpacity = 0.3
  }

  public enum Ink {
    /// Points per second a stroke is drawn at.
    public static let drawingSpeed = 900.0
    public static let minimumWidth = 2.5
    public static let maximumWidth = 4.5
    public static let eraseDuration = 0.2
    public static let noteFontSize = 22.0
    public static let charactersPerSecond = 45.0
  }

  public enum Fonts {
    /// The handwriting used for notes on screen. Falls back to SF Pro Rounded italic.
    public static func handwriting(size: Double, bold: Bool = false) -> NSFont {
      FontLoader.registerOnce()
      let descriptor = NSFontDescriptor(fontAttributes: [
        .family: "Caveat", .traits: [NSFontDescriptor.TraitKey.weight: bold ? 0.4 : 0.2],
      ])
      if let font = NSFont(descriptor: descriptor, size: size), font.familyName == "Caveat" {
        return font
      }
      let base = NSFont.systemFont(ofSize: size, weight: bold ? .bold : .medium)
      let rounded = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
      return NSFont(descriptor: rounded.withSymbolicTraits(.italic), size: size) ?? base
    }

    /// Latency and debug readouts only.
    public static func mono(size: Double) -> NSFont {
      .monospacedSystemFont(ofSize: size, weight: .regular)
    }
  }
}

private enum FontLoader {
  private static let registered: Bool = {
    guard
      let url = ResourceLocator.url(
        forResource: "Fonts/Caveat.ttf", inModule: "WingsuitCore")
    else { return false }
    return CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
  }()

  static func registerOnce() { _ = registered }
}
