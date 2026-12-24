import CoreGraphics
import Testing

@testable import WingsuitCore

struct GeometryTests {
  /// Display setups that have broken screen agents before: Retina, 1×, ultrawide, portrait, and
  /// displays left of or above the main one (negative origins).
  static let displays: [DisplayInfo] = [
    DisplayInfo(
      id: 1, index: 0, name: "MacBook Pro", frame: ScreenRect(x: 0, y: 0, width: 1512, height: 982),
      scale: 2, isMain: true),
    DisplayInfo(
      id: 2, index: 1, name: "1080p", frame: ScreenRect(x: 1512, y: 0, width: 1920, height: 1080),
      scale: 1, isMain: false),
    DisplayInfo(
      id: 3, index: 2, name: "Ultrawide left",
      frame: ScreenRect(x: -3440, y: -200, width: 3440, height: 1440), scale: 1, isMain: false),
    DisplayInfo(
      id: 4, index: 3, name: "Portrait above",
      frame: ScreenRect(x: 200, y: -2560, width: 1440, height: 2560), scale: 2, isMain: false),
  ]

  @Test(arguments: displays)
  func imagePointsRoundTripThroughTheScreen(display: DisplayInfo) {
    let size = display.pixelSize.fitted(in: PixelSize(width: 1280, height: 800))
    let geometry = display.geometry(imageSize: size)
    for fraction in [0.0, 0.1, 0.25, 0.5, 0.75, 0.99] {
      let point = ImagePoint(
        x: Double(size.width) * fraction, y: Double(size.height) * (1 - fraction) * 0.99)
      let screen = geometry.screenPoint(for: point)
      #expect(display.frame.contains(screen))
      let back = geometry.imagePoint(for: screen)
      #expect(abs(back.x - point.x) < 0.001)
      #expect(abs(back.y - point.y) < 0.001)
    }
  }

  @Test(arguments: displays)
  func cornersStayOnTheirDisplay(display: DisplayInfo) throws {
    let size = display.pixelSize.fitted(in: PixelSize(width: 1280, height: 800))
    let geometry = display.geometry(imageSize: size)
    let corner = ImagePoint(x: Double(size.width), y: Double(size.height))
    #expect(display.frame.contains(try geometry.validatedScreenPoint(for: corner)))
    #expect(
      geometry.screenPoint(for: ImagePoint(x: 0, y: 0))
        == ScreenPoint(x: display.frame.minX, y: display.frame.minY))
  }

  @Test func pointsOutsideTheImageAreRejected() {
    let geometry = Self.displays[0].geometry(imageSize: PixelSize(width: 1232, height: 800))
    for point in [ImagePoint(x: -1, y: 5), ImagePoint(x: 1233, y: 5), ImagePoint(x: 5, y: 801)] {
      #expect(throws: ToolInputError.self) { try geometry.validatedScreenPoint(for: point) }
    }
  }

  @Test func eachAxisUsesItsOwnRatio() {
    // 3024×1964 fits to 1232×800, which rounds the width: the ratios differ in the 4th digit.
    let display = Self.displays[0]
    let size = display.pixelSize.fitted(in: PixelSize(width: 1280, height: 800))
    #expect(size == PixelSize(width: 1232, height: 800))
    let geometry = display.geometry(imageSize: size)
    #expect(geometry.pointsPerPixelX != geometry.pointsPerPixelY)
    let screen = geometry.screenPoint(for: ImagePoint(x: 616, y: 400))
    #expect(abs(screen.x - 756) < 0.001)
    #expect(abs(screen.y - 491) < 0.001)
  }

  @Test func fittingNeverUpscalesOrExceedsTheBounds() {
    let bounds = PixelSize(width: 1280, height: 800)
    #expect(
      PixelSize(width: 640, height: 400).fitted(in: bounds) == PixelSize(width: 640, height: 400))
    for size in [(5120, 1440), (1440, 5120), (3024, 1964), (1281, 801), (1, 9000)] {
      let fitted = PixelSize(width: size.0, height: size.1).fitted(in: bounds)
      #expect(fitted.width <= 1280 && fitted.height <= 800)
      #expect(fitted.width >= 1 && fitted.height >= 1)
    }
  }

  @Test func visualTokensCountPatches() {
    #expect(PixelSize(width: 1280, height: 800).visualTokens == 46 * 29)
    #expect(PixelSize(width: 28, height: 28).visualTokens == 1)
    #expect(PixelSize(width: 29, height: 28).visualTokens == 2)
  }

  @Test func rectanglesConvertBothWays() {
    let geometry = Self.displays[2].geometry(imageSize: PixelSize(width: 1280, height: 536))
    let rect = ImageRect(x0: 300, y0: 200, x1: 100, y1: 50)
    #expect(rect.x0 == 100 && rect.y1 == 200)
    let back = geometry.imageRect(for: geometry.screenRect(for: rect))
    #expect(abs(back.x0 - rect.x0) < 0.001 && abs(back.y1 - rect.y1) < 0.001)
  }

  @Test func appKitConversionFlipsAroundTheMainDisplay() {
    let rect = ScreenRect(x: 10, y: 20, width: 100, height: 50)
    let flipped = rect.appKitRect(mainDisplayHeight: 982)
    #expect(flipped == CGRect(x: 10, y: 912, width: 100, height: 50))
    #expect(ScreenRect(appKitRect: flipped, mainDisplayHeight: 982) == rect)
  }

  @Test func tileSetsCoverRectangles() throws {
    let region = ScreenRect(x: -100, y: 50, width: 1600, height: 1000)
    let tiles = TileSet.covering(ScreenRect(x: -100, y: 50, width: 100, height: 100), in: region)
    #expect(tiles.indices == [0])
    let wide = TileSet.covering(ScreenRect(x: 50, y: 150, width: 200, height: 250), in: region)
    let bounds = try #require(wide.boundingRect(in: region))
    #expect(bounds.intersection(ScreenRect(x: 50, y: 150, width: 200, height: 250))?.area == 50_000)
    #expect(TileSet.covering(region, in: region).count == TileGrid.count)
    #expect(TileSet.covering(ScreenRect(x: 5000, y: 0, width: 5, height: 5), in: region).isEmpty)
    var last = TileSet()
    last.insert(TileGrid.count - 1)
    #expect(last.contains(159) && last.count == 1 && last.union(tiles).count == 2)
  }

  @Test func monotonicTimeArithmetic() {
    let start = MonotonicTime(nanoseconds: 5_000_000)
    let later = start + .milliseconds(3)
    #expect(later.milliseconds(since: start) == 3)
    #expect(start.milliseconds(since: later) == -3)
    #expect(later - start == .milliseconds(3))
    #expect(start - later == .milliseconds(-3))
    #expect(start + .milliseconds(-10) == MonotonicTime(nanoseconds: 0))
    #expect(Duration.seconds(1.5).milliseconds == 1500)
  }
}
