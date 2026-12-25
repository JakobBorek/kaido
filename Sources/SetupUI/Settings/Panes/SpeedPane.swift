import SwiftUI
import WingsuitCore

struct SpeedPane: View {
  var settings: SettingsMirror

  var body: some View {
    Form {
      Section {
        if settings.values.engine == .custom, !settings.values.modelChoices.isEmpty {
          ModelPicker(settings: settings)
        } else {
          Picker("Model speed", selection: settings.binding(\.modelSpeed)) {
            Text("Default").tag(ModelSpeed.standard)
            Text("Fastest").tag(ModelSpeed.fastest)
          }
          .pickerStyle(.segmented)
        }
      } footer: {
        Explanation(LocalizedStringKey(modelExplanation))
      }
      if settings.values.engine == .custom, settings.values.customEndpoint?.usesPlan == true {
        Section {
          Toggle(isOn: settings.binding(\.usesFastPlan)) {
            Text("Fast mode")
            Text(
              "\(ChatGPTPlan.name) answers sooner and writes faster. It uses more of your plan’s limit"
            )
          }
        }
      }
      if settings.values.engine == .claude {
        Section {
          Toggle(isOn: settings.binding(\.drawsWithBetterModel)) {
            Text("Better model for drawings")
            Text(
              "Claude Opus draws, the usual model does everything else. Takes longer and costs more"
            )
          }
        }
      }
      Section {
        Picker("Action speed", selection: settings.binding(\.actionSpeed)) {
          Text("Deliberate").tag(ActionSpeed.deliberate)
          Text("Balanced").tag(ActionSpeed.balanced)
          Text("Fast").tag(ActionSpeed.fast)
        }
        .pickerStyle(.segmented)
        ActionSpeedPreview(speed: settings.values.actionSpeed)
      } footer: {
        Explanation(LocalizedStringKey(actionExplanation))
      }
      Section {
      } footer: {
        Explanation(
          "The two don’t affect each other. Model speed is how fast \(AppIdentity.name) decides, action speed is how fast it clicks and types."
        )
      }
    }
  }

  private var modelExplanation: String {
    if settings.values.engine == .custom, !settings.values.modelChoices.isEmpty {
      return
        "Automatic is quick for everyday things and takes a smarter model by itself when a task is complex. The seconds are for a short task, such as sending a message. The same list is in the menu bar, under Model."
    }
    if settings.values.engine != .claude {
      return "Only for Claude. With your own provider, the model you choose decides the speed."
    }
    if settings.values.claudeModel != nil {
      return "Has no effect while a model is chosen under Engine, Advanced."
    }
    return switch settings.values.modelSpeed {
    case .standard: "Takes a little longer to think and handles difficult tasks best."
    case .fastest: "Decides sooner. Best for simple, everyday tasks."
    }
  }

  private var actionExplanation: String {
    switch settings.values.actionSpeed {
    case .deliberate: "Easy to follow. Good for watching how something is done."
    case .balanced: "Quick, and you can still see what happens."
    case .fast: "Barely any movement. Good when you know the task."
    }
  }
}
