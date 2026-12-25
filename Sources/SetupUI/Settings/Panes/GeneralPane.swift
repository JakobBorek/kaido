import SwiftUI
import WingsuitCore

struct GeneralPane: View {
  @Bindable var model: SettingsModel

  var body: some View {
    let settings = model.settings
    Form {
      Section {
        SettingRow("Open \(AppIdentity.name)", detail: "Works in every app") {
          ShortcutReset(shortcut: model.shortcut)
          ShortcutRecorder(model: model.shortcut)
        }
        ShortcutProblem(model: model.shortcut)
        Picker(selection: settings.binding(\.homeCorner)) {
          Text("Top left").tag(BarCorner.topLeft)
          Text("Top center").tag(BarCorner.topCenter)
          Text("Top right").tag(BarCorner.topRight)
        } label: {
          Text("Opens at")
          Text("You can drag it anywhere. It opens here again next time")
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
        Picker(selection: settings.binding(\.actionSpeed)) {
          Text("Slow").tag(ActionSpeed.deliberate)
          Text("Medium").tag(ActionSpeed.balanced)
          Text("Fast").tag(ActionSpeed.fast)
        } label: {
          Text("Clicks and typing")
          Text(speed)
        }
        .pickerStyle(.segmented)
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
      ShortcutSections()
      if let runSetup = model.runSetup {
        Section {
          SettingRow("Setup", detail: "Go through the first steps again") {
            Button("Open Setup…", action: runSetup)
          }
        }
      }
    }
  }

  private var speed: String {
    switch model.settings.values.actionSpeed {
    case .deliberate: "Easy to follow. Good for watching how something is done"
    case .balanced: "Quick, and you can still see what happens"
    case .fast: "Barely any movement"
    }
  }
}
