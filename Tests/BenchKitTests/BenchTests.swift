import BenchKit
import Foundation
import Testing
import WingsuitCore

@Test func verdictBoundaries() {
  let metric = LatencyMetric.hotkeyToBar
  #expect(BenchResult(metric: metric, samples: [120]).verdict == .pass)
  #expect(BenchResult(metric: metric, samples: [150]).verdict == .overTarget)
  #expect(BenchResult(metric: metric, samples: [151]).verdict == .fail)
  #expect(BenchResult(metric: .frameEncode, samples: [90]).verdict == .overTarget)
}

@Test func noInventedMeasurements() throws {
  for samples: [Double] in [[], [.nan], [1, -.infinity], [-1, 0]] {
    let result = BenchResult(metric: .instantCommand, samples: samples)
    #expect(result.summary == nil)
    #expect(result.verdict == .unmeasured)
    #expect(result.row.contains("not measured"))
    _ = try JSONEncoder().encode(result)
  }
}

@Test func keepsOutliers() throws {
  let samples: [Double] = [1000, 3, 1, 6, 8, 2, 4, 9, 10, 5, 7]
  let result = BenchResult(metric: .instantCommand, samples: samples)
  let summary = try #require(result.summary)
  #expect(result.samples == samples)
  #expect(summary.p50 == 6)
  #expect(summary.p90 == 10)
  #expect(summary.maximum == 1000)
  #expect(result.row.contains("p90 10 ms"))
}

@Test func updateOnlyOwnedSection() throws {
  let result = BenchResult(metric: .instantCommand, samples: [71, 72, 73])
  let report = BenchReport(results: [result], revision: "test")
  #expect(report.failed)
  let once = try report.updating("Earlier timings\n") + "More info\n"
  #expect(try report.updating(once) == once)
  #expect(once.hasPrefix("Earlier timings"))
  #expect(once.contains("72.000"))
  for malformed in ["<!-- wingsuit-bench:start -->", "<!-- wingsuit-bench:end -->", once + once] {
    #expect(throws: BenchReport.ReportError.self) { try report.updating(malformed) }
  }
}

@Test func writeAndRereadReports() throws {
  let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(
    at: root.appending(path: "docs"), withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: root) }
  let files = ["README.md", "docs/LATENCY.md"].map { root.appending(path: $0) }
  for file in files { try "Keep this".write(to: file, atomically: true, encoding: .utf8) }
  let report = BenchReport(
    results: [.init(metric: .localStep, samples: [], unavailable: "No local model")],
    revision: "test")
  try report.save(in: root)
  try report.save(in: root)
  for file in files {
    let output = try String(contentsOf: file, encoding: .utf8)
    #expect(output.hasPrefix("Keep this"))
    #expect(output.components(separatedBy: "No local model").count == 2)
  }
  let data = try Data(contentsOf: root.appending(path: "build/bench/latency.json"))
  let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
  #expect(json["revision"] as? String == "test")
  #expect(!report.failed)
}
