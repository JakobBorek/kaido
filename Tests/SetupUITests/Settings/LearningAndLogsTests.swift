import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import SetupUI

@MainActor
@Suite struct LearningTests {
  private let store = InMemorySettingsStore()
  private let trainer = MockLearningTrainer()

  private func adapter(_ rate: Double, _ base: Double, episodes: Int = 42) -> AdapterInfo {
    AdapterInfo(
      id: "a", baseModel: "m", trainedAt: Date(), episodeCount: episodes, successRate: rate,
      baselineSuccessRate: base, medianStepMilliseconds: 1)
  }

  private func model(_ recorder: (any EpisodeRecording)? = MockEpisodeRecorder(isEnabled: true))
    -> LearningModel
  {
    LearningModel(settings: SettingsMirror(store), recorder: recorder, trainer: trainer)
  }

  @Test func isOffUntilTheUserTurnsItOn() {
    let model = model()
    #expect(!model.isOn)
    var expected = store.current
    model.setOn(true)
    expected.isLearningEnabled = true
    #expect(store.current == expected)
    model.setOn(false)
    #expect(!store.current.isLearningEnabled)
  }

  @Test func deletesRecordings() async {
    let recorder = MockEpisodeRecorder(isEnabled: true)
    for task in ["one", "two", "three"] {
      _ = await recorder.begin(task: task, app: nil, source: .agent)
    }
    let model = model(recorder)
    await model.refresh()
    #expect(model.episodes.count == 3)
    await model.delete([model.episodes[0].id])
    #expect(model.episodes.count == 2)
    await model.delete(model.episodes.map(\.id))
    #expect(model.episodes.isEmpty)
  }

  @Test func followsTraining() async {
    let model = model()
    let following = Task { await model.follow() }
    #expect(
      await eventually {
        trainer.set { $0.activity = .training(progress: 0.4) }
        return model.isTraining
      })
    #expect(model.activityText.contains(0.4.formatted(.percent)))
    following.cancel()
  }

  @Test func statesTheResultHonestly() async {
    let model = model()
    #expect(model.resultText == nil)
    trainer.set { $0.active = self.adapter(0.81, 0.69) }
    await model.refresh()
    #expect(model.resultText == "Learned from 42 recordings, success +12 %")
    trainer.set { $0.active = self.adapter(0.60, 0.65, episodes: 1) }
    await model.refresh()
    #expect(model.resultText == "Learned from 1 recording, success −5 %")
  }

  @Test func goesBackToTheVersionBefore() async {
    trainer.set {
      $0.active = self.adapter(0.8, 0.7)
      $0.previous = nil
    }
    let model = model()
    await model.refresh()
    await model.rollBack()
    #expect(model.status.active == nil)
    #expect(model.problem == nil)
  }

  @Test func saysSoWhenItIsNotInTheApp() {
    let model = LearningModel(settings: SettingsMirror(store), recorder: nil, trainer: nil)
    #expect(!model.isAvailable)
    #expect(!model.canTrain)
  }
}

@MainActor
@Suite struct LogsTests {
  @Test func deletesWingsuitsLogsAndNothingElse() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "logs-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let keep = folder.appending(path: "notes.txt")
    let outside = FileManager.default.temporaryDirectory.appending(path: "out-\(UUID().uuidString)")
    try Data("important".utf8).write(to: outside)
    defer { try? FileManager.default.removeItem(at: outside) }
    for name in ["actions-2027-01-04.jsonl", "frame-2027-01-04-X.jpeg", "notes.txt"] {
      try Data(count: 100).write(to: folder.appending(path: name))
    }
    try FileManager.default.createSymbolicLink(
      at: folder.appending(path: "actions-link.jsonl"), withDestinationURL: outside)

    let model = LogsModel(log: MockActionLog(), folder: folder)
    await model.refresh()
    #expect(model.contents == .init(files: 2, bytes: 200))
    await model.deleteAll()
    #expect(model.contents == .init(files: 0, bytes: 0))
    #expect(model.problem == nil)
    #expect(FileManager.default.fileExists(atPath: keep.path))
    #expect(FileManager.default.fileExists(atPath: outside.path))
  }

  @Test func anEmptyOrMissingFolderIsEmpty() async {
    let model = LogsModel(
      log: MockActionLog(), folder: URL(filePath: "/tmp/nowhere-\(UUID().uuidString)"))
    await model.refresh()
    #expect(model.contents == .init(files: 0, bytes: 0))
  }
}

@MainActor
@Suite struct SpeechTests {
  private final class Engine: SpeechEngine {
    let info = SpeechEngineInfo(kind: .parakeet, displayName: "P", downloadMegabytes: 460)
    let installed = Locked(false)
    let unloads = Locked(0)
    let fails = Locked(false)
    var isInstalled: Bool { get async { installed.value } }
    func prepare(progress: @escaping @Sendable (Double) -> Void) async throws {
      progress(0.5)
      if fails.value { throw VoiceError.modelNotInstalled }
      installed.value = true
    }
    func transcribe(_ audio: AsyncStream<AudioChunk>)
      -> AsyncThrowingStream<SpeechEvent, any Error>
    { AsyncThrowingStream { $0.finish() } }
    func unload() async { unloads.update { $0 += 1 } }
  }

  @Test func downloadsAnEngineAndFreesItWhenItIsNotInUse() async {
    let store = InMemorySettingsStore()
    let engine = Engine()
    let model = SpeechModel(settings: SettingsMirror(store), engines: [engine])
    await model.refresh()
    #expect(model.state(of: .parakeet) == .needsDownload)
    engine.fails.value = true
    await model.download(.parakeet)
    #expect(model.state(of: .parakeet) == .needsDownload)
    #expect(model.problem != nil)
    engine.fails.value = false
    await model.download(.parakeet)
    #expect(model.state(of: .parakeet) == .installed)
    #expect(engine.unloads.value == 0, "It's the one in use")

    store.update { $0.speechEngine = .system }
    let other = Engine()
    let unused = SpeechModel(settings: SettingsMirror(store), engines: [other])
    await unused.refresh()
    await unused.download(.parakeet)
    #expect(other.unloads.value == 1)
  }
}
