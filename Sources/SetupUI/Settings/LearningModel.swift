import Foundation
import Observation
import WingsuitCore

@MainActor
@Observable
final class LearningModel {
  private(set) var status = LearningStatus()
  /// Newest first.
  private(set) var episodes: [EpisodeSummary] = []
  private(set) var problem: String?
  private(set) var isWorking = false

  @ObservationIgnored private let settings: SettingsMirror
  @ObservationIgnored private let recorder: (any EpisodeRecording)?
  @ObservationIgnored private let trainer: (any LearningTraining)?

  init(
    settings: SettingsMirror, recorder: (any EpisodeRecording)?, trainer: (any LearningTraining)?
  ) {
    self.settings = settings
    self.recorder = recorder
    self.trainer = trainer
  }

  var isAvailable: Bool { recorder != nil }
  var canTrain: Bool { trainer != nil }
  var isOn: Bool { settings.values.isLearningEnabled }

  func setOn(_ isOn: Bool) { settings.set(\.isLearningEnabled, to: isOn) }

  func refresh() async {
    if let trainer { status = await trainer.status() }
    if let recorder {
      episodes = await recorder.episodes().sorted { $0.startedAt > $1.startedAt }
    }
  }

  /// Follows the training while the pane is open.
  func follow() async {
    // Subscribed first, so nothing that happens during the refresh is missed.
    let changes = trainer?.changes()
    await refresh()
    guard let changes else { return }
    for await next in changes { status = next }
  }

  func trainNow() async { await trainer?.train(now: true) }
  func pause() async { await trainer?.pause() }

  func rollBack() async {
    await attempt("Going back didn’t work. The current version stays in use.") {
      try await trainer?.rollBack()
    }
  }

  func delete(_ ids: [EpisodeID]) async {
    await attempt("The recordings couldn’t be deleted.") { try await recorder?.delete(ids) }
  }

  var isTraining: Bool {
    switch status.activity {
    case .training, .evaluating: true
    default: false
    }
  }

  /// One plain sentence about what's going on.
  var activityText: String {
    switch status.activity {
    case .idle: "Not training"
    case .waiting(let reason): reason
    case .training(let progress):
      "Training, \(progress.formatted(.percent.precision(.fractionLength(0)))) done"
    case .evaluating: "Checking whether the new version is better"
    case .failed: "The last training didn’t finish"
    }
  }

  /// What training has achieved, or nil before the first time.
  var resultText: String? {
    guard let active = status.active else { return nil }
    let points = Int(((active.successRate - active.baselineSuccessRate) * 100).rounded())
    let count = active.episodeCount
    return "Learned from \(count) \(count == 1 ? "recording" : "recordings"), success "
      + "\(points >= 0 ? "+" : "−")\(abs(points)) %"
  }

  private func attempt(_ failure: String, _ work: () async throws -> Void) async {
    guard !isWorking else { return }
    isWorking = true
    problem = nil
    do { try await work() } catch { problem = failure }
    await refresh()
    isWorking = false
  }
}
