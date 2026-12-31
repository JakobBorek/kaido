// swift-tools-version: 6.2
import PackageDescription

// WINGSUIT_MODULE=Perception (comma-separated for several) loads only those modules, what they
// depend on and their tests. `scripts/build.sh --module X` sets it, so one module builds and tests
// in seconds and never pulls in FluidAudio or the rest of the app.
let selection: Set<String> = Set(
  (Context.environment["WINGSUIT_MODULE"] ?? "")
    .split(separator: ",").map { String($0) })

struct Module {
  var name: String
  var path: String
  var isExecutable = false
  /// In-package modules besides WingsuitCore. Feature modules must leave this empty: they depend on
  /// WingsuitCore only. Just the apps, the bench and test support may list others.
  var uses: [String] = []
  var products: [Target.Dependency] = []
  var testUses: [String] = []
  var hasTests = true
  var resources: [Resource] = []
  /// Optimized in debug builds too, because it works on every pixel of every frame.
  var isOptimized = false
}

let fluidAudio = Target.Dependency.product(name: "FluidAudio", package: "FluidAudio")

let features = [
  "Perception", "Watcher", "Actuation", "OverlayA", "OverlayB", "Voice",
  "SpeculationA", "SpeculationB", "InstantLayer", "Reach", "Crew", "ClaudeProvider",
  "LocalProvider", "Agent",
  "AgentTools", "Safety", "Learning", "ShellUI", "SetupUI",
]

// A focused bench build needs only the engines used by its registered suites.
let benchUses =
  selection.isEmpty
  ? features : ["Agent", "Perception", "InstantLayer", "Safety", "Watcher"]

let interfaces = ["OverlayA", "OverlayB", "ShellUI", "SetupUI"]
let galleryUses = selection.isEmpty ? interfaces : interfaces.filter(selection.contains)

let modules: [Module] = [
  Module(
    name: "WingsuitCore", path: "Sources/WingsuitCore", resources: [.copy("Resources/Fonts")]),
  Module(name: "WingsuitMocks", path: "Sources/WingsuitMocks"),
  Module(name: "SnapshotKit", path: "Sources/SnapshotKit"),

  Module(name: "Perception", path: "Sources/Perception"),
  Module(name: "Watcher", path: "Sources/Watcher", isOptimized: true),
  Module(name: "Actuation", path: "Sources/Actuation"),
  Module(name: "OverlayA", path: "Sources/OverlayA", testUses: ["SnapshotKit"]),
  Module(name: "OverlayB", path: "Sources/OverlayB", testUses: ["SnapshotKit"]),
  Module(
    name: "Voice", path: "Sources/Voice", products: [fluidAudio],
    testUses: ["Agent", "InstantLayer", "SpeculationA"], isOptimized: true),
  Module(name: "SpeculationA", path: "Sources/SpeculationA"),
  Module(name: "SpeculationB", path: "Sources/SpeculationB"),
  Module(name: "InstantLayer", path: "Sources/InstantLayer"),
  Module(name: "Reach", path: "Sources/Reach"),
  Module(name: "Crew", path: "Sources/Crew"),
  Module(name: "ClaudeProvider", path: "Sources/Providers/ClaudeProvider"),
  Module(name: "LocalProvider", path: "Sources/Providers/LocalProvider"),
  Module(name: "Agent", path: "Sources/Agent"),
  Module(name: "AgentTools", path: "Sources/AgentTools"),
  Module(name: "Safety", path: "Sources/Safety"),
  Module(name: "Learning", path: "Sources/Learning"),
  Module(name: "ShellUI", path: "Sources/ShellUI", testUses: ["SnapshotKit"]),
  Module(name: "SetupUI", path: "Sources/SetupUI", testUses: ["SnapshotKit"]),

  // Links whichever interface modules are selected (see `galleryUses`).
  Module(
    name: "wingsuit-gallery", path: "Sources/Gallery", isExecutable: true,
    uses: ["SnapshotKit"] + galleryUses, hasTests: false),

  // The desktop the launch film is recorded on.
  Module(
    name: "wingsuit-filmset", path: "Sources/FilmSet", isExecutable: true,
    uses: ["ShellUI", "OverlayA", "SetupUI"], hasTests: false),

  Module(name: "FixtureKit", path: "Sources/FixtureKit"),
  Module(
    name: "WingsuitFixture", path: "Sources/WingsuitFixture", isExecutable: true,
    uses: ["FixtureKit"], hasTests: false),
  // The practice window worked by the real engine: for the bench, and for the approval the app asks for
  // before it takes control of the Mac.
  Module(
    name: "PracticeKit", path: "Sources/PracticeKit",
    uses: ["WingsuitMocks", "Agent", "Safety", "Perception", "FixtureKit", "ShellUI", "AppCore"],
    hasTests: false),
  Module(
    name: "BenchKit", path: "Sources/BenchKit",
    uses: ["WingsuitMocks", "ClaudeProvider", "Agent", "Safety", "Perception"]),
  Module(
    name: "wingsuit-bench", path: "Sources/Bench", isExecutable: true,
    uses: [
      "BenchKit", "PracticeKit", "FixtureKit", "SnapshotKit", "WingsuitMocks", "LocalProvider",
    ] + benchUses.filter { $0 != "LocalProvider" },
    hasTests: false),
  // How the app behaves as a whole, against protocols. It knows ShellState but no other module.
  Module(
    name: "AppCore", path: "Sources/AppCore", uses: ["ShellUI"],
    testUses: ["Agent", "Safety", "InstantLayer", "SpeculationA"]),
  // Grows module by module as they're merged and pass their tests.
  Module(
    name: "Wingsuit", path: "Sources/WingsuitApp", isExecutable: true,
    uses: [
      "ShellUI", "Actuation", "InstantLayer", "Perception", "ClaudeProvider", "Agent", "Safety",
      "AppCore", "FixtureKit", "Watcher", "PracticeKit", "SetupUI", "Voice", "AgentTools",
      "OverlayA", "SpeculationA", "Learning", "LocalProvider", "Reach", "Crew",
    ], hasTests: false),
]

let byName = Dictionary(uniqueKeysWithValues: modules.map { ($0.name, $0) })

/// The selected modules plus everything they need, or every module when nothing is selected.
func included() -> Set<String> {
  guard !selection.isEmpty else { return Set(byName.keys) }
  var result: Set<String> = []
  var queue = Array(selection)
  while let name = queue.popLast() {
    guard let module = byName[name], result.insert(name).inserted else { continue }
    queue += module.uses + ["WingsuitCore"]
    if selection.contains(name) { queue += module.testUses + ["WingsuitMocks"] }
  }
  if !galleryUses.isEmpty { result.formUnion(["wingsuit-gallery", "SnapshotKit"]) }
  return result
}

let active = included()
let settings: [SwiftSetting] = [.swiftLanguageMode(.v6)]
let optimized: SwiftSetting = .unsafeFlags(["-O"], .when(configuration: .debug))
var targets: [Target] = []

for module in modules where active.contains(module.name) {
  var dependencies = module.uses.map { Target.Dependency.target(name: $0) } + module.products
  if module.name != "WingsuitCore" { dependencies.append("WingsuitCore") }
  if module.isExecutable {
    targets.append(
      .executableTarget(
        name: module.name, dependencies: dependencies, path: module.path,
        resources: module.resources, swiftSettings: settings))
  } else {
    targets.append(
      .target(
        name: module.name, dependencies: dependencies, path: module.path,
        resources: module.resources,
        swiftSettings: settings + (module.isOptimized ? [optimized] : [])))
  }
  // A module's tests load with the full package or when that module itself is selected.
  if module.hasTests, selection.isEmpty || selection.contains(module.name) {
    var uses = Set(module.testUses + ["WingsuitCore", "WingsuitMocks", module.name])
    uses.formUnion(module.uses)
    targets.append(
      .testTarget(
        name: "\(module.name)Tests",
        dependencies: uses.sorted().map { .target(name: $0) },
        path: "Tests/\(module.name)Tests", swiftSettings: settings))
  }
}

let needsFluidAudio = active.contains("Voice")

let package = Package(
  name: "Wingsuit",
  platforms: [.macOS(.v26)],
  products: modules.filter { $0.isExecutable && active.contains($0.name) }
    .map { .executable(name: $0.name, targets: [$0.name]) },
  dependencies: needsFluidAudio
    ? [.package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.8")] : [],
  targets: targets
)
