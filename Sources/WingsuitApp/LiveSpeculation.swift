import SpeculationA
import Synchronization
import WingsuitCore

/// Speculation with the apps that are installed right now. The list isn't there yet when the app starts,
/// and it changes when something is installed, so each new sentence looks whether it's still right.
final class LiveSpeculation: SpeculativeStarting {
  private struct State {
    var speculator: GrammarSpeculator?
    var apps: [AppCandidate] = []
    var utterance = -1
    var isBuilding = false
  }

  private let catalog: any AppCataloging
  private let state = Mutex(State())

  init(catalog: any AppCataloging) {
    self.catalog = catalog
    refresh()
  }

  func consider(
    _ update: TranscriptUpdate, context: SpeculationContext
  ) -> SpeculationDecision {
    let (speculator, isNew) = state.withLock { state in
      let isNew = state.utterance != update.utterance
      state.utterance = update.utterance
      return (state.speculator, isNew)
    }
    if isNew { refresh() }
    guard let speculator else { return update.isFinal ? .finish(remainder: update.text) : .wait }
    return speculator.consider(update, context: context)
  }

  func reset() {}

  /// Off the way of whoever is talking.
  private func refresh() {
    guard
      state.withLock({ state in
        defer { state.isBuilding = true }
        return !state.isBuilding
      })
    else { return }
    Task.detached(priority: .utility) { [weak self, catalog] in
      var apps = catalog.installedApps()
      // Right after the start the catalog is still reading.
      for _ in 0..<20 where apps.isEmpty {
        try? await Task.sleep(for: .milliseconds(500))
        apps = catalog.installedApps()
      }
      guard let self else { return }
      let isSame = state.withLock { $0.speculator != nil && $0.apps == apps }
      let new = isSame ? nil : GrammarSpeculator(apps: apps)
      state.withLock { state in
        state.isBuilding = false
        guard let new else { return }
        (state.speculator, state.apps) = (new, apps)
      }
    }
  }
}
