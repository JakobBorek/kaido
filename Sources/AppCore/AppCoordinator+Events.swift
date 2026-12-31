import Foundation
import ShellUI
import WingsuitCore

extension AppCoordinator {
  /// Subscribe before returning from start. The engine is the sole voice consumer, and
  /// forwards voice events onto this bus in the same order as the actions they caused.
  func observe() {
    follow(dependencies.events.subscribe()) { $0.receive($1) }
    follow(dependencies.settings.changes()) { $0.applySettings($1) }
    follow(dependencies.permissions.changes()) { owner, update in
      owner.permissionChanged(update.0, status: update.1)
    }
    follow(dependencies.displays.changes()) { owner, displays in
      owner.set(.noDisplay, active: displays.isEmpty)
      owner.dependencies.overlay.configure(displays: displays)
    }
    followPhone()
    follow(dependencies.countdowns.changes()) { $0.state.countdowns = $1 }
    follow(dependencies.coding.changes()) { owner, project in
      if let index = owner.state.projects.firstIndex(where: { $0.id == project.id }) {
        owner.state.projects[index] = project
      } else {
        owner.state.projects.insert(project, at: 0)
      }
    }
    Task { [weak self, coding = dependencies.coding] in
      let all = await coding.projects()
      if let self, self.state.projects.isEmpty { self.state.projects = all }
    }
    follow(dependencies.recorder.recordingChanges()) { owner, recording in
      owner.state.isRecording = recording && owner.canWork
    }
    // AgentEngine already stops every task on these signals. Silence audio here.
    follow(dependencies.takeover.stopSignals()) { owner, _ in
      owner.setListening(false)
      owner.stopSpeaking()
      if owner.demonstrating { owner.endDemonstration() }
      owner.endDictation()
    }
  }

  func follow<T: Sendable>(
    _ stream: AsyncStream<T>,
    receive: @escaping @MainActor (AppCoordinator, T) -> Void
  ) {
    observers.append(
      Task { [weak self] in
        for await event in stream {
          guard let self, self.started, !Task.isCancelled else { break }
          receive(self, event)
        }
      })
  }

  private func permissionChanged(_ kind: PermissionKind, status: PermissionStatus) {
    accessChanged()
    guard status != .granted else { return }
    if kind == .microphone {
      setListening(false)
      state.inputMode = .typing
      return
    }
    dependencies.actuator.interrupt()
    for review in state.reviews { review.cancel(.taskStopped) }
    pauseAll(.missingPermission(kind))
    minimize()
    if isSessionActive { windows.showOnboarding() }
  }

  func receive(_ event: AgentEvent) {
    if case .voice(.called) = event { return called() }
    if case .voice(let voice) = event {
      switch voice {
      case .listening(true), .muted(false), .speechStarted, .transcript, .speaking: heardSomething()
      default: break
      }
      switch voice {
      case .transcript(let update):
        guard canListen, !state.isMuted else { return }
        if !ready {
          // The engine hears nothing before setup is finished. Quick commands still work.
          state.apply(event)
          if update.isFinal { submitDuringSetup(update.text) }
          return
        }
        if dependencies.session.route(update) == .coordinator {
          if hearsMute(update) { return }
          if !state.reviews.isEmpty {
            state.apply(event)
            if update.isFinal { decide(update.text) }
          } else if state.isDictating {
            state.apply(event)
            dictate(update)
          } else if !demonstrating, let opening = Dictation.opening(update.text) {
            if update.isFinal {
              beginDictation(opening)
            } else {
              // The box is there with the word itself. What they say behind the order in the same breath is the beginning of the text, and the
              // place, if they name one, is known when they pause.
              let isKnown = update.isLikelyOver || Dictation.isAnnounced(update.text)
              beginDictation(
                Dictation.Opening(
                  place: isKnown ? opening.place : nil, words: "", isPolished: opening.isPolished))
              (openingUtterance, misreadings) = (update.utterance, 0)
              state.apply(event)
              dictate(update)
            }
          } else if update.isFinal {
            demonstrationCommand(update.text)
          }
          return
        }
      case .level, .pitch, .listening(true):
        guard canListen else { return }
      case .failed:
        dependencies.session.listen(false)
        state.inputMode = .typing
        endDictation()
      default: break
      }
    }
    if case .reviewOpened(let review) = event, !canWork {
      review.cancel(.taskStopped)
      return
    }
    let previous = state.tasks
    state.apply(event)
    tellPhone(event)
    // "Should I open the page?" at the end of an answer is one, too.
    let isAsked = state.question != nil || state.reply?.text.contains("?") == true
    let explains = state.reply.map { WingsuitSettings.asksForSkill($0.text) } ?? false
    expect { ($0.isAnswering, $0.isExplaining) = (isAsked, explains) }
    switch event {
    case .taskAdded(let task):
      if !canWork { Task { [agent] in await agent.pause(task.id, reason: .userPaused) } }
    case .taskChanged(let task):
      guard task.state.isTerminal,
        previous.first(where: { $0.id == task.id })?.state.isTerminal == false
      else { return }
      // Talk in the room that wasn't meant for the app ends without a word, and without a sound.
      guard task.state != .finished(summary: "") else { return }
      // Dropped for something new: that's only a beginning.
      guard task.state != .stopped(.replaced) else { return }
      if case .finished = task.state { play(.success) } else { play(.stop) }
    case .actionFinished(let task, let action):
      if action.outcome == .succeeded { play(.tick) }
      // Never serialize action input, screen data, provider errors or partial transcripts.
      dependencies.log.log(
        .init(
          task: task.description, event: action.toolName,
          detail: "\(action.outcome.rawValue) \(action.summary)"))
    case .reply(_, let reply):
      if let rect = reply.near, canWork { dependencies.overlay.showCaption(reply.text, near: rect) }
      Task { [voice = dependencies.voice] in await voice.answered() }
      speak(reply.text)
    case .voice(.listening(true)): play(.listen)
    case .voice(.speechStarted): lookForWords()
    case .reviewOpened:
      // It keeps listening: "approve" and "cancel" are enough.
      dependencies.session.setReviewing(true)
      expect { $0.isDeciding = true }
      stopSpeaking()
    case .reviewClosed:
      dependencies.session.setReviewing(!state.reviews.isEmpty)
      let isOpen = !state.reviews.isEmpty
      expect { $0.isDeciding = isOpen }
      state.transcript = nil
    case .budgetNotice(let notice):
      banner?.cancel()
      if notice.kind == .banner {
        banner = Task { [weak self] in
          do { try await Task.sleep(for: BudgetNotice.bannerDuration) } catch { return }
          if self?.state.budgetNotice == notice { self?.state.budgetNotice = nil }
        }
      } else {
        setListening(false)
        stopSpeaking()
        if canWork, !state.isVisible { windows.showBar() }
      }
    case .question(_, let text):
      if canWork, !state.isVisible { windows.showBar() }
      speak(text)
    case .problem:
      if canWork, !state.isVisible { windows.showBar() }
    case .quitRequested: quit()
    case .hideRequested: sendAway()
    case .muteRequested: muteByVoice()
    case .pageRequested(let page): windows.openPage(page)
    case .dictationRequested: beginDictation()
    default: break
    }
  }

  /// "Approve" or "cancel" for the card on screen. Only these words alone count, not a sentence with one of
  /// them in it, so nothing said in the room or in a video approves anything by accident.
  private func decide(_ words: String) {
    guard let review = state.reviews.first else { return }
    let decision = SpokenDecision(words)
    // A "yes" somewhere in the room mustn't buy or delete anything. For that it takes the word itself.
    let isHarmless = [.send, .post].contains(review.request.kind)
    switch decision {
    case .approve,
      .agree where isHarmless:
      let wait = review.remainingWait
      Task { [weak self] in
        if wait > .zero { try? await Task.sleep(for: wait) }
        guard self?.state.reviews.first?.id == review.id else { return }
        try? review.approve(via: .spoken)
      }
    case .cancel: review.cancel(.cancelButton)
    case .agree, nil: break
    }
  }

  private func speak(_ text: String) {
    guard canWork, state.isVisible, dependencies.settings.current.spokenReplies else { return }
    let previous = speech
    speech = Task { [voice = dependencies.voice] in
      await previous?.value
      guard !Task.isCancelled else { return }
      await voice.speak(text)
    }
  }

  func play(_ cue: SoundCue) {
    if dependencies.settings.current.sounds { dependencies.sounds.play(cue) }
  }

  func stopSpeaking() {
    speech?.cancel()
    speech = nil
    Task { [voice = dependencies.voice] in await voice.stopSpeaking() }
  }
}

enum SpokenDecision: Equatable {
  /// `agree` is a "yes" that people also say to each other.
  case approve, agree, cancel

  init?(_ words: String) {
    let words = SpokenContext.answer(in: words) ?? words
    var said = words.lowercased().split { !$0.isLetter && $0 != "'" && $0 != "’" }.map(String.init)
    let fillers = AppIdentity.spokenNames.union([
      "hey", "ok", "okay", "please", "yes", "ja", "bitte", "um",
    ])
    while let first = said.first, fillers.contains(first), said.count > 1 { said.removeFirst() }
    while let last = said.last, fillers.contains(last), said.count > 1 { said.removeLast() }
    switch said.joined(separator: " ").replacingOccurrences(of: "’", with: "'") {
    case "approve", "approved", "approve it", "approve that", "i approve", "confirm", "genehmigen",
      "genehmigt", "bestätigen", "freigeben":
      self = .approve
    case "yes", "send it", "go ahead", "do it", "ja", "abschicken", "mach": self = .agree
    case "cancel", "cancel it", "no", "nope", "stop", "don't", "don't do it", "don't send it",
      "never mind", "nein", "abbrechen", "nicht senden":
      self = .cancel
    default: return nil
    }
  }
}
