import Observation
import WingsuitCore

/// Teaching the app the user's voice: a few sentences to read out, one after the other.
@MainActor
@Observable
final class VoiceLearningModel {
  enum Phase: Equatable {
    case idle
    case downloading(Double)
    case preparing
    /// The number of the sentence that's being read, from 0.
    case reading(Int)
  }

  /// Different sounds and lengths, and the way people talk to the app.
  static let sentences = [
    "Hey \(AppIdentity.name), open my calendar and show me what's planned for next week.",
    "Please write to Anna that I'm running about ten minutes late.",
    "Scroll down to the bottom of the page and click on send.",
    "What is the weather going to be like tomorrow afternoon?",
    "Find the document I worked on yesterday and read me the second paragraph.",
    "Turn the volume down a little and play something quiet.",
  ]

  private(set) var phase = Phase.idle
  private(set) var level: Float = 0
  private(set) var hint: String?
  private(set) var megabytes = 0

  @ObservationIgnored private let settings: SettingsMirror
  @ObservationIgnored private let teacher: (any VoiceLearning)?
  @ObservationIgnored private let quiet: @MainActor @Sendable () -> Void
  @ObservationIgnored private var work: Task<Void, Never>?

  init(
    settings: SettingsMirror, teacher: (any VoiceLearning)?,
    quiet: @escaping @MainActor @Sendable () -> Void
  ) {
    self.settings = settings
    self.teacher = teacher
    self.quiet = quiet
    megabytes = teacher?.downloadMegabytes ?? 0
  }

  var isAvailable: Bool { teacher != nil }
  var isLearned: Bool { settings.values.voiceProfile != nil }

  func start() {
    guard let teacher, phase == .idle else { return }
    hint = nil
    quiet()
    phase = .preparing
    work = Task { [weak self] in
      do {
        if await !teacher.isInstalled {
          self?.phase = .downloading(0)
          try await teacher.install { progress in
            Task { @MainActor in
              guard let self, case .downloading(let shown) = self.phase else { return }
              self.phase = .downloading(max(shown, progress))
            }
          }
          self?.phase = .preparing
        }
        for try await step in teacher.learn(sentences: Self.sentences.count) {
          guard let self, !Task.isCancelled else { return }
          self.take(step)
        }
      } catch {
        guard let self, !Task.isCancelled else { return }
        self.hint =
          error as? VoiceError == .microphoneDenied
          ? "Allow the microphone below first." : "That didn’t work. Please try again."
      }
      guard !Task.isCancelled else { return }
      self?.phase = .idle
      self?.level = 0
    }
  }

  private func take(_ step: VoiceLearningStep) {
    switch step {
    case .listening: phase = .reading(0)
    case .level(let level): self.level = level
    case .heard(let count):
      hint = nil
      phase = .reading(min(count, Self.sentences.count - 1))
    case .again(let why): hint = why
    case .learned(let profile):
      settings.set(\.voiceProfile, to: profile)
      settings.set(\.hearsOnlyOwnVoice, to: true)
      hint = "Done. \(AppIdentity.name) knows your voice now."
    }
  }

  func cancel() {
    work?.cancel()
    work = nil
    phase = .idle
    level = 0
  }

  func forget() {
    settings.set(\.voiceProfile, to: nil)
    hint = nil
  }
}
