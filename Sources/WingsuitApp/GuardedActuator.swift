import Foundation
import WingsuitCore

/// Real mouse and keyboard input, locked until the practice is done. Setup already keeps tasks from
/// starting before that; this is the second lock on the same door.
final class GuardedActuator: Actuating {
  private let actuator: any Actuating
  init(_ actuator: any Actuating) { self.actuator = actuator }

  func perform(_ action: InputAction, speed: ActionSpeed) async throws -> ActuationReceipt {
    guard PracticeProof.isGiven else { throw ActuationError.notPermitted }
    return try await actuator.perform(action, speed: speed)
  }

  func interrupt() { actuator.interrupt() }
  var cursorLocation: ScreenPoint? { actuator.cursorLocation }
}

/// The same lock for pressing and filling controls directly. Reading menus stays possible.
final class GuardedControls: AccessibilityActing {
  private let controls: any AccessibilityActing
  init(_ controls: any AccessibilityActing) { self.controls = controls }

  private func unlocked() throws -> any AccessibilityActing {
    guard PracticeProof.isGiven else { throw AccessibilityError.notTrusted }
    return controls
  }

  func press(_ id: AXElementID) async throws { try await unlocked().press(id) }
  func setValue(_ id: AXElementID, to text: String) async throws {
    try await unlocked().setValue(id, to: text)
  }
  func focus(_ id: AXElementID) async throws { try await unlocked().focus(id) }
  func chooseMenuItem(_ path: [String], pid: Int32?) async throws {
    try await unlocked().chooseMenuItem(path, pid: pid)
  }
  func menuItems(pid: Int32?) async throws -> [[String]] { try await controls.menuItems(pid: pid) }
}
