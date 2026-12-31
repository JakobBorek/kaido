import Testing
import WingsuitCore

@Suite struct DiscreetTests {
  @Test(arguments: [
    ("com.1password.1password", "1Password"), ("com.apple.Passwords", "Passwords"),
    ("com.apple.keychainaccess", "login"), ("com.bitwarden.desktop", ""),
    ("com.apple.Safari", "Private Browsing — Bank"),
    ("com.google.Chrome", "Search - Google Chrome (Incognito)"),
    ("org.mozilla.firefox", "Mozilla Firefox Private Browsing"),
    ("com.google.Chrome", "Neuer Tab (Inkognito)"),
  ])
  func nobodyLooksInto(_ app: String, _ title: String) {
    #expect(Discreet.leavesOut(app: app, title: title))
  }

  @Test(arguments: [
    ("com.apple.Safari", "Usage"), ("com.apple.TextEdit", "incognito.txt"), ("com.apple.Notes", ""),
    ("com.anthropic.claudefordesktop", "Claude"),
  ])
  func everythingElseMayBeSeen(_ app: String, _ title: String) {
    #expect(!Discreet.leavesOut(app: app, title: title))
  }

  @Test func whatIsElsewhereIsToldInOneLine() {
    let around = Elsewhere(
      desktops: 3, current: 1,
      windows: [
        .init(app: "Claude", title: "Usage", desktop: 2),
        .init(app: "Notes", title: "x", isBehind: true),
        .init(app: "Mail", title: "y", display: 1),
        .init(app: "Music", title: "z", isMinimized: true),
        .init(app: "Keynote", title: "full"),
      ])
    #expect(
      around.line
        == "3 desktops, this is 1; open elsewhere: Claude (desktop 2), Notes (behind others), Mail (display 1), Music (minimized), Keynote (full screen)"
    )
  }
}
