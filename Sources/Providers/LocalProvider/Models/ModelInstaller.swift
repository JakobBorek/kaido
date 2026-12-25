import CryptoKit
import Foundation
import WingsuitCore

/// Downloads the models in the lock file. A file gets its real name only once every byte is checked, so
/// whatever has that name is complete. Interrupted downloads go on where they stopped.
public struct ModelInstaller: ModelInstalling {
  /// Kept free beyond the download itself, so the Mac still works afterwards.
  static let reserve: Int64 = 2_000_000_000

  private let lock: ModelsLock
  private let folder: URL
  private let retries: [Duration]
  private let availableBytes: @Sendable (URL) -> Int64?

  public init(lock: ModelsLock, folder: URL = AppPaths.models) {
    self.init(
      lock: lock, folder: folder, retries: [.seconds(1), .seconds(3), .seconds(8), .seconds(20)],
      availableBytes: Self.freeSpace)
  }

  init(
    lock: ModelsLock, folder: URL, retries: [Duration],
    availableBytes: @escaping @Sendable (URL) -> Int64?
  ) {
    self.lock = lock
    self.folder = folder
    self.retries = retries
    self.availableBytes = availableBytes
  }

  /// The list that came with the app. Nil outside a bundle.
  public static func bundledLock(in bundle: Bundle = .main) -> ModelsLock? {
    guard let url = bundle.url(forResource: "models", withExtension: "lock"),
      let data = try? Data(contentsOf: url)
    else { return nil }
    return try? JSONDecoder().decode(ModelsLock.self, from: data)
  }

  public func catalog() -> ModelsLock { lock }

  public func folder(of model: LocalModelSpec) -> URL {
    folder.appending(path: model.id, directoryHint: .isDirectory)
  }

  public func state(of model: LocalModelSpec) async -> ModelInstallState {
    guard isSafe(model) else { return .notInstalled }
    let sizes = model.files.map { file in
      let place = self.place(of: file, in: model)
      if Self.size(place) == file.bytes { return (isDone: true, bytes: file.bytes) }
      return (isDone: false, bytes: min(Self.size(Self.partial(place)) ?? 0, file.bytes))
    }
    if sizes.allSatisfy(\.isDone), !sizes.isEmpty { return .installed(folder(of: model)) }
    let bytes = sizes.reduce(0) { $0 + $1.bytes }
    return bytes > 0 ? .partial(bytes: bytes) : .notInstalled
  }

  public func install(_ model: LocalModelSpec) -> AsyncThrowingStream<DownloadProgress, any Error> {
    AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { output in
      let work = Task {
        do {
          try await run(model) { output.yield($0) }
          output.finish()
        } catch is CancellationError {
          output.finish(throwing: ModelDownloadError.cancelled)
        } catch {
          output.finish(throwing: error)
        }
      }
      output.onTermination = { _ in work.cancel() }
    }
  }

  public func remove(_ model: LocalModelSpec) async throws {
    guard isSafe(model) else { return }
    let place = folder(of: model)
    guard FileManager.default.fileExists(atPath: place.path) else { return }
    try FileManager.default.removeItem(at: place)
  }

  // MARK: Installing

  private func run(
    _ model: LocalModelSpec, report: @escaping @Sendable (DownloadProgress) -> Void
  ) async throws {
    guard isSafe(model) else { throw ModelDownloadError.network("The model list is damaged.") }
    let home = folder(of: model)
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    var remaining = model.downloadBytes
    switch await state(of: model) {
    case .installed: remaining = 0
    case .partial(let bytes): remaining -= bytes
    case .notInstalled: break
    }
    if remaining > 0, let free = availableBytes(home), free < remaining + Self.reserve {
      throw ModelDownloadError.notEnoughDiskSpace(
        neededBytes: remaining + Self.reserve, availableBytes: free)
    }
    let meter = ProgressMeter(total: model.downloadBytes, report: report)
    var done: Int64 = 0
    for file in model.files {
      let place = place(of: file, in: model)
      if Self.size(place) != file.bytes {
        try FileManager.default.createDirectory(
          at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        try await fetch(file, to: place, before: done, meter)
      }
      done += file.bytes
      meter.set(done)
    }
    meter.finish()
  }

  private func fetch(
    _ file: ModelFile, to place: URL, before done: Int64, _ meter: ProgressMeter
  ) async throws {
    var waits = retries[...]
    // A damaged file starts over once. If it's wrong again, the source is wrong.
    var mayStartOver = true
    while true {
      do {
        let part = Self.partial(place)
        let digest = try await FileDownload(file: file, part: part).run { received in
          meter.set(done + received)
        }
        meter.verify()
        guard digest == file.sha256.lowercased() else {
          try? FileManager.default.removeItem(at: part)
          guard mayStartOver else { throw ModelDownloadError.checksumMismatch(file.path) }
          mayStartOver = false
          continue
        }
        guard rename(part.path, place.path) == 0 else {
          throw ModelDownloadError.network("The finished file couldn't be saved.")
        }
        return
      } catch let failure as DownloadFailure {
        try Task.checkCancellation()
        guard failure.isTemporary, let wait = waits.popFirst() else {
          throw ModelDownloadError.network(failure.message)
        }
        try await Task.sleep(for: wait)
      }
    }
  }

  // MARK: Places

  /// The list decides where files go, so it may not point out of the model's own folder.
  private func isSafe(_ model: LocalModelSpec) -> Bool {
    func isPlain(_ name: Substring) -> Bool { !name.isEmpty && !name.hasPrefix(".") }
    return isPlain(model.id[...]) && !model.id.contains("/")
      && model.files.allSatisfy { file in
        file.bytes > 0 && file.sha256.count == 64
          && file.path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy(isPlain)
      }
  }

  private func place(of file: ModelFile, in model: LocalModelSpec) -> URL {
    folder(of: model).appending(path: file.path, directoryHint: .notDirectory)
  }

  private static func partial(_ place: URL) -> URL { place.appendingPathExtension("partial") }

  private static func size(_ url: URL) -> Int64? {
    (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
  }

  private static func freeSpace(at url: URL) -> Int64? {
    try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
      .volumeAvailableCapacityForImportantUsage
  }
}
