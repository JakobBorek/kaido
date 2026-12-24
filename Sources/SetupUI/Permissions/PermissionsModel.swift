import Observation
import WingsuitCore

/// The three permissions as the windows show them. Looks for changes only while a window that shows
/// them is open.
@MainActor
@Observable
final class PermissionsModel {
  private(set) var statuses: [PermissionKind: PermissionStatus] = [:]
  private(set) var isAsking = false

  @ObservationIgnored let service: any PermissionChecking

  init(_ service: any PermissionChecking) {
    self.service = service
    refresh()
  }

  func status(of kind: PermissionKind) -> PermissionStatus { statuses[kind] ?? .notDetermined }
  func isGranted(_ kind: PermissionKind) -> Bool { status(of: kind) == .granted }

  func refresh() {
    for kind in PermissionKind.allCases { statuses[kind] = service.status(of: kind) }
  }

  /// Runs until its task is cancelled.
  func follow() async {
    let changes = service.changes()
    refresh()
    for await (kind, status) in changes { statuses[kind] = status }
  }

  /// Shows the system's own question, or the right page of System Settings when it was answered
  /// before: macOS asks only once.
  func ask(for kind: PermissionKind) async {
    guard !isAsking else { return }
    isAsking = true
    let wasDenied = status(of: kind) == .denied
    let answer = await service.request(kind)
    statuses[kind] = answer
    if answer == .denied, wasDenied { await service.openSettings(for: kind) }
    isAsking = false
  }

  func openSettings(for kind: PermissionKind) async { await service.openSettings(for: kind) }
}

extension PermissionKind {
  var title: String {
    switch self {
    case .screenRecording: "Screen Recording"
    case .accessibility: "Accessibility"
    case .microphone: "Microphone"
    }
  }

  var symbol: String {
    switch self {
    case .screenRecording: "rectangle.dashed.badge.record"
    case .accessibility: "accessibility"
    case .microphone: "mic"
    }
  }

  /// What it's for, in one line.
  var purpose: String {
    switch self {
    case .screenRecording: "To see what’s on your screen"
    case .accessibility: "To click and type for you"
    case .microphone: "To hear you, if you want to talk"
    }
  }
}
