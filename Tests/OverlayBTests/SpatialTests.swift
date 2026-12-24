import AppKit
import IOSurface
import Testing
import WingsuitCore

@testable import OverlayB

@Suite struct SpatialTests {
  /// Colour and opacity of one pixel, counted from the top left.
  private struct Pixels {
    let bytes: [UInt8]
    let row: Int
    let side: Int

    init(_ picture: SpatialPainter.Picture) {
      let surface = picture.surface
      surface.lock(options: .readOnly, seed: nil)
      row = surface.bytesPerRow
      side = surface.width
      bytes = Array(
        UnsafeRawBufferPointer(start: surface.baseAddress, count: surface.allocationSize))
      surface.unlock(options: .readOnly, seed: nil)
    }

    func at(_ x: Double, _ y: Double) -> (red: Int, green: Int, blue: Int, alpha: Int) {
      let start = Int(y * Double(side - 1)) * row + Int(x * Double(side - 1)) * 4
      return (
        Int(bytes[start + 2]), Int(bytes[start + 1]), Int(bytes[start]), Int(bytes[start + 3])
      )
    }

    var touchesTheEdge: Bool {
      (0..<side).contains { index in
        [(0, index), (side - 1, index), (index, 0), (index, side - 1)].contains { x, y in
          bytes[y * row + x * 4 + 3] > 0
        }
      }
    }
  }

  @Test func paintsInTheRightColourOnNothing() async throws {
    let painter = try #require(SpatialPainter())
    painter.build([.init(.box, size: [2, 2, 2], color: .markerRed)])
    let pixels = Pixels(try #require(await painter.picture(around: 0, tilt: 0, side: 200)))
    let middle = pixels.at(0.5, 0.5)
    #expect(middle.alpha == 255 && middle.red > 2 * middle.blue && middle.red > 2 * middle.green)
    #expect(pixels.at(0.02, 0.02).alpha == 0)
  }

  /// Objects that appear together once came out green, whatever their colour.
  @Test func objectsShownTogetherKeepTheirColours() async throws {
    let counts = await withTaskGroup(of: Bool.self) { group in
      for _ in 0..<6 {
        group.addTask {
          guard let painter = SpatialPainter() else { return false }
          painter.build([.init(.box, color: .markerRed, finish: .shiny)])
          guard let picture = await painter.picture(around: 0, tilt: 0, side: 120) else {
            return false
          }
          let middle = Pixels(picture).at(0.5, 0.5)
          return middle.red > 2 * middle.green
        }
      }
      return await group.reduce(into: 0) { $0 += $1 ? 1 : 0 }
    }
    #expect(counts == 6)
  }

  /// Up is up, right is right, and a turn brings the front to the right.
  @Test func directionsAreAsPromised() async throws {
    let painter = try #require(SpatialPainter())
    let green = try #require(AnnotationColor(parsing: "#00FF00"))
    let blue = try #require(AnnotationColor(parsing: "#0000FF"))
    painter.build([
      .init(.sphere, at: [0, 2, 0], color: .markerRed),
      .init(.sphere, at: [2, 0, 0], color: green),
      .init(.sphere, at: [0, 0, 2], color: blue), .init(.sphere, at: [0, -2, 0], color: .inkWhite),
      .init(.sphere, at: [-2, 0, 0], color: .inkWhite),
      .init(.sphere, at: [0, 0, -2], color: .inkWhite),
    ])
    func strongest(_ pixel: (red: Int, green: Int, blue: Int, alpha: Int)) -> String {
      pixel.alpha < 200
        ? "nothing"
        : pixel.red > pixel.green + 40 && pixel.red > pixel.blue + 40
          ? "red" : pixel.green > pixel.blue + 40 ? "green" : pixel.blue > 90 ? "blue" : "other"
    }
    let front = Pixels(try #require(await painter.picture(around: 0, tilt: 0, side: 300)))
    #expect(strongest(front.at(0.5, 0.12)) == "red", "the first row is the top")
    #expect(strongest(front.at(0.88, 0.5)) == "green" && strongest(front.at(0.5, 0.5)) == "blue")
    let turned = Pixels(try #require(await painter.picture(around: 90, tilt: 0, side: 300)))
    #expect(strongest(turned.at(0.88, 0.5)) == "blue")
    let leaning = Pixels(try #require(await painter.picture(around: 0, tilt: 90, side: 300)))
    #expect(strongest(leaning.at(0.5, 0.5)) == "red")
  }

  @Test func staysInsideHoweverItsTurned() async throws {
    let painter = try #require(SpatialPainter())
    painter.build([
      .init(.box, at: [30, 0, 0], size: [40, 1, 3], color: .skySignal),
      .init(.cone, at: [5, 20, -4], size: [6, 30, 6], degrees: [20, 0, 40], color: .markerRed),
    ])
    for step in 0..<12 {
      let picture = await painter.picture(
        around: Double(step) * 31, tilt: Double(step) * 47, side: 160)
      #expect(!Pixels(try #require(picture)).touchesTheEdge, "step \(step)")
    }
  }

  @Test(arguments: SpatialModel.Form.allCases, SpatialModel.Finish.allCases)
  func everySolidShowsUp(form: SpatialModel.Form, finish: SpatialModel.Finish) async throws {
    let painter = try #require(SpatialPainter())
    painter.build([
      .init(
        form, size: [1, 2, 0.5], color: .markerRed, finish: finish,
        points: form == .outline ? [[0, 0], [1, 0], [1, 1]] : [])
    ])
    let pixels = Pixels(try #require(await painter.picture(around: 25, tilt: 35, side: 120)))
    let seen = stride(from: 3, to: pixels.bytes.count, by: 4).count { pixels.bytes[$0] > 20 }
    #expect(seen > 300, "\(form) \(finish) covers \(seen) pixels")
  }

  // MARK: On the canvas

  private static let square = ScreenRect(x: 300, y: 200, width: 300, height: 300)

  private func object(_ model: SpatialModel) -> Annotation {
    var mark = Annotation(id: "car", kind: .model, geometry: .rect(Self.square), displayID: 1)
    mark.model = model
    return mark
  }

  private static let box = SpatialModel(
    parts: [.init(.box, name: "body", color: .markerRed)], around: 350, tilt: 0)

  /// Lets frames pass until the painter, which works in real time, has caught up.
  @MainActor
  private func play(_ studio: Studio, until isDone: () -> Bool) async throws {
    for _ in 0..<400 where !isDone() {
      await studio.play(1.0 / 30, rate: 30)
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(isDone())
  }

  @MainActor @Test func turnsAndThenRests() async throws {
    let studio = Studio()
    studio.overlay.add([object(Self.box)])
    let sprite = try #require(studio.entry("car")?.object)
    try await play(studio) { studio.isResting && sprite.pictures > 0 }
    #expect(sprite.shownView == .init(around: 350, tilt: 0))
    var model = Self.box
    model.around += 90
    studio.overlay.reshape(["car": model])
    let before = sprite.pictures
    try await play(studio) { studio.isResting }
    #expect(sprite.shownView.around == 440 && sprite.pictures > before + 2)
    let count = sprite.pictures
    #expect(await studio.play(1) == 0 && sprite.pictures == count)
    #expect(studio.overlay.annotations.first?.model == model)
  }

  @MainActor @Test func spinsUntilItsStopped() async throws {
    let studio = Studio()
    var model = Self.box
    model.isSpinning = true
    studio.overlay.add([object(model)])
    let sprite = try #require(studio.entry("car")?.object)
    try await play(studio) { sprite.shownView.around > 380 }
    #expect(sprite.pace(at: studio.time.now) == .calm)
    // Stopping keeps the side that's in front right now.
    model.isSpinning = false
    let shown = sprite.shownView.around
    studio.overlay.reshape(["car": model])
    try await play(studio) { studio.isResting }
    #expect(abs(sprite.shownView.around - shown) < 1e-9)
    #expect(studio.overlay.annotations.first?.model?.around == shown)
  }

  @MainActor @Test func reduceMotionNeitherSpinsNorTurns() async throws {
    let studio = Studio(Comfort(reduceMotion: true))
    var model = Self.box
    model.isSpinning = true
    studio.overlay.add([object(model)])
    let sprite = try #require(studio.entry("car")?.object)
    try await play(studio) { studio.isResting && sprite.pictures == 1 }
    model.around += 90
    studio.overlay.reshape(["car": model])
    try await play(studio) { studio.isResting && sprite.pictures == 2 }
    #expect(sprite.shownView.around == 440)
  }

  @MainActor @Test func theOverlayKeepsTheSameObject() async throws {
    let studio = Studio()
    var car = Self.box
    studio.overlay.add([object(car)])
    let entry = try #require(studio.entry("car")), shown = try #require(entry.object)
    car.around += 45
    car.paint(["body"], .skySignal)
    studio.overlay.reshape(["car": car])
    studio.overlay.transform([
      "car": DrawingTransform(around: ScreenPoint(x: 450, y: 350), scale: 1.5, dx: 60)
    ])
    #expect(entry.object === shown && entry.annotation.model == car)
    #expect(entry.bounds == CGRect(x: 285, y: 125, width: 450, height: 450))
    #expect(entry.isTouched(at: Vector(510, 350)) && !entry.isTouched(at: Vector(290, 130)))
    try await play(studio) { studio.isResting && shown.pictures > 0 }
    // Sharp at its new size, and where it belongs: layers count from the bottom.
    #expect((shown.layer.contents as? IOSurface)?.width == 900)
    let frame = shown.layer.frame
    #expect(abs(frame.midX - 510) < 0.01 && abs(frame.midY - (982 - 350)) < 0.01)
    #expect(abs(frame.width - 450) < 0.01)
    studio.overlay.remove(["car"])
    #expect(studio.overlay.annotations.isEmpty)
    await studio.play(0.4)
    #expect(shown.layer.superlayer == nil && studio.isResting)
  }
}
