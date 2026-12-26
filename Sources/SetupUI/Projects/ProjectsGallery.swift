import AppKit
import WingsuitCore

/// Made-up projects for the photos and the tests.
struct SampleCoding: CodingLeading {
  var all: [CodingProject] = [SampleCoding.building, SampleCoding.done, SampleCoding.stuck]

  func start(_ order: CodingOrder) async throws -> CodingProject { all[0] }
  func projects() async -> [CodingProject] { all }
  func tell(_ project: UUID, _ words: String) async throws -> String { "Noted. It’s done next." }
  func stop(_ project: UUID) async {}
  func goOn(_ project: UUID) async {}
  func open(_ project: UUID) async throws {}
  func changes() -> AsyncStream<CodingProject> { AsyncStream { _ in } }
  func team() async -> [CodingMember] {
    [
      CodingMember(worker: .codex, isInstalled: true, used: 12),
      CodingMember(worker: .claude, isInstalled: true, used: 41),
    ]
  }

  static var building: CodingProject {
    var project = CodingProject(
      goal: "Build me an app that reminds me to drink water and shows how much I had this week",
      title: "Water reminder", folder: "/Users/alex/Developer/water-reminder", phase: .building,
      status: "Codex: Weekly chart · Claude: Reminders")
    project.items = [
      .init(id: "1", title: "Set up the app", brief: "", state: .done, worker: .codex),
      .init(id: "2", title: "Today’s glasses", brief: "", state: .done, worker: .claude),
      .init(id: "3", title: "Weekly chart", brief: "", state: .running, worker: .codex),
      .init(id: "4", title: "Reminders", brief: "", state: .running, worker: .claude),
      .init(id: "5", title: "Settings and first start", brief: "", after: ["4"]),
    ]
    (project.items[2].step, project.items[3].step) = ("npm test", "Reminders stop at night")
    project.decisions = ["A glass is 250 ml, and that can be changed in the settings."]
    return project
  }

  static var done: CodingProject {
    var project = CodingProject(
      goal: "Build me a website for my bakery with opening hours and prices",
      title: "Morning Bread",
      folder: "/Users/alex/Developer/morning-bread", phase: .done, status: "Finished")
    project.items = [
      .init(id: "1", title: "Set up the page", brief: "", state: .done, worker: .codex),
      .init(id: "2", title: "Opening hours and prices", brief: "", state: .done, worker: .claude),
      .init(
        id: "3", title: "Prices hard to read on phones", brief: "", state: .done, worker: .codex,
        isFix: true),
    ]
    project.summary =
      "Your page is ready. It shows when you’re open, what everything costs and how to find you, and it works on phones."
    project.decisions = [
      "Address, hours and prices are examples. They’re all in one place: data.json.",
      "Warm colours and big photos, because the bread should sell itself.",
    ]
    (project.howToStart, project.showing) = ("open index.html", .init(page: "index.html"))
    project.picture = SampleCoding.picture()
    return project
  }

  static var stuck: CodingProject {
    var project = CodingProject(
      goal: "Fix the login in my shop", title: "shop", folder: "/Users/alex/Developer/shop",
      branch: "kaido/fix-the-login", phase: .stopped, status: "Stopped")
    project.items = [.init(id: "1", title: "Find out why it fails", brief: "")]
    return project
  }

  /// Something that looks like a page.
  private static func picture() -> String? {
    let size = CGSize(width: 1280, height: 720)
    let image = NSImage(size: size, flipped: true) { area in
      NSGradient(colors: [
        NSColor(red: 0.98, green: 0.93, blue: 0.84, alpha: 1),
        NSColor(red: 0.93, green: 0.77, blue: 0.55, alpha: 1),
      ])?.draw(in: area, angle: 60)
      let title: [NSAttributedString.Key: Any] = [
        .font: NSFont(name: "Didot", size: 120) ?? .systemFont(ofSize: 120),
        .foregroundColor: NSColor(red: 0.32, green: 0.18, blue: 0.09, alpha: 1),
      ]
      "Morning Bread".draw(at: CGPoint(x: 90, y: 210), withAttributes: title)
      let small: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 34), .foregroundColor: NSColor.brown,
      ]
      "Fresh from seven, every day but Sunday".draw(
        at: CGPoint(x: 98, y: 380), withAttributes: small)
      return true
    }
    guard let data = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data),
      let png = bitmap.representation(using: .png, properties: [:])
    else { return nil }
    let file = FileManager.default.temporaryDirectory.appending(path: "kaido-sample.png")
    return (try? png.write(to: file)) == nil ? nil : file.path
  }
}

struct SamplePhone: PhoneConnecting {
  func name(of key: String) async throws -> String { "alex_kaido_bot" }
  func invitation(to bot: String) async -> URL? {
    URL(string: "https://t.me/alex_kaido_bot?start=k7m2p9xq4wz8")
  }
  func connections() -> AsyncStream<Int> { AsyncStream { _ in } }
  func greet() async throws {}
  func stop() async {}
}

@MainActor
enum ProjectsGallery {
  nonisolated static let scenes: [GalleryScene] = [
    scene("projects-building", SampleCoding()),
    scene("projects-done", SampleCoding()) {
      $0.selected = $0.projects.first { $0.phase == .done }?.id
    },
    scene("projects-empty", SampleCoding(all: [])),
  ]

  nonisolated private static func scene(
    _ id: String, _ coding: SampleCoding,
    prepare: @escaping @MainActor @Sendable (ProjectsModel) -> Void = { _ in }
  ) -> GalleryScene {
    GalleryScene(id: id, size: CGSize(width: 940, height: 700), settle: .milliseconds(900)) {
      stage in
      let controller = ProjectsController(model: ProjectsModel(coding))
      let window = controller.makeWindow()
      window.pose(on: stage)
      controller.model.follow()
      try? await Task.sleep(for: .milliseconds(200))
      prepare(controller.model)
    }
  }
}
