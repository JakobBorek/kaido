import CoreGraphics
import Testing
import WingsuitCore

@testable import ShellUI

@Suite struct UnderTheDropTests {
  /// "Listening" hung off to the right of the drop.
  @Test func aShortWordSitsInTheMiddle() {
    let shift = UnderTheDrop.shift(width: 60, drop: 44, side: .topLeft)
    #expect(shift + 30 == 22, "the middle of the word is the middle of the drop")
    #expect(UnderTheDrop.shift(width: 60, drop: 44, side: .topRight) == -shift)
    #expect(UnderTheDrop.shift(width: 60, drop: 44, side: .topCenter) == 0)
  }

  /// In the corner there's no room for more, and half a text over the edge is worse.
  @Test func aLongTextStartsAtTheDrop() {
    #expect(UnderTheDrop.shift(width: 260, drop: 44, side: .topLeft) == 0)
  }
}
