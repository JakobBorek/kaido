import WingsuitCore

/// Setup and Settings together, sharing one download, so a model started in one window goes on in
/// the other. This is all the app needs:
///
///     let windows = SetupWindows(
///       services: services, tryIt: { FirstTask.run(agent: agent, events: events) },
///       finished: { coordinator.openBar() })
///     windows.onboarding.show()
///     windows.settings.show(.privacy)
@MainActor
public final class SetupWindows {
  public let onboarding: OnboardingController
  public let settings: SettingsController

  public init(
    services: SetupServices, tryIt: @escaping @MainActor () -> AsyncStream<TryItEvent>,
    finished: @escaping () -> Void = {}
  ) {
    let downloads = ModelDownloads(installer: services.models)
    let onboarding = OnboardingController(
      services: services, downloads: downloads, tryIt: tryIt, finished: finished)
    self.onboarding = onboarding
    settings = SettingsController(services: services, downloads: downloads) { [weak onboarding] in
      onboarding?.show()
    }
  }
}
