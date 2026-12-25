import AppKit
import BenchKit
import FixtureKit
import Foundation
import LocalProvider
import PracticeKit
import Watcher
import WingsuitCore

func reason(for metric: LatencyMetric) -> String {
  switch metric {
  case .hotkeyToBar: "No global shortcuts registered in the offline suite"
  case .speechEndToFinal: "Speech recognizer unavailable"
  case .apiFirstToolStandard, .apiFirstToolFastest, .apiStepFastest:
    "No paid requests in the offline suite"
  case .localStep: "Local runtime unavailable"
  case .captureStart: "No live screen capture in the offline suite"
  case .watcherFrame, .settleDetection: "The watcher returned no measurements"
  case .requestBuild: "Local replay returned no measurements"
  case .overlayFrame: "Overlay comparison pending"
  case .partialToAction, .speculationDecision: "Speech prediction comparison pending"
  default: "No registered suite"
  }
}

/// A model on this Mac instead of the stand-in: WINGSUIT_LOCAL_MODEL is an ID from config/models.lock,
/// WINGSUIT_LOCAL_FILES the folder with its files.
func localModel() async throws -> (provider: LocalModelProvider, runtime: LlamaServerRuntime)? {
  let environment = ProcessInfo.processInfo.environment
  guard let id = environment["WINGSUIT_LOCAL_MODEL"],
    let files = environment["WINGSUIT_LOCAL_FILES"]
  else { return nil }
  let here = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
  let lock = try JSONDecoder().decode(
    ModelsLock.self, from: Data(contentsOf: here.appending(path: "config/models.lock")))
  guard let model = lock.model(id: id) else { throw ProviderError.modelUnavailable(id) }
  let runtime = LlamaServerRuntime(binary: here.appending(path: "build/runtime/llama-server"))
  let provider = LocalModelProvider(
    runtime: runtime, model: model, folder: URL(fileURLWithPath: files))
  try await provider.warmUp()
  return (provider, runtime)
}

let watcher = WatcherComparison.Candidate(name: "Watcher") { EvidenceWatcher() }
let suites: [any BenchSuite] = [OfflineSuite(), ProviderReplaySuite(), WatcherSuite(watcher)]
// Lines show up right away, even through a pipe.
setlinebuf(stdout)
let command = CommandLine.arguments.dropFirst().first ?? "latency"
@MainActor func run() async {
  switch command {
  case "list":
    for suite in suites { print(suite.name) }
    print(ComparisonData.summary)
    for metric in LatencyMetric.allCases { print("\(metric.rawValue) — \(metric.target) ms") }
    for task in FixtureTask.all { print("\(task.id) — \(task.instruction)") }
  case "latency", "report":
    do {
      var measured: [BenchResult] = []
      for suite in suites { measured += try await suite.measure() }
      let results = LatencyMetric.allCases.map { metric in
        measured.first { $0.metric == metric }
          ?? BenchResult(metric: metric, samples: [], unavailable: reason(for: metric))
      }
      let report = BenchReport(
        results: results,
        revision: ProcessInfo.processInfo.environment["WINGSUIT_BENCH_REVISION"] ?? "unversioned")
      print(report.table)
      if command == "report" {
        try report.save(in: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
      }
      if report.failed { exit(1) }
    } catch {
      FileHandle.standardError.write(Data("Benchmark failed — \(error)\n".utf8))
      exit(1)
    }
  case "compare":
    let subject = CommandLine.arguments.dropFirst(2).first
    guard subject == "watcher" else {
      FileHandle.standardError.write(Data("Available comparisons — watcher\n".utf8))
      exit(64)
    }
    let report = await WatcherComparison(watcher).run()
    print(report.text)
    if report.winner == nil { exit(1) }
  case "tasks":
    guard ProcessInfo.processInfo.environment["WINGSUIT_LIVE_TESTS"] == "1" else {
      print("Set WINGSUIT_LIVE_TESTS=1 to open the practice window.")
      exit(64)
    }
    let wanted = CommandLine.arguments.dropFirst(2)
    let tasks =
      wanted.isEmpty
      ? FixtureTask.all : wanted.compactMap { id in FixtureTask.all.first { $0.id == id } }
    let folder = ProcessInfo.processInfo.environment["WINGSUIT_PRACTICE_PICTURES"]
    let local: (provider: LocalModelProvider, runtime: LlamaServerRuntime)?
    do { local = try await localModel() } catch {
      print("The local model doesn't start: \(error)")
      exit(1)
    }
    let outcomes = await PracticeRun.run(
      tasks, watcher: { EvidenceWatcher() }, picture: folder.map { URL(fileURLWithPath: $0) },
      provider: local?.provider)
    if let local {
      print("Memory of the local model: \(await local.runtime.residentMegabytes() ?? 0) MB")
      await local.runtime.unload()
    }
    let right = outcomes.filter(\.isRight).count
    print("Practice tasks through the engine: \(right)/\(tasks.count)")
    if right < tasks.count || tasks.isEmpty { exit(1) }
  case "demo":
    let environment = ProcessInfo.processInfo.environment
    _ = await PracticeDemo.run(
      watcher: EvidenceWatcher(),
      seconds: environment["WINGSUIT_DEMO_SECONDS"].flatMap(Double.init),
      pictures: environment["WINGSUIT_PRACTICE_PICTURES"].map { URL(fileURLWithPath: $0) })
  case "situations":
    guard ProcessInfo.processInfo.environment["WINGSUIT_LIVE_TESTS"] == "1" else {
      print("Set WINGSUIT_LIVE_TESTS=1 to open the practice window.")
      exit(64)
    }
    let result = await PracticeRun.runSituations(
      Array(CommandLine.arguments.dropFirst(2)), watcher: { EvidenceWatcher() })
    print("Situations handled: \(result.played - result.wrong.count)/\(result.played)")
    if !result.wrong.isEmpty || result.played == 0 { exit(1) }
  default:
    FileHandle.standardError.write(
      Data(
        "Available commands are list, latency, report, compare, tasks, situations and demo.\n".utf8)
    )
    exit(64)
  }
}

Task {
  await run()
  exit(0)
}
if ["tasks", "situations", "demo"].contains(command) {
  // Windows need a running app.
  NSApplication.shared.setActivationPolicy(.accessory)
  NSApplication.shared.run()
} else {
  dispatchMain()
}
