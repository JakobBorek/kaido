import AppKit
import IOSurface
import Testing
import WingsuitCore

@testable import OverlayB

/// Reads what's really on the canvas.
@MainActor
private func pixels(_ screen: CanvasScreen, in rect: CGRect) -> (inked: Int, total: Int) {
  let context = CGContext(
    data: nil, width: Int(rect.width), height: Int(rect.height), bitsPerComponent: 8,
    bytesPerRow: Int(rect.width) * 4, space: CGColorSpaceCreateDeviceRGB(),
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  context.translateBy(x: -rect.minX, y: rect.maxY - screen.bounds.height)
  for view in [screen.root.subviews.first, screen.root.subviews.last] {
    for tile in view?.layer?.sublayers?.first?.sublayers ?? [] {
      guard let surface = tile.contents as? IOSurface else { continue }
      surface.lock(options: .readOnly, seed: nil)
      defer { surface.unlock(options: .readOnly, seed: nil) }
      let sheet = CGContext(
        data: surface.baseAddress, width: surface.width, height: surface.height,
        bitsPerComponent: 8, bytesPerRow: surface.bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
          | CGBitmapInfo.byteOrder32Little.rawValue)
      if let picture = sheet?.makeImage() { context.draw(picture, in: tile.frame) }
    }
  }
  let data = context.data!.assumingMemoryBound(to: UInt8.self)
  let count = Int(rect.width) * Int(rect.height)
  return ((0..<count).filter { data[$0 * 4 + 3] > 40 }.count, count)
}

@MainActor
@Suite struct CanvasTests {
  // MARK: Drawing

  @Test func marksGrowAndThenTheCanvasRests() async throws {
    let studio = Studio()
    studio.overlay.add([ring("a", button)])
    let screen = try #require(studio.overlay.screens[1])
    let area = CGRect(x: 360, y: 260, width: 200, height: 120)
    await studio.play(0.1)
    let early = pixels(screen, in: area).inked
    await studio.play(0.15)
    let later = pixels(screen, in: area).inked
    #expect(early > 50 && later > early)
    await studio.play(1)
    let done = pixels(screen, in: area).inked
    #expect(done > later)
    #expect(studio.isResting)
    // The button itself stays clear.
    #expect(pixels(screen, in: button.cgRect).inked == 0)
    let drawn = screen.redrawnTiles
    let frames = await studio.play(2)
    #expect(frames == 0 && screen.redrawnTiles == drawn)
  }

  @Test func aFrameTouchesOnlyAFewTiles() async throws {
    let studio = Studio()
    let rect = ScreenRect(x: 60, y: 80, width: 1380, height: 780)
    studio.overlay.add([
      Annotation(id: "f", kind: .rect, geometry: .rect(rect), displayID: 1)
    ])
    let screen = try #require(studio.overlay.screens[1])
    await studio.play(0.3)
    let before = screen.redrawnTiles
    let frames = await studio.play(0.5)
    #expect(Double(screen.redrawnTiles - before) / Double(frames) < 3)
  }

  @Test func erasingClearsTheCanvasIn200Milliseconds() async throws {
    let studio = Studio()
    let screen = try #require(studio.overlay.screens[1])
    studio.overlay.add([ring("a", button), words("n", "Hello there", at: 800, 500)])
    await studio.play(3)
    #expect(screen.tileCount > 0)
    studio.overlay.remove(nil)
    #expect(studio.overlay.annotations.isEmpty)
    await studio.play(0.1)
    let left = pixels(screen, in: CGRect(x: 360, y: 260, width: 200, height: 120)).inked
    #expect(left > 0)
    await studio.play(0.12)
    #expect(screen.tileCount == 0 && screen.ink.isEmpty)
    #expect(studio.isResting)
  }

  @Test func erasingStartsWhereThePenIs() async throws {
    let studio = Studio()
    let screen = try #require(studio.overlay.screens[1])
    let all = CGRect(x: 0, y: 0, width: 1512, height: 982)
    studio.overlay.add([ring("a", ScreenRect(x: 100, y: 100, width: 1000, height: 600))])
    await studio.play(1)
    let drawn = pixels(screen, in: all).inked
    studio.overlay.remove(["a"])
    await studio.play(1.0 / 60)
    let next = pixels(screen, in: all).inked
    #expect(next < drawn && next > drawn / 2)
  }

  @Test func waitingEndsWithTheLastMark() async {
    let studio = Studio()
    await studio.overlay.waitUntilDrawn()
    studio.overlay.add([ring("a", button), words("n", "Then pick a folder", at: 800, 500)])
    var isDone = false
    Task {
      await studio.overlay.waitUntilDrawn()
      isDone = true
    }
    let end = studio.overlay.entries.map(\.end).max() ?? 0
    await studio.play(end - studio.time.now - 0.05)
    #expect(!isDone)
    await studio.play(0.1)
    #expect(isDone)
  }

  @Test func reduceMotionFadesInstead() async throws {
    let studio = Studio(Comfort(reduceMotion: true))
    let screen = try #require(studio.overlay.screens[1])
    studio.overlay.add([ring("a", ScreenRect(x: 100, y: 100, width: 1000, height: 600))])
    await studio.play(0.05)
    let all = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let faint = pixels(screen, in: all).inked
    await studio.play(0.15)
    #expect(faint > 0 && studio.isResting)
    studio.overlay.remove(nil)
    await studio.play(0.2)
    #expect(screen.tileCount == 0)
  }

  // MARK: Marks

  @Test func theSameMarkAgainIsOnlyRecoloured() async throws {
    let studio = Studio()
    studio.overlay.add([ring("a", button)])
    let sprite = try #require(studio.entry("a")?.sprite)
    await studio.play(2)
    var again = ring("a", button)
    again.color = .skySignal
    studio.overlay.add([again])
    #expect(studio.entry("a")?.sprite === sprite)
    #expect(studio.overlay.annotations == [again])
    #expect(await studio.play(1) > 5)
    #expect(studio.isResting)
  }

  @Test func aNewShapeReplacesTheOld() async throws {
    let studio = Studio()
    studio.overlay.add([ring("a", button), ring("b", button)])
    await studio.play(2)
    let moved = ring("a", ScreenRect(x: 900, y: 600, width: 90, height: 40))
    studio.overlay.add([moved, moved])
    #expect(studio.overlay.annotations == [ring("b", button), moved])
    await studio.play(3)
    #expect(studio.overlay.screens[1]?.ink.count == 2)
  }

  @Test func restylingKeepsPlaceAndShape() async throws {
    let studio = Studio()
    studio.overlay.add([
      words("n", "Hello", at: 100, 100), ring("c", button),
      words("b", "4", at: 700, 300, kind: .badge),
    ])
    await studio.play(2)
    let bounds = studio.entry("n")?.bounds
    studio.overlay.restyle(["n", "b"], color: .inkWhite, background: .skySignal)
    #expect(studio.entry("n")?.bounds == bounds)
    #expect(
      studio.entry("b")?.plate?.kind
        == .badge("4", DesignTokens.Palette.inkWhite, DesignTokens.Palette.skySignal))
    #expect(studio.entry("c")?.annotation.color == .markerRed)
    studio.overlay.restyle(nil, color: .highlighterYellow, background: nil)
    #expect(studio.overlay.annotations.allSatisfy { $0.color == .highlighterYellow })
  }

  @Test func highlightsAreYellowUntilSomebodyWantsRed() throws {
    let studio = Studio()
    studio.overlay.add([
      Annotation(id: "h", kind: .highlight, geometry: .rect(button), displayID: 1)
    ])
    let entry = try #require(studio.entry("h"))
    #expect(entry.ink(Comfort()).fill == DesignTokens.Palette.highlighterYellow)
    studio.overlay.restyle(["h"], color: .markerRed, background: nil)
    #expect(entry.ink(Comfort()).fill == DesignTokens.Palette.markerRed)
  }

  @Test func wordsKeepOffWhatTheyAreAbout() throws {
    let studio = Studio()
    studio.overlay.add([words("n", "Click here", at: 420, 310), ring("c", button)])
    let text = try #require(studio.entry("n")?.bounds)
    #expect(!text.intersects(button.cgRect))
  }

  @Test func everyInkShowsUpOnBlackAndWhite() {
    for word in ["red", "yellow", "white", "blue", "green", "orange", "purple", "black"] {
      var note = words("n", "Hi", at: 0, 0)
      note.color = AnnotationColor(parsing: word) ?? .markerRed
      let ink = Ink(note, isColorChosen: true, comfort: Comfort())
      for page in [DesignTokens.Palette.inkWhite, RGBAColor(hex: 0)] {
        let isClear = Ink.contrast(ink.fill, page) >= 3
        let hasEdge = Ink.contrast(ink.edge, page) >= 3 && Ink.contrast(ink.edge, ink.fill) >= 3
        #expect(isClear || hasEdge, "\(word)")
      }
    }
  }

  // MARK: Shapes and movement

  @Test func shapesAreFilledAndCanBeRepainted() async throws {
    let studio = Studio()
    let screen = try #require(studio.overlay.screens[1])
    let points = [(100.0, 100.0), (300, 100), (200, 260)].map { ScreenPoint(x: $0.0, y: $0.1) }
    studio.overlay.add([
      Annotation(
        id: "roof", kind: .shape, geometry: .path(points), color: .markerRed,
        background: .highlighterYellow, displayID: 1)
    ])
    let inside = CGRect(x: 180, y: 130, width: 40, height: 40)
    await studio.play(0.1)
    #expect(pixels(screen, in: inside).inked == 0)
    await studio.play(2)
    #expect(pixels(screen, in: inside).inked == 1600 && studio.isResting)
    let sprite = studio.entry("roof")?.sprite
    studio.overlay.restyle(["roof"], color: nil, background: .skySignal)
    #expect(studio.entry("roof")?.sprite === sprite)
    #expect(studio.entry("roof")?.ink(Comfort()).paper == DesignTokens.Palette.skySignal)
    await studio.play(1)
    #expect(studio.isResting)
  }

  @Test func changesAMarkWithoutDrawingItAgain() async throws {
    let studio = Studio()
    let screen = try #require(studio.overlay.screens[1])
    studio.overlay.add([ring("a", button)])
    await studio.play(3)
    let entry = try #require(studio.entry("a")), sprite = try #require(entry.sprite)
    let before = entry.bounds
    let step = DrawingTransform(around: button.center, scale: 2, dx: 500, dy: 300)
    studio.overlay.transform(["a": step, "nobody": step])
    #expect(studio.overlay.annotations.first?.transform == step)
    await studio.play(0.1)
    // On its way: neither here nor there, and complete.
    let old = CGRect(x: 380, y: 260, width: 160, height: 120)
    #expect(pixels(screen, in: before.integral).inked > 0 || !studio.isResting)
    await studio.play(1)
    #expect(studio.isResting && entry.sprite === sprite)
    #expect(abs(entry.bounds.width - 2 * before.width) < 0.01)
    #expect(pixels(screen, in: old).inked == 0)
    #expect(pixels(screen, in: entry.bounds.integral).inked > 500)
    // The pointer finds it at its new place, and no longer at the old one.
    #expect(entry.isTouched(at: Vector(entry.bounds.minX + 4, entry.bounds.midY)))
    #expect(!entry.isTouched(at: Vector(before.midX, before.midY)))
    studio.overlay.transform(["a": .identity])
    await studio.play(1)
    #expect(entry.bounds == before)
  }

  @Test func partsOfAnObjectTurnAsOne() {
    let step = DrawingTransform(
      around: ScreenPoint(x: 700, y: 400), scale: 1.4, degrees: 75, dx: 120, dy: -60
    ).local(to: .zero)
    let (a, b) = (CGPoint(x: 600, y: 350), CGPoint(x: 820, y: 500))
    let journey = Journey(from: .identity, to: step, begin: 0)
    let length = hypot(a.x - b.x, a.y - b.y)
    var last = 1.0
    for frame in 0...60 {
      let place = journey.place(at: Double(frame) / 100)
      let (p, q) = (a.applying(place), b.applying(place))
      let size = hypot(place.a, place.b)
      // Same shape at every moment, and growing steadily.
      #expect(abs(hypot(p.x - q.x, p.y - q.y) - length * size) < 1e-6)
      #expect(size >= last - 1e-9 && size <= 1.4 + 1e-9)
      last = size
    }
    let end = journey.place(at: 1)
    #expect(end == step)
    let slide = Journey(
      from: .identity, to: CGAffineTransform(translationX: 100, y: 40), begin: 0)
    let half = slide.place(at: 0.1)
    #expect(abs(half.ty / half.tx - 0.4) < 1e-9 && half.a == 1)
  }

  @Test func movedMarksStayMovedWhenTheirDisplayComesBack() async throws {
    let studio = Studio(displays: [Studio.main, Studio.left])
    let target = ScreenRect(x: -1000, y: 100, width: 100, height: 40)
    var badge = words("b", "3", at: -700, 300, kind: .badge)
    badge.displayID = 2
    studio.overlay.add([ring("s", target, on: 2), badge])
    let step = DrawingTransform(around: target.center, scale: 1.5, degrees: 30, dx: 80, dy: 60)
    studio.overlay.transform(["s": step, "b": step])
    await studio.play(3)
    let before = ["s", "b"].map { studio.entry($0)?.bounds ?? .null }
    var right = Studio.left
    right.frame.x = 1512
    right.visibleFrame.x = 1512
    studio.overlay.configure(displays: [Studio.main])
    studio.overlay.configure(displays: [Studio.main, right])
    for (id, old) in zip(["s", "b"], before) {
      let now = try #require(studio.entry(id)?.bounds)
      #expect(abs(now.midX - old.midX) < 0.01 && abs(now.midY - old.midY) < 0.01, "\(id)")
    }
  }

  @Test func reduceMotionMovesAtOnce() async throws {
    let studio = Studio(Comfort(reduceMotion: true))
    studio.overlay.add([ring("a", button), words("b", "1", at: 200, 200, kind: .badge)])
    await studio.play(1)
    let step = DrawingTransform(around: button.center, dx: 300)
    studio.overlay.transform(["a": step, "b": step])
    await studio.play(1.0 / 60)
    #expect(studio.isResting)
    #expect(studio.entry("b")?.plate?.view.frame.midX == 500)
  }

  // MARK: The X

  @Test func theXRemovesAMark() async throws {
    let studio = Studio()
    var removed: [AnnotationID] = []
    studio.overlay.onUserDismiss = { removed.append($0) }
    studio.overlay.add([
      ring("a", button), ring("b", ScreenRect(x: 900, y: 600, width: 80, height: 40)),
    ])
    await studio.play(2)
    studio.user.move(to: 100, 700)
    #expect(studio.entry("a")?.button == nil)
    studio.user.move(to: 450, 320)
    let remove = try #require(studio.entry("a")?.button)
    #expect(remove.isShown && !remove.window.ignoresMouseEvents)
    #expect(remove.window.frame.size == CGSize(width: 28, height: 28))
    #expect(remove.button.accessibilityLabel() == "Remove Circle")
    #expect(remove.button.acceptsFirstMouse(for: nil))
    remove.button.performClick(nil)
    #expect(removed == ["a"] && !remove.isShown && remove.window.ignoresMouseEvents)
    #expect(studio.overlay.annotations.map(\.id) == ["b"])
  }

  @Test func theXWaitsAMomentForThePointer() async throws {
    let studio = Studio()
    studio.overlay.add([ring("a", button)])
    studio.user.move(to: 450, 320)
    let remove = try #require(studio.entry("a")?.button)
    studio.user.move(to: 1000, 800)
    await studio.play(0.2)
    #expect(remove.isShown)
    studio.user.move(to: 450, 320)
    await studio.play(1)
    #expect(remove.isShown)
    studio.user.move(to: 1000, 800)
    await studio.play(0.5)
    #expect(!remove.isShown)
  }

  @Test func theXGivesWayToTheAgent() throws {
    let studio = Studio()
    studio.overlay.add([ring("a", button)])
    studio.user.move(to: 450, 320)
    let remove = try #require(studio.entry("a")?.button)
    let frame = remove.window.frame
    studio.overlay.place(at: ScreenPoint(x: frame.midX, y: 982 - frame.midY))
    #expect(!remove.isShown && remove.window.ignoresMouseEvents)
  }

  @Test func insideALargeFrameThereIsNoX() {
    let studio = Studio()
    studio.overlay.add([
      Annotation(
        id: "f", kind: .rect, geometry: .rect(ScreenRect(x: 100, y: 100, width: 900, height: 600)),
        displayID: 1)
    ])
    studio.user.move(to: 550, 400)
    #expect(studio.entry("f")?.button == nil)
    studio.user.move(to: 550, 96)
    #expect(studio.entry("f")?.button?.isShown == true)
  }

  @Test func thePointerIsFollowedOnlyWhenNeeded() {
    let studio = Studio()
    #expect(studio.user.follower == nil)
    studio.overlay.add([ring("a", button)])
    #expect(studio.user.follower != nil)
    studio.overlay.remove(nil)
    #expect(studio.user.follower == nil)
  }

  // MARK: Displays

  @Test func windowsCoverEveryDisplayAndLetClicksThrough() throws {
    let studio = Studio(displays: [Studio.main, Studio.left])
    for screen in studio.overlay.screens.values {
      #expect(screen.window.ignoresMouseEvents && !screen.window.canBecomeKey)
      #expect(screen.window.level == .screenSaver && !screen.window.isOpaque)
      #expect(screen.window.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]))
    }
    #expect(
      studio.overlay.screens[2]?.window.frame == CGRect(x: -1920, y: 102, width: 1920, height: 1080)
    )
  }

  @Test func marksGoWhereTheirDisplayGoes() async throws {
    let studio = Studio(displays: [Studio.main, Studio.left])
    studio.overlay.add([ring("s", ScreenRect(x: -1000, y: 100, width: 100, height: 40), on: 2)])
    await studio.play(2)
    let place = studio.entry("s")?.bounds
    studio.overlay.configure(displays: [Studio.main])
    #expect(studio.overlay.annotations.isEmpty)
    var right = Studio.left
    right.frame.x = 1512
    right.visibleFrame.x = 1512
    studio.overlay.configure(displays: [Studio.main, right])
    #expect(studio.overlay.annotations.count == 1)
    // It's there with the first frame, not drawn again.
    await studio.play(1.0 / 60)
    #expect(studio.isResting)
    #expect(studio.entry("s")?.bounds == place)
    #expect(studio.overlay.screens[2]?.tileCount ?? 0 > 0)
  }

  @Test func configuringAgainKeepsTheWindow() {
    let studio = Studio()
    let window = studio.overlay.screens[1]?.window
    studio.overlay.configure(displays: [Studio.main])
    #expect(studio.overlay.screens[1]?.window === window)
  }

  @Test func marksWaitForTheirWindow() async {
    let studio = Studio(displays: [])
    studio.overlay.add([ring("a", button), words("n", "Hi", at: 700, 300)])
    #expect(studio.overlay.annotations.count == 2)
    studio.overlay.configure(displays: [Studio.main])
    await studio.play(0.1)
    #expect(studio.overlay.screens[1]?.ink.count == 2)
  }

  @Test func tearingDownLeavesNothing() async {
    let studio = Studio()
    studio.overlay.add([ring("a", button)])
    studio.overlay.highlightReviewTarget(button)
    studio.overlay.showCaption("Hello", near: button)
    studio.overlay.setMode(.userDriving)
    studio.overlay.tearDown()
    #expect(studio.overlay.screens.isEmpty && studio.overlay.annotations.isEmpty)
    #expect(studio.user.follower == nil && studio.overlay.location == nil)
  }

  // MARK: Cursor

  @Test func glidesArriveOnTime() async throws {
    let studio = Studio()
    studio.overlay.place(at: ScreenPoint(x: 100, y: 100))
    studio.overlay.setMode(.acting)
    await studio.play(0.3)
    #expect(studio.isResting)
    var hasArrived = false
    Task {
      await studio.overlay.glide(to: ScreenPoint(x: 700, y: 500), over: .milliseconds(200))
      hasArrived = true
    }
    await studio.play(0.1833)
    #expect(!hasArrived && studio.overlay.location == ScreenPoint(x: 700, y: 500))
    await studio.play(0.0334)
    #expect(hasArrived)
    await studio.play(0.3)
    #expect(studio.isResting)
    let screen = try #require(studio.overlay.screens[1])
    #expect(pixels(screen, in: CGRect(x: 700, y: 500, width: 28, height: 28)).inked > 150)
    #expect(pixels(screen, in: CGRect(x: 80, y: 80, width: 200, height: 200)).inked == 0)
  }

  @Test func aNewGlideTakesOverInFlight() async throws {
    let studio = Studio()
    studio.overlay.place(at: ScreenPoint(x: 100, y: 100))
    studio.overlay.setMode(.acting)
    Task { await studio.overlay.glide(to: ScreenPoint(x: 900, y: 100), over: .milliseconds(450)) }
    await studio.play(0.1)
    let pointer = try #require(studio.overlay.pointer)
    let before = pointer.place(at: studio.time.now)
    #expect(before.x > 150 && before.x < 850)
    Task { await studio.overlay.glide(to: ScreenPoint(x: 100, y: 700), over: .milliseconds(200)) }
    await studio.calm()
    #expect((pointer.place(at: studio.time.now) - before).length < 0.001)
  }

  @Test func reduceMotionJumps() async {
    let studio = Studio(Comfort(reduceMotion: true))
    studio.overlay.place(at: ScreenPoint(x: 100, y: 100))
    await studio.overlay.glide(to: ScreenPoint(x: 700, y: 500), over: .seconds(1))
    #expect(studio.overlay.pointer?.place(at: studio.time.now) == Vector(700, 500))
  }

  @Test func stoppingAGlideReturnsAtOnce() async {
    let studio = Studio()
    studio.overlay.place(at: ScreenPoint(x: 100, y: 100))
    let glide = Task {
      await studio.overlay.glide(to: ScreenPoint(x: 700, y: 500), over: .seconds(9))
    }
    await studio.calm()
    glide.cancel()
    await glide.value
  }

  @Test func theCursorFadesWhenTheUserDrives() async throws {
    let studio = Studio()
    studio.user.location = ScreenPoint(x: 600, y: 400)
    studio.overlay.setMode(.acting)
    #expect(studio.overlay.location == ScreenPoint(x: 600, y: 400))
    await studio.play(0.3)
    let pointer = try #require(studio.overlay.pointer)
    #expect(pointer.brightness(at: studio.time.now) == 1)
    studio.overlay.setMode(.userDriving)
    await studio.play(0.1)
    #expect(pointer.brightness(at: studio.time.now) == 0.3)
    let pill = try #require(studio.overlay.screens[1]?.plates.first)
    let before = pill.frame
    #expect(pill.kind == .driving && !before.contains(CGPoint(x: 600, y: 400)))
    studio.user.move(to: 700, 450)
    #expect(pill.frame.minX - before.minX == 100 && pill.frame.minY - before.minY == 50)
    studio.overlay.setMode(.hidden)
    await studio.play(0.5)
    #expect(studio.overlay.screens[1]?.plates.isEmpty == true)
    #expect(studio.overlay.screens[1]?.tileCount == 0 && studio.isResting)
  }

  @Test func clicksScrollsAndTypingComeAndGo() async throws {
    let studio = Studio()
    let screen = try #require(studio.overlay.screens[1])
    studio.overlay.place(at: ScreenPoint(x: 500, y: 400))
    studio.overlay.setMode(.acting)
    await studio.play(0.3)
    let area = CGRect(x: 440, y: 350, width: 160, height: 120)
    let resting = pixels(screen, in: area).inked
    studio.overlay.showClick(.right, count: 2)
    studio.overlay.showScroll(.down)
    await studio.play(0.1)
    #expect(pixels(screen, in: area).inked > resting + 100)
    await studio.play(1)
    #expect(pixels(screen, in: area).inked == resting && studio.isResting)
    studio.overlay.showTyping("Hello")
    studio.overlay.showTyping("Hello there")
    #expect(screen.plates.map(\.kind) == [.typing("Hello there")])
    studio.overlay.showTyping(nil)
    await studio.play(0.5)
    #expect(screen.plates.isEmpty)
  }

  // MARK: Review, caption, VoiceOver

  @Test func theReviewFramePulsesCalmly() async throws {
    let studio = Studio()
    let screen = try #require(studio.overlay.screens[1])
    studio.overlay.highlightReviewTarget(button)
    await studio.play(1)
    #expect(screen.top.count == 1 && !studio.isResting)
    #expect(screen.top[0].pace(at: studio.time.now) == .calm)
    #expect(pixels(screen, in: button.cgRect).inked == 0)
    studio.overlay.highlightReviewTarget(nil)
    await studio.play(0.4)
    #expect(screen.top.isEmpty && screen.tileCount == 0 && studio.isResting)
  }

  @Test func theReviewFrameStandsStillWithReduceMotion() async {
    let studio = Studio(Comfort(reduceMotion: true))
    studio.overlay.highlightReviewTarget(button)
    await studio.play(0.5)
    #expect(studio.isResting)
    #expect(studio.overlay.screens[1]?.tileCount ?? 0 > 0)
  }

  @Test func captionsAreReplacedAndRemoved() async throws {
    let studio = Studio()
    studio.overlay.showCaption("First", near: button)
    studio.overlay.showCaption("Pick a **folder**, then press Save.", near: button)
    let caption = try #require(studio.overlay.caption)
    #expect(!caption.plate.frame.intersects(button.cgRect) && caption.plate.size.width <= 322)
    await studio.play(0.6)
    #expect(studio.overlay.screens[1]?.plates.count == 1)
    studio.overlay.showCaption(nil, near: nil)
    await studio.play(0.6)
    #expect(studio.overlay.screens[1]?.plates.isEmpty == true && studio.isResting)
  }

  @Test func voiceOverHearsAboutEveryMark() throws {
    let studio = Studio()
    var removed: [AnnotationID] = []
    studio.overlay.onUserDismiss = { removed.append($0) }
    studio.overlay.add([
      ring("c", button), words("n", "Click here", at: 700, 500),
      words("b", "3", at: 300, 600, kind: .badge),
    ])
    let marks = studio.overlay.descriptions(on: 1)
    #expect(marks.map { $0.accessibilityLabel() } == ["Circle", "Note: Click here", "Step 3"])
    #expect(marks[0].accessibilityFrame().contains(CGPoint(x: 460, y: 982 - 320)))
    let remove = try #require(marks[2].accessibilityCustomActions()?.first)
    #expect(remove.handler?() == true && removed == ["b"])
  }
}
