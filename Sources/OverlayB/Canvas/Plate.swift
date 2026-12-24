import AppKit
import SwiftUI
import WingsuitCore

/// A small sheet of glass with words on it: a badge, a caption, the typing badge or the pill.
///
/// The renderer moves and fades it with the same clock as everything else.
@MainActor
final class Plate {
  enum Kind: Equatable {
    case badge(String, RGBAColor, RGBAColor?)
    case caption(String)
    case typing(String)
    case driving
  }

  /// Transparent, and as large as the glass.
  let view = NSView()
  private(set) var kind: Kind
  private(set) var size = CGSize.zero
  private let comfort: Comfort
  private var origin = CGPoint.zero
  private var begin: Double
  private var end: Double?
  private var trip: (from: CGPoint, since: Double)?
  private static let spring = Spring(
    response: DesignTokens.Motion.springResponse, dampingRatio: DesignTokens.Motion.springDamping)
  private static let entrance = 0.4
  private static let exit = 0.15

  init(_ kind: Kind, comfort: Comfort, start: Double) {
    self.kind = kind
    self.comfort = comfort
    begin = start
    view.alphaValue = 0
    build()
  }

  func change(to kind: Kind) {
    guard kind != self.kind else { return }
    self.kind = kind
    build()
  }

  func move(to origin: CGPoint) {
    self.origin = origin
    trip = nil
    view.setFrameOrigin(origin)
  }

  /// Moves with the same spring as a drawing.
  func travel(to origin: CGPoint, at now: Double) {
    trip = (view.frame.origin, now)
    self.origin = origin
  }

  var frame: CGRect { CGRect(origin: origin, size: size) }

  func start(at time: Double) { begin = time }
  func leave(at now: Double) { end = end ?? now }

  // MARK: Movement

  func update(at now: Double) {
    let t = now - begin
    var alpha = min(1, max(0, t / 0.15))
    if let end { alpha *= max(0, 1 - (now - end) / Self.exit) }
    view.alphaValue = alpha
    if let trip {
      let way = Journey(
        from: CGAffineTransform(translationX: trip.from.x, y: trip.from.y),
        to: CGAffineTransform(translationX: origin.x, y: origin.y), begin: trip.since)
      let place = way.place(at: now)
      view.setFrameOrigin(CGPoint(x: place.tx, y: place.ty))
      if way.isOver(at: now) { self.trip = nil }
      return
    }
    guard !comfort.reduceMotion else { return }
    // Rises into its place.
    let rise = t <= 0 ? 7 : 7 * (1 - Self.spring.value(target: 1.0, time: t))
    view.setFrameOrigin(CGPoint(x: origin.x, y: origin.y + (t >= Self.entrance ? 0 : rise)))
  }

  func pace(at now: Double) -> Pace? {
    end != nil || trip != nil || now < begin + Self.entrance ? .full : nil
  }
  func isOver(at now: Double) -> Bool { end.map { now >= $0 + Self.exit } ?? false }

  // MARK: Content

  private func build() {
    view.subviews.forEach { $0.removeFromSuperview() }
    let (content, room, radius, tint) = parts()
    let words = content.fittingSize
    size = CGSize(
      width: (words.width + 2 * room.width).rounded(.up),
      height: (words.height + 2 * room.height).rounded(.up))
    if case .badge = kind {
      let side = 26.0
      // One digit gets a circle. A label brings two points of its own on each side.
      let isRound = if case .badge(let text, _, _) = kind { text.count < 2 } else { false }
      size = CGSize(
        width: isRound ? side : max(side, (words.width - 4 + 13).rounded(.up)), height: side)
    }
    content.frame = CGRect(
      x: (size.width - words.width) / 2, y: (size.height - words.height) / 2, width: words.width,
      height: words.height)
    let body = NSView(frame: CGRect(origin: .zero, size: size))
    body.addSubview(content)
    let sheet = Self.sheet(body, radius: radius ?? size.height / 2, tint: tint, comfort: comfort)
    sheet.frame = body.frame
    view.setFrameSize(size)
    view.addSubview(sheet)
  }

  /// Glass, or a plain surface with Reduce Transparency.
  static func sheet(_ body: NSView, radius: CGFloat, tint: RGBAColor?, comfort: Comfort) -> NSView {
    let surface = Surface(radius: radius, tint: tint, comfort: comfort)
    surface.frame = body.bounds
    surface.autoresizingMask = [.width, .height]
    body.addSubview(surface, positioned: .below, relativeTo: body.subviews.first)
    guard !comfort.reduceTransparency else { return body }
    let glass = NSGlassEffectView(frame: body.frame)
    glass.cornerRadius = radius
    glass.tintColor = tint?.opacity(0.85).nsColor
    glass.contentView = body
    return glass
  }

  private func parts() -> (view: NSView, room: CGSize, radius: CGFloat?, tint: RGBAColor?) {
    switch kind {
    case .badge(let text, let color, let background):
      let disc = background ?? color
      let ink = background == nil || Ink.contrast(color, disc) < 2.6 ? Ink.legible(on: disc) : color
      let base = NSFont.monospacedDigitSystemFont(ofSize: text.count > 2 ? 13 : 15, weight: .bold)
      let font = base.fontDescriptor.withDesign(.rounded).flatMap {
        NSFont(descriptor: $0, size: 0)
      }
      return (label(text, font ?? base, ink.nsColor), .zero, nil, disc)
    case .caption(let text):
      let words = NSTextField(labelWithAttributedString: Self.styled(text))
      words.maximumNumberOfLines = 12
      words.lineBreakMode = .byWordWrapping
      words.cell?.truncatesLastVisibleLine = true
      words.preferredMaxLayoutWidth = 292
      return (words, CGSize(width: 14, height: 10), DesignTokens.Radius.card, nil)
    case .driving:
      let words = label("You're driving", .systemFont(ofSize: 12.5, weight: .medium), .labelColor)
      let icon = NSImageView(
        image: NSImage(systemSymbolName: "cursorarrow.motionlines", accessibilityDescription: nil)
          ?? NSImage())
      icon.contentTintColor = DesignTokens.Palette.skySignal.nsColor
      icon.symbolConfiguration = .init(pointSize: 12, weight: .semibold)
      return (row([icon, words], spacing: 5), CGSize(width: 11, height: 6), nil, nil)
    case .typing(let text):
      let words = label(
        Self.ending(of: text), .systemFont(ofSize: 12.5, weight: .medium), .labelColor)
      let caret = NSBox()
      caret.boxType = .custom
      caret.borderWidth = 0
      caret.cornerRadius = 1
      caret.fillColor = DesignTokens.Palette.skySignal.nsColor
      caret.widthAnchor.constraint(equalToConstant: 2).isActive = true
      caret.heightAnchor.constraint(equalToConstant: 15).isActive = true
      return (
        row([words, caret], spacing: 1), CGSize(width: 9, height: 5), DesignTokens.Radius.control,
        nil
      )
    }
  }

  private func label(_ text: String, _ font: NSFont, _ color: NSColor) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    label.font = font
    label.textColor = color
    label.alignment = .center
    return label
  }

  private func row(_ views: [NSView], spacing: CGFloat) -> NSStackView {
    let stack = NSStackView(views: views)
    stack.orientation = .horizontal
    stack.alignment = .centerY
    stack.spacing = spacing
    return stack
  }

  /// The end of what's being typed. Keys without a letter get their symbol.
  static func ending(of text: String) -> String {
    let symbols: [Character: Character] = ["\n": "⏎", "\r\n": "⏎", "\r": "⏎", "\t": "⇥"]
    let shown = String(text.map { symbols[$0] ?? $0 })
    return shown.count <= 24 ? shown : "…" + String(shown.suffix(23))
  }

  /// Bold, italic and code, as models like to write.
  private static func styled(_ text: String) -> NSAttributedString {
    let size = NSFont.systemFontSize
    let result = NSMutableAttributedString()
    let parsed =
      (try? AttributedString(
        markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
      ?? AttributedString(text)
    for run in parsed.runs {
      let intent = run.inlinePresentationIntent ?? []
      var font = NSFont.systemFont(
        ofSize: size, weight: intent.contains(.stronglyEmphasized) ? .semibold : .regular)
      if intent.contains(.code) { font = .monospacedSystemFont(ofSize: size - 1, weight: .regular) }
      if intent.contains(.emphasized) {
        font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
      }
      result.append(
        NSAttributedString(
          string: String(parsed[run.range].characters),
          attributes: [.font: font, .foregroundColor: NSColor.labelColor]))
    }
    return result
  }
}

/// What lies in the glass: a veil that keeps words readable on any desktop, and the fine edge.
private final class Surface: NSView {
  private let radius: CGFloat
  private let tint: RGBAColor?
  private let comfort: Comfort

  init(radius: CGFloat, tint: RGBAColor?, comfort: Comfort) {
    self.radius = radius
    self.tint = tint
    self.comfort = comfort
    super.init(frame: .zero)
    wantsLayer = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("Not used: the overlay is built in code") }

  override var wantsUpdateLayer: Bool { true }

  /// Runs again whenever light and dark mode change.
  override func updateLayer() {
    layer?.cornerRadius = radius
    layer?.cornerCurve = .continuous
    let base = tint?.nsColor ?? .windowBackgroundColor
    let strength = comfort.reduceTransparency ? 1 : (tint == nil ? 0.58 : 0.88)
    layer?.backgroundColor = base.withAlphaComponent(strength).cgColor
    // A white disc needs a dark edge to be seen on a white page.
    let isPale = tint.map { Ink.brightness($0) > 0.6 } ?? false
    let edge: NSColor =
      if comfort.increaseContrast {
        .labelColor
      } else if comfort.reduceTransparency {
        .separatorColor
      } else if isPale {
        .black.withAlphaComponent(0.22)
      } else {
        .white.withAlphaComponent(tint == nil ? 0.14 : 0.4)
      }
    layer?.borderColor = edge.cgColor
    layer?.borderWidth = comfort.increaseContrast ? 1 : DesignTokens.Size.hairline
  }
}
