import SwiftUI

extension LayoutDirection {
  /// The direction of a paragraph: that of its first strong character, like the Unicode
  /// bidirectional algorithm (rules P2 and P3) and `NSTextView`. Nil when the text has none.
  init?(firstStrongCharacterOf text: String) {
    var isolates = 0
    for scalar in text.unicodeScalars {
      switch scalar.value {
      // Text inside isolates doesn't count.
      case 0x2066...0x2068: isolates += 1
      case 0x2069: isolates = max(0, isolates - 1)
      default:
        guard isolates == 0 else { continue }
        if Self.isRightToLeft(scalar) {
          self = .rightToLeft
          return
        }
        if scalar.properties.isAlphabetic {
          self = .leftToRight
          return
        }
      }
    }
    return nil
  }

  private static func isRightToLeft(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    // Right-to-left mark, then Hebrew, Arabic, Syriac, Thaana, N'Ko and their presentation forms.
    case 0x200F: true
    case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF, 0x10800...0x10FFF, 0x1E800...0x1EFFF:
      // Digits, marks and punctuation of these scripts are weak or neutral.
      scalar.properties.isAlphabetic && scalar.properties.generalCategory != .nonspacingMark
    default: false
    }
  }
}
