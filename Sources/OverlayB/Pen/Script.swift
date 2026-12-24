import AppKit
import CoreText
import WingsuitCore

/// Words as single letters, each placed by hand and written one after the other.
struct Script {
  struct Letter {
    var outline: CGPath
    /// Emoji have no outline.
    var picture: CGImage?
    var frame: CGRect
    /// Seconds after the start of the writing.
    var time: Double
  }

  enum Face: Hashable { case handwriting, print }

  private(set) var letters: [Letter] = []
  private(set) var size = CGSize.zero
  /// How long one letter takes to land. They overlap.
  static let landing = 0.09
  var duration: Double { (letters.last?.time ?? 0) + Self.landing }

  init(_ text: String, face: Face, id: AnnotationID, room: CGSize, scale: Double) {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    let base = face == .handwriting ? DesignTokens.Ink.noteFontSize : 16.5
    // Prefers short lines, then longer ones, then smaller letters.
    let shapes: [(size: Double, width: Double)] = [
      (1, 280), (1, 380), (1, 520), (0.85, 520), (0.72, 700),
    ].map { (base * $0.0, min($0.1, room.width)) }
    var frame = Self.set(text, face, size: shapes[0].size, in: shapes[0].width)
    for shape in shapes where frame.height > room.height * 0.4 {
      frame = Self.set(text, face, size: shape.size, in: shape.width)
    }
    if frame.lines.count > 1 { frame = Self.evened(text, face, frame) }
    let fitting = max(1, Int(room.height / frame.leading))
    var lines = frame.lines
    if lines.count > fitting {
      lines = Array(lines.prefix(fitting))
      lines[fitting - 1] = Self.shortened(lines[fitting - 1], text, frame, width: room.width)
    }
    write(lines, frame, face, id, scale: scale)
  }

  // MARK: Lines

  private struct Setting {
    var font: NSFont
    var width: Double
    var lines: [CTLine]
    var leading: Double
    var height: Double { leading * Double(lines.count) }
  }

  private static func set(_ text: String, _ face: Face, size: Double, in width: Double) -> Setting {
    let font: NSFont =
      switch face {
      case .handwriting: DesignTokens.Fonts.handwriting(size: size, bold: true)
      case .print:
        NSFont.systemFont(ofSize: size, weight: .bold).fontDescriptor.withDesign(.rounded)
          .flatMap { NSFont(descriptor: $0, size: size) }
          ?? .systemFont(ofSize: size, weight: .bold)
      }
    let setter = CTFramesetterCreateWithAttributedString(
      NSAttributedString(string: text, attributes: [.font: font]))
    let box = CGPath(rect: CGRect(x: 0, y: 0, width: width, height: 100_000), transform: nil)
    let frame = CTFramesetterCreateFrame(setter, CFRange(), box, nil)
    let lines = CTFrameGetLines(frame) as? [CTLine] ?? []
    let leading = Double(font.ascender - font.descender) * (face == .handwriting ? 0.92 : 1.1)
    return Setting(font: font, width: width, lines: lines, leading: leading)
  }

  /// Narrows the block as far as it goes without another line, so the last one isn't left with a
  /// single word.
  private static func evened(_ text: String, _ face: Face, _ setting: Setting) -> Setting {
    var best = setting
    var step = setting.width / 4
    var width = setting.width
    while step > 3 {
      let attempt = set(text, face, size: Double(setting.font.pointSize), in: width - step)
      let widest = attempt.lines.map { CTLineGetTypographicBounds($0, nil, nil, nil) }.max() ?? 0
      if attempt.lines.count <= setting.lines.count, widest <= width - step {
        width -= step
        best = attempt
      }
      step /= 2
    }
    return best
  }

  private static func shortened(
    _ line: CTLine, _ text: String, _ setting: Setting, width: Double
  ) -> CTLine {
    let from = CTLineGetStringRange(line).location
    let attributes: [NSAttributedString.Key: Any] = [.font: setting.font]
    let rest = (text as NSString).substring(from: from).replacingOccurrences(of: "\n", with: " ")
    let dots = CTLineCreateWithAttributedString(
      NSAttributedString(string: "…", attributes: attributes))
    let whole = CTLineCreateWithAttributedString(
      NSAttributedString(string: rest, attributes: attributes))
    return CTLineCreateTruncatedLine(whole, min(width, 700), .end, dots) ?? line
  }

  // MARK: Letters

  private mutating func write(
    _ lines: [CTLine], _ setting: Setting, _ face: Face, _ id: AnnotationID, scale: Double
  ) {
    var dice = Dice(id, salt: "script")
    var clock = 0.0
    let pace = 1 / DesignTokens.Ink.charactersPerSecond
    for (row, line) in lines.enumerated() {
      let baseline = Double(setting.font.ascender) + Double(row) * setting.leading
      for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
        let count = CTRunGetGlyphCount(run)
        let attributes = CTRunGetAttributes(run) as NSDictionary
        guard count > 0, let font = attributes[kCTFontAttributeName] as? NSFont else { continue }
        var glyphs = [CGGlyph](repeating: 0, count: count)
        var places = [CGPoint](repeating: .zero, count: count)
        CTRunGetGlyphs(run, CFRange(), &glyphs)
        CTRunGetPositions(run, CFRange(), &places)
        for index in 0..<count {
          defer { clock += pace }
          let spot = CGPoint(x: places[index].x, y: baseline - places[index].y)
          let isSteady = face == .print || font.familyName != setting.font.familyName
          let turn = isSteady ? 0 : dice.give(1.5) * .pi / 180
          let lift = isSteady ? 0 : dice.give(0.6)
          if let outline = CTFontCreatePathForGlyph(font, glyphs[index], nil), !outline.isEmpty {
            var move = CGAffineTransform(translationX: spot.x, y: spot.y + lift)
              .rotated(by: turn).scaledBy(x: 1, y: -1)
            let placed = outline.copy(using: &move) ?? outline
            letters.append(
              Letter(
                outline: placed, picture: nil, frame: placed.boundingBoxOfPath, time: clock))
          } else if let (image, box) = Self.picture(glyphs[index], font, scale) {
            letters.append(
              Letter(
                outline: CGMutablePath(), picture: image,
                frame: box.offsetBy(dx: spot.x, dy: spot.y),
                time: clock))
          }
        }
      }
      let width = CTLineGetTypographicBounds(line, nil, nil, nil)
      size.width = max(size.width, width.rounded(.up))
    }
    size.height = (setting.leading * Double(lines.count)).rounded(.up)
  }

  private static func picture(
    _ glyph: CGGlyph, _ font: NSFont, _ scale: Double
  ) -> (CGImage, CGRect)? {
    guard CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs) else { return nil }
    var glyph = glyph
    let box = CTFontGetBoundingRectsForGlyphs(font, .default, &glyph, nil, 1).integral
    guard box.width > 0, box.height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(
        data: nil, width: Int(box.width * scale), height: Int(box.height * scale),
        bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    context.scaleBy(x: scale, y: scale)
    var origin = CGPoint(x: -box.minX, y: -box.minY)
    CTFontDrawGlyphs(font, &glyph, &origin, 1, context)
    return context.makeImage().map {
      ($0, CGRect(x: box.minX, y: -box.maxY, width: box.width, height: box.height))
    }
  }
}
