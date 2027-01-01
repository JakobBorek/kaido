import SwiftUI
import WingsuitCore

struct VoicePane: View {
  @Bindable var model: SettingsModel

  var body: some View {
    Form {
      if !model.services.hasVoice {
        Section { StatusLabel("Voice isn’t part of this version yet. Please type.", .neutral) }
      }
      controls.disabled(!model.services.hasVoice)
    }
    .task { await model.speech.refresh() }
    .task { await model.permissions.follow() }
  }

  @ViewBuilder private var controls: some View {
    let settings = model.settings
    Section {
      Toggle(isOn: settings.binding(\.voiceOnStart)) {
        Text("Listen when \(AppIdentity.name) opens")
        Text("You can always switch with ⌘D. Say “hide” and it’s gone until you call it")
      }
      Toggle(isOn: settings.binding(\.listensForName)) {
        Text("Open with “Hey \(AppIdentity.name)”")
        Text(
          "The microphone stays on for this, so macOS shows its orange dot. What it hears stays in this Mac’s memory for a few seconds and is never saved or sent. Parakeet only"
        )
      }
      Toggle(isOn: settings.binding(\.spokenReplies)) {
        Text("Speak replies")
        Text("Start talking and \(AppIdentity.name) stops to listen")
      }
    }
    Section {
      Toggle(isOn: settings.binding(\.lowersMusic)) {
        Text("Turn music down while you speak")
        Text("And back up when you've finished. Counts from the next start of \(AppIdentity.name)")
      }
      Toggle(isOn: settings.binding(\.sparesHeadphones)) {
        Text("Keep the sound of wireless headphones")
        Text(
          "\(AppIdentity.name) listens through the Mac. Through theirs, music would sound like a phone call"
        )
      }
      Toggle(isOn: settings.binding(\.hearsOnlyNearVoice)) {
        Text("Only listen to the closest voice")
        Text(
          "Leaves out other voices further away. When it isn’t sure, it keeps the words. Parakeet only"
        )
      }
    }
    if model.voice.isAvailable { OwnVoiceSection(model: model.voice, settings: settings) }
    Section {
      Toggle(isOn: settings.binding(\.checksNames)) {
        Text("Look up names and foreign words")
        Text(
          "In a dictation, a sentence with a word \(AppIdentity.name) doesn’t know goes to your AI, which spells it: “Mas Que Nada” instead of “Maskinada”. Everything else you dictate stays on this Mac"
        )
      }
    }
    VocabularySection(settings: settings)
    Section {
      PermissionRow(kind: .microphone, model: model.permissions)
    }
    Section {
      Picker("Speech recognition", selection: settings.binding(\.speechEngine)) {
        Text("Parakeet").tag(SpeechEngineKind.parakeet)
        Text("Built into macOS").tag(SpeechEngineKind.system)
      }
      ForEach(model.speech.engines, id: \.kind) { engine in
        if engine.kind == settings.values.speechEngine { status(of: engine) }
      }
      if let problem = model.speech.problem {
        ProblemView(problem: SetupProblem(message: problem))
      }
    } footer: {
      Explanation(
        settings.values.speechEngine == .parakeet
          ? "Parakeet understands 25 European languages. For others, try the one built into macOS. Your voice is turned into text on this Mac and never saved."
          : "Needs no download. Your voice is turned into text on this Mac and never saved.")
    }
  }

  @ViewBuilder private func status(of engine: SpeechEngineInfo) -> some View {
    SettingRow(engine.displayName) {
      switch model.speech.state(of: engine.kind) {
      case .unknown: ProgressView().controlSize(.small)
      case .installed: StatusLabel("Ready", .good)
      case .needsDownload:
        Button("Download \(ByteText.size(Int64(engine.downloadMegabytes) * 1_000_000))") {
          Task { await model.speech.download(engine.kind) }
        }
      case .downloading(let progress):
        ProgressView(value: progress).frame(width: 160)
          .accessibilityLabel("Downloading \(engine.displayName)")
      }
    }
  }
}

/// One permission with its state and the button that helps.
struct PermissionRow: View {
  var kind: PermissionKind
  var model: PermissionsModel

  var body: some View {
    SettingRow(kind.title, detail: kind.purpose) {
      switch model.status(of: kind) {
      case .granted: StatusLabel("Allowed", .good)
      case .needsRelaunch:
        StatusLabel("Restart needed", .attention)
        Button("Restart \(AppIdentity.name)") { Task { await model.service.relaunch() } }
      case .denied:
        StatusLabel("Off", .neutral)
        Button("Open System Settings") { Task { await model.openSettings(for: kind) } }
      case .notDetermined:
        Button("Allow…") { Task { await model.ask(for: kind) } }.disabled(model.isAsking)
      }
    }
  }
}
