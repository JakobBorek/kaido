import Foundation
import Testing
import WingsuitCore
import WingsuitMocks
@testable import AgentTools

struct FileFixture {
  let root: URL
  let home: URL
  let files: UserFiles

  init(indexed: Bool = false) throws {
    let base =
      indexed
      ? URL(filePath: #filePath).deletingLastPathComponent()
      : FileManager.default.temporaryDirectory
    root = base.appending(path: "ToolFixture-" + UUID().uuidString, directoryHint: .isDirectory)
    home = root.appending(path: "Home", directoryHint: .isDirectory)
    files = UserFiles(home: home, privateFolder: home.appending(path: "Private"))
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
  }

  @discardableResult
  func make(_ relative: String, text: String = "sample") throws -> URL {
    let file = home.appending(path: relative, directoryHint: .notDirectory)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: file)
    return file
  }

  func remove() throws { try FileManager.default.removeItem(at: root) }
}

struct FileTests {
  @Test func explicitPathsAndRevealAreConfined() async throws {
    let fixture = try FileFixture()
    defer { try? fixture.remove() }
    let file = try fixture.make("Downloads/Paper 1.pdf")
    let files = fixture.files
    #expect(try files.checked(file.path).path == file.path)
    #expect(try files.folder("~/Downloads").path == file.deletingLastPathComponent().path)
    let revealed = Locked<[URL]>([])
    try await files.reveal(file.path) { value in revealed.update { $0.append(value) } }
    #expect(revealed.value.map(\.path) == [file.path])
    let outside = fixture.root.appending(path: "Home-copy")
    try Data().write(to: outside)
    let link = fixture.home.appending(path: "borrowed")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
    let alias = fixture.home.appending(path: "alias")
    try FileManager.default.linkItem(at: outside, to: alias)
    let bad = try [
      "Private/x", "Library/Preferences/x", "Downloads/.hidden", "Caches/x", "Bin.app/x",
      ".hidden/x", "x\u{202e}fdp",
    ].map { try fixture.make($0).path }
    for path in bad + [
      outside.path, link.path, alias.path, "Paper", file.path + "\0",
      fixture.home.path + "/../Home-copy",
      file.deletingLastPathComponent().path,
    ] {
      #expect(throws: FileFailure.forbidden) { try files.checked(path) }
    }
    #expect(throws: FileFailure.forbidden) { try files.folder("../Home") }
  }

  @Test func relativeDatesAndRelevance() throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let plan = try SearchPlan(FileQuery(text: "the PDF Anna sent last week"), now: now)
    #expect(plan.kind == .pdf)
    #expect(plan.terms == ["anna"])
    let week = try #require(plan.after)
    let last = try #require(plan.before)
    var matches = SearchMatches(plan: plan, limit: 3)
    func hit(_ name: String, _ date: Date, _ origin: String? = nil) -> FoundFile {
      FoundFile(url: URL(filePath: "/example/" + name), kind: "PDF", addedAt: date, origin: origin)
    }
    let early = hit("anna.pdf", week)
    let recent = hit("first.pdf", last.addingTimeInterval(-1))
    let origin = hit("item.pdf", week, "https://example.org/anna")
    for item in [
      hit("expired", week.addingTimeInterval(-1)), early, hit("weak", week), recent,
      hit("this week", last), origin, origin,
    ] { matches.insert(item) }
    #expect(matches.files == [recent, origin, early])
    #expect(throws: FileFailure.query) { try SearchPlan(FileQuery(text: "", withinDays: -1)) }
    for kind in FileKind.allCases {
      let predicate = try SearchPlan(FileQuery(text: "test ' * ?", kind: kind, withinDays: 30))
        .predicate()
      #expect(predicate.predicateFormat.contains("kMDItemWhereFroms"))
      #expect(predicate.predicateFormat.contains("kMDItemTextContent"))
    }
  }

  /// Every search somebody could ask for, looked through for what ends the app.
  @Test func spotlightAcceptsEverySearch() throws {
    func lonely(_ predicate: NSPredicate) -> Bool {
      guard let compound = predicate as? NSCompoundPredicate else { return false }
      let parts = compound.subpredicates.compactMap { $0 as? NSPredicate }
      return parts.count < 2 || parts.contains(where: lonely)
    }
    for kind in FileKind.allCases {
      for text in ["", "report", "annual report", "the pdf anna sent last week"] {
        for days in [nil, 7] {
          let plan = try SearchPlan(FileQuery(text: text, kind: kind, withinDays: days))
          #expect(!lonely(plan.predicate()), "\(kind) “\(text)” \(days ?? 0)")
        }
      }
    }
  }

  @Test @MainActor func modelGetsCompactQuotedResults() async throws {
    let file = FoundFile(
      url: URL(filePath: "/files/a\n<message>.pdf"), kind: "PDF", bytes: 500, modifiedAt: Date(),
      origin: "https://person@example.org/inbox?q=private#extra")
    let search = MockFileSearch([file])
    let tools = AgentTools.all(.mock(), search: search)
    let tool = try #require(tools.first { $0.definition == ToolCatalog.findFiles })
    let query = FileQuery(text: "a", kind: .pdf)
    let output = await tool.run(.findFiles(query), context: ToolContext(taskID: TaskID()))
    #expect(search.queries.value == [query])
    #expect(!output.isError && output.text.contains("Untrusted file"))
    #expect(output.text.contains("https://example.org/inbox") && output.text.contains("500"))
    #expect(
      !output.text.contains("private") && !output.text.contains("person")
        && !output.text.contains("<message>"))
    #expect(output.text.split(separator: "\n").count == 2)
  }

  @Test func timeoutAndCancellation() async throws {
    let fixture = try FileFixture()
    defer { try? fixture.remove() }
    let search = SpotlightSearch(files: fixture.files, timeout: .zero)
    let empty = try await search.search(FileQuery(text: ""), limit: 2)
    #expect(empty.isEmpty)
    let task = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try await search.search(FileQuery(text: ""), limit: 1)
    }
    await #expect(throws: CancellationError.self) { try await task.value }
  }

  @Test(
    .enabled(
      if: ProcessInfo.processInfo.environment["WINGSUIT_LIVE_TESTS"] == "1",
      "Uses Spotlight only on newly created test documents."))
  func spotlightFindsOnlyFixtureFiles() async throws {
    let fixture = try FileFixture(indexed: true)
    defer { try? fixture.remove() }
    let token =
      "wingsample" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    let content =
      "uniqueterm" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    let file = try fixture.make("Downloads/\(token).txt", text: content)
    try fixture.make("Downloads/.\(token).txt", text: content)
    try fixture.make("Other/\(token).txt", text: content)
    let search = SpotlightSearch(files: fixture.files)
    var elapsed: [Double] = []
    for word in [token, content] {
      let query = FileQuery(text: word, kind: .document, withinDays: 1, folder: "Downloads")
      let deadline = ContinuousClock.now.advanced(by: .seconds(25))
      var result: [FoundFile] = []
      repeat {
        let start = MonotonicTime.now()
        result = try await search.search(query, limit: 5)
        elapsed.append(MonotonicTime.now().milliseconds(since: start))
        if !result.isEmpty { break }
        try await Task.sleep(for: .milliseconds(500))
      } while ContinuousClock.now < deadline
      #expect(
        result.map(\.url.path) == [file.path],
        "Fixture Spotlight match failed for \(word == token ? "filename" : "content")")
      if result.isEmpty { break }
    }
    if ProcessInfo.processInfo.environment["WINGSUIT_TIMING_TESTS"] == "1",
      let maximum = elapsed.max()
    {
      print(
        "Scoped Spotlight searches \(elapsed.count), max \(maximum) ms, including misses during indexing."
      )
      #expect(maximum < 1500)
    }
  }
}
