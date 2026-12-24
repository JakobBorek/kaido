import AppKit
import FixtureKit
import Perception
import WingsuitCore

/// The real accessibility reader, pointed at this process. Reading one's own windows needs no
/// permission. News about sheets comes from AppKit, because the practice app is never in front.
final class PracticeAccessibility: AccessibilityReading, AccessibilityActing {
  private let service = AccessibilityService()
  private let feed = Broadcaster<AXEvent>()
  private let app = AppInfo(
    bundleID: AppIdentity.fixtureBundleID, name: "Practice", pid: getpid())

  var isTrusted: Bool { true }
  var cachedSnapshot: AXSnapshot? { nil }
  func frontmostApp() async -> AppInfo? { app }

  func snapshot(_ options: AXSnapshotOptions) async throws -> AXSnapshot {
    var options = options
    options.target = .process(getpid())
    options.windowTitle = "\(AppIdentity.name) Practice"
    var snapshot = try await service.snapshot(options)
    snapshot.app = app
    return snapshot
  }

  func element(at point: ScreenPoint) async -> AXElement? {
    try? await snapshot(AXSnapshotOptions()).element(at: point)
  }

  func focusedElement() async -> AXElement? {
    guard let tree = try? await snapshot(AXSnapshotOptions()) else { return nil }
    return tree.elements.last { $0.isFocused } ?? tree.focusedID.flatMap { tree[$0] }
  }

  func isSecureInputActive() async -> Bool { await focusedElement()?.isSecure ?? false }

  func events() -> AsyncStream<AXEvent> { feed.subscribe() }
  func startObserving() async {}
  func stopObserving() async {}
  func send(_ event: AXEvent) { feed.send(event) }

  func press(_ id: AXElementID) async throws { try await service.press(id) }
  func setValue(_ id: AXElementID, to text: String) async throws {
    try await service.setValue(id, to: text)
  }
  func focus(_ id: AXElementID) async throws { try await service.focus(id) }
  func chooseMenuItem(_ path: [String], pid: Int32?) async throws {
    try await service.chooseMenuItem(path, pid: getpid())
  }
  func menuItems(pid: Int32?) async throws -> [[String]] {
    try await service.menuItems(pid: getpid())
  }
}
