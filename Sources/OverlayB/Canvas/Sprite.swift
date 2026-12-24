import AppKit
import SwiftUI
import WingsuitCore

/// Something on the canvas that knows what it looks like at any moment.
@MainActor
protocol Sprite: AnyObject {
  /// The areas that look different at `now` than when this was last asked.
  func changes(until now: Double) -> [CGRect]
  /// How often it needs a frame after `now`. Nil while it rests.
  func pace(at now: Double) -> Pace?
  /// Nothing of it is left and it can be thrown away.
  func isOver(at now: Double) -> Bool
  /// Draws the part in `clip`. Returns whether there was any.
  func draw(in context: CGContext, clip: CGRect) -> Bool
}

/// Settings of the user that change looks and movement.
struct Comfort: Equatable, Sendable {
  var reduceMotion = false
  var reduceTransparency = false
  var increaseContrast = false
}

/// What a mark is drawn with.
struct Ink: Equatable {
  var fill: RGBAColor
  var edge: RGBAColor
  /// Behind text. Clear when there's no background.
  var paper: RGBAColor
  var opacity: Double

  static let dark = RGBAColor(hex: 0x1C1C1E)

  init(_ annotation: Annotation, isColorChosen: Bool, comfort: Comfort) {
    let isText = [.note, .text, .pencil].contains(annotation.kind)
    // A highlight in the general default colour is meant to be a highlighter.
    let isPlain = annotation.kind == .highlight && !isColorChosen && annotation.color == .markerRed
    fill = isPlain ? DesignTokens.Palette.highlighterYellow : annotation.color.rgba
    paper =
      (isText || annotation.kind == .shape ? annotation.background?.rgba : nil) ?? fill.opacity(0)
    let background = isText ? annotation.background?.rgba : nil
    if let background, Self.contrast(fill, background) < 2.6 { fill = Self.legible(on: background) }
    edge =
      Self.contrast(fill, DesignTokens.Palette.inkWhite) >= 3
      ? DesignTokens.Palette.inkWhite : Self.dark
    opacity = annotation.kind == .highlight ? (comfort.increaseContrast ? 0.55 : 0.42) : 1
    // On paper of its own a mark needs no edge.
    if let background, Self.contrast(fill, background) >= 3 { edge = edge.opacity(0) }
  }

  func blended(with other: Ink, _ amount: Double) -> Ink {
    var copy = self
    copy.fill = Self.mix(fill, other.fill, amount)
    copy.edge = Self.mix(edge, other.edge, amount)
    copy.paper = Self.mix(paper, other.paper, amount)
    return copy
  }

  private static func mix(_ a: RGBAColor, _ b: RGBAColor, _ t: Double) -> RGBAColor {
    func part(_ x: Double, _ y: Double) -> Double { x + (y - x) * t }
    return RGBAColor(
      red: part(a.red, b.red), green: part(a.green, b.green), blue: part(a.blue, b.blue),
      alpha: part(a.alpha, b.alpha))
  }

  static func brightness(_ color: RGBAColor) -> Double {
    let parts = [color.red, color.green, color.blue].map {
      $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * parts[0] + 0.7152 * parts[1] + 0.0722 * parts[2]
  }

  static func contrast(_ a: RGBAColor, _ b: RGBAColor) -> Double {
    let pair = [brightness(a), brightness(b)].sorted()
    return (pair[1] + 0.05) / (pair[0] + 0.05)
  }

  static func legible(on color: RGBAColor) -> RGBAColor {
    contrast(DesignTokens.Palette.inkWhite, color) >= 3 ? DesignTokens.Palette.inkWhite : dark
  }
}

/// A drawn mark or a piece of writing.
@MainActor
final class InkSprite: Sprite {
  private let ribbons: [Ribbon]
  private let letters: [Script.Letter]
  private var cutouts: [Int: CGPath] = [:]
  private let paper: CGRect?
  /// The inside of a shape. It follows the drawn line, wobble included.
  private let inside: CGPath?
  /// Around the drawing where it was made. `bounds` is where it is now.
  private let extent: CGRect
  /// Points on the ink where it was made.
  private let line: [Vector]
  /// Where the drawing has been moved, turned and resized to.
  private(set) var place = CGAffineTransform.identity
  private var journey: Journey?
  /// Seconds the drawing takes.
  let length: Double

  private enum Phase {
    case drawing(since: Double)
    /// With Reduce Motion, marks fade instead of being drawn.
    case fading(since: Double, isComing: Bool)
    case erasing(since: Double, from: Double)
  }
  private var phase: Phase
  private var ink: Ink
  private var blend: (from: Ink, since: Double)?
  private let edge: Double
  private var shown: (progress: Double, opacity: Double, ink: Ink)
  private var shownPlace = CGAffineTransform.identity

  private static let blendTime = 0.25
  private static let fadeTime = 0.15

  /// How far the halo reaches. Letters get a wider one, like a sticker cut out around them.
  static func edge(isText: Bool, comfort: Comfort) -> Double {
    (isText ? 2.4 : 1) + (comfort.increaseContrast ? 0.8 : 0)
  }

  init(
    touches: [Figures.Touch], isClosed: Bool = false, ink: Ink, comfort: Comfort, start: Double
  ) {
    let isFlat = touches.first?.isFlat ?? false
    edge = isFlat ? 0 : Self.edge(isText: false, comfort: comfort)
    var clock = 0.0
    ribbons = touches.map { touch in
      let ribbon = Ribbon(
        touch, begin: clock, edge: isFlat ? 0 : Self.edge(isText: false, comfort: comfort))
      // The pen is lifted and put down again.
      clock = ribbon.end + 0.04
      return ribbon
    }
    letters = []
    paper = nil
    length = ribbons.last?.end ?? 0
    extent = ribbons.reduce(CGRect.null) { $0.union($1.bounds) }.grown(2)
    if isClosed, let dots = touches.first?.dots, dots.count > 2 {
      let path = CGMutablePath()
      path.addLines(between: dots.map(\.place.point))
      path.closeSubpath()
      inside = path
    } else {
      inside = nil
    }
    line = touches.flatMap { touch in
      stride(from: 0, to: touch.dots.count, by: 4).map { touch.dots[$0].place }
        + [touch.dots.last?.place].compactMap(\.self)
    }
    self.ink = ink
    phase = comfort.reduceMotion ? .fading(since: start, isComing: true) : .drawing(since: start)
    shown = (0, comfort.reduceMotion ? 0 : 1, ink)
  }

  static let paperRoom = CGSize(width: 11, height: 7)

  init(script: Script, at origin: CGPoint, ink: Ink, comfort: Comfort, start: Double) {
    edge = Self.edge(isText: true, comfort: comfort)
    ribbons = []
    letters = script.letters.map { letter in
      var move = CGAffineTransform(translationX: origin.x, y: origin.y)
      var copy = letter
      copy.outline = letter.outline.copy(using: &move) ?? letter.outline
      copy.frame = letter.frame.offsetBy(dx: origin.x, dy: origin.y)
      return copy
    }
    let sheet = CGRect(origin: origin, size: script.size)
      .insetBy(dx: -Self.paperRoom.width, dy: -Self.paperRoom.height)
    paper = sheet
    length = script.duration
    extent = letters.reduce(sheet) { $0.union($1.frame) }.grown(8)
    inside = nil
    line = []
    self.ink = ink
    phase = comfort.reduceMotion ? .fading(since: start, isComing: true) : .drawing(since: start)
    shown = (0, comfort.reduceMotion ? 0 : 1, ink)
    prepareCutouts()
  }

  // MARK: Commands

  func start(at time: Double) {
    if case .fading = phase {
      phase = .fading(since: time, isComing: true)
    } else {
      phase = .drawing(since: time)
    }
  }

  /// When the drawing is complete.
  func end(from start: Double) -> Double {
    if case .fading = phase { return start + Self.fadeTime }
    return start + length
  }

  func recolor(_ new: Ink, at now: Double, animated: Bool) {
    guard new != ink else { return }
    blend = animated ? (color(at: now), now) : nil
    ink = new
  }

  /// Moves the finished drawing. It isn't drawn again.
  func travel(to new: CGAffineTransform, at now: Double?) {
    journey = now.map { Journey(from: shownPlace, to: new, begin: $0) }
    place = new
    if now == nil { shownPlace = new }
  }

  func erase(at now: Double) {
    switch phase {
    case .erasing: break
    case .fading: phase = .fading(since: now, isComing: false)
    case .drawing: phase = .erasing(since: now, from: progress(at: now))
    }
  }

  // MARK: Place

  var bounds: CGRect { extent.applying(place) }
  var trace: [Vector] { line.map { Vector($0.point.applying(place)) } }

  /// Whether the pointer is on the line itself. True for writing, which has none.
  func isOnLine(_ point: Vector) -> Bool {
    let before = Vector(point.point.applying(place.inverted()))
    let reach = 14 / max(0.1, hypot(place.a, place.b))
    return line.isEmpty || line.contains { ($0 - before).length < reach }
  }

  // MARK: Time

  /// How far the drawing has come, in seconds of drawing.
  private func progress(at now: Double) -> Double {
    switch phase {
    case .drawing(let since): min(max(0, now - since), length)
    case .fading: length
    case .erasing(let since, let from):
      from * max(0, 1 - (now - since) / DesignTokens.Ink.eraseDuration)
    }
  }

  private func opacity(at now: Double) -> Double {
    guard case .fading(let since, let isComing) = phase else { return 1 }
    let t = min(max(0, (now - since) / Self.fadeTime), 1)
    return isComing ? t : 1 - t
  }

  private func color(at now: Double) -> Ink {
    guard let blend else { return ink }
    let t = max(0, (now - blend.since) / Self.blendTime)
    // Exactly the new colour, not one that's off by a rounding error: that ends the blend.
    guard t < 1 else { return ink }
    return blend.from.blended(with: ink, t * t * (3 - 2 * t))
  }

  func changes(until now: Double) -> [CGRect] {
    let new = (progress: progress(at: now), opacity: opacity(at: now), ink: color(at: now))
    let before = shownPlace
    if let journey {
      shownPlace = journey.place(at: now)
      if journey.isOver(at: now) { self.journey = nil }
    }
    defer { shown = new }
    if shownPlace != before {
      return [extent.applying(before).grown(1), extent.applying(shownPlace).grown(1)]
    }
    return inkChanges(to: new).map { shownPlace.isIdentity ? $0 : $0.applying(shownPlace).grown(1) }
  }

  private func inkChanges(to new: (progress: Double, opacity: Double, ink: Ink)) -> [CGRect] {
    if new.ink == ink { blend = nil }
    if new.opacity != shown.opacity || new.ink != shown.ink { return [extent] }
    guard new.progress != shown.progress else { return [] }
    if case .erasing = phase, new.progress <= 0 { return [extent] }
    var rects = ribbons.map { $0.changes(from: shown.progress, to: new.progress) }
    let (low, high) = (min(shown.progress, new.progress), max(shown.progress, new.progress))
    for letter in letters where letter.time <= high && letter.time + Script.landing >= low {
      rects.append(letter.frame.grown(edge + 6))
    }
    if let paper, low < Self.paperTime { rects.append(paper.grown(9)) }
    if inside != nil, ink.paper.alpha > 0, high > length * Self.paintBegin { rects.append(extent) }
    return rects.filter { !$0.isNull }
  }

  func pace(at now: Double) -> Pace? {
    if blend != nil || journey != nil { return .full }
    switch phase {
    case .drawing(let since): return shown.progress < length || now < since ? .full : nil
    case .fading(_, let isComing): return shown.opacity == (isComing ? 1 : 0) ? nil : .full
    case .erasing: return shown.progress > 0 ? .full : nil
    }
  }

  func isOver(at now: Double) -> Bool {
    switch phase {
    case .drawing: false
    case .fading(_, let isComing): !isComing && shown.opacity == 0
    case .erasing: shown.progress <= 0
    }
  }

  // MARK: Drawing

  private static let paperTime = 0.15
  private static let paintBegin = 0.6

  func draw(in context: CGContext, clip: CGRect) -> Bool {
    let (progress, opacity, ink) = shown
    guard progress > 0, opacity > 0, extent.applying(shownPlace).intersects(clip) else {
      return false
    }
    context.saveGState()
    defer { context.restoreGState() }
    var clip = clip
    if !shownPlace.isIdentity {
      context.concatenate(shownPlace)
      clip = clip.applying(shownPlace.inverted())
    }
    let isLayered = opacity < 1 || ink.opacity < 1
    if isLayered {
      context.setAlpha(opacity * ink.opacity)
      context.beginTransparencyLayer(in: clip, auxiliaryInfo: nil)
    }
    if let paper, ink.paper.alpha > 0 { drawPaper(paper, ink, progress, context) }
    if !ribbons.isEmpty { drawRibbons(ink, progress, context, clip) }
    if !letters.isEmpty { drawLetters(ink, progress, context, clip) }
    if isLayered { context.endTransparencyLayer() }
    return true
  }

  private func drawRibbons(_ ink: Ink, _ progress: Double, _ context: CGContext, _ clip: CGRect) {
    for isEdge in edge > 0 ? [true, false] : [false] {
      // The colour lies on the edge's inner half, so only the outside has one.
      if !isEdge { paint(ink, progress, context) }
      let path = CGMutablePath()
      for ribbon in ribbons {
        ribbon.add(to: path, at: progress, asEdge: isEdge, grown: edge, within: clip.grown(8))
      }
      guard !path.isEmpty else { return }
      context.addPath(path)
      context.setFillColor((isEdge ? ink.edge.opacity(ink.edge.alpha * 0.9) : ink.fill).cgColor)
      context.fillPath(using: .winding)
    }
  }

  /// Fills a shape. The colour comes in while the line closes.
  private func paint(_ ink: Ink, _ progress: Double, _ context: CGContext) {
    guard let inside, ink.paper.alpha > 0 else { return }
    let t = min(1, max(0, (progress / length - Self.paintBegin) / (1 - Self.paintBegin)))
    context.addPath(inside)
    context.setFillColor(ink.paper.opacity(ink.paper.alpha * t).cgColor)
    context.fillPath()
  }

  private func drawPaper(_ paper: CGRect, _ ink: Ink, _ progress: Double, _ context: CGContext) {
    let t = min(1, progress / Self.paperTime)
    let radius = DesignTokens.Radius.control
    context.saveGState()
    context.setAlpha(t)
    context.setShadow(
      offset: CGSize(width: 0, height: -2 * context.dotsPerPoint), blur: 6 * context.dotsPerPoint,
      color: RGBAColor(hex: 0, alpha: 0.24 * ink.paper.alpha).cgColor)
    context.addPath(
      CGPath(roundedRect: paper, cornerWidth: radius, cornerHeight: radius, transform: nil))
    context.setFillColor(ink.paper.cgColor)
    context.fillPath()
    context.restoreGState()
  }

  /// A letter's outline with its edge. Working that out takes longer than drawing it, so it's done
  /// once, and ahead of time.
  private func cutout(_ index: Int) -> CGPath {
    if let path = cutouts[index] { return path }
    let path = Self.cutout(of: letters[index].outline, edge: edge)
    cutouts[index] = path
    return path
  }

  /// Works out all edges on another core while the first letters land.
  private func prepareCutouts() {
    // Safe to share: a finished path never changes, and nobody else has these copies.
    struct Shared: @unchecked Sendable { var path: CGPath }
    let outlines = letters.map { Shared(path: $0.outline.copy() ?? $0.outline) }
    Task { [weak self, edge] in
      for (index, outline) in outlines.enumerated() {
        let cut = await Task.detached(priority: .userInitiated) {
          Shared(path: Self.cutout(of: outline.path, edge: edge))
        }.value
        guard let self else { return }
        if self.cutouts[index] == nil { self.cutouts[index] = cut.path }
      }
    }
  }

  private nonisolated static func cutout(of letter: CGPath, edge: Double) -> CGPath {
    // One clean outline instead of a stroke full of overlaps: it's filled in every frame nearby.
    letter.copy(strokingWithWidth: edge * 2, lineCap: .round, lineJoin: .round, miterLimit: 1)
      .union(letter, using: .winding)
  }

  /// Each letter drops onto the page: from slightly larger and transparent to its place.
  private func drawLetters(_ ink: Ink, _ progress: Double, _ context: CGContext, _ clip: CGRect) {
    let near = clip.grown(edge + 8)
    let shown = letters.indices.filter {
      letters[$0].time < progress && letters[$0].frame.intersects(near)
    }
    func landing(_ index: Int) -> Double {
      min(1, (progress - letters[index].time) / Script.landing)
    }
    if ink.edge.alpha > 0 {
      // One soft shadow below all edges, so letters lift off whatever is behind them.
      let edges = CGMutablePath()
      for index in shown where letters[index].picture == nil && landing(index) >= 1 {
        edges.addPath(cutout(index))
      }
      context.saveGState()
      if !edges.isEmpty {
        // A faint copy a little lower looks like a soft shadow at this size. A real blur takes
        // longer than everything else together.
        context.saveGState()
        context.translateBy(x: 0, y: 1.1)
        context.addPath(edges)
        context.setFillColor(RGBAColor(hex: 0, alpha: 0.18 * ink.edge.alpha).cgColor)
        context.fillPath(using: .winding)
        context.restoreGState()
        context.addPath(edges)
        context.setFillColor(ink.edge.cgColor)
        context.fillPath(using: .winding)
      }
      context.setFillColor(ink.edge.cgColor)
      for index in shown where letters[index].picture == nil && landing(index) < 1 {
        context.setAlpha(landing(index))
        context.addPath(dropped(cutout(index), letters[index].frame, landing(index)))
        context.fillPath(using: .winding)
      }
      context.restoreGState()
    }
    for index in shown {
      let (letter, amount) = (letters[index], landing(index))
      context.saveGState()
      if amount < 1 { context.setAlpha(amount) }
      if let picture = letter.picture {
        // Pictures are stored with y up.
        context.translateBy(x: letter.frame.minX, y: letter.frame.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(picture, in: CGRect(origin: .zero, size: letter.frame.size))
      } else {
        context.addPath(amount < 1 ? dropped(letter.outline, letter.frame, amount) : letter.outline)
        context.setFillColor(ink.fill.cgColor)
        context.fillPath()
      }
      context.restoreGState()
    }
  }

  private func dropped(_ path: CGPath, _ frame: CGRect, _ t: Double) -> CGPath {
    let grow = 1 + 0.35 * pow(1 - t, 2)
    var move = CGAffineTransform(translationX: frame.midX, y: frame.maxY)
      .scaledBy(x: grow, y: grow).translatedBy(x: -frame.midX, y: -frame.maxY)
    return path.copy(using: &move) ?? path
  }
}

extension CGContext {
  /// Shadows are measured in pixels, whatever the scale.
  var dotsPerPoint: CGFloat { abs(ctm.a) }
}
