import AppKit
import SwiftUI
import WingsuitCore

/// How the drop looks and moves in one phase.
struct OrbLook: Equatable, Sendable {
  enum Tint: Equatable, Sendable { case signal, amber, grey }

  var tint = Tint.signal
  /// Relative to the orb's size.
  var scale = 0.86
  /// How far the surface moves in and out, relative to the radius.
  var depth = 0.0
  /// Seconds until the movement repeats.
  var period = 0.0
  /// 0 wobbles in place, 1 rolls around its middle.
  var roll = 0
  /// The lighter and darker currents inside.
  var current = 0.0
  var glow = 0.0
  /// Grows and shrinks slowly, for something that waits for the user.
  var breathes = false
  /// Ripples with what the microphone hears. Always, also while it works: whoever interrupts it has to see that it hears them.
  var followsVoice = true
  var showsBars = false

  static func look(for phase: ShellPhase) -> OrbLook {
    // It never stands still: a frozen drop looks dead. It's never a plain ball either. It fills most of the
    // circle around it and leaves room to swing with a loud voice.
    switch phase {
    case .idle: OrbLook(scale: 0.82, depth: 0.075, period: 7, current: 0.85, glow: 0.2)
    case .listening:
      OrbLook(scale: 0.82, depth: 0.075, period: 4.2, current: 1, glow: 0.55)
    case .thinking: OrbLook(scale: 0.82, depth: 0.12, period: 4, current: 1, glow: 0.7)
    case .acting: OrbLook(scale: 0.82, depth: 0.11, period: 2.8, roll: 1, current: 1, glow: 0.85)
    case .paused: OrbLook(scale: 0.82, depth: 0.06, period: 8, current: 0.35, showsBars: true)
    case .needsReview:
      OrbLook(
        tint: .amber, scale: 0.82, depth: 0.06, period: 5, current: 0.9, glow: 0.7, breathes: true)
    }
  }

  /// Muted and with nothing to do: flat, grey and motionless, so nobody has to wonder whether it hears them.
  static let muted = OrbLook(tint: .grey, scale: 0.8, period: 7, current: 0.12, followsVoice: false)

  /// Slow movement looks just as smooth at half the rate, and it runs all day.
  var isCalm: Bool { period >= 7 }
}

/// The surface of a drop. Every outline has the same number of curves, so one flows into any other.
enum DropShape {
  static let corners = 28
  static let frames = 96

  /// What somebody says, as ripples on the surface.
  struct Voice: Equatable {
    /// How loud, from 0 to 1.
    var level = 0.0
    /// How high, from 0 to 1.
    var pitch = 0.4
    /// How far the waves have run, in turns. A high voice runs faster.
    var time = 0.0
  }

  /// `time` runs from 0 to 1, and 1 is 0 again: whole numbers of waves and turns close the circle.
  static func radius(
    at angle: Double, time: Double, _ look: OrbLook, voice: Voice = Voice()
  ) -> Double {
    let turn = time * 2 * .pi
    let wave =
      look.roll == 0
      ? 0.55 * sin(2 * angle + turn) + 0.45 * sin(3 * angle - turn) + 0.2
        * sin(4 * angle + 2 * turn)
      : 0.95 * cos(2 * angle - 2 * turn) + 0.3 * sin(3 * angle - 3 * turn + 0.6)
    return inside(1 + look.depth * wave + ripple(at: angle, voice), look)
  }

  /// The voice on the surface. A low one makes two or three wide waves, a high one up to six narrow ones,
  /// and the louder it is, the higher they go.
  private static func ripple(at angle: Double, _ voice: Voice) -> Double {
    guard voice.level > 0 else { return 0 }
    let middle = 2 + 3.4 * voice.pitch
    var (sum, weights) = (0.0, 0.0)
    for count in 2...6 {
      let far = (Double(count) - middle) / 0.8
      let weight = exp(-far * far)
      // Neighbours run in opposite directions, so the surface trembles and doesn't just turn.
      let direction = count % 2 == 0 ? 1.0 : -1.0
      sum += weight * sin(Double(count) * angle + direction * voice.time * 2 * .pi + Double(count))
      weights += weight
    }
    // Narrow waves are lower, or they'd look like the points of a star.
    return voice.level * (0.27 - 0.1 * voice.pitch) * sum / weights
  }

  /// However loud it gets, the drop stays within the round bar.
  private static func inside(_ radius: Double, _ look: OrbLook) -> Double {
    let end = 1.14 / look.scale
    let free = end - 0.12
    guard radius > free else { return radius }
    return free + (end - free) * tanh((radius - free) / (end - free))
  }

  static func path(
    radius: Double, center: CGPoint, time: Double, _ look: OrbLook, voice: Voice = Voice()
  ) -> CGPath {
    let points = (0..<corners).map { index in
      let angle = Double(index) / Double(corners) * 2 * .pi
      let distance = radius * self.radius(at: angle, time: time, look, voice: voice)
      return CGPoint(x: center.x + cos(angle) * distance, y: center.y + sin(angle) * distance)
    }
    let path = CGMutablePath()
    path.move(to: points[0])
    // Catmull-Rom: a soft curve through every point.
    for index in 0..<corners {
      let (a, b) = (points[(index + corners - 1) % corners], points[index])
      let (c, d) = (points[(index + 1) % corners], points[(index + 2) % corners])
      path.addCurve(
        to: c, control1: CGPoint(x: b.x + (c.x - a.x) / 6, y: b.y + (c.y - a.y) / 6),
        control2: CGPoint(x: c.x - (d.x - b.x) / 6, y: c.y - (d.y - b.y) / 6))
    }
    path.closeSubpath()
    return path
  }
}

/// The icon in the bar: one drop of liquid that flows from state to state.
struct OrbView: View {
  var phase: ShellPhase
  var isMuted = false
  var level: Double
  var pitch = 0.4
  /// False while the bar is hidden: then nothing runs at all.
  var isActive: Bool
  var size = DesignTokens.Size.orb
  @Environment(\.displayPreferences) private var preferences

  var body: some View {
    // Work goes on while it's muted, and is still to be seen.
    let isResting = isMuted && (phase == .idle || phase == .listening)
    Drop(
      look: isResting ? .muted : .look(for: phase), level: isResting ? 0 : level, pitch: pitch,
      isActive: isActive && !isResting,
      reduceMotion: preferences.reduceMotion, size: size
    )
    // The glow reaches past the orb.
    .frame(width: size * 2, height: size * 2)
    .padding(-size / 2)
    .frame(width: size, height: size)
    .allowsHitTesting(false)
  }
}

private struct Drop: NSViewRepresentable {
  var look: OrbLook
  var level: Double
  var pitch: Double
  var isActive: Bool
  var reduceMotion: Bool
  var size: CGFloat

  func makeNSView(context: Context) -> DropView { DropView() }

  func updateNSView(_ view: DropView, context: Context) {
    view.show(look, isStill: reduceMotion || !isActive, size: size)
    view.setVoice(level: reduceMotion ? 0 : level, pitch: pitch)
  }

  static func dismantleNSView(_ view: DropView, coordinator: ()) { view.stopFollowingVoice() }
}

/// The movement is handed to the system's compositor once. It runs without Wingsuit drawing a single
/// frame, so it's smoother than redrawing and costs next to nothing. Only while somebody talks does this
/// view shape every frame itself.
@MainActor
final class DropView: NSView {
  private let glow = CAGradientLayer()
  /// Grows with the voice.
  private let drop = CALayer()
  private let body = CAGradientLayer()
  /// Coloured folds inside. They make it liquid, where a highlight would make it a ball.
  private let currents = [CAGradientLayer(), CAGradientLayer(), CAGradientLayer()]
  private let surface = CAShapeLayer()
  private let bars = [CALayer(), CALayer()]
  private var look: OrbLook?
  private var isStill = true
  private var size: CGFloat = 0

  /// Where in its movement the surface was at `phaseStart`, from 0 to 1.
  private var phase = 0.0
  private var phaseStart = 0.0

  private var link: CADisplayLink?
  private var lastTick = 0.0
  /// What the microphone hears.
  private(set) var level = 0.0
  private var pitch = 0.4
  /// The same, but as fast as a surface can follow.
  private(set) var voice = DropShape.Voice()

  init() {
    super.init(frame: .zero)
    let root = CALayer()
    layer = root
    wantsLayer = true
    for layer in [glow] + currents {
      layer.type = .radial
      layer.startPoint = CGPoint(x: 0.5, y: 0.5)
      layer.endPoint = CGPoint(x: 1, y: 1)
    }
    root.addSublayer(glow)
    root.addSublayer(drop)
    drop.addSublayer(body)
    currents.forEach(body.addSublayer)
    body.mask = surface
    bars.forEach(root.addSublayer)
  }

  required init?(coder: NSCoder) { nil }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    if let look { paint(look) }
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    let scale = window?.backingScaleFactor ?? 2
    for layer in [glow, drop, body, surface] + currents + bars {
      layer.contentsScale = scale
    }
  }

  func show(_ look: OrbLook, isStill: Bool, size: CGFloat) {
    guard look != self.look || isStill != self.isStill || size != self.size else { return }
    let isFirst = self.look == nil || size != self.size
    if size != self.size {
      self.size = size
      arrange()
    }
    phase = currentPhase
    self.look = look
    self.isStill = isStill
    CATransaction.begin()
    CATransaction.setAnimationDuration(isFirst ? 0 : 0.45)
    CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
    if isFirst { CATransaction.setDisableActions(true) }
    paint(look)
    CATransaction.commit()
    flow(into: look, isFirst: isFirst)
  }

  // MARK: Voice

  func setVoice(level: Double, pitch: Double) {
    self.level = look?.followsVoice == true ? min(max(level, 0), 1) : 0
    self.pitch = min(max(pitch, 0), 1)
    guard self.level > 0, link == nil, !isStill else { return }
    phase = currentPhase
    lastTick = CACurrentMediaTime()
    let link = displayLink(target: self, selector: #selector(tick(_:)))
    // Twice as often looks no smoother on a drop this small, and costs the words beside it their time.
    link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
    link.add(to: .main, forMode: .common)
    self.link = link
  }

  @objc private func tick(_ link: CADisplayLink) {
    let now = link.targetTimestamp
    let time = min(max(now - lastTick, 0), 1 / 20)
    lastTick = now
    step(time)
    if level == 0, voice.level < 0.01 { settleDown() }
  }

  /// One frame of the surface following the voice: quick to rise, slower to fall.
  func step(_ time: Double) {
    guard let look else { return }
    let speed = level > voice.level ? 0.03 : 0.11
    voice.level += (level - voice.level) * (1 - exp(-time / speed))
    voice.pitch += (pitch - voice.pitch) * (1 - exp(-time / 0.08))
    voice.time += time * (1.6 + 3.4 * voice.pitch)
    phase = (phase + time / look.period * (1 + 1.5 * voice.level)).truncatingRemainder(
      dividingBy: 1)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    surface.removeAllAnimations()
    surface.path = outline(at: phase, look)
    glow.opacity = Float(min(1, look.glow + 0.45 * voice.level))
    CATransaction.commit()
  }

  /// Silence: the compositor takes over again, exactly where the surface is now.
  private func settleDown() {
    stopFollowingVoice()
    guard let look else { return }
    surface.path = outline(at: phase, look)
    wobble(look, after: 0)
  }

  func stopFollowingVoice() {
    link?.invalidate()
    link = nil
    voice = DropShape.Voice(pitch: voice.pitch)
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil { stopFollowingVoice() }
  }

  // MARK: Look

  private func arrange() {
    let side = size * 2
    let all = CGRect(x: 0, y: 0, width: side, height: side)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    for layer in [drop, body, surface] { layer.frame = all }
    let middle = CGPoint(x: side / 2, y: side / 2)
    // The ring around the drop takes on some of its light. Nothing shines past the bar.
    glow.bounds = CGRect(x: 0, y: 0, width: size * 1.16, height: size * 1.16)
    glow.position = middle
    glow.cornerRadius = size * 0.58
    glow.masksToBounds = true
    for (index, layer) in currents.enumerated() {
      let width = size * [1.0, 0.95, 0.8][index]
      layer.bounds = CGRect(x: 0, y: 0, width: width, height: width)
      layer.position = Self.course(index, around: middle, size: size).currentStart
    }
    for (index, bar) in bars.enumerated() {
      bar.bounds = CGRect(x: 0, y: 0, width: size * 0.11, height: size * 0.39)
      bar.position = CGPoint(x: middle.x + (index == 0 ? -1 : 1) * size * 0.115, y: middle.y)
      bar.cornerRadius = size * 0.055
    }
    CATransaction.commit()
  }

  private func paint(_ look: OrbLook) {
    let palette = Palette.of(look.tint)
    body.colors = [palette.deep.cgColor, palette.main.cgColor, palette.main.cgColor]
    body.locations = [0, 0.55, 1]
    body.startPoint = CGPoint(x: 0.35, y: 0.2)
    body.endPoint = CGPoint(x: 0.65, y: 0.8)
    for (layer, color) in zip(currents, [palette.light, palette.dark, palette.fresh]) {
      layer.colors = [
        color.opacity(0.95).cgColor, color.opacity(0.55).cgColor, color.opacity(0).cgColor,
      ]
      layer.locations = [0, 0.4, 1]
      layer.opacity = Float(look.current)
    }
    glow.colors = [palette.main.opacity(0.7).cgColor, palette.main.opacity(0.25).cgColor]
    glow.locations = [0.5, 1]
    glow.opacity = Float(look.glow)
    for bar in bars {
      bar.backgroundColor = DesignTokens.Palette.inkWhite.cgColor
      bar.opacity = look.showsBars ? 1 : 0
    }
  }

  /// The accent colour and its neighbours.
  private struct Palette {
    var main, deep, light, dark, fresh: RGBAColor

    static func of(_ tint: OrbLook.Tint) -> Palette {
      switch tint {
      case .signal:
        Palette(
          main: DesignTokens.Palette.skySignal, deep: RGBAColor(hex: 0x2A56E8),
          light: RGBAColor(hex: 0xB9E6FF), dark: RGBAColor(hex: 0x3A2BD6),
          fresh: RGBAColor(hex: 0x35C8FF))
      case .grey:
        Palette(
          main: RGBAColor(hex: 0x7F8AA8), deep: RGBAColor(hex: 0x68738F),
          light: RGBAColor(hex: 0xB4BDD4), dark: RGBAColor(hex: 0x5A6480),
          fresh: RGBAColor(hex: 0x98A3C0))
      case .amber:
        Palette(
          main: DesignTokens.Palette.reviewAmber, deep: RGBAColor(hex: 0xF07A12),
          light: RGBAColor(hex: 0xFFE9A8), dark: RGBAColor(hex: 0xE0531B),
          fresh: RGBAColor(hex: 0xFFC83D))
      }
    }
  }

  // MARK: Movement

  private var currentPhase: Double {
    guard let look, !isStill else { return phase }
    let time = max(0, CACurrentMediaTime() - phaseStart) / look.period
    return (phase + time).truncatingRemainder(dividingBy: 1)
  }

  private func outline(at phase: Double, _ look: OrbLook) -> CGPath {
    DropShape.path(
      radius: size / 2 * look.scale, center: CGPoint(x: size, y: size), time: phase, look,
      voice: voice)
  }

  /// From whatever it looks like now into the new movement, without going back to a first pose.
  private func flow(into look: OrbLook, isFirst: Bool) {
    let before = link == nil ? surface.presentation()?.path ?? surface.path : surface.path
    stopFollowingVoice()
    surface.removeAllAnimations()
    surface.path = outline(at: phase, look)
    let change = isFirst || before == nil ? 0 : 0.45
    if change > 0 { ease(surface, "path", from: before, to: surface.path as Any, over: change) }

    body.removeAnimation(forKey: "breath")
    guard !isStill else {
      for layer in currents {
        let place = (layer.presentation() ?? layer).position
        layer.removeAllAnimations()
        ease(
          layer, "position", from: NSValue(point: place), to: NSValue(point: layer.position),
          over: change)
      }
      return
    }
    wobble(look, after: change)
    // The currents take their own time and go on through every state, so it never looks like a loop.
    for (index, layer) in currents.enumerated() where layer.animation(forKey: "drift") == nil {
      let drift = CAKeyframeAnimation(keyPath: "position")
      drift.path = Self.course(index, around: CGPoint(x: size, y: size), size: size)
      drift.calculationMode = .paced
      repeatForever(drift, [6, 7.8, 10.5][index], from: CACurrentMediaTime(), isCalm: true)
      layer.add(drift, forKey: "drift")
    }
    if look.breathes {
      let breath = CABasicAnimation(keyPath: "transform.scale")
      breath.fromValue = 1
      breath.toValue = 1.06
      breath.autoreverses = true
      breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      repeatForever(breath, 1.3, from: CACurrentMediaTime() + change)
      body.add(breath, forKey: "breath")
    }
  }

  private func wobble(_ look: OrbLook, after delay: Double) {
    let wobble = CAKeyframeAnimation(keyPath: "path")
    // Starts at the phase the surface is in.
    wobble.values = (0...DropShape.frames).map { frame in
      outline(at: phase + Double(frame) / Double(DropShape.frames), look)
    }
    phaseStart = CACurrentMediaTime() + delay
    repeatForever(wobble, look.period, from: phaseStart, isCalm: look.isCalm)
    surface.add(wobble, forKey: "wobble")
  }

  /// The way one of the currents takes, starting where it rests.
  private static func course(_ index: Int, around center: CGPoint, size: CGFloat) -> CGPath {
    let reach = [
      CGSize(width: 0.26, height: 0.2), CGSize(width: 0.28, height: 0.22),
      CGSize(width: 0.2, height: 0.28),
    ][index]
    let turn = [2.3, -0.7, 0.9][index]
    let path = CGMutablePath()
    path.addEllipse(
      in: CGRect(
        x: -reach.width * size, y: -reach.height * size, width: 2 * reach.width * size,
        height: 2 * reach.height * size),
      transform: CGAffineTransform(translationX: center.x, y: center.y).rotated(by: turn)
        .scaledBy(x: 1, y: index == 1 ? -1 : 1))
    return path
  }

  private func ease(
    _ layer: CALayer, _ key: String, from old: Any?, to new: Any, over duration: Double
  ) {
    let change = CABasicAnimation(keyPath: key)
    change.fromValue = old
    change.toValue = new
    change.duration = duration
    change.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    layer.add(change, forKey: "ease")
  }

  private func repeatForever(
    _ animation: CAAnimation, _ duration: Double, from begin: Double, isCalm: Bool = false
  ) {
    animation.duration = duration
    animation.repeatCount = .infinity
    animation.beginTime = begin
    animation.isRemovedOnCompletion = false
    // Nothing of it runs in this process.
    animation.preferredFrameRateRange =
      isCalm
      ? CAFrameRateRange(minimum: 24, maximum: 60, preferred: 30)
      : CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
  }

  /// What moves right now, for tests.
  var movements: Set<String> {
    Set(([surface, body] + currents).flatMap { $0.animationKeys() ?? [] })
  }
}

private extension CGPath {
  /// Where its first piece begins.
  var currentStart: CGPoint {
    var start = CGPoint.zero
    applyWithBlock { if $0.pointee.type == .moveToPoint { start = $0.pointee.points[0] } }
    return start
  }
}
