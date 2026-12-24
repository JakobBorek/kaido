import SwiftUI
import WingsuitCore

/// The words of the current utterance, and when each one appeared and was confirmed.
struct TranscriptReveal: Equatable {
  struct Word: Equatable {
    var text: String
    var bornAt: TimeInterval
    var confirmedAt: TimeInterval?
  }

  static let fade = 0.15
  /// Words that arrive together still appear one after the other, but the last never waits longer
  /// than `longestWait`.
  static let stagger = 0.04
  static let longestWait = 0.16

  private(set) var words: [Word] = []
  private var utterance: Int?

  mutating func update(to update: TranscriptUpdate?, at now: TimeInterval) {
    guard let update else {
      self = TranscriptReveal()
      return
    }
    let old = update.utterance == utterance ? words : []
    utterance = update.utterance
    let texts = Self.split(update.text)
    let confirmed = update.isFinal ? texts.count : Self.split(update.stableText).count

    // A corrected ending or a new capital letter doesn't make a word new.
    let changes = texts.map(Self.normalized)
      .difference(from: old.map { Self.normalized($0.text) })
    var kept = old
    var fresh: Set<Int> = []
    for change in changes {
      switch change {
      case .remove(let offset, _, _): kept.remove(at: offset)
      case .insert(let offset, _, _):
        fresh.insert(offset)
        kept.insert(Word(text: "", bornAt: now), at: offset)
      }
    }
    let step = min(Self.stagger, Self.longestWait / Double(max(fresh.count - 1, 1)))
    var wait = 0.0
    for index in texts.indices {
      kept[index].text = texts[index]
      if fresh.contains(index) {
        kept[index].bornAt = now + wait
        wait += step
      }
      if index >= confirmed {
        kept[index].confirmedAt = nil
      } else if kept[index].confirmedAt == nil {
        // Words that arrive confirmed skip the quiet phase.
        kept[index].confirmedAt = fresh.contains(index) ? -.infinity : now
      }
    }
    words = kept
  }

  /// 0 before the word appears, `quiet` until it's confirmed, then 1.
  func opacity(of index: Int, at now: TimeInterval, quiet: Double) -> Double {
    guard words.indices.contains(index) else { return 1 }
    let word = words[index]
    let shown = Self.progress(since: word.bornAt, at: now)
    let sure = word.confirmedAt.map { Self.progress(since: $0, at: now) } ?? 0
    return shown * (quiet + (1 - quiet) * sure)
  }

  /// When the last fade is over.
  var settledAt: TimeInterval {
    (words.map { max($0.bornAt, $0.confirmedAt ?? $0.bornAt) }.max() ?? 0) + Self.fade
  }

  private static func progress(since start: TimeInterval, at now: TimeInterval) -> Double {
    let linear = min(max((now - start) / fade, 0), 1)
    return linear * (2 - linear)
  }

  /// A line break belongs to the word before it.
  static func split(_ text: String) -> [String] {
    var words: [String] = []
    for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
    {
      if number > 0, let last = words.indices.last { words[last] += "\n" }
      words += line.split(whereSeparator: \.isWhitespace).map(String.init)
    }
    return words
  }

  private static func normalized(_ word: String) -> String {
    let bare = word.lowercased().trimmingCharacters(in: .punctuationCharacters)
    return bare.isEmpty ? word : bare
  }
}

/// Speech as it's recognized: new words fade in, unconfirmed ones are quieter. Shows the last four
/// lines.
struct LiveTranscript: View {
  var update: TranscriptUpdate
  var metrics: BarMetrics
  @State private var reveal = TranscriptReveal()
  @Environment(\.displayPreferences) private var preferences

  var body: some View {
    let quiet = preferences.increaseContrast ? 0.85 : QuietText.opacity
    TimelineView(FadeSchedule(end: reveal.settledAt)) { timeline in
      Self.text(for: reveal.words)
        .font(Font(metrics.fieldFont))
        .lineHeight(.exact(points: metrics.lineHeight))
        .foregroundStyle(.primary)
        .textRenderer(
          WordRenderer(
            reveal: reveal, now: timeline.date.timeIntervalSinceReferenceDate, quiet: quiet))
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    // One paragraph has one direction. SwiftUI's own content-based strategy gets mixed text wrong.
    .environment(
      \.layoutDirection, LayoutDirection(firstStrongCharacterOf: update.text) ?? .leftToRight
    )
    .modifier(LastLines(height: metrics.maximumTextHeight, fade: metrics.lineHeight * 0.7))
    .onChange(of: update, initial: true) {
      reveal.update(to: update, at: Date().timeIntervalSinceReferenceDate)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Heard so far")
    .accessibilityValue(update.text)
    .accessibilityAddTraits(.updatesFrequently)
  }

  /// One text, not one view per word: only then do bidirectional sentences come out in order.
  fileprivate static func text(for words: [TranscriptReveal.Word]) -> Text {
    var parts = LocalizedStringKey.StringInterpolation(
      literalCapacity: words.count, interpolationCount: words.count)
    for (index, word) in words.enumerated() {
      if index > 0, words[index - 1].text.last?.isNewline != true { parts.appendLiteral(" ") }
      parts.appendInterpolation(Text(verbatim: word.text).customAttribute(WordIndex(index)))
    }
    return Text(LocalizedStringKey(stringInterpolation: parts))
  }
}

/// Words that flow in one after the other while somebody speaks. The text around them never moves for it.
struct FlowingWords: View {
  var text: String
  var utterance: Int
  @State private var reveal = TranscriptReveal()
  @Environment(\.displayPreferences) private var preferences

  var body: some View {
    let isCurrent = reveal.words.map(\.text) == TranscriptReveal.split(text)
    TimelineView(FadeSchedule(end: reveal.settledAt)) { timeline in
      if isCurrent, !preferences.reduceMotion {
        LiveTranscript.text(for: reveal.words)
          .textRenderer(
            WordRenderer(
              reveal: reveal, now: timeline.date.timeIntervalSinceReferenceDate, quiet: 1))
      } else {
        Text(verbatim: text)
      }
    }
    .onChange(of: text, initial: true) {
      reveal.update(
        to: TranscriptUpdate(utterance: utterance, stableText: text),
        at: Date().timeIntervalSinceReferenceDate)
    }
  }
}

private struct WordIndex: TextAttribute {
  var value: Int
  init(_ value: Int) { self.value = value }
}

private struct WordRenderer: TextRenderer {
  var reveal: TranscriptReveal
  var now: TimeInterval
  var quiet: Double

  func draw(layout: Text.Layout, in context: inout GraphicsContext) {
    for line in layout {
      for run in line {
        var word = context
        if let index = run[WordIndex.self]?.value {
          word.opacity = reveal.opacity(of: index, at: now, quiet: quiet)
        }
        word.draw(run)
      }
    }
  }
}

/// Ticks while words fade, then never again: a silent transcript costs nothing.
struct FadeSchedule: TimelineSchedule {
  var end: TimeInterval

  func entries(from start: Date, mode: Mode) -> [Date] {
    let now = start.timeIntervalSinceReferenceDate
    guard now < end else { return [start] }
    var entries = [start]
    while let last = entries.last, last.timeIntervalSinceReferenceDate < end {
      entries.append(start.addingTimeInterval(Double(entries.count) / 60))
    }
    return entries
  }
}

/// Shows the bottom of content that's taller than `height`, with its top edge fading out.
struct LastLines: ViewModifier {
  var height: CGFloat
  var fade: CGFloat
  @State private var isCut = false

  func body(content: Content) -> some View {
    BottomWindow(height: height) {
      content.onGeometryChange(for: Bool.self) {
        $0.size.height > height + 1
      } action: {
        isCut = $0
      }
    }
    .clipped()
    .mask {
      VStack(spacing: 0) {
        LinearGradient(
          colors: [.black.opacity(isCut ? 0.25 : 1), .black], startPoint: .top, endPoint: .bottom
        )
        .frame(height: fade)
        Rectangle()
      }
    }
  }
}

private struct BottomWindow: Layout {
  var height: CGFloat

  func sizeThatFits(
    proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) -> CGSize {
    guard let content = subviews.first else { return .zero }
    let size = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
    return CGSize(width: size.width, height: min(size.height, height))
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    subviews.first?.place(
      at: CGPoint(x: bounds.minX, y: bounds.maxY), anchor: .bottomLeading,
      proposal: ProposedViewSize(width: bounds.width, height: nil))
  }
}
