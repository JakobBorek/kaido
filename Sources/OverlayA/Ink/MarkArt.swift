import CoreGraphics
import Foundation
import WingsuitCore

/// Everything needed to draw one mark: pieces of ink, each with the path its reveal follows.
///
/// Long strokes are cut into pieces of about 200 points. That keeps every mask small, and where a
/// circle crosses its own start, the end isn't revealed too early.
struct MarkArt {
  struct Piece {
    var ink: CGPath
    var pictures: [(image: CGImage, frame: CGRect)] = []
    /// Stroking this path uncovers the ink.
    var guide: CGPath
    var guideWidth: CGFloat
    var isRound: Bool
    /// Seconds after the start of the mark.
    var begin: Double
    var duration: Double
    /// How much is uncovered over the piece's own time, both from 0 to 1.
    var stops: [(time: Double, fraction: Double)]

    func fraction(at time: Double) -> Double {
      guard duration > 0 else { return time >= begin ? 1 : 0 }
      let t = (time - begin) / duration
      if t <= 0 { return 0 }
      if t >= 1 { return 1 }
      guard let next = stops.firstIndex(where: { $0.time >= t }), next > 0 else {
        return stops.first?.fraction ?? 1
      }
      let (a, b) = (stops[next - 1], stops[next])
      guard b.time > a.time else { return b.fraction }
      return a.fraction + (b.fraction - a.fraction) * (t - a.time) / (b.time - a.time)
    }
  }

  var pieces: [Piece] = []
  var duration = 0.0
  /// Behind text, in the background colour if there is one.
  var paper: CGPath?
  /// Letters, which need a soft patch behind them.
  var isWriting = false
  /// What the user sees, in display coordinates.
  var bounds = CGRect.null
  /// Points along the ink, to tell whether the pointer is near it.
  var trace: [CGPoint] = []

  /// The pause while the pen is lifted.
  private static let lift = 0.045

  init(strokes: [PenStroke]) {
    var clock = 0.0
    for stroke in strokes {
      let size = stroke.tip == .round ? 80 : 600
      let last = stroke.points.count - 1
      var from = 0
      while from < last {
        var to = min(from + size, last)
        if last - to < size / 3 { to = last }
        // Overlap a little, so no seam shows.
        let range = max(0, from - 1)...to
        let begin = stroke.times[range.lowerBound]
        let duration = stroke.times[to] - begin
        let marks = stride(from: range.lowerBound, through: to, by: 5).filter { $0 < to } + [to]
        let widest = stroke.widths[range].max() ?? 0
        pieces.append(
          Piece(
            ink: stroke.outline(range), guide: stroke.spine(range), guideWidth: widest + 9,
            isRound: stroke.tip == .round, begin: clock + begin, duration: duration,
            stops: marks.map { index in
              (
                duration > 0 ? (stroke.times[index] - begin) / duration : 1,
                Double(index - range.lowerBound) / Double(to - range.lowerBound)
              )
            }))
        from = to
      }
      clock += stroke.duration + Self.lift
      trace +=
        stride(from: 0, through: last, by: 4).map { stroke.points[$0] } + [stroke.points[last]]
    }
    duration = max(0, clock - Self.lift)
    for piece in pieces { bounds = bounds.union(piece.ink.boundingBoxOfPath) }
  }

  /// How far the paper reaches past the text.
  static let paperMargin = CGSize(width: 11, height: 7)

  init(lettering: Lettering, at origin: CGPoint) {
    let shift = CGAffineTransform(translationX: origin.x, y: origin.y)
    var clock = 0.0
    for line in lettering.lines {
      let area = line.area.applying(shift)
      let guide = CGMutablePath()
      guide.move(to: CGPoint(x: area.minX, y: area.midY))
      guide.addLine(to: CGPoint(x: area.maxX, y: area.midY))
      let ink = CGMutablePath()
      ink.addPath(line.outline, transform: shift)
      let count = line.stops.count
      let duration = Double(count) / DesignTokens.Ink.charactersPerSecond
      pieces.append(
        Piece(
          ink: ink,
          pictures: line.pictures.map { ($0.image, $0.frame.applying(shift)) }, guide: guide,
          guideWidth: area.height + 4, isRound: false, begin: clock, duration: duration,
          stops: [(0, 0)]
            + line.stops.enumerated().map { (Double($0.offset + 1) / Double(count), $0.element) }))
      clock += duration
    }
    duration = clock
    isWriting = true
    let sheet = CGRect(origin: origin, size: lettering.size)
      .insetBy(dx: -Self.paperMargin.width, dy: -Self.paperMargin.height)
    paper = CGPath(
      roundedRect: sheet, cornerWidth: DesignTokens.Radius.control,
      cornerHeight: DesignTokens.Radius.control, transform: nil)
    bounds = sheet
  }
}
