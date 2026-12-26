import Testing
import WingsuitCore
import WingsuitMocks

@testable import InstantLayer

@Suite struct SketchTests {
  private func sketch(_ text: String) -> Sketch? {
    let commands = InstantCommands(
      catalog: MockAppCatalog(["Safari"]), actuator: MockActuator(), clearDrawings: {})
    guard let parse = commands.parse(text), parse.remainder == nil,
      case .sketch(let sketches) = parse.command
    else { return nil }
    return sketches.count == 1 ? sketches[0] : nil
  }

  @Test(arguments: [
    ("draw a circle on the screen", Sketch(.circle)),
    ("Draw a circle on the screen.", Sketch(.circle)),
    ("Kaido, draw me a big red heart please", Sketch(.heart, color: "red", size: 1.6)),
    (
      "draw a small blue square in the top right corner",
      Sketch(.square, color: "blue", x: 1, y: 0, size: 0.45)
    ),
    ("draw an arrow pointing up", Sketch(.arrow, angle: -90)),
    ("draw a green arrow to the left", Sketch(.arrow, color: "green", angle: 180)),
    ("draw a star at the bottom", Sketch(.star, y: 1)), ("draw a smiley face", Sketch(.smiley)),
    ("sketch a check mark in the middle of the screen", Sketch(.check)),
    ("Zeichne einen roten Kreis auf den Bildschirm", Sketch(.circle, color: "red")),
    ("Mal mir ein großes Herz", Sketch(.heart, size: 1.6)),
    ("zeichne einen Pfeil nach unten", Sketch(.arrow, angle: 90)),
  ])
  func shapesNeedNoThought(_ text: String, _ wanted: Sketch) {
    #expect(sketch(text) == wanted, "\(text): \(String(describing: sketch(text)))")
  }

  @Test(arguments: [
    "draw a circle around the Save button", "draw a house", "draw the solar system", "draw",
    "draw a circle and a square", "draw a cat in a box", "draw conclusions", "circle the button",
    "draw a red dragon on the screen", "zeichne mir ein Diagramm", "draw a line under the title",
  ])
  func therestIsForTheModel(_ text: String) { #expect(sketch(text) == nil) }

  @Test func severalStandSideBySide() {
    let commands = InstantCommands(
      catalog: MockAppCatalog(["Safari"]), actuator: MockActuator(), clearDrawings: {})
    guard case .sketch(let all) = commands.parse("draw a red circle and a blue square")?.command
    else {
      Issue.record("nothing was understood")
      return
    }
    #expect(all.map(\.shape) == [.circle, .square] && all.map(\.color) == ["red", "blue"])
    #expect(all[0].x < 0.2 && all[1].x > 0.8)
  }

  /// All of it is on the screen, whatever the shape and wherever it goes.
  @Test(arguments: Sketch.Shape.allCases)
  func nothingSticksOut(_ shape: Sketch.Shape) {
    let screen = ScreenRect(x: 100, y: 30, width: 1512, height: 900)
    for (x, y) in [(0.5, 0.5), (0, 0), (1, 1), (1, 0)] {
      for size in [0.25, 1, 2.2] {
        let marks = Sketch(shape, x: x, y: y, size: size).marks(
          in: screen, on: DisplayID(1), color: .markerRed, task: nil)
        #expect(!marks.isEmpty)
        for mark in marks {
          let box = mark.geometryBounds
          #expect(
            box.x >= screen.x - 1 && box.y >= screen.y - 1
              && box.x + box.width <= screen.x + screen.width + 1
              && box.y + box.height <= screen.y + screen.height + 1,
            "\(shape) \(x) \(y) \(size) \(box)")
        }
      }
    }
  }
}
