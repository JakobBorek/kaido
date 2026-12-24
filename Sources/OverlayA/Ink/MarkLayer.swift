import AppKit
import QuartzCore
import WingsuitCore

/// One mark as layers: paper, halo and ink. The ink is there from the start and masks uncover it.
@MainActor
final class MarkLayer {
  let root = CALayer()
  private let paper = CAShapeLayer()
  /// A soft patch around the letters, in the halo's colour.
  private let veil = CALayer()
  private let halo = CALayer()
  private let ink = CALayer()
  private var veils: [CAShapeLayer] = []
  private var halos: [CAShapeLayer] = []
  private var inks: [CAShapeLayer] = []
  private let art: MarkArt
  private let scale: CGFloat
  private(set) var style: InkStyle
  private let isFlat: Bool

  init(art: MarkArt, style: InkStyle, scale: CGFloat) {
    self.art = art
    self.style = style
    self.scale = scale
    isFlat = art.paper == nil && art.pieces.allSatisfy { !$0.isRound }
    paper.path = art.paper
    paper.contentsScale = scale
    paper.shadowOpacity = 0
    for piece in art.pieces {
      let (under, over) = (CAShapeLayer(), CAShapeLayer())
      let patches = art.isWriting ? [CAShapeLayer(), CAShapeLayer()] : []
      for layer in patches + [under, over] {
        layer.path = piece.ink
        layer.contentsScale = scale
        layer.lineJoin = .round
      }
      veils += patches
      for patch in patches { veil.addSublayer(patch) }
      for picture in piece.pictures {
        let layer = CALayer()
        layer.contents = picture.image
        layer.frame = picture.frame
        layer.contentsScale = scale
        // The overlay counts y downwards, pictures are stored the other way up.
        layer.transform = CATransform3DMakeScale(1, -1, 1)
        over.addSublayer(layer)
      }
      halos.append(under)
      inks.append(over)
      halo.addSublayer(under)
      ink.addSublayer(over)
    }
    for layer in [paper, veil, halo, ink] { root.addSublayer(layer) }
    Self.still { apply() }
  }

  /// Changes without the animations layers add by themselves.
  static func still(_ change: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    change()
    CATransaction.commit()
  }

  // MARK: Colour

  private func apply() {
    let edge = style.halo.cgColor
    for layer in halos {
      layer.fillColor = edge
      layer.strokeColor = edge
      layer.lineWidth = style.haloWidth * 2
      layer.isHidden = style.haloWidth == 0
    }
    // Two patches of different width look soft at the edge. A real blur would be worked out anew for
    // every letter that's written.
    let isLight = style.halo.luminance > 0.5
    for (index, layer) in veils.enumerated() {
      let isWide = index % 2 == 0
      let color = style.halo.opacity(isWide ? 0.4 : 1).cgColor
      layer.fillColor = color
      layer.strokeColor = color
      // A dark patch looks heavier than a light one of the same size.
      layer.lineWidth = isLight ? (isWide ? 13 : 8) : (isWide ? 8 : 4.5)
    }
    veil.opacity = style.veil
    veil.isHidden = style.veil == 0
    for layer in inks {
      layer.fillColor = style.ink.cgColor
      // Rounds the corners of a flat stroke a little.
      layer.strokeColor = layer.fillColor
      layer.lineWidth = isFlat ? 1.5 : 0
    }
    ink.opacity = style.opacity
    paper.fillColor = (style.paper ?? style.ink.opacity(0)).cgColor
    paper.shadowColor = DesignTokens.Palette.shadow.opacity(1).cgColor
    paper.shadowOffset = CGSize(width: 0, height: 2)
    paper.shadowRadius = 5
    paper.shadowPath = art.paper
    paper.shadowOpacity = style.paper == nil || !style.isLifted ? 0 : 0.22
  }

  func restyle(_ new: InkStyle, animated: Bool) {
    guard new != style else { return }
    let old = style
    style = new
    Self.still { apply() }
    guard animated else { return }
    func blend(_ layer: CALayer, _ key: String, from: Any) {
      let animation = CABasicAnimation(keyPath: key)
      animation.fromValue = layer.presentation()?.value(forKeyPath: key) ?? from
      animation.duration = 0.25
      animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      layer.add(animation, forKey: "restyle-\(key)")
    }
    for layer in inks {
      blend(layer, "fillColor", from: old.ink.cgColor)
      blend(layer, "strokeColor", from: old.ink.cgColor)
    }
    for layer in halos {
      blend(layer, "fillColor", from: old.halo.cgColor)
      blend(layer, "strokeColor", from: old.halo.cgColor)
    }
    blend(paper, "fillColor", from: (old.paper ?? old.ink.opacity(0)).cgColor)
    if style.isLifted { blend(paper, "shadowOpacity", from: old.paper == nil ? 0 : 0.22) }
  }

  static let stiffness: CGFloat = 260
  static let damping: CGFloat = 30

  /// Glides the finished drawing to its new place, size and angle.
  func move(to transform: CGAffineTransform, animated: Bool) {
    let old = root.presentation()?.transform ?? root.transform
    let new = CATransform3DMakeAffineTransform(transform)
    // Enlarged ink is drawn at its new size, or it would look blurred.
    let sharp = scale * max(1, hypot(transform.a, transform.b))
    Self.still {
      root.transform = new
      for layer in [paper] + veils + halos + inks { layer.contentsScale = sharp }
    }
    guard animated else { return }
    let glide = CASpringAnimation(keyPath: "transform")
    glide.fromValue = old
    glide.toValue = new
    glide.mass = 1
    glide.stiffness = Self.stiffness
    glide.damping = Self.damping
    glide.duration = glide.settlingDuration
    root.add(glide, forKey: "move")
  }

  /// Handed over whole, so it's smooth however busy this process is.
  func fly(_ way: [CGAffineTransform], seconds: Double, repeats: Bool) {
    guard let end = way.last else { return }
    Self.still { root.transform = CATransform3DMakeAffineTransform(end) }
    root.removeAnimation(forKey: "move")
    guard way.count > 1 else { return }
    let flight = CAKeyframeAnimation(keyPath: "transform")
    flight.values = way.map { NSValue(caTransform3D: CATransform3DMakeAffineTransform($0)) }
    flight.duration = seconds
    flight.calculationMode = .linear
    flight.repeatCount = repeats ? .infinity : 1
    flight.preferredFrameRateRange = CursorLayer.fullRate
    root.add(flight, forKey: "move")
  }

  // MARK: Drawing and erasing

  /// Draws the mark from `start` on. Core Animation does the rest without this process.
  func draw(from start: Double) {
    Self.still {
      for (index, piece) in art.pieces.enumerated() {
        for layer in layers(of: index) {
          let mask = self.mask(for: piece)
          let reveal = CAKeyframeAnimation(keyPath: "strokeEnd")
          reveal.values = piece.stops.map(\.fraction)
          reveal.keyTimes = piece.stops.map { NSNumber(value: $0.time) }
          reveal.beginTime = start + piece.begin
          reveal.duration = max(piece.duration, 0.001)
          reveal.fillMode = .backwards
          reveal.preferredFrameRateRange = CursorLayer.fullRate
          // Every mask costs the window server a picture of its own per frame. Only the piece the pen
          // is on needs one.
          reveal.delegate = AnimationEnd { [weak layer, weak mask] in
            if let layer, layer.mask === mask { Self.still { layer.mask = nil } }
          }
          mask.add(reveal, forKey: "reveal")
          layer.mask = mask
          hide(layer, until: start + piece.begin, from: start)
        }
      }
    }
    fadePaper(from: 0, to: 1, start: start, duration: 0.18)
  }

  /// Keeps a piece out of the picture until the pen gets there.
  private func hide(_ layer: CALayer, until time: Double, from start: Double) {
    guard time > start else { return }
    let wait = CABasicAnimation(keyPath: "opacity")
    wait.fromValue = 0
    wait.toValue = 0
    wait.beginTime = start
    wait.duration = time - start
    wait.fillMode = .backwards
    layer.add(wait, forKey: "wait")
  }

  /// Fades in at once, for Reduce Motion.
  func appear(at start: Double) { fade(from: 0, to: 1, start: start) }

  /// The pen has stopped: without masks, a still mark costs nothing.
  func settle() {
    Self.still {
      for layer in veils + halos + inks {
        layer.mask = nil
        layer.removeAnimation(forKey: "wait")
      }
    }
  }

  /// Plays the drawing backwards from however far it had come.
  func erase(drawnFor elapsed: Double, start: Double) {
    let length = DesignTokens.Ink.eraseDuration
    let steps = 14
    Self.still {
      for (index, piece) in art.pieces.enumerated() {
        let values = (0...steps).map { step in
          piece.fraction(at: elapsed * (1 - Double(step) / Double(steps)))
        }
        for layer in layers(of: index) {
          layer.removeAnimation(forKey: "wait")
          let mask = self.mask(for: piece)
          mask.strokeEnd = 0
          let hide = CAKeyframeAnimation(keyPath: "strokeEnd")
          hide.values = values
          hide.beginTime = start
          hide.duration = length
          hide.fillMode = .backwards
          hide.preferredFrameRateRange = CursorLayer.fullRate
          mask.add(hide, forKey: "reveal")
          layer.mask = mask
        }
      }
    }
    fadePaper(from: 1, to: 0, start: start + length * 0.5, duration: length * 0.5)
  }

  func disappear(at start: Double) { fade(from: 1, to: 0, start: start) }

  private func layers(of index: Int) -> [CAShapeLayer] {
    [halos[index], inks[index]] + (veils.isEmpty ? [] : [veils[2 * index], veils[2 * index + 1]])
  }

  private func mask(for piece: MarkArt.Piece) -> CAShapeLayer {
    let mask = CAShapeLayer()
    mask.path = piece.guide
    mask.lineWidth = piece.guideWidth
    mask.lineCap = piece.isRound ? .round : .butt
    mask.lineJoin = .round
    mask.fillColor = nil
    mask.strokeColor = CGColor(gray: 0, alpha: 1)
    mask.contentsScale = scale
    return mask
  }

  private func fadePaper(from: Float, to: Float, start: Double, duration: Double) {
    guard art.paper != nil else { return }
    animateOpacity(of: paper, from: from, to: to, start: start, duration: duration)
  }

  private func fade(from: Float, to: Float, start: Double) {
    animateOpacity(of: root, from: from, to: to, start: start, duration: 0.15)
  }

  private func animateOpacity(
    of layer: CALayer, from: Float, to: Float, start: Double, duration: Double
  ) {
    Self.still { layer.opacity = to }
    let animation = CABasicAnimation(keyPath: "opacity")
    animation.fromValue = from
    animation.toValue = to
    animation.beginTime = start
    animation.duration = duration
    animation.fillMode = .backwards
    animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
    layer.add(animation, forKey: "fade")
  }
}
