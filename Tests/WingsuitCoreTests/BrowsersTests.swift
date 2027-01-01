import Testing

@testable import WingsuitCore

@Suite struct BrowsersTests {
  /// Whoever uses a browser that isn't on any list had the words searched for on the page instead of the web.
  @Test func theOneThatOpensLinksIsOneToo() {
    #expect(Browsers.isOne("com.apple.Safari") && Browsers.isOne("org.torproject.torbrowser"))
    #expect(!Browsers.isOne("com.example.Unheard") && !Browsers.isOne(nil) && !Browsers.isOne(""))
    Browsers.note(["com.example.Unheard"])
    #expect(Browsers.isOne("com.example.unheard") && !Browsers.isOne("com.apple.Terminal"))
  }

  /// Private windows stay private in every browser.
  @Test func privateWindowsStayPrivate() {
    Browsers.note(["com.example.Another"])
    #expect(Discreet.leavesOut(app: "com.example.Another", title: "Private Browsing"))
    #expect(Discreet.leavesOut(app: "org.torproject.torbrowser", title: "News"))
    #expect(!Discreet.leavesOut(app: "com.example.Another", title: "News"))
  }
}
