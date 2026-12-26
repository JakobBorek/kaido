import Foundation
import Observation
import WingsuitCore

/// The models for Local mode: what's here, what's on its way, and removing it. Used by onboarding and
/// Settings, so a download goes on when one window closes and the other opens.
@MainActor
@Observable
final class ModelDownloads {
  enum State: Equatable {
    case unknown, notInstalled
    /// Its turn comes after the one that's downloading.
    case waiting
    /// Part of it is here. Going on starts where it stopped.
    case paused(receivedBytes: Int64)
    case downloading(DownloadProgress)
    case installed
    case removing
  }

  let isAvailable: Bool
  /// The models that can operate the Mac, the recommended one first.
  let models: [LocalModelSpec]
  private(set) var states: [String: State] = [:]
  private(set) var problems: [String: SetupProblem] = [:]

  @ObservationIgnored private let installer: (any ModelInstalling)?
  @ObservationIgnored private var running: [String: Task<Void, Never>] = [:]
  @ObservationIgnored private var queue: [LocalModelSpec] = []

  init(installer: (any ModelInstalling)?) {
    self.installer = installer
    let found = installer?.catalog().models.filter { $0.role == .action } ?? []
    models = found.filter(\.isDefault) + found.filter { !$0.isDefault }
    isAvailable = !found.isEmpty
  }

  isolated deinit { for task in running.values { task.cancel() } }

  func state(of model: LocalModelSpec) -> State { states[model.id] ?? .unknown }

  /// The model a setting refers to. Nil means the recommended one. One that's here goes before one that would have to be loaded first,
  /// because that's the one that answers.
  func model(id: String?) -> LocalModelSpec? {
    current(chosen: id) ?? models.first { $0.id == id } ?? models.first
  }

  func isInstalled(_ id: String?) -> Bool { current(chosen: id) != nil }

  /// The one that works when there's more than one: what the user chose, as long as it's here.
  func current(chosen id: String?) -> LocalModelSpec? {
    let here = models.filter { state(of: $0) == .installed }
    return here.first { $0.id == id } ?? here.first
  }

  /// The recommended one, when it isn't here yet and most of it is: then it's a matter of seconds.
  func better(than model: LocalModelSpec) -> LocalModelSpec? {
    guard let best = models.first(where: \.isDefault), best.id != model.id,
      state(of: best) == .notInstalled, missingBytes(for: [best]) < best.downloadBytes / 10
    else { return nil }
    return best
  }

  /// What has to be loaded for all of these together. A file that two of them share counts once, one that's here already not at all.
  func missingBytes(for several: [LocalModelSpec]) -> Int64 {
    var known = Set(
      models.filter { state(of: $0) == .installed }.flatMap(\.files).map(\.sha256))
    return several.flatMap(\.files).reduce(0) { sum, file in
      known.insert(file.sha256).inserted ? sum + file.bytes : sum
    }
  }

  /// Total progress of whatever is downloading now, for a small display elsewhere.
  var activeProgress: DownloadProgress? {
    for model in models {
      if case .downloading(let progress) = state(of: model) { return progress }
    }
    return nil
  }

  func refresh() async {
    for model in models where running[model.id] == nil && !isWaiting(model) { await refresh(model) }
  }

  private func isWaiting(_ model: LocalModelSpec) -> Bool { queue.contains { $0.id == model.id } }

  /// One after the other: what two of them share is there by the time the second one needs it.
  func download(_ several: [LocalModelSpec]) {
    for model in several where running[model.id] == nil && !isWaiting(model) {
      guard state(of: model) != .installed, state(of: model) != .removing else { continue }
      queue.append(model)
      states[model.id] = .waiting
    }
    startNext()
  }

  private func startNext() {
    guard running.isEmpty, !queue.isEmpty else { return }
    download(queue.removeFirst())
  }

  func download(_ model: LocalModelSpec) {
    guard let installer, running[model.id] == nil, state(of: model) != .installed,
      state(of: model) != .removing
    else { return }
    var received: Int64 = 0
    if case .paused(let bytes) = state(of: model) { received = bytes }
    problems[model.id] = nil
    states[model.id] = .downloading(
      DownloadProgress(
        phase: .downloading, receivedBytes: received, totalBytes: model.downloadBytes))
    running[model.id] = Task { [weak self] in
      var failure: (any Error)?
      do {
        for try await progress in installer.install(model) {
          guard !Task.isCancelled else { break }
          self?.states[model.id] = .downloading(progress)
        }
      } catch {
        failure = error
      }
      // The task may have been paused meanwhile: what's on disk decides, not how the stream ended.
      guard let self else { return }
      self.running[model.id] = nil
      await self.refresh(model)
      if let failure, !(failure is CancellationError), failure as? ModelDownloadError != .cancelled
      {
        self.problems[model.id] = Self.explain(failure)
      }
      self.startNext()
    }
  }

  /// Stops and keeps what's there.
  func pause(_ model: LocalModelSpec) {
    running[model.id]?.cancel()
    guard isWaiting(model) else { return }
    queue.removeAll { $0.id == model.id }
    Task { await refresh(model) }
  }

  func remove(_ model: LocalModelSpec) async {
    guard let installer, running[model.id] == nil, state(of: model) != .removing else { return }
    problems[model.id] = nil
    states[model.id] = .removing
    do { try await installer.remove(model) } catch {
      problems[model.id] = SetupProblem(message: "\(model.displayName) couldn’t be deleted.")
    }
    await refresh(model)
  }

  private func refresh(_ model: LocalModelSpec) async {
    guard let installer else { return }
    let found = await installer.state(of: model)
    guard running[model.id] == nil else { return }
    states[model.id] =
      switch found {
      case .notInstalled: .notInstalled
      case .partial(let bytes): .paused(receivedBytes: bytes)
      case .installed: .installed
      }
  }

  static func explain(_ error: any Error) -> SetupProblem {
    switch error as? ModelDownloadError {
    case .notEnoughDiskSpace(let needed, let available):
      SetupProblem(
        message: "There isn’t enough space. The model needs \(ByteText.size(needed)) and "
          + "\(ByteText.size(available)) are free.", canRetry: true)
    case .checksumMismatch:
      SetupProblem(
        message: "The download arrived damaged, so it wasn’t used. Try again.", canRetry: true)
    case .network:
      SetupProblem(
        message: "The connection broke off. What’s already here is kept. Try again to go on.",
        canRetry: true)
    case .cancelled, nil:
      SetupProblem(message: "The download stopped. Try again to go on.", canRetry: true)
    }
  }
}

/// Sizes and times in the user's own format.
enum ByteText {
  static func size(_ bytes: Int64) -> String {
    // The unit stays with its number at the end of a line.
    bytes.formatted(.byteCount(style: .file)).replacing(" ", with: "\u{A0}")
  }

  static func progress(_ progress: DownloadProgress) -> String {
    switch progress.phase {
    case .verifying: return "Checking the files…"
    case .finished: return "Done"
    case .downloading:
      var text = "\(size(progress.receivedBytes)) of \(size(progress.totalBytes))"
      let left = Double(progress.totalBytes - progress.receivedBytes)
      if progress.bytesPerSecond > 0, left > 0 {
        let seconds = Duration.seconds((left / progress.bytesPerSecond).rounded(.up))
        text +=
          " · "
          + seconds.formatted(
            .units(allowed: [.hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 1))
          + " left"
      }
      return text
    }
  }
}
