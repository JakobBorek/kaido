# Contracts

`WingsuitCore` holds every type and protocol that two modules share. It's frozen: only the lead changes
it. If something you need is missing or wrong, describe it in your final report and work around it
inside your module.

## Rules

- A feature module imports `WingsuitCore` and nothing else of Wingsuit. `scripts/check.sh` enforces it.
- Only `WingsuitApp`, `Bench`, `BenchKit` and tests may import feature modules.
- Each module has one public entry point per protocol it implements, plus its gallery if it has one.
  Everything else stays internal.
- Nothing blocks the main thread. Protocols marked `@MainActor` are for windows and views only.
- Streams come from `Broadcaster`, one per subscriber. Cancelling the consumer ends the stream.
- Times that matter use `MonotonicTime`. `Date` is for things people read.

## Coordinates

There are two systems, with different types so they can't be mixed up.

- **Screen** (`ScreenPoint`, `ScreenRect`): points in the global desktop space. The origin is the top
  left corner of the main display and y grows downward, as in CGEvent and the accessibility API.
  Displays left of or above the main one have negative coordinates.
- **Image** (`ImagePoint`, `ImageRect`): pixels in the last full screenshot the model got. `zoom` doesn't
  change them.

`FrameGeometry` converts between them. Every frame and encoded image carries its own. AppKit's
bottom-left coordinates appear only at the edge: `ScreenRect.appKitRect(mainDisplayHeight:)`.

## Who implements what

| Protocol | Module |
|---|---|
| `DisplayManaging`, `FrameSource`, `FrameEncoding`, `ScreenshotPrefetching` | Perception (capture) |
| `AccessibilityReading`, `AccessibilityActing`, `AXCompacting` | Perception (accessibility) |
| `ChangeWatching` | Watcher |
| `Actuating`, `TakeoverMonitoring`, `HotkeyRegistering` | Actuation |
| `OverlayPresenting` | OverlayA, OverlayB |
| `AudioSource`, `SpeechEngine`, `SpeechSynthesizing`, `VoiceControlling` | Voice |
| `SpeculativeStarting` | SpeculationA, SpeculationB |
| `InstantHandling`, `AppCataloging` | InstantLayer |
| `DirectMoving` | Reach |
| `CodingLeading`, `PhoneTalking`, `PhoneConnecting` | Crew |
| `OwnerLine` | AppCore (`Owner`), Crew (`PhoneLine`) |
| `ModelProvider`, `CredentialChecking`, `SecretStoring` | ClaudeProvider |
| `ModelProvider`, `LocalRuntime`, `ModelInstalling` | LocalProvider |
| `AgentControlling`, `InputLocking`, `UsageTracking` | Agent |
| `AgentTool`, `FileSearching`, `ChatStoring` | AgentTools |
| `SafetyChecking`, `Redacting`, `ActionLogging` | Safety |
| `EpisodeRecording`, `ExampleRetrieving`, `LearningTraining` | Learning |
| `ReviewPresenting`, `SoundPlaying` | ShellUI |
| `PermissionChecking` | SetupUI |

`WingsuitMocks` has a mock of each one, and `AgentDependencies.mock()` puts them together.

## One turn, end to end

1. The user speaks or types. `SpeculativeStarting` and `InstantHandling` may start the first step at once;
   otherwise `AgentControlling.submit` starts or redirects a task.
2. The loop builds a `UserTurn`: tool results, new instructions, context (front app, displays, compact
   element list), the newest screenshot and up to three keyframes. It appends it to the `Conversation`.
3. `ModelProvider.stream` yields events. Each `.toolCall` runs as it arrives, in order.
4. Per action: `SafetyChecking.evaluate`, then a review if needed (`ReviewSession`, `ApprovalReceipt`),
   then `ChangeWatching.expect`, the cursor glide and `Actuating.perform`, then `verdict`.
5. An unexpected change, a takeover or a failure ends the batch. The calls left over get
   `ActionResult.notExecuted`.
6. The assistant turn is appended unchanged. Once the screen has settled, the next turn starts.

`AgentEventBus` reports all of it to the interface, sounds, logs, learning and bench.

## Safety rules built into the types

- `ReviewSession` can't be approved in its first three seconds, and `ApprovalReceipt` can't be made any
  other way. It covers one action.
- `AXElement.value` is always nil for secure fields, and `setValue` on one throws.
- Text from the screen travels as `UserContent.context`, never as `.instruction`.
- `SettingsStoring.update` is for the user's own actions. The agent never calls it.
- Every event Wingsuit posts carries `SyntheticEvent.tag`.
