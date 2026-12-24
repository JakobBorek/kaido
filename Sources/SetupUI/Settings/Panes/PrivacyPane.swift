import AppKit
import SwiftUI
import WingsuitCore

struct PrivacyPane: View {
  @Bindable var model: SettingsModel
  @State private var asksToDelete = false

  var body: some View {
    Form {
      Section("What leaves this Mac") {
        fact(
          "cloud", "With Claude",
          "While a task runs, screenshots, text on the screen and what you ask go to Anthropic’s API. Without a task, none of that is sent.",
          isActive: model.settings.values.engine == .claude)
        fact(
          "building.2", "With your own provider",
          "The same goes to the provider you chose, and to nobody else. With a server on this Mac, nothing leaves it.",
          isActive: model.settings.values.engine == .custom)
        fact(
          "waveform", "Your voice",
          "Speech becomes text on this Mac. Audio is never saved or sent.")
      }
      Section {
        LabeledContent {
          Button("Open Folder") { model.services.open(model.logs.location) }
          Button("Delete…", role: .destructive) { asksToDelete = true }
            .disabled((model.logs.contents?.files ?? 0) == 0)
        } label: {
          Text("Logs")
          Text(logSize)
        }
        LabeledContent("Keep session logs") {
          Text(model.settings.values.keepsSessionLogs ? "On" : "Off").foregroundStyle(.secondary)
          Button("Change…") { model.pane = .general }.buttonStyle(.link)
        }
        if let problem = model.logs.problem {
          ProblemView(problem: SetupProblem(message: problem))
        }
      } footer: {
        Explanation(
          "\(AppIdentity.name) keeps a text list of what it did for 7 days. Passwords and keys are left out. Pictures are saved only when session logs are on."
        )
      }
      Section("Permissions") {
        ForEach(PermissionKind.allCases, id: \.self) { kind in
          PermissionRow(kind: kind, model: model.permissions)
        }
      }
    }
    .task { await model.logs.refresh() }
    .task { await model.permissions.follow() }
    .confirmationDialog("Delete all logs?", isPresented: $asksToDelete) {
      Button("Delete Logs", role: .destructive) { Task { await model.logs.deleteAll() } }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("This can’t be undone.")
    }
  }

  private var logSize: String {
    guard let contents = model.logs.contents else { return " " }
    guard contents.files > 0 else { return "Empty" }
    let files = contents.files == 1 ? "1 file" : "\(contents.files.formatted()) files"
    return "\(files), \(ByteText.size(contents.bytes))"
  }

  private func fact(
    _ symbol: String, _ title: String, _ text: String, isActive: Bool = false
  ) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Space.m) {
      Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 20)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        HStack {
          Text(title)
          if isActive { StatusLabel("In use", .good).setupFont(.callout) }
        }
        Text(text).setupFont(.callout).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .accessibilityElement(children: .combine)
  }
}
