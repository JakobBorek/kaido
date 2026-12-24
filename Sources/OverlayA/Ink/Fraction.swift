import AppKit
import CoreText
import WingsuitCore

/// Two numbers with a line between them, standing in a line of text like one wide letter.
final class Fraction {
  static let key = NSAttributedString.Key("wingsuit.fraction")
  /// How far a power is raised, in points.
  static let raise = NSAttributedString.Key("wingsuit.raise")

  let top, bottom: CTLine
  let topWidth, bottomWidth: CGFloat
  let topAscent, topDescent, bottomAscent, bottomDescent: CGFloat
  /// The height of the line above the baseline: where a minus would be.
  let axis: CGFloat
  let gap: CGFloat
  let thickness: CGFloat
  /// Room on both sides.
  let margin: CGFloat
  var width: CGFloat { max(topWidth, bottomWidth) + 2 * (margin + overhang) }
  /// The line is a little longer than the numbers.
  private let overhang: CGFloat

  private init(top: String, bottom: String, font: NSFont) {
    let small = NSFont(descriptor: font.fontDescriptor, size: font.pointSize * 0.86) ?? font
    self.top = CTLineCreateWithAttributedString(Self.powers(in: top, font: small))
    self.bottom = CTLineCreateWithAttributedString(Self.powers(in: bottom, font: small))
    topWidth = CGFloat(CTLineGetTypographicBounds(self.top, nil, nil, nil))
    bottomWidth = CGFloat(CTLineGetTypographicBounds(self.bottom, nil, nil, nil))
    // Digits have nothing below the line. Counting the font's whole height would pull them apart.
    func reach(_ line: CTLine) -> (up: CGFloat, down: CGFloat) {
      let box = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
      return (max(box.maxY, small.capHeight), max(-box.minY, 0))
    }
    (topAscent, topDescent) = reach(self.top)
    (bottomAscent, bottomDescent) = reach(self.bottom)
    axis = font.xHeight * 0.55
    gap = font.pointSize * 0.13
    thickness = max(1.1, font.pointSize * 0.06)
    margin = font.pointSize * 0.06
    overhang = font.pointSize * 0.1
  }

  /// The text with fractions as single, wide characters and powers small and raised.
  static func set(_ text: String, font: NSFont) -> (NSAttributedString, [Fraction]) {
    let result = NSMutableAttributedString()
    var fractions: [Fraction] = []
    for piece in MathNotation.pieces(of: text) {
      switch piece {
      case .text(let text):
        result.append(NSAttributedString(string: text, attributes: [.font: font]))
      case .power(let power): result.append(raised(power, font: font))
      case .fraction(let top, let bottom):
        let fraction = Fraction(top: top, bottom: bottom, font: font)
        fractions.append(fraction)
        result.append(
          NSAttributedString(
            string: "\u{FFFC}",
            attributes: [
              .font: font, key: fraction,
              NSAttributedString.Key(kCTRunDelegateAttributeName as String): delegate(
                for: fraction),
            ]))
      }
    }
    return (result, fractions)
  }

  /// Fractions inside fractions stay on one line.
  private static func powers(in text: String, font: NSFont) -> NSAttributedString {
    let result = NSMutableAttributedString()
    for piece in MathNotation.pieces(of: text) {
      switch piece {
      case .text(let text):
        result.append(NSAttributedString(string: text, attributes: [.font: font]))
      case .power(let power): result.append(raised(power, font: font))
      case .fraction(let top, let bottom):
        result.append(NSAttributedString(string: "\(top)/\(bottom)", attributes: [.font: font]))
      }
    }
    return result
  }

  private static func raised(_ power: String, font: NSFont) -> NSAttributedString {
    let small = NSFont(descriptor: font.fontDescriptor, size: font.pointSize * 0.64) ?? font
    return NSAttributedString(
      string: power.replacingOccurrences(of: "-", with: "−"),
      attributes: [.font: small, raise: font.capHeight * 0.62])
  }

  /// Tells Core Text how much room to leave.
  private static func delegate(for fraction: Fraction) -> CTRunDelegate {
    var callbacks = CTRunDelegateCallbacks(
      version: kCTRunDelegateCurrentVersion,
      dealloc: { Unmanaged<Fraction>.fromOpaque($0).release() },
      getAscent: { _ in 0 }, getDescent: { _ in 0 },
      getWidth: { Unmanaged<Fraction>.fromOpaque($0).takeUnretainedValue().width })
    // Only fails without memory.
    return CTRunDelegateCreate(&callbacks, Unmanaged.passRetained(fraction).toOpaque())!
  }
}
