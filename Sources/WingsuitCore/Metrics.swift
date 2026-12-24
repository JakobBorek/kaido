import Foundation
import Synchronization
import os

/// Everything Wingsuit times. The first eight are the acceptance criteria of §7.
public enum LatencyMetric: String, Sendable, Hashable, Codable, CaseIterable {
  case hotkeyToBar
  case speechEndToFinal
  case instantCommand
  case apiFirstToolStandard
  case apiFirstToolFastest
  case apiStepFastest
  case localStep
  case takeoverToPause

  // Supporting numbers that explain the ones above.
  case captureStart
  case frameEncode
  case axSnapshot
  case watcherFrame
  case settleDetection
  case requestBuild
  case overlayFrame
  case partialToAction
  case speculationDecision

  /// The p50 target in milliseconds.
  public var target: Double {
    switch self {
    case .hotkeyToBar: 120
    case .speechEndToFinal: 250
    case .instantCommand: 50
    case .apiFirstToolStandard: 2500
    case .apiFirstToolFastest: 1500
    case .apiStepFastest: 2000
    case .localStep: 2500
    case .takeoverToPause: 16
    case .captureStart: 200
    case .frameEncode: 15
    case .axSnapshot: 80
    case .watcherFrame: 2
    case .settleDetection: 400
    case .requestBuild: 5
    case .overlayFrame: 8
    case .partialToAction: 300
    case .speculationDecision: 5
    }
  }

  /// Part of §7, so missing it by more than 25 % fails the bench.
  public var isAcceptanceCriterion: Bool {
    switch self {
    case .hotkeyToBar, .speechEndToFinal, .instantCommand, .apiFirstToolStandard,
      .apiFirstToolFastest, .apiStepFastest, .localStep, .takeoverToPause:
      true
    default: false
    }
  }

  public var title: String {
    switch self {
    case .hotkeyToBar: "Hotkey to bar visible and listening"
    case .speechEndToFinal: "Speech end to final transcript"
    case .instantCommand: "Instant command to action posted"
    case .apiFirstToolStandard: "API request to first action (Default)"
    case .apiFirstToolFastest: "API request to first action (Fastest)"
    case .apiStepFastest: "API step (Fastest)"
    case .localStep: "Local step"
    case .takeoverToPause: "Takeover to agent paused"
    case .captureStart: "Capture start to first frame"
    case .frameEncode: "Screenshot encode"
    case .axSnapshot: "Element list"
    case .watcherFrame: "Change watcher, per frame"
    case .settleDetection: "Last change to settled"
    case .requestBuild: "Last result to request sent"
    case .overlayFrame: "Overlay, per frame"
    case .partialToAction: "Actionable partial to action posted"
    case .speculationDecision: "Speculation decision"
    }
  }
}

public struct LatencySummary: Sendable, Hashable, Codable {
  public var metric: LatencyMetric
  public var count: Int
  public var p50: Double
  public var p90: Double
  public var minimum: Double
  public var maximum: Double

  public init?(metric: LatencyMetric, samples: [Double]) {
    guard !samples.isEmpty else { return nil }
    let sorted = samples.sorted()
    func percentile(_ fraction: Double) -> Double {
      let position = fraction * Double(sorted.count - 1)
      let lower = Int(position)
      let upper = min(lower + 1, sorted.count - 1)
      return sorted[lower] + (sorted[upper] - sorted[lower]) * (position - Double(lower))
    }
    self.metric = metric
    count = sorted.count
    p50 = percentile(0.5)
    p90 = percentile(0.9)
    minimum = sorted[0]
    maximum = sorted[sorted.count - 1]
  }

  public var meetsTarget: Bool { p50 <= metric.target }
  /// Misses by more than 25 %.
  public var failsBench: Bool { p50 > metric.target * 1.25 }
}

/// Collects timings. Recording costs about a microsecond, so it stays on in release builds. Also
/// emits signposts for Instruments.
public final class LatencyRecorder: Sendable {
  public static let shared = LatencyRecorder()

  /// Per metric, only the newest samples are kept.
  public static let capacity = 2000

  private let samples = Mutex<[LatencyMetric: [Double]]>([:])
  private let signposter = OSSignposter(subsystem: AppIdentity.bundleID, category: "latency")

  public init() {}

  public func record(_ metric: LatencyMetric, milliseconds: Double) {
    samples.withLock { samples in
      samples[metric, default: []].append(milliseconds)
      if samples[metric, default: []].count > Self.capacity {
        samples[metric]?.removeFirst(Self.capacity / 4)
      }
    }
    signposter.emitEvent("latency", "\(metric.rawValue, privacy: .public) \(milliseconds)")
  }

  /// Records the time from `start` until `end`.
  public func record(
    _ metric: LatencyMetric, from start: MonotonicTime, to end: MonotonicTime = .now()
  ) {
    record(metric, milliseconds: end.milliseconds(since: start))
  }

  public func measure<T>(_ metric: LatencyMetric, _ body: () throws -> T) rethrows -> T {
    let start = MonotonicTime.now()
    defer { record(metric, from: start) }
    return try body()
  }

  public func samples(for metric: LatencyMetric) -> [Double] {
    samples.withLock { $0[metric] ?? [] }
  }

  public func summary(for metric: LatencyMetric) -> LatencySummary? {
    LatencySummary(metric: metric, samples: samples(for: metric))
  }

  public func reset() {
    samples.withLock { $0.removeAll() }
  }
}
