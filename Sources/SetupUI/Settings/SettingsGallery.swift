import SwiftUI
import WingsuitCore

@MainActor
enum SettingsGallery {
  nonisolated static let scenes: [GalleryScene] =
    panes + states + sheets + largeType + rightToLeft

  nonisolated private static let tall = CGSize(width: 720, height: 780)

  nonisolated private static let panes = SettingsPane.allCases.map { pane in
    scene("settings-\(pane.rawValue)", pane, services: services(for: pane))
  }

  /// Learning is shown in use, everything else as it is on the first day.
  private static func services(for pane: SettingsPane) -> SetupServices {
    GallerySamples.services { $0.isLearningEnabled = pane == .learning }
  }

  nonisolated private static let states: [GalleryScene] = [
    scene("settings-engine-all", .engine, size: tall) { await $0.key.verify() },
    scene(
      "settings-engine-empty", .engine, size: tall,
      services: GallerySamples.services(key: nil, models: .missing)),
    scene(
      "settings-engine-problem", .engine, services: GallerySamples.services(key: nil)
    ) {
      $0.key.draft = "sk-ant-test-bad"
      await $0.key.submit()
    },
    scene(
      "settings-engine-local", .engine, size: tall,
      services: GallerySamples.services({ $0.engine = .local }, models: .downloading)
    ) { model in
      model.downloads.model(id: nil).map(model.downloads.download)
      model.endpoint.service = nil
      model.endpoint.address = "localhost:1234"
      await model.endpoint.test()
    },
    scene(
      "settings-engine-provider", .engine, size: tall,
      services: firstVersion { $0.engine = .custom }
    ) { model in
      model.endpoint.keyDraft = "sk-test"
      await model.endpoint.test()
      model.endpoint.modelName = "gpt-6.2-sol"
      _ = await model.endpoint.save()
    },
    scene(
      "settings-engine-plan", .engine, size: tall,
      services: GallerySamples.services(plan: SamplePlan(email: "alex@example.com"))
    ) { model in
      model.plan.use()
      await model.plan.load()
    },
    scene(
      "settings-speed-plan", .speed,
      services: GallerySamples.services(plan: SamplePlan(email: "alex@example.com"))
    ) { model in
      model.plan.use()
      await model.plan.load()
      model.settings.set(\.chosenModel, to: "gpt-6.1-terra")
    },
    scene(
      "settings-usage-daily", .usage, services: firstVersion { $0.dailyLimitUSD = 5 }),
    scene(
      "settings-engine-later", .engine,
      services: firstVersion { $0.engine = .local }),
    scene(
      "settings-shortcuts-conflict", .shortcuts,
      services: GallerySamples.services(
        { $0.shortcut = .controlSpace },
        conflicts: [.controlSpace: "Select the previous input source"])),
    scene("settings-shortcuts-recording", .shortcuts) {
      $0.shortcut.startRecording()
      $0.shortcut.hold([.control, .option])
    },
    scene("settings-usage-all", .usage, size: tall),
    scene(
      "settings-usage-empty", .usage, size: tall,
      services: unused()),
    scene("settings-usage-problem", .usage) {
      $0.usage.budgetText = "a lot"
      $0.usage.commitBudget()
    },
    scene(
      "settings-learning-training", .learning, size: tall,
      services: training()),
    scene(
      "settings-learning-later", .learning,
      services: firstVersion()),
    scene(
      "settings-privacy-all", .privacy, size: tall,
      services: GallerySamples.services(
        { $0.engine = .local },
        permissions: [.screenRecording: .granted, .accessibility: .denied])),
    scene("settings-voice-later", .voice, services: firstVersion()),
    scene("settings-voice-learning", .voice, size: tall) { model in
      model.voice.start()
      try? await Task.sleep(for: .milliseconds(200))
    },
    scene("settings-engine-first", .engine, services: firstVersion()),
    scene(
      "settings-skills-taught", .skills, size: tall,
      services: GallerySamples.services { settings in
        for skill in samples { _ = settings.apply(.learn(name: skill.name, text: skill.text)) }
      }),
    scene("settings-style-learned", .style, size: tall) { model in
      for text in [
        "hey Mia!! dinner was SO good, thank you. next time i'm cooking",
        "Hi Tom, got the slides, they look great. Two small things on page 4, see below.",
      ] {
        model.style.draft = text
        model.style.add()
      }
      await model.style.learn()
    },
    scene(
      "settings-developer-live", .developer, size: tall,
      services: GallerySamples.services { $0.isDeveloperMode = true }
    ) { model in
      for line in [
        "task     Tell Anna I'm late",
        "turn 1   claude-haiku-5-5, first call after 840 ms, 412 new, 9120 cached, 96 out",
        "tool     ax_set_value succeeded 41 ms: Writing the message",
        "tool     ax_press succeeded 38 ms: Clicking Send",
        "says     Sent to Anna.",
      ] { model.developer.add(line) }
    },
    scene("settings-search", .usage) { $0.search = "budget" },
  ]

  /// The app before local models and Learning are part of it.
  private static func firstVersion(
    _ change: (inout WingsuitSettings) -> Void = { _ in }
  ) -> SetupServices {
    var services = GallerySamples.services(change)
    services.models = nil
    services.speechEngines = []
    services.recorder = nil
    services.learning = nil
    return services
  }

  private static func unused() -> SetupServices {
    var services = GallerySamples.services()
    services.usage = SampleUsage(isUnused: true)
    services.weeklySpend = { GallerySamples.weeks.map { WeeklySpend(start: $0.start, usd: 0) } }
    return services
  }

  private static func training() -> SetupServices {
    var status = GallerySamples.status
    status.activity = .training(progress: 0.4)
    return GallerySamples.services({ $0.isLearningEnabled = true }, learning: status)
  }

  nonisolated private static let sheets: [GalleryScene] = [
    GalleryScene(id: "settings-instructions") { sheet(InstructionsEditor(settings: instructions)) },
    GalleryScene(id: "settings-instructions-empty") {
      sheet(InstructionsEditor(settings: SettingsMirror(SampleSettings(WingsuitSettings()))))
    },
    GalleryScene(id: "settings-skill-edit") {
      sheet(SkillEditor(settings: instructions, skill: samples[0]))
    },
    GalleryScene(id: "settings-skill-new") {
      sheet(SkillEditor(settings: instructions, skill: Skill(name: "", text: "")))
    },
    GalleryScene(id: "settings-learning-consent") { sheet(LearningConsent {}) },
  ]

  private static let samples = [
    Skill(
      name: "Subway Surfers coach",
      text:
        "Teach me while I play.\n1. Say which lane is free, early and in one word: left, middle, right.\n2. Tell me when to jump and when to roll.\n3. After each round, name the one thing I should do better."
    ),
    Skill(
      name: "Weekly report",
      text:
        "Open Numbers, copy the totals of this week and write them to Anna in two friendly sentences."
    ),
  ]

  private static var instructions: SettingsMirror {
    var settings = WingsuitSettings()
    settings.customInstructions = "Write emails in a friendly tone.\nUse metric units."
    return SettingsMirror(SampleSettings(settings))
  }

  private static func sheet(_ view: some View) -> some View {
    view.posing(ViewPose())
      .background(.windowBackground, in: .rect(cornerRadius: DesignTokens.Radius.bar))
  }

  nonisolated private static let largeType = SettingsPane.allCases.map { pane in
    scene(
      "settings-large-\(pane.rawValue)", pane, pose: ViewPose(typeSize: .accessibility1),
      size: tall, services: services(for: pane))
  }

  nonisolated private static let rightToLeft = SettingsPane.allCases.map { pane in
    scene(
      "settings-rtl-\(pane.rawValue)", pane, pose: ViewPose(direction: .rightToLeft),
      services: services(for: pane))
  }

  /// Photographs the real window, a little wider than its contents so its shadow and corners show.
  nonisolated static func scene(
    _ id: String, _ pane: SettingsPane, pose: ViewPose = ViewPose(),
    size: CGSize = DesignTokens.Size.settingsWindow,
    services: @autoclosure @escaping @MainActor @Sendable () -> SetupServices =
      GallerySamples.services(),
    prepare: @escaping @MainActor @Sendable (SettingsModel) async -> Void = { _ in }
  ) -> GalleryScene {
    GalleryScene(
      id: id, size: CGSize(width: size.width + 80, height: size.height + 80),
      settle: .milliseconds(900)
    ) { stage in
      let controller = SettingsController(services: services(), runSetup: {})
      controller.model.pane = pane
      let window = controller.makeWindow(pose: pose)
      window.setContentSize(size)
      window.pose(on: stage)
      await controller.model.windowOpened()
      await prepare(controller.model)
    }
  }
}

extension SetupWindow {
  /// Puts the window in the middle of the stage, looking the way it does while it's in use.
  func pose(on stage: any GalleryStage) {
    let top = (screen ?? NSScreen.main)?.frame.maxY ?? 0
    setFrameOrigin(
      NSPoint(
        x: stage.region.minX + (stage.region.width - frame.width) / 2,
        y: top - stage.region.minY - (stage.region.height + frame.height) / 2))
    // Never makes it the key window: whatever the user types meanwhile belongs to their own app.
    // `becomeKey()` would take it.
    posesAsActive = true
    stage.add(self)
    makeFirstResponder(nil)
  }
}
