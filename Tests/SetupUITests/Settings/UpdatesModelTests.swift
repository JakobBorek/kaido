import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import SetupUI

@MainActor
@Suite struct UpdatesModelTests {
  @Test func aNewVersionIsOfferedAndGoingBackIsRespected() async {
    let settings = SettingsMirror(InMemorySettingsStore())
    let installed = Locked<[Int]>([])
    let updater = SampleUpdater(
      current: 12, installed: { build in installed.update { $0.append(build) } })
    let model = UpdatesModel(settings: settings, updater: updater)
    await model.check()
    #expect(model.update?.build == 14 && model.news?.build == 14)
    await model.install(model.releases.first { $0.build == 10 }!)
    #expect(installed.value == [10])
    #expect(settings.values.declinedBuild == 14)

    // The older one starts, knows about 14 and keeps quiet. The next one is news again.
    let older = UpdatesModel(settings: settings, updater: SampleUpdater(current: 10))
    await older.check()
    #expect(older.update?.build == 14 && older.news == nil)
    settings.set(\.declinedBuild, to: 13)
    #expect(older.news?.build == 14)
  }

  @Test func aFailureIsExplainedAndChangesNothing() async {
    let settings = SettingsMirror(InMemorySettingsStore())
    let model = UpdatesModel(
      settings: settings, updater: SampleUpdater(current: 12, error: .notGenuine))
    await model.check()
    await model.install(model.releases[2])
    #expect(model.problem == UpdateError.notGenuine.words && model.phase == .idle)
    #expect(settings.values.declinedBuild == 0)
  }
}
