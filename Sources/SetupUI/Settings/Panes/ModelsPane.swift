import SwiftUI
import WingsuitCore

/// Which AI thinks. One list of everything there is, and one page for each with only what belongs to it.
struct ModelsPane: View {
  @Bindable var model: SettingsModel

  var body: some View {
    Group {
      switch model.openSource {
      case nil: overview
      case .source(let source)?: page(source)
      case .adding?: AddProviderPage(model: model)
      }
    }
    // A page starts at its top, and so does the list when somebody comes back.
    .id(model.openSource)
    .task { await model.downloads.refresh() }
    .task { await model.endpoint.load() }
    .task { await model.plan.load() }
  }

  // MARK: The list

  private var overview: some View {
    Form {
      Section {
        ForEach(sources) { source in
          SourceRow(
            state: SourceState(source, model), isInUse: source == model.settings.values.source,
            use: { use(source) }, open: { model.openSource = .source(source) })
        }
      } header: {
        Text("\(AppIdentity.name) thinks with")
      } footer: {
        Explanation(LocalizedStringKey(whereItGoes))
      }
      Section {
        Button {
          model.openSource = .adding
        } label: {
          Label("Add Provider…", systemImage: "plus")
        }
        .buttonStyle(.link)
      } footer: {
        Explanation(
          "OpenAI, Google, OpenRouter, a server of your own, or a program on this Mac such as LM Studio."
        )
      }
    }
  }

  private var sources: [AISource] {
    model.settings.values.sources.filter {
      switch $0 {
      case .local: model.downloads.isAvailable || model.settings.values.engine == .local
      case .plan: model.plan.isAvailable
      default: true
      }
    }
  }

  /// Uses it, or opens its page when something is missing.
  private func use(_ source: AISource) {
    guard SourceState(source, model).isReady else { return model.openSource = .source(source) }
    if source == .plan { model.plan.use() } else { model.settings.change { $0.use(source) } }
  }

  private var whereItGoes: String {
    switch model.settings.values.source {
    case .local: "Everything stays on this Mac, also without internet. It costs nothing."
    case .plan:
      "While \(AppIdentity.name) works, screenshots and text go to OpenAI, and tasks count against your \(ChatGPTPlan.name) plan."
    case .claude:
      "While \(AppIdentity.name) works, screenshots and text go to Anthropic, and each task costs a little."
    case .provider(let url):
      CustomEndpoint.isLoopback(url)
        ? "Everything goes to the program you run on this Mac."
        : "While \(AppIdentity.name) works, screenshots and text go to the provider you chose, and you pay them directly."
    }
  }

  // MARK: One of them

  private func page(_ source: AISource) -> some View {
    let state = SourceState(source, model)
    return Form {
      Section {
        HStack(spacing: DesignTokens.Space.m) {
          SourceIcon(source: source, size: 34)
          VStack(alignment: .leading, spacing: 1) {
            Text(state.name).setupFont(.title)
            Text(state.detail).foregroundStyle(.secondary)
          }
          Spacer()
          if source == model.settings.values.source {
            StatusLabel(
              state.isReady ? "In use" : "Not ready yet", state.isReady ? .good : .waiting)
          } else if state.isReady {
            Button("Use") { use(source) }.buttonStyle(.borderedProminent)
          }
        }
        .accessibilityElement(children: .contain)
      } header: {
        BackButton { model.openSource = nil }
      }
      switch source {
      case .local: LocalPage(model: model)
      case .plan: PlanPage(model: model)
      case .claude: ClaudePage(model: model)
      case .provider(let url): ProviderPage(model: model, url: url)
      }
    }
  }
}

/// What the list says about one of them.
@MainActor
struct SourceState {
  var name: String
  var detail: String
  var isReady: Bool

  init(_ source: AISource, _ model: SettingsModel) {
    let values = model.settings.values
    switch source {
    case .local:
      name = "On this Mac"
      let chosen = model.downloads.model(id: values.localModel)
      isReady = model.downloads.isInstalled(values.localModel)
      if let progress = model.downloads.activeProgress, !isReady {
        detail =
          "Downloading, \(progress.fraction.formatted(.percent.precision(.fractionLength(0))))"
      } else if isReady, let chosen, let better = model.downloads.better(than: chosen) {
        let size = ByteText.size(model.downloads.missingBytes(for: [better]))
        detail =
          "\(chosen.displayName). \(better.displayName) knows its way better, only \(size) more"
      } else if isReady, let chosen {
        detail = "\(chosen.displayName). Free, private, works offline"
      } else {
        detail = "Free, private, works offline. Download a model to start"
      }
    case .plan:
      name = ChatGPTPlan.name
      isReady = model.plan.isSignedIn
      detail =
        isReady
        ? "Your plan. " + Self.models(of: values.planEndpoint) : "Sign in, and your plan pays"
    case .claude:
      name = "Claude"
      isReady = model.key.hasKey
      detail =
        isReady
        ? "Your API key. \(values.claudeModel.map(WingsuitSettings.name) ?? "Picks the model itself")"
        : "Needs an API key. Best for the hardest tasks"
    case .provider(let url):
      let provider = values.provider(at: url)
      name = provider?.name ?? url.host() ?? "Provider"
      isReady = provider != nil
      detail = provider?.model ?? ""
    }
  }

  private static func models(of plan: CustomEndpoint?) -> String {
    guard let plan else { return "Picks the model itself" }
    return plan.smarterModel == nil
      ? WingsuitSettings.name(of: plan.model) : "Picks the model itself"
  }
}

private struct SourceRow: View {
  var state: SourceState
  var isInUse: Bool
  var use: () -> Void
  var open: () -> Void

  var body: some View {
    HStack(spacing: DesignTokens.Space.m) {
      Button(action: use) {
        HStack(spacing: DesignTokens.Space.m) {
          Image(systemName: isInUse ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(isInUse ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
            .imageScale(.large).accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 1) {
            Text(state.name).fontWeight(isInUse ? .semibold : .regular)
            Text(state.detail).setupFont(.callout).foregroundStyle(.secondary).lineLimit(2)
          }
          Spacer(minLength: 0)
        }
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Use \(state.name). \(state.detail)")
      .accessibilityAddTraits(isInUse ? .isSelected : [])
      Button(state.isReady ? "Options…" : "Set Up…", action: open)
        .accessibilityLabel("\(state.isReady ? "Options" : "Set up") \(state.name)")
    }
    .padding(.vertical, 2)
  }
}

struct SourceIcon: View {
  var source: AISource
  var size: Double

  var body: some View {
    Image(systemName: symbol)
      .font(.system(size: size * 0.5, weight: .medium)).foregroundStyle(.white)
      .frame(width: size, height: size)
      .background(color.gradient, in: .rect(cornerRadius: size * 0.24, style: .continuous))
      .accessibilityHidden(true)
  }

  private var symbol: String {
    switch source {
    case .local: "laptopcomputer"
    case .plan: "person.crop.circle"
    case .claude: "key"
    case .provider(let url): CustomEndpoint.isLoopback(url) ? "server.rack" : "building.2"
    }
  }

  private var color: Color {
    switch source {
    case .local: .green
    case .plan: .gray
    case .claude: .orange
    case .provider: .blue
    }
  }
}

struct BackButton: View {
  var action: () -> Void

  var body: some View {
    Button(action: action) {
      Label("All models", systemImage: "chevron.backward")
    }
    .buttonStyle(.link)
    .keyboardShortcut("[", modifiers: .command)
  }
}

// MARK: Their pages

private struct LocalPage: View {
  var model: SettingsModel

  var body: some View {
    if model.downloads.isAvailable {
      LocalModelsSection(downloads: model.downloads, settings: model.settings)
    } else {
      Section { StatusLabel("Local models aren’t part of this version yet.", .neutral) }
    }
  }
}

private struct PlanPage: View {
  var model: SettingsModel

  var body: some View {
    let settings = model.settings
    PlanSection(plan: model.plan)
    if model.plan.isSignedIn {
      Section {
        if model.plan.isInUse, !settings.values.modelChoices.isEmpty {
          ModelPicker(settings: settings)
        }
        Toggle(isOn: settings.binding(\.usesFastPlan)) {
          Text("Fast mode")
          Text("Answers sooner and writes faster. It uses more of your plan’s limit")
        }
      } footer: {
        Explanation(
          "Automatic is quick for everyday things and takes a smarter model by itself when a task is complex. The seconds are for a short task, such as sending a message."
        )
      }
    }
  }
}

private struct ClaudePage: View {
  var model: SettingsModel

  var body: some View {
    let settings = model.settings
    ClaudeKeySection(key: model.key)
    ClaudePlanSection()
    if model.key.hasKey {
      Section {
        Picker("Model", selection: settings.binding(\.claudeModel)) {
          Text("Automatic").tag(String?.none)
          Divider()
          ForEach(choices) { Text($0.label).tag(Optional($0.id)) }
        }
        if settings.values.claudeModel == nil {
          Picker("Speed", selection: settings.binding(\.modelSpeed)) {
            Text("Default").tag(ModelSpeed.standard)
            Text("Fastest").tag(ModelSpeed.fastest)
          }
          .pickerStyle(.segmented)
        }
        Toggle(isOn: settings.binding(\.drawsWithBetterModel)) {
          Text("Better model for drawings")
          Text("Claude Opus draws, the usual model does the rest. Takes longer and costs more")
        }
      } footer: {
        if settings.values.claudeModel == nil {
          Explanation(
            settings.values.modelSpeed == .fastest
              ? "Decides sooner. Best for simple, everyday tasks."
              : "Takes a little longer to think and handles difficult tasks best.")
        }
      }
      if model.plan.isSignedIn {
        Section {
          Toggle(isOn: settings.binding(\.usesPlanAsBackup)) {
            Text("Go on with \(ChatGPTPlan.name) when Claude can’t be paid")
            Text(
              "Without credit, or at your spending limit, tasks go to OpenAI and your plan. \(AppIdentity.name) tells you when that happens"
            )
          }
        }
      }
    }
  }

  /// The usual ones, and those the key has shown to be there.
  private var choices: [ModelChoice] {
    var all = WingsuitSettings.claudeChoices
    all += model.key.models.map { ModelChoice(id: $0.id, name: $0.displayName) }
      .filter { found in !all.contains { $0.id == found.id } }
    if let chosen = model.settings.values.claudeModel, !all.contains(where: { $0.id == chosen }) {
      all.append(ModelChoice(id: chosen))
    }
    return all
  }
}

private struct ProviderPage: View {
  var model: SettingsModel
  var url: URL
  @State private var asksToRemove = false

  var body: some View {
    let endpoint = model.endpoint
    Section {
      ProviderFields(endpoint: endpoint, isFixed: true)
      HStack {
        Button("Remove…", role: .destructive) { asksToRemove = true }
        Spacer()
        if case .reachable = endpoint.check { StatusLabel("Key works", .good) }
        Button("Save") {
          Task {
            guard await endpoint.save() else { return }
            // With another address it's another provider.
            if let new = endpoint.savedURL, new != url {
              model.openSource = .source(.provider(new))
            }
          }
        }
        .disabled(!endpoint.hasChanges)
      }
    } footer: {
      Explanation("The key stays in the macOS Keychain and goes only to this provider.")
    }
    .onAppear {
      if let provider = model.settings.values.provider(at: url) { endpoint.edit(provider) }
    }
    .confirmationDialog("Remove this provider?", isPresented: $asksToRemove) {
      Button("Remove", role: .destructive) {
        Task {
          await endpoint.remove()
          model.openSource = nil
        }
      }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Its key is deleted from this Mac.")
    }
  }
}

/// First who, then the key and the model.
private struct AddProviderPage: View {
  var model: SettingsModel
  @State private var hasChosen = false

  var body: some View {
    let endpoint = model.endpoint
    Form {
      if hasChosen {
        Section {
          ProviderFields(endpoint: endpoint, isFixed: true)
          HStack {
            Spacer()
            if case .reachable = endpoint.check { StatusLabel("Key works", .good) }
            Button("Add and Use") {
              Task {
                guard await endpoint.save(), let url = endpoint.savedURL else { return }
                model.settings.change { $0.use(.provider(url)) }
                model.openSource = nil
              }
            }
            .buttonStyle(.borderedProminent)
          }
        } header: {
          VStack(alignment: .leading, spacing: DesignTokens.Space.s) {
            Button {
              hasChosen = false
            } label: {
              Label("Other provider", systemImage: "chevron.backward")
            }
            .buttonStyle(.link)
            Text(endpoint.service?.name ?? "Your own address")
          }
        } footer: {
          VStack(alignment: .leading, spacing: DesignTokens.Space.xs) {
            Explanation(
              "Any model that sees pictures and uses tools. The key stays in the macOS Keychain and goes only to this provider."
            )
            if let note = endpoint.service?.note { Explanation("\(note)") }
          }
        }
      } else {
        Section {
          ForEach(ModelService.all) { service in
            row(service.name, service.offer ?? "With your API key") { endpoint.add(service) }
          }
        } header: {
          VStack(alignment: .leading, spacing: DesignTokens.Space.s) {
            BackButton { model.openSource = nil }
            Text("Who should think?")
          }
        }
        Section("On this Mac or in your network") {
          ForEach(ModelService.onThisMac, id: \.name) { program in
            row(program.name, "Runs on this Mac, free") {
              endpoint.add(nil, address: program.address)
            }
          }
          row("Another address", "Any server that speaks the OpenAI format") { endpoint.add(nil) }
        }
      }
    }
  }

  private func row(_ name: String, _ detail: String, _ choose: @escaping () -> Void) -> some View {
    SettingRow(name, detail: detail) {
      Button("Choose") {
        choose()
        hasChosen = true
      }
      .accessibilityLabel("Choose \(name)")
    }
  }
}
