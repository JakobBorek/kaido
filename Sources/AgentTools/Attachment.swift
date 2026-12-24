import AppKit
import ApplicationServices
import WingsuitCore

struct Attachment: Sendable {
  let reader: any AccessibilityReading
  let actuator: any Actuating
  let settings: any SettingsStoring
  let files: UserFiles
  let permitted: @Sendable () -> Bool
  let ownsPoint: @Sendable (ScreenPoint, Int32) -> Bool
  let deliver:
    @MainActor @Sendable (
      URL, ScreenPoint?, ScreenRect?, Int32, any Actuating, ActionSpeed, @Sendable () -> Bool
    ) async throws -> Void

  init(
    _ dependencies: AgentDependencies, files: UserFiles = UserFiles(),
    ownsPoint: @escaping @Sendable (ScreenPoint, Int32) -> Bool = Attachment.checkPoint,
    deliver:
      @escaping @MainActor @Sendable (
        URL, ScreenPoint?, ScreenRect?, Int32, any Actuating, ActionSpeed, @Sendable () -> Bool
      ) async throws -> Void = Attachment.deliverFile
  ) {
    reader = dependencies.accessibility
    actuator = dependencies.actuator
    settings = dependencies.settings
    self.files = files
    let session = dependencies.session
    permitted = { !session.suspended }
    self.ownsPoint = ownsPoint
    self.deliver = deliver
  }

  func run(_ name: String, at image: ImagePoint?, context: ToolContext) async throws {
    try Task.checkCancellation()
    let url = try files.checked(name)
    guard let app = context.app, let pid = app.pid, !AgentTools.isWingsuit(app.name, app.bundleID),
      pid != getpid(), permitted(), await reader.frontmostApp()?.pid == pid,
      !(await reader.isSecureInputActive())
    else { throw FileFailure.destination }
    var point: ScreenPoint?
    if let image {
      guard let geometry = context.geometry else { throw FileFailure.destination }
      let target = try geometry.validatedScreenPoint(for: image)
      guard ownsPoint(target, pid), await reader.element(at: target)?.isSecure != true else {
        throw FileFailure.destination
      }
      point = target
    } else if await reader.focusedElement()?.isSecure == true {
      throw FileFailure.destination
    }
    try Task.checkCancellation()
    guard permitted(), try files.checked(name) == url else { throw FileFailure.destination }
    try await deliver(
      url, point, context.geometry?.region, pid, actuator, settings.current.actionSpeed, permitted)
  }

  /// A valid screenshot coordinate may be over another app. Resolve its owner before any drag.
  private static func checkPoint(_ point: ScreenPoint, _ pid: Int32) -> Bool {
    let system = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(system, 0.25)
    var element: AXUIElement?
    var owner: pid_t = 0
    return AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &element)
      == .success
      && element.map { AXUIElementGetPid($0, &owner) == .success && owner == pid } == true
  }

  @MainActor private static func deliverFile(
    _ url: URL, _ point: ScreenPoint?, _ region: ScreenRect?,
    _ pid: Int32, _ actuator: any Actuating, _ speed: ActionSpeed, _ permitted: @Sendable () -> Bool
  ) async throws {
    try Task.checkCancellation()
    guard permitted(), NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
      throw FileFailure.destination
    }
    if let point, let region {
      try await FileDrop(url: url).deliver(
        at: point, in: region, actuator: actuator, speed: speed, permitted: permitted)
    } else {
      try await FilePaste.run(url, on: .general) {
        try Task.checkCancellation()
        guard permitted(), NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
          throw FileFailure.destination
        }
        _ = try await actuator.perform(.key(chord: "super+v", count: 1), speed: speed)
      }
    }
  }
}
