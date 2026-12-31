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
  private let history: ([ChatTranscript]) -> Void
  /// Opens the list of versions.
  public var openUpdates: () -> Void = {}
  /// Opens the window with the coding projects, at this one.
  public var projects: (UUID?) -> Void = { _ in }
  /// Whether a model on this Mac is ready to think.
  public var hasModelHere: () -> Bool = { false }

  public init(
    onboarding: @escaping () -> Void, settings: @escaping () -> Void,
    history: @escaping ([ChatTranscript]) -> Void = { _ in }
  ) {
    self.onboarding = onboarding
    self.settings = settings
    self.history = history
  }

  public func install(actions: ShellActions) {
    bar = BarPanelController(state: state, actions: actions)
  }

  public func installMenus(for app: AppCoordinator) {
    status = StatusItemController(app: app) { [weak self] in self?.hasModelHere() ?? false }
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
  public func returnBar() { bar?.show(takingKeyboard: false) }
  public func hideBar() { bar?.hide() }
  public var isBarInSight: Bool { bar?.isInSight ?? false }
  public func showOnboarding() { onboarding() }
  public func openSettings() { settings() }
  public var page: (OwnPage) -> Void = { _ in }
  public func openPage(_ page: OwnPage) { self.page(page) }
  public func openProject(_ id: UUID?) { projects(id) }
  public func openHistory(_ recent: [ChatTranscript]) { history(recent) }
  public func openLogFolder() { NSWorkspace.shared.open(AppPaths.logs) }
  public func showDockIcon(_ visible: Bool) { dock.setVisible(visible) }

  public var reviewPresenter: ReviewPresenter {
    ReviewPresenter(state: state) { [weak self] in self?.showBar() }
  }
}

@MainActor
public final class StatusItemController: NSObject, NSMenuDelegate {
  private weak var app: AppCoordinator?
  private let models = NSMenuItem(title: "Model", action: nil, keyEquivalent: "")
  private let here = NSMenuItem(title: "Think on This Mac", action: nil, keyEquivalent: "")
  private let hasModelHere: () -> Bool
  private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

  init(app: AppCoordinator, hasModelHere: @escaping () -> Bool = { false }) {
    self.app = app
    self.hasModelHere = hasModelHere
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
    models.submenu = NSMenu()
    menu.addItem(models)
    (here.target, here.action) = (self, #selector(switchHere))
    here.subtitle = "Free, private, without internet"
    menu.addItem(here)
    menu.delegate = self
    menu.addItem(entry("Coding Projects…", #selector(openProjects)))
    menu.addItem(entry("Settings…", #selector(settings), key: ","))
    menu.addItem(entry("Quit \(AppIdentity.name)", #selector(quit), key: "q"))
    item.menu = menu
  }

  isolated deinit { NSStatusBar.system.removeStatusItem(item) }

  var menu: NSMenu? { item.menu }

  /// The choice depends on who pays, so it's put together when somebody looks.
  public func menuNeedsUpdate(_ menu: NSMenu) {
    guard let settings = app?.dependencies.settings.current else { return }
    Self.fill(models, from: settings)
    Self.mark(here, from: settings, isReady: hasModelHere())
    for item in models.submenu?.items ?? [] where !item.isSeparatorItem {
      (item.target, item.action) = (self, #selector(chooseModel))
    }
  }

  static func fill(_ models: NSMenuItem, from settings: WingsuitSettings) {
    let choices = settings.modelChoices
    models.isHidden = choices.isEmpty
    models.submenu?.removeAllItems()
    guard !choices.isEmpty else { return }
    let chosen = settings.chosenModel
    models.title = "Model: " + (chosen.map { WingsuitSettings.name(of: $0) } ?? "Automatic")
    func add(_ title: String, _ id: String?) -> NSMenuItem {
      let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
      item.representedObject = id
      item.state = chosen == id ? .on : .off
      models.submenu?.addItem(item)
      return item
    }
    let automatic = add("Automatic", nil)
    if let pair = settings.automaticModels {
      automatic.subtitle = "\(pair.quick) for simple tasks, \(pair.smart) for complex ones"
    }
    models.submenu?.addItem(.separator())
    for choice in choices { _ = add(choice.label, choice.id) }
  }

  /// One click to work without internet, and one to go back. Not there before a model is.
  static func mark(_ here: NSMenuItem, from settings: WingsuitSettings, isReady: Bool) {
    here.state = settings.engine == .local ? .on : .off
    here.isHidden = !isReady && settings.engine != .local
  }

  @objc private func switchHere() {
    app?.dependencies.settings.update { $0.thinkOnThisMac($0.engine != .local) }
  }

  @objc private func chooseModel(_ item: NSMenuItem) {
    let id = item.representedObject as? String
    app?.dependencies.settings.update { $0.chosenModel = id }
  }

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
  @objc private func openProjects() { app?.windows.openProject(nil) }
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
