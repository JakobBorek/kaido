import Foundation
import Testing
import WingsuitCore

/// Saturday, 26 December 2026, at noon.
private let noon = Calendar.current.date(
  from: DateComponents(year: 2026, month: 12, day: 26, hour: 12))!

struct MomentsTests {
  /// Every way of saying when that Holo has learned (`research/tune/errands.py`). The model only repeats it, and the app has to read it.
  @Test func everyTimeInTheLessonsIsRead() throws {
    let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .appending(path: "Fixtures/Whens.tsv")
    let whens = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(
      String.init)
    #expect(whens.count > 800)
    // "Today at 9" is over at noon. In the early morning everything is still to come.
    let dawn = try #require(
      Calendar.current.date(
        from: DateComponents(year: 2026, month: 12, day: 26, hour: 0, minute: 5)))
    let lost = whens.filter { Moments.read($0, now: dawn) == nil }
    #expect(lost.isEmpty, "\(lost.prefix(20))")
  }

  @Test(arguments: [
    ("tomorrow at 8", "2026-12-27T08:00"), ("Friday at 1", "2027-01-01T13:00"),
    ("Freitag um 13 Uhr", "2027-01-01T13:00"), ("morgen 8", "2026-12-27T08:00"),
    ("next Tuesday at 2 pm", "2026-12-29T14:00"), ("um halb acht", "2026-12-26T19:30"),
    ("nächsten Mittwoch um 19 Uhr 30", "2026-12-30T19:30"),
    ("the day after tomorrow at 11", "2026-12-28T11:00"), ("tomorrow", "2026-12-27"),
    ("in 20 minutes", "2026-12-26T12:20"), ("in drei Tagen", "2026-12-29"),
    ("tonight", "2026-12-26T20:00"), ("jeden Montag um 8", "2026-12-28T08:00"),
  ])
  func timesTheWayPeopleSayThem(_ words: String, _ time: String) {
    #expect(Moments.read(words, now: noon)?.time.written == time, "\(words)")
  }

  @Test(arguments: ["", "soon", "when I'm home", "tomorrow or so", "8 apples", "Anna"])
  func otherWordsAreNoTime(_ words: String) {
    #expect(Moments.read(words, now: noon) == nil, "\(words)")
  }

  @Test(arguments: [
    ("4 pm", "16:00"), ("to 4", "16:00"), ("at half past three", "15:30"), ("auf 9 Uhr", "09:00"),
    ("Friday", "2027-01-01"), ("auf morgen", "2026-12-27"), ("Friday at 4", "2027-01-01T16:00"),
    ("am Montag um 10", "2026-12-28T10:00"),
  ])
  func whereItsMovedTo(_ words: String, _ written: String) throws {
    let target = try #require(Moments.target(words, now: noon), "\(words)")
    #expect(target.written == written)
    #expect(PlanTime(written: written)?.isOnlyTime == target.isOnlyTime)
  }

  @Test func fromWhichDayToWhich() {
    func days(_ text: String) -> String {
      let (start, end) = Moments.days(text, now: noon)
      return "\(start.written) \(end.written)"
    }
    #expect(days("today") == "2026-12-26 2026-12-26" && days("") == "2026-12-26 2026-12-26")
    #expect(days("on Monday") == "2026-12-28 2026-12-28")
    // A Saturday: this week ends tomorrow.
    #expect(days("this week") == "2026-12-26 2026-12-27")
    #expect(days("nächste Woche") == "2026-12-28 2027-01-03")
  }

  @Test func whichFilesAWordMeans() {
    #expect(FileWords.patterns("the photos") == FileWords.patterns("Bilder"))
    #expect(FileWords.patterns("installers") == ["*.{dmg,pkg}"])
    #expect(FileWords.patterns("all my files") == ["*"] && FileWords.patterns("alles") == ["*"])
    #expect(FileWords.patterns("invoices") == nil)
    // What no pattern can tell apart must never become all of them.
    for vague in [
      "old", "the old ones", "alte Dateien", "the big files", "everything except PDFs", "",
    ] {
      #expect(FileWords.patterns(vague, isLoose: true) == nil, "\(vague)")
    }
    #expect(FileWords.patterns("invoices", isLoose: true) == ["*invoice*"])
    #expect(FileWords.folder("my downloads folder") == "Downloads")
    #expect(FileWords.folder("auf dem Schreibtisch") == "Desktop")
    #expect(FileWords.folder("the folder with the bills") == nil)
  }
}
