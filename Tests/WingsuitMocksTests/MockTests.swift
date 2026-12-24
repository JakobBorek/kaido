import CoreGraphics
import CoreVideo
import Foundation
import Testing
import WingsuitCore

@testable import WingsuitMocks

/// Other modules' tests are only as good as the mocks, so the mocks have tests too.
struct MockTests {
  private func request(_ conversation: Conversation = Conversation()) -> ModelRequest {
    ModelRequest(
      taskID: TaskID(), turn: 1, system: SystemPrompt(base: "test"), conversation: conversation)
  }

  @Test func theProviderStreamsItsScriptInOrder() async throws {
    let provider = MockProvider([
      MockTurn(text: "On it", actions: [.openApp(name: "Safari"), .computer(.screenshot)])
    ])
    var names: [String] = []
    var finished: AssistantTurn?
    for try await event in provider.stream(request()) {
      switch event {
      case .toolCall(let call): names.append(call.name)
      case .finished(let turn): finished = turn
      default: break
      }
    }
    #expect(names == ["open_app", "screenshot"])
    #expect(finished?.stopReason == .toolUse)
    #expect(finished?.toolCalls.count == 2)
    #expect(provider.requests.value.count == 1)
  }

  @Test func theProviderEndsTheTaskWhenTheScriptRunsOut() async throws {
    var actions: [AgentAction] = []
    for try await event in MockProvider().stream(request()) {
      if case .toolCall(let call) = event { actions.append(try call.action.get()) }
    }
    #expect(actions == [.taskDone(summary: "Done")])
  }

  @Test func aScriptedFailureArrivesAfterTheCallsBeforeIt() async {
    let provider = MockProvider([
      MockTurn(
        actions: [.say(text: "a"), .say(text: "b")], failure: (afterCalls: 1, error: .overloaded))
    ])
    var calls = 0
    await #expect(throws: ProviderError.overloaded) {
      for try await event in provider.stream(request()) {
        if case .toolCall = event { calls += 1 }
      }
    }
    #expect(calls == 1)
  }

  @Test func actionsCanBeInterrupted() async {
    let actuator = MockActuator(duration: .seconds(10))
    let running = Task {
      try await actuator.perform(.type("hello"), speed: .balanced)
    }
    try? await Task.sleep(for: .milliseconds(20))
    actuator.interrupt()
    await #expect(throws: ActuationError.interrupted) { try await running.value }
    #expect(actuator.performed.value.isEmpty)
  }

  @Test func theReviewerCannotApproveEarly() async {
    let session = ReviewSession(
      request: ReviewRequest(
        taskID: TaskID(), summary: "Send", kind: .send, targetDescription: "Send", source: .model))
    let start = MonotonicTime.now()
    let outcome = await MockReviewer(.approve).present(session)
    #expect(outcome.isApproved)
    #expect(MonotonicTime.now() - start >= ReviewSession.minimumWait)
  }

  @Test func passwordFieldsAreRefused() async {
    let accessibility = MockAccessibility(
      AXSnapshot(
        app: AppInfo(bundleID: nil, name: "Test", pid: 1),
        elements: [
          AXElement(
            id: "e1", role: "TextField", value: "hunter2",
            frame: ScreenRect(x: 0, y: 0, width: 10, height: 10), isSecure: true, isEditable: true)
        ]))
    #expect(accessibility.tree.value?["e1"]?.value == nil)
    await #expect(throws: AccessibilityError.secureField("e1")) {
      try await accessibility.setValue("e1", to: "x")
    }
  }

  @Test func syntheticFramesShowWhatWasDrawn() throws {
    let frame = SyntheticFrame.make { context in
      context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
      context.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
    }
    let buffer = frame.pixels.buffer
    CVPixelBufferLockBaseAddress(buffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    let base = try #require(CVPixelBufferGetBaseAddress(buffer))
      .assumingMemoryBound(to: UInt8.self)
    let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
    // BGRA: red in the top-left corner, the light background in the bottom-right one.
    let topLeft = 10 * rowBytes + 10 * 4
    let bottomRight = 480 * rowBytes + 700 * 4
    #expect(base[topLeft + 2] == 255)
    #expect(base[topLeft] == 0)
    #expect(base[bottomRight] > 200)
  }

  @Test func frameHistoryAndTaps() async throws {
    let source = MockFrameSource()
    let seen = Locked(0)
    let tap = source.addTap { _ in seen.update { $0 += 1 } }
    try await source.start(CaptureConfiguration(displayID: 1))
    let start = MonotonicTime.now()
    source.push(SyntheticFrame.make(sequence: 2, at: start + .milliseconds(5)))
    #expect(source.latestFrame?.sequence == 2)
    #expect(source.frames(since: start).map(\.sequence) == [2])
    tap.cancel()
    source.push(SyntheticFrame.make(sequence: 3))
    #expect(seen.value == 2)
  }

  @Test func theMockVoiceSpeaksEveryWordOnce() async {
    let voice = MockVoice()
    let events = voice.events()
    await voice.say("open Safari please")
    var final: String?
    for await event in events {
      if case .transcript(let update) = event, update.isFinal {
        final = update.text
        break
      }
    }
    #expect(final == "open Safari please")
  }

  @Test func theFullSetOfMocksFitsTogether() async throws {
    let dependencies = AgentDependencies.mock()
    #expect(dependencies.tools.count == ToolCatalog.all.count - 7)
    try await dependencies.frames.start(CaptureConfiguration(displayID: 1))
    #expect(try !dependencies.screenshots.latestScreenshot().data.isEmpty)
    let provider = try await dependencies.provider(.claude)
    #expect(provider.descriptor.id == "mock")
  }
}
