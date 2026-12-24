import Foundation
import Synchronization
import WingsuitCore
import WingsuitMocks

/// Shows every watcher the same pictures and news at the same moments and scores what it says.
public struct WatcherComparison: Sendable {
  public struct Candidate: Sendable {
    let name: String
    let make: @Sendable () -> any ChangeWatching
    public init(name: String, make: @escaping @Sendable () -> any ChangeWatching) {
      self.name = name
      self.make = make
    }
  }

  struct Observation: Sendable {
    let verdict: EffectVerdict
    let verdictMS: Double
    let lastMeaningfulMS: Int?
    let settledMS: Int?
  }

  /// After the last picture nothing more arrives, like on a real screen that has come to rest.
  private static let quietPeriod = Duration.milliseconds(700)

  let candidates: [Candidate]

  public init(_ candidates: Candidate...) { self.candidates = candidates }

  // MARK: Scenes

  /// Plays every scene in real time, a few side by side.
  func observe() async -> [[String: Observation]] {
    var results = [[String: Observation]](repeating: [:], count: candidates.count)
    await withTaskGroup(of: (String, [Observation]).self) { group in
      var waiting = Array(WatcherScene.all.enumerated())
      func startNext() {
        guard !waiting.isEmpty else { return }
        let (index, scene) = waiting.removeFirst()
        // Whoever goes second gets each picture a millisecond later, so they take turns.
        group.addTask { (scene.id, await play(scene, isSwapped: index % 2 == 1)) }
      }
      for _ in 0..<3 { startNext() }
      for await (id, observations) in group {
        for (index, observation) in observations.enumerated() { results[index][id] = observation }
        startNext()
      }
    }
    return results
  }

  private func play(_ scene: WatcherScene, isSwapped: Bool) async -> [Observation] {
    let watchers = candidates.map { $0.make() }
    let order = isSwapped ? watchers.indices.reversed() : Array(watchers.indices)
    let clock = ContinuousClock()
    // Drawing happens ahead of time, so it never delays a picture.
    let lead = Duration.milliseconds(60)
    let start = clock.now + lead
    let origin = MonotonicTime.now() + lead
    var next = scene.frame(at: 0, origin: origin)

    let logs = watchers.map { watcher in
      let events = watcher.events()
      return Task {
        var log: [ScreenEvent] = []
        for await event in events { log.append(event) }
        return log
      }
    }
    try? await clock.sleep(until: start, tolerance: .zero)
    for index in order {
      watchers[index].ingest(next)
      if let news = scene.accessibility(at: 0, origin: origin) { watchers[index].ingest(news) }
    }
    let last = scene.offsetsMS.last ?? 0
    let timeout = Duration.milliseconds(last) + Self.quietPeriod
    let verdicts = watchers.map { watcher in
      let token = watcher.expect(scene.effect, from: origin)
      return Task {
        let verdict = await watcher.verdict(for: token, timeout: timeout)
        return (verdict, MonotonicTime.now().milliseconds(since: origin))
      }
    }
    let settling = watchers.map { watcher in
      Task {
        let outcome = await watcher.waitUntilSettled(since: origin, timeout: timeout)
        return (outcome, MonotonicTime.now().milliseconds(since: origin))
      }
    }
    for picture in 1..<scene.offsetsMS.count {
      next = scene.frame(at: picture, origin: origin)
      let due = start + .milliseconds(scene.offsetsMS[picture])
      try? await clock.sleep(until: due, tolerance: .zero)
      for index in order {
        if let news = scene.accessibility(at: picture, origin: origin) {
          watchers[index].ingest(news)
        }
        watchers[index].ingest(next)
      }
    }
    try? await clock.sleep(until: start + timeout, tolerance: .zero)

    var observations: [Observation] = []
    for index in watchers.indices {
      let (verdict, verdictAt) = await verdicts[index].value
      let (outcome, outcomeAt) = await settling[index].value
      logs[index].cancel()
      var lastChange: Int?
      var settled: Int?
      for event in await logs[index].value {
        switch event {
        case .changed(let change) where change.at > origin:
          lastChange = Int(change.at.milliseconds(since: origin).rounded())
          settled = nil
        case .settled(let rest) where rest.at > origin:
          settled = Int(rest.at.milliseconds(since: origin).rounded())
        default: break
        }
      }
      if lastChange == nil, outcome == .unchanged { settled = Int(outcomeAt.rounded()) }
      observations.append(
        Observation(
          verdict: verdict, verdictMS: verdictAt, lastMeaningfulMS: lastChange, settledMS: settled))
    }
    return observations
  }

  // MARK: Cost

  /// Time per picture at full resolution, taking turns, with pictures that change a little or a lot.
  func costs() -> [[Double]] {
    let scenes = [
      WatcherScene(scene: .scrollDown, display: .macBook), .init(scene: .text, display: .macBook),
      .init(scene: .video, display: .macBook),
    ]
    let origin = MonotonicTime.now()
    var samples = [[Double]](repeating: [], count: candidates.count)
    for scene in scenes {
      let pictures = scene.offsetsMS.indices.prefix(5).map { scene.frame(at: $0, origin: origin) }
      let watchers = candidates.map { $0.make() }
      for round in 0..<210 {
        // There and back again, so every step is a small one.
        let step = round % (2 * pictures.count - 2)
        var picture = pictures[step < pictures.count ? step : 2 * pictures.count - 2 - step]
        picture.sequence = UInt64(round + 1)
        picture.capturedAt = origin + .milliseconds(33 * round)
        let order = Array(watchers.indices)
        for index in round % 2 == 0 ? order : order.reversed() {
          let start = MonotonicTime.now()
          watchers[index].ingest(picture)
          let cost = MonotonicTime.now().milliseconds(since: start)
          if round >= 10 { samples[index].append(cost) }
        }
      }
    }
    return samples
  }

  // MARK: Report

  public struct Report: Sendable {
    public let text: String
    /// Nil when the rules don't settle it.
    public let winner: String?
  }

  public func run() async -> Report {
    let observations = await observe()
    let costs = costs().map { $0.sorted() }
    let names = candidates.map(\.name)
    var lines: [String] = []
    var scores: [ComparisonScore] = []
    for index in names.indices {
      let seen = observations[index]
      let judged = seen.mapValues {
        ComparisonScore.Observation(
          verdict: $0.verdict, lastMeaningfulMS: $0.lastMeaningfulMS, settledMS: $0.settledMS)
      }
      guard let score = ComparisonScore.watcher(judged) else {
        return Report(text: "\(names[index]) didn't finish every scene.", winner: nil)
      }
      scores.append(score)
      var delays: [Double] = []
      var falseAlarms: [String] = []
      for scene in WatcherScene.all {
        guard let result = seen[scene.id] else { continue }
        if case .abort = scene.outcome {
          if case .unexpected = result.verdict, let change = scene.lastChangeMS {
            delays.append(result.verdictMS - Double(change))
          }
        } else if case .unexpected = result.verdict {
          falseAlarms.append(scene.id)
        }
      }
      delays.sort()
      func share(_ values: [Double], _ part: Double) -> String {
        guard !values.isEmpty else { return "—" }
        let value = values[min(values.count - 1, Int(Double(values.count) * part))]
        return value.formatted(.number.precision(.fractionLength(2)))
      }
      lines.append(
        "\(names[index]) — \(score.points) of \(score.cases * 100) points, "
          + "\(score.violations.count) missed surprises, \(falseAlarms.count) false alarms")
      lines.append(
        "  stops after p50 \(share(delays, 0.5)) ms, max \(share(delays, 1)) ms; "
          + "per picture p50 \(share(costs[index], 0.5)) ms, p90 \(share(costs[index], 0.9)) ms, "
          + "p99 \(share(costs[index], 0.99)) ms")
      for id in (score.violations + falseAlarms).sorted() { lines.append("  wrong: \(id)") }
      for scene in WatcherScene.all {
        guard let result = seen[scene.id],
          let alone = ComparisonScore.points(
            for: scene,
            .init(
              verdict: result.verdict, lastMeaningfulMS: result.lastMeaningfulMS,
              settledMS: result.settledMS)), alone < 100
        else { continue }
        lines.append(
          "  \(scene.id): \(alone) points, last change \(result.lastMeaningfulMS.map(String.init) ?? "none")"
            + " (is \(scene.lastChangeMS.map(String.init) ?? "none")),"
            + " settled \(result.settledMS.map(String.init) ?? "never")")
      }
    }
    guard scores.count == 2 else {
      return Report(
        text: lines.joined(separator: "\n"), winner: scores[0].violations.isEmpty ? names[0] : nil)
    }
    let winner: String? =
      switch scores[0].compare(
        to: scores[1], firstMedianMS: costs[0][costs[0].count / 2],
        secondMedianMS: costs[1][costs[1].count / 2])
      {
      case .first: names[0]
      case .second: names[1]
      case .tied, .undecided: nil
      }
    lines.append("Winner — \(winner ?? "not decided")")
    return Report(text: lines.joined(separator: "\n"), winner: winner)
  }
}
