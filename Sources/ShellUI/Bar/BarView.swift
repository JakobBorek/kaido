import SwiftUI
import WingsuitCore

/// A small icon with one quiet line below it. The field, the chips and the cards join when needed.
struct BarView: View {
  let model: BarModel
  var width: CGFloat = DesignTokens.Size.barWidth
  /// Fixed display options for the gallery. Nil follows the system.
  var preferences: DisplayPreferences?
  var typeSize: DynamicTypeSize?
  /// For the gallery: as if the pointer were on the bar.
  var isHovered = false
  @Environment(\.dynamicTypeSize) private var systemTypeSize

  var body: some View {
    BarGroup(model: model, width: width, isHovering: isHovered)
      .padding(model.state.opensUp ? .bottom : .top, BarMetrics.shadowRoom)
      .padding(.horizontal, BarMetrics.shadowRoom)
      .frame(
        maxWidth: .infinity, maxHeight: .infinity, alignment: model.state.opensUp ? .bottom : .top
      )
      .modifier(BarEnvironment(fixed: preferences))
      .environment(\.dynamicTypeSize, typeSize ?? systemTypeSize)
  }
}

private struct BarGroup: View {
  let model: BarModel
  var width: CGFloat
  @State var isHovering = false
  /// A file is being held over the bar.
  @State private var isTargeted = false
  @Environment(\.displayPreferences) private var preferences
  @Environment(\.barMetrics) private var metrics

  var body: some View {
    let state = model.state
    let status = model.whisper
    let isCompact = !model.showsField
    let chips = model.chips
    let projects = state.projects.filter { !$0.phase.isOver }
    // Pieces only flow together when they touch, on their way out of the pill.
    GlassEffectContainer(spacing: BarMetrics.gap / 2) {
      UnderTheDrop(lean: lean, width: width, spacing: BarMetrics.gap) {
        // The same pieces in the other order, so nothing starts anew when the bar moves down.
        ForEach(state.opensUp ? Piece.allCases.reversed() : Piece.allCases, id: \.self) { piece in
          switch piece {
          case .pill:
            // Around the icon alone it's as wide as the icon. The buttons lie beside it and count for nothing, so
            // whatever comes and goes, nothing else moves.
            BarPill(model: model, isHovering: $isHovering).frame(width: isCompact ? nil : width)
              .scaleEffect(isTargeted ? 1.12 : 1).animation(
                preferences.transition, value: isTargeted
              )
              .zIndex(3)
              .layoutValue(key: UnderTheDrop.Reach.self, value: isCompact ? UnderTheDrop.reach : 0)
          case .status:
            if model.speech != nil || model.userWords != nil || model.showsLine {
              SpeechPill(model: model, words: model.userWords, text: model.speech, status: status)
                .layoutValue(key: UnderTheDrop.Reach.self, value: UnderTheDrop.reach)
                .layoutValue(key: UnderTheDrop.Limit.self, value: 420)
                .modifier(DragsBar(model: model)).transition(emerge).zIndex(2)
            } else if !status.isEmpty {
              StatusLine(text: status)
                .onTapGesture { model.correctHeard() }
                .help(state.heard == nil ? status : "Click to correct what I heard")
                .layoutValue(key: UnderTheDrop.Reach.self, value: UnderTheDrop.reach)
                .layoutValue(key: UnderTheDrop.Limit.self, value: 340)
                .modifier(DragsBar(model: model)).transition(emerge).zIndex(2)
            }
          case .chips:
            if !chips.isEmpty || !projects.isEmpty || !state.countdowns.isEmpty {
              TaskChips(
                model: model, chips: chips, projects: projects, countdowns: state.countdowns
              )
              .modifier(DragsBar(model: model)).transition(emerge).zIndex(1)
            }
          case .cards: CardStack(state: state, actions: model.actions)
          }
        }
      }
      .frame(width: width)
      .dropDestination(for: URL.self) { files, _ in
        model.drop(files)
      } isTargeted: {
        isTargeted = $0
      }
      .onGeometryChange(for: CGFloat.self, of: \.size.height) { model.height = $0 }
      .task(id: model.passingResult) {
        guard let id = model.passingResult else { return }
        do { try await Task.sleep(for: .seconds(4.5)) } catch { return }
        model.resultWasSeen(id)
      }
    }
    .shadow(
      color: DesignTokens.Palette.shadow.color, radius: DesignTokens.Shadow.radius,
      y: DesignTokens.Shadow.y
    )
    .animation(preferences.transition, value: status.isEmpty)
    .animation(preferences.transition, value: model.speech == nil)
    // The box for a dictation is there with the word, not a third of a second behind it.
    .animation(
      state.isDictating ? .easeOut(duration: 0.1) : preferences.transition,
      value: model.userWords == nil
    )
    .animation(preferences.transition, value: model.showsLine)
    .animation(preferences.transition, value: isCompact)
    .animation(preferences.transition, value: chips.map(\.id))
    .animation(preferences.transition, value: projects.map(\.id))
    .animation(preferences.transition, value: state.countdowns.map(\.id))
  }

  /// From the bar outwards.
  private enum Piece: CaseIterable { case pill, status, chips, cards }

  /// Beside the middle only as far as the edge of the display needs it.
  private var lean: CGFloat {
    let edge = (width - metrics.barHeight) / 2
    return switch model.state.side {
    case _ where model.state.lean != nil: model.state.lean ?? 0
    case .topLeft: -edge
    case .topCenter: 0
    case .topRight: edge
    }
  }

  /// Out of the pill, because that's where these belong.
  private var emerge: AnyTransition {
    preferences.reduceMotion
      ? .opacity
      : .move(edge: model.state.opensUp ? .bottom : .top).combined(with: .opacity)
        .combined(with: .scale(scale: 0.9, anchor: model.state.opensUp ? .bottom : .top))
  }
}

/// One under the other, and all of it in the middle under the drop, wherever that is. Only what would leave the display moves aside,
/// and only as far as it has to.
struct UnderTheDrop: Layout {
  /// How far the drop is beside the middle.
  var lean: CGFloat
  var width: CGFloat
  var spacing: CGFloat

  /// How far something may reach over the edge of the field's space, towards the edge of the display.
  struct Reach: LayoutValueKey { static let defaultValue: CGFloat = 0 }
  struct Limit: LayoutValueKey { static let defaultValue = CGFloat.infinity }
  static let reach = DesignTokens.Size.barMargin - DesignTokens.Space.xs

  static func shift(lean: CGFloat, width: CGFloat, in space: CGFloat, reach: CGFloat) -> CGFloat {
    let most = max(0, (space - width) / 2 + reach)
    return min(max(lean, -most), most)
  }

  private func size(of view: LayoutSubview) -> CGSize {
    view.sizeThatFits(ProposedViewSize(width: min(width, view[Limit.self]), height: nil))
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let heights = subviews.map { size(of: $0).height }
    return CGSize(
      width: width, height: heights.reduce(0, +) + spacing * CGFloat(max(0, heights.count - 1)))
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    var y = bounds.minY
    for view in subviews {
      let size = size(of: view)
      let shift = Self.shift(lean: lean, width: size.width, in: width, reach: view[Reach.self])
      view.place(
        at: CGPoint(x: bounds.midX + shift, y: y), anchor: .top, proposal: ProposedViewSize(size))
      y += size.height + spacing
    }
  }
}

/// Only the icon while nobody types. The pointer brings out the buttons, and typing brings out the field,
/// which grows downward to four lines.
struct BarPill: View {
  let model: BarModel
  @Binding var isHovering: Bool
  @Environment(\.displayPreferences) private var preferences
  @Environment(\.barMetrics) private var metrics

  /// What `count` buttons take up on one side of the icon.
  static func room(for count: Int, _ metrics: BarMetrics) -> CGFloat {
    guard count > 0 else { return 0 }
    return DesignTokens.Space.s + CGFloat(count) * metrics.hitTarget
      + CGFloat(count - 1) * DesignTokens.Space.xs
  }

  var body: some View {
    let state = model.state
    let isCompact = !model.showsField
    let isOpen = isCompact && isHovering
    PillRow(open: isOpen ? 1 : 0, model: model, isHovering: isHovering, recordingDot: recordingDot)
      .modifier(LastingHover(isHovering: $isHovering))
      .modifier(DragsBar(model: model))
      .animation(Self.opening(preferences), value: isOpen)
      .animation(preferences.transition, value: model.fieldContent)
      .animation(preferences.transition, value: state.draft)
      .animation(preferences.transition, value: isCompact ? nil : state.transcript?.text)
      .animation(preferences.transition, value: state.isRecording)
  }

  /// Without a bounce: a spring that swings past the end made the whole bar wobble.
  private static func opening(_ preferences: DisplayPreferences) -> Animation {
    .smooth(duration: preferences.reduceMotion ? 0.12 : 0.24)
  }

  @ViewBuilder private var recordingDot: some View {
    if model.state.isRecording {
      Circle().fill(DesignTokens.Palette.recordingRed.color)
        .frame(width: BarMetrics.recordingDot, height: BarMetrics.recordingDot)
        .padding(2).background(Color(nsColor: .windowBackgroundColor), in: .circle)
        // On the ring around the drop.
        .offset(x: -1, y: 1)
        .transition(
          preferences.reduceMotion ? AnyTransition.opacity : .scale.combined(with: .opacity)
        )
        .help("Learning is recording")
    }
  }
}

/// The pill and what's in it. How far it's open is one number, and every place follows from it. With several animations
/// that had to cancel each other out, the drop went to the side and back each time the buttons came.
struct PillRow<Dot: View>: View, Animatable {
  /// 0 is the drop alone, 1 with the buttons on both sides.
  var open: Double
  let model: BarModel
  let isHovering: Bool
  let recordingDot: Dot
  @Environment(\.barMetrics) private var metrics

  nonisolated var animatableData: Double {
    get { open }
    set { open = newValue }
  }

  var body: some View {
    let isCompact = !model.showsField
    let sides = model.compactButtons
    let before = isCompact ? BarPill.room(for: sides.leading.count, metrics) * open : 0
    let after = isCompact ? BarPill.room(for: sides.trailing.count, metrics) * open : 0
    let shape = RoundedRectangle(
      cornerRadius: min(DesignTokens.Radius.bar, metrics.barHeight / 2), style: .continuous)
    // Everything stays level with the first line while the pill grows.
    HStack(alignment: .top, spacing: 0) {
      side(sides.leading, width: before, alignment: .trailing)
      icon(isCompact: isCompact)
      BarField(model: model)
        .padding(.vertical, metrics.textInset)
        .padding(.leading, isCompact ? 0 : DesignTokens.Space.s)
        .padding(.trailing, isCompact ? 0 : DesignTokens.Space.s)
        // It keeps its place in the window, so it can take the keyboard at any moment.
        .frame(width: isCompact ? 0 : nil, height: isCompact ? metrics.barHeight : nil)
        .clipped()
        .opacity(isCompact ? 0 : 1)
        .accessibilityHidden(isCompact)
      if isCompact {
        side(sides.trailing, width: after, alignment: .leading)
      } else {
        BarButtons(model: model, controls: BarButtons.besideField).frame(height: metrics.barHeight)
          .padding(.trailing, DesignTokens.Space.s).transition(.opacity)
      }
    }
    .contentShape(shape)
    .onTapGesture { if isCompact { model.pressIcon() } else { model.beginTyping() } }
    .barSurface(shape)
    // As much to the left as there is before the drop, so the drop itself stays.
    .offset(x: -before)
    // For everything around it, it's never wider than the drop.
    .frame(width: isCompact ? metrics.barHeight : nil, alignment: .leading)
  }

  private func side(_ controls: [BarFocus], width: Double, alignment: Alignment) -> some View {
    BarButtons(model: model, controls: controls).fixedSize()
      .padding(alignment == .trailing ? .leading : .trailing, DesignTokens.Space.s)
      .frame(width: width, height: metrics.barHeight, alignment: alignment)
      .clipped()
      // There when the pill has made room, gone before it closes.
      .opacity(max(0, open * 1.6 - 0.6))
      .allowsHitTesting(open > 0.6)
      .accessibilityHidden(open < 0.5)
  }

  private func icon(isCompact: Bool) -> some View {
    ListeningOrb(state: model.state, size: metrics.orb)
      // As wide as it's high, so the ring around the drop is the same everywhere.
      .frame(width: metrics.barHeight, height: metrics.barHeight)
      .overlay {
        if isCompact {
          MicrophoneBadge(state: model.state, isHovering: isHovering, size: metrics.orb)
        }
      }
      .overlay { Color.clear.contentShape(.rect).onTapGesture { model.pressIcon() } }
      .overlay(alignment: .topTrailing) { recordingDot }
      .accessibilityElement()
      .accessibilityLabel("\(AppIdentity.name)")
      .accessibilityValue(model.state.isRecording ? "\(phaseName), recording" : phaseName)
      .accessibilityHint(model.iconHelp)
      .accessibilityAction { model.pressIcon() }
      .help(model.iconHelp)
  }

  private var phaseName: String {
    switch model.state.phase {
    case .idle: "Ready"
    case .listening: "Listening"
    case .thinking: "Thinking"
    case .acting: "Acting"
    case .paused: "Paused"
    case .needsReview: "Needs your approval"
    }
  }
}

/// The microphone on the drop: for a moment when it's switched, and for as long as the pointer is there. A click on
/// the drop switches it, so this is the picture of what the click is about.
struct MicrophoneBadge: View {
  var state: ShellState
  var isHovering: Bool
  var size: CGFloat
  /// Just switched, by whatever way.
  @State private var isNews = false
  @Environment(\.displayPreferences) private var preferences

  static func symbol(_ state: ShellState) -> String {
    state.isListening && !state.showsMuted ? "mic.fill" : "mic.slash.fill"
  }

  var body: some View {
    // Muted, it stays red: nobody should talk to a microphone that's off.
    let isMuted = state.isListening && state.showsMuted
    let isShown = isHovering || isNews || isMuted
    ZStack {
      Circle()
        .fill(isMuted ? DesignTokens.Palette.recordingRed.color : .black.opacity(0.42))
        .frame(width: size * 0.82, height: size * 0.82)
      Image(systemName: Self.symbol(state))
        .font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(.white)
        .contentTransition(preferences.reduceMotion ? .opacity : .symbolEffect(.replace))
        .symbolEffect(
          .bounce, options: .nonRepeating,
          value: preferences.reduceMotion ? false : state.showsMuted)
    }
    .scaleEffect(isShown || preferences.reduceMotion ? 1 : 0.6)
    .opacity(isShown ? 1 : 0)
    .animation(
      preferences.reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.28, bounce: 0.35),
      value: isShown
    )
    .animation(.easeOut(duration: 0.1), value: state.showsMuted)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
    .onChange(of: state.showsMuted) { isNews = true }
    .task(id: isNews ? "\(state.showsMuted)" : "") {
      guard isNews else { return }
      do { try await Task.sleep(for: .milliseconds(1100)) } catch { return }
      isNews = false
    }
  }
}

/// Hovering that starts at once and ends a moment later, so the small gap between two pieces, or a piece that
/// changes under the pointer, doesn't make anything flicker.
struct LastingHover: ViewModifier {
  @Binding var isHovering: Bool
  /// Nil until the pointer has been there.
  @State private var isInside: Bool?

  func body(content: Content) -> some View {
    content
      .onHover { inside in
        isInside = inside
        if inside { isHovering = true }
      }
      .task(id: isInside) {
        guard isInside == false, isHovering else { return }
        do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
        isHovering = false
      }
  }
}

/// The middle of the pill: placeholder, typed text or live speech.
struct BarField: View {
  let model: BarModel
  @Environment(\.barMetrics) private var metrics

  var body: some View {
    let state = model.state
    let content = model.fieldContent
    ZStack(alignment: .topLeading) {
      if content == .placeholder {
        Text(verbatim: state.question == nil ? BarWords.placeholder : BarWords.answerPlaceholder)
          .font(Font(metrics.fieldFont))
          .lineHeight(.exact(points: metrics.lineHeight))
          .foregroundStyle(.quiet)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
          .transition(.opacity)
      }
      if content == .transcript, let update = state.transcript {
        LiveTranscript(update: update, metrics: metrics).transition(.opacity)
      }
      // Always there, so it can take the keyboard at any moment.
      DraftField(model: model, text: state.draft, metrics: metrics)
        .frame(maxHeight: content == .transcript ? metrics.lineHeight : nil, alignment: .top)
        .opacity(content == .transcript ? 0 : 1)
        .accessibilityHidden(content == .transcript)
    }
    .pointerStyle(.horizontalText)
  }
}

/// One short line on a small dark capsule. New text cross-fades.
struct StatusLine: View {
  var text: String
  @Environment(\.barMetrics) private var metrics
  @Environment(\.displayPreferences) private var preferences

  var body: some View {
    ZStack {
      Text(verbatim: text)
        .font(Font(metrics.statusFont).monospacedDigit())
        .lineLimit(3)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(.white.opacity(preferences.increaseContrast ? 1 : 0.92))
        .id(text)
        .transition(.opacity)
    }
    .padding(.horizontal, DesignTokens.Space.s)
    .padding(.vertical, DesignTokens.Space.xs + 1)
    .background(
      .black.opacity(preferences.reduceTransparency || preferences.increaseContrast ? 1 : 0.74),
      in: .rect(cornerRadius: 12, style: .continuous)
    )
    .animation(DesignTokens.Motion.statusCrossFade, value: text)
    .accessibilityElement()
    .accessibilityLabel("Status")
    .accessibilityValue(text)
    .accessibilityAddTraits(.updatesFrequently)
  }
}

/// The drop with the voice. On its own, because the microphone reports sixty times a second and nothing else in
/// the bar has to be worked out anew for that.
private struct ListeningOrb: View {
  var state: ShellState
  var size: CGFloat

  var body: some View {
    OrbView(
      phase: state.phase, isMuted: state.isListening && state.showsMuted,
      level: Double(state.micLevel), pitch: Double(state.micPitch), isActive: state.isVisible,
      size: size)
  }
}

/// Moves the whole bar when it's dragged. A press on a button that turns into a drag doesn't click.
struct DragsBar: ViewModifier {
  let model: BarModel

  func body(content: Content) -> some View {
    content.highPriorityGesture(
      DragGesture(minimumDistance: 4)
        .onChanged { _ in model.host?.dragMoved() }
        .onEnded { _ in model.host?.dragEnded() })
  }
}
