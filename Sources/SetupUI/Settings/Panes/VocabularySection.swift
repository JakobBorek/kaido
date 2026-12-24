import SwiftUI
import WingsuitCore

/// The words the user taught: how they're written and what they're mistaken for.
struct VocabularySection: View {
  var settings: SettingsMirror
  @State private var word = ""
  @State private var heard = ""

  private var words: [VocabularyWord] { settings.values.vocabulary }

  var body: some View {
    Section {
      ForEach(words.reversed()) { entry in
        HStack(alignment: .firstTextBaseline) {
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: entry.text)
            if !entry.heardAs.isEmpty {
              Text("Also heard as \(entry.heardAs.map { "“\($0)”" }.joined(separator: ", "))")
                .font(.callout).foregroundStyle(.secondary)
            }
          }
          .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
          Button {
            settings.set(\.vocabulary, to: words.filter { $0.id != entry.id })
          } label: {
            Label("Delete", systemImage: "minus.circle").labelStyle(.iconOnly)
          }
          .buttonStyle(.borderless).help("Delete")
          .accessibilityLabel("Delete “\(entry.text)”")
        }
      }
      HStack {
        TextField("Word", text: $word, prompt: Text("Word or name")).onSubmit(add)
        TextField("Heard as", text: $heard, prompt: Text("Heard as (optional)")).onSubmit(add)
        Button("Add", action: add).disabled(Self.isEmpty(word))
      }
      .labelsHidden()
    } header: {
      Text("Your words")
    } footer: {
      Explanation(
        "Click what \(AppIdentity.name) heard to correct it, or say “Learn the word …”, “When I say … I mean …” or “No, I said …”."
      )
    }
  }

  static func adding(_ word: String, heardAs heard: String, to values: WingsuitSettings)
    -> [VocabularyWord]
  {
    var values = values
    values.teach(word, heardAs: isEmpty(heard) ? nil : heard)
    return values.vocabulary
  }

  private static func isEmpty(_ text: String) -> Bool {
    text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private func add() {
    guard !Self.isEmpty(word) else { return }
    settings.set(\.vocabulary, to: Self.adding(word, heardAs: heard, to: settings.values))
    (word, heard) = ("", "")
  }
}
