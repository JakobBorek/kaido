import Foundation

/// What the commands for the clipboard are called in menus and on buttons.
public enum ClipboardWords {
  public static func pastes(_ label: String) -> Bool {
    [
      "paste", "paste and match style", "paste as plain text", "paste without formatting",
      "paste special", "einsetzen", "einfügen", "einsetzen und stil anpassen",
    ].contains(plain(label))
  }

  public static func copies(_ label: String) -> Bool {
    ["copy", "cut", "kopieren", "ausschneiden"].contains(plain(label))
  }

  private static func plain(_ label: String) -> String {
    label.lowercased().trimmingCharacters(
      in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".…")))
  }
}
