import AppKit
import Foundation
import Testing
import WingsuitCore

@testable import Reach

/// Real files in a home that exists only for the test.
@Suite struct FileHandsTests {
  private let home: URL
  private let hands: FileHands

  init() throws {
    home = FileManager.default.temporaryDirectory.appending(path: "home-\(UUID().uuidString)")
    let bin = home.appending(path: ".bin")
    for name in ["Downloads", "Documents", "Desktop", ".bin", "Library/Mail"] {
      try FileManager.default.createDirectory(
        at: home.appending(path: name), withIntermediateDirectories: true)
    }
    var hands = FileHands(home: home, journal: home.appending(path: ".journal/moves.json"))
    // The real Trash is nobody's place for a test.
    hands.discard = { file in
      let place = bin.appending(path: UUID().uuidString + "-" + file.lastPathComponent)
      try FileManager.default.moveItem(at: file, to: place)
      return place
    }
    self.hands = hands
  }

  private func make(_ names: String..., in folder: String = "Downloads", day: Int? = nil) throws {
    for (index, name) in names.enumerated() {
      let file = home.appending(path: "\(folder)/\(name)")
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data("\(name)".utf8).write(to: file)
      if let day {
        let date = Calendar.current.date(
          from: DateComponents(year: 2026, month: 3, day: day - index, hour: 9))!
        try FileManager.default.setAttributes(
          [.creationDate: date, .modificationDate: date], ofItemAtPath: file.path)
      }
    }
  }

  private func names(_ folder: String = "Downloads") -> [String] {
    let place = home.appending(path: folder)
    let all = FileManager.default.enumerator(
      at: place, includingPropertiesForKeys: [.isDirectoryKey])
    var found: [String] = []
    let root = FileHands.real(place) + "/"
    while let url = all?.nextObject() as? URL {
      if FileHands.isFolder(url) { continue }
      found.append(String(FileHands.real(url).dropFirst(root.count)))
    }
    return found.sorted()
  }

  /// "Sort my downloads", while something is still being downloaded, and once in German.
  @Test func whatIsStillComingStaysWhereItIs() throws {
    try make("a.jpg", "film.mp4.crdownload", "big.zip.download", "b.pdf")
    let sort = FileJob(.move, folder: "Downloads", files: ["*"], to: "{kind}")
    try Tongue.$speaksGerman.withValue(true) { _ = try hands.run(sort) }
    let place = home.appending(path: "Downloads").path
    #expect(
      try FileManager.default.contentsOfDirectory(atPath: place).sorted()
        == ["Bilder", "PDFs", "big.zip.download", "film.mp4.crdownload"])
    // Next time in English: nobody wants "Bilder" and "Images".
    try make("c.jpg")
    _ = try hands.run(sort)
    #expect(
      try FileManager.default.contentsOfDirectory(atPath: place + "/Bilder").sorted()
        == ["a.jpg", "c.jpg"])
  }

  @Test func aFolderIsSortedInOneStep() throws {
    try make("a.jpg", "b.png", "bill.pdf", "song.mp3", "setup.dmg", "notes.txt", "clip.mov")
    try make("Trip/map.pdf")
    let report = try hands.run(FileJob(.move, folder: "Downloads", files: ["*"], to: "{kind}"))
    #expect(
      names() == [
        "Documents/notes.txt", "Images/a.jpg", "Images/b.png", "Installers/setup.dmg",
        "Music/song.mp3", "PDFs/bill.pdf", "Trip/map.pdf", "Videos/clip.mov",
      ])
    #expect(report.said.hasPrefix("Moved 7 files to"))
    #expect(try hands.run(FileJob(.undo)).said == "Undone: 7 files are back where they were.")
    #expect(names().contains("a.jpg") && names().contains("Trip/map.pdf"))
    #expect(!FileManager.default.fileExists(atPath: home.path + "/Downloads/Images"))
  }

  @Test func photosAreNumberedByTheirDay() throws {
    try make("IMG_3.jpg", "IMG_1.jpg", "IMG_2.JPG", day: 20)
    try make("letter.txt")
    let report = try hands.run(
      FileJob(
        .rename, folder: "Downloads", files: ["*.{jpg,png}"], to: "Paris {n}", order: .date))
    #expect(names() == ["Paris 1.JPG", "Paris 2.jpg", "Paris 3.jpg", "letter.txt"])
    #expect(
      try String(contentsOf: home.appending(path: "Downloads/Paris 1.JPG"), encoding: .utf8)
        == "IMG_2.JPG")
    #expect(report.said == "Renamed 3 files." && report.names.first == "IMG_2.JPG → Paris 1.JPG")
    try hands.run(
      FileJob(.move, folder: "Downloads", files: ["Paris*"], to: "Photos/{year}/{month}"))
    #expect(names().contains("Photos/2026/03/Paris 2.jpg"))
  }

  @Test func partOfANameIsReplaced() throws {
    try make("Invoice March draft.pdf", "Invoice April draft.pdf", "Other.pdf")
    _ = try hands.run(
      FileJob(.rename, folder: "Downloads", files: ["*"], to: "", find: " draft"))
    #expect(names() == ["Invoice April.pdf", "Invoice March.pdf", "Other.pdf"])
  }

  /// "A" becomes "B" and "B" becomes "A", and nothing is lost on the way.
  @Test func namesCanBeSwapped() throws {
    try make("a.txt", "b.txt")
    _ = try hands.run(
      FileJob(
        .rename, folder: "Downloads",
        pairs: [.init(from: "a.txt", to: "b"), .init(from: "b.txt", to: "a")]))
    #expect(names() == ["a.txt", "b.txt"])
    #expect(
      try String(contentsOf: home.appending(path: "Downloads/a.txt"), encoding: .utf8) == "b.txt")
    _ = try hands.run(FileJob(.undo))
    #expect(
      try String(contentsOf: home.appending(path: "Downloads/a.txt"), encoding: .utf8) == "a.txt")
    // Only the size of a letter changes.
    _ = try hands.run(FileJob(.rename, folder: "Downloads", files: ["a.txt"], to: "A"))
    #expect(names() == ["A.txt", "b.txt"])
  }

  @Test func nothingIsOverwritten() throws {
    try make("plan.pdf")
    try make("plan.pdf", in: "Documents")
    _ = try hands.run(FileJob(.move, folder: "Downloads", files: ["plan.pdf"], to: "Documents"))
    #expect(names("Documents") == ["plan 2.pdf", "plan.pdf"])
    #expect(throws: DirectMoveError.self) {
      try hands.run(FileJob(.rename, folder: "Documents", files: ["*.pdf"], to: "Same"))
    }
    _ = try hands.run(FileJob(.copy, folder: "Documents", files: ["plan.pdf"], to: "Desktop"))
    #expect(names("Desktop") == ["plan.pdf"] && names("Documents").count == 2)
    _ = try hands.run(FileJob(.undo))
    #expect(names("Desktop").isEmpty)
  }

  @Test func whatGoesIntoTheTrashComesBack() throws {
    try make("a.dmg", "b.dmg", "c.txt")
    #expect(
      hands.whatGoes(FileJob(.trash, folder: "Downloads", files: ["*.dmg"]))
        == "Put 2 files into the Trash: “a.dmg”, “b.dmg”.")
    let report = try hands.run(FileJob(.trash, folder: "Downloads", files: ["*.dmg"]))
    #expect(report.said == "Put 2 files into the Trash." && names() == ["c.txt"])
    _ = try hands.run(FileJob(.undo))
    #expect(names() == ["a.dmg", "b.dmg", "c.txt"])
    #expect(throws: DirectMoveError.failed("There's nothing to undo.")) {
      try hands.run(FileJob(.undo))
    }
  }

  @Test func archives() throws {
    try make("one.txt", "two.txt")
    let report = try hands.run(
      FileJob(.zip, folder: "Downloads", files: ["*.txt"], to: "Both"))
    #expect(report.said.hasPrefix("Packed 2 files into “Both.zip”"))
    _ = try hands.run(FileJob(.unzip, folder: "Downloads", files: ["Both.zip"]))
    #expect(names().contains("Both/one.txt") && names().contains("Both/two.txt"))
    _ = try hands.run(FileJob(.undo))
    #expect(!names().contains("Both/one.txt") && names().contains("Both.zip"))
    try Data("no archive".utf8).write(to: home.appending(path: "Downloads/broken.zip"))
    #expect(throws: DirectMoveError.self) {
      try hands.run(FileJob(.unzip, folder: "Downloads", files: ["broken.zip"]))
    }
  }

  @Test func foldersAndLists() throws {
    _ = try hands.run(FileJob(.newFolder, folder: "Documents", to: "Taxes 2026"))
    #expect(FileHands.isFolder(home.appending(path: "Documents/Taxes 2026")))
    // Somebody has put something into it since: it stays.
    try make("bill.pdf", in: "Documents/Taxes 2026")
    _ = try hands.run(FileJob(.undo))
    #expect(names("Documents") == ["Taxes 2026/bill.pdf"])
    try make("a.jpg", "b.jpg", "c.pdf")
    let list = try hands.run(FileJob(.list, folder: "Downloads"))
    #expect(list.said.contains("has 3: 2 images, 1 pdfs."))
    #expect(list.rows.map(\.name) == ["a.jpg", "b.jpg", "c.pdf"])
    #expect(try hands.run(FileJob(.list, folder: "Desktop")).said == "“Desktop” is empty.")
  }

  /// What belongs to macOS, to apps or to nobody is left alone.
  @Test(arguments: [
    "/System", "/Applications", "/etc", "~/Library/Mail", "~/.ssh", "~/Library", "/", "/usr/local",
    "~/Downloads/../Library", "/Users/Shared",
  ])
  func onlyWhatIsTheirs(_ folder: String) {
    #expect(throws: DirectMoveError.self) {
      try hands.run(FileJob(.list, folder: folder))
    }
    #expect(throws: DirectMoveError.self) {
      try hands.run(FileJob(.newFolder, folder: folder, to: "x"))
    }
  }

  @Test func noWayOutThroughTheTarget() throws {
    try make("a.txt")
    for place in ["/tmp", "../../Library", "~/Library/LaunchAgents", "/Applications", "~/.zshrc"] {
      #expect(throws: DirectMoveError.self, "\(place)") {
        try hands.run(FileJob(.move, folder: "Downloads", files: ["a.txt"], to: place))
      }
    }
    // A slash in a new name isn't a way to another folder.
    _ = try hands.run(FileJob(.rename, folder: "Downloads", files: ["a.txt"], to: "../b"))
    #expect(names() == ["b.txt"])
    #expect(throws: DirectMoveError.self) {
      try hands.run(FileJob(.move, folder: "Downloads", files: ["nothing.txt"], to: "Documents"))
    }
  }

  @Test func namesKeepTheirEnding() {
    func new(_ name: String, _ file: String) -> String {
      FileHands.named(name, like: URL(filePath: "/nowhere/\(file)"))
    }
    #expect(new("Report v1.2", "a.pdf") == "Report v1.2.pdf")
    #expect(new("photo.png", "a.jpg") == "photo.png" && new("photo", "a.jpg") == "photo.jpg")
    #expect(new("notes", "README") == "notes")
    #expect(FileHands.spread("*.{jpg, png}") == ["*.jpg", "*.png"])
    #expect(
      FileHands.fill("{n}-{name}", for: URL(filePath: "/x/y.txt"), number: 7, of: 120) == "007-y")
  }
}

@Suite struct TextsTests {
  private func file(_ name: String, _ text: String) throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "texts-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appending(path: name)
    try Data(text.utf8).write(to: file)
    return file
  }

  @Test func plainTextAndPages() async throws {
    #expect(await Texts.of(try file("a.md", "# Hello\nGrüße")) == "# Hello\nGrüße")
    let page = try file(
      "a.html",
      "<html><head><title>x</title><script>evil()</script></head><body><h1>Prices</h1><p>Bread &amp; butter: 4&nbsp;€</p></body></html>"
    )
    #expect(await Texts.of(page) == "Prices\nBread & butter: 4 €")
    #expect(await Texts.of(try file("a.csv", "a,b\n1,2")) == "a,b\n1,2")
    let nothing = FileManager.default.temporaryDirectory.appending(
      path: "x-\(UUID().uuidString).bin")
    try Data([0, 1, 2, 0, 255]).write(to: nothing)
    #expect(await Texts.of(nothing) == nil)
  }

  @Test func richTextKeepsItsWords() async throws {
    let rtf = try file("a.rtf", #"{\rtf1\ansi Dear Tom,\par see you \b soon\b0 .}"#)
    #expect(await Texts.of(rtf)?.contains("see you soon.") == true)
  }

  /// A page of words drawn into a PDF or a picture, the way a printer or a scanner makes them.
  private func draw(_ lines: [String], in context: CGContext) {
    for (index, line) in lines.enumerated() {
      let text = NSAttributedString(
        string: line,
        attributes: [
          .font: NSFont.systemFont(ofSize: 28), .foregroundColor: NSColor.black,
        ])
      context.textPosition = CGPoint(x: 60, y: 700 - Double(index) * 60)
      CTLineDraw(CTLineCreateWithAttributedString(text), context)
    }
  }

  @Test func aPDFIsReadPageByPage() async throws {
    let file = try file("a.pdf", "")
    var page = CGRect(x: 0, y: 0, width: 595, height: 842)
    let context = try #require(CGContext(file as CFURL, mediaBox: &page, nil))
    for words in ["The deposit is 1,850 euros", "Pets need permission"] {
      context.beginPDFPage(nil)
      draw([words], in: context)
      context.endPDFPage()
    }
    context.closePDF()
    let text = try #require(await Texts.of(file))
    #expect(text.contains("[page 1]\nThe deposit is 1,850 euros"))
    #expect(text.contains("[page 2]\nPets need permission"))
  }

  /// No words in it at all, only a picture of some.
  @Test(.timeLimit(.minutes(1))) func aScanIsReadByLookingAtIt() async throws {
    let picture = try #require(
      CGContext(
        data: nil, width: 1190, height: 842, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    picture.setFillColor(.white)
    picture.fill(CGRect(x: 0, y: 0, width: 1190, height: 842))
    draw(["Electricity bill", "October 2026", "84.20 euros"], in: picture)
    let image = try #require(picture.makeImage())
    let png = try file("scan.png", "")
    let png2 = try #require(
      CGImageDestinationCreateWithURL(png as CFURL, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(png2, image, nil)
    #expect(CGImageDestinationFinalize(png2))
    let words = try #require(await Texts.of(png))
    #expect(words.contains("October 2026") && words.contains("84.20"))

    let scan = try file("scan.pdf", "")
    var page = CGRect(x: 0, y: 0, width: 595, height: 421)
    let context = try #require(CGContext(scan as CFURL, mediaBox: &page, nil))
    context.beginPDFPage(nil)
    context.draw(image, in: page)
    context.endPDFPage()
    context.closePDF()
    #expect(await Texts.of(scan)?.contains("October 2026") == true)
  }

  @Test func wordDocuments() async throws {
    let text = NSAttributedString(string: "Offer for a new kitchen\nAll together: 8,940 euros")
    let data = try text.data(
      from: NSRange(location: 0, length: text.length),
      documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
    let word = try file("offer.docx", "")
    try data.write(to: word)
    #expect(await Texts.of(word)?.contains("8,940 euros") == true)
  }

  @Test func whatSpotlightWritesIsRead() {
    let output =
      #"""
      Imported '/x/a.key' of type 'x' with plugIn /y.
      {
          ":MD:DeviceId" = 1;
          kMDItemTextContent = "Gr\U00fc\U00dfe \"Anna\"\nZweite Zeile \Ud83d\Ude00";
          kMDItemKind = "Something";
      }
      """#
    #expect(Texts.content(in: output) == "Grüße \"Anna\"\nZweite Zeile 😀")
    #expect(Texts.content(in: "kMDItemKind = \"x\";") == nil)
  }

  @Test func privateFilesStayPrivate() {
    let home = FileManager.default.homeDirectoryForCurrentUser
    for name in [
      ".ssh/id_rsa", "Library/Keychains/login.keychain-db", "project/.env", "Documents/server.pem",
      ".zshrc", "Library/Messages/chat.db", ".codex/auth.json",
    ] {
      #expect(Texts.isPrivate(home.appending(path: name)), "\(name)")
    }
    #expect(!Texts.isPrivate(home.appending(path: "Documents/Report.pdf")))
  }

  /// Long paragraphs, other endings and words that are put together: the place is found all the same, also for a small model.
  @Test(arguments: [
    ("What's the notice period?", "The notice period is three months."),
    ("Kündigungsfrist", "Die Frist für eine Kündigung beträgt drei Monate."),
    ("wie hoch ist die Kaution", "Die Kautionssumme beträgt 900 Euro."),
    ("prices for children", "Priced at 4 euros for every child."),
  ])
  func onePlaceInALongText(_ question: String, _ answer: String) {
    let page = (1...400).map { "Sentence \($0) says nothing that anybody needs to know. " }
    let text = page[..<300].joined() + answer + " " + page[300...].joined()
    let cut = Excerpt.of(text, about: question, part: nil, most: 2600).text
    #expect(cut.contains(answer) && cut.count <= 2600, "\(cut.count)")
    let ends = Excerpt.ends(of: text, most: 2600)
    #expect(ends.count <= 2600 && ends.hasPrefix("Sentence 1 ") && ends.contains("Sentence 400"))
  }

  @Test func aLongTextIsCutToWhatSomebodyWantsToKnow() {
    let filler = (1...3000).map { "Line \($0) is about nothing much at all." }
    var lines = filler
    lines[2400] = "The deposit is 1,200 euros and is due in March."
    let text = lines.joined(separator: "\n")
    let found = Excerpt.of(text, about: "how high is the deposit?", part: nil)
    #expect(found.text.contains("The deposit is 1,200 euros") && found.text.count <= Excerpt.most)
    #expect(found.note?.contains("places about it") == true)
    let second = Excerpt.of(text, about: nil, part: 2)
    #expect(
      second.note?.hasPrefix("This is part 2 of") == true && !second.text.hasPrefix("Line 1 "))
    #expect(Excerpt.of("short", about: "x", part: nil).text == "short")
    let last = Excerpt.of(text, about: nil, part: 99)
    #expect(last.text.hasSuffix("Line 3000 is about nothing much at all."))
  }
}

/// Asked in German, answered in German, also without a model.
@Suite struct GermanWordsTests {
  @Test func filesAndSwitchesSpeakGerman() throws {
    try Tongue.$speaksGerman.withValue(true) {
      let home = FileManager.default.temporaryDirectory.appending(path: "home-\(UUID().uuidString)")
      let place = home.appending(path: "Downloads")
      try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
      for name in ["a.jpg", "b.jpg"] { try Data().write(to: place.appending(path: name)) }
      let hands = FileHands(home: home, journal: home.appending(path: "j/moves.json"))
      #expect(
        try hands.run(FileJob(.rename, folder: "Downloads", files: ["*"], to: "Rom {n}")).said
          == "2 Dateien umbenannt.")
      #expect(
        try hands.run(FileJob(.undo)).said
          == "Rückgängig gemacht: 2 Dateien sind wieder, wo sie waren.")
      #expect(
        try hands.run(FileJob(.move, folder: "Downloads", files: ["*"], to: "Bilder 2026")).said
          == "2 Dateien verschoben nach „Bilder 2026“.")
      #expect(Appointments.duration(90) == "1 Minute 30 Sekunden")
      #expect(Appointments.duration(7200) == "2 Stunden")
      #expect(
        SongStarter.Song(name: "Wildberry", artist: "Nina").said == "Es läuft Wildberry von Nina.")
    }
    #expect(Appointments.duration(3660) == "1 hour 1 minute")
  }
}
