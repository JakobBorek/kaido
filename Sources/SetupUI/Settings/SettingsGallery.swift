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

  /// Everything as it is after a while: signed in, a key, something learned.
  private static func services(for pane: SettingsPane) -> SetupServices {
    GallerySamples.services(
      { settings in
        settings.isLearningEnabled = pane == .teach
        settings.customEndpoint = ChatGPTPlan.endpoint(model: "gpt-6.1-terra")
        settings.engine = .custom
      }, plan: SamplePlan(email: "alex@example.com"))
  }

  nonisolated private static let states: [GalleryScene] = [
    scene("settings-models-first", .models, services: firstVersion()),
    scene(
      "settings-models-many", .models, size: tall,
      services: GallerySamples.services(
        { settings in
          for (address, model) in [
            ("https://openrouter.ai/api/v1", "z-ai/glm-5.3-flash"),
            ("http://localhost:1234/v1", "holo-3.1-9b"),
          ] {
            settings.save(
              CustomEndpoint(
                baseURL: URL(string: address)!, model: model, price: .init(input: 1, output: 2)),
              using: false)
          }
          settings.engine = .local
        }, plan: SamplePlan(email: "alex@example.com"))),
    scene(
      "settings-models-local", .models, size: tall,
      services: GallerySamples.services({ $0.engine = .local }, models: .downloading)
    ) { model in
      model.openSource = .source(.local)
      model.downloads.model(id: nil).map(model.downloads.download)
    },
    scene(
      "settings-models-choose", .models, size: tall,
      services: GallerySamples.services({ $0.engine = .local }, models: .missing)
    ) { $0.openSource = .source(.local) },
    // After an update: what's here goes on working, and the better one is a small download away.
    scene(
      "settings-models-better", .models, size: tall,
      services: GallerySamples.services({ $0.engine = .local }, models: .plain)
    ) { $0.openSource = .source(.local) },
    scene(
      "settings-models-plan", .models, size: tall,
      services: GallerySamples.services(plan: SamplePlan(email: "alex@example.com"))
    ) { model in
      model.plan.use()
      await model.plan.load()
      model.settings.set(\.chosenModel, to: "gpt-6.1-terra")
      model.openSource = .source(.plan)
    },
    scene(
      "settings-models-plan-out", .models, services: GallerySamples.services()
    ) { $0.openSource = .source(.plan) },
    scene(
      "settings-models-claude", .models, size: tall,
      services: GallerySamples.services(
        { $0.customEndpoint = ChatGPTPlan.endpoint(model: "gpt-6.1-terra") },
        plan: SamplePlan(email: "alex@example.com"))
    ) { model in
      await model.plan.load()
      await model.key.verify()
      model.openSource = .source(.claude)
    },
    scene(
      "settings-models-key-problem", .models, services: GallerySamples.services(key: nil)
    ) { model in
      model.openSource = .source(.claude)
      model.key.draft = "sk-ant-test-bad"
      await model.key.submit()
    },
    scene("settings-models-add", .models, size: tall) { $0.openSource = .adding },
    scene(
      "settings-models-provider", .models, size: tall,
      services: GallerySamples.services {
        $0.save(
          CustomEndpoint(
            baseURL: URL(string: "https://openrouter.ai/api/v1")!, model: "z-ai/glm-5.3-flash",
            price: .init(input: 0.3, output: 1.2)), using: false)
      }
    ) { $0.openSource = .source(.provider(URL(string: "https://openrouter.ai/api/v1")!)) },
    scene(
      "settings-teach-taught", .teach, size: tall,
      services: GallerySamples.services { settings in
        settings.customInstructions = "Write emails in a friendly tone."
        for skill in samples { _ = settings.apply(.learn(name: skill.name, text: skill.text)) }
      }),
    scene(
      "settings-teach-training", .teach, size: tall, services: training()),
    // Everything on it, down to the last section.
    scene("settings-teach-whole", .teach, size: CGSize(width: 720, height: 1180)),
    scene("settings-teach-later", .teach, services: firstVersion()),
    scene("settings-coding-all", .coding, size: tall),
    scene("settings-coding-scan", .coding, size: tall) { model in
      model.phone.key = "123456789:test"
      await model.phone.connect()
    },
    scene(
      "settings-coding-connected", .coding, size: tall,
      services: GallerySamples.services { ($0.phoneBot, $0.phoneChat) = ("alex_kaido_bot", 1) }),
    scene("settings-general-all", .general, size: tall),
    scene(
      "settings-general-conflict", .general,
      services: GallerySamples.services(
        { $0.shortcut = .controlSpace },
        conflicts: [.controlSpace: "Select the previous input source"])),
    scene("settings-general-recording", .general) {
      $0.shortcut.startRecording()
      $0.shortcut.hold([.control, .option])
    },
    scene(
      "settings-usage-daily", .usage, services: firstVersion { $0.dailyLimitUSD = 5 }),
    scene("settings-usage-all", .usage, size: tall),
    scene("settings-usage-empty", .usage, size: tall, services: unused()),
    scene("settings-usage-problem", .usage) {
      $0.usage.budgetText = "a lot"
      $0.usage.commitBudget()
    },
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
    scene(
      "settings-developer-hearing", .developer, size: CGSize(width: 720, height: 1100),
      services: GallerySamples.services { $0.isDeveloperMode = true }
    ) { model in
      model.developer.traceHearing(true)
      let trace = HearingTrace.shared
      let start = MonotonicTime.now()
      func at(_ seconds: Double) -> MonotonicTime { start + .seconds(seconds) }
      trace.note(.onset, at: start)
      trace.note(.kept, at: at(-0.6))
      trace.note(.confirmed, at: at(0.26))
      trace.note(.words("Can you please"), at: at(0.7))
      trace.note(.words("Can you please click on that one"), at: at(1.6))
      trace.note(.silenced(.furtherAway, seconds: 0.4), at: at(1.6))
      trace.note(.over(pause: 0.65, why: "a question"), at: at(2.4))
      trace.note(.final("Can you please click on that one?"), at: at(2.41))
      trace.note(.request, at: at(2.42))
      trace.note(.tool("ax_press"), at: at(3.31))
      trace.note(.action("Clicking Save"), at: at(3.35))
      try? await Task.sleep(for: .milliseconds(100))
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
    GalleryScene(id: "settings-style-edit") {
      let model = SettingsModel(services: GallerySamples.services())
      for text in [
        "hey Mia!! dinner was SO good, thank you. next time i'm cooking",
        "Hi Tom, got the slides, they look great. Two small things on page 4, see below.",
      ] {
        model.style.draft = text
        model.style.add()
      }
      return sheet(StyleEditor(model: model.style))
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
