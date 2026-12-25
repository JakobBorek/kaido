import SwiftUI
import WingsuitCore

/// Says exactly what gets recorded before anything is.
struct LearningConsent: View {
  var agree: () -> Void
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: DesignTokens.Space.l) {
      Text("Let \(AppIdentity.name) learn from your tasks?").setupFont(.title)
      VStack(alignment: .leading, spacing: DesignTokens.Space.m) {
        point(
          "record.circle", "What’s recorded",
          "While \(AppIdentity.name) works or you show it something: pictures of the screen, the names of buttons and fields, and what was clicked and typed."
        )
        point(
          "eye.slash", "What isn’t",
          "Password fields, password managers and private browser windows.")
        point(
          "internaldrive", "Where it goes",
          "Recordings stay on this Mac. When you use Claude, text from one or two similar past tasks can be sent along as an example, never the pictures."
        )
        point(
          "trash", "You decide",
          "A red dot shows when \(AppIdentity.name) is recording. You can delete recordings here at any time."
        )
      }
      HStack {
        Spacer()
        Button("Not Now", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Turn On") {
          agree()
          dismiss()
        }
        .keyboardShortcut(.defaultAction)
      }
    }
    .padding(DesignTokens.Space.xl)
    .frame(width: 460)
    .setupTextSize()
  }

  private func point(_ symbol: String, _ title: String, _ text: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Space.m) {
      Image(systemName: symbol).setupFont(.title).foregroundStyle(Color.accentColor)
        .frame(width: 26).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).setupFont(.headline)
        Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
    }
    .accessibilityElement(children: .combine)
  }
}
