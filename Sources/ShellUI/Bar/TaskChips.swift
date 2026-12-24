import AppKit
import SwiftUI
import WingsuitCore

/// What a chip's ring shows. Each has its own shape too, so colour is never the only signal.
enum ChipProgress: Equatable {
  case working, waiting, paused, review

  init(_ state: TaskState) {
    switch state {
    case .thinking, .acting: self = .working
    case .queued, .finished, .stopped, .failed: self = .waiting
    case .paused: self = .paused
    case .needsReview: self = .review
    }
  }

  var words: String {
    switch self {
    case .working: "Working"
    case .waiting: "Waiting"
    case .paused: "Paused"
    case .review: "Needs your approval"
    }
  }
}

/// One chip per unfinished task. A click focuses the task.
struct TaskChips: View {
  let model: BarModel
  var chips: [TaskSnapshot]
  @Environment(\.displayPreferences) private var preferences

  var body: some View {
    CenteredRows(spacing: BarMetrics.gap) {
      ForEach(chips) { task in
        TaskChip(
          model: model, task: task, isFocused: model.state.focusedTask?.id == task.id,
          isActive: model.state.isVisible
        )
        .transition(
          preferences.reduceMotion
            ? AnyTransition.opacity
            : .opacity.combined(with: .scale(scale: 0.85, anchor: .top)))
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Tasks")
  }
}

struct TaskChip: View {
  let model: BarModel
  var task: TaskSnapshot
  var isFocused: Bool
  var isActive: Bool
  @State private var icon: NSImage?
  @State private var isHovering = false
  @Environment(\.barMetrics) private var metrics

  var body: some View {
    let progress = ChipProgress(task.state)
    Button {
      model.press(.chip(task.id))
    } label: {
      HStack(spacing: BarMetrics.gap) {
        appIcon.frame(width: metrics.chipIcon, height: metrics.chipIcon)
        Text(verbatim: Self.shortTitle(task.title))
          .font(Font(metrics.chipFont))
          .lineLimit(1)
          .foregroundStyle(
            isFocused || isHovering ? AnyShapeStyle(.primary) : AnyShapeStyle(.quiet))
        ProgressRing(progress: progress, isActive: isActive)
          .frame(width: metrics.chipRing, height: metrics.chipRing)
      }
      .padding(.leading, DesignTokens.Space.s)
      .padding(.trailing, DesignTokens.Space.s)
      .frame(height: metrics.chipHeight)
      .contentShape(.capsule)
    }
    .buttonStyle(.plain)
    .focusable(false)
    .overlay {
      Capsule().strokeBorder(DesignTokens.Palette.skySignal.color, lineWidth: 1.5)
        .opacity(isFocused ? 1 : 0)
        .allowsHitTesting(false)
    }
    .overlay {
      FocusRing(shape: .capsule, isOn: model.focusedControl == .chip(task.id)).padding(3)
    }
    .barSurface(.capsule)
    .onHover { isHovering = $0 }
    .help(task.request)
    .task(id: task.app?.bundleID) { icon = AppIcons.icon(for: task.app?.bundleID) }
    .accessibilityLabel(Text(verbatim: task.title))
    .accessibilityValue(Text(verbatim: spokenState(progress)))
    .accessibilityHint("Shows this task in the bar")
    .accessibilityAddTraits(isFocused ? .isSelected : [])
  }

  @ViewBuilder private var appIcon: some View {
    if let icon {
      Image(nsImage: icon).resizable().interpolation(.high)
    } else {
      Image(systemName: "macwindow").resizable().scaledToFit().foregroundStyle(.quiet).padding(1)
    }
  }

  private func spokenState(_ progress: ChipProgress) -> String {
    [task.app?.name, progress.words].compactMap { $0 }.joined(separator: ", ")
  }

  /// Three words at most, however long the title is.
  nonisolated static func shortTitle(_ title: String) -> String {
    let words = title.split(whereSeparator: \.isWhitespace)
    guard words.count > 3 else { return words.joined(separator: " ") }
    return words.prefix(3).joined(separator: " ") + "…"
  }
}

/// A 14-point ring: an arc going round while working, still otherwise.
struct ProgressRing: View {
  var progress: ChipProgress
  var isActive: Bool
  @Environment(\.displayPreferences) private var preferences

  var body: some View {
    GeometryReader { geometry in
      let line = geometry.size.width / 7
      ZStack {
        Circle().stroke(track, lineWidth: line).padding(line / 2)
        switch progress {
        case .working: spinner(line)
        case .waiting: EmptyView()
        case .paused:
          Image(systemName: "pause.fill").font(.system(size: line * 3)).foregroundStyle(.primary)
        case .review:
          Image(systemName: "exclamationmark").font(.system(size: line * 4, weight: .heavy))
            .foregroundStyle(.primary)
        }
      }
    }
    .accessibilityHidden(true)
  }

  private var track: AnyShapeStyle {
    switch progress {
    case .review: AnyShapeStyle(DesignTokens.Palette.reviewAmber.color)
    case .paused: AnyShapeStyle(.primary.opacity(0.45))
    case .working, .waiting: AnyShapeStyle(.primary.opacity(0.2))
    }
  }

  private func spinner(_ line: CGFloat) -> some View {
    TimelineView(.animation(paused: !isActive || preferences.reduceMotion)) { timeline in
      let turns = timeline.date.timeIntervalSinceReferenceDate / 1.1
      Circle().trim(from: 0, to: 0.3)
        .stroke(
          DesignTokens.Palette.skySignal.color, style: StrokeStyle(lineWidth: line, lineCap: .round)
        )
        .padding(line / 2)
        .rotationEffect(
          .degrees(preferences.reduceMotion ? -90 : turns.truncatingRemainder(dividingBy: 1) * 360))
    }
  }
}

/// App icons by bundle ID, looked up once.
@MainActor
enum AppIcons {
  private static var cache: [String: NSImage] = [:]

  static func icon(for bundleID: String?) -> NSImage? {
    guard let bundleID else { return nil }
    if let known = cache[bundleID] { return known }
    guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
      return nil
    }
    let icon = NSWorkspace.shared.icon(forFile: app.path)
    cache[bundleID] = icon
    return icon
  }
}

/// Lays out left to right in as many centred rows as it takes.
struct CenteredRows: Layout {
  var spacing: CGFloat

  func sizeThatFits(
    proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) -> CGSize {
    let sizes = sizes(of: subviews, width: proposal.width)
    let rows = Self.rows(of: sizes, width: proposal.width ?? .infinity, spacing: spacing)
    return CGSize(
      width: rows.map(\.width).max() ?? 0,
      height: rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0)))
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    let sizes = sizes(of: subviews, width: bounds.width)
    var y = bounds.minY
    for row in Self.rows(of: sizes, width: bounds.width, spacing: spacing) {
      var x = bounds.midX - row.width / 2
      for index in row.items {
        subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sizes[index]))
        x += sizes[index].width + spacing
      }
      y += row.height + spacing
    }
  }

  private func sizes(of subviews: Subviews, width: CGFloat?) -> [CGSize] {
    subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
  }

  struct Row: Equatable {
    var items: [Int] = []
    var width: CGFloat = 0
    var height: CGFloat = 0
  }

  static func rows(of sizes: [CGSize], width: CGFloat, spacing: CGFloat) -> [Row] {
    var rows: [Row] = []
    for (index, size) in sizes.enumerated() {
      if var row = rows.last, row.width + spacing + size.width <= width + 0.5 {
        row.items.append(index)
        row.width += spacing + size.width
        row.height = max(row.height, size.height)
        rows[rows.count - 1] = row
      } else {
        rows.append(Row(items: [index], width: size.width, height: size.height))
      }
    }
    return rows
  }
}
