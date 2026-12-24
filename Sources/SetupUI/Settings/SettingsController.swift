import AppKit
import SwiftUI
import WingsuitCore

/// The Settings window.
///
///     let settings = SettingsController(services: services)
///     settings.show()
@MainActor
public final class SettingsController {
  let model: SettingsModel
  private var window: SetupWindow?
  private var lastFrame: NSRect?

  /// `runSetup` opens onboarding again. Without it that button isn't offered.
  public convenience init(services: SetupServices, runSetup: (() -> Void)? = nil) {
    self.init(services: services, downloads: nil, runSetup: runSetup)
  }

  init(services: SetupServices, downloads: ModelDownloads?, runSetup: (() -> Void)?) {
    model = SettingsModel(services: services, downloads: downloads, runSetup: runSetup)
  }

  public var isVisible: Bool { window?.isVisible ?? false }
  public var updates: UpdatesModel { model.updates }

  /// Opens the window, or brings it to the front. `pane` jumps to a section.
  public func show(_ pane: SettingsPane? = nil) {
    if let pane {
      model.search = ""
      model.pane = pane
    }
    let window = window ?? makeWindow()
    if self.window == nil {
      if let lastFrame { window.setFrame(lastFrame, display: false) }
      Task { await model.windowOpened() }
    }
    window.showInFront(centered: self.window == nil && lastFrame == nil)
    self.window = window
    // Otherwise the first text field takes the keyboard, and a stray key changes a setting.
    window.makeFirstResponder(nil)
  }

  public func close() { window?.close() }

  func makeWindow(pose: ViewPose? = nil) -> SetupWindow {
    let host = NSHostingController(rootView: SettingsView(model: model).posing(pose))
    host.sceneBridgingOptions = [.title, .toolbars]
    host.sizingOptions = [.minSize]
    let window = SetupWindow(
      contentRect: NSRect(origin: .zero, size: DesignTokens.Size.settingsWindow),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false)
    window.title = model.pane.title
    window.contentViewController = host
    window.setContentSize(DesignTokens.Size.settingsWindow)
    window.toolbarStyle = .unified
    window.isReleasedWhenClosed = false
    window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    window.onClose = { [weak self, weak window] in
      guard let self else { return }
      if let window, window === self.window { self.lastFrame = window.frame }
      self.window = nil
      self.model.windowClosed()
    }
    return window
  }
}
