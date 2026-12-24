import CoreGraphics
import SwiftUI
import WingsuitCore

/// How a finished drawing gets from one place, size and angle to another.
///
/// Every change made of moving, turning and resizing is one turn around one fixed point, as with a
/// compass. Parts of an object share that point, so they stay together the whole way.
struct Journey {
  private let from: CGAffineTransform
  private let to: CGAffineTransform
  private let begin: Double
  private static let length = 0.45
  private static let spring = Spring(
    response: DesignTokens.Motion.springResponse, dampingRatio: 0.95)

  init(from: CGAffineTransform, to: CGAffineTransform, begin: Double) {
    self.from = from
    self.to = to
    self.begin = begin
  }

  func isOver(at now: Double) -> Bool { now >= begin + Self.length }

  func place(at now: Double) -> CGAffineTransform {
    if isOver(at: now) { return to }
    let t = max(0, now - begin)
    // The spring's last thousandth is spread over the way, so it ends exactly.
    let rest = 1 - Self.spring.value(target: 1.0, time: Self.length)
    let share = Self.spring.value(target: 1.0, time: t) + rest * pow(t / Self.length, 2)
    return from.concatenating(Self.part(share, of: from.inverted().concatenating(to)))
  }

  /// A share of one change: 0 is nothing, 1 all of it.
  static func part(_ share: Double, of step: CGAffineTransform) -> CGAffineTransform {
    let size = hypot(step.a, step.b)
    let isTurn = abs(step.a - step.d) < 1e-6 && abs(step.b + step.c) < 1e-6 && size > 1e-6
    // One minus the turn: zero when nothing turns or grows, and then there's no fixed point.
    let (p, q) = (1 - step.a, step.b)
    let distance = p * p + q * q
    guard isTurn, distance > 1e-7 else {
      func blend(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * share }
      return CGAffineTransform(
        a: blend(1, step.a), b: blend(0, step.b), c: blend(0, step.c), d: blend(1, step.d),
        tx: blend(0, step.tx), ty: blend(0, step.ty))
    }
    let center = CGPoint(
      x: (p * step.tx - q * step.ty) / distance, y: (q * step.tx + p * step.ty) / distance)
    return CGAffineTransform(translationX: center.x, y: center.y)
      .rotated(by: atan2(step.b, step.a) * share)
      .scaledBy(x: pow(size, share), y: pow(size, share))
      .translatedBy(x: -center.x, y: -center.y)
  }
}

extension DrawingTransform {
  /// The same change in the coordinates of a display that begins at `origin`.
  func local(to origin: Vector) -> CGAffineTransform {
    CGAffineTransform(
      a: a, b: b, c: c, d: d, tx: a * origin.x + c * origin.y + x - origin.x,
      ty: b * origin.x + d * origin.y + y - origin.y)
  }

  /// The same change after everything has moved by this much.
  func carried(dx: Double, dy: Double) -> DrawingTransform {
    var (back, forth) = (DrawingTransform(), DrawingTransform())
    (back.x, back.y, forth.x, forth.y) = (-dx, -dy, dx, dy)
    return back.then(self).then(forth)
  }
}
