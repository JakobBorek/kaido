import Foundation
import NaturalLanguage
import WingsuitCore

/// Leads projects: plans them, hands the pieces to Codex and Claude, checks what comes back without believing it, lets the other one judge it, and goes
/// round until nothing is left to fix. It decides everything itself. The user only hears of it when it's done, or when something can't be undone.
public actor Foreman: CodingLeading {
  struct Limits: Sendable {
    /// Pieces at the same time. Each of them is somebody who builds and tests, and that takes memory.
    var hands = ProcessInfo.processInfo.physicalMemory > 24_000_000_000 ? 4 : 2
    /// How often checks and reviews may send something back.
    var rounds = 4
    /// How often a piece is tried before it's given up.
    var attempts = 3
    /// Nothing has moved for this long: somebody else gets it.
    var patience = Duration.seconds(900)
    var look = Duration.seconds(8)
    /// How long it waits when nobody has any allowance left.
    var rest = Duration.seconds(600)
  }

  struct Parts: Sendable {
    var toolbox: Toolbox
    var crew: any Crewing
    var camera: any Photographing
    var workshop: Workshop { Workshop(toolbox: toolbox) }
  }

  let store: ProjectStore
  let limits: Limits
  let owner: any OwnerLine
  private let assemble: @Sendable () async -> Parts
  private var assembled: Parts?
  /// Where new projects go.
  private let place: @Sendable () -> URL
  private(set) var known: [UUID: CodingProject] = [:]
  private var work: [UUID: Task<Void, Never>] = [:]
  private var isAwake = false
  private let news = Broadcaster<CodingProject>()
  /// Who has nothing left, and until when it isn't worth asking.
  private var spent: [CodingWorker: Date] = [:]
  private var allowances: (at: Date, all: [CodingWorker: Allowance])?
  private var busy: [CodingWorker: Int] = [:]
  /// How many pieces are being built right now, in all projects together.
  private var taken = 0
  /// Projects that run so that the user can look at them.
  private let servers = Note<[UUID: Shell.Running]>([:])
  private let show: @Sendable (URL) async -> Void
  /// As long as somebody works, the Mac doesn't fall asleep by itself. The display may.
  private var vigil: (any NSObjectProtocol)?

  /// `home` is the app's own folder for projects. New ones are made in `place`, where the user finds them.
  public init(
    home: URL, place: @escaping @Sendable () -> URL, owner: any OwnerLine,
    show: @escaping @Sendable (URL) async -> Void = { _ in }
  ) {
    let allows: @Sendable (String, String) async -> Bool = { job, question in
      await Permission.decide(job: job, question: question, owner: owner)
    }
    self.init(
      store: ProjectStore(home: home), limits: Limits(), place: place, owner: owner, show: show
    ) {
      let toolbox = await Toolbox.find()
      // Next to the projects, so that it always has the same place and the same name there.
      let bridge = BridgeCrew(
        toolbox: toolbox, home: home.appending(path: "bridge"), allows: allows)
      return Parts(
        toolbox: toolbox, crew: bridge ?? DirectCrew(toolbox: toolbox) as any Crewing,
        camera: PageCamera(workshop: Workshop(toolbox: toolbox)))
    }
  }

  init(
    store: ProjectStore, limits: Limits, place: @escaping @Sendable () -> URL,
    owner: any OwnerLine, show: @escaping @Sendable (URL) async -> Void = { _ in },
    assemble: @escaping @Sendable () async -> Parts
  ) {
    (self.store, self.limits, self.place) = (store, limits, place)
    (self.owner, self.show, self.assemble) = (owner, show, assemble)
  }

  // MARK: From outside

  /// Goes on with whatever was under way when the app was closed.
  public func wake() {
    guard !isAwake else { return }
    isAwake = true
    for project in store.all() where known[project.id] == nil {
      known[project.id] = project
      if !project.phase.isOver { launch(project.id) }
    }
  }

  public func start(_ order: CodingOrder) async throws -> CodingProject {
    wake()
    let goal = order.goal.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !goal.isEmpty else { throw CodingError.failed("Tell me what to build.") }
    let parts = await parts()
    guard await !parts.crew.members().isEmpty else {
      throw CodingError.unavailable(
        "Neither Codex nor Claude Code is installed on this Mac. Install one of them and sign in, then I can lead it."
      )
    }
    var project: CodingProject
    if let folder = order.folder {
      let isPath = folder.hasPrefix("/") || folder.hasPrefix("~")
      let url =
        isPath
        ? URL(filePath: (folder as NSString).expandingTildeInPath).standardizedFileURL
        : try named(folder)
      var isFolder: ObjCBool = false
      guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder),
        isFolder.boolValue, Self.isProject(url)
      else { throw CodingError.failed("There's no project in \(folder).") }
      let title = url.lastPathComponent
      project = CodingProject(goal: goal, title: title, folder: url.path)
      project.branch = "kaido/\(Self.slug(goal))-\(Self.mark(project.id))"
      if await Repository.hasChanges(at: url, parts.toolbox) {
        project.decisions.append(
          "Your changes in \(title) that aren't committed yet are left alone and aren't part of it."
        )
      }
    } else {
      let name = order.name.map(Self.slug) ?? Self.slug(goal)
      let folder = Self.free(place().appending(path: name))
      project = CodingProject(goal: goal, title: order.name ?? name, folder: folder.path)
    }
    if let only = order.only, await parts.crew.members().contains(only) { project.only = only }
    known[project.id] = project
    store.save(project)
    news.send(project)
    launch(project.id)
    return project
  }

  /// "The flower shop" is the folder "flower-shop", where the user has their projects.
  private func named(_ name: String) throws -> URL {
    let here = place()
    let all = CodingWish.folders(in: here)
    guard let match = CodingWish.folder(called: name, among: all) else {
      let names = all.prefix(8).joined(separator: ", ")
      throw CodingError.failed(
        "There's no project called \(name) in \(here.lastPathComponent)."
          + (names.isEmpty ? "" : " There's: \(names)."))
    }
    return here.appending(path: match)
  }

  public nonisolated func places() -> [String] { CodingWish.folders(in: place()) }

  public func wasSeen() async {
    for project in known.values where project.phase == .done && project.seenAt == nil {
      // What was finished last week isn't what they've just heard of.
      guard let end = project.finishedAt, -end.timeIntervalSinceNow < 3 * 86_400 else { continue }
      update(project.id) { $0.seenAt = Date() }
    }
  }

  public func projects() async -> [CodingProject] {
    wake()
    return known.values.sorted { $0.startedAt > $1.startedAt }
  }

  public func tell(_ id: UUID, _ words: String) async throws -> String {
    wake()
    guard let project = known[id] else { throw CodingError.failed("I don't know that project.") }
    let isGerman = Tongue.isGerman(words)
    func say(_ english: String, _ german: String) -> String { isGerman ? german : english }
    if project.phase.isOver, let branch = project.branch, Self.takesOver(words) {
      let isIn = try await Repository.hand(
        over: branch, to: URL(filePath: project.folder), parts().toolbox)
      return isIn
        ? say("It's in your folder now.", "Es ist jetzt in deinem Ordner.")
        : say(
          "Your folder has changes that aren't committed, so I left it alone. It's on the branch \(branch).",
          "In deinem Ordner sind Änderungen, die noch nicht gesichert sind, deshalb habe ich ihn in Ruhe gelassen. Es liegt auf dem Branch \(branch)."
        )
    }
    // Nobody builds yet, so it simply belongs to the order: "… and a contact form."
    if project.phase == .planning, project.items.isEmpty, let old = work[id] {
      update(id) { $0.goal += "\n" + words }
      old.cancel()
      work[id] = Task {
        await old.value
        guard !Task.isCancelled else { return }
        await self.lead(id)
      }
      return say("Added.", "Ist dabei.")
    }
    let isIdle = work[id] == nil
    update(id) { project in
      project.wishes.append(words)
      // Seen at once, and not only when somebody has begun with it.
      if isIdle { (project.phase, project.status) = (.planning, "Planning the change") }
    }
    if isIdle { launch(id) }
    return say("Noted. It's done next.", "Notiert. Das kommt als Nächstes dran.")
  }

  public func stop(_ id: UUID) async {
    let old = work.removeValue(forKey: id)
    old?.cancel()
    update(id) { project in
      guard !project.phase.isOver else { return }
      (project.phase, project.status) = (.stopped, "Stopped")
      project.reopen()
      // They're called off too. Whoever goes on begins with what's on the desk.
      for index in project.items.indices { project.items[index].job = nil }
    }
    // Called off before anything was there: nobody needs an empty folder for that. If they change their mind, it's made again.
    guard let project = known[id], project.items.isEmpty, project.branch == nil else { return }
    await old?.value
    let folder = URL(filePath: project.folder)
    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    guard work[id] == nil, !names.isEmpty, Set(names).isSubset(of: Repository.empty) else { return }
    try? FileManager.default.removeItem(at: folder)
  }

  public func goOn(_ id: UUID) async {
    wake()
    guard known[id] != nil, work[id] == nil else { return }
    launch(id)
  }

  public nonisolated func changes() -> AsyncStream<CodingProject> { news.subscribe() }

  public func open(_ id: UUID) async throws {
    wake()
    guard let project = known[id] else { throw CodingError.failed("I don't know that project.") }
    // A change to one of the user's own is in the copy until they take it over.
    let copy = store.folder(of: id).appending(path: "work")
    let folder = project.branch == nil ? URL(filePath: project.folder) : copy
    guard let showing = project.showing, project.phase == .done else { return await show(folder) }
    if let address = showing.url, let url = URL(string: address) {
      let workshop = await parts().workshop
      if servers.value[id]?.isAlive != true, let start = showing.start {
        let running = try workshop.start(start, in: folder)
        servers.change { $0[id] = running }
      }
      guard await PageCamera.answers(url, while: servers.value[id]) else {
        servers.change { $0.removeValue(forKey: id) }?.end()
        throw CodingError.failed("“\(project.title)” didn't start.")
      }
      return await show(url)
    }
    await show(showing.page.map { folder.appending(path: $0) } ?? folder)
  }

  /// Nothing of it goes on running when the app is gone.
  public nonisolated func close() {
    for server in servers.change({ all in
      defer { all = [:] }
      return Array(all.values)
    }) { server.end() }
  }

  public func team() async -> [CodingMember] {
    let parts = await parts()
    let (here, left) = await (parts.crew.members(), allowances(parts))
    return CodingWorker.allCases.map {
      CodingMember(worker: $0, isInstalled: here.contains($0), used: left[$0]?.used)
    }
  }

  // MARK: The loop

  private func launch(_ id: UUID) {
    work[id] = Task { await self.lead(id) }
  }

  private func lead(_ id: UUID) async {
    let parts = await parts()
    do {
      update(id) { project in
        project.reopen()
        (project.finishedAt, project.summary) = (nil, nil)
        if project.items.isEmpty { project.phase = .planning }
      }
      let repository = try await open(id, parts)
      if known[id]?.items.isEmpty == true { try await plan(id, repository, parts) }
      while true {
        try Task.checkCancellation()
        if known[id]?.wishes.isEmpty == false { try await change(id, repository, parts) }
        try await build(id, repository, parts)
        guard try await holdsUp(id, repository, parts) else { continue }
        guard try await pleases(id, repository, parts) else { continue }
        if known[id]?.wishes.isEmpty == true { break }
      }
      try await finish(id, repository, parts)
    } catch {
      // Stopped by the user: that's written down already.
      if error is CancellationError || Task.isCancelled { return }
      let why =
        (error as? CodingError)?.message ?? (error as? CrewError)?.words
        ?? error.localizedDescription
      update(id) { ($0.phase, $0.status, $0.finishedAt) = (.failed, why, Date()) }
      if let project = known[id] {
        await owner.tell(OwnerNews(text: Self.words(for: project).stuck(project.title, why)))
      }
      work[id] = nil
      return
    }
    work[id] = nil
    // Said while it was being finished: that's the next round.
    if known[id]?.wishes.isEmpty == false { launch(id) }
  }

  /// Several projects at once share the hands, or the Mac would run out of memory.
  private func sit() async throws {
    while taken >= limits.hands { try await Task.sleep(for: min(limits.look, .milliseconds(400))) }
    taken += 1
  }

  private func open(_ id: UUID, _ parts: Parts) async throws -> Repository {
    guard let project = known[id] else { throw CancellationError() }
    let (folder, mine) = (URL(filePath: project.folder), store.folder(of: id))
    let (desks, mark) = (mine.appending(path: "desks"), Self.mark(id))
    if let branch = project.branch {
      return try await .existing(
        at: folder, copy: mine.appending(path: "work"), desks: desks, branch: branch, mark: mark,
        parts.toolbox)
    }
    if FileManager.default.fileExists(atPath: folder.appending(path: ".git").path) {
      return Repository(folder: folder, desks: desks, toolbox: parts.toolbox, mark: mark)
    }
    return try await .new(at: folder, desks: desks, mark: mark, parts.toolbox)
  }

  private func plan(_ id: UUID, _ repository: Repository, _ parts: Parts) async throws {
    guard let project = known[id] else { return }
    update(id) { ($0.phase, $0.status) = (.planning, "Planning") }
    let answer = try await ask(
      id, Briefs.plan(project, isNew: project.branch == nil, size: limits.hands), title: "Plan it",
      in: repository.folder, parts)
    let items = Self.named(Answer.items(answer["items"]), "p")
    guard !items.isEmpty else { throw CodingError.failed("Nobody could make a plan of that.") }
    update(id) { project in
      if let title = answer["title"]?.stringValue, project.branch == nil { project.title = title }
      project.items = items
      project.decisions += Answer.strings(answer["decisions"])
      project.rules = Answer.strings(answer["rules"])
      project.setup = Answer.strings(answer["setup"])
      project.checks = Answer.strings(answer["checks"])
      project.showing = Answer.showing(answer["show"])
      project.howToStart = answer["howToStart"]?.stringValue
    }
  }

  /// What the user has said since becomes more pieces.
  private func change(_ id: UUID, _ repository: Repository, _ parts: Parts) async throws {
    guard let project = known[id] else { return }
    let wishes = project.wishes
    update(id) { ($0.phase, $0.status) = (.planning, "Planning the change") }
    let answer = try await ask(
      id, Briefs.change(project, wishes: wishes), title: "Plan the change",
      in: repository.folder, parts)
    let items = Self.named(Answer.items(answer["items"]), "c\(project.items.count)")
    update(id) { project in
      project.items += items
      project.goal += "\n\n" + wishes.joined(separator: "\n")
      // Said while it was planned: that's for the next time.
      project.wishes.removeFirst(min(wishes.count, project.wishes.count))
      project.decisions += Answer.strings(answer["decisions"])
      project.rules += Answer.strings(answer["rules"])
      // A change begins anew: what was sent back before doesn't count.
      project.round = 0
      (project.openPoints, project.notes) = ([], [])
      let (setup, checks) = (Answer.strings(answer["setup"]), Answer.strings(answer["checks"]))
      if !setup.isEmpty { project.setup = setup }
      if !checks.isEmpty { project.checks = checks }
      if let showing = Answer.showing(answer["show"]) { project.showing = showing }
      if let start = answer["howToStart"]?.stringValue { project.howToStart = start }
    }
  }

  // MARK: Building

  private struct Outcome: Sendable {
    var item: String
    var result: Swift.Result<String, any Error>
  }

  private func build(_ id: UUID, _ repository: Repository, _ parts: Parts) async throws {
    guard known[id]?.items.contains(where: { $0.state == .open }) == true else { return }
    update(id) { $0.phase = .building }
    try await withThrowingTaskGroup(of: Outcome.self) { group in
      var running = 0
      while true {
        try Task.checkCancellation()
        for item in ready(id).prefix(max(0, limits.hands - running)) {
          running += 1
          update(id) { $0.change(item.id) { $0.state = .running } }
          group.addTask { await self.make(item, id, repository, parts) }
        }
        describe(id)
        guard running > 0, let outcome = try await group.next() else { break }
        running -= 1
        // One after the other, so that two pieces never come in at the same time.
        try await settle(outcome, id, repository, parts)
      }
    }
  }

  /// What nobody works on yet, and whose beginning is there. When everything waits for something else, the order was wrong, and it doesn't count.
  private func ready(_ id: UUID) -> [CodingProject.Item] {
    guard let items = known[id]?.items else { return [] }
    let missing = Set(items.filter { $0.state == .open || $0.state == .running }.map(\.id))
    let open = items.filter { $0.state == .open }
    let free = open.filter { missing.isDisjoint(with: $0.after) }
    return free.isEmpty && !items.contains { $0.state == .running } ? Array(open.prefix(1)) : free
  }

  private func make(
    _ item: CodingProject.Item, _ id: UUID, _ repository: Repository, _ parts: Parts
  ) async -> Outcome {
    do {
      try await sit()
      defer { taken -= 1 }
      // The app was closed meanwhile, and its worker has gone on without it.
      if let name = item.job, let answer = try await parts.crew.pickUp(name) {
        return Outcome(item: item.id, result: .success(answer))
      }
      // Who has failed at it once doesn't get it again, if there's somebody else.
      let worker = try await choose(id, not: item.attempts > 0 ? item.worker : nil, parts)
      // Counted first: a desk that can't be opened is a try, too, and doesn't go on forever.
      update(id) {
        $0.change(item.id) { ($0.worker, $0.job, $0.attempts) = (worker, nil, $0.attempts + 1) }
      }
      let desk = try await repository.openDesk(for: item.id)
      describe(id)
      guard let project = known[id] else { throw CancellationError() }
      let job = Job(
        worker: worker, title: item.title,
        prompt: Briefs.piece(item, of: project, isBegun: desk.isUsed), folder: desk.place,
        mayWrite: true, weight: item.attempts > 0 ? .heavy : .normal)
      return Outcome(item: item.id, result: .success(try await run(job, id, item.id, parts)))
    } catch {
      return Outcome(item: item.id, result: .failure(error))
    }
  }

  private func settle(
    _ outcome: Outcome, _ id: UUID, _ repository: Repository, _ parts: Parts
  ) async throws {
    guard let item = known[id]?.items.first(where: { $0.id == outcome.item }) else { return }
    do {
      let report: [String: JSONValue]
      do {
        report = Answer.object(in: try outcome.result.get()) ?? [:]
        try await repository.commit(item.title, in: repository.desk(for: item.id))
        guard try await bringIn(item, repository, parts) else {
          throw CrewError.failed("It didn't fit together with what the others had done.")
        }
      } catch { throw Self.asCrewError(error) }
      await repository.clearDesk(of: item.id)
      update(id) { project in
        project.change(item.id) { ($0.state, $0.job, $0.step) = (.done, nil, nil) }
        project.decisions += Answer.strings(report["decisions"])
        project.notes += Answer.strings(report["left"])
      }
    } catch let error as CrewError {
      switch error {
      case .limit(let worker):
        // Not the fault of the piece. Somebody else goes on where this one was cut off.
        spent[worker] = Date(timeIntervalSinceNow: limits.rest.seconds)
        allowances = nil
        update(id) {
          $0.change(item.id) {
            ($0.state, $0.job, $0.attempts) = (.open, nil, max(0, $0.attempts - 1))
          }
        }
      case .unreachable where item.attempts < limits.attempts:
        try await Task.sleep(for: min(limits.look, .seconds(5)))
        update(id) { $0.change(item.id) { ($0.state, $0.job) = (.open, nil) } }
      default:
        let isOver = item.attempts >= limits.attempts
        update(id) {
          $0.change(item.id) { ($0.state, $0.job) = (isOver ? .failed : .open, nil) }
        }
        guard isOver else { return }
        // Without its beginning there's nothing to build on.
        if known[id]?.doneCount == 0 { throw error }
        await repository.clearDesk(of: item.id)
        // Whoever reviews it sees whether that's still missing. Often another piece has done it since.
        update(id) {
          $0.notes.append("“\(item.title)” couldn't be brought in: \(error.words.prefix(200))")
        }
      }
    }
  }

  /// One piece that couldn't be kept or begun isn't the end of the project.
  private static func asCrewError(_ error: any Error) -> any Error {
    (error as? CodingError).map { CrewError.failed($0.message) } ?? error
  }

  private func bringIn(
    _ item: CodingProject.Item, _ repository: Repository, _ parts: Parts
  ) async throws -> Bool {
    for _ in 0..<2 {
      if try await repository.take(item.id, title: item.title) { return true }
      let tangled = try await repository.bringNews(to: item.id)
      guard !tangled.isEmpty else { continue }
      guard let job = item.job else { return false }
      _ = try await parts.crew.goOn(job, Briefs.untangle(tangled))
      let desk = repository.desk(for: item.id)
      let isTangled = tangled.contains { file in
        (try? String(contentsOf: desk.appending(path: file), encoding: .utf8))?
          .contains("\n>>>>>>> ") ?? false
      }
      guard !isTangled else { return false }
      try await repository.commit("What the others did", in: desk)
    }
    return try await repository.take(item.id, title: item.title)
  }

  // MARK: Checking

  /// Builds and tests it here. What the workers say about it doesn't count.
  private func holdsUp(
    _ id: UUID, _ repository: Repository, _ parts: Parts
  ) async throws -> Bool {
    guard let project = known[id] else { return true }
    var fixes: [CodingProject.Item] = []
    for (command, isSetup) in project.setup.map({ ($0, true) })
      + project.checks.map({ ($0, false) })
    where fixes.isEmpty || !isSetup {
      try Task.checkCancellation()
      update(id) { ($0.phase, $0.status) = (.checking, "Checking: \(command)") }
      let result = try await parts.workshop.run(command, in: repository.folder)
      guard !result.isGood else { continue }
      let why = result.isTimedOut ? "It didn't end within a quarter of an hour." : ""
      fixes.append(
        CodingProject.Item(
          id: "", title: "Make “\(command)” work",
          brief:
            "`\(command)` fails in a fresh copy of the project. \(why) Find the cause and fix that, never the check itself. This is the end of what it prints:\n\n```\n\(result.tail())\n```",
          isFix: true))
      // Without its packages nothing else can work either.
      if isSetup { break }
    }
    try await repository.commit("Set up", in: repository.folder)
    return !sendBack(fixes, id)
  }

  /// Lets somebody judge it who hasn't built it.
  private func pleases(
    _ id: UUID, _ repository: Repository, _ parts: Parts
  ) async throws -> Bool {
    guard let project = known[id] else { return true }
    update(id) { ($0.phase, $0.status) = (.reviewing, "Reviewing") }
    if let showing = project.showing {
      let file = store.picture(of: id)
      if await parts.camera.picture(of: showing, in: repository.folder, to: file) {
        update(id) { $0.picture = file.path }
      }
    }
    // It has come back often enough. What's still open is in the report.
    guard project.round < limits.rounds else {
      update(id) { project in
        project.openPoints += project.items.filter { $0.state == .failed }.map(\.title)
        project.notes = []
      }
      return true
    }
    let builders = project.items.compactMap(\.worker)
    let most = CodingWorker.allCases.max { a, b in
      builders.count { $0 == a } < builders.count { $0 == b }
    }
    let answer: [String: JSONValue]
    do {
      answer = try await ask(
        id,
        Briefs.review(
          project, picture: known[id]?.picture, phone: store.phonePicture(of: id),
          size: await repository.size(since: nil)),
        title: "Review it", in: repository.folder, not: most, parts)
    } catch let error where error is CrewError || error is CodingError {
      // It's built, and it has passed its own checks. That nobody could judge it is no reason to throw it away.
      update(id) { $0.openPoints.append("Nobody has reviewed it") }
      return true
    }
    // It has seen the notes. What's true of them is among what it has found.
    update(id) { $0.notes = [] }
    guard answer["verdict"]?.stringValue != "good" else { return true }
    let fixes = (answer["findings"]?.arrayValue ?? []).prefix(6).compactMap { finding in
      finding["title"]?.stringValue.map { title in
        CodingProject.Item(
          id: "", title: title,
          brief: "Somebody has looked at the finished project and found this. Fix it.\n\n"
            + (finding["detail"]?.stringValue ?? title), isFix: true)
      }
    }
    return !sendBack(fixes, id)
  }

  /// Returns whether it goes back. When it has come back often enough, what's wrong is written down instead: an honest list is better than no end.
  private func sendBack(_ fixes: [CodingProject.Item], _ id: UUID) -> Bool {
    guard !fixes.isEmpty, let round = known[id]?.round else { return false }
    guard round < limits.rounds else {
      update(id) { $0.openPoints += fixes.map(\.title) }
      return false
    }
    update(id) { project in
      project.round += 1
      project.items += Self.named(fixes, "f\(project.items.count)")
    }
    return true
  }

  private func finish(_ id: UUID, _ repository: Repository, _ parts: Parts) async throws {
    guard let project = known[id] else { return }
    update(id) { ($0.phase, $0.status) = (.finishing, "Finishing") }
    let answer = try? await ask(
      id, Briefs.report(project), title: "Tell the owner", in: repository.folder, weight: .light,
      parts)
    try Task.checkCancellation()
    update(id) { project in
      project.summary = answer?["summary"]?.stringValue
      let decisions = Answer.strings(answer?["decisions"])
      if !decisions.isEmpty { project.decisions = decisions }
      // The same points in plain words. None of them may get lost on the way.
      let open = Answer.strings(answer?["open"])
      if !project.openPoints.isEmpty, !open.isEmpty { project.openPoints = open }
      if let start = answer?["howToStart"]?.stringValue { project.howToStart = start }
      project.openPoints = Array(NSOrderedSet(array: project.openPoints)) as? [String] ?? []
      (project.phase, project.status, project.finishedAt) = (.done, "Finished", Date())
    }
    guard let done = known[id] else { return }
    await owner.tell(
      OwnerNews(text: Self.words(for: done).finished(done), picture: done.picture))
  }

  // MARK: Workers

  private func parts() async -> Parts {
    if let assembled { return assembled }
    let new = await assemble()
    assembled = assembled ?? new
    return assembled ?? new
  }

  /// A question that's answered with a JSON object. Whoever answers with something else is asked again.
  private func ask(
    _ id: UUID, _ prompt: String, title: String, in folder: URL, weight: Job.Weight = .heavy,
    not other: CodingWorker? = nil, _ parts: Parts
  ) async throws -> [String: JSONValue] {
    var failed: CodingWorker? = other
    for attempt in 1...limits.attempts {
      let worker = try await choose(id, not: failed, parts)
      let name = Note<String?>(nil)
      do {
        var answer = try await run(
          Job(
            worker: worker, title: title, prompt: prompt, folder: folder, mayWrite: false,
            weight: weight), id, nil, parts, name: name)
        for _ in 0..<2 {
          if let object = Answer.object(in: answer) { return object }
          guard let job = name.value else { break }
          answer = try await parts.crew.goOn(job, Briefs.again)
        }
        failed = worker
      } catch CrewError.limit(let worker) {
        spent[worker] = Date(timeIntervalSinceNow: limits.rest.seconds)
        allowances = nil
      } catch let error as CrewError {
        guard attempt < limits.attempts else { throw error }
        failed = worker
      }
    }
    throw CodingError.failed("Neither Codex nor Claude gave an answer that could be used.")
  }

  /// Runs a job and keeps an eye on it. Somebody who hasn't moved for a long time is let go.
  private func run(
    _ job: Job, _ id: UUID, _ item: String?, _ parts: Parts, name: Note<String?> = Note(nil)
  ) async throws -> String {
    busy[job.worker, default: 0] += 1
    defer { busy[job.worker, default: 1] -= 1 }
    return try await withThrowingTaskGroup(of: String.self) { group in
      group.addTask {
        try await parts.crew.run(job) { given in
          name.value = given
          if let item { await self.update(id) { $0.change(item) { $0.job = given } } }
        }
      }
      group.addTask { [limits] in
        var (last, since) = ("", ContinuousClock.now)
        while true {
          try await Task.sleep(for: limits.look)
          guard let given = name.value else { continue }
          let step = await parts.crew.steps()[given] ?? ""
          if step != last { (last, since) = (step, .now) }
          if let item { await self.update(id) { $0.change(item) { $0.step = Self.plain(step) } } }
          if ContinuousClock.now - since > limits.patience { throw CrewError.stalled }
        }
      }
      defer { group.cancelAll() }
      guard let answer = try await group.next() else { throw CrewError.unreachable }
      return answer
    }
  }

  /// Whoever has the most allowance left and the least to do. When nobody has any, it waits until somebody does.
  private func choose(
    _ id: UUID, not other: CodingWorker?, _ parts: Parts
  ) async throws -> CodingWorker {
    var hasSaid = false
    while true {
      try Task.checkCancellation()
      let here = await parts.crew.members()
      let left = await allowances(parts)
      let now = Date()
      var able = here.filter { (left[$0]?.isLeft ?? true) && spent[$0].map { $0 < now } ?? true }
      if let only = known[id]?.only, able.contains(only) { return only }
      if able.count > 1, let other { able.remove(other) }
      func load(_ worker: CodingWorker) -> Int {
        // Two at the same time are rather one of each: they see different things, and it lasts longer.
        (left[worker]?.used ?? 40) + 60 * busy[worker, default: 0]
      }
      if let best = able.sorted(by: { $0.rawValue > $1.rawValue }).min(by: { load($0) < load($1) })
      {
        return best
      }
      update(id) {
        ($0.phase, $0.status) = (.waiting, "Waiting for Codex or Claude to have allowance")
      }
      if !hasSaid, let project = known[id] {
        hasSaid = true
        await owner.tell(OwnerNews(text: Self.words(for: project).waiting(project.title)))
      }
      allowances = nil
      try await Task.sleep(for: limits.rest)
      update(id) { $0.phase = .building }
    }
  }

  private func allowances(_ parts: Parts) async -> [CodingWorker: Allowance] {
    if let allowances, -allowances.at.timeIntervalSinceNow < 180 { return allowances.all }
    let all = await parts.crew.allowances()
    allowances = (Date(), all)
    return all
  }

  // MARK: The file

  func update(_ id: UUID, _ change: (inout CodingProject) -> Void) {
    guard var project = known[id] else { return }
    let before = project
    change(&project)
    guard project != before else { return }
    known[id] = project
    store.save(project)
    news.send(project)
    stayAwake()
  }

  private func stayAwake() {
    let isBusy = known.values.contains { !$0.phase.isOver && $0.phase != .waiting }
    if isBusy, vigil == nil {
      vigil = ProcessInfo.processInfo.beginActivity(
        options: .idleSystemSleepDisabled, reason: "Codex and Claude are building something")
    } else if !isBusy, let old = vigil {
      ProcessInfo.processInfo.endActivity(old)
      vigil = nil
    }
  }

  private func describe(_ id: UUID) {
    update(id) { project in
      let running = project.items.filter { $0.state == .running }.map { item in
        (item.worker.map { "\($0.name): " } ?? "") + item.title
      }
      if !running.isEmpty { project.status = running.joined(separator: " · ") }
    }
  }
}

/// A value two tasks share.
final class Note<Value: Sendable>: @unchecked Sendable {
  private let lock = NSLock()
  private var held: Value
  init(_ value: Value) { held = value }
  var value: Value {
    get { lock.withLock { held } }
    set { lock.withLock { held = newValue } }
  }
  /// Read and written in one go, so that nobody comes in between.
  @discardableResult
  func change<Result>(_ change: (inout Value) -> Result) -> Result {
    lock.withLock { change(&held) }
  }
}

extension CodingProject {
  mutating func change(_ item: String, _ change: (inout Item) -> Void) {
    guard let index = items.firstIndex(where: { $0.id == item }) else { return }
    change(&items[index])
  }

  /// Nobody works on it any more, but what they've done is still on their desks.
  mutating func reopen() {
    for index in items.indices where items[index].state == .running { items[index].state = .open }
  }
}

extension Duration {
  fileprivate var seconds: TimeInterval { TimeInterval(components.seconds) }
}

// MARK: - Names and words

extension Foreman {
  /// "Build me a website for my bakery with opening hours" → "bakery-website", "a little page that shows the current time" → "current-time"
  static func slug(_ text: String) -> String {
    let small: Set = [
      "a", "an", "the", "me", "us", "my", "our", "your", "please", "build", "make", "create",
      "write", "code", "program", "develop", "can", "could", "you", "i", "we", "want", "need",
      "would", "like", "new", "little", "small", "simple", "nice", "cool", "beautiful", "about",
      "shows", "show", "is", "has", "it", "some", "bau", "baue", "mir", "uns", "mach", "mache",
      "bitte", "programmier", "programmiere", "schreib", "erstell", "erstelle", "ein", "eine",
      "einen", "einem", "einer", "der", "die", "das", "den", "dem", "ich", "wir", "will", "brauche",
      "mein", "meine", "meinen", "meiner", "unser", "unsere", "unseren", "neue", "neuen", "kleine",
      "kleines", "kleinen", "einfache", "schone", "uber", "zeigt", "kaido", "hey",
    ]
    // What it's called comes before the first of these, and after it what it can do.
    let joints: Set = [
      "with", "that", "which", "where", "for", "and", "so", "in", "on", "to", "of", "from", "using",
      "mit", "fur", "und", "wo", "im", "auf", "zum", "zur", "dass", "damit", "von", "aus", "um",
    ]
    let kinds: Set = [
      "website", "webseite", "homepage", "page", "seite", "site", "app", "web", "webapp", "game",
      "spiel", "script", "skript", "tool", "programm", "bot", "api", "dashboard", "extension",
      "erweiterung", "plugin", "projekt", "project",
    ]
    let plain = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
      .replacing("ß", with: "ss")
    let words = plain.split { !$0.isLetter && !$0.isNumber }.map(String.init)
      .filter { $0.allSatisfy(\.isASCII) }
    var name: [String] = []
    var kind: String?
    for word in words.prefix(30) {
      if joints.contains(word) {
        if name.isEmpty { continue } else { break }
      }
      if kinds.contains(word) {
        kind = kind ?? word
      } else if !small.contains(word) {
        name.append(word)
      }
    }
    name = Array(name.prefix(3))
    if name.count < 2, let kind { name.append(kind) }
    if name.isEmpty { name = Array(words.prefix(3)) }
    return name.isEmpty ? "project" : String(name.joined(separator: "-").prefix(40))
  }

  static func mark(_ id: UUID) -> String { String(id.uuidString.prefix(6)).lowercased() }

  /// "bakery", or "bakery-2" when there's one already.
  static func free(_ folder: URL) -> URL {
    var (url, number) = (folder, 2)
    while (try? FileManager.default.contentsOfDirectory(atPath: url.path))?.isEmpty == false {
      url = folder.deletingLastPathComponent()
        .appending(path: "\(folder.lastPathComponent)-\(number)")
      number += 1
    }
    return url
  }

  /// Not the user's whole home, their documents or a disk: that would copy everything they have.
  static func isProject(_ folder: URL) -> Bool {
    let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
    let inside =
      folder.path.hasPrefix(home.path + "/") || folder.path.hasPrefix("/Volumes/")
      || folder.path.hasPrefix(FileManager.default.temporaryDirectory.path)
      || folder.path.hasPrefix("/private/")
    let whole = [
      "Documents", "Desktop", "Downloads", "Library", "Pictures", "Movies", "Music", "Applications",
    ].map { home.appending(path: $0).path }
    return inside && !whole.contains(folder.path)
      && !folder.path.hasPrefix(home.appending(path: "Library").path + "/")
  }

  /// Names that are good for folders and branches, whatever the planner has called them.
  static func named(_ items: [CodingProject.Item], _ prefix: String) -> [CodingProject.Item] {
    var names: [String: String] = [:]
    for (index, item) in items.enumerated() { names[item.id] = "\(prefix)-\(index + 1)" }
    return items.enumerated().map { index, item in
      var new = item
      new.id = "\(prefix)-\(index + 1)"
      new.after = item.after.compactMap { names[$0] }.filter { $0 != new.id }
      return new
    }
  }

  /// "4s · step 3 (2 cmds) · Bash: npm test" → "npm test"
  static func plain(_ step: String) -> String? {
    guard var last = step.components(separatedBy: " · ").last, step.contains(" · ") else {
      return nil
    }
    for start in ["Bash: ", "running: ", "tool ", "/bin/zsh -lc "] where last.hasPrefix(start) {
      last = String(last.dropFirst(start.count))
    }
    last = last.trimmingCharacters(in: CharacterSet(charactersIn: "'\" "))
    // Its own talk with agent-bridge is nobody's news.
    guard !last.isEmpty, !last.hasPrefix("agent-bridge"), !last.contains("cmds)") else {
      return nil
    }
    return String(last.prefix(120))
  }

  static func takesOver(_ words: String) -> Bool {
    words.lowercased().firstMatch(
      of: /take (it|that|this) over|merge (it|that|this)|put it into|übernimm|übernehmen|einbauen/)
      != nil
  }

  static func words(for project: CodingProject) -> any NewsWords {
    let recognizer = NLLanguageRecognizer()
    recognizer.processString(project.goal)
    return recognizer.dominantLanguage == .german ? GermanNews() : EnglishNews()
  }
}

/// The few sentences it says itself. Everything else is written by whoever has read the order.
protocol NewsWords: Sendable {
  func finished(_ project: CodingProject) -> String
  func stuck(_ title: String, _ why: String) -> String
  func waiting(_ title: String) -> String
}

struct EnglishNews: NewsWords {
  func finished(_ project: CodingProject) -> String {
    ["\(project.title) is finished. \(project.summary ?? "")"]
      .joined()
      + (project.openPoints.isEmpty
        ? "" : "\n\nStill open: \(project.openPoints.joined(separator: "; ")).")
      + (project.branch.map {
        "\n\nIt's on the branch \($0). Say “take it over” to put it into your folder."
      } ?? "") + (project.showing == nil ? "" : "\n\nSay “open it” to see it.")
  }
  func stuck(_ title: String, _ why: String) -> String { "\(title) is stuck. \(why)" }
  func waiting(_ title: String) -> String {
    "\(title) waits: Codex and Claude have no allowance left right now. I go on by myself as soon as one of them has."
  }
}

struct GermanNews: NewsWords {
  func finished(_ project: CodingProject) -> String {
    "\(project.title) ist fertig. \(project.summary ?? "")"
      + (project.openPoints.isEmpty
        ? "" : "\n\nNoch offen: \(project.openPoints.joined(separator: "; ")).")
      + (project.branch.map {
        "\n\nEs liegt auf dem Branch \($0). Sag „übernimm das“, dann kommt es in deinen Ordner."
      } ?? "") + (project.showing == nil ? "" : "\n\nSag „öffne es“, dann siehst du es.")
  }
  func stuck(_ title: String, _ why: String) -> String { "\(title) hängt fest. \(why)" }
  func waiting(_ title: String) -> String {
    "\(title) wartet: Codex und Claude haben gerade kein Kontingent mehr. Ich mache von allein weiter, sobald einer wieder kann."
  }
}
