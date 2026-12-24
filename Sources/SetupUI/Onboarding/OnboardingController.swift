import AppKit
import SwiftUI
import WingsuitCore

/// The window of the first launch.
///
///     let onboarding = OnboardingController(
///       services: services, tryIt: { FirstTask.run(agent: agent, events: events) },
///       finished: { coordinator.openBar() })
///     onboarding.show()
///
/// It continues where it was interrupted, such as by the restart that Screen Recording needs.
@MainActor
public final class OnboardingController {
  let model: OnboardingModel
  private var window: SetupWindow?
  private var following: Task<Void, Never>?
  private var resuming: Task<Void, Never>?
  private let helper = PermissionHelperPanel()

  /// `tryIt` runs "Open Calculator and add 2 and 2" and reports how it goes. `finished` is called when
  /// the user presses the last button, after the window has closed.
  public convenience init(
    services: SetupServices, tryIt: @escaping @MainActor () -> AsyncStream<TryItEvent>,
    finished: @escaping () -> Void = {}
  ) {
    self.init(services: services, downloads: nil, tryIt: tryIt, finished: finished)
  }

  init(
    services: SetupServices, downloads: ModelDownloads?,
    tryIt: @escaping @MainActor () -> AsyncStream<TryItEvent>, finished: @escaping () -> Void
  ) {
    let end = Ending()
    model = OnboardingModel(services: services, downloads: downloads, tryIt: tryIt) {
      end.action?()
    }
    end.action = { [weak self] in
      self?.close()
      finished()
    }
    model.helpingChanged = { [weak self] kind in self?.help(with: kind) }
  }

  /// The model needs its ending before `self` exists.
  @MainActor private final class Ending { var action: (() -> Void)? }

  isolated deinit {
    following?.cancel()
    resuming?.cancel()
  }

  public var isVisible: Bool { window?.isVisible ?? false }

  /// Opens the window at the step that comes next, or brings it to the front as it is.
  public func show() {
    if let window, window.isVisible {
      window.showInFront()
      return
    }
    guard resuming == nil else { return }
    resuming = Task { [weak self] in
      guard let self else { return }
      await self.model.resume()
      self.resuming = nil
      guard !Task.isCancelled else { return }
      self.open()
    }
  }

  public func close() { window?.close() }

  /// Shows or hides the small panel beside System Settings. When the switch is on, the window comes
  /// back by itself.
  private func help(with kind: PermissionKind?) {
    if let kind {
      helper.show(kind, near: window) { [weak self] in self?.model.stopHelping() }
      return
    }
    let done = helper.kind.map { model.permissions.status(of: $0) }
    helper.hide()
    if done == .granted || done == .needsRelaunch, let window, window.isVisible {
      window.showInFront()
    }
  }

  private func open() {
    let window = makeWindow()
    self.window = window
    window.showInFront(centered: true)
    following = Task { [model] in await model.followPermissions() }
  }

  func makeWindow(pose: ViewPose? = nil) -> SetupWindow {
    let host = NSHostingController(rootView: OnboardingView(model: model).posing(pose))
    host.sizingOptions = []
    let window = SetupWindow(
      contentRect: NSRect(origin: .zero, size: DesignTokens.Size.onboardingWindow),
      styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
      backing: .buffered, defer: false)
    window.title = "Set Up \(AppIdentity.name)"
    window.titleVisibility = .hidden
    window.titlebarAppearsTransparent = true
    // An empty toolbar moves the three window buttons into the rail.
    window.toolbar = NSToolbar()
    window.toolbarStyle = .unified
    window.isMovableByWindowBackground = true
    window.contentViewController = host
    window.setContentSize(DesignTokens.Size.onboardingWindow)
    window.isReleasedWhenClosed = false
    window.collectionBehavior = [.moveToActiveSpace]
    window.onClose = { [weak self] in
      self?.window = nil
      self?.following?.cancel()
      self?.following = nil
      self?.model.windowClosed()
    }
    return window
  }
}
