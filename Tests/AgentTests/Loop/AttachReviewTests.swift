import CoreGraphics
import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import Agent

/// A file leaves the Mac for good, so the user has to see exactly where it's going, and it may only go
/// there.
@Suite(.timeLimit(.minutes(1))) struct AttachReviewTests {
  private static let body = ScreenRect(x: 200, y: 300, width: 800, height: 400)

  private static let mail = AXSnapshot(
    app: AppInfo(bundleID: "com.example.mail", name: "Post", pid: 100), windowTitle: "New Message",
    elements: [
      AXElement(
        id: "to", role: "TextField", label: "To",
        frame: ScreenRect(x: 200, y: 200, width: 400, height: 24), isEditable: true),
      AXElement(
        id: "body", role: "TextArea", label: "Message", frame: body, isFocused: true,
        isEditable: true),
    ], focusedID: "body")

  /// Every attachment needs an approval, as with the real rules.
  private static let share: @Sendable (ProposedAction, ReviewDeclaration?) -> SafetyVerdict = {
    proposal, _ in
    guard case .attachFile = proposal.action else { return .allow }
    return .review(.share, summary: "Review report.pdf in Post.", rule: "share")
  }

  /// Pixels of the picture, which is half the size of the display.
  private static let drop = ImagePoint(x: 300, y: 250)

  private func rig(
    _ provider: StagedProvider, _ answer: RigReviewer.Answer = .ignore, on scene: AXSnapshot = mail
  ) -> EngineRig {
    EngineRig(provider: provider, reviews: answer, snapshot: scene, rule: Self.share)
  }

  private func attachments(_ rig: EngineRig) -> [AgentAction] {
    rig.tools[ToolCatalog.attachFile.name]?.runs.value ?? []
  }

  /// Asks for one attachment and returns its card, once it can be approved.
  private func card(
    _ rig: EngineRig, _ provider: StagedProvider, at point: ImagePoint?
  ) async throws -> ReviewSession {
    _ = await rig.run("attach the report")
    let first = await provider.next()
    first.call(.attachFile(path: "/files/report.pdf", at: point))
    first.finish()
    let session = try #require(await rig.openReview())
    await rig.wait("the three seconds") { session.canApprove }
    return session
  }

  private func finish(_ provider: StagedProvider) async -> ActionResult? {
    let reply = await provider.next()
    reply.call(.done)
    reply.finish()
    return reply.request.lastUserTurn?.results.first?.result
  }

  @Test(arguments: [drop, nil])
  func theCardShowsWhereTheFileGoes(_ point: ImagePoint?) async throws {
    let provider = StagedProvider()
    let rig = rig(provider)
    let session = try await card(rig, provider, at: point)
    #expect(session.request.targetRect == Self.body)
    #expect(session.request.thumbnail != nil)
    #expect(session.request.targetDescription == "Attaching report.pdf to Message")
    #expect(attachments(rig).isEmpty)
    // The overlay hears about it a moment later.
    await rig.wait("the outline") {
      await MainActor.run { rig.overlay.calls.contains(.highlight(Self.body)) }
    }
    try session.approve(via: .approveButton)
    let result = await finish(provider)
    #expect(result?.isError == false)
    #expect(attachments(rig) == [.attachFile(path: "/files/report.pdf", at: point)])
  }

  private static let page = AXSnapshot(
    app: AppInfo(bundleID: "com.example.browser", name: "Browser", pid: 7),
    elements: [
      AXElement(
        id: "page", role: "WebArea", label: "Upload",
        frame: ScreenRect(x: 0, y: 40, width: 1512, height: 900))
    ])

  @Test func aLargeAreaIsNotOutlinedInsteadOfTheSpot() async throws {
    let provider = StagedProvider()
    let rig = rig(provider, on: Self.page)
    let session = try await card(rig, provider, at: Self.drop)
    let spot = try #require(session.request.targetRect)
    #expect(spot.contains(ScreenPoint(x: 600, y: 500)) && spot.area < 5000)
    try session.approve(via: .approveButton)
    #expect(await finish(provider)?.isError == false)
    #expect(attachments(rig).count == 1)
  }

  @Test func aPageThatScrolledAwayGetsNoFile() async throws {
    let provider = StagedProvider()
    let rig = rig(provider, on: Self.page)
    let session = try await card(rig, provider, at: Self.drop)
    // The page has the same name and size, but something else is at that point now.
    rig.frames.push(
      SyntheticFrame.make(sequence: 2, at: rig.clock.now()) { context in
        context.setFillColor(CGColor(gray: 0.2, alpha: 1))
        context.fill(CGRect(x: 500, y: 450, width: 200, height: 100))
      })
    try session.approve(via: .approveButton)
    #expect(await finish(provider)?.text.contains("has changed") == true)
    #expect(attachments(rig).isEmpty)
  }

  enum Change: CaseIterable, Sendable { case focus, label, position, window }

  @Test(arguments: Change.allCases, [drop, nil])
  func nothingIsAttachedOnceThePlaceChanged(_ change: Change, _ point: ImagePoint?) async throws {
    let provider = StagedProvider()
    let rig = rig(provider)
    let session = try await card(rig, provider, at: point)
    // The watcher misses it, so only the last look before the action can notice.
    rig.accessibility.tree.update { tree in
      switch change {
      case .focus:
        tree?.focusedID = "to"
        tree?.elements[0].isFocused = true
        tree?.elements[1].isFocused = false
      case .label: tree?.elements[1].label = "Reply to everyone"
      case .position:
        tree?.elements[1].frame = ScreenRect(x: 900, y: 300, width: 500, height: 400)
      case .window: tree?.windowTitle = "Another Message"
      }
    }
    try session.approve(via: .approveButton)
    let result = await finish(provider)
    // A drop goes to its point, wherever the keyboard is.
    if change == .focus, point != nil {
      #expect(result?.isError == false && attachments(rig).count == 1)
    } else {
      #expect(result?.text.contains("has changed") == true)
      #expect(attachments(rig).isEmpty)
    }
  }

  @Test(arguments: [drop, nil])
  func theCardClosesWhenThePlaceDisappears(_ point: ImagePoint?) async throws {
    let provider = StagedProvider()
    let rig = rig(provider)
    let session = try await card(rig, provider, at: point)
    rig.accessibility.tree.update {
      $0?.elements.removeLast()
      $0?.focusedID = nil
    }
    rig.watcher.send(
      .changed(
        ScreenChange(
          region: Self.body, tiles: TileSet([1]), magnitude: 0.5, frameSequence: 2,
          at: rig.clock.now())))
    await rig.wait("the card to close") { session.outcomeIfResolved != nil }
    guard case .cancelled(.targetChanged)? = session.outcomeIfResolved else {
      Issue.record("closed for another reason")
      return
    }
    #expect(await finish(provider)?.isError == true)
    #expect(attachments(rig).isEmpty)
  }

  @Test func aPointOutsideThePictureNeverReachesTheUser() async throws {
    let provider = StagedProvider()
    let rig = rig(provider, .cancel)
    _ = await rig.run("attach the report")
    let first = await provider.next()
    first.call(.attachFile(path: "/files/report.pdf", at: ImagePoint(x: 5000, y: 10)))
    first.finish()
    #expect(await finish(provider)?.isError == true)
    #expect(rig.reviewer.sessions.value.isEmpty && attachments(rig).isEmpty)
  }

  @Test func aNoIsAboutTheFileAndNotAboutTheField() async throws {
    let provider = StagedProvider()
    let rig = rig(provider, .cancel)
    _ = await rig.run("attach the report")
    for (index, name) in ["report", "report", "report", "photo"].enumerated() {
      let reply = await provider.next()
      if index == 3 { rig.reviewer.answer.value = .approve }
      reply.call(.attachFile(path: "/files/\(name).pdf", at: Self.drop))
      reply.finish()
    }
    #expect(await finish(provider)?.isError == false)
    // The third attempt wasn't shown to the user any more. The other file was.
    #expect(rig.reviewer.sessions.value.count == 3)
    #expect(attachments(rig) == [.attachFile(path: "/files/photo.pdf", at: Self.drop)])
  }
}
