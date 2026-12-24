import AppKit
import SwiftUI
import WingsuitCore

/// A mark on screen: what it is, how it's drawn and when.
@MainActor
final class Mark {
  var annotation: Annotation
  /// When drawing starts and ends, in the overlay's time.
  var begin = 0.0
  var end = 0.0
  /// Somebody chose the colour. Until then a highlight in the general default is yellow.
  var hasOwnColor = false
  private(set) var art: MarkArt?
  private(set) var layer: MarkLayer?
  private(set) var spatial: SpatialLayer?
  private(set) var picture: PictureLayer?
  private(set) var badge: GlassPiece?
  private(set) var badgeFrame: CGRect?
  var dismiss: DismissPanel?
  private var options: DisplayOptions
  private var isDark = false

  init(_ annotation: Annotation, options: DisplayOptions) {
    self.annotation = annotation
    self.options = options
  }

  private var color: AnnotationColor {
    // Nobody highlights text in marker red, and a highlighter is yellow unless told otherwise.
    annotation.kind == .highlight && !hasOwnColor && annotation.color == .markerRed
      ? .highlighterYellow : annotation.color
  }

  private var style: InkStyle {
    InkStyle(
      kind: annotation.kind, color: color, background: annotation.background, options: options,
      isDark: isDark)
  }

  // MARK: Layout

  func layOut(on screen: OverlayScreen, obstacles: [CGRect], time: any OverlayTime) {
    let geometry = LocalGeometry(annotation.geometry, on: screen.display.frame)
    isDark = screen.isDark
    layer?.root.removeFromSuperlayer()
    badge?.host.removeFromSuperview()
    if annotation.kind == .badge {
      layOutBadge(geometry, on: screen)
      return
    }
    spatial?.stop()
    let art =
      annotation.isText
      ? textArt(geometry, on: screen, obstacles: obstacles)
      : inkArt(geometry)
    self.art = art
    layer = MarkLayer(art: art, style: style, scale: screen.display.scale)
    if let model = annotation.model, case .rect(let frame) = geometry {
      let spatial = SpatialLayer(frame: frame, scale: screen.display.scale, time: time)
      MarkLayer.still { layer?.root.addSublayer(spatial.layer) }
      self.spatial = spatial
      spatial.resize(to: zoom)
      spatial.show(shown(model), turning: 0, animated: false)
    }
    if let svg = annotation.picture, case .rect(let frame) = geometry {
      let picture = PictureLayer(svg: svg, frame: frame, scale: screen.display.scale)
      MarkLayer.still { layer?.root.addSublayer(picture.layer) }
      self.picture = picture
      picture.paint(zoom: zoom)
    }
    layer?.move(to: placement(on: screen), animated: false)
  }

  // MARK: 3D objects

  /// How much larger it is than when it was laid out.
  private var zoom: Double { hypot(annotation.transform.a, annotation.transform.b) }

  /// Nothing turns by itself for people who asked for less motion.
  private func shown(_ model: SpatialModel) -> SpatialModel {
    var model = model
    if options.reduceMotion { model.isSpinning = false }
    return model
  }

  func reshape(_ new: SpatialModel) {
    var new = new
    let turn = new.around - (annotation.model?.around ?? new.around)
    if let spatial, annotation.model?.isSpinning == true {
      // It has moved on since. Whatever comes next starts from what the user sees.
      new.around = spatial.around + turn
    }
    annotation.model = new
    spatial?.show(shown(new), turning: turn, animated: !options.reduceMotion)
  }

  private func inkArt(_ geometry: LocalGeometry) -> MarkArt {
    if [.model, .picture].contains(annotation.kind), case .rect(let frame) = geometry {
      var art = MarkArt(strokes: [])
      art.bounds = frame
      return art
    }
    let strokes = Sketch.strokes(
      for: annotation.kind, geometry: geometry, id: annotation.id, isSmooth: annotation.isSmooth)
    var art = MarkArt(strokes: strokes)
    let line = strokes.flatMap(\.points)
    if annotation.kind == .shape, !line.isEmpty {
      // The fill follows the hand-drawn line, wobble included.
      let fill = CGMutablePath()
      fill.addLines(between: line)
      fill.closeSubpath()
      art.paper = fill
    }
    return art
  }

  /// Where the mark has been moved to, in the display's own coordinates.
  private var local = CGAffineTransform.identity

  private func placement(on screen: OverlayScreen) -> CGAffineTransform {
    let (t, origin) = (annotation.transform, screen.display.frame)
    local = CGAffineTransform(
      a: t.a, b: t.b, c: t.c, d: t.d,
      tx: t.a * origin.minX + t.c * origin.minY + t.x - origin.minX,
      ty: t.b * origin.minX + t.d * origin.minY + t.y - origin.minY)
    return local
  }

  /// Each step is measured from where the drawing is now.
  func fly(_ steps: [DrawingTransform], seconds: Double, repeats: Bool, on screen: OverlayScreen) {
    guard !steps.isEmpty else { return }
    let start = annotation.transform
    let way = steps.map { step in
      annotation.transform = start.then(step)
      return placement(on: screen)
    }
    layer?.fly(way, seconds: seconds, repeats: repeats)
  }

  func glide(to transform: DrawingTransform, on screen: OverlayScreen, animated: Bool) {
    annotation.transform = transform
    spatial?.resize(to: zoom)
    picture?.paint(zoom: zoom)
    layer?.move(to: placement(on: screen), animated: animated)
    if let badge, var frame = badgeFrame {
      // A number stays upright and readable. It only moves along.
      let center = LocalGeometry(annotation.placedGeometry, on: screen.display.frame).corner
      let display = CGRect(origin: .zero, size: screen.display.frame.cgRect.size)
      frame.origin = Placement.clamp(
        CGPoint(x: center.x - frame.width / 2, y: center.y - frame.height / 2), size: frame.size,
        to: display.insetBy(dx: 4, dy: 4))
      badge.glide(to: frame.origin, animated: animated)
      badgeFrame = frame
    }
  }

  private func textArt(
    _ geometry: LocalGeometry, on screen: OverlayScreen, obstacles: [CGRect]
  ) -> MarkArt {
    let margin = MarkArt.paperMargin
    let area = screen.textArea
    // A pencil with a place of its own is as high as that place.
    let place: CGRect? =
      if annotation.kind == .pencil, case .rect(let rect) = geometry { rect } else { nil }
    let lettering = Lettering(
      annotation.text ?? "", style: annotation.letteringStyle, id: annotation.id,
      height: place?.height,
      fitting: CGSize(
        width: area.width - 2 * margin.width, height: area.height - 2 * margin.height),
      scale: screen.display.scale)
    let size = CGSize(
      width: lettering.size.width + 2 * margin.width,
      height: lettering.size.height + 2 * margin.height)
    let corner = geometry.corner
    let top = place.map { $0.midY - lettering.size.height / 2 } ?? corner.y
    let wanted = CGPoint(x: corner.x - margin.width, y: top - margin.height)
    // An answer belongs exactly where it was put. Only another line of handwriting pushes it down, because
    // fractions are taller than whoever placed the lines thought.
    let origin =
      annotation.kind == .pencil
      ? Placement.below(obstacles, from: wanted, size: size, in: area)
      : Placement.origin(for: size, near: wanted, in: area, avoiding: obstacles)
    return MarkArt(
      lettering: lettering, at: CGPoint(x: origin.x + margin.width, y: origin.y + margin.height))
  }

  private func layOutBadge(_ geometry: LocalGeometry, on screen: OverlayScreen) {
    let piece = GlassPiece(options: options)
    piece.set(badgeFace)
    // Where it has been moved to, if it has.
    let center = LocalGeometry(annotation.placedGeometry, on: screen.display.frame).corner
    let bounds = CGRect(origin: .zero, size: screen.display.frame.cgRect.size)
    let origin = Placement.clamp(
      CGPoint(x: center.x - piece.size.width / 2, y: center.y - piece.size.height / 2),
      size: piece.size, to: bounds.insetBy(dx: 4, dy: 4))
    piece.move(to: origin)
    badge = piece
    badgeFrame = CGRect(origin: origin, size: piece.size)
  }

  private var badgeFace: BadgeFace {
    BadgeFace(
      text: annotation.text ?? "", color: color.rgba, background: annotation.background?.rgba,
      options: options)
  }

  func applyStyle(_ options: DisplayOptions, isDark: Bool? = nil, animated: Bool) {
    self.options = options
    if let isDark { self.isDark = isDark }
    badge?.set(badgeFace)
    layer?.restyle(style, animated: animated)
  }

  // MARK: Hovering

  var visibleBounds: CGRect { badgeFrame ?? art?.bounds.applying(local) ?? .null }

  /// The pointer is on the mark. In a large frame only the line itself counts, not what's inside.
  func isTouched(by point: CGPoint) -> Bool {
    let bounds = visibleBounds
    guard !bounds.isNull, bounds.insetBy(dx: -10, dy: -10).contains(point) else { return false }
    if min(bounds.width, bounds.height) < 150 || annotation.isText { return true }
    if [.model, .picture].contains(annotation.kind) {
      let away = CGPoint(x: bounds.midX, y: bounds.midY).distance(to: point)
      return away < bounds.width * 0.42
    }
    // Compared where it was drawn, so the line's own points don't have to move.
    let point = point.applying(local.inverted())
    return art?.trace.contains { $0.distance(to: point) < 14 } ?? true
  }

  /// The pointer is still close enough to keep the X.
  func isHeld(by point: CGPoint) -> Bool {
    visibleBounds.insetBy(dx: -24, dy: -24).contains(point)
  }

  /// The X sits on the mark's top left corner, and never leaves the display.
  func dismissFrame(on screen: OverlayScreen) -> CGRect {
    let side = DismissPanel.side
    let bounds = visibleBounds
    var corner = bounds.origin
    if annotation.kind == .circle {
      // An oval leaves the corner of its bounds empty. Stay close to the line.
      corner = CGPoint(x: bounds.minX + bounds.width * 0.1, y: bounds.minY + bounds.height * 0.1)
    }
    let origin = Placement.clamp(
      CGPoint(x: corner.x - side * 0.6, y: corner.y - side * 0.6),
      size: CGSize(width: side, height: side),
      to: CGRect(origin: .zero, size: screen.display.frame.cgRect.size))
    return CGRect(x: origin.x.rounded(), y: origin.y.rounded(), width: side, height: side)
  }

  func withdrawDismiss() { dismiss?.withdraw() }
}

extension LocalGeometry {
  var corner: CGPoint {
    switch self {
    case .anchor(let point): point
    case .rect(let rect): rect.origin
    case .line(let from, _): from
    case .path(let points): points.first ?? .zero
    }
  }
}

extension Annotation {
  var isText: Bool { [.text, .note, .pencil].contains(kind) }

  var letteringStyle: Lettering.Style {
    switch kind {
    case .note: .note
    case .pencil: .pencil
    default: .label
    }
  }

  func hasSameShape(as other: Annotation) -> Bool {
    kind == other.kind && transform == other.transform && isSmooth == other.isSmooth
      && model == other.model && picture == other.picture && geometry == other.geometry
      && text == other.text
      && displayID == other.displayID
  }

  /// What VoiceOver says.
  var spokenName: String {
    let words = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    return switch kind {
    case .circle: "Circle"
    case .rect: "Frame"
    case .arrow: "Arrow"
    case .stroke: "Drawn line"
    case .model: "3D object: \(id.rawValue)"
    case .picture: "Drawing: \(group ?? id.rawValue)"
    case .shape: group.map { "Part of \($0)" } ?? "Shape"
    case .underline: "Underline"
    case .highlight: "Highlight"
    case .badge: "Step \(words)"
    case .text: "Label: \(words)"
    case .note: "Note: \(words)"
    case .pencil: "Handwriting: \(words)"
    }
  }
}

extension Annotation {
  /// The geometry where it is now, after everything that moved, turned or resized it.
  var placedGeometry: Geometry {
    switch geometry {
    case .rect(let rect): .rect(transform.bounds(of: rect))
    case .line(let from, let to):
      .line(from: transform.apply(to: from), to: transform.apply(to: to))
    case .path(let points): .path(points.map(transform.apply))
    case .anchor(let point): .anchor(transform.apply(to: point))
    }
  }
}

extension DrawingTransform {
  /// The same change after the whole display has moved by this much.
  func carried(dx: Double, dy: Double) -> DrawingTransform {
    var (back, forth) = (DrawingTransform(), DrawingTransform())
    (back.x, back.y, forth.x, forth.y) = (-dx, -dy, dx, dy)
    return back.then(self).then(forth)
  }
}

extension Annotation.Geometry {
  func moved(dx: Double, dy: Double) -> Annotation.Geometry {
    func move(_ point: ScreenPoint) -> ScreenPoint { ScreenPoint(x: point.x + dx, y: point.y + dy) }
    return switch self {
    case .rect(let rect):
      .rect(ScreenRect(x: rect.x + dx, y: rect.y + dy, width: rect.width, height: rect.height))
    case .line(let from, let to): .line(from: move(from), to: move(to))
    case .path(let points): .path(points.map(move))
    case .anchor(let point): .anchor(move(point))
    }
  }
}
