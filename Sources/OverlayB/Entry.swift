import AppKit
import WingsuitCore

/// A mark and what stands for it on the canvas.
@MainActor
final class Entry {
  var annotation: Annotation
  var isColorChosen = false
  var begin = 0.0
  var end = 0.0
  var sprite: InkSprite?
  var plate: Plate?
  var object: ObjectSprite?
  var button: RemoveButton?

  init(_ annotation: Annotation) { self.annotation = annotation }

  var isWriting: Bool { [.note, .text, .pencil].contains(annotation.kind) }
  var bounds: CGRect { plate?.frame ?? sprite?.bounds ?? object?.bounds ?? .null }

  func ink(_ comfort: Comfort) -> Ink {
    Ink(annotation, isColorChosen: isColorChosen, comfort: comfort)
  }

  var badge: Plate.Kind {
    .badge(
      (annotation.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
      annotation.color.rgba, annotation.background?.rgba)
  }

  // MARK: The pointer

  func isTouched(at point: Vector) -> Bool {
    guard !bounds.isNull, bounds.grown(10).contains(point.point) else { return false }
    if object != nil {
      // An object fills about the middle of its square, not the corners.
      return (Vector(bounds.midX, bounds.midY) - point).length < bounds.width * 0.42
    }
    // What's inside a large frame belongs to the user's app. Only its line counts.
    guard let sprite, min(bounds.width, bounds.height) > 150 else { return true }
    return sprite.isOnLine(point)
  }

  func isNear(_ point: Vector) -> Bool { bounds.grown(26).contains(point.point) }

  /// The X belongs on the top left. On an oval, that's where its line passes the diagonal.
  func buttonFrame(on screen: CanvasScreen) -> CGRect {
    var corner = Vector(bounds.minX, bounds.minY)
    if annotation.kind == .circle, let trace = sprite?.trace {
      corner =
        trace.min {
          $0.x / bounds.width + $0.y / bounds.height < $1.x / bounds.width + $1.y / bounds.height
        } ?? corner
      corner -= Vector(6, 6)
    }
    let side = RemoveButton.side
    let origin = Layout.inside(
      CGRect(center: corner, radius: side / 2), screen.bounds)
    return CGRect(x: origin.minX.rounded(), y: origin.minY.rounded(), width: side, height: side)
  }

  // MARK: Room

  /// What words must keep clear of.
  func obstacles(on screen: CGSize) -> [CGRect] {
    if isWriting || annotation.kind == .badge || object != nil {
      return bounds.isNull ? [] : [bounds.grown(4)]
    }
    guard let sprite, annotation.kind != .stroke, annotation.kind != .shape else { return [] }
    let isSmall = bounds.width * bounds.height < screen.width * screen.height * 0.1
    if isSmall, annotation.kind != .arrow { return [bounds.grown(3)] }
    // Of a large frame or an arrow, only the line. Words may start at an arrow's tail.
    var boxes: [CGRect] = []
    let trace = sprite.trace
    for (index, point) in trace.enumerated() where index % 3 == 0 {
      if annotation.kind == .arrow, let tail = trace.first, (point - tail).length < 22 {
        continue
      }
      boxes.append(CGRect(center: point, radius: 9))
    }
    return boxes
  }

  var spokenName: String {
    let words = (annotation.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return switch annotation.kind {
    case .circle: "Circle"
    case .rect: "Frame"
    case .arrow: "Arrow"
    case .stroke: "Drawn line"
    case .shape: annotation.group.map { "Part of \($0)" } ?? "Shape"
    case .model: "3D object: \(annotation.id.rawValue)"
    case .picture: "Drawing: \(annotation.group ?? annotation.id.rawValue)"
    case .underline: "Underline"
    case .highlight: "Highlight"
    case .badge: "Step \(words)"
    case .text: "Label: \(words)"
    case .note: "Note: \(words)"
    case .pencil: "Handwriting: \(words)"
    }
  }
}

/// Finds room for words.
enum Layout {
  /// Moves a box inside another one.
  static func inside(_ box: CGRect, _ page: CGRect) -> CGRect {
    CGRect(
      x: max(page.minX, min(box.minX, page.maxX - box.width)),
      y: max(page.minY, min(box.minY, page.maxY - box.height)), width: box.width,
      height: box.height)
  }

  /// Looks around the wanted place in growing circles until nothing is in the way.
  static func free(_ box: CGRect, on page: CGRect, avoiding obstacles: [CGRect]) -> CGRect {
    let wanted = inside(box, page)
    var best = (box: wanted, covered: covered(wanted, obstacles))
    guard best.covered > 0 else { return wanted }
    let farthest = hypot(page.width, page.height)
    var radius = 6.0
    while radius < farthest {
      // Straight below and beside come first: they read as belonging together.
      for step in [4, 0, 8, 12, 5, 3, 11, 13, 2, 6, 10, 14, 1, 7, 9, 15] {
        let angle = Double(step) * .pi / 8
        let moved = inside(
          wanted.offsetBy(dx: cos(angle) * radius, dy: sin(angle) * radius), page)
        let area = covered(moved, obstacles)
        if area == 0 { return moved }
        if area < best.covered { best = (moved, area) }
      }
      radius += radius < 200 ? 6 : 24
    }
    return best.box
  }

  static func covered(_ box: CGRect, _ obstacles: [CGRect]) -> Double {
    obstacles.reduce(0) { sum, obstacle in
      let shared = box.intersection(obstacle)
      return shared.isNull ? sum : sum + Double(shared.width * shared.height)
    }
  }

  /// A caption goes below what it's about, else above, else to a side, else wherever there's room.
  static func caption(
    _ size: CGSize, about target: CGRect, on page: CGRect, avoiding obstacles: [CGRect]
  ) -> CGRect {
    let gap = 12.0
    let places = [
      CGPoint(x: target.midX - size.width / 2, y: target.maxY + gap),
      CGPoint(x: target.midX - size.width / 2, y: target.minY - gap - size.height),
      CGPoint(x: target.maxX + gap, y: target.midY - size.height / 2),
      CGPoint(x: target.minX - gap - size.width, y: target.midY - size.height / 2),
    ].map { inside(CGRect(origin: $0, size: size), page) }
    let taken = obstacles + [target.grown(gap - 1)]
    return places.first { covered($0, taken) == 0 } ?? free(places[0], on: page, avoiding: taken)
  }
}
