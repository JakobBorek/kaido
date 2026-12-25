import SwiftUI
import WingsuitCore

struct OnboardingView: View {
  var model: OnboardingModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    HStack(spacing: 0) {
      StepRail(model: model)
      VStack(spacing: 0) {
        page
        footer
      }
      .frame(maxWidth: .infinity)
    }
    .background { OnboardingBackground().flipsForRightToLeftLayoutDirection(true) }
    .ignoresSafeArea()
    .setupTextSize()
    .environment(\.openSetupLink) { model.services.open($0) }
    .animation(DesignTokens.Motion.transition(reduceMotion: reduceMotion), value: model.step)
    .onChange(of: model.step) { _, step in
      AccessibilityNotification.Announcement(StepPage.headline(step, model)).post()
    }
  }

  private var page: some View {
    GeometryReader { space in
      ScrollView {
        StepPage(model: model)
          .padding(.horizontal, DesignTokens.Space.xxl)
          .padding(.top, 36)
          .padding(.bottom, DesignTokens.Space.m)
          .frame(maxWidth: .infinity, minHeight: space.size.height)
          .id(model.step)
          .transition(transition)
      }
      .scrollBounceBehavior(.basedOnSize)
      .scrollIndicators(.automatic)
    }
    .clipped()
  }

  private var transition: AnyTransition {
    guard !reduceMotion else { return .opacity }
    let distance = model.isGoingBack ? -24.0 : 24
    return .asymmetric(
      insertion: .opacity.combined(with: .offset(x: distance)),
      removal: .opacity.combined(with: .offset(x: -distance)))
  }

  @ViewBuilder private var back: some View {
    if model.step != .welcome {
      Button("Back") { model.back() }.disabled(!model.canGoBack)
    }
  }

  private var footer: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: DesignTokens.Space.s) {
        back
        Spacer(minLength: DesignTokens.Space.s)
        StepButtons(model: model)
      }
      // Large text needs a second row.
      VStack(alignment: .trailing, spacing: DesignTokens.Space.s) {
        HStack(spacing: DesignTokens.Space.s) { StepButtons(model: model) }
        back.frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .controlSize(.large)
    .padding(.horizontal, DesignTokens.Space.xl)
    .padding(.vertical, DesignTokens.Space.l)
  }
}

/// A quiet window colour with a hint of light behind the picture.
private struct OnboardingBackground: View {
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  var body: some View {
    ZStack {
      Color(nsColor: .windowBackgroundColor)
      if !reduceTransparency {
        RadialGradient(
          colors: [DesignTokens.Palette.skySignal.opacity(0.16).color, .clear],
          center: UnitPoint(x: 0.64, y: 0.22), startRadius: 0, endRadius: 320)
        RadialGradient(
          colors: [DesignTokens.Palette.skySignal.opacity(0.10).color, .clear],
          center: UnitPoint(x: 0.02, y: 0.9), startRadius: 0, endRadius: 280)
      }
    }
  }
}

/// The list of steps on the left. Steps already seen can be opened again.
struct StepRail: View {
  static let width = 200.0
  var model: OnboardingModel

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 2) {
        ForEach(model.steps) { step in
          StepRow(
            step: step, title: model.title(of: step), isCurrent: step == model.step,
            isDone: isDone(step),
            isMissing: isSkipped(step), canVisit: model.canVisit(step)
          ) { model.visit(step) }
        }
      }
      .padding(DesignTokens.Space.s)
      .padding(.top, 34)
    }
    .scrollBounceBehavior(.basedOnSize)
    .scrollIndicators(.never)
    .frame(maxHeight: .infinity)
    .safeAreaInset(edge: .bottom) {
      if let progress = model.downloads.activeProgress, model.step != .download {
        VStack(alignment: .leading, spacing: DesignTokens.Space.xs) {
          Text("Downloading the model").setupFont(.caption).foregroundStyle(.secondary)
          ProgressView(value: progress.fraction).controlSize(.small)
        }
        .padding(DesignTokens.Space.m)
        .accessibilityElement(children: .combine)
      }
    }
    .frame(width: Self.width)
    .glassEffect(.regular, in: .rect(cornerRadius: DesignTokens.Radius.card, style: .continuous))
    .padding(DesignTokens.Space.s)
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Steps")
  }

  private func isDone(_ step: OnboardingStep) -> Bool {
    guard step.rawValue <= model.furthest.rawValue else { return false }
    if let kind = step.permission { return model.permissions.isGranted(kind) }
    guard step != model.step else { return false }
    switch step {
    case .key: return !model.missing.contains(.key)
    case .download: return model.downloads.isInstalled(model.settings.values.localModel)
    case .tryIt: return model.tryIt.state == .finished
    default: return step.rawValue < model.furthest.rawValue
    }
  }

  private func isSkipped(_ step: OnboardingStep) -> Bool {
    step.rawValue < model.furthest.rawValue && step != model.step && model.missing.contains(step)
  }
}

private struct StepRow: View {
  var step: OnboardingStep
  var title: String
  var isCurrent: Bool
  var isDone: Bool
  var isMissing: Bool
  var canVisit: Bool
  var open: () -> Void

  var body: some View {
    Button(action: open) {
      HStack(spacing: DesignTokens.Space.s) {
        Image(systemName: symbol)
          .foregroundStyle(tint)
          .contentTransition(.symbolEffect(.replace))
          .frame(width: 18)
        Text(title).fontWeight(isCurrent ? .semibold : .regular)
          .foregroundStyle(isCurrent || canVisit ? .primary : .secondary)
          .multilineTextAlignment(.leading)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, DesignTokens.Space.s)
      .padding(.vertical, 6)
      .background {
        if isCurrent {
          RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous)
            .fill(.quaternary)
        }
      }
      .contentShape(.rect)
    }
    .buttonStyle(.plain)
    .disabled(!canVisit)
    .accessibilityLabel(title)
    .accessibilityValue(isDone ? "Done" : isMissing ? "Skipped" : isCurrent ? "Current step" : "")
    .accessibilityAddTraits(isCurrent ? .isSelected : [])
  }

  private var symbol: String {
    if isDone { return "checkmark.circle.fill" }
    if isMissing { return "exclamationmark.circle" }
    return isCurrent ? "circle.inset.filled" : "circle"
  }

  private var tint: AnyShapeStyle {
    if isDone { return AnyShapeStyle(.green) }
    return isCurrent ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary)
  }
}
