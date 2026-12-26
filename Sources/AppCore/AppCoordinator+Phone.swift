import Foundation
import ShellUI
import WingsuitCore

/// The phone is one more way to talk to the app, beside the microphone and the bar. What's written or said there is done here, and whoever has asked hears
/// there how it went.
extension AppCoordinator {
  func followPhone() {
    guard let phone = dependencies.phone else { return }
    Task { await phone.listen() }
    // One after the other, so "and make it blue" never overtakes what it's about.
    follow(phone.words()) { owner, words in
      let before = owner.phoneWork
      owner.phoneWork = Task {
        await before?.value
        await owner.heard(words, from: phone)
      }
    }
  }

  /// What the user has said on the phone, and in which language they're told what came of it.
  private struct Voice {
    var words: String
    var isGerman: Bool
    var phone: any PhoneTalking

    func say(_ english: String, _ german: String) async {
      await phone.tell(OwnerNews(text: isGerman ? german : english))
    }
  }

  private func heard(_ words: String, from phone: any PhoneTalking) async {
    let voice = Voice(words: words, isGerman: Tongue.isGerman(words), phone: phone)
    guard dependencies.safety.containsSecret(words) == nil else {
      return await voice.say(
        "That looks like a password or a code. I don't do anything with it, and you'd better delete the message.",
        "Das sieht nach einem Passwort oder Code aus. Damit mache ich nichts, und du löschst die Nachricht besser."
      )
    }
    // The answer to what a task has asked there.
    if let question = state.question, phoneTasks.contains(question.task) {
      state.question = nil
      return await agent.answer(question.task, with: words)
    }
    // Something was in the way, and now they say "go on".
    let held = state.tasks.first { phoneTasks.contains($0.id) && $0.state.isHeld }
    if let held, Self.saysGoOn(words) { return await agent.resume(held.id) }
    // "Thanks" and "cool" ask for nothing. Taken for a wish, they'd have a finished project built once more.
    if SmallTalk.isThanks(words) { return }
    await phone.showBusy()
    let before = phoneWords
    phoneWords = (words, Date())
    if await isAboutProjects(voice, before: before) { return }
    guard !dependencies.settings.current.phoneOnlyCodes else { return await onlyCode(voice) }
    await doHere(voice)
  }

  // MARK: Projects

  /// Orders for software, and everything about what's being built. They need no screen, so it works while the Mac is locked.
  private func isAboutProjects(_ voice: Voice, before: (words: String, at: Date)?) async -> Bool {
    let (words, phone, isGerman) = (voice.words, voice.phone, voice.isGerman)
    let coding = dependencies.coding
    let last = await coding.projects().first
    if SmallTalk.isGreeting(words) {
      let news = last.flatMap { !$0.phase.isOver || $0.isNews ? $0 : nil }
      await voice.say(
        "Hi! " + (news?.report() ?? "What should I do?"),
        "Hallo! " + (news?.report(isGerman: true) ?? "Was soll ich tun?"))
      return true
    }
    do {
      // "And a contact form", in a message of its own.
      if let last, let order = phoneOrder, -order.at.timeIntervalSinceNow < 300,
        OrderTail.goesOn(words, after: order.words)
      {
        phoneOrder = (order.words + " " + words, Date())
        await phone.tell(OwnerNews(text: try await coding.tell(last.id, words)))
        return true
      }
      // "Paste that into Claude" is about what they've just said.
      if let (worker, rest) = CodingWish.handsOver(words), rest.split(separator: " ").count < 3,
        let before, -before.at.timeIntervalSinceNow < 1800,
        before.words.split(separator: " ").count > 5
      {
        await order(CodingOrder(goal: before.words, only: worker), voice)
        return true
      }
      // "Show me" and "open it" mean the project as long as nothing else has happened since it was finished.
      let end = last?.finishedAt ?? .distantPast
      let isBusy = last.map { !$0.phase.isOver || -end.timeIntervalSinceNow < 86_400 } ?? false
      let isFresh = last?.phase == .done && -end.timeIntervalSinceNow < 21_600 && phoneDid < end
      guard
        let wish = CodingWish(
          words, isBusy: isBusy, isFresh: isFresh, folders: { coding.places() })
      else { return false }
      let request: CodingRequest
      switch wish {
      case .open where last != nil:
        await showOnPhone(last!, phone, isGerman: isGerman)
        return true
      case .build(let goal):
        await order(CodingOrder(goal: goal, only: CodingWish.worker(in: words)), voice)
        return true
      case .repair(let goal, let folder):
        await order(CodingOrder(goal: goal, folder: folder), voice)
        return true
      case .change(let words): request = .change(project: nil, words: words)
      case .status: request = .status(project: nil)
      case .stop: request = .stop(project: nil)
      case .goOn: request = .goOn(project: nil)
      case .open: request = .open(project: nil)
      }
      await phone.tell(OwnerNews(text: try await coding.answer(request, isGerman: isGerman)))
    } catch { await phone.tell(OwnerNews(text: Self.words(for: error))) }
    return true
  }

  private func order(_ order: CodingOrder, _ voice: Voice) async {
    do {
      let answer = try await dependencies.coding.answer(.start(order), isGerman: voice.isGerman)
      phoneOrder = (voice.words, Date())
      await voice.phone.tell(OwnerNews(text: answer))
    } catch { await voice.phone.tell(OwnerNews(text: Self.words(for: error))) }
  }

  private static func words(for error: any Error) -> String {
    (error as? CodingError)?.message ?? "That didn't work. Please try again."
  }

  /// They've switched everything else off, so the chat is about the project.
  private func onlyCode(_ voice: Voice) async {
    if let last = await dependencies.coding.projects().first {
      do {
        let answer = try await dependencies.coding.tell(last.id, voice.words)
        await voice.phone.tell(OwnerNews(text: answer))
      } catch { await voice.phone.tell(OwnerNews(text: Self.words(for: error))) }
      return
    }
    await voice.say(
      "From here you only let me do coding projects, such as “build me a website for my bakery”. That can be changed in Settings, Coding & Phone.",
      "Von hier aus lässt du mich nur programmieren, zum Beispiel „bau mir eine Webseite für meine Bäckerei“. Ändern kannst du das in den Einstellungen unter „Coding & Phone“."
    )
  }

  // MARK: Everything else

  /// As if it had been typed into the bar.
  private func doHere(_ voice: Voice) async {
    let (words, phone) = (voice.words, voice.phone)
    if QuitWish.isMeant(by: words) {
      await voice.say(
        "Okay, I'm gone. Only somebody at the Mac can start me again.",
        "Okay, ich bin weg. Starten kann mich nur wieder jemand am Mac.")
      return dependencies.events.send(.quitRequested)
    }
    guard ready else {
      return await voice.say(
        "I'm not fully set up on your Mac yet. Open me there once.",
        "Ich bin auf deinem Mac noch nicht fertig eingerichtet. Öffne mich dort einmal.")
    }
    await wakeTheScreen()
    guard isSessionActive else {
      if let done = await behindTheLock(voice) { return await phone.tell(OwnerNews(text: done)) }
      return await voice.say(
        "Your Mac is locked, so I can't touch anything on the screen. Timers, the calendar, music and coding projects work all the same.",
        "Dein Mac ist gesperrt, deshalb komme ich nicht an den Bildschirm. Timer, Kalender, Musik und Programmierprojekte gehen trotzdem."
      )
    }
    if Self.asksForTheScreen(words) {
      let picture = await photograph()
      await phone.tell(
        OwnerNews(
          text: picture == nil
            ? voice.isGerman ? "Ich konnte kein Bild machen." : "I couldn't take a picture."
            : voice.isGerman ? "So sieht es gerade aus." : "This is how it looks right now.",
          picture: picture?.path))
      if let picture { try? FileManager.default.removeItem(at: picture) }
      return
    }
    // A card is open on the Mac, and nobody's there to press it.
    while let review = state.reviews.first(where: { $0.outcomeIfResolved == nil }) {
      await askOnPhone(about: review, phone)
      guard review.outcomeIfResolved != nil else { return }
      await Task.yield()
      if state.reviews.first === review { break }
    }
    state.userSaid(words)
    let task = await agent.submit(TaskRequest(text: words, origin: .phone))
    phoneTasks.insert(task)
    phoneDid = Date()
    // It may have been over before anybody had written its name down.
    if let done = state.tasks.first(where: { $0.id == task }) { tellPhone(.taskChanged(done)) }
  }

  /// Nobody needs a screen for a timer, the calendar or music.
  private func behindTheLock(_ voice: Voice) async -> String? {
    guard let parse = dependencies.instant.parse(voice.words), parse.remainder == nil else {
      return nil
    }
    let failed = voice.isGerman ? "Das hat nicht geklappt." : "That didn't work."
    switch parse.command {
    case .direct(let move):
      switch move {
      case .plan, .read, .play: break
      default: return nil
      }
      do {
        let result = try await Tongue.$speaksGerman.withValue(voice.isGerman) {
          try await dependencies.moves.run(move)
        }
        return result.answer ?? result.said
      } catch DirectMoveError.needsPermission(let task) {
        return task
      } catch { return failed }
    case .playPause, .media, .volumeUp, .volumeDown, .setVolume, .changeVolume, .mute, .unmute:
      do {
        try await dependencies.instant.execute(parse.command)
        return voice.isGerman ? "Erledigt." : "Done."
      } catch { return failed }
    default: return nil
    }
  }

  /// "Send me a screenshot", "what's on my screen?", and nothing else in the sentence.
  static func asksForTheScreen(_ words: String) -> Bool {
    let words = words.lowercased().split { !$0.isLetter && $0 != "'" && $0 != "’" }.map(String.init)
    let things: Set = [
      "screen", "screenshot", "bildschirm", "bildschirmfoto", "display", "screenshots",
    ]
    let others: Set = [
      "show", "send", "see", "get", "give", "take", "make", "let", "me", "a", "an", "the", "my",
      "of", "your", "please", "to", "and", "it", "on", "now", "right", "current", "picture",
      "photo", "image", "what", "what's", "whats", "is", "can", "you", "could", "i", "want", "hey",
      "kaido", "mac", "zeig", "zeige", "schick", "schicke", "mach", "mache", "mir", "ein", "einen",
      "den", "dem", "vom", "von", "bitte", "meinen", "meinem", "meines", "auf", "ist", "was",
      "jetzt", "gerade", "bild", "foto", "und", "mal",
    ]
    return !words.isEmpty && words.count <= 12 && words.contains(where: things.contains)
      && words.allSatisfy { things.contains($0) || others.contains($0) }
      // "Screenshot" alone is enough, "screen" isn't.
      && (words.count > 1 || words == ["screenshot"])
  }

  /// Whoever writes "show me" from the phone isn't looking at the Mac, so they get the picture.
  private func showOnPhone(_ project: CodingProject, _ phone: any PhoneTalking, isGerman: Bool)
    async
  {
    let picture = project.picture.flatMap {
      FileManager.default.fileExists(atPath: $0) ? $0 : nil
    }
    let name = isGerman ? "„\(project.title)“" : "“\(project.title)”"
    guard let picture else {
      let text =
        isGerman
        ? "Von \(name) gibt es noch kein Bild. " + project.report(isGerman: true)
        : "There's no picture of \(name) yet. " + project.report()
      return await phone.tell(OwnerNews(text: text))
    }
    let text =
      isGerman
      ? "So sieht \(name) aus. Schreib mir, was anders sein soll."
      : "This is \(name). Write to me what should be different."
    await phone.tell(OwnerNews(text: text, picture: picture))
    // As it looks on a phone, where that was photographed, too.
    let small = URL(filePath: picture).deletingLastPathComponent().appending(path: "phone.png")
    if FileManager.default.fileExists(atPath: small.path) {
      await phone.tell(
        OwnerNews(text: isGerman ? "Und auf dem Handy." : "And on a phone.", picture: small.path))
    }
  }

  // MARK: How it went

  /// What leaves nothing to see. Everything else comes with a picture of the screen.
  private static let unseen: Set = [
    "calendar", "files", "read", "media", "set_volume", "task_done", "ask_user", "find_files",
    "coding_project", "remember", "screenshot",
  ]

  private static func isSeen(_ command: InstantCommand) -> Bool {
    switch command {
    case .direct(.plan), .direct(.files), .direct(.read), .direct(.play), .media, .playPause,
      .volumeUp, .volumeDown, .setVolume, .changeVolume, .mute, .unmute, .takeScreenshot:
      false
    default: true
    }
  }

  /// How a task went that was asked for from the phone.
  func tellPhone(_ event: AgentEvent) {
    guard let phone = dependencies.phone else { return }
    switch event {
    case .instantCommand(let command, _): phoneCommand = command
    // A quick one may be over before anybody knows that it came from the phone, so it's noted for all of them.
    case .actionFinished(let task, let action) where action.outcome == .succeeded:
      let isSeen =
        action.toolName == "instant"
        ? phoneCommand.map(Self.isSeen) ?? false : !Self.unseen.contains(action.toolName)
      if isSeen, !phoneSights.contains(task) { phoneSights = phoneSights.suffix(20) + [task] }
      // A big circle is drawn for a good second, like by hand.
      var isDrawn = ["draw", "annotate", "show_3d", "edit_drawing"].contains(action.toolName)
      if action.toolName == "instant", case .sketch = phoneCommand { isDrawn = true }
      if isDrawn { phoneDrew = task }
    case .taskChanged(let task) where phoneTasks.contains(task.id):
      let words: String
      switch task.state {
      case .finished(let summary): words = summary.isEmpty ? "Done." : summary
      case .failed(let why): words = why
      case .stopped: words = "Stopped."
      case .paused(let reason): return tellPhone(about: task, held: reason, phone)
      default:
        phoneHeld[task.id] = nil
        return
      }
      phoneHeld[task.id] = nil
      phoneTasks.remove(task.id)
      let isVisible = phoneSights.contains(task.id)
      let phoneMoment = phoneDrew == task.id ? phoneMoment * 3 : phoneMoment
      Task { [photograph] in
        var picture: URL?
        if isVisible {
          // What opens or is drawn needs a moment until it's all there.
          try? await Task.sleep(for: phoneMoment)
          picture = await photograph()
        }
        await phone.tell(OwnerNews(text: words, picture: picture?.path))
        if let picture { try? FileManager.default.removeItem(at: picture) }
      }
    case .question(let task, let text) where phoneTasks.contains(task):
      Task { await phone.tell(OwnerNews(text: text)) }
    case .reviewOpened(let review) where phoneTasks.contains(review.request.taskID):
      Task { await askOnPhone(about: review, phone) }
    default: break
    }
  }

  /// They can't see that it waits, or for what. Said once for each reason.
  private func tellPhone(
    about task: TaskSnapshot, held reason: PauseReason, _ phone: any PhoneTalking
  ) {
    guard phoneHeld[task.id] != reason else { return }
    let isGerman = Tongue.isGerman(task.request)
    let words: String
    switch reason {
    // The question itself comes by another way.
    case .waitingForAnswer, .listening: return
    case .userTookOver:
      words =
        isGerman
        ? "Gerade benutzt jemand den Mac. Ich mache weiter, sobald Maus und Tastatur frei sind."
        : "Somebody is using the Mac right now. I go on as soon as they let go of the mouse."
    case .userPaused, .budget, .missingPermission, .userMustAct, .connection:
      let how =
        isGerman ? "Schreib „weiter“, dann mache ich weiter." : "Write “go on” and I continue."
      let what = task.statusLine.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
      words = what.isEmpty ? how : "\(what). \(how)"
    }
    phoneHeld[task.id] = reason
    Task { [phonePatience] in
      // Most of it is over before anybody could read about it.
      try? await Task.sleep(for: phonePatience)
      let now = state.tasks.first { $0.id == task.id }?.state
      guard now == .paused(reason) else { return }
      await phone.tell(OwnerNews(text: words))
    }
  }

  static func saysGoOn(_ words: String) -> Bool {
    let said = words.lowercased().split { !$0.isLetter }.map(String.init)
      .filter {
        !["please", "bitte", "ok", "okay", "yes", "ja", "kaido", "hey", "now"].contains($0)
      }
      .joined(separator: " ")
    return [
      "go on", "continue", "go ahead", "resume", "carry on", "try again", "again", "keep going",
      "weiter", "mach weiter", "weitermachen", "nochmal", "versuch es nochmal", "fortsetzen",
    ].contains(said)
  }

  /// Whoever isn't there has to see what they say yes to.
  private func askOnPhone(about review: ReviewSession, _ phone: any PhoneTalking) async {
    let picture = await photograph()
    defer { if let picture { try? FileManager.default.removeItem(at: picture) } }
    let answer = await phone.ask(
      OwnerQuestion(text: review.request.summary, picture: picture?.path, answers: ["Yes", "No"]))
    guard review.outcomeIfResolved == nil else { return }
    if answer == "Yes" {
      try? review.approve(via: .phone)
    } else {
      review.cancel(.cancelButton)
    }
  }
}
