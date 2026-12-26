import AppKit
import WingsuitCore

/// Asks apps that understand AppleScript. macOS lets the user decide once for each app.
@MainActor
enum Scripts {
  /// A text inside a script. Only what's in quotes ever comes from outside.
  nonisolated static func quoted(_ text: String) -> String {
    let plain = text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
    return "\""
      + String(String.UnicodeScalarView(plain)).replacing("\\", with: "\\\\").replacing(
        "\"", with: "\\\"") + "\""
  }

  @discardableResult
  static func run(_ source: String, app name: String) throws -> NSAppleEventDescriptor {
    var problem: NSDictionary?
    guard let result = NSAppleScript(source: source)?.executeAndReturnError(&problem),
      problem == nil
    else {
      if problem?[NSAppleScript.errorNumber] as? Int == -1743 {
        throw DirectMoveError.needsPermission(
          task:
            "macOS doesn't let \(AppIdentity.name) control \(name) yet. Switch it on in System Settings, Privacy & Security, Automation."
        )
      }
      throw DirectMoveError.failed("\(name) didn't do that.")
    }
    return result
  }
}

extension NSAppleEventDescriptor {
  /// A list of lists of texts, such as the names of all tabs of all windows.
  var texts: [[String]] {
    guard numberOfItems > 0 else { return [] }
    return (1...numberOfItems).map { index in
      guard let inner = atIndex(index) else { return [] }
      guard inner.numberOfItems > 0 else { return inner.stringValue.map { [$0] } ?? [] }
      return (1...inner.numberOfItems).map { inner.atIndex($0)?.stringValue ?? "" }
    }
  }
}

/// The tabs of every browser window, also those on other desktops.
@MainActor
enum BrowserTabs {
  struct Tab: Hashable, Sendable {
    var browser: String
    var name: String
    var window: Int
    var index: Int
  }

  nonisolated private static let titles: [String: String] = [
    "com.apple.Safari": "name", "com.google.Chrome": "title", "com.brave.Browser": "title",
    "com.microsoft.edgemac": "title", "com.vivaldi.Vivaldi": "title",
  ]

  static func all() throws -> [Tab] {
    var tabs: [Tab] = []
    var refusal: (any Error)?
    for (id, title) in titles.sorted(by: { $0.key < $1.key }) {
      guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first
      else {
        continue
      }
      do {
        let names = try Scripts.run(
          "tell application id \"\(id)\" to get \(title) of tabs of windows",
          app: app.localizedName ?? "the browser"
        ).texts
        for (window, list) in names.enumerated() {
          for (index, name) in list.enumerated() {
            tabs.append(Tab(browser: id, name: name, window: window + 1, index: index + 1))
          }
        }
      } catch { refusal = error }
    }
    if tabs.isEmpty, let refusal { throw refusal }
    return tabs
  }

  static func show(_ tab: Tab) throws {
    let choose =
      tab.browser == "com.apple.Safari"
      ? "set current tab of window \(tab.window) to tab \(tab.index) of window \(tab.window)"
      : "set active tab index of window \(tab.window) to \(tab.index)"
    try Scripts.run(
      """
      tell application id "\(tab.browser)"
        \(choose)
        set index of window \(tab.window) to 1
        activate
      end tell
      """, app: "the browser")
  }
}
