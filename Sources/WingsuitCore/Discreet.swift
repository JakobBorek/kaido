import Foundation

/// What nobody looks into who hasn't been told to: password managers, macOS' own windows for passwords, and private windows of a browser.
/// On the screen they're the user's own business. What's behind it is only looked for by the app, so it stays away from these.
public enum Discreet {
  private static let apps = [
    "com.1password.", "com.agilebits.", "com.bitwarden.", "com.lastpass.", "com.dashlane.",
    "com.keepersecurity.", "com.callpod.keepermac", "org.keepassxc.", "com.nordpass.",
    "com.nordsec.nordpass",
    "me.proton.pass", "com.markmcguill.strongbox", "in.sinew.enpass", "com.sinew.enpass",
    "com.roboform.", "com.siber.gsync", "com.apple.passwords", "com.apple.keychainaccess",
    "com.apple.securityagent", "com.apple.localauthentication", "com.apple.loginwindow",
    "com.apple.systempreferences.passwords", "org.torproject.",
  ]
  private static let names = [
    "private browsing", "privates surfen", "privater modus", "privates fenster", "private window",
    "incognito", "inkognito", "inprivate", "navigation privée", "navegación privada",
    "navegação privada", "navigazione privata",
  ]

  public static func leavesOut(app bundleID: String?, title: String) -> Bool {
    let id = bundleID?.lowercased() ?? ""
    if apps.contains(where: id.hasPrefix) { return true }
    let title = title.lowercased()
    return names.contains(where: title.contains) && Browsers.isOne(id)
  }
}
