import AppKit
import QuartzCore
import WingsuitCore

/// The agent's cursor on one display: arrow, glow, comet trail, click ring and scroll hint.
@MainActor
final class CursorLayer {
  let root = CALayer()
  /// Moves as one piece. Its origin is the arrow's tip.
  private let carrier = CALayer()
  private let arrow = CALayer()
  private let comet = CALayer()
  private let pictures: (resting: CGImage?, acting: CGImage?)
  private var isActing = false
  /// Room for the glow around the arrow.
  private static let margin: CGFloat = 26
  private let scale: CGFloat
  private let refreshRate: Double

  /// From the tip to the middle of the arrow, where the trail and the ring come from.
  static let heart = CGVector(dx: 11, dy: 11)
  /// How far back each of the trail's frames looks.
  private static let frameLag = 1.0 / 70
  /// Without this, a 120 Hz display plays animations at 60.
  static let fullRate = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
  private static let longestTrail: CGFloat = 340
  private static let trailWidth: CGFloat = 13
  static var trailLag: Double { Double(DesignTokens.Cursor.trailFrames) * frameLag }

  init(scale: CGFloat, refreshRate: Double) {
    self.scale = scale
    self.refreshRate = max(60, min(refreshRate, 120))
    pictures = (
      Self.arrowPicture(scale: scale, isActing: false),
      Self.arrowPicture(scale: scale, isActing: true)
    )
    MarkLayer.still {
      root.opacity = 0
      comet.contents = Self.cometPicture(scale: scale)
      comet.contentsScale = scale
      comet.bounds = CGRect(x: 0, y: 0, width: Self.longestTrail, height: Self.trailWidth)
      comet.anchorPoint = CGPoint(x: 0, y: 0.5)
      comet.opacity = 0
      root.addSublayer(comet)
      root.addSublayer(carrier)
      carrier.addSublayer(arrow)
      let side = CGFloat(DesignTokens.Size.agentCursor) + 2 * Self.margin
      arrow.bounds = CGRect(x: 0, y: 0, width: side, height: side)
      // The tip is where the arrow is, and what it grows and shrinks around.
      arrow.anchorPoint = CGPoint(x: Self.margin / side, y: Self.margin / side)
      arrow.position = .zero
      arrow.contentsScale = scale
      arrow.contents = pictures.resting
    }
  }

  // MARK: Looks

  /// A swept arrow with soft corners. The tip is at the origin, y down.
  static let shape: CGPath = {
    let size = CGFloat(DesignTokens.Size.agentCursor)
    let corners = [
      CGPoint(x: 0, y: 0), CGPoint(x: 0.94, y: 0.37), CGPoint(x: 0.5, y: 0.5),
      CGPoint(x: 0.37, y: 0.94),
    ].map { CGPoint(x: $0.x * size, y: $0.y * size) }
    let radii: [CGFloat] = [2.2, 3, 2.4, 3]
    let path = CGMutablePath()
    path.move(to: corners[3].toward(corners[0], 0.5))
    for index in corners.indices {
      path.addArc(
        tangent1End: corners[index], tangent2End: corners[(index + 1) % corners.count],
        radius: radii[index])
    }
    path.closeSubpath()
    // Rounding cuts the corners off. Bring the arrow, with its white edge, back to full size.
    let box = path.boundingBoxOfPath
    let scale = (size - 2 * edgeWidth) / box.width
    var grow = CGAffineTransform(translationX: edgeWidth, y: edgeWidth).scaledBy(x: scale, y: scale)
      .translatedBy(x: -box.minX, y: -box.minY)
    return path.copy(using: &grow) ?? path
  }()

  private static let edgeWidth: CGFloat = 1.8

  /// The arrow with glow, edge and shade as one picture. As single layers, all of it had to be
  /// blended again for every frame of a glide.
  private static func arrowPicture(scale: CGFloat, isActing: Bool) -> CGImage? {
    let side = CGFloat(DesignTokens.Size.agentCursor) + 2 * margin
    let pixels = Int(side * scale)
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    context.scaleBy(x: scale, y: -scale)
    context.translateBy(x: margin, y: margin - side)
    let palette = DesignTokens.Palette.self
    let sky = palette.skySignal

    // Shadows count in pixels, and y goes up for them.
    context.saveGState()
    context.setShadow(
      offset: .zero, blur: (isActing ? 19 : 11) * scale,
      color: sky.opacity(isActing ? 0.95 : 0.6).cgColor)
    context.setFillColor(sky.cgColor)
    context.addPath(shape)
    context.fillPath()
    context.restoreGState()

    // A thin contact shadow keeps the white edge visible on white.
    context.saveGState()
    context.setShadow(
      offset: CGSize(width: 0, height: -scale), blur: 4 * scale,
      color: CGColor(gray: 0, alpha: 0.38))
    context.setLineJoin(.round)
    context.setLineWidth(edgeWidth * 2)
    context.setStrokeColor(palette.inkWhite.cgColor)
    context.setFillColor(palette.inkWhite.cgColor)
    context.addPath(shape)
    context.drawPath(using: .fillStroke)
    context.restoreGState()

    context.addPath(shape)
    context.clip()
    let colors = [
      RGBAColor(red: sky.red + 0.2, green: sky.green + 0.17, blue: 1).cgColor, sky.cgColor,
      RGBAColor(red: sky.red * 0.72, green: sky.green * 0.74, blue: 0.93).cgColor,
    ]
    if let shade = CGGradient(
      colorsSpace: space, colors: colors as CFArray, locations: [0, 0.45, 1])
    {
      let box = shape.boundingBoxOfPath
      context.drawLinearGradient(
        shade, start: box.origin,
        end: CGPoint(x: box.minX + box.width * 0.75, y: box.minY + box.height * 0.75),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    return context.makeImage()
  }

  /// Fades the cursor to `opacity` from wherever it is.
  func fade(to opacity: Float, duration: Double) {
    guard root.opacity != opacity else { return }
    let animation = CABasicAnimation(keyPath: "opacity")
    animation.fromValue = root.presentation()?.opacity ?? root.opacity
    animation.duration = duration
    animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
    MarkLayer.still { root.opacity = opacity }
    root.add(animation, forKey: "fade")
  }

  /// Brighter while it works.
  func setActing(_ acting: Bool) {
    guard acting != isActing else { return }
    isActing = acting
    CATransaction.begin()
    CATransaction.setAnimationDuration(0.25)
    arrow.contents = acting ? pictures.acting : pictures.resting
    CATransaction.commit()
  }

  // MARK: Movement

  func place(at point: CGPoint) {
    MarkLayer.still {
      carrier.removeAnimation(forKey: "glide")
      carrier.position = point
      comet.removeAnimation(forKey: "glide")
    }
  }

  /// Hands the whole glide to Core Animation: it stays smooth even when this process is busy.
  func follow(_ glide: Glide, from now: Double, offset: CGVector) {
    let steps = max(2, Int(((glide.end - now) * refreshRate).rounded(.up)))
    let times = (0...steps).map { now + (glide.end - now) * Double($0) / Double(steps) }
    let move = CAKeyframeAnimation(keyPath: "position")
    move.values = times.map { NSValue(point: glide.position(at: $0) + offset) }
    move.beginTime = now
    move.duration = glide.end - now
    move.preferredFrameRateRange = Self.fullRate
    MarkLayer.still { carrier.position = glide.target + offset }
    carrier.add(move, forKey: "glide")

    let whole = glide.end - now + Self.trailLag
    let frames = max(2, Int((whole * refreshRate).rounded(.up)))
    var (places, shapes): ([NSValue], [NSValue]) = ([], [])
    var angle: CGFloat = 0
    for frame in 0...frames {
      let time = now + whole * Double(frame) / Double(frames)
      let tail = Self.tail(of: glide, at: time)
      // Hardly any way left has no direction. It keeps the last one.
      if tail.length > 0.5 { angle = atan2(tail.dy, tail.dx) }
      let stretch = max(0.001, tail.length / Self.longestTrail)
      places.append(NSValue(point: glide.position(at: time) + offset + Self.heart))
      shapes.append(
        NSValue(
          caTransform3D: CATransform3DScale(
            CATransform3DMakeRotation(angle, 0, 0, 1), stretch, 1, 1)))
    }
    let (follow, turn) = (
      CAKeyframeAnimation(keyPath: "position"), CAKeyframeAnimation(keyPath: "transform")
    )
    follow.values = places
    turn.values = shapes
    let shine = CABasicAnimation(keyPath: "opacity")
    shine.fromValue = 1
    shine.toValue = 1
    let flight = CAAnimationGroup()
    flight.animations = [follow, turn, shine]
    flight.beginTime = now
    flight.duration = whole
    flight.preferredFrameRateRange = Self.fullRate
    comet.add(flight, forKey: "glide")
  }

  /// From the arrow back to where it was six frames ago. That far the comet reaches.
  static func tail(of glide: Glide, at time: Double) -> CGVector {
    let way = glide.position(at: time - trailLag) - glide.position(at: time)
    return way.length > longestTrail ? way.unit * longestTrail : way
  }

  /// A soft wedge, brightest at the arrow on its left end. It's a picture that only gets turned and
  /// stretched: as an outline that changes in every frame, it kept the window server busy.
  private static func cometPicture(scale: CGFloat) -> CGImage? {
    let (width, height) = (Int(longestTrail * scale), Int(trailWidth * scale))
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    let sky = DesignTokens.Palette.skySignal
    for x in 0..<width {
      let far = Double(x) / Double(width)
      let light = 0.64 * pow(1 - far, 1.5)
      let half = Double(height) / 2 * pow(1 - far, 0.8)
      for y in 0..<height {
        let away = abs(Double(y) + 0.5 - Double(height) / 2)
        let edge = min(1, max(0, (half - away) / Double(scale) + 0.5))
        let alpha = light * edge
        let start = (y * width + x) * 4
        for (offset, part) in [sky.red, sky.green, sky.blue, 1].enumerated() {
          pixels[start + offset] = UInt8((part * alpha * 255).rounded())
        }
      }
    }
    return pixels.withUnsafeMutableBytes { bytes in
      CGContext(
        data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
    }
  }

  // MARK: Actions

  func click(_ button: MouseButton, count: Int, start: Double, reduceMotion: Bool) {
    let presses = min(max(count, 1), 3)
    for press in 0..<presses {
      let begin = start + Double(press) * 0.11
      ring(diameter: 34, width: 2.5, begin: begin, reduceMotion: reduceMotion)
      if button != .left {
        // A second ring tells the other buttons apart.
        ring(diameter: 20, width: 2, begin: begin, reduceMotion: reduceMotion)
      }
    }
    guard !reduceMotion else { return }
    let press = CAKeyframeAnimation(keyPath: "transform.scale")
    press.values = [1, 0.84, 1]
    press.keyTimes = [0, 0.35, 1]
    press.timingFunctions = [
      CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut),
    ]
    press.duration = 0.19
    press.repeatCount = Float(presses)
    arrow.add(press, forKey: "press")
  }

  private func ring(diameter: CGFloat, width: CGFloat, begin: Double, reduceMotion: Bool) {
    typealias Token = DesignTokens.Cursor
    let box = CGRect(x: -diameter / 2, y: -diameter / 2, width: diameter, height: diameter)
    let circle = CGPath(ellipseIn: box, transform: nil)
    let ring = CALayer()
    // The white line below the blue one keeps the ring visible on blue.
    for (color, line) in [
      (DesignTokens.Palette.inkWhite.opacity(0.75), width + 1.6),
      (DesignTokens.Palette.skySignal, width),
    ] {
      let layer = CAShapeLayer()
      layer.path = circle
      layer.fillColor = nil
      layer.strokeColor = color.cgColor
      layer.lineWidth = line
      layer.contentsScale = scale * Token.rippleEndScale
      ring.addSublayer(layer)
    }
    let fade = CABasicAnimation(keyPath: "opacity")
    fade.fromValue = 1
    fade.toValue = 0
    fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
    let group = CAAnimationGroup()
    group.animations = [fade]
    if !reduceMotion {
      let grow = CABasicAnimation(keyPath: "transform.scale")
      grow.fromValue = Token.rippleStartScale
      grow.toValue = Token.rippleEndScale
      grow.timingFunction = CAMediaTimingFunction(name: .easeOut)
      group.animations?.append(grow)
    }
    group.beginTime = begin
    group.duration = Token.rippleDuration
    showOnce(ring, animation: group, at: carrier.position, below: true)
  }

  func scroll(_ direction: ScrollDirection, start: Double, reduceMotion: Bool) {
    root.sublayers?.filter { $0.name == "scroll" }.forEach { $0.removeFromSuperlayer() }
    let (unit, angle): (CGVector, CGFloat) =
      switch direction {
      case .down: (CGVector(dx: 0, dy: 1), 0)
      case .up: (CGVector(dx: 0, dy: -1), .pi)
      case .right: (CGVector(dx: 1, dy: 0), -.pi / 2)
      case .left: (CGVector(dx: -1, dy: 0), .pi / 2)
      }
    let center = carrier.position + CGVector(dx: 42, dy: 14)
    for index in 0..<3 {
      let chevron = CGMutablePath()
      chevron.addLines(between: [
        CGPoint(x: -7, y: -3), CGPoint(x: 0, y: 3.5), CGPoint(x: 7, y: -3),
      ])
      let layer = CALayer()
      layer.name = "scroll"
      layer.setAffineTransform(CGAffineTransform(rotationAngle: angle))
      for (color, width) in [
        (DesignTokens.Palette.inkWhite.opacity(0.9), 6.0), (DesignTokens.Palette.skySignal, 3.2),
      ] {
        let line = CAShapeLayer()
        line.path = chevron
        line.fillColor = nil
        line.strokeColor = color.cgColor
        line.lineWidth = width
        line.lineCap = .round
        line.lineJoin = .round
        line.contentsScale = scale
        layer.addSublayer(line)
      }
      let spot = center + unit * (CGFloat(index - 1) * 11)
      let blink = CAKeyframeAnimation(keyPath: "opacity")
      blink.values = [0, 1, 1, 0]
      blink.keyTimes = [0, 0.25, 0.55, 1]
      let group = CAAnimationGroup()
      group.animations = [blink]
      if !reduceMotion {
        let move = CABasicAnimation(keyPath: "position")
        move.fromValue = NSValue(point: spot + unit * -7)
        move.toValue = NSValue(point: spot + unit * 7)
        move.timingFunction = CAMediaTimingFunction(name: .easeOut)
        group.animations?.append(move)
      }
      group.beginTime = start + Double(index) * 0.06
      group.duration = 0.45
      showOnce(layer, animation: group, at: spot, below: false)
    }
  }

  /// Adds a layer that's visible only while its animation runs, and then goes.
  private func showOnce(
    _ layer: CALayer, animation: CAAnimationGroup, at point: CGPoint, below: Bool
  ) {
    MarkLayer.still {
      layer.position = point
      layer.opacity = 0
      if below { root.insertSublayer(layer, below: carrier) } else { root.addSublayer(layer) }
    }
    let ending = AnimationEnd { [weak layer] in layer?.removeFromSuperlayer() }
    animation.delegate = ending
    layer.add(animation, forKey: "once")
  }
}

/// Runs a closure when an animation is over. Core Animation keeps its delegate until then, and calls
/// it on the main thread.
@MainActor
final class AnimationEnd: NSObject, @preconcurrency CAAnimationDelegate {
  private let action: () -> Void
  init(_ action: @escaping () -> Void) { self.action = action }

  func animationDidStop(_ animation: CAAnimation, finished: Bool) { action() }
}
