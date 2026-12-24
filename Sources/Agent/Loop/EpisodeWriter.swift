import Synchronization
import WingsuitCore

/// Records a task's steps for on-device learning, without the task ever waiting for it (§5b.1).
final class EpisodeWriter: Sendable {
  private enum Episode {
    case unknown
    case off
    case open(EpisodeID)
  }

  private let recorder: any EpisodeRecording
  private let encoder: any FrameEncoding
  private let work = SerialWork()
  private let episode = Mutex(Episode.unknown)

  init(recorder: any EpisodeRecording, encoder: any FrameEncoding) {
    self.recorder = recorder
    self.encoder = encoder
  }

  /// Whether it's worth keeping pictures. True until the recorder has said no.
  var isWanted: Bool {
    episode.withLock { if case .off = $0 { false } else { true } }
  }

  func begin(task: String, app: AppInfo?) {
    work.add { [self] in
      let id = await recorder.begin(task: task, app: app, source: .agent)
      episode.withLock { $0 = id.map { .open($0) } ?? .off }
    }
  }

  func record(
    before: Frame?, after: Frame?, keyframes: [Frame], elements: String, action: AgentAction,
    outcome: EpisodeOutcome
  ) {
    guard isWanted else { return }
    work.add { [self] in
      guard case .open(let id) = episode.withLock({ $0 }) else { return }
      func picture(_ frame: Frame?, _ options: ImageEncodeOptions) -> EncodedImage? {
        frame.flatMap { try? encoder.encode($0, options: options) }
      }
      await recorder.record(
        EpisodeStep(
          before: picture(before, .screenshot), after: picture(after, .screenshot),
          keyframes: keyframes.compactMap { picture($0, .keyframe) }, elements: elements,
          action: action, outcome: outcome), in: id)
    }
  }

  func finish(_ outcome: EpisodeOutcome) {
    work.add { [self] in
      guard case .open(let id) = episode.withLock({ $0 }) else { return }
      episode.withLock { $0 = .off }
      await recorder.finish(id, outcome: outcome)
    }
  }

  func flush() async { await work.flush() }
}
