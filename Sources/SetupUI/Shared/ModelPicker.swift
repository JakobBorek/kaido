import SwiftUI
import WingsuitCore

/// Automatic, or one model for everything, each with how quick it is.
struct ModelPicker: View {
  var settings: SettingsMirror

  var body: some View {
    let values = settings.values
    Picker(selection: settings.binding(\.chosenModel)) {
      Text("Automatic").tag(String?.none)
      Divider()
      ForEach(values.modelChoices) { Text($0.label).tag(Optional($0.id)) }
      if let chosen = values.chosenModel, !values.modelChoices.contains(where: { $0.id == chosen })
      {
        Text(ModelChoice(id: chosen).label).tag(Optional(chosen))
      }
    } label: {
      Text("Model")
      if values.chosenModel == nil, let pair = values.automaticModels {
        Text("\(pair.quick) for simple tasks, \(pair.smart) for complex ones")
      }
    }
  }
}
