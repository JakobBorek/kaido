import AppKit
import SwiftUI
import WingsuitCore

struct PrivacyPane: View {
  @Bindable var model: SettingsModel
  @State private var asksToDelete = false

  var body: some View {
    Form {
      Section("What leaves this Mac") {
        fact(leaves.symbol, leaves.title, leaves.text)
        if model.services.coding != nil {
          fact(
            "chevron.left.forwardslash.chevron.right", "Software you order",
            "Your order and the project’s files go to Codex (OpenAI) and Claude Code (Anthropic), the way they do when you use them yourself."
          )
        }
        if model.settings.values.phoneBot != nil {
          fact(
            "iphone", "Messages to your phone",
            "They go through Telegram: what’s finished, with a picture, and what only you can decide."
          )
        }
        fact(
          "waveform", "Your voice",
          model.settings.values.checksNames
            ? "Speech becomes text on this Mac. Audio is never saved or sent. A sentence you dictate only goes to your AI when there’s a word in it \(AppIdentity.name) doesn’t know. You can switch that off in Voice."
            : "Speech becomes text on this Mac. Audio is never saved or sent. What you dictate stays here."
        )
      }
      Section("Permissions") {
        ForEach(PermissionKind.allCases, id: \.self) { kind in
          PermissionRow(kind: kind, model: model.permissions)
        }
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
        Toggle(isOn: model.settings.binding(\.keepsSessionLogs)) {
          Text("Keep session logs")
          Text("Also saves screenshots of what \(AppIdentity.name) saw. Deleted after 7 days")
        }
        if let problem = model.logs.problem {
          ProblemView(problem: SetupProblem(message: problem))
        }
      } footer: {
        Explanation(
          "\(AppIdentity.name) keeps a text list of what it did for 7 days. Passwords and keys are left out. Pictures are saved only when session logs are on."
        )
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

  /// Only about what's in use now. The rest would be noise.
  private var leaves: (symbol: String, title: String, text: String) {
    func away(_ whom: String) -> String {
      "While a task runs, screenshots, pictures of other windows it looks at, text on the screen, the names of open apps and what you ask go to \(whom), and to nobody else. Without a task, nothing is sent."
    }
    let values = model.settings.values
    switch values.source {
    case .local:
      return (
        "lock.laptopcomputer", "Nothing", "The model runs on this Mac, also without internet."
      )
    case .plan: return ("cloud", "With \(ChatGPTPlan.name)", away("OpenAI"))
    case .claude: return ("cloud", "With Claude", away("Anthropic"))
    case .provider(let url):
      let name = values.provider(at: url)?.name ?? "your provider"
      return CustomEndpoint.isLoopback(url)
        ? ("lock.laptopcomputer", "Nothing", "\(name) runs on this Mac.")
        : ("cloud", "With \(name)", away(name))
    }
  }

  private func fact(_ symbol: String, _ title: String, _ text: String) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: DesignTokens.Space.m) {
      Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 20)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 2) {
        Text(title)
        Text(text).setupFont(.callout).foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .accessibilityElement(children: .combine)
  }
}
