import Foundation
import Observation
import WingsuitCore

/// The published versions, and changing to another one.
@MainActor
@Observable
public final class UpdatesModel {
  enum Phase: Equatable {
    case idle, checking
    /// The build that's being loaded, and how far it is.
    case installing(Int, Double)
  }

  private(set) var phase = Phase.idle
  private(set) var releases: [Release] = []
  private(set) var checkedAt: Date?
  private(set) var problem: String?

  @ObservationIgnored private let settings: SettingsMirror
  @ObservationIgnored private let updater: (any Updating)?

  init(settings: SettingsMirror, updater: (any Updating)?) {
    self.settings = settings
    self.updater = updater
  }

  var isAvailable: Bool { updater != nil }
  var current: Int { updater?.current ?? 0 }
  var currentVersion: String? {
    releases.first { $0.build == current }?.version
      ?? Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
  }
  /// The newest version, when it's newer than this one.
  public var update: Release? { releases.first { $0.build > current } }
  /// The same, unless the user has gone back from it on purpose. They know about it.
  public var news: Release? {
    update.flatMap { $0.build > settings.values.declinedBuild ? $0 : nil }
  }

  public func check() async {
    guard let updater, phase == .idle else { return }
    phase = .checking
    problem = nil
    do {
      releases = try await updater.releases()
      checkedAt = Date()
    } catch { problem = (error as? UpdateError ?? .failed).words }
    phase = .idle
  }

  /// Changes to this version, whether it's newer or older. The app restarts.
  func install(_ release: Release) async {
    guard let updater, phase == .idle, release.build != current else { return }
    phase = .installing(release.build, 0)
    problem = nil
    let before = settings.values.declinedBuild
    // Whoever goes back shouldn't be asked every day to come forward again.
    settings.set(
      \.declinedBuild, to: release.build < current ? releases.first?.build ?? current : 0)
    do {
      try await updater.install(release) { progress in
        Task { @MainActor [weak self] in
          guard let self, case .installing(release.build, let shown) = self.phase else { return }
          self.phase = .installing(release.build, max(shown, progress))
        }
      }
    } catch {
      settings.set(\.declinedBuild, to: before)
      problem = (error as? UpdateError ?? .failed).words
      phase = .idle
    }
  }
}
