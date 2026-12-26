import Foundation
import WingsuitCore

/// Everything Local mode needs, once per app: the list of models, the downloads, and one runtime, so
/// there's never more than one model in memory.
public actor LocalModels {
  public nonisolated let installer: ModelInstaller
  private let settings: any SettingsStoring
  private let runtime: any LocalRuntime
  private var idle: Task<Void, Never>?
  /// After this long without a task the memory goes back to the Mac.
  static let patience = Duration.seconds(600)

  /// Where a server answers and the password for it, once the model is loaded.
  public typealias Place = @Sendable () async throws -> (base: URL, key: String?)
  /// Makes the provider for models that call the app's own tools.
  public typealias ByTools = @Sendable (LocalModelSpec, @escaping Place) -> any ModelProvider

  /// Nil when the app came without the model list or the runtime, as in tests.
  public init?(
    settings: any SettingsStoring, bundle: Bundle = .main
  ) {
    guard let lock = ModelInstaller.bundledLock(in: bundle),
      let binary = LlamaServerRuntime.bundled(in: bundle)
    else { return nil }
    self.init(
      settings: settings, installer: ModelInstaller(lock: lock),
      runtime: LlamaServerRuntime(binary: binary))
  }

  init(
    settings: any SettingsStoring, installer: ModelInstaller, runtime: any LocalRuntime
  ) {
    self.settings = settings
    self.installer = installer
    self.runtime = runtime
  }

  /// The chosen model, or any other that's installed.
  public func provider(byTools: ByTools) async throws -> any ModelProvider {
    let lock = installer.catalog()
    let chosen = lock.model(id: settings.current.localModel) ?? lock.model(id: nil)
    let models = [chosen].compactMap(\.self) + lock.models.filter { $0.role == .action }
    for model in models {
      if case .installed(let folder) = await installer.state(of: model) {
        guard model.actionFormat == .tools || model.actionFormat == .lines else {
          return LocalModelProvider(runtime: runtime, model: model, folder: folder)
        }
        return byTools(model) { [weak self] in
          guard let self else { throw CancellationError() }
          return try await self.place(model, folder)
        }
      }
    }
    throw ProviderError.localModelNotReady("No local model is installed.")
  }

  /// Loads the model if it isn't there yet.
  private func place(_ model: LocalModelSpec, _ folder: URL) async throws -> (
    base: URL, key: String?
  ) {
    // A newer one that has come meanwhile is loaded with the next task.
    try await runtime.load(model, at: folder, adapters: installer.addOns(of: model))
    idle?.cancel()
    idle = Task { [weak self] in
      guard (try? await Task.sleep(for: Self.patience)) != nil else { return }
      await self?.unload()
    }
    guard let place = try await (runtime as? any Reachable)?.place() else {
      throw ProviderError.localModelNotReady("The local model isn't running.")
    }
    return place
  }

  /// Gives the memory back, for when another engine is chosen.
  public func unload() async {
    idle?.cancel()
    await runtime.unload()
  }
}

/// A runtime others can talk to directly.
protocol Reachable: Sendable {
  func place() async throws -> (base: URL, key: String?)
}
