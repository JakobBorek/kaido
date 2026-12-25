import CoreGraphics
import Testing
import WingsuitCore

@testable import ShellUI

@Suite struct UnderTheDropTests {
  private let screen = BarScreen(
    id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
    visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 944), topInset: 32)

  /// The left and right edge of a box that wide under a drop at `x`.
  private func box(_ width: CGFloat, at x: CGFloat) -> ClosedRange<CGFloat> {
    let place = BarPlacement.place(at: CGPoint(x: x, y: 500), on: screen)
    let shift = UnderTheDrop.shift(
      lean: BarPlacement.lean(of: place, on: screen), width: width,
      in: BarPlacement.width(on: screen), reach: UnderTheDrop.reach)
    let middle = BarPlacement.midX(of: place, on: screen) + shift
    return middle - width / 2...middle + width / 2
  }

  /// "Always try to move it and have it centered at all times."
  @Test(arguments: [60.0, 292, 400]) func everyBoxIsUnderTheMiddleWhereverThereIsRoom(
    _ width: Double
  ) {
    for x in stride(from: 30.0, through: 1482, by: 7) {
      let box = box(width, at: x)
      let middle = (box.lowerBound + box.upperBound) / 2
      if x - width / 2 >= 4, x + width / 2 <= 1508 {
        #expect(abs(middle - x) < 0.01, "at \(x)")
      } else {
        #expect(box.lowerBound > 3.9 && box.upperBound < 1508.1, "on the display at \(x)")
        #expect(
          abs(box.lowerBound - 4) < 0.1 || abs(box.upperBound - 1508) < 0.1,
          "no further aside than needed")
      }
    }
  }
}
