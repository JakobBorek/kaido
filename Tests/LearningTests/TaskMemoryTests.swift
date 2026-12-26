import Foundation
import Testing
import WingsuitCore

@testable import Learning

@Suite struct TaskMemoryTests {
  private let file = FileManager.default.temporaryDirectory
    .appending(path: UUID().uuidString).appending(path: "past-tasks.jsonl")

  /// The file with the model for meaning is built, not part of the source.
  private static let model = URL(filePath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "build/meaning/meaning.bin")
  private static let hasModel = FileManager.default.fileExists(atPath: model.path)

  /// The ten tasks, read once for all questions.
  private static let filled = Task {
    let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).jsonl")
    let before = TaskMemory(file: file, meaning: model)
    for task in tasks { await before.keep(task) }
    let memory = TaskMemory(file: file, meaning: model)
    _ = await memory.all()
    try? FileManager.default.removeItem(at: file)
    return memory
  }

  private func clean() { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

  /// As after a new start of the app: tasks of the same run are in every request anyway.
  private func remembered(_ tasks: [PastTask], meaning: URL? = nil) async -> TaskMemory {
    let before = TaskMemory(file: file, meaning: meaning)
    for task in tasks { await before.keep(task) }
    return TaskMemory(file: file, meaning: meaning)
  }

  private static let tasks = [
    ("Write to Anna that I'm ten minutes late", "Sent: I'm running ten minutes late."),
    ("Book the flight to Lisbon for March 14", "Booked, 14 March at 9:40, seat 12A."),
    ("Schreib Tom, dass die Präsentation fertig ist", "Ist raus an Tom."),
    ("Find a birthday present for Mia, she likes pottery", "A pottery class or a glaze set."),
    ("Order the blue running shoes, size 43", "Ordered, they arrive Tuesday."),
    ("Make a study plan for the biology exam", "Six days, one chapter each."),
    ("Send the invoice to Mr. Keller", "Sent to Mr. Keller, invoice 2041."),
    ("Cancel the gym membership", "Cancelled, it ends on 31 January."),
    ("Find a recipe for vegan lasagna", "Found one with lentils, 45 minutes."),
    ("Rechne aus, was die Renovierung vom Bad kostet", "Zusammen etwa 8.400 Euro."),
  ].enumerated().map { index, task in
    PastTask(
      request: task.0, answer: task.1, at: Date(timeIntervalSinceNow: Double(index - 40) * 86_400))
  }

  @Test(
    .enabled(if: hasModel),
    arguments: [
      ("what was the thing about Portugal", "Lisbon"), ("are my sneakers here yet", "shoes"),
      ("let's go on with school stuff, the cells chapter", "biology"),
      ("what did she want for her birthday again", "Mia"),
      ("am I still paying for the fitness studio", "gym"),
      ("I'm hungry, what was that pasta thing", "lasagna"),
      ("how much was the bathroom going to be", "Bad"), ("Flug umbuchen", "Lisbon"),
    ])
  func comesToMindInOtherWords(_ words: String, _ meant: String) async {
    let memory = await Self.filled.value
    let found = await memory.recall(words, before: nil, limit: 3)
    #expect(found.first?.request.contains(meant) == true, "\(found.map(\.request))")
    clean()
  }

  @Test(.enabled(if: hasModel)) func noticesWhereAConversationIsHeading() async {
    let memory = await Self.filled.value
    let found = await memory.recall(
      "and what did she like again?", before: "Mia's birthday is on Sunday", limit: 2)
    #expect(found.first?.request.contains("Mia") == true, "\(found.map(\.request))")
    clean()
  }

  /// Without the model a name is still enough.
  @Test func wordsAloneFindIt() async {
    let memory = await remembered(Self.tasks)
    #expect(
      await memory.recall("did Keller pay", before: nil, limit: 3).map(\.id) == [Self.tasks[6].id])
    #expect(await memory.recall("go back", before: nil, limit: 3).isEmpty)
    #expect(await memory.recall("Keller", before: nil, limit: 0).isEmpty)
    clean()
  }

  @Test func tasksOfThisRunAreLeftOut() async {
    let memory = TaskMemory(file: file, meaning: nil)
    await memory.keep(Self.tasks[6])
    #expect(await memory.recall("did Keller pay", before: nil, limit: 3).isEmpty)
    for _ in 0..<TaskMemory.running {
      await memory.keep(PastTask(request: "Something", answer: "Else"))
    }
    #expect(await memory.recall("did Keller pay", before: nil, limit: 3).count == 1)
    clean()
  }

  @Test func onlyTheUserCanReadItAndItCanBeForgotten() async throws {
    let memory = await remembered(Self.tasks)
    let rights = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions]
    #expect(rights as? Int == 0o600)
    #expect(await memory.all().first?.id == Self.tasks.last?.id, "newest first")
    await memory.forget([Self.tasks[6].id])
    #expect(await memory.recall("did Keller pay", before: nil, limit: 3).isEmpty)
    let new = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions]
    #expect(new as? Int == 0o600)
    #expect(await TaskMemory(file: file, meaning: nil).all().count == Self.tasks.count - 1)
    await memory.forget(nil)
    #expect(await memory.all().isEmpty)
    #expect(!FileManager.default.fileExists(atPath: file.path))
    clean()
  }

  @Test func secretsAndASwitchedOffMemoryLeaveNothingBehind() async {
    let careful = TaskMemory(file: file, meaning: nil, isSecret: { $0.contains("hunter2") })
    await careful.keep(PastTask(request: "Log in with hunter2", answer: "Done"))
    await careful.keep(PastTask(request: "What's my password", answer: "It's hunter2"))
    let off = TaskMemory(file: file, meaning: nil, isOn: { false })
    await off.keep(Self.tasks[0])
    #expect(!FileManager.default.fileExists(atPath: file.path))
    clean()
  }

  private func names(_ memory: TaskMemory, _ app: String) async -> [String: [String]] {
    Dictionary(
      uniqueKeysWithValues: await memory.places(in: app, about: "").map { ($0.name, $0.behind) })
  }

  /// "The clock makes me nervous" brings the tab with the timer to the front.
  @Test(.enabled(if: hasModel)) func theTabThatFitsComesFirst() async {
    let memory = TaskMemory(file: file, meaning: Self.model)
    let app = "com.example.quiz"
    await memory.keep(["Skip question", "Use joker"], behind: "Round", in: app)
    await memory.keep(["Challenge a friend"], behind: "Ranking", in: app)
    await memory.keep(["Level", "Topic", "Timer"], behind: "Settings page", in: app)
    await memory.finishPlaces()
    #expect(
      await memory.places(in: app, about: "the clock makes me nervous").first?.name
        == "Settings page")
    #expect(
      await memory.places(in: app, about: "I want to play against Tom").first?.name == "Ranking")
    let later = TaskMemory(file: file, meaning: Self.model)
    #expect(await later.places(in: app, about: "skip this question").first?.name == "Round")
    clean()
  }

  @Test func whereThingsAreInAnApp() async throws {
    let places = file.deletingLastPathComponent().appending(path: "places.json")
    let memory = TaskMemory(file: file, meaning: nil, isSecret: { $0.contains("hunter2") })
    await memory.keep(["Data abroad", "Zone"], behind: "Travel", in: "com.example.mobile")
    await memory.keep(["hunter2"], behind: "Secrets", in: "com.example.mobile")
    await memory.keep(["Dark"], behind: "Appearance", in: "com.apple.settings")
    await memory.finishPlaces()
    let rights = try FileManager.default.attributesOfItem(atPath: places.path)[.posixPermissions]
    #expect(rights as? Int == 0o600)
    let later = TaskMemory(file: file, meaning: nil)
    #expect(await names(later, "com.example.mobile") == ["Travel": ["Data abroad", "Zone"]])
    #expect(await later.places(in: "com.example.other", about: "").isEmpty)
    // The app has changed since.
    await later.keep(["Roaming"], behind: "Travel", in: "com.example.mobile")
    #expect(await names(later, "com.example.mobile") == ["Travel": ["Roaming"]])
    for number in 0..<60 {
      await later.keep(["Name"], behind: "Door \(number)", in: "com.example.big")
    }
    #expect(await later.places(in: "com.example.big", about: "").count == TaskMemory.mostDoors)
    let off = TaskMemory(file: file, meaning: nil, isOn: { false })
    await off.keep(["Name"], behind: "Door", in: "com.example.off")
    #expect(await off.places(in: "com.example.mobile", about: "").isEmpty)
    await later.forget(nil)
    #expect(await later.places(in: "com.example.mobile", about: "").isEmpty)
    #expect(!FileManager.default.fileExists(atPath: places.path))
    clean()
  }

  @Test func aDamagedLineLosesOnlyItself() async throws {
    _ = await remembered(Array(Self.tasks.prefix(3)))
    var data = try Data(contentsOf: file)
    data += Data(#"{"task":{"id":"#.utf8)
    try data.write(to: file)
    #expect(await TaskMemory(file: file, meaning: nil).all().count == 3)
    clean()
  }

  @Test(arguments: [
    ("What did we do yesterday?", -1), ("was haben wir gestern gemacht", -1),
    ("What did I ask you this morning?", 0), ("was war das, was hast du vorgestern gefunden", -2),
  ])
  func aDayIsMeant(_ words: String, _ day: Int) throws {
    let now = Date()
    let time = try #require(PastTime.asked(words, now: now))
    let start = Calendar.current.startOfDay(for: now)
    #expect(time.start == Calendar.current.date(byAdding: .day, value: day, to: start))
  }

  @Test(arguments: ["open yesterday's file", "Write to Anna: see you today", "last week's report"])
  func aDayInATaskIsNotAQuestion(_ words: String) { #expect(PastTime.asked(words) == nil) }

  @Test func yesterdayBringsUpItsTasks() async {
    let yesterday = PastTask(
      request: "Water the plants", answer: "Noted.", at: Date(timeIntervalSinceNow: -86_400))
    let memory = await remembered(Self.tasks + [yesterday])
    let found = await memory.recall("What did we do yesterday?", before: nil, limit: 3)
    #expect(found.map(\.id) == [yesterday.id])
    clean()
  }

  @Test(.enabled(if: hasModel)) func meaningIsQuick() throws {
    let meaning = try #require(Meaning(contentsOf: Self.model))
    let vector = meaning.vector("Book the flight to Lisbon")
    #expect(vector.count == Meaning.dimension)
    #expect(abs(vector.reduce(0) { $0 + $1 * $1 } - 1) < 0.001)
    #expect(meaning.vector("").count == Meaning.dimension)
    #expect(meaning.vector("日本語 🎉").count == Meaning.dimension)
    #expect(meaning.vector(String(repeating: "word ", count: 5000)).count == Meaning.dimension)
  }

  @Test func aWrongFileIsNoModel() throws {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("MEANING1".utf8 + [UInt8](repeating: 255, count: 5000)).write(to: file)
    #expect(Meaning(contentsOf: file) == nil)
    clean()
  }
}
