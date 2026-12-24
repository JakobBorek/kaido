import Foundation
import Testing

@testable import WingsuitCore

@Suite struct DrawingTests {
  private let rect = ScreenRect(x: 100, y: 100, width: 200, height: 100)

  private func isClose(_ a: ScreenPoint, _ x: Double, _ y: Double) -> Bool {
    abs(a.x - x) < 1e-6 && abs(a.y - y) < 1e-6
  }

  @Test func turnsAndGrowsAroundItsMiddle() {
    let middle = rect.center
    let turned = DrawingTransform(around: middle, degrees: 90)
    #expect(isClose(turned.apply(to: middle), 200, 150))
    // Clockwise on a screen where y grows downwards: the right edge goes to the bottom.
    #expect(isClose(turned.apply(to: ScreenPoint(x: 300, y: 150)), 200, 250))
    let grown = DrawingTransform(around: middle, scale: 2, dx: 10, dy: -5).bounds(of: rect)
    #expect(grown == ScreenRect(x: 10, y: 45, width: 400, height: 200))
  }

  @Test func changesAddUpAndCanBeUndone() {
    let first = DrawingTransform(around: rect.center, scale: 1.5, degrees: 30, dx: 40)
    let second = DrawingTransform(around: ScreenPoint(x: 7, y: 9), scale: 0.4, degrees: -80, dy: 3)
    let point = ScreenPoint(x: 123, y: 45)
    let step = second.apply(to: first.apply(to: point))
    #expect(isClose(first.then(second).apply(to: point), step.x, step.y))
    #expect(isClose(first.inverse.apply(to: first.apply(to: point)), 123, 45))
  }

  @Test func understandsEdits() throws {
    let text = #"{"names":["house"],"move":[40,0],"scale":1.5,"rotate":-10,"fill":"blue"}"#
    guard
      case .editDrawing(let edit) = try ToolCodec.decode(
        toolset: nil, name: "edit_drawing", inputText: text)
    else {
      Issue.record("another action")
      return
    }
    #expect(edit.names == ["house"] && edit.moveX == 40 && edit.scale == 1.5)
    #expect(edit.degrees == -10 && edit.fill == "blue")
    let again = try ToolCodec.decode(
      toolset: nil, name: "edit_drawing", input: ToolCodec.encodeInput(.editDrawing(edit)))
    #expect(again == .editDrawing(edit))
  }

  @Test(arguments: [
    "{}", #"{"names":["a"]}"#, #"{"scale":0}"#, #"{"scale":900}"#, #"{"color":"loud"}"#,
    #"{"move":[1]}"#, #"{"names":"house","scale":2}"#,
  ])
  func refusesEditsThatMeanNothing(_ text: String) {
    #expect(throws: ToolInputError.self) {
      try ToolCodec.decode(toolset: nil, name: "edit_drawing", inputText: text)
    }
  }

  @Test func shapesNeedThreePointsAndKeepTheirGroup() throws {
    var shape = AnnotationShape(
      kind: .shape, points: [ImagePoint(x: 0, y: 0), ImagePoint(x: 10, y: 0)])
    #expect(shape.problem != nil)
    shape.points?.append(ImagePoint(x: 5, y: 8))
    shape.group = "house"
    shape.isSmooth = true
    let request = AnnotateRequest(shapes: [shape])
    let again = try ToolCodec.decode(
      toolset: nil, name: "annotate", input: ToolCodec.encodeInput(.annotate(request)))
    #expect(again == .annotate(request))
  }

  @Test(arguments: [
    #"{"name":"car"}"#, #"{"name":"car","parts":[]}"#,
    #"{"name":"car","parts":[{"form":"blob","at":[0,0,0],"size":[1,1,1],"color":"red"}]}"#,
    #"{"name":"car","parts":[{"form":"box","at":[0,0],"size":[1,1,1],"color":"red"}]}"#,
    #"{"name":"car","parts":[{"form":"box","at":[0,0,0],"size":[1,0,1],"color":"red"}]}"#,
    #"{"name":"car","parts":[{"form":"box","at":[0,0,0],"size":[1,1,1],"color":"loud"}]}"#,
    #"{"name":"car","parts":[{"form":"outline","at":[0,0,0],"size":[1,1,1],"color":"red"}]}"#,
  ])
  func refusesObjectsThatCannotBeBuilt(_ text: String) {
    #expect(throws: ToolInputError.self) {
      try ToolCodec.decode(toolset: nil, name: "show_3d", inputText: text)
    }
  }

  @Test func objectsHaveTheirOwnTool() {
    #expect(throws: ToolInputError.self) {
      try ToolCodec.decode(
        toolset: nil, name: "annotate", inputText: #"{"shapes":[{"kind":"model"}]}"#)
    }
    #expect(RGBAColor(hex: 0x12AB0F).hexString == "#12AB0F")
  }
}
