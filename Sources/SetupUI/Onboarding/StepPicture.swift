import SwiftUI
import WingsuitCore

/// One picture per step, built from system symbols in layers. Each plays once when it appears and then
/// rests.
struct StepPicture: View {
  var model: OnboardingModel
  @State private var appeared = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    picture
      .symbolEffectsRemoved(reduceMotion)
      // The cursor and the icon look the same in every language.
      .environment(\.layoutDirection, .leftToRight)
      .task {
        try? await Task.sleep(for: .milliseconds(250))
        appeared = true
      }
  }

  @ViewBuilder private var picture: some View {
    switch model.step {
    case .welcome:
      ZStack {
        base("macwindow", 150)
        WingsuitIcon(size: 84).shadow(color: .black.opacity(0.25), radius: 14, y: 8)
          .offset(y: 8)
        accent("cursorarrow", 34).offset(x: 66, y: 54)
      }
    case .engine:
      HStack(spacing: DesignTokens.Space.l) {
        glow("cloud.fill", 50, isLit: model.choice.usesClaude)
        glow("laptopcomputer", 54, isLit: model.choice.usesLocal)
      }
    case .key:
      ZStack {
        base("lock.shield.fill", 104)
        accent("key.fill", 44).rotationEffect(.degrees(-35)).offset(x: 46, y: 30)
      }
    case .download:
      ZStack {
        base("laptopcomputer", 104)
        accent("arrow.down.circle.fill", 42).offset(y: -8)
      }
    case .screenRecording:
      ZStack {
        base("display", 112)
        accent("eye.fill", 42).offset(y: -14)
      }
    case .accessibility:
      ZStack {
        base("keyboard.fill", 100)
        accent("cursorarrow.click.2", 50).offset(x: 42, y: -30)
      }
    case .microphone:
      ZStack {
        base("bubble.left.fill", 108)
        accent("waveform", 48).offset(y: -8)
      }
    case .shortcut: ShortcutPicture(keys: model.shortcut.name)
    case .tryIt: CalculatorPicture(isDone: model.tryIt.state == .finished)
    case .done:
      ZStack {
        base("macwindow", 118)
        Image(systemName: model.missing.isEmpty ? "checkmark.circle.fill" : "ellipsis.circle.fill")
          .font(.system(size: 54, weight: .medium))
          .symbolRenderingMode(.palette)
          .foregroundStyle(
            .white, model.missing.isEmpty ? Color.green : DesignTokens.Palette.skySignal.color
          )
          .symbolEffect(.bounce, value: appeared)
          .offset(y: 8)
      }
    }
  }

  private func base(_ symbol: String, _ size: Double) -> some View {
    Image(systemName: symbol).font(.system(size: size, weight: .light))
      .symbolRenderingMode(.hierarchical)
      .foregroundStyle(
        LinearGradient(
          colors: [.secondary, .secondary.opacity(0.55)], startPoint: .top, endPoint: .bottom))
  }

  /// The part that's alive, in the one accent colour.
  private func accent(_ symbol: String, _ size: Double) -> some View {
    Image(systemName: symbol).font(.system(size: size, weight: .semibold))
      .foregroundStyle(DesignTokens.Palette.skySignal.color.gradient)
      .shadow(color: DesignTokens.Palette.skySignal.opacity(0.45).color, radius: 12)
      .symbolEffect(.bounce, value: appeared)
  }

  private func glow(_ symbol: String, _ size: Double, isLit: Bool) -> some View {
    Image(systemName: symbol).font(.system(size: size, weight: .light))
      .symbolRenderingMode(.hierarchical)
      .foregroundStyle(
        isLit ? AnyShapeStyle(DesignTokens.Palette.skySignal.color) : AnyShapeStyle(.tertiary)
      )
      .symbolEffect(.bounce, value: isLit)
  }
}

/// The chosen keys, as large keycaps.
private struct ShortcutPicture: View {
  var keys: String

  var body: some View {
    HStack(spacing: DesignTokens.Space.m) {
      ForEach(Array(Self.caps(keys).enumerated()), id: \.offset) { _, key in
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
        Text(key).font(.system(size: key.count > 1 ? 21 : 32, weight: .medium, design: .rounded))
          .padding(.horizontal, key.count > 1 ? 34 : 0)
          .frame(minWidth: 72, minHeight: 72)
          .background(Color.keycap, in: shape)
          .overlay { shape.strokeBorder(.quaternary) }
          .shadow(color: .black.opacity(0.18), radius: 8, y: 5)
      }
    }
    .environment(\.layoutDirection, .leftToRight)
  }

  /// Splits `⌃⌥Space` into its keys.
  static func caps(_ name: String) -> [String] {
    var caps: [String] = []
    var rest = Substring(name)
    while let first = rest.first, "⌃⌥⇧⌘".contains(first), rest.count > 1 {
      caps.append(String(first))
      rest = rest.dropFirst()
    }
    if !rest.isEmpty { caps.append(String(rest)) }
    return caps
  }
}

/// A small calculator that shows the sum once Wingsuit has worked it out.
private struct CalculatorPicture: View {
  var isDone: Bool

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
    VStack(spacing: 5) {
      Text(isDone ? "4" : "2 + 2")
        .font(.system(size: 21, weight: .medium, design: .rounded)).monospacedDigit()
        .contentTransition(.numericText())
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.horizontal, 8).frame(height: 32)
      ForEach(0..<3, id: \.self) { row in
        HStack(spacing: 5) {
          ForEach(0..<4, id: \.self) { column in
            let isPressed = row == 1 && column == 1 || row == 2 && column == 3
            Capsule()
              .fill(
                isPressed
                  ? AnyShapeStyle(DesignTokens.Palette.skySignal.color) : AnyShapeStyle(.quaternary)
              )
              .frame(width: 24, height: 19)
          }
        }
      }
    }
    .padding(9)
    .fixedSize()
    .background(Color.keycap, in: shape)
    .overlay { shape.strokeBorder(.quaternary) }
    .shadow(color: .black.opacity(0.18), radius: 10, y: 6)
    .environment(\.layoutDirection, .leftToRight)
  }
}

extension Color {
  /// Raised above the window in both appearances: white on light, a lighter grey on dark.
  fileprivate static let keycap = Color(
    nsColor: NSColor(name: nil) { appearance in
      let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
      return isDark
        ? .windowBackgroundColor.blended(withFraction: 0.14, of: .white) ?? .controlColor
        : .white
    })
}
