import SwiftUI
import WingsuitCore

/// Back to the shortcut it came with.
struct ShortcutReset: View {
  var shortcut: ShortcutModel

  var body: some View {
    if shortcut.combo != .optionUp, !shortcut.isRecording {
      let standard = "Reset to \(shortcut.name(of: .optionUp))"
      Button(standard, systemImage: "arrow.counterclockwise") { shortcut.use(.optionUp) }
        .labelStyle(.iconOnly).buttonStyle(.borderless).help(standard)
    }
  }
}

/// The keys that can't be changed, to look up.
struct ShortcutSections: View {
  var body: some View {
    Section {
      fixed("Stop the task", ["esc", "esc"], detail: "Twice within a second")
      fixed("Stop everything at once", ["⇧", "⌘", "esc"], detail: "Always works")
      fixed("Mute and unmute", ["⌥", "M"])
      fixed(
        "Dictate", ["⌥", "D"],
        detail: "Or say “dictate the following”. You can pause as long as you like")
      fixed(
        "Switch between voice and typing", ["⌘", "D"], detail: "While \(AppIdentity.name) is open")
      fixed("Approve or cancel a review", ["↩", "esc"])
    } header: {
      Text("More shortcuts")
    } footer: {
      Explanation("Moving the mouse or typing also pauses \(AppIdentity.name) right away.")
    }
  }

  private func fixed(_ title: String, _ keys: [String], detail: String? = nil) -> some View {
    SettingRow(title, detail: detail) { KeyCaps(keys: keys) }
      .accessibilityElement(children: .combine)
  }
}

/// Keys drawn the way they look on the keyboard.
struct KeyCaps: View {
  var keys: [String]

  var body: some View {
    HStack(spacing: DesignTokens.Space.xs) {
      ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
        Text(key)
          .setupFont(.callout)
          .padding(.horizontal, 6).padding(.vertical, 2)
          .frame(minWidth: 22)
          .background(.quaternary, in: .rect(cornerRadius: 5, style: .continuous))
      }
    }
    .foregroundStyle(.secondary)
    .environment(\.layoutDirection, .leftToRight)
    .accessibilityElement()
    .accessibilityLabel(
      keys.map { SpokenKeys.name($0 == "esc" ? "Escape" : $0) }.joined(separator: " "))
  }
}
