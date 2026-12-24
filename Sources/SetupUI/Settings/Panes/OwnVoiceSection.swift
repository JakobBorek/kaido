import SwiftUI
import WingsuitCore

/// "Only listen to me": learning the voice, switching it on and off, and forgetting it.
struct OwnVoiceSection: View {
  let model: VoiceLearningModel
  let settings: SettingsMirror

  var body: some View {
    Section {
      if model.isLearned {
        Toggle(isOn: settings.binding(\.hearsOnlyOwnVoice)) {
          Text("Only listen to me")
          Text("Leaves out everybody whose voice isn’t yours")
        }
      }
      switch model.phase {
      case .idle:
        SettingRow(
          model.isLearned ? "Your voice" : "Only listen to me",
          detail: model.isLearned
            ? "Learned"
            : "Read six sentences, and \(AppIdentity.name) leaves out everybody else"
        ) {
          if model.isLearned { Button("Forget") { model.forget() } }
          Button(model.isLearned ? "Learn Again" : "Teach My Voice…") { model.start() }
        }
      case .downloading(let progress):
        SettingRow("Getting the voice model", detail: "\(model.megabytes) MB, only this once") {
          ProgressView(value: progress).frame(width: 160)
          Button("Cancel") { model.cancel() }
        }
      case .preparing:
        SettingRow("One moment") {
          ProgressView().controlSize(.small)
          Button("Cancel") { model.cancel() }
        }
      case .reading(let number):
        VStack(alignment: .leading, spacing: DesignTokens.Space.s) {
          Text(
            "Read this out in your normal voice, sentence \(number + 1) of \(VoiceLearningModel.sentences.count):"
          )
          .foregroundStyle(.secondary)
          Text(VoiceLearningModel.sentences[number]).font(.title3)
            .fixedSize(horizontal: false, vertical: true)
          HStack {
            ProgressView(value: Double(model.level)).accessibilityLabel("Microphone level")
            Button("Cancel") { model.cancel() }
          }
        }
        .padding(.vertical, DesignTokens.Space.xs)
      }
      if let hint = model.hint { Text(hint).foregroundStyle(.secondary) }
    } footer: {
      Explanation(
        "Best in a quiet room. Your voice is kept as numbers on this Mac, never as a recording, and never leaves it."
      )
    }
  }
}
