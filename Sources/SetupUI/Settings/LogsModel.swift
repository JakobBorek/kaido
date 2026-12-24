import Foundation
import Observation
import WingsuitCore

/// The files in the log folder. Touches only the ones Wingsuit writes there itself.
@MainActor
@Observable
final class LogsModel {
  struct Contents: Equatable, Sendable {
    var files = 0
    var bytes: Int64 = 0
  }

  private(set) var contents: Contents?
  private(set) var problem: String?

  @ObservationIgnored private let log: any ActionLogging
  @ObservationIgnored private let folder: URL?

  init(log: any ActionLogging, folder: URL?) {
    self.log = log
    self.folder = folder
  }

  var location: URL { folder ?? AppPaths.logs }

  func refresh() async {
    let folder = location
    contents = await Task.detached { Self.measure(folder) }.value
  }

  func deleteAll() async {
    problem = nil
    // Lines still on their way to the disk would bring the file back right after it's gone.
    await log.flush()
    let folder = location
    let left = await Task.detached {
      for file in Self.logFiles(in: folder) { try? FileManager.default.removeItem(at: file) }
      return Self.measure(folder)
    }.value
    contents = left
    if left.files > 0 { problem = "Some logs couldn’t be deleted. Open the folder to look." }
  }

  private nonisolated static func measure(_ folder: URL) -> Contents {
    logFiles(in: folder).reduce(into: Contents()) { sum, file in
      sum.files += 1
      sum.bytes += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }
  }

  private nonisolated static func logFiles(in folder: URL) -> [URL] {
    let found = try? FileManager.default.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey])
    return (found ?? []).filter { file in
      let name = file.lastPathComponent
      return (name.hasPrefix("actions-") || name.hasPrefix("frame-"))
        && (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }
  }
}
