import Testing
import WingsuitCore
import WingsuitMocks

@testable import SetupUI

@MainActor
@Suite struct VoiceLearningTests {
  private func model(
    _ steps: [VoiceLearningStep], quiet: @escaping @MainActor @Sendable () -> Void = {}
  ) -> (VoiceLearningModel, SettingsMirror) {
    let settings = SettingsMirror(InMemorySettingsStore())
    return (
      VoiceLearningModel(settings: settings, teacher: SampleTeacher(steps: steps), quiet: quiet),
      settings
    )
  }
  @Test func readingTheSentencesTeachesTheVoice() async {
    let isQuiet = Locked(false)
    let (model, settings) = model(
      [.listening, .again("Too short"), .heard(1), .heard(6), .learned([0.6, 0.8])],
      quiet: { isQuiet.value = true })
    #expect(!model.isLearned)
    model.start()
    #expect(isQuiet.value, "the sentences must not become requests")
    #expect(await eventually { model.isLearned && model.phase == .idle })
    #expect(settings.values.voiceProfile == [0.6, 0.8] && settings.values.hearsOnlyOwnVoice)
    model.forget()
    #expect(!model.isLearned)
  }

  @Test func leavingInTheMiddleKeepsNothing() async {
    let (model, settings) = model([.listening, .heard(1), .heard(2)])
    model.start()
    #expect(await eventually { model.phase == .reading(2) })
    model.cancel()
    #expect(model.phase == .idle && settings.values.voiceProfile == nil)
  }
}
