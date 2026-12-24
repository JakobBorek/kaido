import SwiftUI
import WingsuitCore

struct ShortcutsPane: View {
  var shortcut: ShortcutModel

  var body: some View {
    Form {
      Section {
        SettingRow("Open \(AppIdentity.name)", detail: "Press it again to minimize or stop") {
          if shortcut.combo != .optionUp, !shortcut.isRecording {
            let standard = "Reset to \(shortcut.name(of: .optionUp))"
            Button(standard, systemImage: "arrow.counterclockwise") {
              shortcut.use(.optionUp)
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless).help(standard)
          }
          ShortcutRecorder(model: shortcut)
        }
        ShortcutProblem(model: shortcut)
      } footer: {
        Explanation("Click the shortcut, then press the new keys. Works on every keyboard layout.")
      }
      Section("In every app") {
        fixed("Mute and unmute", ["⌥", "M"])
        fixed(
          "Dictate", ["⌥", "D"],
          detail: "Or say “dictate the following”. You can pause as long as you like")
      }
      Section("While \(AppIdentity.name) is open") {
        fixed("Switch between voice and typing", ["⌘", "D"])
        fixed("Approve a review", ["↩"])
        fixed("Cancel a review", ["esc"])
      }
      Section {
        fixed("Stop the task", ["esc", "esc"], detail: "Twice within a second")
        fixed("Stop everything at once", ["⇧", "⌘", "esc"], detail: "Always works")
      } header: {
        Text("Stopping")
      } footer: {
        Explanation("Moving the mouse or typing also pauses \(AppIdentity.name) right away.")
      }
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
