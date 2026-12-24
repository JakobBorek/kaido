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
  @State private var isHovering = false
  @State private var isCopied = false
  @Environment(\.barMetrics) private var metrics
  @Environment(\.displayPreferences) private var preferences

  private var limit: CGFloat { max(160, (NSScreen.main?.visibleFrame.height ?? 800) * 0.45) }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
    let isLive = model.liveWords != nil
    VStack(alignment: .leading, spacing: DesignTokens.Space.s) {
      if let words { userWords(words, isLive: isLive).transition(.opacity) }
      if let text {
        GrowsUpTo(height: limit) {
          ViewThatFits(in: .vertical) {
            AnswerText(text: text).fixedSize(horizontal: false, vertical: true)
            ScrollView { AnswerText(text: text).frame(maxWidth: .infinity, alignment: .leading) }
          }
        }
        .transition(.opacity)
      } else if !isLive, !status.isEmpty {
        WorkingLine(text: status).transition(.opacity)
      }
      if isHovering, text != nil { buttons.transition(.opacity) }
    }
    // One width for the whole conversation. It grows downwards only, however the words change.
    .frame(maxWidth: words == nil ? nil : .infinity, alignment: .leading)
    .font(Font(metrics.chipFont).leading(.standard))
    .foregroundStyle(.white.opacity(preferences.increaseContrast ? 1 : 0.94))
    .padding(.horizontal, DesignTokens.Space.m + 2)
    .padding(.vertical, words == nil ? DesignTokens.Space.s : DesignTokens.Space.m)
    .background(
      .black.opacity(preferences.reduceTransparency || preferences.increaseContrast ? 1 : 0.82),
      in: shape
    )
    .environment(\.colorScheme, .dark)
    .contentShape(shape)
    .onHover { isHovering = $0 }
    .onChange(of: text) { isCopied = false }
    // A new line makes room softly, without swinging past it.
    .animation(preferences.reduceMotion ? nil : .smooth(duration: 0.22), value: words)
    .animation(preferences.transition, value: text)
    .animation(preferences.transition, value: status)
    .animation(preferences.transition, value: isLive)
    .animation(preferences.transition, value: isHovering)
    .task(id: Reading(text: text, isHovering: isHovering, isLive: isLive)) {
      // Read, and out of the way again. Not while the pointer rests on it or someone is speaking.
      guard text != nil, !isHovering, !isLive, let time = model.speechTime else { return }
      do { try await Task.sleep(for: time) } catch { return }
      model.dismissSpeech()
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("\(AppIdentity.name) says")
  }

  private struct Reading: Equatable {
    var text: String?
    var isHovering: Bool
    var isLive: Bool
  }

  private func userWords(_ words: String, isLive: Bool) -> some View {
    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
    let accent = DesignTokens.Palette.skySignal.color
    return FlowingWords(text: words, utterance: model.state.steadyWords.utterance ?? 0)
      .lineLimit(isLive ? 8 : 4)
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

  private var buttons: some View {
    HStack(spacing: DesignTokens.Space.m) {
      Button(isCopied ? "Copied" : "Copy") {
        NSPasteboard.general.clearContents()
        isCopied = NSPasteboard.general.setString(text ?? "", forType: .string)
      }
      if model.state.problem != nil, model.state.question == nil {
        Button("Settings", action: model.actions.openSettings)
      } else if let task = model.state.replyTaskID {
        Button("Open in chat") { model.actions.openInChat(task) }
      }
      if model.state.question == nil { Button("Close") { model.dismissSpeech() } }
    }
    .buttonStyle(.plain).foregroundStyle(.white.opacity(0.62))
  }
}

/// "Thinking", with a light that runs through it, so it's clear that something is going on.
struct WorkingLine: View {
  var text: String
  @Environment(\.displayPreferences) private var preferences

  var body: some View {
    TimelineView(.animation(minimumInterval: 1 / 20, paused: preferences.reduceMotion)) { time in
      let phase =
        time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
      let glow = preferences.reduceMotion ? 1 : 0.55 + 0.45 * abs(cos(phase * .pi))
      Text(verbatim: text).opacity(glow)
    }
    .lineLimit(3)
    .fixedSize(horizontal: false, vertical: true)
    .contentTransition(.opacity)
    .accessibilityLabel("Status")
    .accessibilityValue(text)
    .accessibilityAddTraits(.updatesFrequently)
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
