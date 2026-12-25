import SwiftUI
import WingsuitCore

struct EnginePane: View {
  @Bindable var model: SettingsModel

  var body: some View {
    let settings = model.settings
    Form {
      Section {
        Picker("\(AppIdentity.name) thinks with", selection: settings.binding(\.engine)) {
          ForEach(engines, id: \.self) { Text(name(of: $0)).tag($0) }
        }
        .pickerStyle(.segmented)
        if let warning {
          Label(warning, systemImage: "exclamationmark.triangle.fill")
            .symbolRenderingMode(.multicolor).setupFont(.callout)
        }
      } footer: {
        Explanation(LocalizedStringKey(explanation))
      }
      if model.plan.isAvailable { PlanSection(plan: model.plan) }
      if settings.values.engine == .custom, !model.plan.isChosen {
        ProviderSection(endpoint: model.endpoint, settings: settings)
        ClaudeKeySection(key: model.key)
      } else {
        ClaudeKeySection(key: model.key)
        if settings.values.engine != .custom {
          AdvancedSection(key: model.key, settings: settings)
        }
        ProviderSection(endpoint: model.endpoint, settings: settings)
      }
      if model.downloads.isAvailable {
        LocalModelsSection(downloads: model.downloads, settings: settings)
      }
    }
    .task { await model.downloads.refresh() }
    .task { await model.endpoint.load() }
    .task { await model.plan.load() }
  }

  /// Only what this version can do, and always the one that's chosen.
  private var engines: [EngineKind] {
    EngineKind.allCases.filter {
      $0 != .local || model.services.hasLocalEngine || $0 == model.settings.values.engine
    }
  }

  private func name(of engine: EngineKind) -> String {
    switch engine {
    case .claude: "Claude"
    case .local: "This Mac"
    case .custom: model.settings.values.customEndpoint?.name ?? "Your own provider"
    }
  }

  private var explanation: String {
    switch model.settings.values.engine {
    case .claude:
      "Claude handles the hardest tasks. While \(AppIdentity.name) works, screenshots and text go to Anthropic’s API, and each task costs a little."
    case .local:
      "A smaller model on this Mac. Free and private, best for short tasks in familiar apps."
    case .custom where model.plan.isChosen:
      "While \(AppIdentity.name) works, screenshots and text go to OpenAI, and tasks count against your \(ChatGPTPlan.name) plan."
    case .custom:
      model.settings.values.customEndpoint?.isLoopback == true
        ? "A model server you run yourself on this Mac."
        : "While \(AppIdentity.name) works, screenshots and text go to the provider you chose, and you pay them directly."
    }
  }

  /// What's missing before the chosen engine can work.
  private var warning: String? {
    switch model.settings.values.engine {
    case .claude: model.key.stored == .none ? "Add your key below to use Claude." : nil
    case .local:
      if !model.downloads.isAvailable {
        "Local models aren’t part of this version yet."
      } else if model.downloads.isInstalled(model.settings.values.localModel) {
        nil
      } else if model.downloads.activeProgress != nil {
        "The model is still downloading."
      } else {
        "Download a model below to use this Mac."
      }
    case .custom where model.plan.isChosen:
      model.plan.isSignedIn ? nil : "Sign in below to use your \(ChatGPTPlan.name) plan."
    case .custom: model.endpoint.isConfigured ? nil : "Add your provider and key below to use it."
    }
  }
}

private struct ClaudeKeySection: View {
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
    } header: {
      Text("Claude")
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

private struct LocalModelsSection: View {
  var downloads: ModelDownloads
  var settings: SettingsMirror

  var body: some View {
    Section("This Mac") {
      ForEach(downloads.models) { model in
        ModelRow(
          model: model, downloads: downloads,
          isChosen: downloads.model(id: settings.values.localModel)?.id == model.id,
          isInUse: settings.values.engine == .local,
          choose: { settings.set(\.localModel, to: model.id) })
      }
    }
  }
}

private struct ModelRow: View {
  var model: LocalModelSpec
  var downloads: ModelDownloads
  var isChosen: Bool
  /// Wingsuit thinks with a local model at the moment.
  var isInUse: Bool
  var choose: () -> Void
  @State private var asksToDelete = false

  var body: some View {
    VStack(alignment: .leading, spacing: DesignTokens.Space.s) {
      LabeledContent {
        controls
      } label: {
        ViewThatFits(in: .horizontal) {
          HStack(spacing: DesignTokens.Space.s) { name }
          VStack(alignment: .leading, spacing: 2) { name }
        }
        Text(facts)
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
      Text("This frees \(ByteText.size(model.downloadBytes)). You can download it again later.")
    }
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
    return "\(ByteText.size(model.downloadBytes)) · uses \(ByteText.size(memory)) of memory"
  }

  @ViewBuilder private var controls: some View {
    switch downloads.state(of: model) {
    case .unknown: ProgressView().controlSize(.small)
    case .notInstalled: Button("Download") { downloads.download(model) }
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

private struct ProviderSection: View {
  var endpoint: EndpointModel
  var settings: SettingsMirror
  @State private var asksToRemove = false
  private var isInUse: Bool { settings.values.engine == .custom && endpoint.isConfigured }

  var body: some View {
    Section {
      ProviderFields(endpoint: endpoint)
      HStack {
        if case .reachable = endpoint.check { StatusLabel("Key works", .good) }
        Spacer()
        if endpoint.isConfigured {
          Button("Remove…", role: .destructive) { asksToRemove = true }
        }
        Button(isInUse ? "Save" : "Save and Use") {
          Task { if await endpoint.save() { settings.set(\.engine, to: .custom) } }
        }
        .disabled(!endpoint.hasChanges && isInUse)
      }
    } header: {
      Text("Your own provider")
    } footer: {
      Explanation(
        "Any model that sees pictures and uses tools. \(AppIdentity.name) is tuned on Claude, so others may be slower or less exact. The key stays in the macOS Keychain and goes only to the provider you chose."
      )
    }
    .confirmationDialog("Remove this provider?", isPresented: $asksToRemove) {
      Button("Remove", role: .destructive) { Task { await endpoint.remove() } }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Its key is deleted from this Mac.")
    }
  }
}

private struct AdvancedSection: View {
  var key: KeyEntryModel
  var settings: SettingsMirror

  var body: some View {
    Section {
      Picker("Claude model", selection: settings.binding(\.claudeModel)) {
        Text("Chosen by model speed").tag(String?.none)
        if !key.models.isEmpty || settings.values.claudeModel != nil { Divider() }
        ForEach(key.models) {
          Text(ModelChoice(id: $0.id, name: $0.displayName).label).tag(Optional($0.id))
        }
        if let missing {
          Text(key.models.isEmpty ? missing : "\(missing) (not available)").tag(Optional(missing))
        }
      }
      .disabled(!key.hasKey)
    } header: {
      Text("Advanced")
    } footer: {
      if key.hasKey, key.models.isEmpty {
        HStack {
          Explanation("The list comes from Claude. Loading it is free.")
          Button("Load List") { Task { await key.verify() } }
            .disabled(key.activity != .idle)
        }
      } else if settings.values.claudeModel != nil {
        Explanation("While a model is chosen here, the model speed under Speed has no effect.")
      }
    }
  }

  /// A saved choice that isn't in the list.
  private var missing: String? {
    settings.values.claudeModel.flatMap { chosen in
      key.models.contains { $0.id == chosen } ? nil : chosen
    }
  }
}
