import Foundation
import WingsuitCore

public protocol BenchSuite: Sendable {
  var name: String { get }
  func measure() async throws -> [BenchResult]
}

public struct BenchResult: Sendable, Encodable {
  /// Additional intervals from the same run have no independent acceptance target.
  public struct Detail: Sendable, Encodable {
    public let label: String
    public let samples: [Double]
  }
  public let details: [Detail]
  public enum Verdict: String, Encodable, Sendable {
    case pass, overTarget, fail, unmeasured
  }
  public let metric: LatencyMetric
  public let label: String
  public let samples: [Double]
  public let summary: LatencySummary?
  public let reason: String?
  public let verdict: Verdict
  public let target: Double

  public init(
    metric: LatencyMetric, samples: [Double], label: String? = nil, unavailable: String? = nil,
    details: [Detail] = []
  ) {
    self.metric = metric
    self.label = label ?? metric.title
    target = metric.target
    let invalid =
      samples.contains { !$0.isFinite || $0 < 0 }
      || details.contains { detail in
        detail.samples.count != samples.count || detail.samples.contains { !$0.isFinite || $0 < 0 }
      }
    self.details = invalid ? [] : details
    self.samples = invalid ? [] : samples
    summary = LatencySummary(metric: metric, samples: self.samples)
    if let summary {
      reason = nil
      verdict =
        summary.meetsTarget
        ? .pass : metric.isAcceptanceCriterion && summary.failsBench ? .fail : .overTarget
    } else {
      reason = invalid ? "Invalid timing sample" : unavailable ?? "No samples"
      verdict = .unmeasured
    }
  }

  public var row: String {
    guard let summary else { return "\(label) | not measured | \(reason ?? "No samples")" }
    return
      "\(label) | \(summary.count) samples | p50 \(summary.p50.formatted()) ms | p90 \(summary.p90.formatted()) ms | max \(summary.maximum.formatted()) ms | target \(target.formatted()) ms | \(verdict.rawValue)"
  }
}
