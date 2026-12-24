import SwiftUI
import WingsuitCore

/// The field for the Claude key: hidden while typing, with a button that pastes.
struct KeyField: View {
  @Bindable var model: KeyEntryModel
  var submitTitle: String?
  /// Ready for ⌘V at once, where the key is all the page is about.
  var takesFocus = false
  var submit: () -> Void
  @FocusState private var isFocused: Bool

  var body: some View {
    HStack(spacing: DesignTokens.Space.s) {
      SecureField("API key", text: $model.draft, prompt: Text("sk-ant-…"))
        .labelsHidden()
        .textFieldStyle(.roundedBorder)
        .multilineTextAlignment(.leading)
        .textContentType(nil)
        .focused($isFocused)
        .disabled(model.activity != .idle)
        .onSubmit(submit)
        // A key is written from left to right in every language.
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityLabel("Claude API key")
        .accessibilityHint("What you type stays hidden")
        .onAppear { if takesFocus { isFocused = true } }
      if model.activity == .checking {
        ProgressView().controlSize(.small).accessibilityLabel("Checking the key")
      } else if model.draft.isEmpty {
        PasteButton(payloadType: String.self) { pasted in
          guard let text = pasted.first else { return }
          Task { @MainActor in
            model.draft = APIKeyText.clean(text)
            submit()
          }
        }
        .buttonBorderShape(.roundedRectangle)
        .labelStyle(.titleOnly)
      } else if let submitTitle {
        Button(submitTitle, action: submit).disabled(!model.canSubmit)
      }
    }
  }
}
