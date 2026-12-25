import Observation
import SwiftUI
import WingsuitCore

/// The settings as views see them: always current, and every change goes straight to the store.
@MainActor
@Observable
final class SettingsMirror {
  private(set) var values: WingsuitSettings
  @ObservationIgnored let store: any SettingsStoring
  @ObservationIgnored private var listener: Task<Void, Never>?

  init(_ store: any SettingsStoring) {
    self.store = store
    values = store.current
    // Subscribed before the first read below, so no change falls in between.
    let changes = store.changes()
    values = store.current
    listener = Task { [weak self] in
      for await _ in changes { self?.refresh() }
    }
  }

  isolated deinit { listener?.cancel() }

  /// Reads the store rather than the change itself: a change can arrive after a newer one was made.
  private func refresh() {
    let current = store.current
    if values != current { values = current }
  }

  func set<Value: Sendable>(
    _ field: WritableKeyPath<WingsuitSettings, Value> & Sendable, to value: Value
  ) {
    store.update { $0[keyPath: field] = value }
    refresh()
  }

  func change(_ change: @Sendable (inout WingsuitSettings) -> Void) {
    store.update(change)
    refresh()
  }

  func binding<Value: Sendable>(
    _ field: WritableKeyPath<WingsuitSettings, Value> & Sendable
  ) -> Binding<Value> {
    Binding(get: { self.values[keyPath: field] }, set: { self.set(field, to: $0) })
  }
}
