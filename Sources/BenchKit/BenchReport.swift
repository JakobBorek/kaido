import Foundation
import WingsuitCore

public struct BenchReport: Encodable, Sendable {
  public let generatedAt: Date
  public let system: String
  public let processors: Int
  public let memoryBytes: UInt64
  public let build: String
  public let revision: String
  public let results: [BenchResult]

  public init(results: [BenchResult], revision: String) {
    self.results = results
    self.revision = revision
    let machine = ProcessInfo.processInfo
    system = machine.operatingSystemVersionString
    processors = machine.processorCount
    memoryBytes = machine.physicalMemory
    generatedAt = Date()
    #if DEBUG
      build = "debug"
    #else
      build = "release"
    #endif
  }

  public var failed: Bool { results.contains { $0.verdict == .fail } }

  private static let start = "<!-- wingsuit-bench:start -->"
  private static let end = "<!-- wingsuit-bench:end -->"

  public enum ReportError: Error { case invalidMarkers }

  /// Refuse to overwrite anything if the marker pair is incomplete or ambiguous.
  public func updating(_ document: String) throws -> String {
    let sections = document.components(separatedBy: Self.start)
    let tails = document.components(separatedBy: Self.end)
    let block = Self.start + "\n" + table + "\n" + Self.end
    if sections.count == 1 && tails.count == 1 {
      return document + (document.hasSuffix("\n") ? "\n" : "\n\n") + block + "\n"
    }
    guard sections.count == 2, tails.count == 2, sections[1].contains(Self.end) else {
      throw ReportError.invalidMarkers
    }
    return sections[0] + block + tails[1]
  }

  public var table: String {
    var lines = [
      "## Offline benchmark",
      "",
      "\(build.capitalized) build on \(system), \(processors) cores, \(memoryBytes / (1 << 30)) GiB RAM.",
      "Timings use synthetic input and exclude the first five warm-up runs.",
      "These measurements do not establish end-to-end performance on a live Mac.",
      "",
      "| Interval (ms) | Samples | p50 | p90 | Max | Target | Verdict |",
      "|---|---:|---:|---:|---:|---:|---|",
    ]
    func number(_ value: Double) -> String {
      String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
    for result in results {
      guard let s = result.summary else { continue }
      lines.append(
        "| \(result.label) | \(s.count) | \(number(s.p50)) | \(number(s.p90)) | \(number(s.maximum)) | \(number(result.target)) | \(result.verdict.rawValue) |"
      )
    }
    let details = results.flatMap { result in
      result.details.compactMap { detail -> String? in
        guard let s = LatencySummary(metric: result.metric, samples: detail.samples) else {
          return nil
        }
        return
          "| \(detail.label) | \(s.count) | \(number(s.p50)) | \(number(s.p90)) | \(number(s.maximum)) |"
      }
    }
    if !details.isEmpty {
      lines +=
        [
          "", "### Local replay diagnostics", "",
          "These intervals include only local work and loopback delivery. Live API timings remain separate.",
          "", "| Interval (ms) | Samples | p50 | p90 | Max |", "|---|---:|---:|---:|---:|",
        ] + details
    }
    let missing = results.filter { $0.verdict == .unmeasured }
    if !missing.isEmpty {
      lines += ["", "### Not measured", ""]
      for item in missing {
        lines.append("- \(item.label) — \(item.reason ?? "No samples")")
      }
    }
    return lines.joined(separator: "\n")
  }

  public func save(in root: URL) throws {
    let urls = ["docs/LATENCY.md", "README.md"].map { root.appending(path: $0) }
    let updated = try urls.map { try updating(String(contentsOf: $0, encoding: .utf8)) }
    let folder = root.appending(path: "build/bench")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    try encoder.encode(self).write(to: folder.appending(path: "latency.json"), options: .atomic)
    for (url, contents) in zip(urls, updated) {
      try contents.write(to: url, atomically: true, encoding: .utf8)
    }
  }
}
