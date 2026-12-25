import SwiftUI
import WingsuitCore

/// What a step shows: a picture, a headline, a sentence or two, and its controls.
struct StepPage: View {
  var model: OnboardingModel
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    VStack(spacing: DesignTokens.Space.l) {
      Spacer(minLength: 0)
      // At the largest sizes the words and controls need the room.
      let isForm = model.step == .key && model.choice == .other
      if !isForm, !typeSize.isAccessibilitySize || [.welcome, .done].contains(model.step) {
        StepPicture(model: model).frame(height: pictureHeight).accessibilityHidden(true)
      }
      VStack(spacing: DesignTokens.Space.s) {
        Text(Self.headline(model.step, model)).setupFont(.hero).accessibilityAddTraits(.isHeader)
        Text(text).setupFont(.body).foregroundStyle(.secondary)
          .frame(maxWidth: 400)
      }
      .multilineTextAlignment(.center)
      .fixedSize(horizontal: false, vertical: true)
      controls.frame(maxWidth: 400)
      Spacer(minLength: 0)
    }
  }

  private var pictureHeight: Double {
    switch model.step {
    case .engine: 84
    case .welcome: 170
    default: 128
    }
  }

  static func headline(_ step: OnboardingStep, _ model: OnboardingModel) -> String {
    switch step {
    case .welcome: "Welcome to \(AppIdentity.name)"
    case .engine: "What should it think with?"
    case .key:
      model.choice == .other
        ? "Add your provider"
        : model.choice == .plan ? "Use your \(ChatGPTPlan.name) plan" : "Add your Claude key"
    case .download: "Get the local model"
    case .screenRecording: "Let it see your screen"
    case .accessibility: "Let it click and type"
    case .microphone: "Talk to it, if you like"
    case .shortcut: "One shortcut opens it"
    case .tryIt: "See it work"
    case .done: model.missing.isEmpty ? "You’re all set" : "Almost ready"
    }
  }

  private var text: String {
    switch model.step {
    case .welcome:
      "Say or type what you want done, and \(AppIdentity.name) does it on your Mac while you watch. It asks before anything important."
    case .engine: "You can change this at any time in Settings."
    case .key where model.choice == .plan:
      "No key and no credit to buy: tasks count against the usage limit of your plan. You sign in at OpenAI, in your browser."
    case .key where model.choice == .other:
      "You pay your provider directly, with your own key. It stays in the macOS Keychain. The price is for your spending limits."
    case .key:
      "Claude is paid by use, with your own key. \(AppIdentity.name) checks it for free and stores it in the macOS Keychain."
    case .download:
      "It runs entirely on this Mac. You can go on with the setup while it downloads."
    case .screenRecording:
      "\(AppIdentity.name) looks at the screen while it works, so it knows where things are. It restarts once after you allow this."
    case .accessibility:
      "This lets \(AppIdentity.name) use the mouse and keyboard. Click or type yourself and it waits until you’re done."
    case .microphone:
      "Your voice becomes text on this Mac. Audio is never saved or sent. Typing always works too."
    case .shortcut:
      "Press it in any app to open \(AppIdentity.name), and again to put it away."
    case .tryIt:
      "\(AppIdentity.name) opens Calculator and adds 2 and 2. Watch its blue cursor, and press Esc twice to stop it."
    case .done:
      model.missing.isEmpty
        ? "Press \(model.shortcut.name) in any app and \(model.services.hasVoice ? "say" : "type") what you need. \(AppIdentity.name) waits in the menu bar."
        : "\(AppIdentity.name) can start working once these are done."
    }
  }

  @ViewBuilder private var controls: some View {
    switch model.step {
    case .welcome: EmptyView()
    case .engine: EngineChoices(model: model)
    case .key where model.choice == .other:
      Form { ProviderFields(endpoint: model.endpoint) }
        .formStyle(.grouped).scrollContentBackground(.hidden)
        .frame(width: 460, height: 350)
    case .key where model.choice == .plan: PlanStep(plan: model.plan)
    case .key: KeyStep(key: model.key) { model.next() }
    case .download: DownloadStep(model: model)
    case .screenRecording, .accessibility, .microphone:
      if let kind = model.step.permission { PermissionStep(kind: kind, model: model) }
    case .shortcut: ShortcutStep(shortcut: model.shortcut)
    case .tryIt: TryItStep(model: model)
    case .done: if !model.missing.isEmpty { MissingList(model: model) }
    }
  }
}

/// A quiet box for controls.
struct StepCard<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    content
      .padding(DesignTokens.Space.m)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(
        .quinary, in: .rect(cornerRadius: DesignTokens.Radius.chip, style: .continuous))
  }
}

private struct EngineChoices: View {
  var model: OnboardingModel

  var body: some View {
    VStack(spacing: DesignTokens.Space.s) {
      row(
        .claude, "cloud", "Claude",
        "Best at hard tasks. Screenshots go to Anthropic’s API, and each task costs a little.")
      if model.plan.isAvailable {
        row(
          .plan, "person.crop.circle", ChatGPTPlan.name,
          "With the plan you already have. No key: tasks count against its usage limit.")
      }
      row(
        .other, "key", "Another provider",
        "OpenAI, Google, OpenRouter, xAI, Mistral, Groq or your own server, with your key.")
      if model.downloads.isAvailable {
        row(
          .local, "laptopcomputer", "This Mac",
          "Free and private. A small model for short tasks\(size).")
        row(
          .both, "arrow.triangle.branch", "Both",
          "Starts with Claude. Switch in Settings whenever you like.")
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Engine")
  }

  private var size: String {
    model.downloads.model(id: nil).map { ", \(ByteText.size($0.downloadBytes)) to download" } ?? ""
  }

  private func row(
    _ choice: EngineChoice, _ symbol: String, _ title: String, _ text: String
  ) -> some View {
    let isChosen = model.choice == choice
    let shape = RoundedRectangle(cornerRadius: DesignTokens.Radius.chip, style: .continuous)
    return Button {
      model.choose(choice)
    } label: {
      HStack(spacing: DesignTokens.Space.m) {
        Image(systemName: symbol).setupFont(.title)
          .foregroundStyle(isChosen ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
          .frame(width: 28)
        VStack(alignment: .leading, spacing: 1) {
          Text(title).setupFont(.headline)
          Text(text).setupFont(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 0)
        Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
          .foregroundStyle(isChosen ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.tertiary))
      }
      .multilineTextAlignment(.leading)
      .padding(.horizontal, DesignTokens.Space.m)
      .padding(.vertical, 9)
      .background(.quinary, in: shape)
      .overlay {
        if isChosen { shape.strokeBorder(Color.accentColor, lineWidth: 1.5) }
      }
      .contentShape(shape)
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
  }
}

private struct KeyStep: View {
  @Bindable var key: KeyEntryModel
  var next: () -> Void
  @Environment(\.openSetupLink) private var open

  var body: some View {
    VStack(spacing: DesignTokens.Space.m) {
      if case .saved(let masked) = key.stored, !key.isReplacing {
        StepCard {
          ViewThatFits(in: .horizontal) {
            HStack {
              saved(masked)
              Spacer()
              state
            }
            VStack(alignment: .leading) {
              saved(masked)
              HStack { state }
            }
          }
        }
      } else {
        KeyField(model: key, takesFocus: true, submit: submit).controlSize(.large)
        if key.problem == nil {
          HStack(spacing: DesignTokens.Space.xs) {
            Text("No key yet?").foregroundStyle(.secondary)
            Button("Create one") { SetupLinks.keys.map(open) }.buttonStyle(.link)
          }
          .setupFont(.callout)
        }
      }
      if let problem = key.problem { StepCard { ProblemView(problem: problem, open: open) } }
    }
  }

  private func saved(_ masked: String) -> some View {
    Text(masked).monospaced().lineLimit(1).fixedSize()
      .environment(\.layoutDirection, .leftToRight)
      .accessibilityLabel("Key ending in \(masked.suffix(4))")
  }

  @ViewBuilder private var state: some View {
    StatusLabel(key.isVerified ? "Works" : "Saved", .good)
    Button("Replace…") { key.startReplacing() }
  }

  private func submit() { Task { if await key.submit() { next() } } }
}

private struct DownloadStep: View {
  var model: OnboardingModel

  var body: some View {
    let downloads = model.downloads
    if let chosen = downloads.model(id: model.settings.values.localModel) {
      StepCard {
        VStack(alignment: .leading, spacing: DesignTokens.Space.s) {
          HStack {
            VStack(alignment: .leading, spacing: 2) {
              Text(chosen.displayName).setupFont(.headline)
              Text(ByteText.size(chosen.downloadBytes)).setupFont(.callout)
                .foregroundStyle(.secondary)
            }
            Spacer()
            switch downloads.state(of: chosen) {
            case .installed: StatusLabel("Ready", .good)
            case .downloading: Button("Pause") { downloads.pause(chosen) }
            case .paused(let bytes):
              Text("\(ByteText.size(bytes)) already here").setupFont(.callout)
                .foregroundStyle(.secondary)
            default: EmptyView()
            }
          }
          if case .downloading(let progress) = downloads.state(of: chosen) {
            DownloadBar(progress: progress)
          }
          if let problem = downloads.problems[chosen.id] { ProblemView(problem: problem) }
        }
      }
    }
  }
}

private struct PermissionStep: View {
  var kind: PermissionKind
  var model: OnboardingModel

  var body: some View {
    let status = model.permissions.status(of: kind)
    VStack(spacing: DesignTokens.Space.s) {
      StepCard {
        HStack(spacing: DesignTokens.Space.m) {
          let isOn = status == .granted || status == .needsRelaunch
          Image(systemName: isOn ? "checkmark.circle.fill" : "circle.dotted")
            .setupFont(.title)
            .foregroundStyle(isOn ? AnyShapeStyle(.green) : AnyShapeStyle(.tertiary))
            .contentTransition(.symbolEffect(.replace))
          VStack(alignment: .leading, spacing: 1) {
            Text(kind.title).setupFont(.headline)
            Text(explain(status)).setupFont(.callout).foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
          Spacer(minLength: 0)
          if model.isRelaunching { ProgressView().controlSize(.small) }
        }
      }
      .accessibilityElement(children: .combine)
      if kind != .microphone, status == .denied {
        StepCard { DragHelper(kind: kind) }
      }
      if kind == .screenRecording, status == .denied {
        // Usually noticed by itself. This is the way on if it ever isn't.
        HStack(spacing: DesignTokens.Space.xs) {
          Text("Already switched on?").foregroundStyle(.secondary)
          Button("Restart \(AppIdentity.name)") { Task { await model.relaunch() } }.buttonStyle(
            .link)
        }
        .setupFont(.callout)
        .disabled(model.isRelaunching)
      }
    }
    .onChange(of: status) { _, new in
      if new == .granted || new == .needsRelaunch {
        AccessibilityNotification.Announcement("\(kind.title) is allowed").post()
      }
    }
  }

  private func explain(_ status: PermissionStatus) -> String {
    switch status {
    case .granted: "Allowed"
    case .needsRelaunch:
      model.isRelaunching
        ? "Allowed. \(AppIdentity.name) restarts now…" : "Allowed. Restart to use it."
    case .notDetermined: "macOS asks you once"
    case .denied: "Switch on \(AppIdentity.name) under Privacy & Security"
    }
  }
}

private struct ShortcutStep: View {
  var shortcut: ShortcutModel

  var body: some View {
    StepCard {
      VStack(alignment: .leading, spacing: DesignTokens.Space.m) {
        HStack {
          Text("Open \(AppIdentity.name)")
          Spacer()
          ShortcutRecorder(model: shortcut)
        }
        ShortcutProblem(model: shortcut)
      }
    }
  }
}

private struct TryItStep: View {
  var model: OnboardingModel

  var body: some View {
    if !model.missing.isEmpty, !model.tryIt.isRunning {
      MissingList(model: model)
    } else {
      status
    }
  }

  @ViewBuilder private var status: some View {
    switch model.tryIt.state {
    case .ready:
      Text("“\(FirstTask.request)”").setupFont(.title).multilineTextAlignment(.center)
    case .running(let text):
      StepCard {
        HStack(spacing: DesignTokens.Space.m) {
          ProgressView().controlSize(.small)
          Text(text).contentTransition(.opacity)
            .animation(DesignTokens.Motion.statusCrossFade, value: text)
        }
      }
    case .waiting(let text): StepCard { StatusLabel(text, .attention) }
    case .finished: StepCard { StatusLabel("Done. That’s how it works with everything.", .good) }
    case .stopped: StepCard { StatusLabel("Stopped. That works at any time.", .neutral) }
    case .failed(let reason): StepCard { ProblemView(problem: SetupProblem(message: reason)) }
    }
  }
}

/// What was skipped, each with a way back.
private struct MissingList: View {
  var model: OnboardingModel
  private var keyTitle: String {
    switch model.choice {
    case .plan: "Your \(ChatGPTPlan.name) plan"
    case .other: "Your provider"
    default: "Claude API key"
    }
  }

  var body: some View {
    StepCard {
      VStack(alignment: .leading, spacing: DesignTokens.Space.s) {
        ForEach(model.missing) { step in
          HStack {
            Image(systemName: "exclamationmark.circle").foregroundStyle(.secondary)
              .accessibilityHidden(true)
            Text(step == .key ? keyTitle : step == .download ? "Local model" : step.title)
            Spacer()
            Button("Set Up") { model.visit(step) }
          }
        }
      }
    }
  }
}
