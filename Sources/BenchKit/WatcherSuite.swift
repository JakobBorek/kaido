import WingsuitCore

/// How much the watcher costs per picture and how soon it knows that the screen has come to rest.
public struct WatcherSuite: BenchSuite {
  public let name = "Change watcher on synthetic screens"
  private let comparison: WatcherComparison

  struct MissedSurprise: Error { let scenes: [String] }

  public init(_ watcher: WatcherComparison.Candidate) { comparison = WatcherComparison(watcher) }

  public func measure() async throws -> [BenchResult] {
    let seen = await comparison.observe()[0]
    let missed = WatcherScene.all.filter { scene in
      guard case .abort = scene.outcome else { return false }
      if case .unexpected? = seen[scene.id]?.verdict { return false }
      return true
    }
    // A fast watcher that misses a dialog has no speed worth reporting.
    guard missed.isEmpty else { throw MissedSurprise(scenes: missed.map(\.id)) }
    let delays = seen.values.compactMap { result -> Double? in
      guard let settled = result.settledMS, let last = result.lastMeaningfulMS else { return nil }
      return Double(settled - last)
    }
    return [
      BenchResult(metric: .watcherFrame, samples: comparison.costs()[0]),
      BenchResult(metric: .settleDetection, samples: delays),
    ]
  }
}
