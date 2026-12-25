import SwiftUI
import WingsuitCore

/// The buttons at the bottom right: one that does what the step is for, and one to skip it.
struct StepButtons: View {
  var model: OnboardingModel

  var body: some View {
    switch model.step {
    case .welcome: primary("Get Started") { model.next() }
    case .engine: primary("Continue") { model.next() }
    case .key: key
    case .download: download
    case .screenRecording, .accessibility, .microphone:
      if let kind = model.step.permission { permission(kind) }
    case .shortcut:
      primary("Continue") { model.next() }.disabled(model.shortcut.isRecording)
    case .tryIt: tryIt
    case .done: primary("Start Using \(AppIdentity.name)") { model.finish() }
    }
  }

  @ViewBuilder private var key: some View {
    if model.choice == .plan {
      if model.plan.isSignedIn { primary("Continue") { model.next() } } else { later }
    } else if model.choice == .other {
      if model.endpoint.isConfigured, !model.endpoint.hasChanges {
        primary("Continue") { model.next() }
      } else {
        later
        primary("Save") { Task { await model.saveProvider() } }
          .disabled(model.endpoint.check == .running)
      }
    } else if model.key.hasKey, !model.key.isReplacing {
      primary("Continue") { model.next() }
    } else {
      later
      primary("Save Key") {
        Task { if await model.key.submit() { model.next() } }
      }
      .disabled(!model.key.canSubmit)
    }
  }

  @ViewBuilder private var download: some View {
    let chosen = model.downloads.model(id: model.settings.values.localModel)
    switch chosen.map(model.downloads.state(of:)) {
    case .installed: primary("Continue") { model.next() }
    case .downloading: primary("Continue") { model.next() }.help("The download goes on")
    case .paused:
      later
      primary("Resume Download") { chosen.map(model.downloads.download) }
    case .notInstalled:
      later
      primary("Download") { chosen.map(model.downloads.download) }
    default: later
    }
  }

  @ViewBuilder private func permission(_ kind: PermissionKind) -> some View {
    switch model.permissions.status(of: kind) {
    case .granted: primary("Continue") { model.next() }
    case .needsRelaunch:
      primary("Restart \(AppIdentity.name)") { Task { await model.relaunch() } }
        .disabled(model.isRelaunching)
    case .notDetermined:
      later
      primary("Allow…") { Task { await model.ask(for: kind) } }
        .disabled(model.permissions.isAsking)
    case .denied:
      later
      primary("Open System Settings") { Task { await model.openSettings(for: kind) } }
    }
  }

  @ViewBuilder private var tryIt: some View {
    if model.tryIt.isRunning {
      Button("Stop") { model.tryIt.stop() }.keyboardShortcut(.cancelAction)
    } else if model.tryIt.state == .finished {
      Button("Do It Again") { model.tryIt.start() }
      primary("Continue") { model.next() }
    } else if !model.missing.isEmpty {
      primary("Continue") { model.next() }
    } else {
      Button("Skip") { model.next() }
      primary(model.tryIt.state == .ready ? "Try It" : "Try Again") { model.tryIt.start() }
    }
  }

  private var later: some View {
    Button(model.step == .microphone ? "Not Now" : "Do This Later") { model.next() }
  }

  private func primary(_ title: String, _ action: @escaping () -> Void) -> some View {
    Button(title, action: action).keyboardShortcut(.defaultAction)
  }
}
