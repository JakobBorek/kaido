import SwiftUI
import WingsuitCore

/// Whether earlier tasks are remembered, and which ones.
struct PastTasksSection: View {
  var settings: SettingsMirror
  var past: any TaskRemembering
  @State private var tasks: [PastTask]?
  @State private var isShowing = false

  var body: some View {
    Section {
      Toggle(isOn: settings.binding(\.remembersTasks)) {
        Text("Remember earlier tasks")
        Text("Come back to one weeks later, and find things in your apps faster")
      }
      if let tasks, !tasks.isEmpty {
        SettingRow(Self.title(tasks.count), detail: Self.since(tasks)) {
          Button("Show…") { isShowing = true }.accessibilityLabel("Show earlier tasks")
        }
      }
    } footer: {
      Explanation(
        "Stored on this Mac: your tasks, and which buttons stood behind the tabs of an app. A task is sent along with a request only when it has to do with what you’re saying. Passwords and codes are left out."
      )
    }
    .task { tasks = await past.all() }
    .sheet(isPresented: $isShowing) {
      PastTasksSheet(tasks: tasks ?? []) { gone in
        await past.forget(gone)
        tasks = await past.all()
      }
    }
  }

  static func title(_ count: Int) -> String {
    count == 1 ? "1 task" : "\(count.formatted()) tasks"
  }

  static func since(_ tasks: [PastTask]) -> String? {
    tasks.last.map { "Since \($0.at.formatted(date: .long, time: .omitted))" }
  }
}

/// All of them, newest first, to look through and to forget.
struct PastTasksSheet: View {
  @State var tasks: [PastTask]
  /// Nil means all.
  var forget: (Set<UUID>?) async -> Void
  @State private var search = ""
  @State private var asksToForget = false
  @Environment(\.dismiss) private var dismiss

  private var found: [PastTask] {
    let words = search.trimmingCharacters(in: .whitespaces)
    guard !words.isEmpty else { return tasks }
    return tasks.filter {
      $0.request.localizedStandardContains(words) || $0.answer.localizedStandardContains(words)
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: DesignTokens.Space.m) {
      Text("Earlier tasks").setupFont(.title)
      TextField("Search", text: $search).textFieldStyle(.roundedBorder).setupFont(.body)
      List(found) { task in
        HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Space.m) {
          VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: task.request).lineLimit(2)
            Text(verbatim: task.answer).foregroundStyle(.secondary).lineLimit(2)
            Text(task.at.formatted(date: .abbreviated, time: .shortened)).setupFont(.callout)
              .foregroundStyle(.secondary)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          Button {
            tasks.removeAll { $0.id == task.id }
            Task { await forget([task.id]) }
          } label: {
            Label("Forget", systemImage: "minus.circle").labelStyle(.iconOnly)
          }
          .buttonStyle(.borderless).help("Forget")
          .accessibilityLabel("Forget “\(task.request)”")
        }
        .setupFont(.body)
      }
      .frame(minHeight: 260)
      HStack {
        Button("Forget All…", role: .destructive) { asksToForget = true }.disabled(tasks.isEmpty)
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
      }
    }
    .padding(DesignTokens.Space.l)
    .frame(width: 480)
    .confirmationDialog("Forget all earlier tasks?", isPresented: $asksToForget) {
      Button("Forget All", role: .destructive) {
        Task {
          await forget(nil)
          dismiss()
        }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("This can’t be undone.")
    }
  }
}
