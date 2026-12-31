import AppCore
import AppKit
import FixtureKit
import OverlayA
import PracticeKit
import SetupUI
import Watcher
import WingsuitCore

LaunchTrace.reached("main")

// macOS tells only a new process that Screen Recording was switched on.
PermissionProbe.answerIfAsked()

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "--version" {
  let info = Bundle.main.infoDictionary
  let version = info?["CFBundleShortVersionString"] as? String ?? "development"
  let revision = info?["WingsuitRevision"] as? String ?? "unbundled"
  print("\(AppIdentity.name) \(version) (\(revision))")
  exit(0)
}

// Enter practice mode before initializing any real shortcut, app or provider service.
if arguments.first == "--fixture-task" || arguments.first == "--self-test" {
  FixtureApp.run()
}

if arguments.first == ModelCommand.flag { ModelCommand.run(arguments.dropFirst().first) }

#if DEBUG
  // These listen, look and act with the permissions the user has given the app. In the one people have, any other program could start it with them.
  if arguments.first == HearingTest.flag {
    HearingTest.run(seconds: arguments.dropFirst().first.flatMap(Double.init) ?? 8)
  }
  if arguments.first == LookAround.flag { LookAround.run(arguments.dropFirst().first) }
  if arguments.first == VoiceRecorder.flag { VoiceRecorder.run(arguments.dropFirst().first) }
  if arguments.first == VoiceRecorder.learnFlag { VoiceRecorder.learn(arguments.dropFirst().first) }
  if arguments.first == CrewCommand.flag { CrewCommand.run(Array(arguments.dropFirst())) }
  if arguments.first == LiveTalk.imagineFlag { LiveTalk.imagine(Array(arguments.dropFirst())) }
  if arguments.first == HearingTest.callFlag { HearingTest.duringCall(arguments.dropFirst().first) }
  if arguments.first == HearingTest.musicFlag { HearingTest.overMusic() }
  if arguments.first == HearingTest.ownFlag { HearingTest.bothWays() }
  if arguments.first == LiveTalk.flag { LiveTalk.run(Array(arguments.dropFirst())) }
  if arguments.first == LiveTalk.dictationFlag, arguments.count > 1 {
    LiveTalk.dictate(arguments[1])
  }
#endif

if arguments.isEmpty || arguments == ["--bar"] { PermissionQuestions.askAhead() }
let app = NSApplication.shared
if arguments.first == Practice.flag {
  // A process of its own: nothing of the real app is connected to the practice window.
  setlinebuf(stdout)
  app.setActivationPolicy(.accessory)
  Task {
    let isProven = await PracticeDemo.run(
      watcher: EvidenceWatcher(), overlay: InkOverlay(), endsWhenProven: true)
    exit(isProven ? Practice.proven : 2)
  }
  app.run()
}

if arguments.first == SpatialDemo.flag {
  // Only the overlay: no key, no permissions, no input.
  setlinebuf(stdout)
  app.setActivationPolicy(.accessory)
  Task {
    await SpatialDemo.run()
    exit(0)
  }
  app.run()
}

guard let instance = SingleInstance() else {
  OlderCopy.offerToReplace(app)
  exit(1)
}
LaunchTrace.reached("single instance")
let delegate = AppDelegate()
LaunchTrace.reached("delegate and its services")
app.delegate = delegate
app.setActivationPolicy(.regular)
LaunchTrace.reached("activation policy")
withExtendedLifetime(instance) { app.run() }
