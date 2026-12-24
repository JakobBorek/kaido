import AppKit
import IOSurface
import Testing
import WingsuitCore

@testable import OverlayA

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

  @MainActor private func layer(_ model: SpatialModel) async -> SpatialLayer {
    let layer = SpatialLayer(
      frame: CGRect(x: 0, y: 0, width: 100, height: 100), scale: 2, time: SystemTime())
    layer.show(model, turning: 0, animated: false)
    if !model.isSpinning { await layer.waitUntilPainted() }
    return layer
  }

  @MainActor @Test func turnsSmoothlyThenRests() async throws {
    var model = SpatialModel(parts: [.init(.box, color: .markerRed)], around: 350, tilt: 0)
    let layer = await layer(model)
    #expect(layer.pictures == 1 && layer.around == 350)
    model.around += 90
    layer.show(model, turning: 90, animated: true)
    await layer.waitUntilPainted()
    #expect(layer.around == 440 && layer.pictures > 5)
    let count = layer.pictures
    try await Task.sleep(for: .milliseconds(150))
    #expect(layer.pictures == count, "a still object is a still picture")
    layer.resize(to: 2)
    await layer.waitUntilPainted()
    #expect((layer.layer.contents as? IOSurface)?.width == 400)
  }

  @MainActor @Test func spinsUntilItsStopped() async throws {
    let layer = await layer(
      SpatialModel(parts: [.init(.box, color: .markerRed)], isSpinning: true))
    // The first picture may have to wait for its shaders.
    for _ in 0..<200 where layer.around < 40 { try await Task.sleep(for: .milliseconds(50)) }
    #expect(layer.around >= 40)
    layer.stop()
    try await Task.sleep(for: .milliseconds(80))
    let count = layer.pictures
    try await Task.sleep(for: .milliseconds(150))
    #expect(layer.pictures == count)
  }

  @MainActor @Test func theOverlayKeepsTheSameObject() throws {
    let bench = Bench()
    var car = SpatialModel(parts: [.init(.box, name: "body", color: .markerRed)])
    var mark = Annotation(
      id: "car", kind: .model,
      geometry: .rect(ScreenRect(x: 300, y: 200, width: 300, height: 300)), displayID: 1)
    mark.model = car
    bench.overlay.add([mark])
    let shown = try #require(bench.mark("car")?.spatial)
    car.around += 45
    car.paint(["body"], .skySignal)
    bench.overlay.reshape(["car": car])
    bench.overlay.transform([
      "car": DrawingTransform(around: ScreenPoint(x: 450, y: 350), scale: 1.5, dx: 60)
    ])
    let after = try #require(bench.mark("car"))
    #expect(after.spatial === shown && after.annotation.model == car)
    #expect(after.visibleBounds == CGRect(x: 285, y: 125, width: 450, height: 450))
    #expect(after.isTouched(by: CGPoint(x: 510, y: 350)))
    #expect(!after.isTouched(by: CGPoint(x: 290, y: 130)))
    bench.overlay.remove(["car"])
    #expect(bench.overlay.annotations.isEmpty)
  }
}
