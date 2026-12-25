import SwiftUI
import WingsuitCore

/// Company, key, model and price. In Settings and in the first launch.
struct ProviderFields: View {
  @Bindable var endpoint: EndpointModel
  /// Who it is has been chosen already.
  var isFixed = false
  @Environment(\.openSetupLink) private var open

  var body: some View {
    if !isFixed {
      Picker("Provider", selection: $endpoint.service) {
        ForEach(ModelService.all) { Text($0.name).tag(ModelService?.some($0)) }
        Divider()
        Text("Another address").tag(ModelService?.none)
      }
    }
    if endpoint.service == nil {
      TextField("Address", text: $endpoint.address, prompt: Text("localhost:1234"))
        .environment(\.layoutDirection, .leftToRight)
        .onSubmit { Task { await endpoint.test() } }
    }
    LabeledContent("API key") {
      HStack {
        SecureField(
          "API key", text: $endpoint.keyDraft,
          prompt: Text(
            endpoint.hasKey ? "Saved" : endpoint.isOnThisMac ? "If it needs one" : "Paste")
        )
        .labelsHidden()
        .onSubmit { Task { await endpoint.test() } }
        if endpoint.check == .running {
          ProgressView().controlSize(.small)
        } else {
          Button("Check") { Task { await endpoint.test() } }.disabled(endpoint.address.isEmpty)
        }
      }
    }
    if let service = endpoint.service, !endpoint.hasKey, endpoint.keyDraft.isEmpty {
      Button("Get a key from \(service.name)") { open(service.keyPage) }.buttonStyle(.link)
    }
    LabeledContent("Model") {
      HStack {
        TextField("Model", text: $endpoint.modelName, prompt: Text("Name of the model"))
          .labelsHidden()
          .environment(\.layoutDirection, .leftToRight)
        if !endpoint.foundModels.isEmpty {
          Menu("Choose") {
            ForEach((endpoint.suggestions.isEmpty ? endpoint.foundModels : endpoint.suggestions)) {
              model in
              Button(model.id) { endpoint.modelName = model.id }
            }
          }
          .fixedSize()
        }
      }
    }
    if !endpoint.isOnThisMac {
      LabeledContent {
        HStack(spacing: DesignTokens.Space.s) {
          price("reads", $endpoint.inputPrice)
          price("writes", $endpoint.outputPrice)
        }
      } label: {
        Text("Price")
        Text("Dollars per million tokens")
      }
      if let service = endpoint.service {
        Button("See \(service.name)’s prices") { open(service.pricePage) }.buttonStyle(.link)
      }
    }
    if let problem = endpoint.problem { ProblemView(problem: problem) }
  }

  private func price(_ title: String, _ text: Binding<String>) -> some View {
    HStack(spacing: DesignTokens.Space.xs) {
      Text(title).foregroundStyle(.secondary)
      TextField(title, text: text, prompt: Text("0.00")).labelsHidden()
        .multilineTextAlignment(.trailing).monospacedDigit().frame(width: 64)
        .accessibilityLabel("Price for what the model \(title)")
    }
  }
}
