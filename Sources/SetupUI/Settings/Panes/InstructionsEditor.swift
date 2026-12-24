import SwiftUI
import WingsuitCore

/// The sheet for custom instructions. Nothing changes until Save.
struct InstructionsEditor: View {
  /// Every request carries this text, so it has to stay short.
  static let limit = 4000

  var settings: SettingsMirror
  @State private var text: String
  @FocusState private var isFocused: Bool
  @Environment(\.dismiss) private var dismiss

  init(settings: SettingsMirror) {
    self.settings = settings
    _text = State(initialValue: settings.values.customInstructions)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: DesignTokens.Space.m) {
      Text("Custom instructions").setupFont(.title)
      Explanation(
        "\(AppIdentity.name) reads this before every task. Say what it should know and how you like things done."
      )
      TextEditor(text: $text)
        .setupFont(.body)
        .focused($isFocused)
        .scrollContentBackground(.hidden)
        .padding(DesignTokens.Space.s)
        .background(.background, in: field)
        .overlay { field.strokeBorder(.separator) }
        .overlay(alignment: .topLeading) {
          if text.isEmpty {
            Text("For example: Use Firefox for the web. Write emails in a friendly tone.")
              .setupFont(.body).foregroundStyle(.tertiary)
              .padding(.horizontal, DesignTokens.Space.s + 5).padding(
                .vertical, DesignTokens.Space.s
              )
              .allowsHitTesting(false).accessibilityHidden(true)
          }
        }
        .frame(minHeight: 180)
        .accessibilityLabel("Custom instructions")
      HStack {
        Text(count).setupFont(.callout).monospacedDigit()
          .foregroundStyle(isTooLong ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
        Spacer()
        Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
        Button("Save") {
          settings.set(\.customInstructions, to: Self.tidied(text))
          dismiss()
        }
        .keyboardShortcut(.defaultAction)
        .disabled(isTooLong)
      }
    }
    .padding(DesignTokens.Space.xl)
    .frame(width: 480)
    .setupTextSize()
    .onAppear { isFocused = true }
  }

  static func tidied(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var isTooLong: Bool { text.count > Self.limit }
  private var count: String {
    isTooLong
      ? "\((text.count - Self.limit).formatted()) characters too long"
      : "\(text.count.formatted()) of \(Self.limit.formatted())"
  }
  private var field: RoundedRectangle {
    RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous)
  }
}
