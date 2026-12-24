import CoreGraphics
import CoreText
import Foundation
import WingsuitCore
import WingsuitMocks

@testable import Watcher

/// Plays a made-up screen in simulated time: 30 pictures a second, but only while something changes,
/// like the real stream.
struct Stage {
  typealias Drawing = (CGContext) -> Void

  let display: DisplayInfo
  var engine = EvidenceEngine()
  private(set) var now = MonotonicTime(nanoseconds: 5_000_000_000_000)
  private(set) var events: [ScreenEvent] = []
  private var sampler = SenseSampler()
  private var picture = Sense()
  private var sequence: UInt64 = 0
  let start: MonotonicTime

  init(_ display: DisplayInfo = .macBook, _ first: @escaping Drawing = Stage.document) {
    self.display = display
    start = now
    show(first)
    engine.reset()
    show(first)
    events = []
  }

  var elapsed: Double { now.milliseconds(since: start) }

  mutating func show(_ drawing: Drawing) {
    sequence += 1
    let size = PixelSize(
      width: Int(display.frame.width * display.scale / 2),
      height: Int(display.frame.height * display.scale / 2))
    let frame = SyntheticFrame.make(
      display: display, sequence: sequence, at: now, pixelSize: size,
      draw: { context in
        context.translateBy(x: 0, y: 0)
        drawing(context)
      })
    _ = sampler.read(frame.pixels.buffer, into: &picture)
    events += engine.frame(&picture, (sequence, now, frame.geometry))
    events += engine.advance(to: now)
  }

  mutating func wait(_ milliseconds: Int) {
    for _ in 0..<max(1, milliseconds / 5) {
      now = now + .milliseconds(5)
      events += engine.advance(to: now)
    }
  }

  /// `drawing` gets the time since the animation began, 0 to 1.
  mutating func animate(_ milliseconds: Int, _ drawing: (CGContext, Double) -> Void) {
    let frames = max(1, milliseconds / 33)
    for step in 1...frames {
      wait(33)
      show { drawing($0, Double(step) / Double(frames)) }
    }
  }

  mutating func tell(
    _ kind: AXEvent.Kind, app: String? = nil, title: String? = nil, _ frame: ScreenRect? = nil
  ) {
    let info = app.map { AppInfo(bundleID: "test.\($0)", name: $0) }
    events += engine.news(AXEvent(kind: kind, app: info, title: title, frame: frame, at: now))
  }

  mutating func expect(_ kind: ExpectedEffect.Kind, near target: ScreenRect? = nil) {
    engine.expect(ExpectedEffect(kind: kind, target: target), from: now, id: 1)
  }

  /// Waits for the judgement like the agent would, and says how long it took.
  mutating func verdict(timeout: Int = 1500) -> (EffectVerdict, Double) {
    let asked = now
    while true {
      let isFinal = now.milliseconds(since: asked) >= Double(timeout)
      if let verdict = engine.verdict(1, at: now, isFinal: isFinal) {
        return (verdict, now.milliseconds(since: asked))
      }
      wait(5)
    }
  }

  // MARK: Things on screen

  static func box(_ context: CGContext, _ rect: ScreenRect, _ gray: Double) {
    context.setFillColor(CGColor(gray: gray, alpha: 1))
    context.fill(rect.cgRect)
  }

  /// A window full of lines of text, each a little different.
  static func document(_ context: CGContext) { lines(context, offset: 0) }

  static func lines(_ context: CGContext, offset: Double, in area: ScreenRect? = nil, seed: Int = 7)
  {
    let area = area ?? ScreenRect(x: 200, y: 80, width: 1100, height: 860)
    context.saveGState()
    context.clip(to: area.cgRect)
    box(context, area, 1)
    for line in -40..<120 {
      let y = area.minY + Double(line) * 22 - offset
      guard y > area.minY - 22, y < area.maxY else { continue }
      var x = area.minX + 20
      var value = (line + 1000) &* seed
      while x < area.maxX - 60 {
        value = (value &* 1103 &+ 12345) & 0x7FFF
        let width = Double(20 + value % 70)
        box(context, ScreenRect(x: x, y: y + 5, width: width, height: 11), 0.25)
        x += width + 8
      }
    }
    context.restoreGState()
  }

  static func text(_ context: CGContext, _ text: String, _ size: Double, in area: ScreenRect) {
    let line = CTLineCreateWithAttributedString(
      NSAttributedString(
        string: text,
        attributes: [
          .init(kCTFontAttributeName as String): CTFontCreateUIFontForLanguage(
            .system, size, nil) as Any,
          .init(kCTForegroundColorAttributeName as String): CGColor(gray: 0.35, alpha: 1),
        ]))
    context.saveGState()
    context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
    context.textPosition = CGPoint(x: area.minX, y: area.maxY - 6)
    CTLineDraw(line, context)
    context.restoreGState()
  }

  static func dialog(_ context: CGContext, _ rect: ScreenRect) {
    box(context, rect.insetBy(-6), 0.6)
    box(context, rect, 0.86)
    box(
      context, ScreenRect(x: rect.minX + 30, y: rect.minY + 30, width: rect.width - 60, height: 16),
      0.1)
    box(context, ScreenRect(x: rect.maxX - 110, y: rect.maxY - 50, width: 80, height: 28), 0.35)
  }

  static func spinner(_ context: CGContext, _ step: Int, x: Double = 700, y: Double = 480) {
    for blade in 0..<8 {
      let angle = Double(blade) / 8 * 2 * .pi
      let gray = Double((blade + step) % 8) / 8
      box(
        context, ScreenRect(x: x + 14 * angle.cosine, y: y + 14 * angle.sine, width: 8, height: 8),
        gray)
    }
  }
}

extension Double {
  var cosine: Double { cos(self) }
  var sine: Double { sin(self) }
}
