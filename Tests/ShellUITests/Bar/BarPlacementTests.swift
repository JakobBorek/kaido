import CoreGraphics
import Testing
import WingsuitCore

@testable import ShellUI

// Swift Testing in the 6.3.3 Command Line Tools misjudges CGFloat arithmetic inside `#expect`, so both
// sides are worked out first.
struct BarPlacementTests {
  /// A notched laptop display with the menu bar.
  private let laptop = BarScreen(
    id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
    visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 949), topInset: 32)
  /// Left of the laptop and higher up, with the Dock on its left side.
  private let external = BarScreen(
    id: 2, frame: CGRect(x: -2560, y: 200, width: 2560, height: 1440),
    visibleFrame: CGRect(x: -2480, y: 200, width: 2480, height: 1416), topInset: 24)

  private func pill(_ corner: BarCorner, on screen: BarScreen) -> CGRect {
    BarPlacement.panelFrame(for: corner, on: screen)
      .insetBy(dx: BarMetrics.shadowRoom, dy: 0)
  }

  @Test func thePillSitsTwelvePointsBelowTheMenuBar() {
    let actual1: CGFloat = laptop.barTop
    let expected1: CGFloat = 949 - 12
    #expect(actual1 == expected1)
    let panel = BarPlacement.panelFrame(for: .topCenter, on: laptop)
    let actual2: CGFloat = panel.maxY - BarMetrics.shadowRoom
    let expected2: CGFloat = laptop.barTop
    #expect(actual2 == expected2)
    #expect(panel.minY == laptop.visibleFrame.minY, "cards have the whole height to grow into")
    #expect(panel.midX == laptop.frame.midX)
    #expect(pill(.topCenter, on: laptop).width == 400)
  }

  @Test func cornersKeepTheMarginOnEveryDisplay() {
    #expect(pill(.topLeft, on: laptop).minX == 12)
    let actual3: CGFloat = pill(.topRight, on: laptop).maxX
    let expected3: CGFloat = 1512 - 12
    #expect(actual3 == expected3)
    // The Dock takes the left edge there, but the centre is the display's own.
    let actual4: CGFloat = pill(.topLeft, on: external).minX
    let expected4: CGFloat = -2480 + 12
    #expect(actual4 == expected4)
    #expect(pill(.topRight, on: external).maxX == -12)
    #expect(pill(.topCenter, on: external).midX == -1280)
  }

  @Test func theBarStaysPutWhenTheMenuBarHides() {
    var fullScreen = laptop
    fullScreen.visibleFrame = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let actual5: CGFloat = fullScreen.barTop
    let expected5: CGFloat = 982 - 32 - 12
    #expect(actual5 == expected5, "never under the camera housing")
    #expect(abs(fullScreen.barTop - laptop.barTop) <= 1)
  }

  /// Anywhere the user lets go is where the icon stays, whatever the content around it does.
  @Test func theBarStaysWhereItIsLetGo() {
    for screen in [laptop, external] {
      for x in stride(from: screen.frame.minX, through: screen.frame.maxX, by: 97) {
        for y in stride(from: screen.frame.minY, through: screen.frame.maxY, by: 83) {
          let place = BarPlacement.place(at: CGPoint(x: x, y: y), on: screen)
          let icon = CGRect(
            x: place.icon.x - 22, y: place.icon.y - 22, width: 44, height: 44)
          #expect(screen.visibleFrame.contains(icon), "whole, and clear of the Dock and menu bar")
          let panel = BarPlacement.panelFrame(for: place, on: screen)
          let back = BarPlacement.icon(
            in: panel, lean: BarPlacement.lean(of: place, on: screen), opensUp: place.opensUp)
          #expect(abs(back.x - place.icon.x) <= 1 && abs(back.y - place.icon.y) <= 1)
          let space = BarPlacement.occupied(place, on: screen, height: 44)
          #expect(
            space.minX >= screen.visibleFrame.minX && space.maxX <= screen.visibleFrame.maxX,
            "the field and the cards fit beside it")
          let again = BarPlacement.place(for: BarPlacement.spot(of: place, on: screen), on: screen)
          #expect(abs(again.icon.x - place.icon.x) < 0.01 && again.side == place.side)
        }
      }
    }
  }

  @Test func cardsOpenTowardsTheRoom() {
    #expect(!BarPlacement.place(at: CGPoint(x: 700, y: 800), on: laptop).opensUp)
    #expect(BarPlacement.place(at: CGPoint(x: 700, y: 100), on: laptop).opensUp)
    #expect(BarPlacement.place(at: CGPoint(x: 700, y: 500), on: laptop).side == .topCenter)
    #expect(BarPlacement.place(at: CGPoint(x: 60, y: 500), on: laptop).side == .topLeft)
    #expect(BarPlacement.place(at: CGPoint(x: 1480, y: 500), on: laptop).side == .topRight)
  }

  @Test func onlyCloseToACornerItMovesIn() {
    for corner in BarCorner.allCases {
      var place = BarPlacement.place(for: corner, on: laptop)
      place.icon.x += 15
      #expect(BarPlacement.corner(pulling: place, on: laptop) == corner)
      place.icon.y -= 60
      #expect(BarPlacement.corner(pulling: place, on: laptop) == nil)
    }
  }

  @Test func theBarStepsAsideToTheNearestFreePlace() {
    let home = BarPlacement.place(for: .topCenter, on: laptop)
    func clear(_ x: Double, _ y: Double = 910, from place: BarPlace? = nil) -> CGFloat? {
      BarPlacement.place(
        clearing: CGPoint(x: x, y: y), from: place ?? home, on: laptop, height: 110
      ).map { BarPlacement.midX(of: $0, on: laptop) }
    }
    #expect(clear(756) == 212, "left and right are as far: left comes first")
    #expect(clear(500) == 756 && clear(756, 700) == 756, "it isn't in the way there")
    #expect(clear(100, from: BarPlacement.place(for: .topLeft, on: laptop)) == 756)
    let low = BarPlacement.place(at: CGPoint(x: 756, y: 120), on: laptop)
    #expect(clear(756, 180, from: low) == 212, "in its own row, with the cards above it")
    #expect(clear(756, 910, from: low) == 756)
    for x in stride(from: 0.0, through: 1512, by: 4) { #expect(clear(x) != nil, "\(x)") }
  }

  @Test func aTinyDisplayStillFitsTheBar() {
    let tiny = BarScreen(
      id: 3, frame: CGRect(x: 0, y: 0, width: 480, height: 360),
      visibleFrame: CGRect(x: 0, y: 0, width: 480, height: 336), topInset: 24)
    #expect(BarPlacement.width(on: tiny) == 400)
    for corner in BarCorner.allCases {
      #expect(pill(corner, on: tiny).minX >= 11 && pill(corner, on: tiny).maxX <= 469)
    }
    let home = BarPlacement.place(for: .topCenter, on: tiny)
    #expect(
      BarPlacement.place(clearing: CGPoint(x: 240, y: 300), from: home, on: tiny, height: 56) == nil
    )
  }

  @Test func displaysFromTheContractConvertToAppKit() {
    let info = DisplayInfo(
      id: 7, index: 1, name: "Right",
      frame: ScreenRect(x: 1512, y: -100, width: 1920, height: 1080),
      visibleFrame: ScreenRect(x: 1512, y: -76, width: 1920, height: 1056), scale: 1, isMain: false)
    let screen = BarScreen(info, mainDisplayHeight: 982)
    #expect(screen.frame == CGRect(x: 1512, y: 2, width: 1920, height: 1080))
    let actual6: CGFloat = screen.barTop
    let expected6: CGFloat = 1082 - 24 - 12
    #expect(actual6 == expected6)
  }
}

struct BarDragTests {
  @Test func theBarFollowsThePointerExactly() {
    let drag = BarDrag(pointer: CGPoint(x: 700, y: 900), origin: CGPoint(x: 400, y: 0))
    #expect(drag.move(to: CGPoint(x: 650, y: 880)) == CGPoint(x: 350, y: -20))
    #expect(drag.move(to: CGPoint(x: 700, y: 900)) == CGPoint(x: 400, y: 0))
  }
}

struct PanelSpringTests {
  private func run(_ spring: inout PanelSpring, limit: Double = 2) -> Double {
    var time = 0.0
    while !spring.isSettled, time < limit {
      spring.step(1.0 / 60)
      time += 1.0 / 60
    }
    return time
  }

  @Test func itArrivesExactlyAndStops() {
    var spring = PanelSpring(origin: CGPoint(x: 100, y: 50))
    spring.targetOrigin = CGPoint(x: 900, y: 0)
    let time = run(&spring)
    #expect(spring.origin == CGPoint(x: 900, y: 0) && spring.isSettled)
    #expect(time < 0.75, "took \(time) s")
  }

  @Test func theFadeIsReadableWithinThreeFrames() {
    var spring = PanelSpring(origin: CGPoint(x: 0, y: 6), alpha: 0.25)
    spring.targetOrigin = .zero
    spring.targetAlpha = 1
    for _ in 0..<3 { spring.step(1.0 / 60) }
    #expect(spring.alpha > 0.6, "\(spring.alpha)")
    #expect(run(&spring) < 0.4)
  }

  @Test func turningAroundMidwayNeitherJumpsNorOvershootsTheFade() {
    var spring = PanelSpring(origin: CGPoint(x: 0, y: 6), alpha: 0)
    spring.targetOrigin = .zero
    spring.targetAlpha = 1
    for _ in 0..<4 { spring.step(1.0 / 60) }
    let before = spring
    spring.targetAlpha = 0
    spring.targetOrigin = CGPoint(x: 0, y: 6)
    spring.step(1.0 / 60)
    #expect(abs(spring.alpha - before.alpha) < 0.35 && abs(spring.origin.y - before.origin.y) < 1.5)
    while !spring.isSettled {
      spring.step(1.0 / 60)
      #expect((0...1).contains(spring.alpha))
    }
    #expect(spring.alpha == 0)
  }

  @Test func aLongHitchDoesNotBreakIt() {
    var spring = PanelSpring()
    spring.targetOrigin = CGPoint(x: 500, y: 0)
    spring.push(CGPoint(x: 9000, y: 0))
    spring.step(5)
    #expect(spring.origin == CGPoint(x: 500, y: 0))
  }
}
