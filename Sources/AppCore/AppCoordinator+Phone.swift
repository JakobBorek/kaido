import Foundation
import ShellUI
import WingsuitCore

/// What the user writes from their phone, and what they're told there.
extension AppCoordinator {
  func followPhone() {
    guard let phone = dependencies.phone else { return }
    Task { await phone.listen() }
    follow(phone.words()) { owner, words in Task { await owner.heard(words, from: phone) } }
  }

  private func heard(_ words: String, from phone: any PhoneTalking) async {
    let isGerman = Tongue.isGerman(words)
    func say(_ english: String, _ german: String) async {
      await phone.tell(OwnerNews(text: isGerman ? german : english))
    }
    guard dependencies.safety.containsSecret(words) == nil else {
      return await say(
        "That looks like a password or a code. I don't do anything with it, and you'd better delete the message.",
        "Das sieht nach einem Passwort oder Code aus. Damit mache ich nichts, und du löschst die Nachricht besser."
      )
    }
    // The answer to what a task has asked there.
    if let question = state.question, phoneTasks.contains(question.task) {
      state.question = nil
      return await agent.answer(question.task, with: words)
    }
    let coding = dependencies.coding
    let last = await coding.projects().first
    // "Thanks" and "cool" ask for nothing. Taken for a wish, they'd have a finished project built once more.
    if SmallTalk.isThanks(words) { return }
    if SmallTalk.isGreeting(words) {
      return await say(
        "Hi! " + (last?.report() ?? "Tell me what I should have built, or what to do on your Mac."),
        "Hallo! "
          + (last?.report(isGerman: true) ?? "Sag mir, was ich bauen lassen oder am Mac tun soll."))
    }
    do {
      // "And a contact form", in a message of its own.
      if let last, let order = phoneOrder, -order.at.timeIntervalSinceNow < 300,
        OrderTail.goesOn(words, after: order.words)
      {
        phoneOrder = (order.words + " " + words, Date())
        return await phone.tell(OwnerNews(text: try await coding.tell(last.id, words)))
      }
      // In this chat "show me" is always about the project that's done.
      if let wish = CodingWish(
        words, isBusy: last != nil, isFresh: last?.phase == .done, folders: { coding.places() })
      {
        if wish == .open, let last {
          return await showOnPhone(last, phone, isGerman: isGerman)
        }
        let request: CodingRequest =
          switch wish {
          case .build(let goal): .start(CodingOrder(goal: goal))
          case .repair(let goal, let folder): .start(CodingOrder(goal: goal, folder: folder))
          case .change(let words): .change(project: nil, words: words)
          case .status: .status(project: nil)
          case .stop: .stop(project: nil)
          case .goOn: .goOn(project: nil)
          case .open: .open(project: nil)
          }
        let answer = try await coding.answer(request, isGerman: isGerman)
        if case .start = request { phoneOrder = (words, Date()) }
        return await phone.tell(OwnerNews(text: answer))
      }
      guard dependencies.settings.current.takesPhoneTasks else {
        // The chat is about the project then, so it's a wish for that.
        if let last {
          let answer = try await coding.tell(last.id, words)
          return await phone.tell(OwnerNews(text: answer))
        }
        return await say(
          "From here I can start coding projects and tell you how they're going, such as “build me a website for my bakery”. For everything else, switch on “Do what I write from my phone” in Settings, Coding & Phone.",
          "Von hier aus kann ich Programmierprojekte starten und dir sagen, wie es läuft, zum Beispiel „bau mir eine Webseite für meine Bäckerei“. Für alles andere schalte in den Einstellungen unter „Coding & Phone“ „Do what I write from my phone“ ein."
        )
      }
    } catch {
      return await phone.tell(
        OwnerNews(text: (error as? CodingError)?.message ?? "That didn't work. Please try again."))
    }
    guard canWork, state.reviews.isEmpty else {
      return await say(
        "Your Mac is locked or busy with a question. I can do that as soon as it's unlocked.",
        "Dein Mac ist gesperrt oder wartet auf eine Antwort. Sobald er entsperrt ist, mache ich das."
      )
    }
    let task = await agent.submit(
      TaskRequest(text: words, origin: .phone, placement: .newTask))
    phoneTasks.insert(task)
    // It may have been over before anybody had written its name down.
    if let done = state.tasks.first(where: { $0.id == task }) { tellPhone(.taskChanged(done)) }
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

  /// How a task went that was asked for from the phone, with a picture of the screen.
  func tellPhone(_ event: AgentEvent) {
    guard !phoneTasks.isEmpty, let phone = dependencies.phone else { return }
    switch event {
    case .taskChanged(let task) where phoneTasks.contains(task.id):
      let words: String
      switch task.state {
      case .finished(let summary): words = summary.isEmpty ? "Done." : summary
      case .failed(let why): words = why
      case .stopped: words = "Stopped."
      default: return
      }
      phoneTasks.remove(task.id)
      let file = screenPicture()
      Task {
        await phone.tell(OwnerNews(text: words, picture: file?.path))
        if let file { try? FileManager.default.removeItem(at: file) }
      }
    case .question(let task, let text) where phoneTasks.contains(task):
      Task { await phone.tell(OwnerNews(text: text)) }
    case .reviewOpened(let review) where phoneTasks.contains(review.request.taskID):
      // Whoever isn't there has to see what they say yes to.
      let file = screenPicture()
      Task {
        let answer = await phone.ask(
          OwnerQuestion(text: review.request.summary, picture: file?.path, answers: ["Yes", "No"]))
        if let file { try? FileManager.default.removeItem(at: file) }
        guard review.outcomeIfResolved == nil else { return }
        if answer == "Yes" {
          try? review.approve(via: .phone)
        } else {
          review.cancel(.cancelButton)
        }
      }
    default: break
    }
  }

  /// What's on the screen now, as a file that's gone again once it has been sent.
  private func screenPicture() -> URL? {
    guard let image = try? dependencies.screenshots.latestScreenshot() else { return nil }
    let file = FileManager.default.temporaryDirectory
      .appending(path: "kaido-\(UUID().uuidString).\(image.format.rawValue)")
    return (try? image.data.write(to: file, options: .atomic)) == nil ? nil : file
  }
}
