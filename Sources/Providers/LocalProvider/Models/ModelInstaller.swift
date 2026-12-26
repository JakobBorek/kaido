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

  /// Whether there's a model that can think right now. Only looks at the sizes of files.
  public var hasAny: Bool {
    lock.models.contains { model in
      model.role == .action && !model.files.isEmpty && isSafe(model)
        && model.files.allSatisfy { isUsable($0, in: model) }
    }
  }

  public func state(of model: LocalModelSpec) async -> ModelInstallState {
    guard isSafe(model) else { return .notInstalled }
    let sizes = model.files.map { file in
      let place = self.place(of: file, in: model)
      if isUsable(file, in: model) { return (isDone: true, bytes: file.bytes) }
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
    var remaining = model.files.reduce(0) {
      twin(of: $1, besides: model) == nil ? $0 + $1.bytes : $0
    }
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
      if !file.isWhole(Self.size(place)) {
        try FileManager.default.createDirectory(
          at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let twin = twin(of: file, besides: model) {
          try Self.copy(twin, to: place)
        } else {
          try await fetch(file, to: place, before: done, meter)
        }
      }
      done += file.bytes
      meter.set(done)
    }
    for old in model.addOns.flatMap({ older($0, in: model) }) {
      try? FileManager.default.removeItem(at: old)
    }
    meter.finish()
  }

  // MARK: What was learned

  /// An update of the app may know of a newer add-on. Until that's here the model goes on with the one it has: nobody's AI is gone after an update.
  private func isUsable(_ file: ModelFile, in model: LocalModelSpec) -> Bool {
    if file.isWhole(Self.size(place(of: file, in: model))) { return true }
    guard model.addOns.contains(file) else { return false }
    // Without the second one it knows less, but it works as it did before there was one.
    return file != model.addOn || !older(file, in: model).isEmpty
  }

  /// "holo-1.lora.gguf" is an older one of "holo-2.lora.gguf". The newest of them first.
  private func older(_ file: ModelFile, in model: LocalModelSpec) -> [URL] {
    func parts(_ name: String) -> (stem: Substring, number: Int)? {
      guard let match = name.wholeMatch(of: /(.+)-(\d+)\.lora\.gguf/), let number = Int(match.2)
      else { return nil }
      return (match.1, number)
    }
    guard let new = parts(file.path) else { return [] }
    let home = folder(of: model)
    let names = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
    return names.compactMap { name -> (place: URL, number: Int)? in
      guard let old = parts(name), old.stem == new.stem, old.number < new.number else { return nil }
      let place = home.appending(path: name)
      return (Self.size(place) ?? 0) > 0 ? (place, old.number) : nil
    }.sorted { $0.number > $1.number }.map(\.place)
  }

  /// What the model has learned, as far as it's here. Their order says which is which, so nothing comes after one that's missing.
  public func addOns(of model: LocalModelSpec) -> [URL] {
    var found: [URL] = []
    for file in model.addOns {
      let place = place(of: file, in: model)
      guard let one = file.isWhole(Self.size(place)) ? place : older(file, in: model).first else {
        break
      }
      found.append(one)
    }
    return found
  }

  /// Fetches what installed models have learned since: a few megabytes. Without internet the old one stays, and it's tried again another time.
  public func updateAddOns() async {
    for model in lock.models where isSafe(model) {
      guard !Task.isCancelled, case .installed = await state(of: model),
        model.addOns.contains(where: { !$0.isWhole(Self.size(place(of: $0, in: model))) })
      else { continue }
      try? await run(model) { _ in }
    }
  }

  /// The same file in the folder of another model, for models that differ only in what was learned later.
  private func twin(of file: ModelFile, besides model: LocalModelSpec) -> URL? {
    for other in lock.models where other.id != model.id && isSafe(other) {
      for same in other.files where same.sha256 == file.sha256 && same.bytes == file.bytes {
        let place = place(of: same, in: other)
        // It got its name only after it was checked.
        if file.isWhole(Self.size(place)) { return place }
      }
    }
    return nil
  }

  /// The disk keeps one file under both names until one of them changes, so this takes neither time nor space.
  private static func copy(_ twin: URL, to place: URL) throws {
    let part = partial(place)
    try? FileManager.default.removeItem(at: part)
    try FileManager.default.copyItem(at: twin, to: part)
    guard rename(part.path, place.path) == 0 else {
      throw ModelDownloadError.network("The finished file couldn't be saved.")
    }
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
        slim(file, at: place)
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

  // MARK: Slimming

  /// Models from before the app could do that.
  public func slimInstalled() async {
    for model in lock.models where isSafe(model) {
      guard case .installed = await state(of: model) else { continue }
      for file in model.files where !Task.isCancelled { slim(file, at: place(of: file, in: model)) }
    }
  }

  /// Takes out what the app can't use. If anything about the result isn't exactly as expected, the file stays as it came, and works.
  private func slim(_ file: ModelFile, at place: URL) {
    guard let slim = file.slim, Self.size(place) == file.bytes,
      availableBytes(place) ?? 0 > slim.bytes + Self.reserve
    else { return }
    let new = place.appendingPathExtension("slim")
    defer { try? FileManager.default.removeItem(at: new) }
    guard (try? ModelDiet.slim(place, to: new)) != nil, Self.size(new) == slim.bytes,
      let digest = try? Self.digest(of: new), digest == slim.sha256.lowercased()
    else { return }
    // Whoever has the old one open keeps it until they're done.
    _ = rename(new.path, place.path)
  }

  private static func digest(of url: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var hasher = SHA256()
    while let data = try handle.read(upToCount: 8 << 20), !data.isEmpty {
      hasher.update(data: data)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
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
