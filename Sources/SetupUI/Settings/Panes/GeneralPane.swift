import SwiftUI
import WingsuitCore

struct GeneralPane: View {
  @Bindable var model: SettingsModel

  /// A corner, or nil for the spot the bar was dragged to.
  private var position: Binding<BarCorner?> {
    Binding {
      model.settings.values.barSpot == nil ? model.settings.values.barCorner : nil
    } set: { corner in
      guard let corner else { return }
      model.settings.set(\.barCorner, to: corner)
      model.settings.set(\.barSpot, to: nil)
    }
  }

  var body: some View {
    let settings = model.settings
    Form {
      Section {
        SettingRow("Open \(AppIdentity.name)", detail: "Works in every app") {
          ShortcutRecorder(model: model.shortcut)
        }
        ShortcutProblem(model: model.shortcut)
        Picker(selection: position) {
          if settings.values.barSpot != nil { Text("Where you put it").tag(BarCorner?.none) }
          Text("Top left").tag(BarCorner?.some(.topLeft))
          Text("Top center").tag(BarCorner?.some(.topCenter))
          Text("Top right").tag(BarCorner?.some(.topRight))
        } label: {
          Text("Position on screen")
          Text("Or drag it anywhere")
        }
      }
      Section {
        Picker("Appearance", selection: settings.binding(\.appearance)) {
          Text("Automatic").tag(AppAppearance.system)
          Text("Light").tag(AppAppearance.light)
          Text("Dark").tag(AppAppearance.dark)
        }
        .pickerStyle(.segmented)
        Toggle(isOn: settings.binding(\.showsOwnWords)) {
          Text("Show what I say")
          Text(
            "Your words appear above the answer while you speak. Off: only what \(AppIdentity.name) does and says."
          )
        }
      }
      Section {
        SettingRow("Custom instructions", detail: instructions) {
          Button("Edit…") { model.isEditingInstructions = true }
        }
      }
      Section {
        Toggle("Show in the Dock", isOn: settings.binding(\.showsDockIcon))
        Toggle("Play sounds", isOn: settings.binding(\.sounds))
      } footer: {
        if !settings.values.showsDockIcon {
          Explanation(
            "\(AppIdentity.name) stays in the menu bar. You can open Settings and quit from there.")
        }
      }
      Section {
        Toggle(isOn: settings.binding(\.keepsSessionLogs)) {
          Text("Keep session logs")
          Text("Also saves screenshots of what \(AppIdentity.name) saw. Deleted after 7 days.")
        }
      }
      MemoriesSection(settings: model.settings, isSecret: model.services.isSecret)
      if let runSetup = model.runSetup {
        Section {
          SettingRow("Setup", detail: "Go through the first steps again") {
            Button("Open Setup…", action: runSetup)
          }
        }
      }
    }
  }

  private var instructions: String {
    let text = model.settings.values.customInstructions
      .trimmingCharacters(in: .whitespacesAndNewlines)
    guard let first = text.split(whereSeparator: \.isNewline).first else {
      return "Tell \(AppIdentity.name) how you like things done"
    }
    return first.count > 80 ? first.prefix(80) + "…" : String(first)
  }
}
