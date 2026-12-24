import AppKit
import Testing
import WingsuitCore

@testable import OverlayA

private func letters(_ text: String, _ style: Lettering.Style = .note, in space: CGSize? = nil)
  -> Lettering
{
  Lettering(
    text, style: style, id: "t", fitting: space ?? CGSize(width: 1400, height: 850), scale: 2)
}

@MainActor
@Suite struct TextTests {
  @Test func notesAreWrittenInCaveat() {
    #expect(DesignTokens.Fonts.handwriting(size: 22).familyName == "Caveat")
    let note = letters("Click here")
    #expect(note.lines.count == 1)
    #expect(note.lines[0].stops.count == "Click here".count + 1)
    #expect(note.lines[0].stops.last == 1)
    #expect(zip(note.lines[0].stops, note.lines[0].stops.dropFirst()).allSatisfy { $0 <= $1 })
  }

  @Test func lettersJitterButAlwaysTheSameWay() {
    let (a, b) = (letters("Same note"), letters("Same note"))
    #expect(a.lines[0].outline == b.lines[0].outline)
    let other = Lettering(
      "Same note", style: .note, id: "other", fitting: CGSize(width: 1400, height: 850), scale: 2)
    #expect(a.lines[0].outline != other.lines[0].outline)
  }

  @Test func linesAreBalanced() {
    let note = letters(
      "Paste the numbers in the second column and leave the first one as it is now")
    #expect(note.lines.count > 1)
    let widths = note.lines.map(\.area.width)
    #expect((widths.min() ?? 0) > (widths.max() ?? 0) * 0.55)
  }

  @Test func emptyLinesStayEmpty() {
    let note = letters("One\nTwo\n\nThree")
    #expect(note.lines.count == 4)
    #expect(note.lines[2].outline.isEmpty)
    #expect(!note.lines[3].outline.isEmpty)
  }

  @Test func emojiArePictures() {
    let note = letters("Done 🎉")
    #expect(note.lines[0].pictures.count == 1)
    #expect((note.lines[0].pictures.first?.frame.width ?? 0) > 10)
  }

  @Test(arguments: [
    String(repeating: "word ", count: 900), String(repeating: "x", count: 3000), "",
    "\n\n\n", "🎉", "ﬁancée — naïve Übergröße",
  ])
  func everythingFits(_ text: String) {
    let space = CGSize(width: 780, height: 500)
    let note = letters(text, in: space)
    #expect(note.size.width <= space.width && note.size.height <= space.height + 1)
  }

  // MARK: Places

  private let screen = CGRect(x: 8, y: 46, width: 1496, height: 854)

  @Test func textNeverLeavesTheScreen() {
    var hand = Hand("place")
    for _ in 0..<500 {
      let size = CGSize(width: hand.value(in: 20...500), height: hand.value(in: 20...300))
      let wanted = CGPoint(x: hand.value(in: -300...1900), y: hand.value(in: -300...1300))
      let blocks = (0..<6).map { _ in
        CGRect(
          x: hand.value(in: 0...1400), y: hand.value(in: 0...900), width: hand.value(in: 10...300),
          height: hand.value(in: 10...200))
      }
      let origin = Placement.origin(for: size, near: wanted, in: screen, avoiding: blocks)
      #expect(screen.insetBy(dx: -0.01, dy: -0.01).contains(CGRect(origin: origin, size: size)))
    }
  }

  @Test func textMovesOffItsTargetButNotFar() {
    let target = CGRect(x: 400, y: 300, width: 120, height: 40)
    let size = CGSize(width: 200, height: 40)
    let wanted = CGPoint(x: 420, y: 310)
    let origin = Placement.origin(for: size, near: wanted, in: screen, avoiding: [target])
    #expect(!CGRect(origin: origin, size: size).insetBy(dx: 0.1, dy: 0.1).intersects(target))
    #expect(origin.distance(to: wanted) < 60)
    let free = CGPoint(x: 900, y: 600)
    #expect(Placement.origin(for: size, near: free, in: screen, avoiding: [target]) == free)
  }

  @Test func captionsNeverCoverTheirTarget() {
    let size = CGSize(width: 320, height: 90)
    for target in [
      CGRect(x: 700, y: 400, width: 80, height: 30), CGRect(x: 0, y: 0, width: 60, height: 24),
      CGRect(x: 1450, y: 940, width: 60, height: 40), CGRect(x: 20, y: 860, width: 600, height: 40),
      CGRect(x: 0, y: 40, width: 1100, height: 900),
    ] {
      let origin = Placement.caption(size: size, about: target, in: screen, avoiding: [])
      let frame = CGRect(origin: origin, size: size)
      #expect(!frame.intersects(target))
      #expect(screen.contains(frame))
    }
  }

  @Test func typedTextShowsItsEnd() {
    #expect(TypingFace.tail(of: "short") == "short")
    #expect(TypingFace.tail(of: "one\ntwo\t") == "one⏎two⇥")
    let long = TypingFace.tail(of: String(repeating: "a", count: 40) + "end")
    #expect(long.count == 24 && long.hasPrefix("…") && long.hasSuffix("end"))
  }
}
