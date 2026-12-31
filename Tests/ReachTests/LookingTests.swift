import CoreGraphics
import Foundation
import Testing
import WingsuitCore

@testable import Reach

@Suite struct LookingTests {
  private func window(_ id: CGWindowID, _ frame: CGRect, isOnScreen: Bool = true) -> Desktops.Window
  {
    Desktops.Window(
      id: id, pid: 1, app: "App \(id)", title: "", frame: frame, isOnScreen: isOnScreen, spaces: [])
  }

  @Test func whatNobodySeesIsBehind() {
    let full = CGRect(x: 0, y: 0, width: 1500, height: 900)
    #expect(
      Reach.covered([
        window(1, CGRect(x: 100, y: 100, width: 600, height: 400)), window(2, full),
        window(3, CGRect(x: 200, y: 200, width: 700, height: 500)),
        window(4, full, isOnScreen: false),
      ]) == [3])
    // Two halves cover it together. A corner that sticks out doesn't make it readable.
    #expect(
      Reach.covered([
        window(1, CGRect(x: 0, y: 0, width: 750, height: 900)),
        window(2, CGRect(x: 750, y: 0, width: 750, height: 800)), window(3, full),
      ]) == [3])
    #expect(
      Reach.covered([window(1, CGRect(x: 0, y: 0, width: 500, height: 900)), window(2, full)])
        .isEmpty)
  }

  /// Main display at 2x in the middle, one to its left with negative positions, one above on the right at 1x.
  private let displays = DisplayInfo.numbered([
    DisplayInfo(
      id: 7, index: 0, name: "Right",
      frame: ScreenRect(x: 1512, y: -300, width: 1920, height: 1080),
      scale: 1, isMain: false),
    DisplayInfo(
      id: 5, index: 0, name: "Left", frame: ScreenRect(x: -2560, y: 0, width: 2560, height: 1440),
      scale: 1, isMain: false),
    DisplayInfo(
      id: 1, index: 0, name: "Built-in", frame: ScreenRect(x: 0, y: 0, width: 1512, height: 982),
      scale: 2, isMain: true),
  ])

  @Test func everyWindowIsOnItsOwnDisplay() {
    #expect(displays.map(\.id) == [1, 5, 7])
    func place(_ x: Double, _ y: Double) -> Int? {
      Reach.display(of: CGRect(x: x, y: y, width: 800, height: 600), among: displays)
    }
    #expect(place(100, 100) == 0 && place(-2400, 200) == 1 && place(1600, -200) == 2)
    #expect(place(-200, 100) == 0, "most of it counts")
    #expect(place(9000, 100) == nil)
  }

  @Test(
    arguments: [
      ("display 1", 1), ("Display 2", 2), ("screen 0", 0), ("Bildschirm 1", 1), ("Safari", nil),
      ("the window of display settings", nil),
    ] as [(String, Int?)])
  func displaysAreMeantByTheirNumber(_ name: String, _ number: Int?) {
    #expect(Reach.displayNumber(name) == number)
  }

  @Test func anEmptyPictureIsNone() throws {
    func picture(_ paint: (CGContext) -> Void) throws -> CGImage {
      let context = try #require(
        CGContext(
          data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
          space: CGColorSpace(name: CGColorSpace.sRGB)!,
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      paint(context)
      return try #require(context.makeImage())
    }
    #expect(WindowCamera.isEmpty(try picture { _ in }))
    #expect(
      WindowCamera.isEmpty(
        try picture {
          $0.setFillColor(gray: 0.95, alpha: 1)
          $0.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        }))
    #expect(
      !WindowCamera.isEmpty(
        try picture {
          $0.setFillColor(gray: 1, alpha: 1)
          $0.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
          $0.setFillColor(gray: 0.86, alpha: 1)
          $0.fill(CGRect(x: 0, y: 270, width: 400, height: 30))
        }), "a blank document has a bar at the top")
  }
}
