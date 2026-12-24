import Observation
import WingsuitCore

/// Which speech engines are ready, and fetching the one that isn't.
@MainActor
@Observable
final class SpeechModel {
  enum State: Equatable {
    case unknown, needsDownload, installed
    case downloading(Double)
  }

  let engines: [SpeechEngineInfo]
  private(set) var states: [SpeechEngineKind: State] = [:]
  private(set) var problem: String?

  @ObservationIgnored private let sources: [any SpeechEngine]
  @ObservationIgnored private let settings: SettingsMirror

  init(settings: SettingsMirror, engines sources: [any SpeechEngine]) {
    self.settings = settings
    self.sources = sources
    engines = sources.map(\.info)
  }

  func state(of kind: SpeechEngineKind) -> State { states[kind] ?? .unknown }

  func refresh() async {
    for source in sources {
      if case .downloading = state(of: source.info.kind) { continue }
      let isInstalled = await source.isInstalled
      if case .downloading = state(of: source.info.kind) { continue }
      states[source.info.kind] = isInstalled ? .installed : .needsDownload
    }
  }

  func download(_ kind: SpeechEngineKind) async {
    guard let source = sources.first(where: { $0.info.kind == kind }),
      state(of: kind) == .needsDownload
    else { return }
    problem = nil
    states[kind] = .downloading(0)
    do {
      try await source.prepare { [weak self] progress in
        Task { @MainActor in
          guard let self, case .downloading(let shown) = self.state(of: kind) else { return }
          self.states[kind] = .downloading(max(shown, min(1, progress)))
        }
      }
      states[kind] = .installed
      // Preparing also loads the model. One that isn't in use shouldn't hold on to the memory.
      if settings.values.speechEngine != kind { await source.unload() }
    } catch {
      states[kind] = .needsDownload
      problem = "The download didn’t finish. Check your internet connection and try again."
    }
  }
}
