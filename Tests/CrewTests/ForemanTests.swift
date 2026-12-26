import Foundation
import Testing
import WingsuitCore

@testable import Crew

/// The whole way from an order to the finished thing, with real Git and pretended workers.
@Suite(.timeLimit(.minutes(1))) struct ForemanTests {
  private let home = FileManager.default.temporaryDirectory.appending(
    path: "crew-tests-\(UUID().uuidString)")
  private let toolbox = Toolbox(path: "/usr/bin:/bin:/usr/sbin:/sbin")

  private func foreman(
    _ crew: FakeCrew, _ owner: FakeOwner = FakeOwner(),
    show: @escaping @Sendable (URL) async -> Void = { _ in },
    adjust: (inout Foreman.Limits) -> Void = { _ in }
  ) -> Foreman {
    var limits = Foreman.Limits()
    (limits.hands, limits.look, limits.rest) = (2, .milliseconds(20), .milliseconds(40))
    limits.patience = .seconds(20)
    adjust(&limits)
    let (home, toolbox) = (home, toolbox)
    return Foreman(
      store: ProjectStore(home: home.appending(path: "store")), limits: limits,
      place: { home.appending(path: "made") }, owner: owner, show: show
    ) { Foreman.Parts(toolbox: toolbox, crew: crew, camera: FakeCamera()) }
  }

  private func end(
    _ foreman: Foreman, _ id: UUID, at location: SourceLocation = #_sourceLocation
  ) async -> CodingProject? {
    let limit = ContinuousClock.now + .seconds(90)
    while ContinuousClock.now < limit {
      if let project = await foreman.projects().first(where: { $0.id == id }), project.phase.isOver
      {
        return project
      }
      try? await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("It never ended.", sourceLocation: location)
    return nil
  }

  private func git(_ arguments: String..., in folder: String) async throws -> String {
    try await Shell.run("/usr/bin/git", arguments, in: URL(filePath: folder)).output
  }

  private static let plan = #"""
    Here's the plan:
    {"title": "Bakery page", "decisions": ["Warm colours"], "items": [
      {"id": "skeleton", "title": "Set up the page", "brief": "index.html", "after": []},
      {"id": "x", "title": "Opening hours", "brief": "hours", "after": ["skeleton"]},
      {"id": "y", "title": "Price list", "brief": "prices", "after": ["skeleton"]}],
     "setup": [], "checks": ["test -f index.html && test -f hours.txt && test -f prices.txt"],
     "show": {"start": null, "url": null, "page": "index.html"}, "howToStart": "open index.html"}
    """#

  /// Two who work at the same time wait for each other, or on a busy Mac one is done before the other has begun.
  private static func meet(_ here: Note<Int>, _ count: Int = 2) async throws {
    here.change { $0 += 1 }
    let end = ContinuousClock.now + .seconds(20)
    while here.value < count, ContinuousClock.now < end {
      try await Task.sleep(for: .milliseconds(5))
    }
    try await Task.sleep(for: .milliseconds(60))
  }

  @Test func fromTheOrderToTheFinishedThing() async throws {
    let both = Note(0)
    let crew = FakeCrew { call in
      let job = call.job
      if job.isPlan { return Self.plan }
      if job.isReview { return good }
      if job.isReport { return report }
      switch job.title {
      case "Set up the page": job.write("index.html", "<h1>Bakery</h1>")
      case "Opening hours":
        #expect(job.read("index.html") != nil, "it begins with what the first one made")
        job.write("hours.txt", "7 to 18")
      default: job.write("prices.txt", "Bread 4 €")
      }
      if job.title != "Set up the page" { try await Self.meet(both) }
      return "All done!\n\(done)"
    }
    let owner = FakeOwner()
    let foreman = foreman(crew, owner)
    let ordered = try await foreman.start(
      CodingOrder(goal: "Build me a website for my bakery with opening hours and prices"))
    #expect(
      ordered.folder.hasSuffix("made/bakery-website"))
    let project = try #require(await end(foreman, ordered.id))
    #expect(project.phase == .done && project.title == "Bakery page")
    #expect(project.items.allSatisfy { $0.state == .done } && project.openPoints.isEmpty)
    #expect(crew.most.value == 2, "two at the same time, after the first")
    // Whoever hasn't built most of it judges it.
    let judge = try #require(crew.calls.value.first { $0.job.isReview }?.job.worker)
    #expect(crew.titles(judge).count { !$0.hasPrefix("Plan") && !$0.hasPrefix("Review") } <= 2)
    for file in ["index.html", "hours.txt", "prices.txt"] {
      #expect(FileManager.default.fileExists(atPath: project.folder + "/" + file), "\(file)")
    }
    let log = try await git("log", "--oneline", in: project.folder)
    #expect(log.contains("Opening hours") && log.contains("Price list"))
    #expect(try await git("status", "--porcelain", in: project.folder).isEmpty)
    #expect(
      try await !git("branch", in: project.folder).contains("kaido-desk"),
      "nothing is left lying around")
    let news = try #require(owner.news.value.last)
    #expect(news.text.contains("Bakery page is finished. Your page is there."))
    #expect(news.picture != nil && owner.questions.value.isEmpty, "nobody was disturbed")
  }

  @Test func aFailingCheckGoesBackWithWhatItSaid() async throws {
    let crew = FakeCrew { call in
      let job = call.job
      if job.isPlan {
        return
          #"{"title": "Sum", "items": [{"id": "1", "title": "Write the sum", "brief": "b"}], "checks": ["grep -q right result.txt || { echo WRONG RESULT; exit 1; }"]}"#
      }
      if job.isReview { return good }
      if job.isReport { return report }
      if job.title.hasPrefix("Make") {
        #expect(job.prompt.contains("WRONG RESULT"), "it hears what the check printed")
        job.write("result.txt", "right")
      } else {
        job.write("result.txt", "nonsense")
      }
      return done
    }
    let foreman = foreman(crew)
    let ordered = try await foreman.start(CodingOrder(goal: "a sum"))
    let project = try #require(await end(foreman, ordered.id))
    #expect(project.phase == .done && project.round == 1 && project.openPoints.isEmpty)
    #expect(project.items.count == 2 && project.items[1].isFix)
  }

  /// Four times is enough. Then it's finished with an honest list, and not never.
  @Test func whatNeverWorksEndsInTheReport() async throws {
    let crew = FakeCrew { call in
      if call.job.isPlan {
        return
          #"{"title": "Stubborn", "items": [{"id": "1", "title": "Try it", "brief": "b"}], "checks": ["false"]}"#
      }
      if call.job.isReview { return good }
      if call.job.isReport { return report }
      call.job.write("a.txt", "\(call.name)")
      return done
    }
    let owner = FakeOwner()
    let foreman = foreman(crew, owner, adjust: { $0.rounds = 2 })
    let ordered = try await foreman.start(CodingOrder(goal: "something stubborn"))
    let project = try #require(await end(foreman, ordered.id))
    #expect(project.phase == .done && project.round == 2)
    #expect(project.openPoints == ["Make “false” work"])
    #expect(owner.news.value.last?.text.contains("Still open: Make “false” work.") == true)
  }

  @Test func theReviewSendsItBack() async throws {
    let reviews = Note(0)
    let crew = FakeCrew { call in
      let job = call.job
      if job.isPlan {
        return
          #"{"title": "Page", "items": [{"id": "1", "title": "Build it", "brief": "b"}], "show": {"page": "index.html"}}"#
      }
      if job.isReview {
        #expect(job.prompt.contains("picture.png") && !job.mayWrite)
        reviews.value += 1
        return reviews.value == 1
          ? #"{"verdict": "fix", "findings": [{"title": "Text is too pale", "detail": "Nobody can read the heading."}]}"#
          : good
      }
      if job.isReport { return report }
      if job.title == "Text is too pale" { #expect(job.prompt.contains("Nobody can read")) }
      job.write("index.html", call.name)
      return done
    }
    let foreman = foreman(crew)
    let ordered = try await foreman.start(CodingOrder(goal: "a page"))
    let project = try #require(await end(foreman, ordered.id))
    #expect(project.phase == .done && reviews.value == 2)
    #expect(project.items.map(\.title) == ["Build it", "Text is too pale"])
  }

  @Test func whenTwoChangeTheSameLinesItsUntangled() async throws {
    let crew = FakeCrew { call in
      let job = call.job
      if job.isPlan {
        return
          #"{"title": "Two", "items": [{"id": "0", "title": "Begin", "brief": "b"}, {"id": "1", "title": "Red", "brief": "b", "after": ["0"]}, {"id": "2", "title": "Blue", "brief": "b", "after": ["0"]}]}"#
      }
      if job.isReview { return good }
      if job.isReport { return report }
      if call.isMore {
        #expect(job.prompt.contains("colour.txt"))
        #expect(job.read("colour.txt")?.contains("<<<<<<<") == true)
        job.write("colour.txt", "red and blue\n")
        return done
      }
      job.write("colour.txt", job.title == "Begin" ? "none\n" : "\(job.title)\n")
      try await Task.sleep(for: .milliseconds(60))
      return done
    }
    let foreman = foreman(crew)
    let ordered = try await foreman.start(CodingOrder(goal: "two colours"))
    let project = try #require(await end(foreman, ordered.id))
    #expect(project.phase == .done && project.items.allSatisfy { $0.state == .done })
    let text = try String(contentsOfFile: project.folder + "/colour.txt", encoding: .utf8)
    #expect(text == "red and blue\n")
  }

  /// "To get the maximum usage": when one has nothing left, the other goes on where it was cut off.
  @Test func whenOneIsSpentTheOtherGoesOn() async throws {
    let crew = FakeCrew { call in
      let job = call.job
      if job.isPlan {
        return #"{"title": "Long", "items": [{"id": "1", "title": "Long work", "brief": "b"}]}"#
      }
      if job.isReview { return good }
      if job.isReport { return report }
      if job.read("half.txt") == nil {
        job.write("half.txt", "half")
        throw CrewError.limit(job.worker)
      }
      #expect(job.prompt.contains("Somebody has begun this"))
      job.write("whole.txt", "whole")
      return done
    }
    let foreman = foreman(crew, adjust: { $0.rest = .seconds(30) })
    let ordered = try await foreman.start(CodingOrder(goal: "long work"))
    let project = try #require(await end(foreman, ordered.id))
    #expect(project.phase == .done && project.openPoints.isEmpty)
    let workers = crew.calls.value.filter { $0.job.title == "Long work" }.map(\.job.worker)
    #expect(Set(workers).count == 2, "\(workers)")
    #expect(FileManager.default.fileExists(atPath: project.folder + "/half.txt"))
  }

  @Test func whenNobodyHasAllowanceItWaitsAndSaysSoOnce() async throws {
    let crew = FakeCrew { call in
      if call.job.isPlan {
        return #"{"title": "Later", "items": [{"id": "1", "title": "Do it", "brief": "b"}]}"#
      }
      if call.job.isReview { return good }
      if call.job.isReport { return report }
      call.job.write("a", "a")
      return done
    }
    crew.left.value = [.codex: Allowance(used: 100), .claude: Allowance(used: 99)]
    let owner = FakeOwner()
    let foreman = foreman(crew, owner)
    let ordered = try await foreman.start(CodingOrder(goal: "later"))
    let limit = ContinuousClock.now + .seconds(60)
    while owner.news.value.isEmpty, ContinuousClock.now < limit {
      try await Task.sleep(for: .milliseconds(10))
    }
    // Long enough to look several times.
    try await Task.sleep(for: .milliseconds(200))
    #expect(crew.calls.value.isEmpty)
    #expect(owner.news.value.count == 1 && owner.news.value[0].text.contains("no allowance left"))
    crew.left.value = [.codex: Allowance(used: 2), .claude: Allowance(used: 99)]
    let project = try #require(await end(foreman, ordered.id))
    #expect(project.phase == .done && Set(crew.calls.value.map(\.job.worker)) == [.codex])
  }

  /// The one with more room gets more of it.
  @Test func theOneWithMoreRoomIsAskedFirst() async throws {
    let crew = FakeCrew { call in
      if call.job.isPlan {
        return #"{"title": "T", "items": [{"id": "1", "title": "Do", "brief": "b"}]}"#
      }
      if call.job.isReview { return good }
      if call.job.isReport { return report }
      call.job.write("a", "a")
      return done
    }
    crew.left.value = [.codex: Allowance(used: 80), .claude: Allowance(used: 5)]
    let foreman = foreman(crew)
    let ordered = try await foreman.start(CodingOrder(goal: "do"))
    _ = await end(foreman, ordered.id)
    #expect(crew.calls.value.first?.job.worker == .claude)
    // But nobody judges their own work.
    #expect(crew.calls.value.first { $0.job.isReview }?.job.worker == .codex)
  }

  @Test func aRestartGoesOnWhereItWas() async throws {
    let (isStuck, hasBegun) = (Note(true), Note(false))
    let crew = FakeCrew { call in
      let job = call.job
      if job.isPlan {
        return
          #"{"title": "Restart", "items": [{"id": "1", "title": "First", "brief": "b"}, {"id": "2", "title": "Second", "brief": "b", "after": ["1"]}]}"#
      }
      if job.isReview { return good }
      if job.isReport { return report }
      if job.title == "Second", isStuck.value {
        job.write("begun.txt", "begun")
        hasBegun.value = true
        try await Task.sleep(for: .seconds(30))
      }
      if job.title == "Second" { #expect(job.read("begun.txt") == "begun") }
      job.write("\(job.title).txt", "x")
      return done
    }
    let first = foreman(crew)
    let ordered = try await first.start(CodingOrder(goal: "something long"))
    let limit = ContinuousClock.now + .seconds(60)
    while !hasBegun.value, ContinuousClock.now < limit {
      try await Task.sleep(for: .milliseconds(10))
    }
    // The app is gone, and comes back.
    isStuck.value = false
    let second = foreman(crew)
    await second.wake()
    let project = try #require(await end(second, ordered.id))
    #expect(project.phase == .done && project.items.allSatisfy { $0.state == .done })
    #expect(crew.titles().count { $0 == "First" } == 1, "what's done isn't done again")
    await first.stop(ordered.id)
  }

  /// The worker has gone on while the app was closed. What it did is taken, and nobody begins a second time in the same folder.
  @Test func aRestartPicksUpWhatIsDoneMeanwhile() async throws {
    let crew = FakeCrew { call in
      let job = call.job
      if job.isPlan {
        return #"{"title": "Restart", "items": [{"id": "1", "title": "Long work", "brief": "b"}]}"#
      }
      if job.isReview { return good }
      if job.isReport { return report }
      job.write("whole.txt", "whole")
      try await Task.sleep(for: .seconds(30))
      return done
    }
    let first = foreman(crew)
    let ordered = try await first.start(CodingOrder(goal: "something long"))
    let limit = ContinuousClock.now + .seconds(60)
    while await first.projects().first?.items.first?.job == nil, ContinuousClock.now < limit {
      try await Task.sleep(for: .milliseconds(10))
    }
    let job = try #require(await first.projects().first?.items.first?.job)
    try await Task.sleep(for: .milliseconds(50))
    crew.kept.value = [job: done]
    let second = foreman(crew)
    await second.wake()
    let project = try #require(await end(second, ordered.id))
    #expect(project.phase == .done && project.items[0].attempts == 1 && project.items[0].job == nil)
    #expect(crew.titles().count { $0 == "Long work" } == 1)
    #expect(FileManager.default.fileExists(atPath: project.folder + "/whole.txt"))
    await first.stop(ordered.id)
  }

  /// Seen in the first real project: an add-on wrote its own files into every folder, and two finished pieces were thrown away because of them.
  @Test func whatAddOnsLeaveBehindIsNeverPartOfIt() async throws {
    let crew = FakeCrew { call in
      let job = call.job
      // Even whoever only reads leaves something there.
      job.write(".claude-flow/policy/state.json", "\(call.name) \(UUID())")
      job.write("deep/.claude-flow/x.json", call.name)
      if job.isPlan {
        return
          #"{"title": "Two", "items": [{"id": "0", "title": "Begin", "brief": "b"}, {"id": "1", "title": "Red", "brief": "b", "after": ["0"]}, {"id": "2", "title": "Blue", "brief": "b", "after": ["0"]}]}"#
      }
      if job.isReview { return good }
      if job.isReport { return report }
      job.write("\(job.title).txt", "x")
      job.write("node_modules/much/index.js", call.name)
      return done
    }
    let foreman = foreman(crew)
    let ordered = try await foreman.start(CodingOrder(goal: "two colours"))
    let project = try #require(await end(foreman, ordered.id))
    #expect(project.phase == .done && project.openPoints.isEmpty, "\(project)")
    #expect(project.items.allSatisfy { $0.state == .done && $0.attempts == 1 })
    let files = try await git("ls-files", in: project.folder)
    #expect(files.split(separator: "\n").sorted() == ["Begin.txt", "Blue.txt", "Red.txt"])
  }

  /// Some people have such files in their history. They stay as they were.
  @Test func litterInTheHistoryStaysAsItWas() async throws {
    let theirs = home.appending(path: "shop")
    let state = theirs.appending(path: ".claude-flow/state.json")
    try FileManager.default.createDirectory(
      at: state.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("theirs".utf8).write(to: state)
    _ = try await git("init", "-q", in: theirs.path)
    _ = try await git("add", "-A", in: theirs.path)
    _ = try await git(
      "-c", "user.name=a", "-c", "user.email=a@b", "commit", "-qm", "All", in: theirs.path)
    let crew = FakeCrew { call in
      let job = call.job
      job.write(".claude-flow/state.json", call.name)
      if job.isPlan {
        return
          #"{"title": "x", "items": [{"id": "1", "title": "One", "brief": "b"}, {"id": "2", "title": "Two", "brief": "b"}]}"#
      }
      if job.isReview { return good }
      if job.isReport { return report }
      job.write("\(job.title).txt", "x")
      return done
    }
    let foreman = foreman(crew)
    let ordered = try await foreman.start(CodingOrder(goal: "more", folder: theirs.path))
    let project = try #require(await end(foreman, ordered.id))
    #expect(project.phase == .done && project.openPoints.isEmpty)
    let branch = try #require(project.branch)
    #expect(try await git("show", "\(branch):.claude-flow/state.json", in: theirs.path) == "theirs")
    #expect(try await git("show", "\(branch):Two.txt", in: theirs.path) == "x")
    #expect(try String(contentsOf: state, encoding: .utf8) == "theirs")
  }

  /// In a new project the folder belongs to the user from the first minute.
  @Test func whatChangesInTheFolderMeanwhileStays() async throws {
    let place = Note<String?>(nil)
    let crew = FakeCrew { call in
      let job = call.job
      if job.isPlan {
        return
          #"{"title": "Two", "items": [{"id": "0", "title": "Begin", "brief": "b"}, {"id": "1", "title": "Red", "brief": "b", "after": ["0"]}]}"#
      }
      if job.isReview { return good }
      if job.isReport { return report }
      if job.title == "Red" {
        let file = URL(filePath: place.value ?? "").appending(path: "text.txt")
        try Data("one\ntwo\nthree\nfour\nmine\n".utf8).write(to: file)
        job.write("text.txt", "theirs\ntwo\nthree\nfour\nfive\n")
      } else {
        job.write("text.txt", "one\ntwo\nthree\nfour\nfive\n")
      }
      return done
    }
    let foreman = foreman(crew)
    let ordered = try await foreman.start(CodingOrder(goal: "two colours"))
    place.value = ordered.folder
    let project = try #require(await end(foreman, ordered.id))
    #expect(project.phase == .done && project.openPoints.isEmpty)
    let text = try String(contentsOfFile: project.folder + "/text.txt", encoding: .utf8)
    #expect(text == "theirs\ntwo\nthree\nfour\nmine\n")
  }

  /// What somebody leaves for the others isn't what's still open in the end.
  @Test func notesGoToTheReviewAndPlainWordsToTheUser() async throws {
    let crew = FakeCrew { call in
      let job = call.job
      if job.isPlan {
        return
          #"{"title": "T", "decisions": ["Opening hours are made up"], "rules": ["The class is .menu"], "items": [{"id": "1", "title": "Do", "brief": "b"}]}"#
      }
      if job.isReview {
        #expect(job.prompt.contains("The masthead is still missing"))
        return good
      }
      if job.isReport {
        #expect(job.prompt.contains("Opening hours are made up"))
        #expect(!job.prompt.contains(".menu"), "that's nothing for the user")
        return
          #"{"summary": "There.", "decisions": ["The opening hours are examples."], "howToStart": "open index.html"}"#
      }
      #expect(job.prompt.contains("The class is .menu") && job.prompt.contains("made up"))
      job.write("a", "a")
      return
        #"{"done": true, "what": "x", "decisions": [], "left": ["The masthead is still missing"]}"#
    }
    let foreman = foreman(crew)
    let ordered = try await foreman.start(CodingOrder(goal: "do"))
    let project = try #require(await end(foreman, ordered.id))
    #expect(project.openPoints.isEmpty && project.notes.isEmpty)
    #expect(project.decisions == ["The opening hours are examples."])
  }

  /// A piece that never fits is still open only if whoever looks at the whole says so.
  @Test func whatSomebodyElseHasDoneSinceIsntOpen() async throws {
    let reviews = Note(0)
    let crew = FakeCrew { call in
      let job = call.job
      if job.isPlan {
        return
          #"{"title": "T", "items": [{"id": "1", "title": "Begin", "brief": "b"}, {"id": "2", "title": "Never works", "brief": "b", "after": ["1"]}]}"#
      }
      if job.isReview {
        reviews.value += 1
        #expect(job.prompt.contains("“Never works” couldn't be brought in"))
        return good
      }
      if job.isReport { return report }
      if job.title == "Never works" { throw CrewError.failed("It broke.") }
      job.write("a", "a")
      return done
    }
    let foreman = foreman(crew)
    let ordered = try await foreman.start(CodingOrder(goal: "do"))
    let project = try #require(await end(foreman, ordered.id))
    #expect(project.phase == .done && project.openPoints.isEmpty && reviews.value == 1)
    #expect(project.items[1].state == .failed && project.items[1].attempts == 3)
  }

  @Test func withoutAReviewItsStillThere() async throws {
    let crew = FakeCrew { call in
      let job = call.job
      if job.isPlan {
        return #"{"title": "T", "items": [{"id": "1", "title": "Do", "brief": "b"}]}"#
      }
      if job.isReview { return "I'd rather not." }
      if job.isReport {
        #expect(job.prompt.contains("Nobody has reviewed it"))
        return
          #"{"summary": "There.", "open": ["Nobody else has looked at it yet."], "howToStart": "x"}"#
      }
      job.write("a", "a")
      return done
    }
    let owner = FakeOwner()
    let foreman = foreman(crew, owner)
    let ordered = try await foreman.start(CodingOrder(goal: "do"))
    let project = try #require(await end(foreman, ordered.id))
    #expect(project.phase == .done)
    #expect(project.openPoints == ["Nobody else has looked at it yet."])
    #expect(
      owner.news.value.last?.text.contains("Still open: Nobody else has looked at it yet.") == true)
  }

  @Test func theFinishedThingOpens() async throws {
    let shown = Note<[URL]>([])
    let crew = FakeCrew { call in
      let job = call.job
      if job.isPlan {
        return
          #"{"title": "Page", "items": [{"id": "1", "title": "Build", "brief": "b"}], "show": {"page": "index.html"}}"#
      }
      if job.isReview { return good }
      if job.isReport { return report }
      job.write("index.html", "<h1>Hi</h1>")
      return done
    }
    let owner = FakeOwner()
    let foreman = foreman(crew, owner, show: { url in shown.change { $0.append(url) } })
    let ordered = try await foreman.start(CodingOrder(goal: "a page"))
    _ = await end(foreman, ordered.id)
    try await foreman.open(ordered.id)
    #expect(shown.value.map(\.lastPathComponent) == ["index.html"])
    #expect(owner.news.value.last?.text.contains("Say “open it” to see it.") == true)
  }

  /// One that has to be started first, and that ends together with the app.
  @Test func aServerIsStartedOnceAndEnded() async throws {
    let shown = Note<[URL]>([])
    let port = Int.random(in: 42_000..<48_000)
    let crew = FakeCrew { call in
      let job = call.job
      if job.isPlan {
        return
          #"{"title": "App", "items": [{"id": "1", "title": "Build", "brief": "b"}], "show": {"start": "/usr/bin/python3 -m http.server \#(port) --bind 127.0.0.1", "url": "http://127.0.0.1:\#(port)/"}}"#
      }
      if job.isReview { return good }
      if job.isReport { return report }
      job.write("index.html", "<h1>Hi</h1>")
      return done
    }
    let foreman = foreman(crew, show: { url in shown.change { $0.append(url) } })
    let ordered = try await foreman.start(CodingOrder(goal: "an app"))
    _ = await end(foreman, ordered.id)
    try await foreman.open(ordered.id)
    try await foreman.open(ordered.id)
    let url = try #require(URL(string: "http://127.0.0.1:\(port)/"))
    #expect(shown.value == [url, url])
    foreman.close()
    var isGone = false
    for _ in 0..<200 where !isGone {
      try await Task.sleep(for: .milliseconds(25))
      isGone = (try? await URLSession.shared.data(from: url)) == nil
    }
    #expect(isGone, "nothing goes on running")
  }

  @Test func aFileFromAnOlderVersionIsStillAProject() throws {
    let old =
      #"{"id": "3E1C1A60-0B9B-4C5C-9B0A-0F6E8C1D2A3B", "goal": "a page", "title": "Page", "folder": "/tmp/page", "phase": "done", "status": "Finished", "items": [], "startedAt": "2026-12-26T10:00:00Z", "something new": 1}"#
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let project = try decoder.decode(CodingProject.self, from: Data(old.utf8))
    #expect(project.title == "Page" && project.phase == .done && project.rules.isEmpty)
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    var full = project
    (full.rules, full.notes, full.round, full.picture) = (["r"], ["n"], 3, "/tmp/a.png")
    full.showing = .init(page: "index.html")
    #expect(try decoder.decode(CodingProject.self, from: encoder.encode(full)) == full)
  }

  @Test func aProjectOfTheUsersIsLeftAloneUntilTheySaySo() async throws {
    let theirs = home.appending(path: "shop")
    try FileManager.default.createDirectory(at: theirs, withIntermediateDirectories: true)
    try Data("old\n".utf8).write(to: theirs.appending(path: "shop.txt"))
    let crew = FakeCrew { call in
      let job = call.job
      if job.isPlan {
        #expect(
          job.read("shop.txt") == "old\n" && job.prompt.contains("the project in this folder"))
        return #"{"title": "ignored", "items": [{"id": "1", "title": "Change it", "brief": "b"}]}"#
      }
      if job.isReview { return good }
      if job.isReport { return report }
      job.write("shop.txt", "new\n")
      return done
    }
    let owner = FakeOwner()
    let foreman = foreman(crew, owner)
    let ordered = try await foreman.start(
      CodingOrder(goal: "make the shop new", folder: theirs.path))
    let project = try #require(await end(foreman, ordered.id))
    let file = theirs.appending(path: "shop.txt")
    #expect(project.phase == .done && project.title == "shop")
    #expect(
      try String(contentsOf: file, encoding: .utf8) == "old\n", "nothing of theirs has changed")
    #expect(owner.news.value.last?.text.contains("take it over") == true)
    #expect(try await foreman.tell(project.id, "take it over") == "It's in your folder now.")
    #expect(try String(contentsOf: file, encoding: .utf8) == "new\n")
  }

  /// Nobody says a path. "In my shop project" is enough, when it's where the projects are.
  @Test func aProjectIsFoundByItsName() async throws {
    let theirs = home.appending(path: "made/flower-shop")
    try FileManager.default.createDirectory(at: theirs, withIntermediateDirectories: true)
    try Data("x".utf8).write(to: theirs.appending(path: "index.html"))
    let crew = FakeCrew { call in
      if call.job.isPlan {
        return #"{"title": "x", "items": [{"id": "1", "title": "Fix it", "brief": "b"}]}"#
      }
      if call.job.isReview { return good }
      if call.job.isReport { return report }
      call.job.write("index.html", "y")
      return done
    }
    let foreman = foreman(crew)
    #expect(foreman.places() == ["flower-shop"])
    let ordered = try await foreman.start(CodingOrder(goal: "fix it", folder: "Flower Shop"))
    #expect(ordered.folder.hasSuffix("made/flower-shop") && ordered.branch != nil)
    #expect(await end(foreman, ordered.id)?.phase == .done)
    await #expect(throws: CodingError.self) {
      try await foreman.start(CodingOrder(goal: "fix it", folder: "bakery"))
    }
  }

  @Test func aWishAfterwardsBeginsANewRound() async throws {
    let crew = FakeCrew { call in
      let job = call.job
      if job.isPlan {
        return #"{"title": "Page", "items": [{"id": "1", "title": "Build", "brief": "b"}]}"#
      }
      if job.isChange {
        #expect(job.prompt.contains("make it blue"))
        return #"{"items": [{"id": "1", "title": "Blue", "brief": "b"}], "setup": null}"#
      }
      if job.isReview { return good }
      if job.isReport { return report }
      job.write("\(job.title).txt", "x")
      return done
    }
    let owner = FakeOwner()
    let foreman = foreman(crew, owner)
    let ordered = try await foreman.start(CodingOrder(goal: "a page"))
    _ = await end(foreman, ordered.id)
    #expect(try await foreman.tell(ordered.id, "make it blue") == "Noted. It's done next.")
    #expect(await foreman.projects().first?.phase.isOver == false, "seen at once")
    let limit = ContinuousClock.now + .seconds(60)
    while owner.news.value.count < 2, ContinuousClock.now < limit {
      try await Task.sleep(for: .milliseconds(10))
    }
    let project = try #require(await foreman.projects().first)
    #expect(project.phase == .done && project.items.map(\.title) == ["Build", "Blue"])
    #expect(FileManager.default.fileExists(atPath: project.folder + "/Blue.txt"))
  }

  /// "… and a contact form", said while it's still being planned: one plan for all of it, not a change afterwards.
  @Test func whatIsAddedWhilePlanningIsPartOfThePlan() async throws {
    let crew = FakeCrew { call in
      let job = call.job
      if job.isPlan {
        // Whoever knows only the first half takes long enough for the rest to be said.
        if !job.prompt.contains("contact form") { try await Task.sleep(for: .seconds(30)) }
        return #"{"title": "Page", "items": [{"id": "1", "title": "Build", "brief": "b"}]}"#
      }
      if job.isReview { return good }
      if job.isReport { return report }
      job.write("\(job.title).txt", "x")
      return done
    }
    let foreman = foreman(crew)
    let project = try await foreman.start(CodingOrder(goal: "Build me a website with"))
    let limit = ContinuousClock.now + .seconds(60)
    while !crew.titles().contains("Plan it"), ContinuousClock.now < limit {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(try await foreman.tell(project.id, "opening hours") == "Added.")
    #expect(try await foreman.tell(project.id, "and a contact form") == "Added.")
    let end = try #require(await end(foreman, project.id))
    #expect(end.phase == .done && end.wishes.isEmpty)
    #expect(end.goal == "Build me a website with\nopening hours\nand a contact form")
    #expect(
      !crew.titles().contains("Plan the change") && crew.titles().count { $0 == "Build" } == 1)
  }

  @Test func whatIsCalledOffAtOnceLeavesNoFolder() async throws {
    let crew = FakeCrew { _ in
      try await Task.sleep(for: .seconds(30))
      return done
    }
    let foreman = foreman(crew)
    let project = try await foreman.start(CodingOrder(goal: "Build me a website"))
    let limit = ContinuousClock.now + .seconds(60)
    while crew.titles().isEmpty, ContinuousClock.now < limit {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(FileManager.default.fileExists(atPath: project.folder))
    await foreman.stop(project.id)
    #expect(!FileManager.default.fileExists(atPath: project.folder))
    #expect(await foreman.projects().first?.phase == .stopped)
  }

  @Test func aWishDuringTheReportIsntLost() async throws {
    let foreman = Note<Foreman?>(nil)
    let ordered = Note<UUID?>(nil)
    let crew = FakeCrew { call in
      let job = call.job
      if job.isPlan {
        return #"{"title": "Page", "items": [{"id": "1", "title": "Build", "brief": "b"}]}"#
      }
      if job.isChange { return #"{"items": [{"id": "1", "title": "Blue", "brief": "b"}]}"# }
      if job.isReview { return good }
      if job.isReport {
        // Exactly while it's being finished.
        if let id = ordered.value, let foreman = foreman.value {
          ordered.value = nil
          _ = try await foreman.tell(id, "make it blue")
        }
        return report
      }
      job.write("\(job.title).txt", "x")
      return done
    }
    let one = self.foreman(crew)
    foreman.value = one
    let project = try await one.start(CodingOrder(goal: "a page"))
    ordered.value = project.id
    let limit = ContinuousClock.now + .seconds(60)
    while !crew.titles().contains("Blue"), ContinuousClock.now < limit {
      try await Task.sleep(for: .milliseconds(10))
    }
    #expect(crew.titles().contains("Blue"))
    let end = try #require(await end(one, project.id))
    #expect(end.wishes.isEmpty && end.items.map(\.title) == ["Build", "Blue"])
  }

  @Test func twoProjectsShareTheHands() async throws {
    let both = Note(0)
    let crew = FakeCrew { call in
      let job = call.job
      if job.isPlan {
        return
          #"{"title": "T", "items": [{"id": "1", "title": "Piece one", "brief": "b"}, {"id": "2", "title": "Piece two", "brief": "b"}]}"#
      }
      if job.isReview { return good }
      if job.isReport { return report }
      job.write("\(job.title).txt", "x")
      try await Self.meet(both)
      return done
    }
    let working = Note((now: 0, most: 0))
    let counted = FakeCrew { call in
      let isPiece = call.job.title.hasPrefix("Piece")
      if isPiece { working.change { $0 = ($0.now + 1, max($0.most, $0.now + 1)) } }
      defer { if isPiece { working.change { $0.now -= 1 } } }
      return try await crew.hand(call)
    }
    let foreman = foreman(counted)
    let one = try await foreman.start(CodingOrder(goal: "one thing"))
    let two = try await foreman.start(CodingOrder(goal: "another thing"))
    #expect(await end(foreman, one.id)?.phase == .done)
    #expect(await end(foreman, two.id)?.phase == .done)
    #expect(working.value.most == 2)
  }

  @Test func somebodyWhoAnswersNonsenseIsAskedAgainAndThenReplaced() async throws {
    let crew = FakeCrew { call in
      if call.job.isPlan {
        return call.job.worker == .codex
          ? "Sure, I can do that!"
          : #"{"title": "T", "items": [{"id": "1", "title": "Do", "brief": "b"}]}"#
      }
      if call.isMore { return "Still chatting" }
      if call.job.isReview { return good }
      if call.job.isReport { return report }
      call.job.write("a", "a")
      return done
    }
    crew.left.value = [.codex: Allowance(used: 0), .claude: Allowance(used: 50)]
    let foreman = foreman(crew)
    let ordered = try await foreman.start(CodingOrder(goal: "do"))
    let project = await end(foreman, ordered.id)
    #expect(project?.phase == .done)
    #expect(crew.calls.value.prefix(3).allSatisfy { $0.job.worker == .codex })
  }

  @Test func stoppingStops() async throws {
    let crew = FakeCrew { call in
      if call.job.isPlan {
        return #"{"title": "T", "items": [{"id": "1", "title": "Do", "brief": "b"}]}"#
      }
      try await Task.sleep(for: .seconds(30))
      return done
    }
    let owner = FakeOwner()
    let foreman = foreman(crew, owner)
    let ordered = try await foreman.start(CodingOrder(goal: "do"))
    let limit = ContinuousClock.now + .seconds(60)
    while !crew.titles().contains("Do"), ContinuousClock.now < limit {
      try await Task.sleep(for: .milliseconds(10))
    }
    await foreman.stop(ordered.id)
    let project = try #require(await foreman.projects().first)
    #expect(
      project.phase == .stopped && project.items[0].state == .open && owner.news.value.isEmpty)
  }

  @Test func withoutAnybodyItSaysWhy() async {
    let foreman = foreman(FakeCrew([]) { _ in "" })
    await #expect(throws: CodingError.self) { try await foreman.start(CodingOrder(goal: "x")) }
    await #expect(throws: CodingError.self) {
      try await foreman.start(CodingOrder(goal: "x", folder: NSHomeDirectory()))
    }
  }
}
