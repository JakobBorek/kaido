import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Synchronization
import WingsuitCore

/// Reads and operates other apps' controls. All calls run on one queue, because an app that hangs
/// would block whoever asks.
public final class AccessibilityService: AccessibilityReading, AccessibilityActing {
  /// Tokens to stop listening with.
  ///
  /// `@unchecked Sendable`: nothing ever happens to them except being handed back.
  private struct WorkspaceTokens: @unchecked Sendable {
    var all: [any NSObjectProtocol] = []
  }

  private struct State {
    var cached: AXSnapshot?
    var generation: UInt64 = 0
    var observer: AppObserver?
    var isObserving = false
    var workspaceTokens = WorkspaceTokens()
    var promptWatch: Task<Void, Never>?
    var openMenu: ElementRef?
  }

  private let state = Mutex(State())
  private let feed = Broadcaster<AXEvent>()
  private let queue = DispatchQueue(label: "dev.wingsuit.accessibility", qos: .userInitiated)
  /// Both only touched on `queue`.
  private nonisolated(unsafe) let table = ElementTable()
  private nonisolated(unsafe) var preparedApps: Set<Int32> = []

  /// Some apps, web pages above all, don't announce every change, so a tree gets old on its own too.
  private static let cacheLifetime = Duration.milliseconds(700)
  private static let readTimeout: Float = 0.25
  private static let actionTimeout: Float = 1.5

  public init() {}

  deinit { tearDown() }

  /// macOS answers questions about our own windows on the calling thread, and AppKit and SwiftUI stop
  /// the app when that isn't the main one. The queue waits meanwhile, so `table` keeps a single user.
  private func run<T: Sendable>(
    onMain isOwn: Bool, _ work: @escaping @Sendable () throws -> T
  ) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
      queue.async {
        continuation.resume(
          with: Result { isOwn ? try DispatchQueue.main.sync(execute: work) : try work() })
      }
    }
  }

  /// Does something with one element from an earlier snapshot.
  private func run<T: Sendable>(
    _ id: AXElementID, _ work: @escaping @Sendable () throws -> T
  ) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
      queue.async {
        var pid: pid_t = 0
        if let ref = self.table.ref(for: id) { AXUIElementGetPid(ref.element, &pid) }
        continuation.resume(
          with: Result {
            pid == getpid() ? try DispatchQueue.main.sync(execute: work) : try work()
          })
      }
    }
  }

  static func isOwnWindow(at point: ScreenPoint) -> Bool {
    let windows =
      CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
      as? [[String: Any]] ?? []
    // Any of ours at that place, even one that lets clicks through.
    return windows.contains { window in
      guard window[kCGWindowOwnerPID as String] as? Int32 == getpid(),
        let bounds = window[kCGWindowBounds as String] as? NSDictionary,
        let rect = CGRect(dictionaryRepresentation: bounds)
      else { return false }
      return rect.contains(point.cgPoint)
    }
  }

  private static var isOwnAppInFront: Bool { frontmost()?.pid == getpid() }

  // MARK: Reading

  public var isTrusted: Bool { AXIsProcessTrusted() }

  public func frontmostApp() async -> AppInfo? { Self.frontmost() }

  private static func frontmost() -> AppInfo? {
    NSWorkspace.shared.frontmostApplication.map(AppInfo.init)
  }

  public var cachedSnapshot: AXSnapshot? {
    let cached = state.withLock { $0.cached }
    guard let cached, .now() - cached.takenAt < Self.cacheLifetime,
      cached.app.pid == NSWorkspace.shared.frontmostApplication?.processIdentifier
    else { return nil }
    return cached
  }

  public func snapshot(_ options: AXSnapshotOptions) async throws -> AXSnapshot {
    if options.allowsCached, options.target == .frontmostApp, let cached = cachedSnapshot {
      return cached
    }
    let app: AppInfo
    switch options.target {
    case .frontmostApp:
      guard let front = Self.frontmost() else { throw AccessibilityError.noFrontmostApp }
      app = front
    case .process(let pid):
      app =
        NSRunningApplication(processIdentifier: pid).map(AppInfo.init)
        ?? AppInfo(bundleID: nil, name: "", pid: pid)
    }
    guard let pid = app.pid else { throw AccessibilityError.noFrontmostApp }
    guard isTrusted || pid == getpid() else { throw AccessibilityError.notTrusted }
    let generation = state.withLock { state in
      state.generation += 1
      return state.generation
    }
    let snapshot = try await run(onMain: pid == getpid()) {
      try self.read(app, pid, options, generation)
    }
    if options.target == .frontmostApp {
      state.withLock { state in
        // A change while reading means this tree is already old.
        if state.generation == generation { state.cached = snapshot }
      }
    }
    return snapshot
  }

  private func read(
    _ app: AppInfo, _ pid: Int32, _ options: AXSnapshotOptions, _ generation: UInt64
  ) throws -> AXSnapshot {
    let start = MonotonicTime.now()
    let element = ElementRef(AXUIElementCreateApplication(pid))
    AXUIElementSetMessagingTimeout(element.element, Self.readTimeout)
    prepare(element, app)
    let named = options.windowTitle.flatMap { title in
      element.elements(kAXWindowsAttribute).first { $0.string(kAXTitleAttribute) == title }
    }
    let window =
      named ?? element.element(kAXFocusedWindowAttribute) ?? element.element(kAXMainWindowAttribute)
      ?? element.elements(kAXWindowsAttribute).first
    let menu = state.withLock { $0.openMenu }
    let windowFrame = window?.frame
    let walker = TreeWalker(source: SystemElementSource(table: table), options: options)
    // An open menu covers everything else, so it comes first.
    var result = walker.walk([menu].compactMap { $0 }, visible: nil)
    if let window {
      var rest = options
      rest.maxElements -= result.elements.count
      rest.timeLimit -= .now() - start
      let tree = TreeWalker(source: SystemElementSource(table: table), options: rest)
        .walk([window], visible: windowFrame)
      result.elements += tree.elements
      result.focusedID = tree.focusedID ?? result.focusedID
      result.url = tree.url
      result.isComplete = result.isComplete && tree.isComplete
    }
    LatencyRecorder.shared.record(.axSnapshot, from: start)
    return AXSnapshot(
      app: app, windowTitle: window?.string(kAXTitleAttribute), windowFrame: windowFrame,
      url: result.url ?? window?.string(kAXDocumentAttribute), elements: result.elements,
      focusedID: result.focusedID, takenAt: start, generation: generation,
      isComplete: result.isComplete)
  }

  /// Browsers and web-based apps build their tree only when someone asks for it.
  private func prepare(_ app: ElementRef, _ info: AppInfo) {
    guard let pid = info.pid, pid != getpid(), preparedApps.insert(pid).inserted else { return }
    AXUIElementSetAttributeValue(
      app.element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    let id = info.bundleID ?? ""
    let isChromium =
      [
        "com.google.Chrome", "com.brave.", "com.microsoft.edgemac", "company.thebrowser",
        "com.vivaldi.", "com.operasoftware.", "org.chromium.",
      ].contains { id.hasPrefix($0) } || Self.hasBrowserInside(pid)
    if isChromium {
      AXUIElementSetAttributeValue(
        app.element, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    }
  }

  /// Spotify and others are a browser without its bars. They say nothing about themselves until they're asked like one.
  private static func hasBrowserInside(_ pid: Int32) -> Bool {
    guard let bundle = NSRunningApplication(processIdentifier: pid)?.bundleURL else { return false }
    return FileManager.default.fileExists(
      atPath: bundle.appending(
        path: "Contents/Frameworks/Chromium Embedded Framework.framework"
      ).path)
  }

  public func element(at point: ScreenPoint) async -> AXElement? {
    try? await run(onMain: Self.isOwnWindow(at: point)) {
      let system = AXUIElementCreateSystemWide()
      AXUIElementSetMessagingTimeout(system, Self.readTimeout)
      var found: AXUIElement?
      guard
        AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &found)
          == .success,
        let found
      else { return nil }
      return self.describe(ElementRef(found))
    }
  }

  /// What somebody points at with their mouse. The words on a button are an element of their own, and the button is what's meant.
  func pointedElement(at point: ScreenPoint) async -> AXElement? {
    try? await run(onMain: false) {
      let system = AXUIElementCreateSystemWide()
      AXUIElementSetMessagingTimeout(system, Self.readTimeout)
      var found: AXUIElement?
      guard
        AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &found)
          == .success, let found
      else { return nil }
      let deepest = ElementRef(found)
      var next: ElementRef? = deepest
      for _ in 0..<5 {
        guard let one = next, let element = self.describe(one) else { break }
        if element.isPressable || element.isEditable { return element }
        next = one.element(kAXParentAttribute)
      }
      return self.describe(deepest)
    }
  }

  /// The text they've selected. Never from a password field.
  func selectedText() async -> String? {
    let text = try? await run(onMain: Self.isOwnAppInFront) { () -> String? in
      guard let focused = self.focusedRef(),
        focused.string(kAXSubroleAttribute) != kAXSecureTextFieldSubrole
      else { return nil }
      return focused.string(kAXSelectedTextAttribute)
    }
    guard let text = text ?? nil else { return nil }
    let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return clean.isEmpty ? nil : String(clean.prefix(4000))
  }

  public func focusedElement() async -> AXElement? {
    try? await run(onMain: Self.isOwnAppInFront) { self.focusedRef().flatMap(self.describe) }
  }

  private func focusedRef() -> ElementRef? {
    let system = ElementRef(AXUIElementCreateSystemWide())
    AXUIElementSetMessagingTimeout(system.element, Self.readTimeout)
    let front = Self.frontmost()?.pid
    if let focused = system.element(kAXFocusedUIElementAttribute),
      // The review card has the keyboard without its app being in front. The question is always
      // about the app the user works in.
      front == getpid() || !focused.isOwn
    {
      return focused
    }
    guard let pid = front else { return nil }
    let app = ElementRef(AXUIElementCreateApplication(pid))
    AXUIElementSetMessagingTimeout(app.element, Self.readTimeout)
    return app.element(kAXFocusedUIElementAttribute)
  }

  private func describe(_ ref: ElementRef) -> AXElement? {
    guard let raw = SystemElementSource(table: table).read(ref) else { return nil }
    return AXElement(
      raw, id: table.identifier(for: ref), frame: raw.frame ?? .zero, depth: 0, parentID: nil)
  }

  public func isSecureInputActive() async -> Bool {
    if IsSecureEventInputEnabled() { return true }
    return
      (try? await run(onMain: Self.isOwnAppInFront) {
        self.focusedRef()?.string(kAXSubroleAttribute) == kAXSecureTextFieldSubrole
      }) ?? false
  }

  // MARK: Acting

  private func resolve(_ id: AXElementID) throws -> ElementRef {
    guard let ref = table.ref(for: id), ref.string(kAXRoleAttribute) != nil else {
      throw AccessibilityError.elementNotFound(id)
    }
    AXUIElementSetMessagingTimeout(ref.element, Self.actionTimeout)
    return ref
  }

  public func press(_ id: AXElementID) async throws {
    defer { invalidate() }
    try await run(id) {
      let ref = try self.resolve(id)
      let available = ref.actions
      guard let action = AXElement.pressActions.first(where: available.contains) else {
        throw AccessibilityError.unsupported(id)
      }
      try Self.perform(action, on: ref, id)
    }
  }

  private static func perform(_ action: String, on ref: ElementRef, _ id: AXElementID) throws {
    switch AXUIElementPerformAction(ref.element, action as CFString) {
    case .success: return
    // A button that opens a dialog doesn't answer until the dialog closes. The press went through;
    // whether anything happened is for the change watcher to see.
    case .cannotComplete, .failure: return
    case .invalidUIElement: throw AccessibilityError.elementNotFound(id)
    case .actionUnsupported, .notImplemented: throw AccessibilityError.unsupported(id)
    case .apiDisabled: throw AccessibilityError.notTrusted
    case let status:
      throw AccessibilityError.failed("The control didn't react (\(status.rawValue)).")
    }
  }

  public func setValue(_ id: AXElementID, to text: String) async throws {
    defer { invalidate() }
    if try await run(id, { try self.resolve(id).string(kAXRoleAttribute) == kAXPopUpButtonRole }) {
      return try await choose(text, in: id)
    }
    try await run(id) {
      let ref = try self.resolve(id)
      // Asked again right now: a page can turn a field into a password field at any time.
      guard ref.string(kAXSubroleAttribute) != kAXSecureTextFieldSubrole else {
        throw AccessibilityError.secureField(id)
      }
      guard ref.isSettable(kAXValueAttribute) else { throw AccessibilityError.unsupported(id) }
      AXUIElementSetAttributeValue(
        ref.element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
      // Sliders and steppers hold a number and refuse text.
      let isNumber = ref.string(kAXRoleAttribute).map {
        [kAXSliderRole, kAXIncrementorRole].contains($0)
      }
      var value: CFTypeRef = text as CFString
      if isNumber == true {
        guard let number = Double(text.trimmingCharacters(in: .whitespaces)) else {
          throw AccessibilityError.notANumber(id)
        }
        value = number as CFNumber
      }
      let status = AXUIElementSetAttributeValue(
        ref.element, kAXValueAttribute as CFString, value)
      guard status == .success else {
        throw status == .invalidUIElement
          ? AccessibilityError.elementNotFound(id) : .unsupported(id)
      }
    }
  }

  /// A pop-up menu takes no text: it's opened, and the option with exactly that name is chosen. In one go,
  /// because a menu left open between two replies of the model closes too easily.
  private func choose(_ option: String, in id: AXElementID) async throws {
    let wanted = Self.menuKey(option)
    let isChosen = try await run(id) {
      Self.menuKey(try self.resolve(id).string(kAXValueAttribute) ?? "") == wanted
    }
    guard !isChosen else { return }
    try await press(id)
    var offered: [String] = []
    do {
      let deadline = MonotonicTime.now() + .seconds(1)
      while .now() < deadline {
        let titles: [String]? = try await run(id) {
          let options = Self.options(of: try self.resolve(id))
          guard let match = options.first(where: { Self.menuKey($0.title) == wanted }) else {
            return options.map(\.title)
          }
          guard match.item.copy(kAXEnabledAttribute) as? Bool != false else {
            throw AccessibilityError.failed("\"\(match.title)\" is switched off now.")
          }
          try Self.perform(kAXPressAction, on: match.item, id)
          return nil
        }
        guard let titles else { return await settle(id, on: wanted) }
        // The same options twice: the menu is complete, and the wanted one isn't in it.
        if !titles.isEmpty, titles == offered { break }
        offered = titles
        try await Task.sleep(for: .milliseconds(40))
      }
      throw AccessibilityError.noSuchOption(id, offered: offered)
    } catch {
      // Never leave a menu open over the user's work.
      try? await run(id) {
        for menu in try self.resolve(id).elements(kAXChildrenAttribute)
        where menu.string(kAXRoleAttribute) == kAXMenuRole {
          AXUIElementPerformAction(menu.element, kAXCancelAction as CFString)
        }
      }
      throw error
    }
  }

  /// The chosen item flashes before the menu closes and the control takes it over.
  private func settle(_ id: AXElementID, on wanted: String) async {
    for _ in 0..<40 {
      let isDone = try? await run(id) {
        Self.menuKey(try self.resolve(id).string(kAXValueAttribute) ?? "") == wanted
      }
      if isDone != false { return }
      try? await Task.sleep(for: .milliseconds(20))
    }
  }

  private static func options(of ref: ElementRef) -> [(item: ElementRef, title: String)] {
    items(of: ref).compactMap { item in
      guard item.string(kAXRoleAttribute) == kAXMenuItemRole,
        let title = item.string(kAXTitleAttribute), !title.isEmpty
      else { return nil }
      return (item, title)
    }
  }

  public func focus(_ id: AXElementID) async throws {
    defer { invalidate() }
    try await run(id) {
      let ref = try self.resolve(id)
      guard
        AXUIElementSetAttributeValue(ref.element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
          == .success
      else { throw AccessibilityError.unsupported(id) }
    }
  }

  // MARK: Menus

  private func menuBar(_ pid: Int32?) throws -> ElementRef {
    guard let pid = pid ?? Self.frontmost()?.pid else { throw AccessibilityError.noFrontmostApp }
    guard isTrusted || pid == getpid() else { throw AccessibilityError.notTrusted }
    let app = ElementRef(AXUIElementCreateApplication(pid))
    AXUIElementSetMessagingTimeout(app.element, Self.actionTimeout)
    guard let bar = app.element(kAXMenuBarAttribute) else {
      throw AccessibilityError.failed("This app has no menu bar.")
    }
    return bar
  }

  /// A menu's items hang one level lower, in a menu element of their own.
  private static func items(of ref: ElementRef) -> [ElementRef] {
    ref.elements(kAXChildrenAttribute).flatMap { child in
      child.string(kAXRoleAttribute) == kAXMenuRole ? child.elements(kAXChildrenAttribute) : [child]
    }
  }

  public func chooseMenuItem(_ path: [String], pid: Int32?) async throws {
    defer { invalidate() }
    try await run(onMain: (pid ?? Self.frontmost()?.pid) == getpid()) {
      var current = try self.menuBar(pid)
      guard !path.isEmpty else { throw AccessibilityError.failed("No menu item was named.") }
      for title in path {
        let wanted = Self.menuKey(title)
        let items = Self.items(of: current)
        guard
          let match = items.first(where: {
            Self.menuKey($0.string(kAXTitleAttribute) ?? "") == wanted
          })
        else { throw AccessibilityError.failed("There is no menu item \"\(title)\".") }
        current = match
      }
      guard current.copy(kAXEnabledAttribute) as? Bool != false else {
        throw AccessibilityError.failed("\"\(path.joined(separator: " → "))\" is switched off now.")
      }
      try Self.perform(kAXPressAction, on: current, "menu")
    }
  }

  static func menuKey(_ title: String) -> String {
    title.replacing("...", with: "…").trimmingCharacters(in: CharacterSet(charactersIn: "… "))
      .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
  }

  public func menuItems(pid: Int32?) async throws -> [[String]] {
    try await run(onMain: (pid ?? Self.frontmost()?.pid) == getpid()) {
      let bar = try self.menuBar(pid)
      let deadline = MonotonicTime.now() + .milliseconds(600)
      var result: [[String]] = []
      var pending = Self.items(of: bar).map { ($0, [String]()) }
      while !pending.isEmpty, result.count < 600, .now() < deadline {
        let (item, parents) = pending.removeFirst()
        guard let title = item.string(kAXTitleAttribute), !title.isEmpty else { continue }
        let path = parents + [title]
        let children = path.count < 4 ? Self.items(of: item) : []
        if children.isEmpty {
          if path.count > 1 { result.append(path) }
        } else {
          pending = children.map { ($0, path) } + pending
        }
      }
      return result
    }
  }

  // MARK: Following along

  public func events() -> AsyncStream<AXEvent> { feed.subscribe() }

  public func startObserving() async {
    let isNew = state.withLock { state in
      defer { state.isObserving = true }
      return !state.isObserving
    }
    guard isNew else { return }
    let center = NSWorkspace.shared.notificationCenter
    let watched: [(NSNotification.Name, AXEvent.Kind)] = [
      (NSWorkspace.didActivateApplicationNotification, .appActivated),
      (NSWorkspace.didDeactivateApplicationNotification, .appDeactivated),
      (NSWorkspace.didTerminateApplicationNotification, .appTerminated),
    ]
    let tokens = WorkspaceTokens(
      all: watched.map { name, kind in
        center.addObserver(forName: name, object: nil, queue: nil) { [weak self] notification in
          let app =
            notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
          self?.appChanged(kind, app.map(AppInfo.init))
        }
      })
    let watch = Task(priority: .utility) { [weak self] in
      var known = Self.promptWindows().keys
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(300))
        let current = Self.promptWindows()
        guard let self else { return }
        for (id, frame) in current where !known.contains(id) {
          self.invalidate()
          self.feed.send(AXEvent(kind: .systemPromptAppeared, frame: frame))
        }
        known = current.keys
      }
    }
    state.withLock { state in
      state.workspaceTokens = tokens
      state.promptWatch = watch
    }
    follow(Self.frontmost())
  }

  public func stopObserving() async { tearDown() }

  private func tearDown() {
    let (observer, tokens, watch) = state.withLock { state in
      defer {
        state.observer = nil
        state.workspaceTokens = WorkspaceTokens()
        state.promptWatch = nil
        state.isObserving = false
        state.cached = nil
      }
      return (state.observer, state.workspaceTokens, state.promptWatch)
    }
    observer?.stop()
    watch?.cancel()
    for token in tokens.all { NSWorkspace.shared.notificationCenter.removeObserver(token) }
  }

  private func appChanged(_ kind: AXEvent.Kind, _ app: AppInfo?) {
    invalidate()
    if kind == .appActivated { follow(app) }
    if kind == .appTerminated, let pid = app?.pid { queue.async { self.preparedApps.remove(pid) } }
    feed.send(AXEvent(kind: kind, app: app))
  }

  private func follow(_ app: AppInfo?) {
    guard let pid = app?.pid, isTrusted || pid == getpid() else { return }
    // Wingsuit's own windows are no news, and asking about them from the observer's thread isn't safe.
    let observer =
      pid == getpid()
      ? nil
      : AppObserver(pid: pid) { [weak self] notification, element in
        self?.handle(notification, element, app)
      }
    let old = state.withLock { state in
      defer {
        state.observer = observer
        state.openMenu = nil
      }
      return state.observer
    }
    old?.stop()
  }

  private func handle(_ notification: String, _ element: ElementRef, _ app: AppInfo?) {
    invalidate()
    switch notification {
    case kAXMenuOpenedNotification: state.withLock { $0.openMenu = element }
    case kAXMenuClosedNotification:
      state.withLock { if $0.openMenu == element { $0.openMenu = nil } }
    default: break
    }
    guard var kind = Self.kinds[notification] else { return }
    var title: String?
    var frame: ScreenRect?
    if [.windowCreated, .sheetCreated, .menuOpened].contains(kind) {
      title = element.string(kAXTitleAttribute)
      frame = element.frame
      let subrole = element.string(kAXSubroleAttribute)
      if kind == .windowCreated, subrole == kAXDialogSubrole || subrole == kAXSystemDialogSubrole {
        kind = .dialogCreated
      }
    }
    feed.send(AXEvent(kind: kind, app: app, title: title, frame: frame))
  }

  private static let kinds: [String: AXEvent.Kind] = [
    kAXWindowCreatedNotification: .windowCreated, kAXSheetCreatedNotification: .sheetCreated,
    kAXMenuOpenedNotification: .menuOpened, kAXMenuClosedNotification: .menuClosed,
    kAXFocusedUIElementChangedNotification: .focusChanged,
    kAXFocusedWindowChangedNotification: .focusChanged,
    kAXValueChangedNotification: .valueChanged, kAXTitleChangedNotification: .titleChanged,
    kAXSelectedRowsChangedNotification: .selectionChanged,
    kAXSelectedChildrenChangedNotification: .selectionChanged,
    kAXSelectedTextChangedNotification: .selectionChanged,
    kAXLayoutChangedNotification: .layoutChanged, kAXRowCountChangedNotification: .layoutChanged,
    kAXWindowMiniaturizedNotification: .windowClosed,
  ]

  private func invalidate() {
    state.withLock { state in
      state.cached = nil
      state.generation += 1
    }
  }

  /// Windows of the processes that ask for passwords and permissions. They belong to no normal app
  /// and announce themselves to nobody.
  private static func promptWindows() -> [Int: ScreenRect] {
    let owners: Set<String> = [
      "UserNotificationCenter", "SecurityAgent", "CoreServicesUIAgent", "universalAccessAuthWarn",
      "coreautha", "LocalAuthenticationRemoteService",
    ]
    let windows =
      CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
      as? [[String: Any]] ?? []
    var result: [Int: ScreenRect] = [:]
    for window in windows {
      guard let owner = window[kCGWindowOwnerName as String] as? String, owners.contains(owner),
        let id = window[kCGWindowNumber as String] as? Int,
        let bounds = window[kCGWindowBounds as String] as? NSDictionary,
        let rect = CGRect(dictionaryRepresentation: bounds), rect.width > 100
      else { continue }
      result[id] = ScreenRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
    }
    return result
  }
}

extension AppInfo {
  init(_ app: NSRunningApplication) {
    self.init(
      bundleID: app.bundleIdentifier, name: app.localizedName ?? "", pid: app.processIdentifier)
  }
}
