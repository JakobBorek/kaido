import Testing
import WingsuitCore

@Suite struct PictureTests {
  @Test func shapesGradientsAndTextAreFine() {
    let svg =
      ##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 9 9"><defs><filter id="b"/></defs><path d="M0 0Q4 9 9 0" fill="url(#g)" filter='url(#b)'/><use href="#p"/><text>Turn it on = now</text></svg>"##
    #expect(PictureRequest(name: "x", svg: svg).problem == nil)
  }

  @Test(arguments: [
    #"<script>alert(1)</script>"#, #"<image href="file:///etc/passwd"/>"#,
    #"<use href="http://example.com/a.svg#b"/>"#, #"<rect fill="url(http://example.com/x)"/>"#,
    #"<foreignObject/>"#, #"<rect onload="x()"/>"#, #"<a xlink:href='https://example.com'>x</a>"#,
  ])
  func nothingIsLoadedOrRun(_ part: String) {
    #expect(PictureRequest(name: "x", svg: "<svg viewBox='0 0 1 1'>\(part)</svg>").problem != nil)
  }

  @Test func halfAPictureIsRefused() {
    #expect(PictureRequest(name: "x", svg: "<svg viewBox='0 0 1 1'><path").problem != nil)
    #expect(PictureRequest(name: "x", svg: "<svg></svg>").problem?.contains("viewBox") == true)
    #expect(
      PictureRequest(name: "x", svg: "<!DOCTYPE svg><svg viewBox='0 0 1 1'></svg>").problem != nil)
  }
}
