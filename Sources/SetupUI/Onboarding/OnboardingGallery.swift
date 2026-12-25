import SwiftUI
import WingsuitCore

@MainActor
enum OnboardingGallery {
  nonisolated static let scenes: [GalleryScene] = steps + largeType + rightToLeft

  nonisolated private static let largeType = OnboardingStep.allCases.map { step in
    scene(
      "onboarding-large-\(step.rawValue)", step, choice: .both,
      granted: [.screenRecording: .granted, .accessibility: .denied],
      pose: ViewPose(typeSize: .accessibility1))
  }

  nonisolated private static let rightToLeft = OnboardingStep.allCases.map { step in
    scene(
      "onboarding-rtl-\(step.rawValue)", step, choice: .both,
      granted: [.screenRecording: .granted, .accessibility: .denied],
      pose: ViewPose(direction: .rightToLeft))
  }

  nonisolated private static let steps: [GalleryScene] = [
    scene("onboarding-welcome", .welcome),
    scene("onboarding-engine", .engine),
    scene("onboarding-provider", .key, choice: .other),
    scene("onboarding-plan", .key, choice: .plan),
    scene("onboarding-key", .key, key: nil),
    scene("onboarding-key-problem", .key, key: nil) {
      $0.key.draft = "sk-ant-test-billing"
      await $0.key.submit()
    },
    scene("onboarding-key-saved", .key) { await $0.key.verify() },
    scene("onboarding-download", .download, choice: .both, models: .missing) {
      if let model = $0.downloads.model(id: nil) { $0.downloads.download(model) }
    },
    scene("onboarding-screen-recording", .screenRecording, granted: [:]),
    scene(
      "onboarding-screen-recording-off", .screenRecording, granted: [.screenRecording: .denied]),
    scene("onboarding-restart", .screenRecording, granted: [.screenRecording: .needsRelaunch]),
    scene(
      "onboarding-accessibility", .accessibility,
      granted: [
        .screenRecording: .granted, .accessibility: .denied,
      ]),
    scene("onboarding-accessibility-granted", .accessibility),
    GalleryScene(id: "onboarding-helper", size: CGSize(width: 560, height: 260)) {
      PermissionHelper(kind: .accessibility) {}
    },
    scene(
      "onboarding-microphone", .microphone,
      granted: [
        .screenRecording: .granted, .accessibility: .granted,
      ]),
    scene("onboarding-shortcut", .shortcut),
    scene("onboarding-shortcut-conflict", .shortcut, shortcut: .controlSpace),
    scene("onboarding-try", .tryIt),
    scene("onboarding-try-running", .tryIt) {
      $0.tryIt.start()
      try? await Task.sleep(for: .milliseconds(200))
    },
    scene("onboarding-done", .done),
    scene("onboarding-missing", .done, granted: [.screenRecording: .granted]),
  ]

  nonisolated static func scene(
    _ id: String, _ step: OnboardingStep, choice: EngineChoice = .claude,
    key: String? = "sk-ant-test-0000000000003f9a",
    granted: [PermissionKind: PermissionStatus] = [
      .screenRecording: .granted, .accessibility: .granted, .microphone: .granted,
    ], models: SampleModels.Situation = .missing, shortcut: KeyCombo = .optionUp,
    pose: ViewPose = ViewPose(),
    prepare: @escaping @MainActor @Sendable (OnboardingModel) async -> Void = { _ in }
  ) -> GalleryScene {
    let size = DesignTokens.Size.onboardingWindow
    return GalleryScene(
      id: id, size: CGSize(width: size.width + 80, height: size.height + 80),
      settle: .milliseconds(1200)
    ) { stage in
      let services = GallerySamples.services(
        {
          $0.onboardingStep = step.rawValue
          $0.shortcut = shortcut
        }, key: key, permissions: granted, models: models,
        conflicts: [.controlSpace: "Select the previous input source"])
      let controller = OnboardingController(services: services) {
        AsyncStream { $0.yield(.status("Opening Calculator · Step 1")) }
      }
      await controller.model.resume()
      if choice != .claude { controller.model.choose(choice) }
      // The restart isn't worth a photograph of the step after it.
      if controller.model.step != step { controller.model.visit(step) }
      await prepare(controller.model)
      let window = controller.makeWindow(pose: pose)
      window.pose(on: stage)
    }
  }
}
