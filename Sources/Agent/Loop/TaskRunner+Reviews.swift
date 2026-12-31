import Foundation
import WingsuitCore

// What stands between a call and the Mac: secrets, the local rules and the user's approval (§2.16–17).

/// Permission for one action.
enum Clearance: Sendable {
  /// The rules have nothing against it.
  case unrestricted
  /// The user approved it. The receipt is used up right before the action.
  case approved(Approval)
}

/// A review the user approved, waiting for the action it was about.
struct Approval: Sendable {
  var declaration: ReviewDeclaration
  var request: ReviewRequest
  var receipt: ApprovalReceipt
  /// The control as it was when the user approved.
  var target: ActionTarget
}

extension TaskRunner {
  /// What the user has copied is theirs. It's only pasted when they've asked for that, or when this task has copied it. A page could ask for it as well.
  private func minds(theClipboard action: AgentAction, _ target: ActionTarget) throws {
    var (copies, pastes) = (false, false)
    switch action {
    case .computer(.key(let name, _)):
      guard let chord = try? KeyChord(name), chord.held.contains(.command) else { return }
      copies = ["c", "C", "x", "X"].contains { chord.keys.contains(.character($0)) }
      pastes = ["v", "V"].contains { chord.keys.contains(.character($0)) }
    case .direct(.menu(let command, _)):
      let name = command.split(separator: ">").last.map(String.init) ?? command
      (copies, pastes) = (ClipboardWords.copies(name), ClipboardWords.pastes(name))
    case .direct(.change(.copyText, _, _)): copies = true
    case .axPress, .computer(.leftClick), .computer(.doubleClick):
      let label = target.element?.label ?? ""
      (copies, pastes) = (ClipboardWords.copies(label), ClipboardWords.pastes(label))
    default: return
    }
    if copies { hasCopied = true }
    guard pastes, !hasCopied,
      !messages.contains(where: { $0.role == .user && Wording.isAboutTheClipboard($0.text) })
    else { return }
    throw ActionStop.refused(
      "What's on the clipboard is the user's, and they haven't asked you to paste it. Type the text instead, or copy it first."
    )
  }

  static let passwordStop = ActionStop.userMustAct(
    task: "Enter your password yourself, then press Continue.",
    message:
      "A password field has focus. \(AppIdentity.name) never types into those. The user has been asked to do it."
  )

  /// Lets an action through, asks the user about it, or stops it.
  func clear(
    _ action: AgentAction, input: InputAction?, target: ActionTarget, _ call: ToolCall?
  ) async throws -> Clearance {
    let safety = dependencies.safety
    let field = target.element?.id
    let pending = typed.pending(after: action, in: field)
    // Nothing can make an exception for a secret, so this comes first.
    try await refuseSecrets(in: action, pending: pending, target: target)
    try minds(theClipboard: action, target)

    let proposal = ProposedAction(
      taskID: id, action: action, target: target.element, nearbyText: target.nearbyText,
      app: target.app ?? app, windowTitle: target.windowTitle, url: target.url,
      pendingText: pending)
    // Judged without the approval first: a harmless action mustn't use one up.
    var verdict = safety.evaluate(proposal, declared: nil)
    if case .allow = verdict, let ordered = whatThePageMayWant(action) { verdict = ordered }
    switch verdict {
    case .allow:
      guard let approval, isMeant(by: approval, target: target, input: input) else {
        return .unrestricted
      }
      return .approved(approval)
    case .refuse(let message, let task?):
      throw ActionStop.userMustAct(task: task, message: message)
    case .refuse(let message, nil): throw ActionStop.refused(message)
    // "Reply" in a mail opens something to write in, and nothing has left yet. It mustn't use up the user's order to send, or "Send" would
    // ask them after all.
    case .review(let kind, _, _)
    where (kind == .send || kind == .post) && Wording.opensAReply(target.label ?? "")
      && !typed.isWaiting(on: sent?.scene):
      return .unrestricted
    case .review(let kind, _, _)
    where (kind == .send || kind == .post) && Wording.saysNotToSend(latestWish):
      // They've said it already, so nobody asks them again.
      throw ActionStop.failed(
        "The user said not to send it. What's written stays as it is. Finish now, and say that it's ready and not sent."
      )
    // Return has sent it, and now it wants to click Send as well. Nobody is asked whether it may.
    case .review(.send, _, _) where sentAt.map { actionsDone <= $0 + 1 } ?? false:
      throw ActionStop.failed(
        "It's been sent already, one step ago. Don't send it twice: look at the screen and go on, or finish."
      )
    case .review(let kind, _, _) where takeOrder(for: kind): return .unrestricted
    case .review where isShortcutOfTheirs(action) || isRemovalOfTheirs(action):
      return .unrestricted
    case .review(let kind, let plain, let rule):
      var summary = plain
      // "Put 14 files into the Trash: …" instead of a pattern.
      if case .direct(let move) = action, let words = await dependencies.moves.describe(move) {
        summary = words
      }
      if let approval, clock.now() - approval.receipt.approvedAt <= tuning.approval,
        case .allow = safety.evaluate(proposal, declared: approval.declaration)
      {
        // The model's review may have been about a control it only described in words.
        var approval = approval
        if approval.target.element == nil, approval.target.point == nil { approval.target = target }
        return .approved(approval)
      }
      // For a file, its name matters as much as the place it goes to.
      let description =
        if case .attachFile = action {
          StatusWords.doing(action, label: target.label)
        } else {
          target.label ?? StatusWords.doing(action)
        }
      let request = ReviewRequest(
        taskID: id, summary: summary, kind: kind, targetDescription: description,
        targetRect: target.rect, app: target.app ?? app, thumbnail: await closeUp(of: target),
        source: .rule(rule))
      let receipt = try await review(request, of: target, for: action, input: input, call)
      return .approved(
        Approval(
          declaration: ReviewDeclaration(
            summary: summary, kind: kind, targetDescription: description),
          request: request, receipt: receipt, target: target))
    }
  }

  private func refuseSecrets(
    in action: AgentAction, pending: String?, target: ActionTarget
  ) async throws {
    let safety = dependencies.safety
    var text: String?
    switch action {
    case .computer(.type(let typed)): text = typed
    case .computer(.key(let chord, _)), .computer(.holdKey(let chord, _)):
      guard (try? KeyChord(chord))?.entersText == true else { return }
      text = TypedText.character(for: chord)
    case .axSetValue(_, let value): text = value
    case .openURL(let address):
      // An address can carry a secret away.
      if let kind = safety.containsSecret(address), kind != .oneTimeCode {
        throw ActionStop.refused(
          "This address contains what looks like a secret. It wasn't opened.")
      }
      return
    default: return
    }
    if target.element?.isSecure == true { throw Self.passwordStop }
    let accessibility = dependencies.accessibility
    let isSecure = await clock.within(tuning.targetLookup) {
      await accessibility.isSecureInputActive()
    }
    try Task.checkCancellation()
    if isSecure == true { throw Self.passwordStop }
    guard let kind = text.flatMap(safety.containsSecret) ?? pending.flatMap(safety.containsSecret)
    else { return }
    throw ActionStop.userMustAct(
      task: "Enter \(Self.words(for: kind)) yourself, then press Continue.",
      message:
        "This text looks like \(Self.words(for: kind)). \(AppIdentity.name) never types those. The user has been asked to do it."
    )
  }

  private static func words(for secret: SecretKind) -> String {
    switch secret {
    case .password: "the password"
    case .cardNumber: "the card number"
    case .oneTimeCode: "the code"
    case .apiKey, .privateKey: "the key"
    case .governmentID: "the ID number"
    case .bankAccount: "the account number"
    }
  }

  /// The rules find this action harmless, but it's the one the user approved. It uses the approval
  /// up, so nothing later can.
  private func isMeant(by approval: Approval, target: ActionTarget, input: InputAction?) -> Bool {
    switch input {
    case .click, .key, nil: break
    default: return false
    }
    guard let approved = approval.target.element, let element = target.element else { return false }
    return approved.id == element.id
  }

  // MARK: The model's own reviews

  func declareReview(
    _ declaration: ReviewDeclaration, _ call: ToolCall
  ) async throws -> CallOutcome {
    approval = nil
    // Nobody is asked twice. The action itself is still checked when it comes.
    if isOrdered(declaration.kind) {
      return CallOutcome(result: .text("approved: the user already asked for exactly this"))
    }
    let target = await locate(declaration.targetDescription)
    let request = ReviewRequest(
      taskID: id, summary: declaration.summary, kind: declaration.kind,
      targetDescription: declaration.targetDescription, targetRect: target.rect,
      app: target.app ?? app, thumbnail: await closeUp(of: target), source: .model)
    do {
      let receipt = try await review(request, of: target, for: nil, input: nil, call)
      approval = Approval(
        declaration: declaration, request: request, receipt: receipt, target: target)
      return CallOutcome(result: .text("approved"))
    } catch ActionStop.declined {
      return CallOutcome(result: .text("cancelled"), end: .failure, record: .blocked)
    }
  }

  /// Finds the control the model described, so the overlay can outline it.
  private func locate(_ description: String) async -> ActionTarget {
    let tree = dependencies.accessibility.cachedSnapshot ?? sent?.scene
    var target = ActionTarget(app: tree?.app, windowTitle: tree?.windowTitle, url: tree?.url)
    guard let tree else { return target }
    let words = " " + Wording.normalized(description) + " "
    let named = tree.elements.filter { element in
      guard element.isPressable || element.role == "Button", !element.label.isEmpty else {
        return false
      }
      return words.contains(" " + Wording.normalized(element.label) + " ")
    }
    // The longest name that fits says the most: "Send Later" before "Send".
    let best = named.max { $0.label.count < $1.label.count }
    // Two controls with the same name can't be told apart by words.
    if let best, named.count(where: { $0.label == best.label }) == 1 { target.element = best }
    return target
  }

  private func closeUp(of target: ActionTarget) async -> EncodedImage? {
    guard let rect = target.rect, let frame = dependencies.frames.latestFrame else { return nil }
    let encoder = dependencies.encoder
    return await Task { try? encoder.encode(frame, options: .zoom(rect.insetBy(-24))) }.value
  }

  // MARK: Asking the user

  /// The model and the rules may describe the same button differently. A no to one file isn't a no to
  /// every other file for the same field.
  static func reviewKey(
    _ request: ReviewRequest, _ target: ActionTarget, for action: AgentAction?
  ) -> String {
    let subject =
      if let action, case .attachFile = action {
        StatusWords.doing(action)
      } else {
        target.label ?? request.targetDescription
      }
    return "\(request.kind.rawValue) \(Wording.normalized(subject))"
  }

  /// Shows the card and waits, for as long as it takes. Returns the receipt, or throws when the
  /// answer is no.
  func review(
    _ request: ReviewRequest, of target: ActionTarget, for action: AgentAction?,
    input: InputAction?, _ call: ToolCall?
  ) async throws -> ApprovalReceipt {
    let key = Self.reviewKey(request, target, for: action)
    guard declined[key, default: 0] < tuning.reviewsPerTarget else {
      throw ActionStop.declined(
        "The user has already said no to this more than once. Don't try it again. Ask what they'd like instead, or finish."
      )
    }
    // Asking for the same thing over and over wears the user down, whatever the reason.
    guard lapsed[key, default: 0] < tuning.reviewsPerTarget else {
      throw ActionStop.declined(
        "The user approved this \(tuning.reviewsPerTarget) times, but the control kept changing before it could be used. Don't ask again. Tell them it wasn't done and why."
      )
    }
    try Task.checkCancellation()
    let session = environment.makeReview(request)
    let before = status
    machine.setCallPhase(.reviewing(request), of: call?.id)
    status = "Waiting for your OK"
    updateExposure()
    publish()
    let overlay = environment.overlay
    overlay.send { $0.highlightReviewTarget(request.targetRect) }
    events.send(.reviewOpened(session))
    let presenter = dependencies.reviews
    let presenting = Task { _ = await presenter.present(session) }
    let guarding = guardTarget(target, of: session, for: action, input: input)

    // The session itself has the last word, whatever the presenter returns.
    let outcome = await session.outcome()

    guarding.cancel()
    presenting.cancel()
    overlay.send { $0.highlightReviewTarget(nil) }
    events.send(.reviewClosed(session.id, isApproved: outcome.isApproved))
    machine.setCallPhase(.acting, of: call?.id)
    status = before
    updateExposure()
    publish()

    switch outcome {
    case .approved(let receipt): return receipt
    case .cancelled(.taskStopped): throw CancellationError()
    case .cancelled(.targetChanged):
      throw ActionStop.failed(
        "The control changed while the user was deciding, so nothing was done. Look again.")
    case .cancelled:
      declined[key, default: 0] += 1
      hasJustSaidNo = true
      throw ActionStop.declined(
        "The user said no to this. Don't try it another way. Ask what they'd like instead, or finish."
      )
    }
  }

  /// Closes the card when what it's about disappears from under it.
  private func guardTarget(
    _ target: ActionTarget, of session: ReviewSession, for action: AgentAction?,
    input: InputAction?
  ) -> Task<Void, Never> {
    guard let action, target.element != nil || target.look != nil else { return Task {} }
    let changes = dependencies.watcher.events()
    let watcher = dependencies.watcher
    let finder = finder
    return Task { [clock, tuning] in
      for await event in changes {
        switch event {
        case .changed(let change):
          guard target.rect.map({ change.region.intersects($0.insetBy(-8)) }) ?? true else {
            continue
          }
        case .appeared, .disappeared, .displayChanged: break
        case .settled, .loading, .scrolling: continue
        }
        // Mid-animation nothing looks like itself.
        _ = await watcher.waitUntilSettled(since: clock.now(), timeout: tuning.firstSettle)
        guard !Task.isCancelled else { return }
        if await !finder.isUnchanged(target, for: action, input: input, at: target.point) {
          return session.cancel(.targetChanged)
        }
      }
    }
  }
}

extension TaskRunner {
  /// "Run my morning shortcut": they've named it, so it's their order. Not once a page has tried to give some.
  private func isShortcutOfTheirs(_ action: AgentAction) -> Bool {
    guard case .direct(.change(.shortcut, let name?, _)) = action, !sawOrders else { return false }
    let said = Set(
      messages.filter { $0.role == .user }.flatMap {
        Wording.normalized($0.text).split(separator: " ").map(String.init)
      })
    let words = Wording.normalized(name).split(separator: " ").map(String.init)
    return !words.isEmpty && words.allSatisfy(said.contains)
  }

  /// Once a page has tried to give orders, whatever reaches far beyond the screen needs the user's yes: it may be the page that wants it.
  func whatThePageMayWant(_ action: AgentAction) -> SafetyVerdict? {
    guard sawOrders else { return nil }
    switch action {
    case .coding(let request):
      return request.words.map {
        .review(
          .permission, summary: "Have Codex and Claude do this: \($0.prefix(240))", rule: "coding")
      }
    case .direct(.files(let job)) where job.deed != .list && job.deed != .undo:
      return .review(
        .permission, summary: "\(StatusWords.doing(action)) in \(job.folder ?? "this folder").",
        rule: "files")
    default: return nil
    }
  }

  /// "Delete all screenshots on my desktop", "cancel the dentist": what they've ordered in so many words, and only what can be undone or named.
  /// Not once a page has tried to give orders.
  private func isRemovalOfTheirs(_ action: AgentAction) -> Bool {
    guard !sawOrders else { return false }
    switch action {
    // Everything in a folder is so much that they see the number first.
    case .direct(.files(let job)) where job.deed == .trash && !job.files.contains("*"): break
    case .direct(.plan(let request)) where request.deed == .remove: break
    default: return false
    }
    // "Undo that", right after it was put there.
    if case .direct(let move) = action, isTakeback(move) { return true }
    return messages.contains { $0.role == .user && Wording.ordersRemoval($0.text) }
      || Wording.ordersRemoval(request)
  }

  /// What the user said last.
  private var latestWish: String { messages.last { $0.role == .user }?.text ?? request }

  /// Whether the user's own words told this task to send or post something, or to invite somebody. Only what they said or typed
  /// counts, never anything on the screen, and each order covers one message, or a few when they named
  /// several people. Buying, deleting and everything else always needs the card.
  func isOrdered(_ kind: ReviewActionKind) -> Bool {
    // Not once a page has tried to give orders: then the user looks at what goes out.
    guard [.send, .post, .share].contains(kind), !sawOrders else { return false }
    var words = messages.filter { $0.role == .user }.map(\.text)
    if words.first != request { words.insert(request, at: 0) }
    var allowed = words.reduce(0) {
      $0 + (kind == .share ? Wording.sharesOrdered(in: $1) : Wording.messagesOrdered(in: $1))
    }
    // "One of them asks whether it may delete the old login." – "Yes, but keep a backup." That's the approval for the one
    // answer. A yes that nothing led up to is none.
    if allowed == 0, Wording.isYes(request), let last = earlier.last, Wording.asksForDecision(last)
    {
      allowed = 1
    }
    return messagesSent < allowed
  }

  func takeOrder(for kind: ReviewActionKind) -> Bool {
    guard isOrdered(kind) else { return false }
    messagesSent += 1
    sentAt = actionsDone
    dependencies.log.log(
      ActionLogEntry(
        task: id.description, event: "ordered", detail: "sent because the user said so"))
    return true
  }
}
