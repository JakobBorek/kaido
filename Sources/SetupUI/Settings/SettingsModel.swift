import Observation
import WingsuitCore

enum ModelsRoute: Hashable {
  case source(AISource)
  case adding
}

/// Everything behind the Settings window. Each pane reads its own part.
@MainActor
@Observable
final class SettingsModel {
  var pane = SettingsPane.models { didSet { if pane != oldValue { openSource = nil } } }
  /// Which page of AI Models is open. Nil is the list.
  var openSource: ModelsRoute?
  var search = ""
  var isEditingInstructions = false

  @ObservationIgnored let services: SetupServices
  @ObservationIgnored let runSetup: (() -> Void)?
  let settings: SettingsMirror
  let key: KeyEntryModel
  let downloads: ModelDownloads
  let endpoint: EndpointModel
  let plan: PlanModel
  let shortcut: ShortcutModel
  let speech: SpeechModel
  let voice: VoiceLearningModel
  let updates: UpdatesModel
  let style: StyleModel
  let developer: DeveloperModel
  let usage: UsageModel
  let learning: LearningModel
  let logs: LogsModel
  let permissions: PermissionsModel
  let phone: PhoneModel

  /// `downloads` can be shared with onboarding, so a download goes on in either window.
  init(services: SetupServices, downloads: ModelDownloads? = nil, runSetup: (() -> Void)? = nil) {
    self.services = services
    self.runSetup = runSetup
    let settings = SettingsMirror(services.settings)
    self.settings = settings
    key = KeyEntryModel(secrets: services.secrets, checker: services.credentials)
    self.downloads = downloads ?? ModelDownloads(installer: services.models)
    endpoint = EndpointModel(
      settings: settings, secrets: services.secrets, tester: services.endpoints)
    plan = PlanModel(account: services.plan, settings: settings, open: services.open)
    shortcut = ShortcutModel(settings: settings, hotkeys: services.hotkeys)
    speech = SpeechModel(settings: settings, engines: services.speechEngines)
    updates = UpdatesModel(settings: settings, updater: services.updater)
    style = StyleModel(
      settings: settings, learner: services.styleLearner,
      // Without the check nothing gets in, so nobody can forget to connect it.
      isSecret: services.isSecret ?? { _ in true })
    developer = DeveloperModel(events: services.events)
    phone = PhoneModel(settings: settings, secrets: services.secrets, line: services.phone)
    voice = VoiceLearningModel(
      settings: settings, teacher: services.voiceLearning, quiet: services.quiet)
    usage = UsageModel(settings: settings, usage: services.usage, history: services.weeklySpend)
    learning = LearningModel(
      settings: settings, recorder: services.recorder, trainer: services.learning)
    logs = LogsModel(log: services.log, folder: services.logsFolder)
    permissions = PermissionsModel(services.permissions)
  }

  var visiblePanes: [SettingsPane] {
    SettingsPane.allCases.filter {
      (search.isEmpty || $0.matches(search))
        && ($0 != .developer || settings.values.isDeveloperMode)
    }
  }

  /// Onboarding or macOS may have changed these since the last time.
  func windowOpened() async {
    permissions.refresh()
    await key.load()
    await downloads.refresh()
  }

  /// Leaves nothing half-done behind: no typed key, no recording shortcut.
  func windowClosed() {
    voice.cancel()
    plan.cancel()
    key.cancel()
    endpoint.keyDraft = ""
    openSource = nil
    shortcut.cancelRecording()
    usage.resetBudgetText()
  }
}
