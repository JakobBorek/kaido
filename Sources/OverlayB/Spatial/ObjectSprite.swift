import AppKit
import QuartzCore
import WingsuitCore

/// A 3D object on the canvas. The renderer decides when it needs a new picture, the painter makes it
/// on its own queue, and between two pictures the object only costs a layer.
@MainActor
final class ObjectSprite: Sprite {
  let layer = CALayer()
  /// The square it was made for. `bounds` is where it is now.
  private let frame: CGRect
  private let height: CGFloat
  private let scale: CGFloat
  private let comfort: Comfort
  private let painter = SpatialPainter()
  private(set) var model: SpatialModel

  /// The side that faces the viewer, in degrees.
  struct View: Equatable {
    var around: Double
    var tilt: Double
  }

  /// What the picture on screen shows.
  private(set) var shownView: View
  private var turn: (from: View, since: Double)?
  private var spinBegin: Double?
  private var isPainting = false
  private var needsPicture = true
  private(set) var pictures = 0

  private(set) var place = CGAffineTransform.identity
  private var shownPlace = CGAffineTransform.identity
  private var journey: Journey?
  private var begin: Double
  private var leaving: Double?
  private var strength = 0.0

  static let turnTime = 0.65
  /// Degrees a second, slow enough to look at.
  static let spin = 36.0
  private static let entrance = 0.35
  private static let mostPixels = 2400.0

  /// `height` is the display's, whose layers count from the bottom.
  init(
    _ model: SpatialModel, in frame: CGRect, height: CGFloat, scale: CGFloat, comfort: Comfort
  ) {
    self.frame = frame
    self.height = height
    self.scale = scale
    self.comfort = comfort
    self.model = model
    shownView = View(around: model.around, tilt: model.tilt)
    begin = 0
    painter?.build(model.parts)
    layer.actions = ["contents": NSNull(), "transform": NSNull(), "opacity": NSNull()]
    layer.bounds = CGRect(origin: .zero, size: frame.size)
    layer.position = CGPoint(x: frame.midX, y: height - frame.midY)
    layer.contentsGravity = .resize
    layer.opacity = 0
    layer.shadowOpacity = 0.3
    layer.shadowRadius = max(6, frame.width * 0.03)
    layer.shadowOffset = CGSize(width: 0, height: -frame.width * 0.02)
  }

  // MARK: Commands

  var bounds: CGRect { frame.applying(place) }

  func start(at time: Double) { begin = time }
  func leave(at now: Double) { leaving = leaving ?? now }

  func travel(to new: CGAffineTransform, at now: Double?) {
    journey = now.map { Journey(from: shownPlace, to: new, begin: $0) }
    place = new
    if now == nil { shownPlace = new }
    needsPicture = true
  }

  /// Turns, repaints or rebuilds it. A turn goes the way it was meant, also when it's more than half
  /// a circle or the object has been spinning since.
  func reshape(_ new: SpatialModel, at now: Double) -> SpatialModel {
    var new = new
    let meant = new.around - model.around
    if spinBegin != nil { new.around = shownView.around + meant }
    if new.parts != model.parts { painter?.build(new.parts) }
    // The angle on screen, counted so that the way to the new one is the one that was meant.
    let from =
      shownView.around
      + 360 * ((new.around - meant - shownView.around) / 360).rounded()
    let old = View(around: from, tilt: shownView.tilt)
    let isTurned = old != View(around: new.around, tilt: new.tilt)
    turn = isTurned && !comfort.reduceMotion ? (from: old, since: now) : nil
    spinBegin = nil
    model = new
    needsPicture = true
    return new
  }

  // MARK: Time

  private func view(at now: Double) -> View {
    if let turn {
      let t = min(1, max(0, (now - turn.since) / Self.turnTime))
      let share = t * t * (3 - 2 * t)
      return View(
        around: turn.from.around + (model.around - turn.from.around) * share,
        tilt: turn.from.tilt + (model.tilt - turn.from.tilt) * share)
    }
    let spun = spinBegin.map { (now - $0) * Self.spin } ?? 0
    return View(around: model.around + spun, tilt: model.tilt)
  }

  private var isSpinning: Bool { model.isSpinning && !comfort.reduceMotion }

  /// Nothing of it is on the tiles. It moves its own layer and asks for pictures.
  func changes(until now: Double) -> [CGRect] {
    if let journey {
      shownPlace = journey.place(at: now)
      if journey.isOver(at: now) { self.journey = nil }
    }
    let t = min(1, max(0, (now - begin) / Self.entrance))
    strength = 1 - pow(1 - t, 3)
    if let leaving { strength *= max(0, 1 - (now - leaving) / 0.18) }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.opacity = Float(strength)
    let grow = comfort.reduceMotion || leaving != nil ? 1 : 0.8 + 0.2 * strength
    layer.setAffineTransform(Self.layerTransform(shownPlace, of: frame).scaledBy(x: grow, y: grow))
    if strength <= 0, leaving != nil { layer.removeFromSuperlayer() }
    CATransaction.commit()

    if let turn, now >= turn.since + Self.turnTime {
      self.turn = nil
      needsPicture = true
    }
    if isSpinning, turn == nil, spinBegin == nil { spinBegin = now }
    if needsPicture || turn != nil || spinBegin != nil { paint(view(at: now)) }
    return []
  }

  /// The layer turns around its middle and counts y upwards, a drawing's place does neither.
  private static func layerTransform(_ place: CGAffineTransform, of frame: CGRect)
    -> CGAffineTransform
  {
    let middle = CGPoint(x: frame.midX, y: frame.midY)
    let moved = middle.applying(place)
    return CGAffineTransform(
      a: place.a, b: -place.b, c: -place.c, d: place.d, tx: moved.x - middle.x,
      ty: middle.y - moved.y)
  }

  /// One picture at a time. While one is being made, the object keeps the last.
  private func paint(_ view: View) {
    guard !isPainting, let painter else { return }
    isPainting = true
    needsPicture = false
    let zoom = max(0.1, hypot(place.a, place.b))
    let pixels = Int(min(frame.width * scale * zoom, Self.mostPixels).rounded(.up))
    Task { [weak self] in
      let picture = await painter.picture(around: view.around, tilt: view.tilt, side: pixels)
      guard let self else { return }
      self.isPainting = false
      guard let picture else { return }
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      self.layer.contents = picture.surface
      CATransaction.commit()
      self.shownView = view
      self.pictures += 1
    }
  }

  func pace(at now: Double) -> Pace? {
    if now < begin + Self.entrance || leaving != nil || journey != nil || turn != nil {
      return .full
    }
    return needsPicture || isPainting || spinBegin != nil ? .calm : nil
  }

  func isOver(at now: Double) -> Bool { leaving != nil && strength <= 0 }
  func draw(in context: CGContext, clip: CGRect) -> Bool { false }
}
