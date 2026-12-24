import Foundation
import WingsuitCore

/// Turns the user's clicks and keys into steps somebody can read: "click “Search” (TextField)". Never a picture, never
/// a password, nothing at all while a password manager or a private window is in front.
struct Demonstration {
  /// What's known about the place of an input.
  struct Scene {
    var app: AppInfo?
    var window: String?
    var windowFrame: ScreenRect?
    var element: AXElement?
    /// Password entry, anywhere on the Mac.
    var isSecure = false
  }

  static let longest = 120
  private(set) var steps: [String] = []
  private var typed = ""
  private var typedInto: String?
  private var app: String?
  private var lastKey: (name: String, count: Int)?
  private let isSecret: (String) -> Bool

  init(isSecret: @escaping (String) -> Bool) { self.isSecret = isSecret }

  mutating func add(_ input: UserInput, _ scene: Scene) {
    guard !input.isForApp else { return }
    if Self.isPrivate(scene) {
      flush()
      return add(step: "[something private that isn't recorded]", onlyOnce: true)
    }
    switch input.kind {
    case .mouseDown(let button, let clicks):
      flush()
      follow(scene.app)
      click(input, button, clicks, scene)
    case .keyDown(let code, let characters, _): key(code, characters, input.modifiers, scene)
    case .scrolled(_, let dy) where dy != 0:
      flush()
      add(step: dy > 0 ? "scroll up" : "scroll down", onlyOnce: true)
    default: break
    }
  }

  /// Something the user explained while doing it.
  mutating func add(words: String) {
    flush()
    let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !words.isEmpty else { return }
    add(step: isSecret(words) ? "[private words]" : "the user explains: “\(words.prefix(300))”")
  }

  mutating func finish() -> [String] {
    flush()
    return steps
  }

  // MARK: Steps

  private mutating func click(
    _ input: UserInput, _ button: MouseButton, _ clicks: Int, _ scene: Scene
  ) {
    let place = Self.name(of: scene.element) ?? Self.position(input.location, in: scene)
    if clicks == 2, let last = steps.last, last == "click \(place)" {
      steps[steps.count - 1] = "double-click \(place)"
    } else if clicks <= 1 || steps.isEmpty {
      add(step: (button == .right ? "right-click " : "click ") + place)
    }
  }

  private mutating func key(
    _ code: UInt16, _ characters: String?, _ modifiers: KeyModifiers, _ scene: Scene
  ) {
    if scene.isSecure || scene.element?.isSecure == true {
      flush()
      return add(step: "[the user enters a password here]", onlyOnce: true)
    }
    let held = modifiers.intersection([.command, .control, .option])
    let isShortcut = !held.intersection([.command, .control]).isEmpty
    if !isShortcut, Self.keyNames[code] == nil, let characters, !characters.isEmpty {
      if typed.isEmpty {
        flush()
        follow(scene.app)
        typedInto = Self.name(of: scene.element)
      }
      typed += characters
      return
    }
    if code == 51, !isShortcut, !typed.isEmpty {
      typed.removeLast()
      return
    }
    guard let name = Self.keyNames[code] ?? characters?.uppercased(), !name.isEmpty else { return }
    let whole = Self.symbols(modifiers) + name
    if lastKey?.name == whole {
      lastKey?.count += 1
    } else {
      flush()
      follow(scene.app)
      lastKey = (whole, 1)
    }
  }

  private mutating func flush() {
    if !typed.isEmpty {
      let text = isSecret(typed) ? "[private text]" : "“\(typed.prefix(300))”"
      typed = ""
      add(step: "type \(text)" + (typedInto.map { " into \($0)" } ?? ""))
      typedInto = nil
    }
    if let key = lastKey {
      lastKey = nil
      add(step: "press \(key.name)" + (key.count > 1 ? " \(key.count) times" : ""))
    }
  }

  private mutating func follow(_ next: AppInfo?) {
    guard let name = next?.name, name != app else { return }
    add(step: app == nil ? "in \(name)" : "go to \(name)")
    app = name
  }

  private mutating func add(step: String, onlyOnce: Bool = false) {
    guard steps.count < Self.longest, !(onlyOnce && steps.last == step) else { return }
    steps.append(step)
  }

  // MARK: Names

  private static func name(of element: AXElement?) -> String? {
    guard let element else { return nil }
    let label = [element.label, element.placeholder ?? ""].first { !$0.isEmpty } ?? ""
    guard !label.isEmpty else { return nil }
    return "“\(label.prefix(80))” (\(element.role))"
  }

  /// Without a name only the place is left. Relative to the window, because that may be elsewhere next time.
  private static func position(_ point: ScreenPoint, in scene: Scene) -> String {
    let role = scene.element.map { " (\($0.role))" } ?? ""
    guard let frame = scene.windowFrame, frame.width > 0, frame.height > 0 else {
      return "at \(Int(point.x)), \(Int(point.y))\(role)"
    }
    let x = Int((point.x - frame.minX) / frame.width * 100)
    let y = Int((point.y - frame.minY) / frame.height * 100)
    return "at \(x) % from the left and \(y) % from the top of the window\(role)"
  }

  private static func symbols(_ modifiers: KeyModifiers) -> String {
    (modifiers.contains(.control) ? "⌃" : "") + (modifiers.contains(.option) ? "⌥" : "")
      + (modifiers.contains(.shift) ? "⇧" : "") + (modifiers.contains(.command) ? "⌘" : "")
  }

  private static let keyNames: [UInt16: String] = [
    36: "Return", 76: "Enter", 48: "Tab", 53: "Esc", 51: "Delete", 117: "Forward Delete", 123: "←",
    124: "→", 125: "↓", 126: "↑", 115: "Home", 119: "End", 116: "Page Up", 121: "Page Down",
    49: "Space",
  ].filter { $0.key != 49 }

  // MARK: What's nobody's business

  static func isPrivate(_ scene: Scene) -> Bool {
    let id = (scene.app?.bundleID ?? "").lowercased()
    let name = (scene.app?.name ?? "").lowercased()
    if privateApps.contains(where: { id.contains($0) || name.contains($0) }) { return true }
    let window = (scene.window ?? "").lowercased()
    return [
      "private browsing", "incognito", "inprivate", "privates surfen", "inkognito",
      "privates fenster",
    ]
    .contains(where: window.contains)
  }

  private static let privateApps = [
    "1password", "onepassword", "bitwarden", "lastpass", "dashlane", "keepass", "enpass",
    "nordpass",
    "protonpass", "proton pass", "strongbox", "keychainaccess", "keychain access",
    "schlüsselbund", "com.apple.passwords", "bank", "sparkasse", "wallet", "ledger", "metamask",
    "outbank", "authenticator", "authy",
  ]
}
