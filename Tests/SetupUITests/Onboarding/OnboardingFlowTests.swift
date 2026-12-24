import Foundation
import Testing
import WingsuitCore
import WingsuitMocks

@testable import SetupUI

@MainActor
@Suite struct OnboardingFlowTests {
  private let store = InMemorySettingsStore()
  private let secrets = InMemorySecretStore()
  private let permissions = MockPermissions()
  private let installer = MockModelInstaller()
  private let hotkeys = NamingHotkeys()

  private func model(
    hasModels: Bool = true,
    tryIt: @escaping @MainActor () -> AsyncStream<TryItEvent> = {
      AsyncStream {
        $0.yield(.finished)
        $0.finish()
      }
    }, finished: @escaping () -> Void = {}
  ) async -> OnboardingModel {
    let services = makeServices(
      settings: store, secrets: secrets, hotkeys: hotkeys, permissions: permissions,
      models: hasModels ? installer : nil)
    let model = OnboardingModel(
      services: services, tryIt: tryIt, finished: finished, pause: { _ in })
    await model.resume()
    return model
  }

  private func walk(_ model: OnboardingModel) -> [OnboardingStep] {
    var seen = [model.step]
    while model.step != .done, seen.count < 20 {
      model.next()
      seen.append(model.step)
    }
    return seen
  }

  @Test func claudeAsksForAKeyAndDownloadsNothing() async {
    let model = await model()
    model.choose(.claude)
    #expect(
      walk(model) == [
        .welcome, .engine, .key, .screenRecording, .accessibility, .microphone, .shortcut, .tryIt,
        .done,
      ])
    #expect(store.current.engine == .claude)
  }

  @Test func localDownloadsAndAsksForNoKey() async {
    let model = await model()
    model.choose(.local)
    let steps = walk(model)
    #expect(steps.contains(.download))
    #expect(!steps.contains(.key))
    #expect(store.current.engine == .local)
  }

  @Test func bothDoesBothAndStartsWithClaude() async {
    let model = await model()
    model.choose(.both)
    let steps = walk(model)
    #expect(steps.contains(.key) && steps.contains(.download))
    #expect(steps == OnboardingStep.allCases)
    #expect(store.current.engine == .claude)
  }

  @Test func localCannotBeChosenWhileItIsNotInTheApp() async {
    let model = await model(hasModels: false)
    model.choose(.local)
    #expect(model.choice == .claude)
    model.choose(.both)
    #expect(model.choice == .claude)
  }

  @Test func asksForTheMicrophoneOnlyWhenThereIsVoice() async {
    let services = makeServices(settings: store, permissions: permissions, hasVoice: false)
    let model = OnboardingModel(services: services, tryIt: { AsyncStream { $0.finish() } })
    await model.resume()
    #expect(!walk(model).contains(.microphone))
  }

  @Test func helpsWhileTheUserLooksForTheSwitch() async {
    permissions.statuses.value = [.screenRecording: .granted]
    let model = await model()
    var changes: [PermissionKind?] = []
    model.helpingChanged = { changes.append($0) }
    while model.step != .accessibility { model.next() }
    // macOS has asked, and the switch is still off.
    permissions.statuses.update { $0[.accessibility] = .denied }
    await model.ask(for: .accessibility)
    #expect(model.helping == .accessibility)
    let following = Task { await model.followPermissions() }
    #expect(
      await eventually {
        permissions.set(.accessibility, to: .granted)
        return model.helping == nil
      })
    #expect(model.permissions.isGranted(.accessibility))
    #expect(changes == [.accessibility, nil])
    following.cancel()

    await model.openSettings(for: .accessibility)
    #expect(model.helping == .accessibility)
    model.next()
    #expect(model.helping == nil, "The next step has nothing to do with it")
    permissions.statuses.update { $0[.microphone] = .denied }
    await model.openSettings(for: .microphone)
    #expect(model.helping == nil, "The microphone has no list to drag into")
  }

  @Test func everyStepCanGoBackToTheStart() async {
    let model = await model()
    model.choose(.both)
    let forward = walk(model)
    var backward = [model.step]
    while model.canGoBack {
      model.back()
      backward.append(model.step)
    }
    #expect(backward == forward.reversed())
    #expect(model.step == .welcome)
  }

  @Test func stepsAlreadySeenCanBeOpenedAgainButNotLaterOnes() async {
    let model = await model()
    model.next()
    model.next()
    model.next()
    #expect(model.step == .screenRecording)
    model.visit(.welcome)
    #expect(model.step == .welcome)
    model.visit(.screenRecording)
    #expect(model.step == .screenRecording)
    model.visit(.tryIt)
    #expect(model.step == .screenRecording)
  }

  @Test func remembersEveryStep() async {
    let model = await model()
    model.next()
    model.next()
    #expect(store.current.onboardingStep == OnboardingStep.key.rawValue)
    // Closed and opened again.
    let again = await self.model()
    #expect(again.step == .key)
  }

  @Test func restartsAfterScreenRecordingAndGoesOnWithTheNextStep() async {
    let model = await model()
    while model.step != .screenRecording { model.next() }
    let following = Task { await model.followPermissions() }
    // Nobody listens before the task has run.
    #expect(
      await eventually {
        permissions.set(.screenRecording, to: .needsRelaunch)
        return permissions.relaunches.value > 0
      })
    #expect(permissions.relaunches.value == 1)
    following.cancel()

    // Restarted without the permission, it's the same page again.
    permissions.statuses.update { $0[.screenRecording] = .denied }
    #expect(await self.model().step == .screenRecording)

    // The new process.
    permissions.statuses.update { $0[.screenRecording] = .granted }
    let restarted = await self.model()
    #expect(restarted.step == .accessibility)
    #expect(restarted.permissions.isGranted(.screenRecording))
    restarted.back()
    #expect(restarted.step == .screenRecording)
  }

  @Test func neverRestartsWhileTheUserIsElsewhere() async throws {
    let model = await model()
    let following = Task { await model.followPermissions() }
    #expect(
      await eventually {
        permissions.set(.screenRecording, to: .needsRelaunch)
        return model.permissions.status(of: .screenRecording) == .needsRelaunch
      })
    #expect(permissions.relaunches.value == 0)
    following.cancel()
  }

  @Test func comesBackToAPermissionThatWasSwitchedOff() async {
    store.update { $0.hasCompletedOnboarding = true }
    permissions.statuses.value = [.screenRecording: .granted, .accessibility: .denied]
    let model = await model()
    #expect(model.step == .accessibility)
  }

  @Test func openedAgainFromSettingsItStartsAtTheBeginning() async {
    store.update { $0.hasCompletedOnboarding = true }
    permissions.statuses.value = [.screenRecording: .granted, .accessibility: .granted]
    let model = await model()
    #expect(model.step == .welcome)
    #expect(model.canVisit(.shortcut))
  }

  @Test func goesOnDownloadingAfterTheRestart() async throws {
    let installer = ScriptedInstaller()
    installer.received.value = 1_000
    store.update { $0.onboardingStep = OnboardingStep.accessibility.rawValue }
    try secrets.save(testKey, as: .claudeAPIKey)
    let services = makeServices(
      settings: store, secrets: secrets, permissions: permissions, models: installer)
    let model = OnboardingModel(services: services, tryIt: { AsyncStream { $0.finish() } })
    await model.resume()
    // The settings know only Claude. The half-finished model tells that both were wanted.
    #expect(model.choice == .both)
    #expect(model.step == .accessibility)
    #expect(await eventually { installer.starts.value == 1 })
    #expect(model.downloads.activeProgress?.receivedBytes == 1_000)
  }

  @Test func aPausedDownloadStaysPausedOnItsOwnPage() async {
    let installer = ScriptedInstaller()
    installer.received.value = 1_000
    store.update { $0.onboardingStep = OnboardingStep.download.rawValue }
    let model = OnboardingModel(
      services: makeServices(settings: store, models: installer),
      tryIt: { AsyncStream { $0.finish() } })
    await model.resume()
    #expect(model.step == .download)
    #expect(installer.starts.value == 0)
  }

  @Test func aDamagedStepNumberStartsOver() async {
    store.update { $0.onboardingStep = 99 }
    #expect(await model().step == .welcome)
    // The model step doesn't exist for Claude alone.
    store.update { $0.onboardingStep = OnboardingStep.download.rawValue }
    #expect(await model().step == .screenRecording)
  }

  @Test func theFirstTaskFindsAWorkingApp() async {
    let model = await model()
    while model.step != .shortcut { model.next() }
    #expect(!store.current.hasCompletedOnboarding)
    model.next()
    #expect(model.step == .tryIt)
    #expect(store.current.hasCompletedOnboarding)
  }

  @Test func listsWhatWasSkipped() async {
    let model = await model()
    model.choose(.claude)
    #expect(model.missing == [.key, .screenRecording, .accessibility])
    permissions.set(.screenRecording, to: .granted)
    permissions.set(.accessibility, to: .granted)
    model.permissions.refresh()
    model.key.draft = testKey
    await model.key.submit()
    #expect(model.missing.isEmpty)
    model.choose(.local)
    #expect(model.missing == [.download])
  }

  @Test func finishingStartsAtTheTopNextTime() async {
    var finished = 0
    let model = await model(finished: { finished += 1 })
    _ = walk(model)
    model.next()
    #expect(finished == 1)
    #expect(store.current.hasCompletedOnboarding)
    #expect(store.current.onboardingStep == 0)
  }

  @Test func closingTheWindowForgetsTheTypedKey() async {
    let model = await model()
    model.key.draft = testKey
    model.shortcut.startRecording()
    model.windowClosed()
    #expect(model.key.draft.isEmpty)
    #expect(!model.shortcut.isRecording)
  }
}

@MainActor
@Suite struct TryItTests {
  private let events = AgentEventBus()

  private func change(_ agent: MockAgentController, _ state: TaskState, _ status: String = "") {
    guard var task = agent.snapshots.value.first else { return }
    task.state = state
    task.statusLine = status
    events.send(.taskChanged(task))
  }

  private func start() async -> (TryItModel, MockAgentController) {
    let agent = MockAgentController(events: events)
    let model = TryItModel { [events] in FirstTask.run(agent: agent, events: events) }
    model.start()
    _ = await eventually { !agent.snapshots.value.isEmpty }
    return (model, agent)
  }

  @Test func runsTheRealTaskAndFollowsIt() async throws {
    let (model, agent) = await start()
    guard case .submit(let request) = try #require(agent.calls.value.first) else {
      Issue.record("Nothing was submitted")
      return
    }
    #expect(request.text == "Open Calculator and add 2 and 2")
    #expect(request.origin == .onboarding)
    change(agent, .acting, "Opening Calculator")
    #expect(await eventually { model.state == .running(status: "Opening Calculator") })
    change(agent, .paused(.userTookOver))
    #expect(
      await eventually { if case .waiting = model.state { true } else { false } })
    // Another task's news doesn't matter.
    events.send(.taskChanged(TaskSnapshot(title: "x", request: "x", state: .failed("no"))))
    change(agent, .finished(summary: "4"))
    #expect(await eventually { model.state == .finished })
    #expect(!model.isRunning)
  }

  @Test func stopReallyStopsTheTask() async {
    let (model, agent) = await start()
    model.stop()
    #expect(model.state == .stopped)
    #expect(
      await eventually {
        agent.calls.value.contains {
          if case .stop(let id, .stopButton) = $0 {
            id == agent.snapshots.value.first?.id
          } else {
            false
          }
        }
      })
  }

  @Test func showsWhyItFailedAndCanTryAgain() async {
    let (model, agent) = await start()
    change(agent, .failed("Calculator isn’t installed."))
    #expect(await eventually { model.state == .failed("Calculator isn’t installed.") })
    model.start()
    #expect(model.isRunning)
    model.stop()
  }

  @Test func aStreamThatJustEndsIsAFailure() async {
    let model = TryItModel { AsyncStream { $0.finish() } }
    model.start()
    #expect(await eventually { if case .failed = model.state { true } else { false } })
  }
}
