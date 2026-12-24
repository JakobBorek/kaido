import WingsuitCore

/// Judges what happens on screen while no action is being judged: before the first call of a reply
/// arrives and between two calls. During an action, the watcher's own verdict decides.
struct SurpriseRules: Sendable {
  /// What the task last did to the screen.
  struct LastAction: Sendable, Hashable {
    var endedAt: MonotonicTime
    var effect: ExpectedEffect.Kind
  }

  var ownEffect: Duration

  func judge(
    _ event: ScreenEvent, after action: LastAction?, isJudgedByVerdict: Bool
  ) -> UnexpectedChange? {
    switch event {
    case .appeared(let window):
      guard let reason = reason(for: window.kind) else { return nil }
      if reason != .systemPrompt {
        guard !isJudgedByVerdict, !isOwnEffect(at: window.at, of: action, reason) else {
          return nil
        }
      }
      return UnexpectedChange(
        reason: reason, region: window.frame, summary: summary(of: window), at: window.at)
    case .changed, .settled, .disappeared, .loading, .scrolling, .displayChanged: return nil
    }
  }

  func judge(
    _ event: AXEvent, workingIn app: AppInfo?, after action: LastAction?, isJudgedByVerdict: Bool
  ) -> UnexpectedChange? {
    switch event.kind {
    case .systemPromptAppeared:
      return UnexpectedChange(
        reason: .systemPrompt, region: event.frame,
        summary: "The system is asking for something\(titled(event.title)).", at: event.at)
    case .dialogCreated, .sheetCreated:
      guard !isJudgedByVerdict, !isOwnEffect(at: event.at, of: action, .dialog) else { return nil }
      let kind = event.kind == .sheetCreated ? "sheet" : "dialog"
      return UnexpectedChange(
        reason: .dialog, region: event.frame, summary: "A \(kind)\(titled(event.title)) opened.",
        at: event.at)
    case .appActivated:
      guard !isJudgedByVerdict, let app, let other = event.app, !isSame(app, other),
        other.bundleID != AppIdentity.bundleID, !isOwnEffect(at: event.at, of: action, .appSwitched)
      else { return nil }
      return UnexpectedChange(
        reason: .appSwitched, region: nil,
        summary: "\(ContextWriter.quoted(other.name)) came to the front.", at: event.at)
    default: return nil
    }
  }

  private func reason(for kind: WindowAppearance.Kind) -> UnexpectedChange.Reason? {
    switch kind {
    case .dialog, .sheet: .dialog
    case .systemPrompt: .systemPrompt
    // Windows, menus and popovers come and go as part of normal work, and a notification in the
    // corner is none of the task's business.
    case .window, .menu, .popover, .notification, .unknown: nil
    }
  }

  /// A window that opens shortly after an action was most likely opened by it.
  private func isOwnEffect(
    at time: MonotonicTime, of action: LastAction?, _ reason: UnexpectedChange.Reason
  ) -> Bool {
    guard let action, time - action.endedAt <= ownEffect else { return false }
    switch action.effect {
    case .newContent, .anything: return true
    // The click may well have opened the dialog. But the rest of the batch was planned without it, so
    // the model has to look first. The watcher judges the same way while the click is being checked.
    case .menu, .nearTarget, .appSwitch: return reason == .appSwitched
    case .nothing, .textEntry, .scroll: return false
    }
  }

  private func isSame(_ one: AppInfo, _ other: AppInfo) -> Bool {
    if let id = one.bundleID, let otherID = other.bundleID { return id == otherID }
    return one.name == other.name
  }

  private func summary(of window: WindowAppearance) -> String {
    switch window.kind {
    case .systemPrompt: "The system is asking for something\(titled(window.title))."
    case .sheet: "A sheet\(titled(window.title)) opened."
    default: "A dialog\(titled(window.title)) opened."
    }
  }

  private func titled(_ title: String?) -> String {
    title.flatMap { $0.isEmpty ? nil : " titled \(ContextWriter.quoted($0))" } ?? ""
  }
}
