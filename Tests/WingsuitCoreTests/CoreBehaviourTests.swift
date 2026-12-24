import AppKit
import Foundation
import Synchronization
import Testing

@_spi(Testing) @testable import WingsuitCore

private final class TestClock: Sendable {
  private let time = Mutex(MonotonicTime(nanoseconds: 1_000_000_000))
  var now: MonotonicTime { time.withLock { $0 } }
  func advance(_ duration: Duration) { time.withLock { $0 = $0 + duration } }
}

struct ReviewSessionTests {
  private let clock = TestClock()
  private let request = ReviewRequest(
    taskID: TaskID(), summary: "Send the mail", kind: .send, targetDescription: "Send button",
    source: .model)

  private func session() -> ReviewSession {
    ReviewSession(request: request, now: { [clock] in clock.now })
  }

  @Test func approvalIsImpossibleInTheFirstMoment() {
    let session = session()
    clock.advance(ReviewSession.minimumWait - .milliseconds(1))
    #expect(!session.canApprove)
    #expect(throws: ReviewError.tooEarly(remaining: .milliseconds(1))) {
      try session.approve(via: .returnKey)
    }
    #expect(session.outcomeIfResolved == nil)
    clock.advance(.milliseconds(1))
    #expect(session.canApprove)
  }

  @Test func nothingApprovesByItself() async throws {
    let session = session()
    clock.advance(.seconds(86_400))
    #expect(session.outcomeIfResolved == nil)
  }

  @Test func aReceiptIsGoodForOneMatchingAction() async throws {
    let session = session()
    clock.advance(.seconds(3))
    try session.approve(via: .approveButton)
    guard case .approved(let receipt) = await session.outcome() else {
      Issue.record("expected approval")
      return
    }
    let other = ReviewRequest(
      taskID: request.taskID, summary: "Delete", kind: .delete, targetDescription: "",
      source: .model)
    #expect(throws: ReviewError.receiptInvalid) { try receipt.redeem(for: other) }
    try receipt.redeem(for: request)
    #expect(throws: ReviewError.receiptInvalid) { try receipt.redeem(for: request) }
  }

  @Test func theFirstDecisionCounts() async {
    let session = session()
    session.cancel(.escapeKey)
    clock.advance(.seconds(5))
    #expect(throws: ReviewError.alreadyResolved) { try session.approve(via: .returnKey) }
    session.cancel(.cancelButton)
    guard case .cancelled(.escapeKey) = await session.outcome() else {
      Issue.record("expected the first cancellation")
      return
    }
  }

  @Test func cancellingTheTaskCancelsTheReview() async {
    let session = session()
    let waiting = Task { await session.outcome() }
    try? await Task.sleep(for: .milliseconds(20))
    waiting.cancel()
    #expect(await !waiting.value.isApproved)
    clock.advance(.seconds(5))
    #expect(!session.canApprove)
  }
}

struct BroadcasterTests {
  @Test func everySubscriberGetsEveryValue() async {
    let broadcaster = Broadcaster<Int>()
    let streams = (0..<3).map { _ in broadcaster.subscribe() }
    for value in 0..<100 { broadcaster.send(value) }
    broadcaster.finish()
    for stream in streams {
      var received: [Int] = []
      for await value in stream { received.append(value) }
      #expect(received == Array(0..<100))
    }
  }

  @Test func cancelledSubscribersAreForgotten() async {
    let broadcaster = Broadcaster<Int>()
    let stream = broadcaster.subscribe()
    let consumer = Task { for await _ in stream {} }
    #expect(broadcaster.subscriberCount == 1)
    consumer.cancel()
    await consumer.value
    #expect(broadcaster.subscriberCount == 0)
  }

  @Test func subscribingAfterTheEndFinishesAtOnce() async {
    let broadcaster = Broadcaster<Int>()
    broadcaster.finish()
    for await _ in broadcaster.subscribe() { Issue.record("unexpected value") }
  }
}

struct SettingsTests {
  private func defaults() -> UserDefaults {
    UserDefaults(suiteName: "wingsuit-tests-\(UUID().uuidString)")!
  }

  @Test func changesPersistAndAreAnnounced() async {
    let defaults = defaults()
    let store = UserDefaultsSettingsStore(defaults: defaults)
    var changes = store.changes().makeAsyncIterator()
    store.update { $0.actionSpeed = .fast }
    #expect(await changes.next()?.actionSpeed == .fast)
    #expect(UserDefaultsSettingsStore(defaults: defaults).current.actionSpeed == .fast)
  }

  @Test func theTwoSpeedsAreIndependent() {
    let store = UserDefaultsSettingsStore(defaults: defaults())
    store.update { $0.actionSpeed = .deliberate }
    #expect(store.current.modelSpeed == .standard)
    store.update { $0.modelSpeed = .fastest }
    #expect(store.current.actionSpeed == .deliberate)
  }

  @Test func damagedValuesFallBackOneByOne() throws {
    let json = #"{"actionSpeed":"warp","weeklyBudgetUSD":5,"future":true,"shortcut":3}"#
    let settings = try JSONDecoder().decode(WingsuitSettings.self, from: Data(json.utf8))
    #expect(settings.actionSpeed == .balanced)
    #expect(settings.weeklyBudgetUSD == 5)
    #expect(settings.shortcut == .optionUp)
  }

  @Test func safeDefaults() {
    let settings = WingsuitSettings()
    #expect(!settings.isLearningEnabled && !settings.keepsSessionLogs && !settings.spokenReplies)
    #expect(settings.weeklyBudgetUSD == 20)
  }

  @Test(arguments: [
    ("http://localhost:1234/v1", true), ("http://127.0.0.1:8080", true), ("http://127.1.2.3", true),
    ("https://[::1]:1/v1", true), ("http://LOCALHOST", true), ("http://localhost.evil.com", false),
    ("http://127.0.0.1.evil.com", false), ("http://user@localhost", false),
    ("http://localhost@evil.com", false), ("http://0.0.0.0", false), ("http://192.168.1.2", false),
    ("ftp://localhost", false), ("http://127.0.0.256", false), ("http://2130706433", false),
    ("http://10.0.0.1", false), ("file:///etc/passwd", false),
  ])
  func customEndpointsMustBeLoopback(address: String, allowed: Bool) throws {
    #expect(CustomEndpoint.isLoopback(try #require(URL(string: address))) == allowed)
  }
}

struct ConversationTests {
  private struct Displays: DisplayManaging {
    func displays() -> [DisplayInfo] { [GeometryTests.displays[0]] }
    func activeDisplay() async -> DisplayInfo? { displays()[0] }
    func changes() -> AsyncStream<[DisplayInfo]> { AsyncStream { $0.finish() } }
  }

  private func image(_ region: ScreenRect, _ size: PixelSize) -> EncodedImage {
    EncodedImage(
      data: Data([1]), format: .jpeg,
      geometry: FrameGeometry(displayID: 1, region: region, imageSize: size), frameSequence: 1,
      capturedAt: .now())
  }

  @Test func coordinatesFollowTheLastFullScreenshotNotZoomsOrKeyframes() {
    let full = GeometryTests.displays[0].frame
    var conversation = Conversation()
    #expect(conversation.coordinateGeometry(displays: Displays()) == nil)
    conversation.append(
      UserTurn(content: [
        .image(image(full, PixelSize(width: 1232, height: 800)), note: nil),
        .image(image(full, PixelSize(width: 616, height: 400)), note: "120 ms"),
      ]))
    let zoom = ToolResult(
      callID: "z", toolset: "computer",
      result: .image(
        image(
          ScreenRect(x: 0, y: 0, width: 300, height: 200), PixelSize(width: 1200, height: 800))))
    conversation.append(UserTurn(results: [zoom]))
    #expect(
      conversation.coordinateGeometry(displays: Displays())?.imageSize
        == PixelSize(width: 1232, height: 800))
  }

  @Test func compactionReplacesOnlyThePrefix() {
    var conversation = Conversation()
    for index in 0..<4 { conversation.append(UserTurn(content: [.instruction("\(index)")])) }
    conversation.compact(
      first: 3, into: CompactedHistory(providerID: "p", rawContent: Data(), summary: "s"))
    #expect(conversation.items.count == 2)
    guard case .compacted = conversation.items[0],
      case .user(let last) = conversation.items[1]
    else {
      Issue.record("wrong items")
      return
    }
    #expect(last.content == [.instruction("3")])
  }
}

struct AnnotationTests {
  @Test func shapesResolveToTheDesktop() throws {
    let geometry = GeometryTests.displays[0].geometry(imageSize: PixelSize(width: 756, height: 491))
    let shape = AnnotationShape(
      kind: .arrow, from: ImagePoint(x: 10, y: 10), to: ImagePoint(x: 100, y: 50), color: "yellow")
    let mark = try #require(Annotation(shape, geometry: geometry))
    #expect(
      mark.geometry == .line(from: ScreenPoint(x: 20, y: 20), to: ScreenPoint(x: 200, y: 100)))
    #expect(mark.color == .highlighterYellow)
    #expect(Annotation(AnnotationShape(kind: .circle), geometry: geometry) == nil)
  }

  @Test func theUsersColourIsTheDefault() throws {
    let geometry = GeometryTests.displays[0].geometry()
    let shape = AnnotationShape(kind: .badge, from: ImagePoint(x: 1, y: 1), text: "1")
    #expect(Annotation(shape, geometry: geometry)?.color == .markerRed)
    #expect(
      Annotation(shape, geometry: geometry, defaultColor: .inkWhite)?.color == .inkWhite)
  }

  @Test func coloursParse() {
    #expect(AnnotationColor(parsing: " Yellow ") == .highlighterYellow)
    #expect(AnnotationColor(parsing: "#0F0")?.rgba == RGBAColor(red: 0, green: 1, blue: 0))
    #expect(AnnotationColor(parsing: "#3D7BFF80")?.rgba.alpha == 128.0 / 255)
    #expect(AnnotationColor(parsing: "plaid") == nil)
    #expect(AnnotationColor(parsing: "#12") == nil)
  }

  @Test func handwritingFontIsBundled() {
    #expect(DesignTokens.Fonts.handwriting(size: 20).familyName == "Caveat")
  }
}

struct MeasurementTests {
  @Test func percentilesInterpolate() throws {
    let summary = try #require(LatencySummary(metric: .instantCommand, samples: [40, 10, 20, 30]))
    #expect(summary.p50 == 25)
    #expect(summary.minimum == 10 && summary.maximum == 40)
    #expect(summary.meetsTarget && !summary.failsBench)
    #expect(LatencySummary(metric: .instantCommand, samples: []) == nil)
    #expect(LatencySummary(metric: .instantCommand, samples: [63])?.failsBench == true)
    #expect(LatencySummary(metric: .instantCommand, samples: [62])?.failsBench == false)
  }

  @Test func theRecorderKeepsAFixedAmount() {
    let recorder = LatencyRecorder()
    for value in 0..<5000 { recorder.record(.watcherFrame, milliseconds: Double(value)) }
    #expect(recorder.samples(for: .watcherFrame).count <= LatencyRecorder.capacity)
    #expect(recorder.samples(for: .watcherFrame).last == 4999)
  }

  @Test func pricesAddUp() {
    let price = ModelPrice(
      input: 4, output: 20, cacheRead: 0.2, cacheWrite5m: 5, cacheWrite1h: 8)
    let usage = TokenUsage(
      input: 1_000_000, output: 100_000, cacheRead: 1_000_000, cacheWrite5m: 200_000,
      cacheWrite1h: 0)
    #expect(abs(price.cost(of: usage) - 7.2) < 1e-9)
    #expect(usage.promptTokens == 2_200_000)
  }

  @Test func modifiersParse() {
    #expect(KeyModifiers(names: "ctrl+shift") == [.control, .shift])
    #expect(KeyModifiers(names: "super") == .command)
    #expect(KeyModifiers(names: "ctrl+x") == nil)
    #expect(KeyModifiers([.command, .shift]).symbols == "⇧⌘")
  }

  @Test func filesStayInTheTestFolder() {
    #expect(ProcessInfo.processInfo.environment["WINGSUIT_HOME"] != nil)
    #expect(!AppPaths.logs.path.contains("Library/Application Support"))
  }
}
