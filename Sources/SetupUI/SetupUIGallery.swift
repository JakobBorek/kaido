import WingsuitCore

/// Every state of setup and Settings, for screenshots.
public enum SetupUIGallery {
  public static let scenes: [GalleryScene] =
    OnboardingGallery.scenes + SettingsGallery.scenes
    + ProjectsGallery.scenes
}
