import CoreImage.CIFilterBuiltins
import SwiftUI
import WingsuitCore

struct CodingPane: View {
  @Bindable var model: SettingsModel
  @State private var team: [CodingMember]?
  @State private var isChoosing = false
  @State private var asksToDisconnect = false
  @Environment(\.openSetupLink) private var open

  var body: some View {
    Form {
      Section {
        ForEach(CodingWorker.allCases, id: \.self) { worker in
          MemberRow(worker: worker, member: team?.first { $0.worker == worker })
        }
      } header: {
        Text("Who writes the code")
      } footer: {
        Explanation(
          "Say “build me a website for my bakery”. \(AppIdentity.name) makes a plan, gives the pieces to Codex and Claude, tests what they bring, lets one check the other, and goes on until it’s right. It uses the plans you’re signed in with, and whoever has more left does more. Neither ever sees a password."
        )
      }
      Section {
        SettingRow("New projects go to", detail: folder.replacing(home, with: "~")) {
          Button("Change…") { isChoosing = true }
        }
      }
      if model.phone.isAvailable { phone }
    }
    .task { team = await model.services.coding?.team() }
    .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.folder]) { result in
      if let url = try? result.get() { model.settings.set(\.codingFolder, to: url.path) }
    }
    .confirmationDialog("Disconnect your phone?", isPresented: $asksToDisconnect) {
      Button("Disconnect", role: .destructive) { Task { await model.phone.disconnect() } }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("\(AppIdentity.name) forgets the key of your bot. The bot itself stays in Telegram.")
    }
  }

  private var home: String { FileManager.default.homeDirectoryForCurrentUser.path }
  private var folder: String { model.settings.values.codingPlace.path }

  @ViewBuilder private var phone: some View {
    let phone = model.phone
    Section {
      switch phone.step {
      case .off, .checking:
        SettingRow("1. Make a bot", detail: "Write /newbot to BotFather and choose a name") {
          Button("Open Telegram") { open(PhoneModel.maker) }
        }
        LabeledContent {
          HStack {
            SecureField("Key", text: Bindable(phone).key, prompt: Text("123456789:AA…"))
              .labelsHidden().frame(minWidth: 180)
              .onSubmit { Task { await phone.connect() } }
            Button("Connect") { Task { await phone.connect() } }
              .disabled(phone.key.isEmpty || phone.step == .checking)
          }
        } label: {
          Text("2. Paste its key")
          Text("BotFather shows it at the end. It stays in your Keychain")
        }
      case .waiting(let link):
        HStack(spacing: DesignTokens.Space.l) {
          QRCode(text: link.absoluteString).frame(width: 116, height: 116)
          VStack(alignment: .leading, spacing: DesignTokens.Space.s) {
            Text("3. Scan this and press Start").setupFont(.headline)
            Text("Then your bot knows that it’s you, and talks to nobody else.")
              .setupFont(.callout).foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
            Button("Telegram is on this Mac") { open(link) }.buttonStyle(.link)
          }
          Spacer(minLength: 0)
        }
        .padding(.vertical, DesignTokens.Space.xs)
      case .connected:
        SettingRow("Connected", detail: phone.bot.map { "@\($0)" }) {
          Button("Send a Test") { Task { await phone.greet() } }.disabled(phone.isGreeting)
        }
        Toggle(isOn: model.settings.binding(\.phoneOnlyCodes)) {
          Text("Only coding projects from my phone")
          Text(
            "Otherwise whatever you write or say there is done on this Mac while it’s unlocked, as if you were sitting in front of it. Whoever has your Telegram can do that too"
          )
        }
        HStack {
          Spacer()
          Button("Disconnect…", role: .destructive) { asksToDisconnect = true }
        }
      }
      if let problem = phone.problem { ProblemView(problem: SetupProblem(message: problem)) }
    } header: {
      Text("Your phone")
    } footer: {
      Explanation(
        "Write to your bot or send it a voice message, and \(AppIdentity.name) does it on this Mac. When a project is finished you get a message with a picture of it. If something can’t be decided without you, you get two buttons, Yes and No. That works while you’re away and the Mac is locked."
      )
    }
  }
}

private struct MemberRow: View {
  var worker: CodingWorker
  /// Nil while it's being looked up.
  var member: CodingMember?

  var body: some View {
    LabeledContent {
      if let member {
        if !member.isInstalled {
          StatusLabel("Not installed", .neutral)
        } else if let used = member.used {
          HStack(spacing: DesignTokens.Space.s) {
            ProgressView(value: Double(100 - used), total: 100).frame(width: 90)
              .accessibilityHidden(true)
            Text("\(100 - used) % left").monospacedDigit().foregroundStyle(.secondary)
          }
        } else {
          StatusLabel("Ready", .good)
        }
      } else {
        ProgressView().controlSize(.small)
      }
    } label: {
      Text(worker == .codex ? "Codex" : "Claude Code")
      Text(worker == .codex ? "On your ChatGPT plan" : "On your Claude plan")
    }
  }
}

/// Sharp at any size, and always dark on light, because phones want it like that.
struct QRCode: View {
  var text: String

  var body: some View {
    if let image = Self.image(text) {
      Image(decorative: image, scale: 1).interpolation(.none).resizable()
        .padding(8).background(.white, in: .rect(cornerRadius: 10))
        .accessibilityLabel("Code that connects your phone")
    }
  }

  private static func image(_ text: String) -> CGImage? {
    let code = CIFilter.qrCodeGenerator()
    code.message = Data(text.utf8)
    code.correctionLevel = "M"
    guard let output = code.outputImage else { return nil }
    return CIContext().createCGImage(output, from: output.extent)
  }
}
