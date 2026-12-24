import AppKit
import Testing
import WingsuitCore

@testable import OverlayA

/// "The math notation is way too small compared to the exercise."
@MainActor @Suite struct PencilTests {
  private func written(_ text: String, height: CGFloat, width: CGFloat = 900) -> Lettering {
    Lettering(
      text, style: .pencil, id: AnnotationID(rawValue: "a"), height: height,
      fitting: CGSize(width: width, height: 900), scale: 2)
  }

  @Test(arguments: [40.0, 66, 90, 140])
  func aSumIsAsHighAsItsPlace(_ height: Double) {
    let sum = written("2/4 + 3/4 = 5/4 = 1 1/4", height: height)
    #expect(abs(sum.size.height - height) < 3, "\(sum.size.height)")
    #expect(sum.lines.count == 1)
  }

  @Test func itStaysReadableAndOnTheScreen() {
    #expect(written("12", height: 2).size.height > 8)
    let long = written(String(repeating: "1/2 + ", count: 30) + "1", height: 80, width: 700)
    #expect(long.size.width < 720)
  }

  @Test func thePlaceOfAPencilIsKept() throws {
    let frame = FrameGeometry(
      displayID: 1, region: ScreenRect(x: 0, y: 0, width: 1000, height: 500),
      imageSize: PixelSize(width: 2000, height: 1000))
    var shape = AnnotationShape(kind: .pencil, text: "= 5/4")
    #expect(shape.problem != nil)
    shape.rect = ImageRect(x0: 200, y0: 100, x1: 800, y1: 220)
    let mark = try #require(Annotation(shape, geometry: frame))
    #expect(mark.geometry == .rect(ScreenRect(x: 100, y: 50, width: 300, height: 60)))
    shape.rect = nil
    shape.from = ImagePoint(x: 200, y: 100)
    #expect(
      try #require(Annotation(shape, geometry: frame)).geometry
        == .anchor(ScreenPoint(x: 100, y: 50)))
  }
}
