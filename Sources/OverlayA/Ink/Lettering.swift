import AppKit
import CoreText
import WingsuitCore

/// Text turned into ink: lines of glyph outlines with a hand's small irregularities.
struct Lettering {
  enum Style: Hashable {
    /// Handwriting.
    case note
    /// Lighter handwriting with a less steady hand.
    case pencil
    /// A clear printed label.
    case label
  }

  struct Line {
    /// Outlines, relative to the block's top left, y down.
    var outline: CGPath
    /// Emoji can't be outlines.
    var pictures: [(image: CGImage, frame: CGRect)]
    /// The area the line covers, with everything that sticks out.
    var area: CGRect
    /// How much of the line is written after each letter, from 0 to 1.
    var stops: [Double]
  }

  var lines: [Line]
  var size: CGSize

  /// Lays text out so it stays readable and fits: wider before smaller, and cut only as a last resort.
  /// With a `height` it's written exactly that high, like the print beside it.
  init(
    _ text: String, style: Style, id: AnnotationID, height: CGFloat? = nil, fitting space: CGSize,
    scale: CGFloat
  ) {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let unrest: CGFloat = style == .label ? 0 : style == .note ? 1 : 1.7
    var hand = Hand(id, part: 7)
    if let height {
      let trial = Typesetting(text, style: style, size: 40, width: 100_000)
      let room = min(1, space.width / max(trial.usedWidth * height / trial.height, 1))
      let size = min(max(40 * height / trial.height * room, 11), 120)
      let setting = Typesetting(text, style: style, size: size, width: 100_000)
      self.init(setting, hand: &hand, unrest: unrest, scale: scale)
      return
    }
    let full =
      switch style {
      case .note: DesignTokens.Ink.noteFontSize
      case .pencil: DesignTokens.Ink.noteFontSize * 1.05
      case .label: 17.0
      }
    let tallest = space.height * 0.42
    var choice: Typesetting?
    search: for size in [full, full * 0.86, full * 0.72] {
      for width in [270, 360, 480, 660] where CGFloat(width) < space.width {
        let attempt = Typesetting(text, style: style, size: size, width: CGFloat(width))
        choice = attempt
        if attempt.height <= tallest { break search }
      }
    }
    let widest = min(space.width, 660)
    var setting =
      choice ?? Typesetting(text, style: style, size: full * 0.72, width: max(space.width, 40))
    if setting.height > space.height {
      setting = Typesetting(text, style: style, size: full * 0.72, width: widest)
      setting.cut(toHeight: space.height)
    }
    setting.balance()
    self.init(setting, hand: &hand, unrest: unrest, scale: scale)
  }

  private init(_ setting: Typesetting, hand: inout Hand, unrest: CGFloat, scale: CGFloat) {
    let width = setting.usedWidth
    var lines: [Line] = []
    for (index, line) in setting.lines.enumerated() {
      let baseline = setting.ascent + CGFloat(index) * setting.leading
      lines.append(
        Self.ink(
          line, origin: CGPoint(x: 0, y: baseline), setting: setting, hand: &hand,
          unrest: unrest, scale: scale))
    }
    self.lines = lines
    size = CGSize(width: width.rounded(.up), height: setting.height.rounded(.up))
  }

  private static func ink(
    _ line: CTLine, origin: CGPoint, setting: Typesetting, hand: inout Hand, unrest: CGFloat,
    scale: CGFloat
  ) -> Line {
    let outline = CGMutablePath()
    var pictures: [(CGImage, CGRect)] = []
    var ends: [CGFloat] = []
    let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []
    for run in runs {
      let count = CTRunGetGlyphCount(run)
      var glyphs = [CGGlyph](repeating: 0, count: count)
      var positions = [CGPoint](repeating: .zero, count: count)
      var advances = [CGSize](repeating: .zero, count: count)
      CTRunGetGlyphs(run, CFRange(), &glyphs)
      CTRunGetPositions(run, CFRange(), &positions)
      CTRunGetAdvances(run, CFRange(), &advances)
      let attributes = CTRunGetAttributes(run) as NSDictionary
      if let fraction = attributes[Fraction.key] as? Fraction {
        for index in 0..<count {
          let x = origin.x + positions[index].x
          ends.append(x + fraction.width)
          Self.ink(
            fraction, at: CGPoint(x: x, y: origin.y), on: outline, hand: &hand, unrest: unrest)
        }
        continue
      }
      guard let font = attributes[kCTFontAttributeName] as? NSFont else { continue }
      let raise = attributes[Fraction.raise] as? CGFloat ?? 0
      let isPicture = CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs)
      // Letters the handwriting font doesn't have come from another one and stay straight.
      let moves = unrest > 0 && font.familyName == setting.font.familyName
      for index in 0..<count {
        let x = origin.x + positions[index].x
        ends.append(x + advances[index].width)
        if isPicture {
          if let picture = Self.picture(glyphs[index], font: font, scale: scale) {
            let frame = picture.frame.offsetBy(dx: x, dy: origin.y - positions[index].y)
            pictures.append((picture.image, frame))
          }
          continue
        }
        guard let shape = CTFontCreatePathForGlyph(font, glyphs[index], nil) else { continue }
        let turn = moves ? hand.wobble(1.5) * unrest * .pi / 180 : 0
        let lift = moves ? hand.wobble(0.6) * unrest : 0
        // Glyphs are drawn with y up, the overlay counts down.
        let place = CGAffineTransform(
          translationX: x, y: origin.y - raise - positions[index].y + CGFloat(lift)
        )
        .rotated(by: turn).scaledBy(x: 1, y: -1)
        outline.addPath(shape, transform: place)
      }
    }
    var area = CGRect(
      x: origin.x, y: origin.y - setting.ascent, width: ends.max().map { $0 - origin.x } ?? 0,
      height: setting.leading)
    if !outline.isEmpty { area = area.union(outline.boundingBoxOfPath) }
    for picture in pictures { area = area.union(picture.1) }
    area = area.insetBy(dx: -9, dy: -9)
    let stops = ends.sorted().map { min(1, max(0, Double(($0 - area.minX) / area.width))) }
    return Line(
      outline: outline, pictures: pictures.map { (image: $0.0, frame: $0.1) }, area: area,
      stops: stops + [1])
  }

  /// The numbers above and below, and between them a line somebody drew by hand.
  private static func ink(
    _ fraction: Fraction, at origin: CGPoint, on outline: CGMutablePath, hand: inout Hand,
    unrest: CGFloat
  ) {
    let bar = origin.y - fraction.axis
    for (line, width, y) in [
      (fraction.top, fraction.topWidth, bar - fraction.gap - fraction.topDescent),
      (fraction.bottom, fraction.bottomWidth, bar + fraction.gap + fraction.bottomAscent),
    ] {
      let start = CGPoint(x: origin.x + (fraction.width - width) / 2, y: y)
      for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
        let count = CTRunGetGlyphCount(run)
        var glyphs = [CGGlyph](repeating: 0, count: count)
        var positions = [CGPoint](repeating: .zero, count: count)
        CTRunGetGlyphs(run, CFRange(), &glyphs)
        CTRunGetPositions(run, CFRange(), &positions)
        let attributes = CTRunGetAttributes(run) as NSDictionary
        guard let font = attributes[kCTFontAttributeName] as? NSFont else { continue }
        let raise = attributes[Fraction.raise] as? CGFloat ?? 0
        for index in 0..<count {
          guard let shape = CTFontCreatePathForGlyph(font, glyphs[index], nil) else { continue }
          let place = CGAffineTransform(
            translationX: start.x + positions[index].x,
            y: start.y - raise + hand.wobble(0.4) * unrest
          ).rotated(by: hand.wobble(1.2) * unrest * .pi / 180).scaledBy(x: 1, y: -1)
          outline.addPath(shape, transform: place)
        }
      }
    }
    let (left, right) = (origin.x + fraction.margin, origin.x + fraction.width - fraction.margin)
    let (start, end) = (bar + hand.wobble(0.5) * unrest, bar + hand.wobble(0.5) * unrest)
    let half = fraction.thickness / 2
    outline.move(to: CGPoint(x: left, y: start - half * 0.7))
    outline.addQuadCurve(
      to: CGPoint(x: right, y: end - half),
      control: CGPoint(
        x: (left + right) / 2, y: (start + end) / 2 - half + hand.wobble(0.5) * unrest))
    outline.addLine(to: CGPoint(x: right, y: end + half * 0.6))
    outline.addQuadCurve(
      to: CGPoint(x: left, y: start + half),
      control: CGPoint(x: (left + right) / 2, y: (start + end) / 2 + half))
    outline.closeSubpath()
  }

  private static func picture(
    _ glyph: CGGlyph, font: NSFont, scale: CGFloat
  ) -> (image: CGImage, frame: CGRect)? {
    var glyph = glyph
    let box = CTFontGetBoundingRectsForGlyphs(font, .default, &glyph, nil, 1).integral
    guard box.width > 0, box.height > 0,
      let context = CGContext(
        data: nil, width: Int(box.width * scale), height: Int(box.height * scale),
        bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    context.scaleBy(x: scale, y: scale)
    var position = CGPoint(x: -box.minX, y: -box.minY)
    CTFontDrawGlyphs(font, &glyph, &position, 1, context)
    guard let image = context.makeImage() else { return nil }
    return (image, CGRect(x: box.minX, y: -box.maxY, width: box.width, height: box.height))
  }
}

/// Text broken into lines at one size and width.
private struct Typesetting {
  let font: NSFont
  let ascent: CGFloat
  let leading: CGFloat
  /// How far the last line reaches below its baseline.
  let descent: CGFloat
  private let content: NSAttributedString
  private let typesetter: CTTypesetter
  private let text: NSString
  private let attributes: [NSAttributedString.Key: Any]
  private(set) var lines: [CTLine]
  private var width: CGFloat

  init(_ string: String, style: Lettering.Style, size: CGFloat, width: CGFloat) {
    switch style {
    case .note: font = DesignTokens.Fonts.handwriting(size: size, bold: true)
    case .pencil: font = DesignTokens.Fonts.handwriting(size: size)
    case .label:
      let base = NSFont.systemFont(ofSize: size, weight: .bold)
      let rounded = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
      font = NSFont(descriptor: rounded, size: size) ?? base
    }
    attributes = [.font: font]
    // Only handwriting: "Step 1/3" on a label isn't a sum.
    let (content, fractions) =
      style == .pencil
      ? Fraction.set(string, font: font)
      : (NSAttributedString(string: string, attributes: attributes), [])
    self.content = content
    text = content.string as NSString
    typesetter = CTTypesetterCreateWithAttributedString(content)
    // A fraction needs room above and below its line.
    let above = fractions.map { $0.axis + $0.gap + $0.topDescent + $0.topAscent }.max() ?? 0
    let below = fractions.map { $0.gap + $0.bottomAscent + $0.bottomDescent - $0.axis }.max() ?? 0
    ascent = max(font.ascender, above).rounded(.up)
    descent = max(-font.descender, below)
    leading = max(
      (font.ascender - font.descender + font.leading) * (style == .label ? 1.06 : 0.94),
      fractions.isEmpty ? 0 : (above + below) * 1.04)
    self.width = width
    lines = []
    lines = broken(at: width)
  }

  var height: CGFloat { ascent + leading * CGFloat(max(lines.count, 1) - 1) + descent }

  var usedWidth: CGFloat {
    lines.map { CGFloat(CTLineGetTypographicBounds($0, nil, nil, nil)) }.max() ?? 0
  }

  private func broken(at width: CGFloat) -> [CTLine] {
    var lines: [CTLine] = []
    var start = 0
    while start < text.length {
      var count = CTTypesetterSuggestLineBreak(typesetter, start, Double(width))
      count = max(count, 1)
      let line = text.substring(with: NSRange(location: start, length: count))
      let kept = line.trimmingCharacters(in: .whitespacesAndNewlines)
      let trailing = (line as NSString).length - (line.trimmingSuffix() as NSString).length
      // An empty line the writer asked for stays.
      if !kept.isEmpty || line.contains(where: \.isNewline) {
        // For Core Text a length of zero means the whole rest.
        let length = count - trailing
        lines.append(
          length > 0
            ? CTTypesetterCreateLine(typesetter, CFRange(location: start, length: length))
            : CTLineCreateWithAttributedString(NSAttributedString(string: "")))
      }
      start += count
    }
    return lines
  }

  /// Makes the lines about equally long, so no word is left alone on the last one.
  mutating func balance() {
    guard lines.count > 1, lines.count < 12, usedWidth <= width else { return }
    var (low, high) = (width * 0.4, width)
    while high - low > 4 {
      let middle = (low + high) / 2
      let attempt = broken(at: middle)
      let widest = attempt.map { CGFloat(CTLineGetTypographicBounds($0, nil, nil, nil)) }.max() ?? 0
      if attempt.count <= lines.count, widest <= middle { high = middle } else { low = middle }
    }
    lines = broken(at: high)
  }

  mutating func cut(toHeight limit: CGFloat) {
    let count = max(1, Int((limit - ascent - descent) / leading) + 1)
    guard lines.count > count else { return }
    let start = CTLineGetStringRange(lines[count - 1]).location
    let rest = content.attributedSubstring(
      from: NSRange(location: start, length: content.length - start))
    let dots = CTLineCreateWithAttributedString(
      NSAttributedString(string: "…", attributes: attributes))
    let last = CTLineCreateTruncatedLine(
      CTLineCreateWithAttributedString(rest), Double(width), .end, dots)
    lines = Array(lines.prefix(count - 1)) + [last ?? lines[count - 1]]
  }
}

extension String {
  fileprivate func trimmingSuffix() -> String {
    var copy = self
    while let last = copy.last, last.isWhitespace { copy.removeLast() }
    return copy
  }
}
