import SwiftUI
import WingsuitCore

/// What the user told Wingsuit to remember, to read, add and delete.
struct MemoriesSection: View {
  var settings: SettingsMirror
  var isSecret: (@Sendable (String) -> Bool)?
  @State private var draft = ""
  @State private var problem: String?
  @State private var isDeletingAll = false

  private var notes: [MemoryNote] { settings.values.memories }

  var body: some View {
    Section {
      ForEach(notes) { note in
        HStack(alignment: .firstTextBaseline) {
          Text(verbatim: note.text).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
          Button {
            settings.set(\.memories, to: notes.filter { $0.id != note.id })
          } label: {
            Label("Delete", systemImage: "minus.circle").labelStyle(.iconOnly)
          }
          .buttonStyle(.borderless).help("Delete")
          .accessibilityLabel("Delete “\(note.text)”")
        }
      }
      if isSecret != nil {
        HStack {
          TextField("Something to remember", text: $draft, prompt: Text("My sister’s name is Anna"))
            .labelsHidden().onSubmit(add)
          Button("Add", action: add).disabled(trimmed.isEmpty)
        }
        if let problem { ProblemView(problem: SetupProblem(message: problem)) }
      }
      if notes.count > 1 {
        Button("Delete All…", role: .destructive) { isDeletingAll = true }
      }
    } header: {
      Text("Memory")
    } footer: {
      Explanation(
        "Or say “Remember that …” at any time. \(AppIdentity.name) reads this before every task. It’s stored on this Mac, and with Claude it’s sent along with your request."
      )
    }
    .confirmationDialog(
      "Delete everything \(AppIdentity.name) remembers?", isPresented: $isDeletingAll
    ) {
      Button("Delete All", role: .destructive) { settings.set(\.memories, to: []) }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("This can’t be undone.")
    }
  }

  static func adding(
    _ text: String, to values: WingsuitSettings, isSecret: (String) -> Bool
  ) -> (memories: [MemoryNote], problem: String?) {
    guard !isSecret(text) else {
      return (
        values.memories,
        "This looks like a password or a code. \(AppIdentity.name) doesn’t keep those."
      )
    }
    var values = values
    let before = values.memories
    let answer = values.apply(.remember(text))
    return (values.memories, values.memories == before ? answer : nil)
  }

  private var trimmed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

  private func add() {
    guard !trimmed.isEmpty, let isSecret else { return }
    let result = Self.adding(trimmed, to: settings.values, isSecret: isSecret)
    problem = result.problem
    guard result.problem == nil else { return }
    settings.set(\.memories, to: result.memories)
    draft = ""
  }
}
