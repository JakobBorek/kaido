import Foundation

/// Where things are in an app, as they were found in earlier tasks: "Data abroad" is behind "Travel". Nobody has to look behind every tab
/// again, and a small model needn't guess.
///
/// Only the names of controls are kept, and only for doors that stay where they are when they're opened: tabs, and rows of a sidebar.
public enum AppPlaces {
  /// A tab or a row of a sidebar, and the names of the controls behind it.
  public struct Door: Sendable, Hashable {
    public var name: String
    public var behind: [String]
    public init(name: String, behind: [String]) { (self.name, self.behind) = (name, behind) }
  }

  private static let doors: Set = [
    "Button", "RadioButton", "Row", "Cell", "Link", "Tab", "MenuButton",
  ]
  private static let controls: Set = [
    "Button", "CheckBox", "Switch", "Slider", "PopUpButton", "TextField", "TextArea", "SearchField",
    "ComboBox", "RadioButton", "MenuButton",
  ]
  static let perDoor = 10
  static let length = 900

  /// Web pages belong to their site, in whatever browser they are.
  public static func key(_ screen: AXSnapshot) -> String {
    screen.url.flatMap { URLComponents(string: $0)?.host } ?? screen.app.bundleID ?? screen.app.name
  }

  /// A control, and not somebody's mail or file.
  static func isName(_ label: String) -> Bool {
    (2...40).contains(label.count) && !label.contains(",") && !label.contains("@")
      && label.contains(where: \.isLetter) && label.count(where: \.isNumber) < 3
  }

  private static func name(_ element: AXElement) -> String {
    element.label.isEmpty ? element.placeholder ?? "" : element.label
  }

  /// What could lead somewhere else on this screen, for somebody who hasn't looked yet.
  public static func doorNames(on screen: AXSnapshot) -> [String] {
    var names: [String] = []
    for element in screen.elements where doors.contains(element.role) && element.isPressable {
      if isName(element.label), !names.contains(element.label) { names.append(element.label) }
    }
    return Array(names.prefix(16))
  }

  /// What showed up when `door` was pressed. Nil when it isn't one.
  public static func behind(_ door: AXElement, before: AXSnapshot, after: AXSnapshot) -> [String]? {
    guard doors.contains(door.role), isName(door.label), key(before) == key(after),
      after.elements.contains(where: { $0.role == door.role && $0.label == door.label })
    else { return nil }
    let old = Set(before.elements.map(name))
    var names: [String] = []
    for element in after.elements where controls.contains(element.role) && !element.isSecure {
      let name = name(element)
      if isName(name), name != door.label, !old.contains(name), !names.contains(name) {
        names.append(name)
      }
    }
    return names.isEmpty ? nil : Array(names.prefix(perDoor + 4))
  }

  /// One line for the model about the doors that can be seen right now, at most `most` of them, without what's open anyway. `known` begins
  /// with those that fit what the user wants. The trained model has learned this form (`recall` in research/tune/make_examples.py).
  public static func line(_ known: [Door], on screen: AXSnapshot, most: Int) -> String? {
    guard !known.isEmpty else { return nil }
    let here = Set(screen.elements.map(name))
    let open = Set(screen.elements.filter { doors.contains($0.role) }.map(\.label))
    var (parts, length) = ([String](), 0)
    for door in known where open.contains(door.name) && parts.count < most {
      let hidden = door.behind.filter { !here.contains($0) }.prefix(perDoor).map(plain)
      guard !hidden.isEmpty else { continue }
      let part = "\"\(plain(door.name))\" has \(hidden.joined(separator: ", "))"
      guard length + part.count < Self.length else { continue }
      parts.append(part)
      length += part.count
    }
    return parts.isEmpty ? nil : "seen in this app before: " + parts.joined(separator: "; ")
  }

  /// On one line and without what separates one name from the next.
  private static func plain(_ name: String) -> String {
    name.split { $0.isWhitespace || $0.isNewline || "\";\\".contains($0) }.joined(separator: " ")
  }
}
