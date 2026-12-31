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

/// The same lock for what's done without the screen. Looking up a name changes nothing.
final class GuardedMoves: DirectMoving {
  private let moves: any DirectMoving
  init(_ moves: any DirectMoving) { self.moves = moves }

  func run(_ move: DirectMove) async throws -> DirectMoveResult {
    guard PracticeProof.isGiven else { throw ActuationError.notPermitted }
    return try await moves.run(move)
  }
  func command(named name: String, app: String?) async throws -> [String] {
    try await moves.command(named: name, app: app)
  }
  func describe(_ move: DirectMove) async -> String? { await moves.describe(move) }
  func elsewhere() async -> Elsewhere { await moves.elsewhere() }
  func prepare() async { await moves.prepare() }
  func app(for move: DirectMove) -> String? { moves.app(for: move) }
  var websites: [String] { moves.websites }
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
