import AppKit
import QuartzCore
import WingsuitCore

/// A 3D object on the overlay. It's painted only while it turns. In between it's a still picture
/// that costs nothing.
@MainActor
final class SpatialLayer {
  let layer = CALayer()
  /// Where it's facing right now, also halfway through a turn.
  private(set) var around: Double
  private(set) var tilt: Double
  private(set) var pictures = 0
  private let painter: SpatialPainter?
  private let time: any OverlayTime
  private let side: CGFloat
  private let scale: CGFloat
  private var zoom = 1.0
  private var model: SpatialModel?
  private var work: Task<Void, Never>?

  static let turnDuration = 0.65
  /// Degrees a second. Slow enough to look at.
  static let spin = 36.0
  private static let mostPixels = 2400.0

  init(frame: CGRect, scale: CGFloat, time: any OverlayTime) {
    painter = SpatialPainter()
    self.time = time
    self.scale = scale
    side = frame.width
    (around, tilt) = (0, 0)
    MarkLayer.still {
      layer.frame = frame
      layer.contentsGravity = .resize
      layer.shadowColor = DesignTokens.Palette.shadow.opacity(1).cgColor
      layer.shadowOpacity = 0.3
      layer.shadowRadius = max(6, frame.width * 0.03)
      layer.shadowOffset = CGSize(width: 0, height: frame.width * 0.02)
    }
  }

  private var pixels: Int { Int(min(side * scale * zoom, Self.mostPixels).rounded(.up)) }

  /// `turn` is how far this change turns it. The rest of the angle is where it already was.
  func show(_ new: SpatialModel, turning turn: Double, animated: Bool) {
    let isNew = model == nil
    if new.parts != model?.parts { painter?.build(new.parts) }
    model = new
    if isNew { (around, tilt) = (new.around, new.tilt) }
    // The same view, counted so that it takes the way that was meant.
    let start = around + 360 * ((new.around - turn - around) / 360).rounded()
    run(from: (start, tilt), to: new, isTurning: animated && !isNew)
  }

  /// Sharp again after it was resized.
  func resize(to zoom: Double) {
    guard abs(zoom - self.zoom) > 0.001 else { return }
    self.zoom = zoom
    guard let model, !model.isSpinning else { return }
    run(from: (around, tilt), to: model, isTurning: false)
  }

  func stop() {
    work?.cancel()
    work = nil
  }

  private func run(from old: (around: Double, tilt: Double), to new: SpatialModel, isTurning: Bool)
  {
    let previous = work
    previous?.cancel()
    let start = time.now
    work = Task { [weak self, time] in
      await previous?.value
      let turns = old.around != new.around || old.tilt != new.tilt
      while isTurning, turns, !Task.isCancelled {
        let part = min(1, (time.now - start) / Self.turnDuration)
        let eased = part * part * (3 - 2 * part)
        await self?.paint(
          old.around + (new.around - old.around) * eased,
          old.tilt + (new.tilt - old.tilt) * eased)
        if part >= 1 { break }
        await time.sleep(until: time.now + 1 / 60)
      }
      guard !Task.isCancelled else { return }
      if !isTurning || !turns { await self?.paint(new.around, new.tilt) }
      guard new.isSpinning else { return }
      let begin = time.now
      while !Task.isCancelled, self != nil {
        await time.sleep(until: time.now + 1 / 30)
        guard !Task.isCancelled else { return }
        await self?.paint(new.around + (time.now - begin) * Self.spin, new.tilt)
      }
    }
  }

  private func paint(_ around: Double, _ tilt: Double) async {
    let picture = await painter?.picture(around: around, tilt: tilt, side: pixels)
    guard !Task.isCancelled, let picture else { return }
    (self.around, self.tilt) = (around, tilt)
    pictures += 1
    MarkLayer.still { layer.contents = picture.surface }
  }

  /// Waits for the picture of the last change. Spinning never ends.
  func waitUntilPainted() async {
    if model?.isSpinning != true { await work?.value }
  }

  /// Grows a little while it fades in.
  func enter(at start: Double) {
    let rest = layer.transform
    let grow = CASpringAnimation(keyPath: "transform")
    grow.fromValue = CATransform3DScale(rest, 0.72, 0.72, 1)
    grow.toValue = rest
    grow.stiffness = 240
    grow.damping = 22
    grow.beginTime = start
    grow.duration = grow.settlingDuration
    grow.fillMode = .backwards
    layer.add(grow, forKey: "enter")
  }
}
