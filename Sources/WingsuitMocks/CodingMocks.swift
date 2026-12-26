import Foundation
import WingsuitCore

/// Leads projects that exist only in the test.
public final class MockCoding: CodingLeading {
  public let orders = Locked<[CodingOrder]>([])
  public let told = Locked<[String]>([])
  public let stopped = Locked<[UUID]>([])
  public let continued = Locked<[UUID]>([])
  public let all: Locked<[CodingProject]>
  private let news = Broadcaster<CodingProject>()

  public init(_ all: [CodingProject] = []) { self.all = Locked(all) }

  public func start(_ order: CodingOrder) async throws -> CodingProject {
    orders.update { $0.append(order) }
    let project = CodingProject(goal: order.goal, title: order.name ?? "New", folder: "/tmp/new")
    change(project)
    return project
  }
  public func projects() async -> [CodingProject] { all.value }
  public func tell(_ project: UUID, _ words: String) async throws -> String {
    told.update { $0.append(words) }
    return "Noted. It's done next."
  }
  public func stop(_ project: UUID) async { stopped.update { $0.append(project) } }
  public func goOn(_ project: UUID) async { continued.update { $0.append(project) } }
  public let opened = Locked<[UUID]>([])
  public func open(_ project: UUID) async throws { opened.update { $0.append(project) } }
  public func changes() -> AsyncStream<CodingProject> { news.subscribe() }
  public func team() async -> [CodingMember] { [] }
  public let folders = Locked<[String]>([])
  public func places() -> [String] { folders.value }

  public func change(_ project: CodingProject) {
    all.update { all in
      all.removeAll { $0.id == project.id }
      all.insert(project, at: 0)
    }
    news.send(project)
  }
}

/// A phone in the test's hand.
public final class MockPhone: PhoneTalking {
  public let news = Locked<[OwnerNews]>([])
  public let questions = Locked<[OwnerQuestion]>([])
  /// What's pressed when it asks. Nil never presses anything.
  public let answer: Locked<String?>
  public let connected = Locked(true)
  /// How long it takes until somebody presses it.
  public let delay = Locked(Duration.zero)
  public let listens = Locked(false)
  private let written = Broadcaster<String>()

  public init(answer: String? = nil) { self.answer = Locked(answer) }

  public var isConnected: Bool { connected.value }
  public func words() -> AsyncStream<String> { written.subscribe() }
  public func listen() async { listens.update { $0 = true } }
  public func write(_ words: String) { written.send(words) }
  public func tell(_ news: OwnerNews) async { self.news.update { $0.append(news) } }
  public func ask(_ question: OwnerQuestion) async -> String? {
    questions.update { $0.append(question) }
    if let answer = answer.value {
      try? await Task.sleep(for: delay.value)
      return answer
    }
    try? await Task.sleep(for: question.patience)
    return nil
  }
}
