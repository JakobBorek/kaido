import WingsuitCore

// Quiet stand-ins for the modules that aren't built yet. Each one goes when its module arrives.
// None pretends to work: they do nothing.

final class NoTraining: LearningTraining {
  private let feed = Broadcaster<LearningStatus>()
  func status() async -> LearningStatus { LearningStatus() }
  func changes() -> AsyncStream<LearningStatus> { feed.subscribe() }
  func train(now: Bool) async {}
  func pause() async {}
  func rollBack() async throws {}
}
