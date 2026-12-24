import AppKit
import ShellUI
import WingsuitCore

extension AppCoordinator {
  public var actions: ShellActions {
    var actions = ShellActions()
    actions.submit = { [weak self] text in self?.submit(text) }
    actions.stop = { [weak self] in self?.stop() }
    actions.minimize = { [weak self] in
      guard let self else { return }
      if self.state.isDictating { self.finishDictation(hiding: true) } else { self.minimize() }
    }
    actions.resume = { [weak self] in self?.resume() }
    actions.pause = { [weak self] in
      guard let self, let task = self.state.focusedTask,
        task.state.isRunning || task.state == .paused(.userTookOver)
          || task.state == .paused(.listening)
      else { return }
      Task { await self.agent.pause(task.id, reason: .userPaused) }
    }
    actions.toggleVoice = { [weak self] in self?.toggleVoice() }
    actions.toggleMute = { [weak self] in self?.mute() }
    actions.focusTask = { [weak self] id in
      guard let self else { return }
      self.state.focusedTaskID = id
      Task { await self.agent.focus(id) }
    }
    actions.dismissReply = { [weak self] in
      self?.state.reply = nil
      self?.state.replyTaskID = nil
    }
    actions.openSettings = { [weak self] in self?.windows.openSettings() }
    actions.openHistory = { [weak self] in
      guard let self else { return }
      Task {
        let recent = await self.agent.transcripts()
        guard self.isSessionActive else { return }
        self.windows.openHistory(recent)
      }
    }
    actions.openInChat = { [weak self] id in
      guard let self else { return }
      Task {
        guard let transcript = await self.agent.transcript(of: id), self.canWork else { return }
        self.windows.openChat(transcript)
      }
    }
    actions.resolveBudget = { [weak self] continuing in
      guard let self, self.canWork, self.state.budgetNotice?.kind == .pauseAndAsk else { return }
      self.state.budgetNotice = nil
      Task { await self.agent.resolveBudgetPause(continuing: continuing) }
    }
    actions.moved = { [weak self] corner, spot in
      self?.dependencies.settings.update {
        $0.barCorner = corner
        $0.barSpot = spot
      }
    }
    actions.correct = { [weak self] in self?.correct($0, into: $1) }
    actions.typeInstead = { [weak self] in self?.typeInstead() }
    actions.draftFocusChanged = { [weak self] hasDraft in
      self?.dependencies.takeover.setTextFieldHasDraft(hasDraft)
    }
    return actions
  }

  func resume() {
    guard canWork, !budgetBlocksInput, state.reviews.isEmpty, let task = state.focusedTask,
      case .paused(let reason) = task.state, reason != .budget
    else { return }
    Task { [weak self] in
      guard let self, self.canWork, !self.budgetBlocksInput else { return }
      await self.agent.resume(task.id)
    }
  }

  public func submit(_ input: String) {
    let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return resume() }
    if isSessionActive, !ready { return submitDuringSetup(text) }
    guard canWork, !budgetBlocksInput, state.reviews.isEmpty else {
      if state.draft.isEmpty { state.draft = input }
      return
    }
    if demonstrationCommand(text) { return }
    if let words = Dictation.start(text) { return beginDictation(with: words) }
    guard dependencies.safety.containsSecret(text) == nil else {
      state.problem =
        "This looks like private information. Enter it yourself in the destination app."
      return
    }
    state.userSaid(text)
    let question = state.question
    let generation = commandGeneration
    Task { [weak self] in
      guard let self, generation == self.commandGeneration, self.canWork, !self.budgetBlocksInput,
        self.state.reviews.isEmpty
      else {
        return
      }
      if let question {
        guard self.state.question == question else { return }
        self.state.question = nil
        await self.agent.answer(question.task, with: text)
      } else {
        await self.agent.submit(TaskRequest(text: text, origin: .typed))
      }
    }
  }

  /// The user put right what was heard: the words are learned, and the right request replaces the wrong one.
  func correct(_ heard: String, into right: String) {
    guard dependencies.safety.containsSecret(right) == nil else { return submit(right) }
    let checker = NSSpellChecker.shared
    let lessons = Vocabulary.lessons(from: heard, to: right) { word in
      checker.checkSpelling(of: word, startingAt: 0).length == 0
    }
    if !lessons.isEmpty {
      dependencies.settings.update { settings in
        for lesson in lessons { settings.teach(lesson.right, heardAs: lesson.heard) }
      }
    }
    state.heard = right
    submit(right)
  }

  /// Until setup is finished there are only the commands that need no permission and no model.
  func submitDuringSetup(_ text: String) {
    guard dependencies.safety.containsSecret(text) == nil else {
      state.problem =
        "This looks like private information. Enter it yourself in the destination app."
      return
    }
    guard let parse = dependencies.instant.parse(text), parse.command.worksDuringSetup,
      parse.remainder == nil
    else {
      if state.draft.isEmpty { state.draft = text }
      state.problem =
        "Finish setup first. Until then I can open apps, change the volume and play or pause."
      return windows.showOnboarding()
    }
    state.problem = nil
    Task { [weak self] in
      do {
        try await self?.dependencies.instant.execute(parse.command)
        if case .openApp = parse.command { self?.minimize() }
      } catch {
        self?.state.problem = "That didn't work. Please try again."
      }
    }
  }

  @discardableResult
  func demonstrationCommand(_ input: String) -> Bool {
    if demonstrating {
      if SessionAccess.isEnd(input) {
        endDemonstration()
      } else {
        // Whatever they explain meanwhile is worth as much as the clicks.
        Task { [recorder = dependencies.recorder] in await recorder.note(input) }
      }
      return true
    }
    // Asking for it is the consent, for this one demonstration.
    guard let about = SessionAccess.demonstration(input) else { return false }
    guard !state.tasks.contains(where: { !$0.state.isTerminal }) else {
      state.problem = "Finish or stop the current task before showing me something."
      return true
    }
    guard dependencies.safety.containsSecret(input) == nil else {
      state.problem = "Choose a title without private information."
      return true
    }
    demonstrating = true
    dependencies.session.setDemonstrating(true)
    state.userSaid(input)
    Task { [weak self] in
      guard let self, self.demonstrating, self.canWork else { return }
      do {
        try await self.dependencies.recorder.startDemonstration(of: about)
        guard self.demonstrating, self.canWork else {
          _ = await self.dependencies.recorder.stopDemonstration()
          return
        }
        self.state.isRecording = self.dependencies.recorder.isRecording
        if !self.state.isRecording { return self.endDemonstration() }
        self.state.reply = Reply(
          text:
            "I'm watching. Do it once and tell me what matters. Say **“done”** at the end. I note clicks and text, never pictures or passwords."
        )
      } catch {
        self.endDemonstration()
        self.state.problem = "The demonstration could not start."
      }
    }
    return true
  }

  func endDemonstration() {
    guard demonstrating else { return }
    demonstrating = false
    dependencies.session.setDemonstrating(false)
    state.isRecording = false
    Task { [weak self, recorder = dependencies.recorder] in
      let shown = await recorder.stopDemonstration()
      guard let self, self.state.isVisible else { return }
      self.state.said = nil
      self.state.reply = Reply(
        text: shown.map {
          "Learned “\($0.task)” in \($0.stepCount) steps. Ask me for it any time, or say “do it like I showed you”."
        } ?? "I didn't see any steps, so there's nothing to learn yet.")
    }
  }
}
