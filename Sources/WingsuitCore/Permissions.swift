import Foundation

public enum PermissionKind: String, Sendable, Hashable, Codable, CaseIterable {
  case screenRecording, accessibility, microphone
}

public enum PermissionStatus: Sendable, Hashable {
  case granted
  case denied
  case notDetermined
  /// Granted, but macOS applies it only after Wingsuit restarts.
  case needsRelaunch
}

/// Reads and asks for macOS permissions. Implemented in `SetupUI`.
///
/// Wingsuit can only ask. The user flips every switch, and the agent never operates the Privacy &
/// Security pane for Wingsuit itself (§10).
public protocol PermissionChecking: Sendable {
  /// Reads the current state without showing anything.
  func status(of kind: PermissionKind) -> PermissionStatus

  /// Shows the system's own prompt when there is one to show.
  func request(_ kind: PermissionKind) async -> PermissionStatus

  /// Opens the matching pane of System Settings.
  func openSettings(for kind: PermissionKind) async

  /// Checks about once a second while someone listens, and sends changes.
  func changes() -> AsyncStream<(PermissionKind, PermissionStatus)>

  /// Quits and reopens Wingsuit, needed after Screen Recording is granted.
  func relaunch() async
}
