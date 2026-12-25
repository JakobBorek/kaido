import SwiftUI
import WingsuitCore

/// "Continue with ChatGPT", in the words and colors OpenAI asks for.
struct PlanButton: View {
  var plan: PlanModel
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let isDark = scheme == .dark
    HStack(spacing: DesignTokens.Space.m) {
      Button {
        Task { await plan.signIn() }
      } label: {
        Text("Continue with \(ChatGPTPlan.name)").setupFont(.headline)
          .foregroundStyle(isDark ? .black : .white)
          .padding(.horizontal, DesignTokens.Space.l).padding(.vertical, 9)
          .background(isDark ? .white : .black, in: .capsule)
          .contentShape(.capsule)
      }
      .buttonStyle(.plain)
      .disabled(plan.isSigningIn)
      .opacity(plan.isSigningIn ? 0.45 : 1)
      if plan.isSigningIn {
        ProgressView().controlSize(.small)
        Text("Go on in your browser").foregroundStyle(.secondary)
        Button("Cancel") { plan.cancel() }
      }
    }
  }
}

/// Who is signed in and which model works, or the button to sign in.
struct PlanSection: View {
  var plan: PlanModel
  @State private var asksToSignOut = false
  @Environment(\.openSetupLink) private var open

  var body: some View {
    Section {
      if let email = plan.email {
        SettingRow("Signed in", detail: email) {
          if plan.isInUse {
            StatusLabel("Using \(ChatGPTPlan.name) plan", .good)
          } else {
            Button("Use This Plan") { plan.use() }
          }
        }
        if plan.isInUse { ModelPicker(settings: plan.settings) }
        HStack {
          Button("Manage usage") { open(ChatGPTPlan.usagePage) }.buttonStyle(.link)
          Spacer()
          Button("Sign Out…", role: .destructive) { asksToSignOut = true }
        }
      } else {
        PlanButton(plan: plan)
      }
      if let problem = plan.problem { ProblemView(problem: problem, open: open) }
    } header: {
      Text("Use your \(ChatGPTPlan.name) plan")
    } footer: {
      Explanation(
        "No key and no credit to buy: tasks count against the usage limit of your \(ChatGPTPlan.name) plan. You sign in at OpenAI, in your browser. \(AppIdentity.name) never sees your password."
      )
    }
    .planWelcome(plan)
    .confirmationDialog("Sign out of \(ChatGPTPlan.name)?", isPresented: $asksToSignOut) {
      Button("Sign Out", role: .destructive) { Task { await plan.signOut() } }
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("\(AppIdentity.name) can’t use your plan until you sign in again.")
    }
  }
}

/// The same in the first launch.
struct PlanStep: View {
  var plan: PlanModel
  @Environment(\.openSetupLink) private var open

  var body: some View {
    VStack(spacing: DesignTokens.Space.m) {
      if let email = plan.email {
        StepCard {
          HStack {
            Text(email).lineLimit(1).truncationMode(.middle)
            Spacer()
            StatusLabel("Signed in", .good)
          }
        }
      } else {
        PlanButton(plan: plan)
      }
      if let problem = plan.problem { StepCard { ProblemView(problem: problem, open: open) } }
    }
    .planWelcome(plan)
  }
}

extension View {
  fileprivate func planWelcome(_ plan: PlanModel) -> some View {
    modifier(PlanWelcome(plan: plan))
  }
}

private struct PlanWelcome: ViewModifier {
  @Bindable var plan: PlanModel
  @Environment(\.openSetupLink) private var open

  func body(content: Content) -> some View {
    content.alert("You’re using your \(ChatGPTPlan.name) plan", isPresented: $plan.isWelcoming) {
      Button("Got it") {}
      Button("Manage usage") { open(ChatGPTPlan.usagePage) }
    } message: {
      Text(
        "What \(AppIdentity.name) does now counts against your plan. You can see how much, and set a limit, in \(ChatGPTPlan.name)’s settings."
      )
    }
  }
}
