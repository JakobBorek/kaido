import AppKit
import QuartzCore
import ShellUI
import WingsuitCore

/// Hosts the real command bar. Window factories stay at the composition root, so
/// AppCore doesn't need to know about SetupUI or the provider used for chat.
@MainActor
public final class MacWindows: AppWindows {
  public let state = ShellState()
  public private(set) var bar: BarPanelController?
  public private(set) var status: StatusItemController?
  public let dock = DockController()
  private let onboarding: () -> Void
  private let settings: () -> Void
  private let chat: (ChatTranscript) -> Void
  private let history: ([ChatTranscript]) -> Void
  /// Opens the list of versions.
  public var openUpdates: () -> Void = {}

  public init(
    onboarding: @escaping () -> Void, settings: @escaping () -> Void,
    chat: @escaping (ChatTranscript) -> Void,
    history: @escaping ([ChatTranscript]) -> Void = { _ in }
  ) {
    self.onboarding = onboarding
    self.settings = settings
    self.chat = chat
    self.history = history
  }

  public func install(actions: ShellActions) {
    bar = BarPanelController(state: state, actions: actions)
  }

  public func installMenus(for app: AppCoordinator) {
    status = StatusItemController(app: app)
    dock.configure(app: app)
  }

  /// Says in the menu that there's a newer version. Nil takes it away again.
  public func offerUpdate(_ version: String?) {
    status?.offerUpdate(version) { [weak self] in self?.openUpdates() }
  }

  public func showBar() {
    bar?.show()
    // Hand it to the window server now, not after whatever else this event sets off.
    CATransaction.flush()
    LaunchTrace.windowIsUp()
  }
  public func hideBar() { bar?.hide() }
  public func showOnboarding() { onboarding() }
  public func openSettings() { settings() }
  public func openChat(_ transcript: ChatTranscript) { chat(transcript) }
  public func openHistory(_ recent: [ChatTranscript]) { history(recent) }
  public func openLogFolder() { NSWorkspace.shared.open(AppPaths.logs) }
  public func showDockIcon(_ visible: Bool) { dock.setVisible(visible) }

  public var reviewPresenter: ReviewPresenter {
    ReviewPresenter(state: state) { [weak self] in self?.showBar() }
  }
}

@MainActor
public final class StatusItemController: NSObject {
  private weak var app: AppCoordinator?
  private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

  init(app: AppCoordinator) {
    self.app = app
    super.init()
    // The symbol stands in when the app runs outside its bundle, as in tests.
    let image =
      Bundle.main.image(forResource: "MenuBarIcon")
      ?? NSImage(systemSymbolName: "location.north.fill", accessibilityDescription: nil)
    image?.accessibilityDescription = AppIdentity.name
    image?.isTemplate = true
    item.button?.image = image
    let menu = NSMenu()
    menu.addItem(entry("Open \(AppIdentity.name)", #selector(open)))
    menu.addItem(entry("Stop \(AppIdentity.name)", #selector(stop)))
    menu.addItem(.separator())
    menu.addItem(entry("Settings…", #selector(settings), key: ","))
    menu.addItem(entry("Quit \(AppIdentity.name)", #selector(quit), key: "q"))
    item.menu = menu
  }

  isolated deinit { NSStatusBar.system.removeStatusItem(item) }

  var menu: NSMenu? { item.menu }

  private func entry(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
    let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
    entry.target = self
    return entry
  }

  private var openUpdates: () -> Void = {}

  func offerUpdate(_ version: String?, open: @escaping () -> Void) {
    openUpdates = open
    guard let menu = item.menu else { return }
    if let old = menu.items.first(where: { $0.action == #selector(updates) }) {
      menu.removeItem(old)
    }
    guard let version else { return }
    menu.insertItem(entry("Update to \(version)…", #selector(updates)), at: 0)
  }

  @objc private func updates() { openUpdates() }
  @objc private func open() { app?.openBar() }
  @objc private func stop() { app?.stop() }
  @objc private func settings() { app?.windows.openSettings() }
  @objc private func quit() { NSApp.terminate(nil) }
}

@MainActor
public final class DockController: NSObject {
  public let menu = NSMenu()
  private weak var app: AppCoordinator?

  func configure(app: AppCoordinator) {
    self.app = app
    menu.removeAllItems()
    menu.addItem(withTitle: "Send Feedback", action: #selector(feedback), keyEquivalent: "")
      .target = self
    menu.addItem(.separator())
    menu.addItem(withTitle: "Quit \(AppIdentity.name)", action: #selector(quit), keyEquivalent: "q")
      .target =
      self
  }

  func setVisible(_ visible: Bool) {
    let policy: NSApplication.ActivationPolicy = visible ? .regular : .accessory
    if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
  }

  @objc private func feedback() { app?.windows.openLogFolder() }
  @objc private func quit() { NSApp.terminate(nil) }
}
