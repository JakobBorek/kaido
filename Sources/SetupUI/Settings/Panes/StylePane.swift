import SwiftUI
import WingsuitCore

struct StylePane: View {
  @Bindable var model: StyleModel
  let settings: SettingsMirror

  var body: some View {
    let style = model.style
    Form {
      Section {
        Toggle(isOn: Binding(get: { style.isOn }, set: { model.setOn($0) })) {
          Text("Write in my style")
          Text("For emails, messages and posts \(AppIdentity.name) writes in your name")
        }
      }
      Section {
        ForEach(style.samples, id: \.self) { sample in
          LabeledContent {
            Button("Remove", systemImage: "minus.circle") { model.remove(sample) }
              .labelStyle(.iconOnly).buttonStyle(.borderless)
          } label: {
            Text(sample).lineLimit(2)
          }
        }
        TextField(
          "A text of yours", text: $model.draft,
          prompt: Text("Paste an email or message you wrote"), axis: .vertical
        )
        .labelsHidden().lineLimit(3...8)
        HStack {
          if model.isLearning {
            ProgressView().controlSize(.small)
            Text("Reading your texts").foregroundStyle(.secondary)
          }
          Spacer()
          Button("Add Text") { model.add() }.disabled(!model.canAdd)
          Button("Learn My Style") { Task { await model.learn() } }
            .buttonStyle(.borderedProminent).disabled(!model.canLearn)
        }
        if let problem = model.problem { ProblemView(problem: SetupProblem(message: problem)) }
      } header: {
        Text("Your own texts")
      } footer: {
        Explanation(
          "Three to five are best: one to a friend, one that’s formal. They’re saved on this Mac. To learn from them and to write for you, they go to the model you chose."
        )
      }
      Section {
        TextField(
          "Your style", text: Binding(get: { style.summary }, set: { model.setSummary($0) }),
          prompt: Text("Starts with hey. Short sentences, hardly any capitals, no formal ending."),
          axis: .vertical
        )
        .labelsHidden().lineLimit(4...12)
      } header: {
        Text("Your style")
      } footer: {
        Explanation("Learned from your texts. Change it however you like, or write it yourself.")
      }
      Section {
        TextField(
          "How it talks to you", text: settings.binding(\.manner),
          prompt: Text("Relaxed, like a friend. Short answers, a joke now and then."),
          axis: .vertical
        )
        .labelsHidden().lineLimit(2...6)
      } header: {
        Text("How \(AppIdentity.name) talks to you")
      } footer: {
        Explanation("Its own manner, when it answers or asks you something.")
      }
    }
  }
}
