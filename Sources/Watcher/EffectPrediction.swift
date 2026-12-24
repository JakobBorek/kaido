import WingsuitCore

/// What an action should do on screen, judged by the control under it.
enum EffectPrediction {
  static func effect(of action: InputAction, target: AXElement?) -> ExpectedEffect {
    switch action {
    case .click(let button, let count, let point, _):
      let place =
        target?.frame ?? point.map { ScreenRect(x: $0.x - 16, y: $0.y - 16, width: 32, height: 32) }
      if button == .right { return ExpectedEffect(kind: .menu, target: place) }
      return ExpectedEffect(kind: click(target, count: count), target: place)
    case .drag(let from, let to, _):
      let path = ScreenRect(
        x: min(from.x, to.x), y: min(from.y, to.y), width: abs(to.x - from.x) + 1,
        height: abs(to.y - from.y) + 1)
      return ExpectedEffect(kind: .newContent, target: path)
    case .move(let point):
      return ExpectedEffect(
        kind: .nearTarget,
        target: target?.frame ?? ScreenRect(x: point.x - 16, y: point.y - 16, width: 32, height: 32)
      )
    case .mouseDown, .mouseUp, .holdKey: return ExpectedEffect(kind: .anything)
    case .scroll: return ExpectedEffect(kind: .scroll, target: target?.frame)
    case .type(let text):
      // Return may send the form.
      return ExpectedEffect(
        kind: text.contains("\n") ? .newContent : .textEntry, target: target?.frame)
    case .key(let chord, _): return ExpectedEffect(kind: key(chord), target: nil)
    }
  }

  private static func click(_ target: AXElement?, count: Int) -> ExpectedEffect.Kind {
    guard let target else { return count > 1 ? .newContent : .nearTarget }
    let label = target.label.lowercased()
    switch target.role {
    case "PopUpButton", "MenuButton", "MenuBarItem", "ComboBox": return .menu
    case "MenuItem", "Link": return .newContent
    case "DockItem": return .appSwitch
    case "RadioButton": return target.subrole == "AXTabButton" ? .newContent : .nearTarget
    case "Button":
      let opens = ["AXCloseButton", "AXMinimizeButton", "AXFullScreenButton", "AXZoomButton"]
      if opens.contains(target.subrole ?? "") || label.hasSuffix("…") || label.hasSuffix("...") {
        return .newContent
      }
      return openers.contains { label == $0 || label.hasPrefix($0 + " ") }
        ? .newContent : .nearTarget
    default: return count > 1 ? .newContent : .nearTarget
    }
  }

  private static let openers: Set<String> = [
    "open", "new", "back", "forward", "next", "previous", "continue", "ok", "cancel", "done",
    "close",
    "save", "submit", "sign in", "log in", "search", "go", "settings", "preferences", "show",
    "view",
    "choose", "browse", "import", "export", "print", "compose", "reply", "reload", "send", "load",
  ]

  private static func key(_ chord: String) -> ExpectedEffect.Kind {
    let parts = chord.lowercased().split(separator: "+").map(String.init)
    guard let key = parts.last else { return .anything }
    let modifiers = Set(parts.dropLast())
    if !modifiers.isDisjoint(with: ["super", "cmd", "command", "meta"]) {
      switch key {
      case "c": return .nothing
      case "a": return .nearTarget
      case "v", "x", "z": return .textEntry
      case "tab", "q", "h": return .appSwitch
      default: return .newContent
      }
    }
    if !modifiers.isDisjoint(with: ["ctrl", "control", "alt", "option"]) { return .newContent }
    switch key {
    case "page_up", "page_down", "home", "end", "space": return .scroll
    case "return", "kp_enter", "enter", "escape": return .newContent
    case "tab", "up", "down", "left", "right": return .nearTarget
    default:
      return key.count == 1 || key == "backspace" || key == "delete" ? .textEntry : .newContent
    }
  }
}
