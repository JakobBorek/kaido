import SwiftUI
import WingsuitCore

/// Anthropic lets no other app sign in with somebody's Claude plan. But the bigger plans come with credit for a key, every month.
struct ClaudePlanSection: View {
  @Environment(\.openSetupLink) private var open

  var body: some View {
    Section {
      SettingRow(
        "Let your Claude plan pay",
        detail: "Max, Ultra and Team include API credit every month. \(AppIdentity.name) can use it"
      ) {
        Button("Claim Credit") { SetupLinks.planCredit.map(open) }
      }
      Button("How it works") { SetupLinks.planCreditHelp.map(open) }.buttonStyle(.link)
    } footer: {
      Explanation(
        "On claude.ai, under Billing, choose “Link organization” and take the one your key comes from. Signing in with a Claude plan is only allowed in Anthropic’s own apps."
      )
    }
  }
}

struct ClaudeKeySection: View {
  @Bindable var key: KeyEntryModel
  @State private var asksToRemove = false
  @Environment(\.openSetupLink) private var open

  var body: some View {
    Section {
      if case .saved(let masked) = key.stored, !key.isReplacing {
        SettingRow("API key") {
          HStack(spacing: DesignTokens.Space.m) {
            Text(masked).monospaced().foregroundStyle(.secondary).textSelection(.disabled)
              .environment(\.layoutDirection, .leftToRight)
              .accessibilityLabel("Saved, ends in \(masked.suffix(4))")
            state
          }
        }
        HStack {
          Button("Check") { Task { await key.verify() } }
          Spacer()
          Button("Replace…") { key.startReplacing() }
          Button("Remove…", role: .destructive) { asksToRemove = true }
        }
        .disabled(key.activity != .idle)
      } else if key.showsField {
        LabeledContent(key.isReplacing ? "New API key" : "API key") {
          KeyField(model: key, submitTitle: "Save", submit: submit).frame(maxWidth: 300)
        }
        if let problem = key.problem { ProblemView(problem: problem, open: open) }
        // The problem brings its own link.
        if key.problem?.link == nil || key.isReplacing {
          HStack {
            if key.problem?.link == nil {
              Button("Get a Key") { SetupLinks.keys.map(open) }.buttonStyle(.link)
            }
            Spacer()
            if key.isReplacing { Button("Cancel") { key.cancel() } }
          }
        }
      } else {
        SettingRow("API key") { ProgressView().controlSize(.small) }
      }
      if !key.showsField, let problem = key.problem { ProblemView(problem: problem, open: open) }
    } footer: {
      Explanation("Your key is stored in the macOS Keychain and nowhere else.")
    }
    .confirmationDialog("Remove the API key?", isPresented: $asksToRemove) {
      Button("Remove Key", role: .destructive) { Task { await key.remove() } }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("\(AppIdentity.name) can’t use Claude until you add a key again.")
    }
  }

  @ViewBuilder private var state: some View {
    if key.activity == .checking {
      ProgressView().controlSize(.small).accessibilityLabel("Checking the key")
    } else if key.isVerified {
      StatusLabel("Works", .good)
    } else {
      StatusLabel("Saved", .good)
    }
  }

  private func submit() { Task { await key.submit() } }
}

/// The models for this Mac: choose what to install, use one, delete one.
struct LocalModelsSection: View {
  var downloads: ModelDownloads
  var settings: SettingsMirror
  /// What's ticked. Nil until the user ticks something: until then it's the recommended one, if that isn't here yet.
  @State private var ticked: Set<String>?

  private var missing: [LocalModelSpec] {
    downloads.models.filter { downloads.state(of: $0) == .notInstalled }
  }
  private var picked: [LocalModelSpec] { missing.filter { isTicked($0) } }

  private func isTicked(_ model: LocalModelSpec) -> Bool {
    ticked.map { $0.contains(model.id) } ?? model.isDefault
  }

  var body: some View {
    let current = downloads.current(chosen: settings.values.localModel)
    Section {
      ForEach(downloads.models) { model in
        ModelRow(
          model: model, downloads: downloads, isChosen: current?.id == model.id,
          isInUse: settings.values.engine == .local,
          isTicked: Binding(
            get: { isTicked(model) },
            set: { isOn in
              var all = Set(picked.map(\.id))
              if isOn { all.insert(model.id) } else { all.remove(model.id) }
              ticked = all
            }),
          choose: { settings.set(\.localModel, to: model.id) })
      }
      if !missing.isEmpty {
        LabeledContent {
          Button("Install") {
            downloads.download(picked)
            ticked = []
          }
          .buttonStyle(.borderedProminent).disabled(picked.isEmpty)
        } label: {
          Text(total).foregroundStyle(.secondary)
        }
      }
    } header: {
      Text(missing.isEmpty ? "Models" : "Choose what to install")
    } footer: {
      Explanation(
        "Still an experiment: it’s quick and private, but makes more mistakes than the large models. For anything long or important choose \(ChatGPTPlan.name) or Claude. After ten quiet minutes the memory is free again."
      )
    }
  }

  private var total: String {
    guard !picked.isEmpty else { return "Tick what you want to add" }
    let size = ByteText.size(downloads.missingBytes(for: picked))
    return picked.count == 1 ? "\(size) to download" : "\(picked.count) models, \(size) to download"
  }
}

private struct ModelRow: View {
  var model: LocalModelSpec
  var downloads: ModelDownloads
  var isChosen: Bool
  /// Wingsuit thinks with a local model at the moment.
  var isInUse: Bool
  @Binding var isTicked: Bool
  var choose: () -> Void
  @State private var asksToDelete = false

  var body: some View {
    VStack(alignment: .leading, spacing: DesignTokens.Space.s) {
      if downloads.state(of: model) == .notInstalled {
        Toggle(isOn: $isTicked) { words }.toggleStyle(.checkbox)
      } else {
        LabeledContent {
          controls
        } label: {
          words
        }
      }
      if case .downloading(let progress) = downloads.state(of: model) {
        DownloadBar(progress: progress)
      }
      if let problem = downloads.problems[model.id] { ProblemView(problem: problem) }
    }
    .confirmationDialog("Delete \(model.displayName)?", isPresented: $asksToDelete) {
      Button("Delete Model", role: .destructive) { Task { await downloads.remove(model) } }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("You can download it again later.")
    }
  }

  @ViewBuilder private var words: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: DesignTokens.Space.s) { name }
      VStack(alignment: .leading, spacing: 2) { name }
    }
    Text(facts)
  }

  @ViewBuilder private var name: some View {
    Text(model.displayName)
    if model.isDefault {
      Text("Recommended").setupFont(.caption).foregroundStyle(.secondary)
        .lineLimit(1).fixedSize()
        .padding(.horizontal, 6).padding(.vertical, 1)
        .background(.quaternary, in: .capsule)
    }
  }

  private var facts: String {
    let memory = Int64(model.residentMegabytes) * 1_000_000
    let missing = downloads.missingBytes(for: [model])
    let isMostlyHere =
      downloads.state(of: model) == .notInstalled && missing < model.downloadBytes / 2
    let size =
      isMostlyHere
      ? "Only \(ByteText.size(missing)), the rest is already here"
      : ByteText.size(model.downloadBytes)
    let needs = memory > 0 ? "\(size) · uses \(ByteText.size(memory)) of memory" : size
    return [model.about, needs].compactMap(\.self).joined(separator: "\n")
  }

  @ViewBuilder private var controls: some View {
    switch downloads.state(of: model) {
    case .unknown: ProgressView().controlSize(.small)
    case .notInstalled: EmptyView()
    case .waiting:
      Text("Comes next").foregroundStyle(.secondary)
      Button("Cancel") { downloads.pause(model) }
    case .paused:
      Button("Resume") { downloads.download(model) }
      deleteButton
    case .downloading: Button("Pause") { downloads.pause(model) }
    case .installed:
      if isChosen {
        StatusLabel(isInUse ? "In use" : "Ready", .good)
      } else {
        Button("Use", action: choose)
      }
      deleteButton
    case .removing: ProgressView().controlSize(.small).accessibilityLabel("Deleting")
    }
  }

  private var deleteButton: some View {
    Button("Delete…", role: .destructive) { asksToDelete = true }
  }
}

/// How far a download is, with the time left.
struct DownloadBar: View {
  var progress: DownloadProgress

  var body: some View {
    VStack(alignment: .leading, spacing: DesignTokens.Space.xs) {
      if progress.phase == .verifying {
        ProgressView().progressViewStyle(.linear)
      } else {
        ProgressView(value: progress.fraction)
      }
      Text(ByteText.progress(progress)).setupFont(.caption).foregroundStyle(.secondary)
        .monospacedDigit()
    }
    .accessibilityElement(children: .combine)
  }
}
