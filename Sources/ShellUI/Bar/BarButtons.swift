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

  /// Beside the field, everything there is.
  static func besideField(_ state: ShellState) -> [BarFocus] {
    [.microphone] + (state.showsContinue ? [.resume] : []) + (state.showsStop ? [.stop] : [])
      + [.minimize]
  }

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
        value: microphoneValue, help: microphoneHelp, isQuiet: !state.isListening || state.isMuted)
    case .resume:
      BarButton(
        model: model, control: .resume, symbol: "play.circle.fill", label: "Continue",
        help: "Continue ⏎", isFilled: true)
    case .stop:
      BarButton(
        model: model, control: .stop, symbol: "stop.circle.fill", label: "Stop",
        help: "Stop everything \(AppIdentity.name) is doing", isFilled: true)
    case .minimize:
      BarButton(
        model: model, control: .minimize, symbol: "xmark", label: "Minimize", help: "Minimize",
        isQuiet: true, scale: 0.86)
    case .chip: EmptyView()
    }
  }

  private var slide: AnyTransition {
    preferences.reduceMotion
      ? .opacity
      : .move(edge: .trailing).combined(with: .opacity).combined(with: .scale(scale: 0.6))
  }

  private var microphoneSymbol: String {
    guard model.state.isListening else { return "mic" }
    return model.state.isMuted ? "mic.slash.fill" : "mic.fill"
  }

  private var microphoneValue: String {
    guard model.state.isListening else { return "Off" }
    return model.state.isMuted ? "Muted" : "On"
  }

  private var microphoneHelp: String {
    guard model.state.isListening else { return "Talk to \(AppIdentity.name) ⌘D" }
    return model.state.isMuted ? "Unmute ⌥M" : "Mute ⌥M. ⌘D switches to typing"
  }
}

struct BarButton: View {
  let model: BarModel
  var control: BarFocus
  var symbol: String
  var label: String
  var value = ""
  var help: String
  var isFilled = false
  var isQuiet = false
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
            size: isFilled ? metrics.symbol * 1.55 : metrics.symbol * scale,
            weight: isFilled ? .regular : .medium)
        )
        .contentTransition(preferences.reduceMotion ? .opacity : .symbolEffect(.replace))
        .foregroundStyle(isQuiet && !isHovering ? AnyShapeStyle(.quiet) : AnyShapeStyle(.primary))
        .frame(width: metrics.hitTarget, height: metrics.hitTarget)
    }
    .buttonStyle(BarButtonStyle(isHovering: isHovering, isFilled: isFilled))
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
  var isFilled: Bool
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
