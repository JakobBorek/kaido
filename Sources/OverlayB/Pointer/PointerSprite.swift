import AppKit
import WingsuitCore

/// Draws the agent's cursor on one display.
@MainActor
final class PointerSprite: Sprite {
  private let pointer: AgentPointer
  private let origin: Vector
  private let comfort: Comfort
  private let picture: (image: CGImage, frame: CGRect)?
  private var now = 0.0
  private var covered: [CGRect] = []
  private var light = 0.0

  /// From the tip to the middle of the arrow.
  private static let heart = Vector(11, 11.5)
  private static let glow = 11.0

  init(_ pointer: AgentPointer, origin: Vector, scale: CGFloat, comfort: Comfort) {
    self.pointer = pointer
    self.origin = origin
    self.comfort = comfort
    picture = Self.makePicture(scale: scale)
  }

  func changes(until now: Double) -> [CGRect] {
    self.now = now
    light = pointer.brightness(at: now)
    pointer.remember(at: now)
    pointer.forgetOldActions(at: now)
    comet = light > 0 ? makeComet() : nil
    let new = light > 0 ? areas() : []
    defer { covered = new }
    // A resting cursor covers the same place as before and needs no new picture.
    if new == covered, !pointer.isBusy(at: now) { return [] }
    return covered + new
  }

  func pace(at now: Double) -> Pace? {
    pointer.isBusy(at: now) || light != pointer.brightness(at: now) ? .full : nil
  }
  func isOver(at now: Double) -> Bool { false }

  private var here: Vector { pointer.place(at: now) - origin }

  private func areas() -> [CGRect] {
    var areas = [CGRect(center: here + Self.heart, radius: 36)]
    let trail = pointer.past.map { $0.place - origin + Self.heart }
    for (a, b) in zip(trail, trail.dropFirst()) where (a - b).length > 0.5 {
      // Long steps are split, so a slanted trail doesn't count as a huge rectangle.
      let parts = max(1, Int((b - a).length / 60))
      for part in 0..<parts {
        let from = a + (b - a) * (Double(part) / Double(parts))
        let to = a + (b - a) * (Double(part + 1) / Double(parts))
        areas.append(CGRect(center: from, radius: 9).union(CGRect(center: to, radius: 9)))
      }
    }
    for click in pointer.clicks { areas.append(CGRect(center: click.place - origin, radius: 34)) }
    if let scroll = pointer.scroll {
      areas.append(CGRect(center: scroll.place - origin + Self.wheel, radius: 26))
    }
    return areas
  }

  // MARK: Drawing

  func draw(in context: CGContext, clip: CGRect) -> Bool {
    guard light > 0, covered.contains(where: { $0.intersects(clip) }) else { return false }
    // Faded, it has to be one picture, or the arrow's parts would shine through each other.
    let isFaded = light < 1
    if isFaded {
      context.setAlpha(light)
      context.beginTransparencyLayer(in: clip, auxiliaryInfo: nil)
    }
    if let comet, comet.shape.boundingBoxOfPath.intersects(clip) { drawTrail(comet, context) }
    for click in pointer.clicks { drawRing(click, context) }
    if let scroll = pointer.scroll { drawWheel(scroll, context) }
    if CGRect(center: here + Self.heart, radius: 36).intersects(clip) { drawArrow(context) }
    if isFaded { context.endTransparencyLayer() }
    return true
  }

  private func drawArrow(_ context: CGContext) {
    guard let picture else { return }
    let size = comfort.reduceMotion ? 1 : pointer.size(at: now)
    context.saveGState()
    context.translateBy(x: here.x, y: here.y)
    context.scaleBy(x: size, y: -size)
    // At its normal size every pixel fits exactly.
    context.interpolationQuality = size == 1 ? .none : .medium
    context.draw(picture.image, in: picture.frame)
    context.restoreGState()
  }

  private struct Comet {
    var shape: CGPath
    var head: CGPoint
    var tail: CGPoint
  }
  private var comet: Comet?

  private static let fade: CGGradient? = {
    let sky = DesignTokens.Palette.skySignal
    return CGGradient(
      colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
      colors: [0.62, 0.3, 0.08, 0].map { sky.opacity($0).cgColor } as CFArray,
      locations: [0, 0.35, 0.75, 1])
  }()

  /// One soft wedge along the way of the last six frames, fading towards its end.
  private func makeComet() -> Comet? {
    var spine = pointer.past.reversed().map { $0.place - origin + Self.heart }
    guard let head = spine.first, let end = spine.last, (head - end).length > 3 else { return nil }
    // Cut it to a length that still looks like a cursor and not like a beam.
    var length = 0.0
    for index in 1..<spine.count {
      let step = (spine[index] - spine[index - 1]).length
      if length + step > 300 {
        spine[index] =
          spine[index - 1] + (spine[index] - spine[index - 1]).direction * (300 - length)
        spine.removeSubrange((index + 1)...)
        length = 300
        break
      }
      length += step
    }
    guard let tail = spine.last, length > 3 else { return nil }
    var (left, right): ([CGPoint], [CGPoint]) = ([], [])
    var gone = 0.0
    for index in spine.indices {
      if index > 0 { gone += (spine[index] - spine[index - 1]).length }
      let (a, b) = (spine[max(index - 1, 0)], spine[min(index + 1, spine.count - 1)])
      let half = 7 * (1 - pow(gone / length, 1.6))
      left.append((spine[index] + (a - b).direction.across * half).point)
      right.append((spine[index] - (a - b).direction.across * half).point)
    }
    let shape = CGMutablePath()
    shape.addLines(between: left + right.reversed())
    shape.closeSubpath()
    return Comet(shape: shape, head: head.point, tail: tail.point)
  }

  private func drawTrail(_ comet: Comet, _ context: CGContext) {
    guard let fade = Self.fade else { return }
    context.saveGState()
    context.addPath(comet.shape)
    context.clip()
    context.drawLinearGradient(fade, start: comet.head, end: comet.tail, options: [])
    context.restoreGState()
  }

  private func drawRing(_ click: AgentPointer.Click, _ context: CGContext) {
    let t = (now - click.time) / AgentPointer.rippleTime
    guard t >= 0, t <= 1 else { return }
    typealias Token = DesignTokens.Cursor
    let grow =
      comfort.reduceMotion
      ? 1
      : Token.rippleStartScale + (Token.rippleEndScale - Token.rippleStartScale)
        * (1 - pow(1 - t, 3))
    let center = click.place - origin
    for radius in click.isLeft ? [16.0] : [16.0, 9.5] {
      for (color, width) in [
        (DesignTokens.Palette.inkWhite.opacity(0.7 * (1 - t)), 4.4),
        (DesignTokens.Palette.skySignal.opacity(1 - t * t), 2.6),
      ] {
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(width * (1 - 0.4 * t))
        context.strokeEllipse(in: CGRect(center: center, radius: radius * grow))
      }
    }
  }

  private static let wheel = Vector(44, 14)

  /// A little mouse wheel: a dot that runs through a capsule in the direction of the scroll.
  private func drawWheel(_ scroll: AgentPointer.Scroll, _ context: CGContext) {
    let t = (now - scroll.time) / AgentPointer.scrollTime
    guard t >= 0, t <= 1 else { return }
    let center = scroll.place - origin + Self.wheel
    let strength = min(1, t / 0.15, (1 - t) / 0.3)
    let isFlat = scroll.way.y == 0
    let size = isFlat ? CGSize(width: 32, height: 17) : CGSize(width: 17, height: 32)
    let box = CGRect(
      x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width,
      height: size.height)
    context.saveGState()
    context.setAlpha(strength)
    let capsule = CGPath(roundedRect: box, cornerWidth: 8.5, cornerHeight: 8.5, transform: nil)
    context.addPath(capsule)
    context.setFillColor(DesignTokens.Palette.skySignal.cgColor)
    context.setStrokeColor(DesignTokens.Palette.inkWhite.cgColor)
    context.setLineWidth(1.8)
    context.drawPath(using: .fillStroke)
    // Two runs, each starting at one end and fading at the other.
    let run = comfort.reduceMotion ? 0.5 : (t * 2).truncatingRemainder(dividingBy: 1)
    let dot = center + scroll.way * (-8 + 16 * run)
    context.setFillColor(
      DesignTokens.Palette.inkWhite.opacity(comfort.reduceMotion ? 1 : sin(.pi * run)).cgColor)
    context.fillEllipse(in: CGRect(center: dot, radius: 3))
    context.restoreGState()
  }

  // MARK: The arrow

  /// A wing seen from above: pointed at the tip, with a curved back edge. Tip at the origin, y down.
  static let shape: CGPath = {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: 1.1, y: 3))
    path.addQuadCurve(to: CGPoint(x: 3, y: 1.1), control: CGPoint(x: 0, y: 0))
    path.addLine(to: CGPoint(x: 24.2, y: 9.2))
    path.addQuadCurve(to: CGPoint(x: 24.2, y: 12.4), control: CGPoint(x: 27.4, y: 10.6))
    path.addQuadCurve(to: CGPoint(x: 12.4, y: 24.2), control: CGPoint(x: 13.6, y: 13.6))
    path.addQuadCurve(to: CGPoint(x: 9.2, y: 24.2), control: CGPoint(x: 10.6, y: 27.4))
    path.closeSubpath()
    return path
  }()

  private static func makePicture(scale: CGFloat) -> (CGImage, CGRect)? {
    let margin = glow * 2
    let side = DesignTokens.Size.agentCursor + 2 * margin
    let pixels = Int(side * scale)
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    context.scaleBy(x: scale, y: -scale)
    context.translateBy(x: margin, y: margin - side)
    let sky = DesignTokens.Palette.skySignal
    // Shadow sizes are in pixels, whatever the scale.
    context.saveGState()
    context.setShadow(offset: .zero, blur: glow * scale, color: sky.opacity(0.9).cgColor)
    context.addPath(shape)
    context.setFillColor(sky.cgColor)
    context.fillPath()
    // Twice, for a glow that also shows on white.
    context.addPath(shape)
    context.fillPath()
    context.restoreGState()
    context.saveGState()
    context.setShadow(
      offset: CGSize(width: 0, height: -1 * scale), blur: 3 * scale,
      color: RGBAColor(hex: 0, alpha: 0.45).cgColor)
    context.addPath(shape)
    context.setLineJoin(.round)
    context.setLineWidth(3.4)
    context.setStrokeColor(DesignTokens.Palette.inkWhite.cgColor)
    context.setFillColor(DesignTokens.Palette.inkWhite.cgColor)
    context.drawPath(using: .fillStroke)
    context.restoreGState()
    context.addPath(shape)
    context.clip()
    let colors = [
      RGBAColor(red: 0.47, green: 0.68, blue: 1).cgColor, sky.cgColor,
      RGBAColor(red: 0.14, green: 0.33, blue: 0.88).cgColor,
    ]
    if let shade = CGGradient(
      colorsSpace: space, colors: colors as CFArray, locations: [0, 0.5, 1])
    {
      context.drawLinearGradient(
        shade, start: .zero, end: CGPoint(x: 19, y: 19),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    // The picture is drawn with y up.
    return context.makeImage().map {
      ($0, CGRect(x: -margin, y: margin - side, width: side, height: side))
    }
  }
}

/// The amber frame around what a review is about, with a slow wave running outwards.
@MainActor
final class ReviewSprite: Sprite {
  private let frame: CGRect
  private let comfort: Comfort
  private let start: Double
  private var leaving: Double?
  private var now: Double
  private var strength = 0.0
  private var wave = 0.0

  private static let reach = 13.0
  private static let period = 1.5

  init(around target: CGRect, comfort: Comfort, start: Double) {
    let room = CGRect(
      center: Vector(target.midX, target.midY), radius: 0
    ).insetBy(dx: -max(target.width / 2, 8) - 6, dy: -max(target.height / 2, 8) - 6)
    frame = room
    self.comfort = comfort
    self.start = start
    now = start
  }

  func leave(at now: Double) { leaving = leaving ?? now }

  private var bounds: CGRect { frame.grown(Self.reach + 5) }

  func changes(until now: Double) -> [CGRect] {
    let before = (strength, wave)
    self.now = now
    strength = min(1, max(0, (now - start) / 0.18))
    if let leaving { strength *= max(0, 1 - (now - leaving) / 0.18) }
    let t = max(0, now - start) / Self.period
    wave = comfort.reduceMotion ? 0 : t - t.rounded(.down)
    guard before != (strength, wave) else { return [] }
    // The middle never changes. On a large target that saves nearly everything.
    let inner = frame.insetBy(dx: 6, dy: 6)
    let outer = bounds
    guard inner.width > 200, inner.height > 200 else { return [outer] }
    return [
      CGRect(x: outer.minX, y: outer.minY, width: outer.width, height: inner.minY - outer.minY),
      CGRect(x: outer.minX, y: inner.maxY, width: outer.width, height: outer.maxY - inner.maxY),
      CGRect(x: outer.minX, y: outer.minY, width: inner.minX - outer.minX, height: outer.height),
      CGRect(x: inner.maxX, y: outer.minY, width: outer.maxX - inner.maxX, height: outer.height),
    ]
  }

  func pace(at now: Double) -> Pace? {
    if strength < 1 || leaving != nil { return .full }
    return comfort.reduceMotion ? nil : .calm
  }

  func isOver(at now: Double) -> Bool { leaving != nil && strength <= 0 }

  func draw(in context: CGContext, clip: CGRect) -> Bool {
    guard strength > 0, bounds.intersects(clip) else { return false }
    let amber = DesignTokens.Palette.reviewAmber
    context.setAlpha(strength)
    // Arrives from a little outside, unless movement is unwanted.
    let near = comfort.reduceMotion ? 0 : 8 * pow(1 - min(1, (now - start) / 0.3), 3)
    func outline(_ grown: Double) -> CGPath {
      let box = frame.grown(grown)
      let radius = min(10 + grown, box.width / 2, box.height / 2)
      return CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }
    if !comfort.reduceMotion {
      let spread = 1 - pow(1 - wave, 2)
      context.addPath(outline(2 + (Self.reach - 3) * spread))
      context.setStrokeColor(amber.opacity(0.75 * (1 - wave)).cgColor)
      context.setLineWidth(5 - 3 * spread)
      context.strokePath()
    }
    let width = comfort.increaseContrast ? 5.0 : 3.6
    for (color, line) in [
      (
        Ink.dark.opacity(comfort.increaseContrast ? 1 : 0.35),
        width + (comfort.increaseContrast ? 2.4 : 1.4)
      ),
      (amber, width),
    ] {
      context.addPath(outline(near))
      context.setStrokeColor(color.cgColor)
      context.setLineWidth(line)
      context.strokePath()
    }
    return true
  }
}
