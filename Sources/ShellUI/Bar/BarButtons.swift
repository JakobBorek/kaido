import SwiftUI
import WingsuitCore

/// Every word the bar itself says.
enum BarWords {
  static let placeholder = "Ask \(AppIdentity.name) to do anything…"
  static let answerPlaceholder = "Type your answer…"
}

/// Buttons next to the icon or the field, sliding in and out as they're needed. Without the field, the icon
/// itself is the microphone.
struct BarButtons: View {
  let model: BarModel
  var controls: [BarFocus]
  @Environment(\.displayPreferences) private var preferences

  static let besideField: [BarFocus] = [.microphone, .history, .minimize]

  var body: some View {
    HStack(spacing: DesignTokens.Space.xs) {
      ForEach(controls, id: \.self) { button($0).transition(slide) }
    }
  }

  @ViewBuilder private func button(_ control: BarFocus) -> some View {
    let state = model.state
    switch control {
    case .field:
      BarButton(
        model: model, control: .field, symbol: "keyboard", label: "Type instead",
        help: "Type instead", isQuiet: true, scale: 0.92)
    case .microphone:
      BarButton(
        model: model, control: .microphone, symbol: microphoneSymbol, label: "Microphone",
        value: microphoneValue, help: microphoneHelp, isQuiet: !state.isListening,
        isAlarming: state.isListening && state.showsMuted)
    case .history:
      BarButton(
        model: model, control: .history, symbol: "clock.arrow.circlepath", label: "History",
        help: "What we did before", isQuiet: true, scale: 0.96)
    case .minimize:
      BarButton(
        model: model, control: .minimize, symbol: "xmark", label: "Close", help: "Close",
        isQuiet: true, scale: 0.86)
    case .pause, .resume, .stop, .chip: EmptyView()
    }
  }

  private var slide: AnyTransition {
    preferences.reduceMotion
      ? .opacity
      : .move(edge: .trailing).combined(with: .opacity).combined(with: .scale(scale: 0.6))
  }

  private var microphoneSymbol: String {
    guard model.state.isListening else { return "mic" }
    return model.state.showsMuted ? "mic.slash.fill" : "mic.fill"
  }

  private var microphoneValue: String {
    guard model.state.isListening else { return "Off" }
    return model.state.showsMuted ? "Muted" : "On"
  }

  private var microphoneHelp: String {
    guard model.state.isListening else { return "Talk to \(AppIdentity.name) ⌘D" }
    return model.state.showsMuted ? "Unmute ⌥M" : "Mute ⌥M. ⌘D switches to typing"
  }
}

struct BarButton: View {
  let model: BarModel
  var control: BarFocus
  var symbol: String
  var label: String
  var value = ""
  var help: String
  var isQuiet = false
  /// Red: the microphone is off, and nobody is heard.
  var isAlarming = false
  var scale = 1.0
  @State private var isHovering = false
  @Environment(\.barMetrics) private var metrics
  @Environment(\.displayPreferences) private var preferences

  var body: some View {
    Button {
      model.press(control)
    } label: {
      Image(systemName: symbol)
        .font(
          .system(
            size: metrics.symbol * scale, weight: .medium)
        )
        .contentTransition(preferences.reduceMotion ? .opacity : .symbolEffect(.replace))
        .foregroundStyle(
          isAlarming
            ? AnyShapeStyle(.white)
            : isQuiet && !isHovering ? AnyShapeStyle(.quiet) : AnyShapeStyle(.primary)
        )
        .frame(width: metrics.hitTarget, height: metrics.hitTarget)
        .background {
          Circle().fill(DesignTokens.Palette.recordingRed.color)
            .scaleEffect(isAlarming || preferences.reduceMotion ? 1 : 0.4)
            .opacity(isAlarming ? 1 : 0)
        }
    }
    .buttonStyle(BarButtonStyle(isHovering: isHovering))
    // Tab works through `BarModel`, whatever the system's keyboard navigation setting is.
    .focusable(false)
    .overlay { FocusRing(shape: .circle, isOn: model.focusedControl == control) }
    .onHover { isHovering = $0 }
    .help(help)
    .accessibilityLabel(label)
    .accessibilityValue(value)
    .animation(preferences.transition, value: symbol)
  }
}

private struct BarButtonStyle: ButtonStyle {
  var isHovering: Bool
  @Environment(\.displayPreferences) private var preferences

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background {
        Circle().fill(.primary.opacity(configuration.isPressed ? 0.16 : isHovering ? 0.08 : 0))
      }
      .contentShape(.circle)
      .scaleEffect(configuration.isPressed && !preferences.reduceMotion ? 0.92 : 1)
      .animation(preferences.transition, value: configuration.isPressed)
      .animation(preferences.transition, value: isHovering)
  }
}

/// Shows where the keyboard is after Tab.
struct FocusRing<S: InsettableShape>: View {
  var shape: S
  var isOn: Bool

  var body: some View {
    shape.strokeBorder(DesignTokens.Palette.skySignal.color, lineWidth: 2)
      .padding(-1)
      .opacity(isOn ? 1 : 0)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }
}
