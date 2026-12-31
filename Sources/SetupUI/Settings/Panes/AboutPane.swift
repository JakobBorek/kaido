import AppKit
import SwiftUI
import WingsuitCore

struct AboutPane: View {
  let model: SettingsModel
  @Environment(\.openSetupLink) private var open

  var body: some View {
    let settings = model.settings
    Form {
      Section {
        HStack(spacing: DesignTokens.Space.l) {
          WingsuitIcon(size: 64)
          VStack(alignment: .leading, spacing: 2) {
            Text(AppIdentity.name).setupFont(.hero)
            Text(Self.version()).foregroundStyle(.secondary).textSelection(.enabled)
          }
        }
        .accessibilityElement(children: .combine)
      } footer: {
        Explanation(
          "\(AppIdentity.name) is an independent, original design. It was written from scratch, with no code, artwork or data taken from other assistants. It’s open source under the MIT License."
        )
      }
      if model.updates.isAvailable { UpdateSections(model: model.updates, settings: settings) }
      Section {
        SettingRow("Remix it", detail: "Read the source, follow it, or build your own version") {
          Button("Open on GitHub") { open(AppIdentity.source) }
        }
        Toggle(isOn: settings.binding(\.isDeveloperMode)) {
          Text("Developer mode")
          Text("Shows every step live, and how to make your own version")
        }
      }
      Section("What’s inside") {
        ForEach(Credit.all) { credit in
          LabeledContent {
            Text(credit.license).foregroundStyle(.secondary)
            Button("Source", systemImage: "arrow.up.forward.square") { open(credit.url) }
              .labelStyle(.iconOnly).buttonStyle(.borderless)
              .accessibilityLabel("Source and authors of \(credit.name)")
              .help("Source, authors and license")
          } label: {
            Text(credit.name)
            Text(credit.purpose)
          }
        }
      }
    }
  }

  static func version(_ info: [String: Any]? = Bundle.main.infoDictionary) -> String {
    let version = info?["CFBundleShortVersionString"] as? String
    let revision = info?["WingsuitRevision"] as? String
    guard let version else { return "Development version" }
    // Built from a working copy without a commit, the placeholder is still there.
    // A published version is tagged with its number, which says nothing new.
    guard let revision, !revision.isEmpty, !revision.contains("@"), revision != "v\(version)" else {
      return "Version \(version)"
    }
    return "Version \(version) (\(revision))"
  }
}

/// Work by others that Wingsuit uses, with its license.
struct Credit: Identifiable {
  var name: String
  var purpose: String
  var license: String
  var url: URL
  var id: String { name }

  private init?(_ name: String, _ purpose: String, _ license: String, _ address: String) {
    guard let url = URL(string: address) else { return nil }
    self.name = name
    self.purpose = purpose
    self.license = license
    self.url = url
  }

  /// The links lead to the authors, which is how the licenses ask to be credited.
  static let all: [Credit] = [
    Credit(
      "Caveat", "Handwriting on screen", "SIL OFL 1.1",
      "https://github.com/googlefonts/caveat"),
    Credit(
      "Parakeet TDT 0.6B v3", "Speech recognition", "CC BY 4.0",
      "https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3"),
    Credit(
      "Silero VAD", "Notices when you speak", "MIT", "https://github.com/snakers4/silero-vad"),
    Credit(
      "Smart Turn by Daily", "Hears whether you’ve finished or only paused", "BSD 2-Clause",
      "https://github.com/pipecat-ai/smart-turn"),
    Credit(
      "FluidAudio", "Runs speech recognition", "Apache 2.0",
      "https://github.com/FluidInference/FluidAudio"),
    Credit(
      "Holo 3.1", "Model on this Mac", "Apache 2.0",
      "https://huggingface.co/Hcompany/Holo-3.1-4B"),
    Credit(
      "Granite Embedding", "Finds earlier tasks by their meaning", "Apache 2.0",
      "https://huggingface.co/ibm-granite/granite-embedding-107m-multilingual"),
    Credit("llama.cpp", "Runs local models", "MIT", "https://github.com/ggml-org/llama.cpp"),
  ].compactMap(\.self)
}
