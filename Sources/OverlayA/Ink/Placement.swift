import CoreGraphics
import WingsuitCore

/// Finds a place for text: on the display, and not on top of what it's about.
enum Placement {
  /// The origin closest to `wanted` where a block of `size` lies inside `bounds` and off `obstacles`.
  static func origin(
    for size: CGSize, near wanted: CGPoint, in bounds: CGRect, avoiding obstacles: [CGRect]
  ) -> CGPoint {
    let first = clamp(wanted, size: size, to: bounds)
    guard covered(first, size, by: obstacles) > 0 else { return first }
    // The best place always touches the edge of something: try every combination of edges.
    var columns = [first.x]
    var rows = [first.y]
    for obstacle in obstacles {
      columns += [obstacle.minX - size.width, obstacle.maxX]
      rows += [obstacle.minY - size.height, obstacle.maxY]
    }
    var best = (origin: first, cost: CGFloat.infinity)
    for x in columns {
      for y in rows {
        let origin = clamp(CGPoint(x: x, y: y), size: size, to: bounds)
        let cost = covered(origin, size, by: obstacles) * 50 + origin.distance(to: first)
        if cost < best.cost - 0.01 { best = (origin, cost) }
      }
    }
    return best.origin
  }

  /// Straight down until nothing is in the way. The bounds hold some air, so they may touch a little.
  static func below(
    _ taken: [CGRect], from wanted: CGPoint, size: CGSize, in area: CGRect
  ) -> CGPoint {
    var place = CGRect(origin: clamp(wanted, size: size, to: area), size: size)
    for _ in 0..<40 {
      let core = place.insetBy(dx: 4, dy: 5)
      guard let other = taken.first(where: { $0.insetBy(dx: 4, dy: 5).intersects(core) }) else {
        return place.origin
      }
      place.origin.y = other.maxY - 9
    }
    return place.origin
  }

  static func clamp(_ origin: CGPoint, size: CGSize, to bounds: CGRect) -> CGPoint {
    CGPoint(
      x: max(bounds.minX, min(origin.x, bounds.maxX - size.width)),
      y: max(bounds.minY, min(origin.y, bounds.maxY - size.height)))
  }

  /// Where a caption about `target` goes: below it, else above, else beside it.
  static func caption(
    size: CGSize, about target: CGRect, in bounds: CGRect, avoiding obstacles: [CGRect]
  ) -> CGPoint {
    let gap: CGFloat = 12
    let kept = target.insetBy(dx: -gap, dy: -gap)
    let centered = target.midX - size.width / 2
    let middle = target.midY - size.height / 2
    let options = [
      CGPoint(x: centered, y: kept.maxY), CGPoint(x: centered, y: kept.minY - size.height),
      CGPoint(x: kept.maxX, y: middle), CGPoint(x: kept.minX - size.width, y: middle),
    ]
    let all = obstacles + [kept.insetBy(dx: 0.5, dy: 0.5)]
    for option in options {
      let origin = clamp(option, size: size, to: bounds)
      if covered(origin, size, by: all) == 0 { return origin }
    }
    if kept.width < bounds.width * 0.8 || kept.height < bounds.height * 0.8 {
      return origin(for: size, near: options[0], in: bounds, avoiding: all)
    }
    // The target fills the screen. The lower edge covers the least.
    return clamp(CGPoint(x: centered, y: bounds.maxY - size.height), size: size, to: bounds)
  }

  static func covered(_ origin: CGPoint, _ size: CGSize, by obstacles: [CGRect]) -> CGFloat {
    let block = CGRect(origin: origin, size: size)
    return obstacles.reduce(0) { sum, obstacle in
      let shared = block.intersection(obstacle)
      return shared.isNull ? sum : sum + shared.width * shared.height
    }
  }

  /// What text must not cover: what a mark points at, not the whole area it spans.
  static func obstacles(
    for kind: AnnotationKind, geometry: LocalGeometry, on display: CGSize
  ) -> [CGRect] {
    switch geometry {
    case .rect(let rect):
      // Text inside a frame around half the screen is fine.
      let area = rect.width * rect.height
      guard area < display.width * display.height * 0.12 else { return [] }
      let room: CGFloat = kind == .circle ? 16 : 10
      return [rect.insetBy(dx: -room, dy: -room)]
    case .line(let from, let to):
      let steps = max(1, Int(from.distance(to: to) / 24))
      var blocks = [CGRect(x: to.x - 18, y: to.y - 18, width: 36, height: 36)]
      for step in 0...steps {
        let point = from.toward(to, CGFloat(step) / CGFloat(steps))
        // Text may sit at an arrow's tail.
        guard point.distance(to: from) > 20 else { continue }
        blocks.append(CGRect(x: point.x - 9, y: point.y - 9, width: 18, height: 18))
      }
      return blocks
    case .path, .anchor: return []
    }
  }
}
