import AppKit
import Testing
import WingsuitCore

@testable import OverlayA

@MainActor
@Suite struct OverlayTests {
  // MARK: Marks

  @Test func drawsAndSettles() async throws {
    let bench = Bench()
    bench.overlay.add([circle("a", button)])
    let mark = try #require(bench.mark("a"))
    let art = try #require(mark.art)
    let inks = try #require(mark.layer?.root.sublayers?.last?.sublayers)
    #expect(inks.count == art.pieces.count)
    #expect(inks.allSatisfy { $0.mask != nil })
    #expect(abs(mark.end - mark.begin - art.duration) < 1e-9)

    var isDrawn = false
    let waiting = Task {
      await bench.overlay.waitUntilDrawn()
      isDrawn = true
    }
    await bench.time.advance(by: art.duration * 0.9)
    #expect(!isDrawn)
    await bench.time.advance(by: art.duration * 0.11)
    #expect(isDrawn)
    await waiting.value
    await bench.time.advance(by: 0.1)
    // Nothing is left that would cost anything while the mark just sits there.
    #expect(inks.allSatisfy { $0.mask == nil && ($0.animationKeys() ?? []).isEmpty })
  }

  /// "A bit more to the right" moves the very same drawing.
  @Test func changesAMarkWithoutDrawingItAgain() async throws {
    let bench = Bench()
    bench.overlay.add([circle("a", button)])
    await bench.time.advance(by: 5)
    let mark = try #require(bench.mark("a"))
    let (layer, art) = (try #require(mark.layer), mark.art?.pieces.count)
    let before = mark.visibleBounds
    let step = DrawingTransform(around: button.center, scale: 2, dx: 100, dy: 40)
    bench.overlay.transform(["a": step, "nobody": step])
    #expect(mark.layer === layer && mark.art?.pieces.count == art)
    #expect(layer.root.sublayers?.last?.sublayers?.allSatisfy { $0.mask == nil } == true)
    #expect(abs(mark.visibleBounds.width - 2 * before.width) < 0.01)
    #expect(abs(mark.visibleBounds.midX - before.midX - 100) < before.width)
    #expect(bench.overlay.annotations.first?.transform == step)
    // The pointer finds it at the new place, and no longer at the old one.
    #expect(mark.isHeld(by: CGPoint(x: mark.visibleBounds.midX, y: mark.visibleBounds.midY)))
    bench.overlay.restyle(["a"], color: .skySignal, background: nil)
    #expect(mark.layer === layer && mark.annotation.color == .skySignal)
    bench.overlay.transform(["a": .identity])
    #expect(mark.visibleBounds == before)
  }

  @Test func movedMarksStayMovedWhenTheirDisplayComesBack() throws {
    let bench = Bench(displays: [Bench.main, Bench.side])
    let target = ScreenRect(x: -1000, y: 100, width: 100, height: 40)
    var badge = note("b", "3", at: -700, 300, kind: .badge, on: 2)
    badge.displayID = 2
    bench.overlay.add([circle("s", target, on: 2), badge])
    let step = DrawingTransform(around: target.center, scale: 1.5, degrees: 30, dx: 80, dy: 60)
    bench.overlay.transform(["s": step, "b": step])
    let ring = try #require(bench.mark("s")?.visibleBounds)
    let number = try #require(bench.mark("b")?.visibleBounds)
    var moved = Bench.side
    moved.frame.x = 1512
    moved.visibleFrame.x = 1512
    bench.overlay.configure(displays: [Bench.main])
    bench.overlay.configure(displays: [Bench.main, moved])
    for (id, before) in [("s", ring), ("b", number)] {
      let now = try #require(bench.mark(id)?.visibleBounds)
      #expect(abs(now.midX - before.midX) < 0.01 && abs(now.midY - before.midY) < 0.01, "\(id)")
    }
  }

  @Test func wordsKeepOffAMovedMark() throws {
    let bench = Bench()
    bench.overlay.add([circle("c", button)])
    bench.overlay.transform(["c": DrawingTransform(around: button.center, dx: 400, dy: 200)])
    bench.overlay.add([note("n", "Here", at: 820, 510)])
    let text = try #require(bench.mark("n")?.visibleBounds)
    #expect(!text.intersects(button.cgRect.offsetBy(dx: 400, dy: 200)))
  }

  @Test func linesOfHandwritingNeverRunIntoEachOther() throws {
    let bench = Bench()
    let lines = ["1 2/5 + 3/4", "= 7/5 + 3/4", "= 28/20 + 15/20", "= 2 3/20"]
    bench.overlay.add(
      lines.enumerated().map {
        note("p\($0.offset)", $0.element, at: 100, 100 + 30 * Double($0.offset), kind: .pencil)
      })
    let areas = try lines.indices.map { try #require(bench.mark("p\($0)")?.visibleBounds) }
    for (above, below) in zip(areas, areas.dropFirst()) {
      #expect(below.minY > above.maxY - 14 && below.minX == above.minX)
    }
    // With room enough, each stays exactly where it was put.
    bench.overlay.remove(nil)
    bench.overlay.add([
      note("a", "0,225", at: 300, 100, kind: .pencil),
      note("b", "0,775", at: 300, 200, kind: .pencil),
    ])
    let gap =
      try #require(bench.mark("b")?.visibleBounds).minY
      - #require(bench.mark("a")?.visibleBounds).minY
    #expect(gap == 100)
  }

  @Test func aFreeDrawingIsPaintedAndFillsItsPlace() async throws {
    let bench = Bench()
    var mark = Annotation(
      id: "moon", kind: .picture,
      geometry: .rect(ScreenRect(x: 200, y: 100, width: 400, height: 260)),
      displayID: 1)
    mark.picture = SamplePicture.night
    bench.overlay.add([mark])
    let shown = try #require(bench.mark("moon"))
    await shown.picture?.waitUntilPainted()
    #expect(shown.picture?.layer.contents != nil)
    #expect(shown.visibleBounds == CGRect(x: 200, y: 100, width: 400, height: 260))
    #expect(PictureLayer.image("no picture", size: CGSize(width: 9, height: 9), scale: 1) == nil)
  }

  @Test func aShapeIsFilledAndCanBeRepainted() throws {
    let bench = Bench()
    let points = [(100.0, 100.0), (200, 100), (150, 180)].map { ScreenPoint(x: $0.0, y: $0.1) }
    bench.overlay.add([
      Annotation(
        id: "roof", kind: .shape, geometry: .path(points), color: .markerRed,
        background: .highlighterYellow, displayID: 1)
    ])
    let mark = try #require(bench.mark("roof"))
    #expect(mark.art?.paper?.contains(CGPoint(x: 150, y: 130)) == true)
    #expect(mark.layer?.style.paper == AnnotationColor.highlighterYellow.rgba)
    bench.overlay.restyle(["roof"], color: nil, background: .skySignal)
    #expect(mark.layer?.style.paper == AnnotationColor.skySignal.rgba)
  }

  @Test func waitingIncludesMarksAddedMeanwhile() async {
    let bench = Bench()
    await bench.overlay.waitUntilDrawn()
    bench.overlay.add([circle("a", button)])
    var isDrawn = false
    Task {
      await bench.overlay.waitUntilDrawn()
      isDrawn = true
    }
    await bench.time.advance(by: 0.2)
    bench.overlay.add([
      circle("b", ScreenRect(x: 10, y: 60, width: 1300, height: 700))
    ])
    await bench.time.advance(by: 1)
    #expect(!isDrawn)
    await bench.time.advance(by: 5)
    #expect(isDrawn)
  }

  @Test func marksStartOneAfterTheOther() {
    let bench = Bench()
    bench.overlay.add((0..<5).map { circle("m\($0)", button.insetBy(Double($0))) })
    let begins = bench.overlay.marks.map(\.begin)
    #expect(zip(begins, begins.dropFirst()).allSatisfy { $1 > $0 && $1 - $0 < 0.281 })
  }

  @Test func addingTheSameMarkAgainOnlyRecoloursIt() async throws {
    let bench = Bench()
    bench.overlay.add([circle("a", button)])
    let layer = try #require(bench.mark("a")?.layer)
    await bench.time.advance(by: 3)
    var again = circle("a", button)
    again.color = .skySignal
    bench.overlay.add([again])
    #expect(bench.overlay.annotations == [again])
    #expect(bench.mark("a")?.layer === layer)
    #expect(layer.style.ink == DesignTokens.Palette.skySignal)
  }

  @Test func aNewShapeReplacesTheOldOne() async throws {
    let bench = Bench()
    bench.overlay.add([circle("a", button), circle("b", button)])
    await bench.time.advance(by: 3)
    let old = try #require(bench.mark("a")?.layer)
    let moved = circle("a", ScreenRect(x: 800, y: 500, width: 90, height: 40))
    bench.overlay.add([moved])
    #expect(bench.overlay.annotations.map(\.id.rawValue) == ["b", "a"])
    #expect(bench.mark("a")?.layer !== old)
    #expect(old.root.superlayer != nil)
    await bench.time.advance(by: 0.21)
    #expect(old.root.superlayer == nil)
  }

  @Test func theSameIDTwiceInOneCallLeavesOneMark() {
    let bench = Bench()
    bench.overlay.add([circle("a", button), circle("a", button.insetBy(-20))])
    #expect(bench.overlay.annotations == [circle("a", button.insetBy(-20))])
  }

  @Test func erasingTakesAFifthOfASecond() async throws {
    let bench = Bench()
    bench.overlay.add([circle("a", button), circle("b", button)])
    await bench.time.advance(by: 3)
    let layer = try #require(bench.mark("a")?.layer)
    bench.overlay.remove(["a", "unknown"])
    #expect(bench.overlay.annotations.map(\.id.rawValue) == ["b"])
    let mask = try #require(layer.root.sublayers?.last?.sublayers?.first?.mask)
    let hiding = try #require(mask.animation(forKey: "reveal") as? CAKeyframeAnimation)
    #expect(hiding.duration == 0.2)
    let values = try #require(hiding.values as? [Double])
    #expect(values.first == 1 && values.last == 0)
    #expect(zip(values, values.dropFirst()).allSatisfy { $0 >= $1 })
    await bench.time.advance(by: 0.19)
    #expect(layer.root.superlayer != nil)
    await bench.time.advance(by: 0.02)
    #expect(layer.root.superlayer == nil)
  }

  @Test func erasingAnUnfinishedMarkStartsWhereThePenIs() async throws {
    let bench = Bench()
    bench.overlay.add([circle("a", ScreenRect(x: 50, y: 60, width: 900, height: 600))])
    let mark = try #require(bench.mark("a"))
    let duration = try #require(mark.art?.duration)
    await bench.time.advance(by: duration / 2)
    bench.overlay.remove(nil)
    let masks = try #require(mark.layer?.root.sublayers?.last?.sublayers).compactMap(\.mask)
    let starts = masks.compactMap {
      (($0.animation(forKey: "reveal") as? CAKeyframeAnimation)?.values as? [Double])?.first
    }
    #expect(starts.count == masks.count && starts.first == 1 && starts.last == 0, "\(starts)")
  }

  @Test func restylingRecoloursInPlace() async throws {
    let bench = Bench()
    bench.overlay.add([note("n", "Hello", at: 100, 100), circle("c", button)])
    await bench.time.advance(by: 3)
    let layer = try #require(bench.mark("n")?.layer)
    let bounds = bench.mark("n")?.visibleBounds
    bench.overlay.restyle(["n"], color: .inkWhite, background: .skySignal)
    #expect(bench.mark("n")?.layer === layer)
    #expect(bench.mark("n")?.visibleBounds == bounds)
    #expect(layer.style.paper == DesignTokens.Palette.skySignal)
    #expect(bench.mark("c")?.annotation.color == .markerRed)
    bench.overlay.restyle(nil, color: .highlighterYellow, background: nil)
    #expect(bench.overlay.annotations.allSatisfy { $0.color == .highlighterYellow })
    #expect(bench.mark("n")?.annotation.background == .skySignal)
  }

  @Test func highlightsAreYellowUnlessToldOtherwise() throws {
    let bench = Bench()
    let area = Annotation(
      id: "h", kind: .highlight, geometry: .rect(button), displayID: 1)
    bench.overlay.add([area])
    #expect(bench.mark("h")?.layer?.style.ink == DesignTokens.Palette.highlighterYellow)
    bench.overlay.restyle(["h"], color: .markerRed, background: nil)
    #expect(bench.mark("h")?.layer?.style.ink == DesignTokens.Palette.markerRed)
  }

  @Test func notesKeepOffTheCircleInTheSameCall() throws {
    let bench = Bench()
    bench.overlay.add([note("n", "Click here", at: 420, 310), circle("c", button)])
    let text = try #require(bench.mark("n")?.visibleBounds)
    #expect(!text.intersects(button.cgRect))
  }

  @Test func reduceMotionShowsMarksAtOnce() async throws {
    let bench = Bench(DisplayOptions(reduceMotion: true))
    bench.overlay.add([circle("a", ScreenRect(x: 9, y: 60, width: 1300, height: 700))])
    let mark = try #require(bench.mark("a"))
    #expect(abs(mark.end - mark.begin - 0.15) < 1e-9)
    #expect(mark.layer?.root.sublayers?.last?.sublayers?.allSatisfy { $0.mask == nil } == true)
  }

  // MARK: Hovering

  @Test func hoveringOffersTheXAndClickingItRemovesTheMark() async throws {
    let bench = Bench()
    var dismissed: [AnnotationID] = []
    bench.overlay.onUserDismiss = { dismissed.append($0) }
    bench.overlay.add([
      circle("a", button), circle("b", ScreenRect(x: 900, y: 600, width: 80, height: 40)),
    ])
    await bench.time.advance(by: 3)
    bench.pointer.move(to: 100, 700)
    #expect(bench.mark("a")?.dismiss == nil)
    bench.pointer.move(to: 450, 320)
    let panel = try #require(bench.mark("a")?.dismiss)
    #expect(panel.isOffered && !panel.ignoresMouseEvents)
    #expect(panel.frame.width == 28 && panel.frame.height == 28)
    // Top left of the mark, in AppKit's coordinates.
    let bounds = try #require(bench.mark("a")?.visibleBounds)
    #expect(panel.frame.minX < bounds.midX && panel.frame.midY > 982 - bounds.midY)
    let press = try #require(panel.contentView as? DismissButton)
    #expect(press.accessibilityLabel() == "Remove Circle")
    #expect(press.accessibilityPerformPress())
    #expect(dismissed == ["a"])
    #expect(bench.overlay.annotations.map(\.id.rawValue) == ["b"])
    #expect(!panel.isOffered)
  }

  @Test func theXStaysForAMomentAndThenGoes() async throws {
    let bench = Bench()
    bench.overlay.add([circle("a", button)])
    bench.pointer.move(to: 450, 320)
    let panel = try #require(bench.mark("a")?.dismiss)
    bench.pointer.move(to: 1000, 800)
    await bench.time.advance(by: 0.2)
    #expect(panel.isOffered)
    // Back in time.
    bench.pointer.move(to: 450, 320)
    await bench.time.advance(by: 1)
    #expect(panel.isOffered)
    bench.pointer.move(to: 1000, 800)
    await bench.time.advance(by: 0.4)
    #expect(!panel.isOffered)
  }

  @Test func insideABigFrameTheXStaysAway() async {
    let bench = Bench()
    let frame = Annotation(
      id: "f", kind: .rect, geometry: .rect(ScreenRect(x: 100, y: 100, width: 900, height: 600)),
      displayID: 1)
    bench.overlay.add([frame])
    bench.pointer.move(to: 550, 400)
    #expect(bench.mark("f")?.dismiss == nil)
    bench.pointer.move(to: 550, 96)
    #expect(bench.mark("f")?.dismiss?.isOffered == true)
  }

  @Test func theXNeverLeavesTheScreen() async throws {
    let bench = Bench()
    bench.overlay.add([circle("a", ScreenRect(x: 0, y: 0, width: 60, height: 30))])
    bench.pointer.move(to: 20, 20)
    let frame = try #require(bench.mark("a")?.dismiss?.frame)
    #expect(CGRect(x: 0, y: 0, width: 1512, height: 982).contains(frame))
  }

  @Test func theXMakesWayForTheAgentsClick() async throws {
    let bench = Bench()
    bench.overlay.add([circle("a", button)])
    bench.pointer.move(to: 450, 320)
    let panel = try #require(bench.mark("a")?.dismiss)
    let frame = panel.frame
    bench.overlay.place(at: ScreenPoint(x: frame.midX, y: 982 - frame.midY))
    #expect(!panel.isOffered)
  }

  @Test func thePointerIsWatchedOnlyWhileItMatters() {
    let bench = Bench()
    #expect(bench.pointer.onMove == nil)
    bench.overlay.add([circle("a", button)])
    #expect(bench.pointer.onMove != nil)
    bench.overlay.remove(nil)
    #expect(bench.pointer.onMove == nil)
    bench.overlay.setMode(.userDriving)
    #expect(bench.pointer.onMove != nil)
    bench.overlay.setMode(.hidden)
    #expect(bench.pointer.onMove == nil)
  }

  // MARK: Displays

  @Test func everyDisplayGetsAClickThroughWindow() throws {
    let bench = Bench(displays: [Bench.main, Bench.side])
    #expect(bench.overlay.screens.count == 2)
    for screen in bench.overlay.screens.values {
      let window = screen.window
      #expect(window.ignoresMouseEvents && !window.canBecomeKey && !window.isOpaque)
      #expect(window.level == .screenSaver && !window.hasShadow)
      #expect(window.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]))
    }
    let side = try #require(bench.overlay.screens[2]?.window.frame)
    // The side display's top is 200 points above the main one's.
    #expect(side == CGRect(x: -1920, y: 102, width: 1920, height: 1080))
  }

  @Test func marksAppearOnTheirOwnDisplay() throws {
    let bench = Bench(displays: [Bench.main, Bench.side])
    let rect = ScreenRect(x: -1000, y: 100, width: 100, height: 40)
    bench.overlay.add([circle("s", rect, on: 2), circle("lost", rect, on: 77)])
    #expect(bench.overlay.annotations.map(\.displayID) == [2, 2])
    let bounds = try #require(bench.mark("s")?.visibleBounds)
    #expect(bounds.contains(CGPoint(x: 970, y: 320)))
    #expect(bench.overlay.screens[2]?.ink.sublayers?.count == 2)
    #expect(bench.overlay.screens[1]?.ink.sublayers == nil)
  }

  @Test func configuringAgainChangesNothing() {
    let bench = Bench()
    bench.overlay.add([circle("a", button)])
    let (window, layer) = (bench.overlay.screens[1]?.window, bench.mark("a")?.layer)
    bench.overlay.configure(displays: [Bench.main])
    #expect(bench.overlay.screens[1]?.window === window)
    #expect(bench.mark("a")?.layer === layer)
  }

  @Test func marksComeBackWithTheirDisplay() {
    let bench = Bench(displays: [Bench.main, Bench.side])
    bench.overlay.add([circle("s", ScreenRect(x: -1000, y: 100, width: 100, height: 40), on: 2)])
    let place = bench.mark("s")?.visibleBounds ?? .null
    bench.overlay.configure(displays: [Bench.main])
    #expect(bench.overlay.annotations.isEmpty)
    #expect(bench.overlay.screens[2] == nil)
    var moved = Bench.side
    moved.frame.x = 1512
    moved.visibleFrame.x = 1512
    bench.overlay.configure(displays: [Bench.main, moved])
    #expect(bench.overlay.annotations.count == 1)
    #expect(bench.overlay.screens[2]?.ink.sublayers?.count == 1)
    // On the same spot of that display, although it's now on the other side.
    let now = bench.mark("s")?.visibleBounds ?? .null
    #expect(abs(now.minX - place.minX) < 0.01 && abs(now.minY - place.minY) < 0.01)
    #expect(bench.overlay.annotations[0].geometryBounds.x == 2432)
  }

  @Test func marksMoveAlongWithTheirDisplay() {
    let bench = Bench(displays: [Bench.main, Bench.side])
    bench.overlay.add([circle("s", ScreenRect(x: -1000, y: 100, width: 100, height: 40), on: 2)])
    let before = bench.mark("s")?.visibleBounds
    var moved = Bench.side
    moved.frame.x = 1512
    moved.visibleFrame.x = 1512
    bench.overlay.configure(displays: [Bench.main, moved])
    #expect(bench.overlay.annotations[0].geometryBounds.x == 2432)
    #expect(bench.mark("s")?.visibleBounds == before)
  }

  @Test func marksAddedBeforeTheWindowsShowUpLater() {
    let bench = Bench(displays: [])
    bench.overlay.add([circle("a", button)])
    #expect(bench.overlay.annotations.count == 1)
    bench.overlay.configure(displays: [Bench.main])
    #expect(bench.overlay.screens[1]?.ink.sublayers?.count == 1)
  }

  @Test func tearingDownRemovesEverything() {
    let bench = Bench()
    bench.overlay.add([circle("a", button)])
    bench.overlay.highlightReviewTarget(button)
    bench.overlay.showCaption("Hello", near: button)
    bench.overlay.setMode(.userDriving)
    bench.overlay.tearDown()
    #expect(bench.overlay.screens.isEmpty && bench.overlay.annotations.isEmpty)
    #expect(bench.pointer.onMove == nil && bench.overlay.location == nil)
    bench.overlay.configure(displays: [Bench.main])
    #expect(bench.overlay.screens.count == 1)
  }

  // MARK: Cursor

  @Test func glidingReturnsOnArrival() async {
    let bench = Bench()
    bench.overlay.place(at: ScreenPoint(x: 100, y: 100))
    bench.overlay.setMode(.acting)
    var hasArrived = false
    let target = ScreenPoint(x: 700, y: 500)
    Task {
      await bench.overlay.glide(to: target, over: .milliseconds(220))
      hasArrived = true
    }
    await bench.time.advance(by: 0.21)
    #expect(!hasArrived)
    #expect(bench.overlay.location == target)
    await bench.time.advance(by: 0.011)
    #expect(hasArrived)
    #expect(bench.overlay.currentPosition == target.cgPoint)
  }

  @Test func aNewGlideStartsFromWhereTheCursorIs() async throws {
    let bench = Bench()
    bench.overlay.place(at: ScreenPoint(x: 100, y: 100))
    Task { await bench.overlay.glide(to: ScreenPoint(x: 900, y: 100), over: .milliseconds(450)) }
    await bench.time.advance(by: 0.08)
    let before = try #require(bench.overlay.currentPosition)
    #expect(before.x > 150 && before.x < 850)
    Task { await bench.overlay.glide(to: ScreenPoint(x: 100, y: 700), over: .milliseconds(220)) }
    await bench.time.settle()
    let after = try #require(bench.overlay.currentPosition)
    #expect(after.distance(to: before) < 0.001)
  }

  @Test func reduceMotionJumps() async {
    let bench = Bench(DisplayOptions(reduceMotion: true))
    bench.overlay.place(at: ScreenPoint(x: 100, y: 100))
    await bench.overlay.glide(to: ScreenPoint(x: 700, y: 500), over: .milliseconds(450))
    #expect(bench.overlay.currentPosition == CGPoint(x: 700, y: 500))
  }

  @Test func cancellingAGlideReturnsAtOnce() async {
    let bench = Bench()
    bench.overlay.place(at: ScreenPoint(x: 100, y: 100))
    let gliding = Task {
      await bench.overlay.glide(to: ScreenPoint(x: 700, y: 500), over: .seconds(5))
    }
    await bench.time.settle()
    gliding.cancel()
    await gliding.value
  }

  /// "It shows a cursor without even having a cursor in the process."
  @Test func thereIsNoCursorUntilItPointsAtSomething() async throws {
    let bench = Bench()
    bench.pointer.location = ScreenPoint(x: 300, y: 200)
    let cursor = try #require(bench.overlay.screens[1]?.cursor)
    bench.overlay.setMode(.idle)
    #expect(cursor.root.opacity == 0, "thinking")
    bench.overlay.setMode(.acting)
    #expect(cursor.root.opacity == 0, "typing")
    let gliding = Task {
      await bench.overlay.glide(to: ScreenPoint(x: 700, y: 500), over: .seconds(5))
    }
    await bench.time.settle()
    #expect(cursor.root.opacity == 1)
    #expect(bench.overlay.currentPosition == CGPoint(x: 300, y: 200), "it starts at the user's")
    gliding.cancel()
    await gliding.value
    bench.overlay.setMode(.hidden)
    bench.overlay.setMode(.idle)
    #expect(cursor.root.opacity == 0, "the next task starts without one")
  }

  @Test func modesSetTheCursorsStrength() throws {
    let bench = Bench()
    bench.overlay.place(at: ScreenPoint(x: 100, y: 100))
    let cursor = try #require(bench.overlay.screens[1]?.cursor)
    #expect(cursor.root.opacity == 0)
    bench.overlay.setMode(.acting)
    #expect(cursor.root.opacity == 1)
    bench.overlay.setMode(.userDriving)
    #expect(cursor.root.opacity == 0.3)
    bench.overlay.setMode(.hidden)
    #expect(cursor.root.opacity == 0)
  }

  // MARK: Captions, reviews and VoiceOver

  @Test func captionsStayOffTheirTarget() throws {
    let bench = Bench()
    bench.overlay.showCaption("Pick a folder, then press Save.", near: button)
    let frame = try #require(bench.overlay.captionFrame)
    #expect(!frame.intersects(button.cgRect))
    #expect(frame.width <= 320 && frame.height > 20)
    bench.overlay.showCaption("  ", near: button)
    #expect(bench.overlay.captionFrame == nil)
  }

  @Test func theReviewTargetPulsesOnEveryDisplayItTouches() throws {
    let bench = Bench(displays: [Bench.main, Bench.side])
    bench.overlay.highlightReviewTarget(ScreenRect(x: -50, y: 300, width: 100, height: 40))
    for screen in bench.overlay.screens.values { #expect(screen.ink.sublayers?.count == 1) }
    let outline = try #require(bench.overlay.screens[1]?.ink.sublayers?.first)
    #expect(outline.sublayers?.first?.animation(forKey: "pulse")?.repeatCount == .infinity)
    bench.overlay.highlightReviewTarget(nil)
    #expect(outline.opacity == 0)
  }

  @Test func reduceMotionKeepsTheReviewTargetStill() throws {
    let bench = Bench(DisplayOptions(reduceMotion: true))
    bench.overlay.highlightReviewTarget(button)
    let outline = try #require(bench.overlay.screens[1]?.ink.sublayers?.first)
    #expect(outline.sublayers?.allSatisfy { $0.animation(forKey: "pulse") == nil } == true)
  }

  @Test func voiceOverKnowsEveryMark() throws {
    let bench = Bench()
    var dismissed: [AnnotationID] = []
    bench.overlay.onUserDismiss = { dismissed.append($0) }
    bench.overlay.add([
      circle("c", button), note("n", "Click here", at: 700, 500),
      note("b", "3", at: 300, 600, kind: .badge),
    ])
    let elements = bench.overlay.accessibilityMarks(on: 1)
    #expect(elements.map { $0.accessibilityLabel() } == ["Circle", "Note: Click here", "Step 3"])
    let frame = elements[0].accessibilityFrame()
    #expect(frame.contains(CGPoint(x: 460, y: 982 - 320)))
    let remove = try #require(elements[1].accessibilityCustomActions()?.first)
    #expect(remove.name == "Remove" && remove.handler?() == true)
    #expect(dismissed == ["n"])
  }
}
