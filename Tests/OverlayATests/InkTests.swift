import CoreGraphics
import Foundation
import Testing
import WingsuitCore

@testable import OverlayA

private typealias Ink = DesignTokens.Ink

private func strokes(_ kind: AnnotationKind, _ geometry: LocalGeometry, _ id: String = "x")
  -> [PenStroke]
{ Sketch.strokes(for: kind, geometry: geometry, id: AnnotationID(rawValue: id)) }

private let samples: [(AnnotationKind, LocalGeometry)] = [
  (.circle, .rect(CGRect(x: 100, y: 100, width: 200, height: 60))),
  (.circle, .rect(CGRect(x: 100, y: 100, width: 30, height: 30))),
  (.circle, .rect(CGRect(x: 20, y: 20, width: 1400, height: 900))),
  (.rect, .rect(CGRect(x: 100, y: 100, width: 300, height: 180))),
  (.arrow, .line(from: CGPoint(x: 50, y: 400), to: CGPoint(x: 400, y: 120))),
  (.arrow, .line(from: CGPoint(x: 50, y: 50), to: CGPoint(x: 62, y: 50))),
  (.underline, .rect(CGRect(x: 100, y: 100, width: 220, height: 20))),
  (.highlight, .rect(CGRect(x: 100, y: 100, width: 220, height: 20))),
  (
    .stroke,
    .path([CGPoint(x: 0, y: 0), CGPoint(x: 60, y: 90), CGPoint(x: 120, y: 10)])
  ),
]

@Suite struct InkTests {
  @Test(arguments: samples.indices)
  func theSameMarkIsAlwaysDrawnTheSameWay(_ index: Int) {
    let (kind, geometry) = samples[index]
    let (first, second) = (strokes(kind, geometry), strokes(kind, geometry))
    #expect(first.map(\.points) == second.map(\.points))
    #expect(first.map(\.widths) == second.map(\.widths))
    let other = strokes(kind, geometry, "y")
    #expect(first.map(\.points) != other.map(\.points))
  }

  @Test(arguments: samples.indices)
  func thePenMovesAt900PointsPerSecond(_ index: Int) {
    let (kind, geometry) = samples[index]
    for stroke in strokes(kind, geometry) {
      let length = Double(PenStroke.length(of: stroke.points))
      let expected = length / Ink.drawingSpeed
      #expect(abs(stroke.duration - expected) < expected * 0.02 + 0.001)
      #expect(zip(stroke.times, stroke.times.dropFirst()).allSatisfy { $0 < $1 })
    }
  }

  @Test(arguments: samples.indices)
  func inkStaysBetweenItsWidths(_ index: Int) {
    let (kind, geometry) = samples[index]
    guard kind != .highlight else { return }
    for stroke in strokes(kind, geometry) {
      let widths = stroke.widths.map(Double.init)
      #expect(widths.allSatisfy { $0 >= Ink.minimumWidth && $0 <= Ink.maximumWidth })
      // Heavier where the pen starts and stops than on its way.
      let middle = widths[widths.count / 2]
      if PenStroke.length(of: stroke.points) > 120 {
        #expect((widths.first ?? 0) > middle)
        #expect((widths.last ?? 0) > middle)
      }
    }
  }

  /// Round shapes meet where they began, without a corner there.
  @Test func roundShapesCloseSmoothly() throws {
    let points = [(100.0, 0.0), (200, 100), (100, 200), (0, 100)].map { CGPoint(x: $0.0, y: $0.1) }
    for given in [points, points + [points[0]]] {
      let loop = PenStroke.loop(through: given)
      let (first, last) = (try #require(loop.first), try #require(loop.last))
      #expect(first.distance(to: points[0]) < 0.01 && last.distance(to: points[0]) < 0.01)
      let (out, back) = ((loop[1] - first).unit, (last - loop[loop.count - 2]).unit)
      #expect(out.dx * back.dx + out.dy * back.dy > 0.99)
      for knot in points { #expect(loop.contains { $0.distance(to: knot) < 0.01 }) }
    }
  }

  @Test func circlesOvershootWithoutClosing() throws {
    for index in 0..<200 {
      let rect = CGRect(x: 300, y: 300, width: 160, height: 160)
      let stroke = try #require(strokes(.circle, .rect(rect), "c\(index)").first)
      let center = CGPoint(x: rect.midX, y: rect.midY)
      var turned = 0.0
      for (a, b) in zip(stroke.points, stroke.points.dropFirst()) {
        let (u, v) = (a - center, b - center)
        turned += Double(atan2(u.dx * v.dy - u.dy * v.dx, u.dx * v.dx + u.dy * v.dy))
      }
      let overshoot = abs(turned) * 180 / .pi - 360
      #expect(overshoot >= 8 && overshoot <= 20, "\(overshoot)°")
      let gap =
        stroke.points.dropLast(20).prefix(40)
        .map { $0.distance(to: stroke.points[stroke.points.count - 1]) }.min() ?? 0
      #expect(gap > 2)
    }
  }

  @Test func circlesGoAroundTheirTarget() throws {
    for (width, height) in [(200, 60), (30, 30), (500, 24), (40, 400), (900, 600)] {
      let rect = CGRect(x: 300, y: 300, width: width, height: height)
      let stroke = try #require(strokes(.circle, .rect(rect), "\(width)").first)
      // A big circle may cut the corners. A button has to stay untouched.
      let drawn = stroke.outline(0...stroke.points.count - 1).boundingBoxOfPath
      let excess = max(drawn.width - rect.width, drawn.height - rect.height)
      #expect(excess < 55 + 0.45 * min(rect.width, rect.height), "\(width)×\(height)")
      let isBig = width > 400 && height > 300
      let kept = isBig ? rect.insetBy(dx: 150, dy: 100) : rect.insetBy(dx: 1, dy: 1)
      let deepest =
        stroke.points.map { point in
          min(point.x - kept.minX, kept.maxX - point.x, point.y - kept.minY, kept.maxY - point.y)
        }.max() ?? 0
      #expect(deepest <= 0, "\(width)×\(height)")
    }
  }

  @Test(arguments: [3, 4, 5, 8]) func aSmoothShapeThroughAFewPointsIsRound(_ count: Int) {
    let points = (0..<count).map { index in
      let angle = 2 * CGFloat.pi * CGFloat(index) / CGFloat(count)
      return CGPoint(x: 200 + 80 * cos(angle), y: 200 + 80 * sin(angle))
    }
    let line = PenStroke.loop(through: points)
    #expect(line.first == line.last)
    for point in line {
      let radius = point.distance(to: CGPoint(x: 200, y: 200))
      #expect(abs(radius - 80) < (count == 3 ? 2 : 0.4), "\(radius)")
    }
    // The first point again at the end changes nothing.
    #expect(PenStroke.loop(through: points + [points[0]]) == line)
  }

  @Test func arrowsHaveATwoStrokeHeadAtTheTip() {
    let tip = CGPoint(x: 400, y: 120)
    let parts = strokes(.arrow, .line(from: CGPoint(x: 50, y: 400), to: tip))
    #expect(parts.count == 3)
    for part in parts { #expect((part.points.last?.distance(to: tip) ?? 99) < 0.5) }
    let ends = parts.dropFirst().compactMap(\.points.first)
    #expect(ends.count == 2 && ends[0].distance(to: ends[1]) > 8)
  }

  @Test func framesBowAndCross() {
    let parts = strokes(.rect, .rect(CGRect(x: 100, y: 100, width: 300, height: 180)))
    #expect(parts.count == 2)
    #expect(parts[0].points[0].distance(to: parts[1].points[0]) > 3)
  }

  @Test func oddGeometryNeverBreaks() {
    let nothing = CGRect(x: 50, y: 50, width: 0, height: 0)
    for kind in [AnnotationKind.circle, .rect, .underline, .highlight] {
      for stroke in strokes(kind, .rect(nothing)) {
        #expect(stroke.points.allSatisfy { $0.x.isFinite && $0.y.isFinite })
        #expect(stroke.duration.isFinite)
      }
    }
    let point = CGPoint(x: 5, y: 5)
    #expect(strokes(.arrow, .line(from: point, to: point)).isEmpty)
    let dot = strokes(.stroke, .path([point, point, point]))
    #expect(dot.allSatisfy { $0.points.count >= 2 })
    #expect(strokes(.stroke, .path([])).count == 1)
  }

  @Test func piecesCoverTheStrokeInOrder() {
    let art = MarkArt(strokes: strokes(.rect, samples[3].1))
    #expect(art.pieces.count > 2)
    for (a, b) in zip(art.pieces, art.pieces.dropFirst()) { #expect(a.begin < b.begin) }
    for piece in art.pieces {
      #expect(piece.fraction(at: piece.begin - 0.01) == 0)
      #expect(piece.fraction(at: piece.begin + piece.duration + 0.01) == 1)
      let half = piece.fraction(at: piece.begin + piece.duration / 2)
      #expect(half > 0.2 && half < 0.8)
      #expect(piece.stops.first?.time == 0)
      #expect(abs((piece.stops.last?.time ?? 0) - 1) < 1e-9)
    }
    let last = art.pieces.map { $0.begin + $0.duration }.max() ?? 0
    #expect(abs(last - art.duration) < 0.001)
  }

  @Test func tallHighlightsGetOneStrokePerLine() {
    let tall = strokes(.highlight, .rect(CGRect(x: 0, y: 0, width: 300, height: 100)))
    #expect(tall.count == 3)
    #expect(tall[0].points[0].x < 150 && tall[1].points[0].x > 150)
  }

  @Test func everyColourCanBeReadOnBlackAndWhite() {
    let (white, black) = (DesignTokens.Palette.inkWhite, RGBAColor(hex: 0))
    let words = ["red", "yellow", "white", "blue", "green", "orange", "purple", "black", "gray"]
    for color in words.compactMap({ AnnotationColor(parsing: $0) }) {
      for isDark in [false, true] {
        let style = InkStyle(
          kind: .text, color: color, background: nil, options: .init(), isDark: isDark)
        for page in [white, black] {
          let best = max(style.ink.contrast(with: page), style.halo.contrast(with: page))
          let edge = style.ink.contrast(with: style.halo)
          // Either the ink itself stands out, or its edge does and the ink stands out from the edge.
          #expect(style.ink.contrast(with: page) >= 3 || (best >= 3 && edge >= 3))
        }
      }
    }
  }

  /// The user found handwriting on top of printed text hard to read.
  @Test func aNoteBringsASheetItCanBeReadOn() throws {
    let words = ["red", "yellow", "white", "blue", "green", "orange", "purple", "black", "gray"]
    for color in words.compactMap({ AnnotationColor(parsing: $0) }) {
      for isDark in [false, true] {
        let style = InkStyle(
          kind: .note, color: color, background: nil, options: .init(), isDark: isDark)
        let paper = try #require(style.paper)
        #expect(style.ink == color.rgba && style.ink.contrast(with: paper) >= 3)
        #expect(style.veil == 0 && paper.alpha > 0.9)
      }
    }
    let label = InkStyle(
      kind: .text, color: .markerRed, background: nil, options: .init(), isDark: false)
    #expect(label.paper == nil, "a word inside a drawing needs no sheet")
  }

  @Test func inkOnPaperOfItsOwnColourChanges() {
    let style = InkStyle(
      kind: .note, color: .markerRed, background: .markerRed, options: .init(), isDark: false)
    #expect(style.ink.contrast(with: DesignTokens.Palette.markerRed) >= 3)
  }
}

@Suite struct GlideTests {
  private let a = CGPoint(x: 100, y: 100)
  private let b = CGPoint(x: 900, y: 500)

  @Test(arguments: [0.09, 0.22, 0.45])
  func arrivesExactlyOnTimeWithoutOvershooting(_ duration: Double) {
    var glide = Glide(at: a)
    glide.turn(to: b, at: 10, over: duration)
    #expect(glide.position(at: 10) == a)
    #expect(glide.position(at: 10 + duration) == b)
    var last = a.distance(to: b)
    for step in 0...200 {
      let left = glide.position(at: 10 + duration * Double(step) / 200).distance(to: b)
      #expect(left <= last + 1e-6)
      last = left
    }
    #expect(glide.position(at: 10 + duration * 0.97).distance(to: b) < 8)
  }

  @Test func turningKeepsPlaceAndSpeed() {
    var glide = Glide(at: a)
    glide.turn(to: b, at: 0, over: 0.45)
    let moment = 0.12
    let before = glide.position(at: moment)
    let step = 1e-5
    let speedBefore = (before - glide.position(at: moment - step)).length / step
    glide.turn(to: CGPoint(x: 100, y: 800), at: moment, over: 0.45)
    #expect(glide.position(at: moment).distance(to: before) < 1e-6)
    let speedAfter = (glide.position(at: moment + step) - before).length / step
    #expect(abs(speedAfter - speedBefore) < speedBefore * 0.02)
    #expect(glide.position(at: moment + 0.45) == CGPoint(x: 100, y: 800))
    // The trail still finds the old way.
    #expect(glide.position(at: 0.05).distance(to: a) > 1)
  }

  @Test func randomTurnsNeverJump() {
    var hand = Hand("glide")
    var glide = Glide(at: a)
    var time = 0.0
    for _ in 0..<300 {
      let target = CGPoint(x: hand.value(in: -2000...2000), y: hand.value(in: -900...900))
      let before = glide.position(at: time)
      glide.turn(to: target, at: time, over: hand.value(in: 0.05...0.5))
      #expect(glide.position(at: time).distance(to: before) < 1e-6)
      time += hand.value(in: 0...0.4)
    }
    #expect(glide.legs.count <= 4)
  }

  @MainActor @Test func theCometReachesSixFramesBack() {
    var glide = Glide(at: a)
    glide.turn(to: b, at: 0, over: 0.22)
    #expect(CursorLayer.tail(of: glide, at: 0).length == 0)
    let lengths = stride(from: 0.01, through: 0.4, by: 0.01).map {
      CursorLayer.tail(of: glide, at: $0).length
    }
    #expect((lengths.max() ?? 0) > 200 && lengths.allSatisfy { $0 <= 340.001 })
    // It points back the way the cursor came, and is gone once the cursor has rested for a moment.
    let tail = CursorLayer.tail(of: glide, at: 0.08)
    #expect(tail.dx < 0 && tail.dy < 0)
    #expect(CursorLayer.tail(of: glide, at: 0.22 + CursorLayer.trailLag + 0.001).length < 0.001)
  }
}
