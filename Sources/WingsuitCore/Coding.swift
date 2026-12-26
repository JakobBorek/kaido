import Foundation

/// Who writes the code: the command line tools the user is signed in to.
public enum CodingWorker: String, Sendable, Hashable, Codable, CaseIterable {
  case codex, claude

  public var name: String { self == .codex ? "Codex" : "Claude" }
  public var other: CodingWorker { self == .codex ? .claude : .codex }
}

/// A piece of software somebody has ordered. Others plan it, build it and check it while the user does something else, and it outlives a restart.
public struct CodingProject: Sendable, Hashable, Codable, Identifiable {
  public enum Phase: String, Sendable, Hashable, Codable, CaseIterable {
    case planning, building, checking, reviewing, finishing
    /// Nobody has allowance left, or the internet is gone. It goes on by itself.
    case waiting
    case done, stopped, failed

    public var isOver: Bool { self == .done || self == .stopped || self == .failed }
  }

  /// One piece of the work, small enough for one worker.
  public struct Item: Sendable, Hashable, Codable, Identifiable {
    public enum State: String, Sendable, Hashable, Codable { case open, running, done, failed }
    public var id: String
    public var title: String
    /// Everything the worker has to know. It sees nothing of what the others are told.
    public var brief: String
    /// What has to be there first.
    public var after: [String]
    public var state: State
    public var worker: CodingWorker?
    /// Its name at agent-bridge.
    public var job: String?
    public var attempts: Int
    /// Not in the plan: a check or a review has found something.
    public var isFix: Bool
    /// What its worker says it's doing right now. Only while it's running.
    public var step: String?

    public init(
      id: String, title: String, brief: String, after: [String] = [], state: State = .open,
      worker: CodingWorker? = nil, job: String? = nil, attempts: Int = 0, isFix: Bool = false
    ) {
      (self.id, self.title, self.brief, self.after) = (id, title, brief, after)
      (self.state, self.worker, self.job) = (state, worker, job)
      (self.attempts, self.isFix) = (attempts, isFix)
    }
  }

  /// How the finished thing is looked at: a command that starts it and an address, or a page to open.
  public struct Showing: Sendable, Hashable, Codable {
    public var start: String?
    public var url: String?
    public var page: String?

    public init(start: String? = nil, url: String? = nil, page: String? = nil) {
      (self.start, self.url, self.page) = (start, url, page)
    }
  }

  public var id: UUID
  /// What the user said.
  public var goal: String
  public var title: String
  /// Where the user finds it.
  public var folder: String
  /// The user has named one of the two. Nil: whoever has more allowance.
  public var only: CodingWorker?
  /// Its own branch in a project that was there before. Nil for a new one.
  public var branch: String?
  public var phase: Phase
  /// What's happening now, in one line.
  public var status: String
  public var items: [Item]
  /// Commands that make it ready to run, and commands that have to succeed.
  public var setup: [String]
  public var checks: [String]
  public var showing: Showing?
  /// How often a check or a review has sent it back.
  public var round: Int
  /// What was decided without asking, for the user.
  public var decisions: [String]
  /// What everybody who works on it keeps to: names, files, the look. The user doesn't need it.
  public var rules: [String]
  /// What the workers say isn't finished. Whoever reviews it finds out what's true of it.
  public var notes: [String]
  /// What the user has said since, and nobody has worked in yet.
  public var wishes: [String]
  public var openPoints: [String]
  public var summary: String?
  public var howToStart: String?
  /// A picture of the finished thing.
  public var picture: String?
  public var startedAt: Date
  public var finishedAt: Date?
  /// When the user has heard of it, if they weren't there when it was finished.
  public var seenAt: Date?

  /// They've just been told "Say “open it” to see it", so for five minutes these two words mean just that.
  public var isNews: Bool {
    guard phase == .done, let time = [finishedAt, seenAt].compactMap(\.self).max() else {
      return false
    }
    return -time.timeIntervalSinceNow < 300
  }

  public init(
    id: UUID = UUID(), goal: String, title: String, folder: String, branch: String? = nil,
    phase: Phase = .planning, status: String = "", items: [Item] = [], startedAt: Date = Date()
  ) {
    (self.id, self.goal, self.title, self.folder, self.branch) = (id, goal, title, folder, branch)
    (self.phase, self.status, self.items, self.startedAt) = (phase, status, items, startedAt)
    (setup, checks, round, decisions, rules) = ([], [], 0, [], [])
    (notes, wishes, openPoints) = ([], [], [])
  }

  public var doneCount: Int { items.count { $0.state == .done } }
  /// 0 to 1. A review may add something, so it never says that everything is done before it is.
  public var progress: Double {
    if phase == .done { return 1 }
    guard !items.isEmpty else { return 0.03 }
    return min(0.95, 0.05 + 0.9 * Double(doneCount) / Double(items.count))
  }
}

/// A file from an older version lacks what has been added since. That's no reason to lose a project.
extension CodingProject {
  public init(from decoder: any Decoder) throws {
    let file = try decoder.container(keyedBy: CodingKeys.self)
    func list(_ key: CodingKeys) -> [String] {
      (try? file.decodeIfPresent([String].self, forKey: key)) ?? []
    }
    func words(_ key: CodingKeys) -> String? {
      try? file.decodeIfPresent(String.self, forKey: key)
    }
    let goal = try file.decode(String.self, forKey: .goal)
    self.init(
      id: try file.decode(UUID.self, forKey: .id), goal: goal, title: words(.title) ?? goal,
      folder: try file.decode(String.self, forKey: .folder), branch: words(.branch),
      phase: (try? file.decode(Phase.self, forKey: .phase)) ?? .stopped,
      status: words(.status) ?? "",
      items: (try? file.decodeIfPresent([Item].self, forKey: .items)) ?? [],
      startedAt: (try? file.decode(Date.self, forKey: .startedAt)) ?? Date())
    (setup, checks, decisions, rules) = (
      list(.setup), list(.checks), list(.decisions), list(.rules)
    )
    (notes, wishes, openPoints) = (list(.notes), list(.wishes), list(.openPoints))
    round = (try? file.decodeIfPresent(Int.self, forKey: .round)) ?? 0
    showing = try? file.decodeIfPresent(Showing.self, forKey: .showing)
    (summary, howToStart, picture) = (words(.summary), words(.howToStart), words(.picture))
    finishedAt = try? file.decodeIfPresent(Date.self, forKey: .finishedAt)
    seenAt = try? file.decodeIfPresent(Date.self, forKey: .seenAt)
  }
}

/// What the user wants built, changed or repaired.
public struct CodingOrder: Sendable, Hashable {
  /// In the user's own words, with everything they said about it.
  public var goal: String
  /// A project that's there already. Nil makes a new one.
  public var folder: String?
  /// What a new one is called.
  public var name: String?
  /// "In Claude": only this one works on it.
  public var only: CodingWorker?

  public init(
    goal: String, folder: String? = nil, name: String? = nil, only: CodingWorker? = nil
  ) {
    (self.goal, self.folder, self.name, self.only) = (goal, folder, name, only)
  }
}

/// What a model or the user can ask of the one who leads the projects. Without a name the newest project is meant.
public enum CodingRequest: Sendable, Hashable {
  case start(CodingOrder)
  case status(project: String?)
  case change(project: String?, words: String)
  case stop(project: String?)
  case goOn(project: String?)
  case open(project: String?)

  /// What Codex and Claude would be told.
  public var words: String? {
    switch self {
    case .start(let order): order.goal
    case .change(_, let words): words
    case .status, .stop, .goOn, .open: nil
    }
  }
}

public enum CodingError: Error, Sendable, Hashable {
  /// One sentence for the user.
  case unavailable(String)
  case failed(String)

  public var message: String {
    switch self {
    case .unavailable(let why), .failed(let why): why
    }
  }
}

/// Leads coding projects from the first word to the finished thing. Implemented in `Crew`.
public protocol CodingLeading: Sendable {
  func start(_ order: CodingOrder) async throws -> CodingProject
  /// The newest first.
  func projects() async -> [CodingProject]
  /// A change, or a question about how far it is. Works while it's being built and afterwards. Returns what to tell the user.
  func tell(_ project: UUID, _ words: String) async throws -> String
  func stop(_ project: UUID) async
  func goOn(_ project: UUID) async
  /// Shows the finished thing: its page, or what it answers once it's been started. Without either, its folder.
  func open(_ project: UUID) async throws
  func changes() -> AsyncStream<CodingProject>
  /// Who could work here, and how much they have left.
  func team() async -> [CodingMember]
  /// The names of the user's own projects, where they keep them.
  func places() -> [String]
  /// The user was away when something was finished, and has just heard of it.
  func wasSeen() async
}

extension CodingLeading {
  public func places() -> [String] { [] }
  public func wasSeen() async {}
}

public struct CodingMember: Sendable, Hashable, Identifiable {
  public var worker: CodingWorker
  public var isInstalled: Bool
  /// How much of its plan is used up, in percent. Nil when nobody says.
  public var used: Int?
  public var id: CodingWorker { worker }

  public init(worker: CodingWorker, isInstalled: Bool, used: Int? = nil) {
    (self.worker, self.isInstalled, self.used) = (worker, isInstalled, used)
  }
}

/// Connects the user's phone. Implemented in `Crew`.
public protocol PhoneConnecting: Sendable {
  /// Whose key it is: the name of the bot, without the @.
  func name(of key: String) async throws -> String
  /// The address that opens the chat on the phone. Pressing Start there connects it.
  func invitation(to bot: String) async -> URL?
  func connections() -> AsyncStream<Int>
  func greet() async throws
  func stop() async
}

extension CodingLeading {
  /// Does what's asked and returns what to tell whoever asked.
  public func answer(_ request: CodingRequest, isGerman: Bool = false) async throws -> String {
    func say(_ english: String, _ german: String) -> String { isGerman ? german : english }
    if case .start(let order) = request {
      let project = try await start(order)
      if let one = project.only?.name {
        return say(
          "\(one) has begun with “\(project.title)”. It plans, builds and checks it by itself. You hear from me when it's done.",
          "\(one) hat mit „\(project.title)“ angefangen. Es wird geplant, gebaut und geprüft. Ich melde mich, wenn es fertig ist."
        )
      }
      return say(
        "Codex and Claude have begun with “\(project.title)”. They plan, build and check it by themselves. You hear from me when it's done.",
        "Codex und Claude haben mit „\(project.title)“ angefangen. Sie planen, bauen und prüfen alles selbst. Ich melde mich, wenn es fertig ist."
      )
    }
    let all = await projects()
    let none = CodingError.failed(
      say("There's no coding project yet.", "Es gibt noch kein Programmierprojekt."))
    func find(_ name: String?) throws -> CodingProject {
      guard let name = name?.lowercased(), !name.isEmpty else {
        // The one they're at. Else the last one.
        guard let one = all.first(where: { !$0.phase.isOver }) ?? all.first else { throw none }
        return one
      }
      let words = Set(name.split { !$0.isLetter && !$0.isNumber })
      let best = all.max { a, b in a.fits(words) < b.fits(words) }
      guard let best, best.fits(words) > 0 else {
        guard !all.isEmpty else { throw none }
        let names = all.prefix(8).map(\.title).joined(separator: ", ")
        throw CodingError.failed(
          say(
            "No project is called \(name). There's: \(names).",
            "Kein Projekt heißt \(name). Es gibt: \(names)."))
      }
      return best
    }
    switch request {
    case .start: return ""
    case .status(let name): return try find(name).report(isGerman: isGerman)
    case .change(let name, let words): return try await tell(find(name).id, words)
    case .stop(let name):
      let project = try find(name)
      await stop(project.id)
      return say(
        "“\(project.title)” has stopped. What's done so far is kept.",
        "„\(project.title)“ ist angehalten. Was fertig ist, bleibt.")
    case .goOn(let name):
      let project = try find(name)
      await goOn(project.id)
      return say("“\(project.title)” goes on.", "„\(project.title)“ geht weiter.")
    case .open(let name):
      let project = try find(name)
      try await open(project.id)
      return say("Here's “\(project.title)”.", "Hier ist „\(project.title)“.")
    }
  }
}

extension CodingProject {
  fileprivate func fits(_ words: Set<Substring>) -> Int {
    let mine = "\(title) \(URL(filePath: folder).lastPathComponent)".lowercased()
      .split { !$0.isLetter && !$0.isNumber }
    return words.count { mine.contains($0) }
  }

  /// How far it is, in a few sentences.
  public func report(isGerman: Bool = false) -> String {
    func say(_ english: String, _ german: String) -> String { isGerman ? german : english }
    let name = say("“\(title)”", "„\(title)“")
    var lines: [String] = []
    switch phase {
    case .done:
      lines.append(say("\(name) is finished.", "\(name) ist fertig.") + " \(summary ?? "")")
    case .stopped:
      lines.append(
        say(
          "\(name) is stopped, \(doneCount) of \(items.count) pieces are done.",
          "\(name) ist angehalten, \(doneCount) von \(items.count) Teilen sind fertig."))
    case .failed: lines.append(say("\(name) is stuck.", "\(name) hängt fest.") + " \(status)")
    case .waiting:
      lines.append(
        say(
          "\(name) waits until Codex or Claude has allowance again.",
          "\(name) wartet, bis Codex oder Claude wieder Kontingent hat."))
    case .planning: lines.append(say("\(name) is being planned.", "\(name) wird gerade geplant."))
    case .checking: lines.append(say("\(name) is being tested.", "\(name) wird gerade getestet."))
    case .reviewing:
      lines.append(
        say("\(name) is built and being reviewed.", "\(name) ist gebaut und wird geprüft."))
    case .finishing: lines.append(say("\(name) is nearly finished.", "\(name) ist fast fertig."))
    case .building:
      let running = items.filter { $0.state == .running && $0.worker != nil }
      if items.count == 1, let worker = running.first?.worker {
        lines.append(
          say("\(worker.name) is building \(name).", "\(worker.name) baut gerade \(name)."))
        break
      }
      lines.append(
        say(
          "\(name): \(doneCount) of \(items.count) pieces are done.",
          "\(name): \(doneCount) von \(items.count) Teilen sind fertig."))
      // "Claude is on “Opening hours” and Codex is on “Prices”."
      let who = running.compactMap { item in
        item.worker.map {
          say("\($0.name) is on “\(item.title)”", "\($0.name) sitzt an „\(item.title)“")
        }
      }
      if !who.isEmpty {
        let locale = Locale(identifier: isGerman ? "de_DE" : "en_GB")
        lines.append(who.formatted(.list(type: .and).locale(locale)) + ".")
      }
    }
    if phase.isOver, !openPoints.isEmpty {
      lines.append(
        say("Still open: ", "Noch offen: ") + openPoints.joined(separator: "; ") + ".")
    }
    if phase == .done, showing != nil {
      lines.append(say("Say “open it” to see it.", "Sag „öffne es“, dann siehst du es."))
    }
    return lines.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
  }
}

/// Reaches the user wherever they are: in the bar while they're at the Mac, else on their phone.
public protocol OwnerLine: Sendable {
  func tell(_ news: OwnerNews) async
  /// The answer they chose, or nil when nobody answered in time.
  func ask(_ question: OwnerQuestion) async -> String?
}

/// The user's phone: news go out, and what they write comes in.
public protocol PhoneTalking: OwnerLine {
  var isConnected: Bool { get async }
  func words() -> AsyncStream<String>
  /// Hears what's written, from now on.
  func listen() async
  /// "Kaido is typing…", so they know that it has arrived.
  func showBusy() async
}

extension PhoneTalking {
  public func showBusy() async {}
}

public struct OwnerNews: Sendable, Hashable {
  public var text: String
  /// The path of a picture that goes along.
  public var picture: String?
  public init(text: String, picture: String? = nil) {
    (self.text, self.picture) = (text, picture)
  }
}

public struct OwnerQuestion: Sendable, Hashable {
  public var text: String
  public var picture: String?
  public var answers: [String]
  /// How long it waits before it goes on without an answer.
  public var patience: Duration
  public init(
    text: String, picture: String? = nil, answers: [String] = ["Yes", "No"],
    patience: Duration = .seconds(480)
  ) {
    (self.text, self.picture, self.answers, self.patience) = (text, picture, answers, patience)
  }
}

/// Nobody to lead: in tests and in the practice window.
public struct NoCoding: CodingLeading {
  public init() {}
  public func start(_ order: CodingOrder) async throws -> CodingProject {
    throw CodingError.unavailable("Coding projects aren't available here.")
  }
  public func projects() async -> [CodingProject] { [] }
  public func tell(_ project: UUID, _ words: String) async throws -> String { "" }
  public func stop(_ project: UUID) async {}
  public func goOn(_ project: UUID) async {}
  public func open(_ project: UUID) async throws {}
  public func changes() -> AsyncStream<CodingProject> { AsyncStream { $0.finish() } }
  public func team() async -> [CodingMember] { [] }
}

/// Why the phone can't be connected, in words for the user.
public protocol PhoneProblem: Error {
  var message: String { get }
}
