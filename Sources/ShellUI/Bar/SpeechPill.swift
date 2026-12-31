import SwiftUI
import WingsuitCore

/// The conversation, in one black pill: what the user said, in a blue outline while they speak, and under it
/// what the app is doing and then what it says. It grows with the text and scrolls only when it would take
/// up half the screen.
struct SpeechPill: View {
  let model: BarModel
  /// The user's own words.
  var words: String?
  /// An answer, a question or a problem.
  var text: String?
  /// What's happening, until there's an answer.
  var status = ""
  /// When the pointer last moved over it.
  @State private var lastMove: MonotonicTime?
  @Environment(\.barMetrics) private var metrics
  @Environment(\.displayPreferences) private var preferences

  private var limit: CGFloat { max(160, (NSScreen.main?.visibleFrame.height ?? 800) * 0.45) }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
    let isDictating = model.state.isDictating
    let isLive = words != nil && (model.liveWords != nil || isDictating)
    let isOneLine = words == nil && text == nil && !model.lineActions.isEmpty
    VStack(alignment: .leading, spacing: DesignTokens.Space.s) {
      if let words { userWords(words, isLive: isLive).transition(.opacity) }
      if let text {
        GrowsUpTo(height: limit) {
          ViewThatFits(in: .vertical) {
            AnswerText(text: text).fixedSize(horizontal: false, vertical: true)
            ScrollView { AnswerText(text: text).frame(maxWidth: .infinity, alignment: .leading) }
          }
        }
        .transition(.asymmetric(insertion: .opacity, removal: .identity))
      }
      if !isLive, text == nil || model.showsLine, !model.doneSteps.isEmpty {
        DoneSteps(steps: model.doneSteps)
      }
      // Also under something it says on the way: the work goes on, and so does this line.
      if !isLive || isDictating, !status.isEmpty, text == nil || model.showsLine {
        HStack(spacing: DesignTokens.Space.s + 2) {
          WorkingLine(text: status, isMoving: model.isWorking)
          if words != nil || text != nil { Spacer(minLength: 0) }
          let actions = model.lineActions
          if !actions.isEmpty {
            HStack(spacing: DesignTokens.Space.xs) {
              ForEach(actions, id: \.self) { RoundAction(model: model, action: $0) }
            }
          }
        }
        .frame(minHeight: metrics.roundAction)
        // Gone at once. Fading out while the answer fades in, both lay on top of each other.
        .transition(.asymmetric(insertion: .opacity, removal: .identity))
      }
      // Only where there's something to do. An answer needs no buttons: it goes by itself, or with a click.
      if !isLive, needsSettings {
        Button("Open Settings", action: model.actions.openSettings)
          .buttonStyle(.plain).foregroundStyle(.white.opacity(0.7))
      }
    }
    // One width for the whole conversation. It grows downwards only, however the words change.
    .frame(maxWidth: words == nil ? nil : .infinity, alignment: .leading)
    .font(Font(metrics.chipFont).leading(.standard))
    .foregroundStyle(.white.opacity(preferences.increaseContrast ? 1 : 0.94))
    .padding(.leading, DesignTokens.Space.m + 2)
    // As much room beside the round button as above and below it.
    .padding(.trailing, isOneLine ? DesignTokens.Space.s - 1 : DesignTokens.Space.m + 2)
    .padding(.vertical, words == nil ? DesignTokens.Space.s - 1 : DesignTokens.Space.m)
    .background(
      .black.opacity(preferences.reduceTransparency || preferences.increaseContrast ? 1 : 0.82),
      in: shape
    )
    .environment(\.colorScheme, .dark)
    .contentShape(shape)
    .simultaneousGesture(TapGesture().onEnded { if canClose { model.dismissSpeech() } })
    // A new line makes room softly, without swinging past it.
    .animation(preferences.reduceMotion ? nil : .smooth(duration: 0.22), value: words)
    .animation(preferences.transition, value: text)
    .animation(preferences.transition, value: status)
    .animation(preferences.transition, value: isLive)
    // Somebody who moves the pointer over it is reading or about to click. A pointer that only lies there isn't.
    .onContinuousHover { phase in
      guard case .active = phase, lastMove.map({ .now() - $0 > .milliseconds(400) }) ?? true else {
        return
      }
      lastMove = .now()
    }
    .task(id: Reading(text: text, time: model.speechTime, lastMove: lastMove, isLive: isLive)) {
      // Read, and out of the way again. Not while someone is speaking.
      guard text != nil, !isLive, let time = model.speechTime else { return }
      do { try await Task.sleep(for: time) } catch { return }
      model.dismissSpeech()
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("\(AppIdentity.name) says")
  }

  private struct Reading: Equatable {
    var text: String?
    var time: Duration?
    var lastMove: MonotonicTime?
    var isLive: Bool
  }

  private func userWords(_ words: String, isLive: Bool) -> some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    let accent = DesignTokens.Palette.skySignal.color
    return Group {
      if words.isEmpty {
        HStack(spacing: 5) {
          TypingCursor()
          Text("Speak, I’m writing").foregroundStyle(.white.opacity(0.5))
        }
      } else {
        FlowingWords(
          text: words,
          // A dictation is one text, however many pauses it has.
          utterance: model.state.isDictating ? -1 : model.state.steadyWords.utterance ?? 0)
      }
    }
    .lineLimit(isLive ? 9 : 4)
    .fixedSize(horizontal: false, vertical: true)
    // Words are simply there. Letters that glide into place are what made it look like water.
    .transaction { $0.animation = nil }
    .frame(maxWidth: .infinity, alignment: .leading)
    .foregroundStyle(.white.opacity(isLive || preferences.increaseContrast ? 1 : 0.72))
    .padding(.horizontal, DesignTokens.Space.s + 2)
    .padding(.vertical, DesignTokens.Space.xs + 1)
    .background(accent.opacity(isLive ? 0.16 : 0.08), in: shape)
    .overlay { shape.strokeBorder(accent.opacity(isLive ? 1 : 0.4), lineWidth: isLive ? 1.5 : 1) }
    .contentShape(shape)
    .onTapGesture { model.correctHeard() }
    .help(model.state.heard == words ? "Click to correct what I heard" : words)
    .accessibilityLabel("You said")
    .accessibilityValue(words)
  }

  /// A question waits for its answer, and macOS for its password.
  private var canClose: Bool {
    text != nil && model.liveWords == nil && model.state.question == nil
      && !model.state.isWaitingForKeychain && !model.isWorking
  }

  private var needsSettings: Bool {
    model.state.question == nil && model.state.problem?.contains("Settings") == true
  }
}

/// Where the first word will be.
private struct TypingCursor: View {
  @State private var isLit = true
  @Environment(\.displayPreferences) private var preferences

  var body: some View {
    RoundedRectangle(cornerRadius: 1).fill(DesignTokens.Palette.skySignal.color)
      .frame(width: 2, height: 15).opacity(isLit ? 1 : 0.15)
      .onAppear {
        guard !preferences.reduceMotion else { return }
        withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) {
          isLit = false
        }
      }
      .accessibilityHidden(true)
  }
}

/// What has been done so far, the last three things. The one that's under way stands below in its own line.
private struct DoneSteps: View {
  var steps: [ShellState.Step]
  @Environment(\.displayPreferences) private var preferences

  var body: some View {
    VStack(alignment: .leading, spacing: 3) {
      ForEach(steps) { step in
        HStack(alignment: .firstTextBaseline, spacing: 7) {
          Image(systemName: step.isDone ? "checkmark" : "arrow.trianglehead.counterclockwise")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(
              step.isDone ? DesignTokens.Palette.skySignal.color : .white.opacity(0.5))
          Text(step.text).lineLimit(1).truncationMode(.tail)
        }
        .font(.callout).foregroundStyle(.white.opacity(preferences.increaseContrast ? 0.9 : 0.62))
        .transition(preferences.reduceMotion ? .identity : .opacity.combined(with: .offset(y: 6)))
      }
    }
    .animation(preferences.reduceMotion ? nil : .smooth(duration: 0.24), value: steps)
    .accessibilityElement(children: .combine)
    .accessibilityLabel("Done so far")
  }
}

/// What's going on, in a few words that change with every step. While something moves, a light runs through them from
/// left to right. The next words push the last ones up and out.
struct WorkingLine: View {
  var text: String
  var isMoving = true
  @State private var line = CalmLine()
  @Environment(\.displayPreferences) private var preferences

  var body: some View {
    let shown = line.text ?? text
    ZStack(alignment: .leading) {
      Glimmer(text: shown, isMoving: isMoving && !preferences.reduceMotion)
        .fontWeight(.medium)
        .lineLimit(isMoving ? 1 : 3)
        .fixedSize(horizontal: false, vertical: true)
        .id(shown)
        .transition(roll)
    }
    .clipped()
    .animation(preferences.reduceMotion ? nil : .smooth(duration: 0.24), value: shown)
    .task(id: text) {
      let wait = line.wait(for: text, at: .now())
      if wait > .zero { do { try await Task.sleep(for: wait) } catch { return } }
      line.show(text, at: .now())
    }
    .accessibilityElement()
    .accessibilityLabel("Status")
    .accessibilityValue(text)
    .accessibilityAddTraits(.updatesFrequently)
  }

  private var roll: AnyTransition {
    preferences.reduceMotion
      ? .identity
      : .asymmetric(
        insertion: .offset(y: 11).combined(with: .opacity),
        removal: .offset(y: -11).combined(with: .opacity))
  }
}

/// Some steps take a tenth of a second. Each line stays long enough to be read, and what's newest by then comes next.
struct CalmLine: Equatable {
  static let least = Duration.milliseconds(520)
  private(set) var text: String?
  private var shownAt = MonotonicTime(nanoseconds: 0)

  func wait(for new: String, at now: MonotonicTime) -> Duration {
    guard let text, text != new else { return .zero }
    return max(.zero, Self.least - (now - shownAt))
  }

  mutating func show(_ new: String, at now: MonotonicTime) {
    guard new != text else { return }
    (text, shownAt) = (new, now)
  }
}

/// Text with a band of light that runs through it from left to right, again and again.
struct Glimmer: View {
  var text: String
  var isMoving: Bool
  /// For pictures: where the light is, 0 to 1.
  var fixed: Double?

  static let period = 1.7

  var body: some View {
    if isMoving {
      TimelineView(.animation(minimumInterval: 1 / 30, paused: fixed != nil)) { time in
        let seconds = time.date.timeIntervalSinceReferenceDate
        words(at: fixed ?? seconds.truncatingRemainder(dividingBy: Self.period) / Self.period)
      }
    } else {
      Text(verbatim: text)
    }
  }

  private func words(at time: Double) -> some View {
    // From before the first letter to behind the last, with a short pause outside.
    let center = -0.45 + 1.9 * time
    return Text(verbatim: text).foregroundStyle(
      LinearGradient(
        stops: [
          .init(color: .white.opacity(0.55), location: 0),
          .init(color: .white, location: 0.5),
          .init(color: .white.opacity(0.55), location: 1),
        ],
        startPoint: UnitPoint(x: center - 0.4, y: 0.5), endPoint: UnitPoint(x: center + 0.4, y: 0.5)
      ))
  }
}

/// The white round button at the end of the line. It pauses, and then the same button goes on.
struct RoundAction: View {
  let model: BarModel
  var action: BarFocus
  @State private var isHovering = false
  @Environment(\.barMetrics) private var metrics
  @Environment(\.displayPreferences) private var preferences

  var body: some View {
    let size = metrics.roundAction
    // Dropping a paused task is there, but it isn't what the eye should land on.
    let isQuiet = action == .stop
    Button {
      model.press(action)
    } label: {
      Image(systemName: symbol)
        .font(.system(size: size * (isQuiet ? 0.42 : 0.4), weight: .heavy))
        .foregroundStyle(isQuiet ? .white.opacity(isHovering ? 1 : 0.65) : .black)
        .frame(width: size, height: size)
        .background(.white.opacity(isQuiet ? (isHovering ? 0.22 : 0) : 1), in: .circle)
        .contentShape(.circle)
        .scaleEffect(isHovering && !isQuiet && !preferences.reduceMotion ? 1.08 : 1)
    }
    .buttonStyle(.plain)
    .focusable(false)
    .overlay { FocusRing(shape: .circle, isOn: model.focusedControl == action) }
    .onHover { isHovering = $0 }
    .animation(.easeOut(duration: 0.12), value: isHovering)
    .help(help)
    .accessibilityLabel(label)
  }

  private var symbol: String {
    switch action {
    case .resume: "play.fill"
    case .stop: "xmark"
    default: "stop.fill"
    }
  }

  private var label: String {
    switch action {
    case .resume: "Continue"
    case .stop: "Drop it"
    default: "Pause"
    }
  }

  private var help: String {
    switch action {
    case .resume: "Go on"
    case .stop: "Forget about it"
    default: "Pause. Esc twice stops everything"
    }
  }
}

/// As tall as its content, but never taller than `height`. A frame with a maximum height would always take
/// all of it.
struct GrowsUpTo: Layout {
  var height: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    guard let content = subviews.first else { return .zero }
    let ideal = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
    return CGSize(width: ideal.width, height: min(ideal.height, height))
  }

  func placeSubviews(
    in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
  ) {
    // Half a point more, so rounding never makes a text that fits scroll.
    let size = ProposedViewSize(width: bounds.width, height: bounds.height + 0.5)
    subviews.first?.place(at: bounds.origin, proposal: size)
  }
}

/// Files dropped on the bar, in words for the model.
enum DroppedFiles {
  static func words(for urls: [URL], isAnswer: Bool) -> String? {
    let paths = urls.filter(\.isFileURL).map { $0.path(percentEncoded: false) }
    guard !paths.isEmpty else { return nil }
    let list = paths.joined(separator: ", ")
    if isAnswer { return (paths.count == 1 ? "Use this file: " : "Use these files: ") + list }
    return "I'm giving you \(paths.count == 1 ? "this file" : "these files"): \(list)"
  }
}
