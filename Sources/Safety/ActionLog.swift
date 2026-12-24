import Darwin
import Foundation
import Synchronization
import WingsuitCore

/// The serial queue owns the order of appends, retention sweeps and flush barriers.
public final class ActionLog: ActionLogging {
  private let lastSweep = Mutex<String?>(nil)
  private let directory: URL
  private let settings: any SettingsStoring
  private let queue = DispatchQueue(label: "dev.wingsuit.action-log", qos: .utility)

  public init(settings: any SettingsStoring, directory: URL = AppPaths.logs) {
    self.settings = settings
    self.directory = directory
    queue.async { self.sweep() }
  }

  private func day(_ date: Date) -> String {
    date.formatted(.iso8601.year().month().day())
  }

  public func log(_ entry: ActionLogEntry) {
    queue.async { self.append(entry) }
  }

  private func append(_ entry: ActionLogEntry) {
    let redactor = Redactor()
    let safe = ActionLogEntry(
      at: entry.at, task: redactor.redact(entry.task), event: redactor.redact(entry.event),
      detail: redactor.redact(entry.detail))
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    guard var data = try? encoder.encode(safe) else { return }
    data.append(10)
    self.write(data, name: "actions-\(self.day(entry.at)).jsonl")
  }

  public func attach(_ image: EncodedImage, task: String) {
    guard settings.current.keepsSessionLogs else { return }
    queue.async {
      guard self.settings.current.keepsSessionLogs else { return }
      let id = UUID().uuidString
      self.write(image.data, name: "frame-\(self.day(Date()))-\(id).\(image.format.rawValue)")
      self.append(ActionLogEntry(task: task, event: "picture", detail: id))
    }
  }

  private func write(_ data: Data, name: String) {
    if lastSweep.withLock({ $0 }) != day(Date()) { sweep() }
    try? FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    let folder = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard folder >= 0 else { return }
    defer { close(folder) }
    let file = openat(
      folder, name, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
    guard file >= 0 else { return }
    defer { close(file) }
    var info = stat()
    guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
      info.st_nlink == 1, info.st_uid == geteuid(), fchmod(file, 0o600) == 0
    else { return }
    let handle = FileHandle(fileDescriptor: file, closeOnDealloc: false)
    try? handle.write(contentsOf: data)
  }

  private func sweep() {
    lastSweep.withLock { $0 = day(Date()) }
    let fm = FileManager.default
    guard (try? directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
      let files = try? fm.contentsOfDirectory(
        at: directory, includingPropertiesForKeys: [.isRegularFileKey])
    else { return }
    let oldest = day(Date().addingTimeInterval(-6 * 86400))
    for file in files {
      let name = file.lastPathComponent
      guard
        name.wholeMatch(
          of:
            /actions-\d{4}-\d\d-\d\d\.jsonl|frame-\d{4}-\d\d-\d\d-[\dA-F]{8}(-[\dA-F]{4}){3}-[\dA-F]{12}\.(jpeg|png)/
        ) != nil,
        let start = name.firstIndex(of: "-"), name[name.index(after: start)...].prefix(10) < oldest,
        (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
      else { continue }
      try? fm.removeItem(at: file)
    }
  }

  public func rotate() async {
    await withCheckedContinuation { done in
      queue.async {
        self.sweep(); done.resume()
      }
    }
  }

  public func flush() async {
    await withCheckedContinuation { done in queue.async { done.resume() } }
  }
}
