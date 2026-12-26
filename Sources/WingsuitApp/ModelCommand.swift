import Foundation
import LocalProvider
import WingsuitCore

/// `Kaido --install-model ID`: downloads and checks a model the way Settings does, and says how far it is. Without an ID it lists what there is.
enum ModelCommand {
  static let flag = "--install-model"

  static func run(_ id: String?) -> Never {
    setlinebuf(stdout)
    Task {
      guard let installer = LocalModels(settings: UserDefaultsSettingsStore())?.installer else {
        print("This build came without models.")
        exit(1)
      }
      let models = installer.catalog().models
      guard let id, let model = models.first(where: { $0.id == id }) else {
        for model in models {
          print("\(model.id)  \(model.displayName)  \(await installer.state(of: model))")
        }
        exit(id == nil ? 0 : 1)
      }
      do {
        var shown = -10
        for try await progress in installer.install(model) {
          let percent = Int(progress.fraction * 100)
          guard percent >= shown + 10 else { continue }
          shown = percent
          print("\(percent) %  \(progress.phase)")
        }
        print("\(model.displayName): \(await installer.state(of: model))")
        exit(0)
      } catch {
        print("failed: \(error)")
        exit(1)
      }
    }
    RunLoop.main.run()
    exit(0)
  }
}
