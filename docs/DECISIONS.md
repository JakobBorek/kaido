# Decisions

Choices made while building Wingsuit, and why. Add new ones at the end; never renumber.

**D-001 — Build with the macOS 26.5 SDK, target macOS 26, run on macOS 27.** The Command Line Tools on
this Mac have no 27 SDK. Liquid Glass is in the 26 SDK and renders natively on 27.

**D-002 — A separate keychain file for the signing identity.** The spec says login keychain. Signing
from there can stop at a password prompt with nobody around. The identity sits in
`wingsuit-development.keychain-db`, whose random password is an item in the login keychain. The
purpose, permissions that survive rebuilds, is the same.

**D-003 — The Dock icon is switched at runtime.** Changing `LSUIElement` in Info.plist would break the
signature. Wingsuit sets its activation policy at launch and when the setting changes.

**D-004 — No macros beyond the ones in the Command Line Tools.** Observation and Swift Testing work.
`#Preview`, `@Entry`, `#Predicate` and SwiftData need Xcode's plugins.

**D-005 — `swift test` needs explicit paths.** With the Command Line Tools alone, SwiftPM doesn't find
Swift Testing. `scripts/test.sh` passes the paths.

**D-006 — One package, loaded in parts.** `WINGSUIT_MODULE` limits the manifest to one module and what
it needs. Workers build in seconds and never compile FluidAudio unless they work on voice.

**D-007 — Two test tiers.** *Tier A* needs no permission: real windows, real ScreenCaptureKit frames,
events injected inside the fixture's own process, and accessibility reads of our own process. *Tier B*
posts real events to another app. It needs Accessibility permission and `WINGSUIT_LIVE_TESTS=1`. When
Tier B can't run, it's reported as not run, never as passed.

**D-008 — Competing implementations live in separate modules.** `WatcherA`/`WatcherB`,
`OverlayA`/`OverlayB` and `SpeculationA`/`SpeculationB` implement the same protocols. A bench written by
someone else picks the winner, which is then renamed. The loser is deleted.

**D-009 — Compaction instead of pruning.** The spec prunes old screenshots every 20 turns. On the 5.6
models, editing earlier turns is rejected because thinking blocks are bound to the conversation. The
live docs win: Wingsuit asks the API to compact (`compact-2026-09-04`) when the context grows, and drops
several old screenshots at once with `thinking-binding-controls-2026-08-01` only as a fallback.

**D-010 — `strict` is off by default for our own tools.** The spec asks for both `strict` and streamed
execution. On current models strict input may arrive all at once at the end, which would cost the speed
that streaming buys. Tools stream eagerly and `ToolCodec` validates every input locally. The bench
compares both.

**D-011 — Calls run as they arrive, even though the message could still fail.** The docs suggest waiting
for `message_stop`. Section 4 of the spec requires running each call when it's complete. If a stream
breaks after calls ran, that turn isn't replayed: the model is told which actions ran and gets a fresh
picture.

**D-012 — Approval is a value.** Consequential actions need an `ApprovalReceipt`. Only
`ReviewSession.approve(via:)` creates one, after three seconds, for one action. There is no code path
that approves by itself, and speech can't approve.

**D-013 — MLX runs in Python.** MLX Swift needs the Metal compiler, which only Xcode has. The MLX
candidate and LoRA training use `mlx-vlm` in a managed virtual environment. llama.cpp compiles its
shaders at runtime.

**D-014 — "Fastest" is Sonnet 5.6 at low effort.** The live docs don't list Opus 5.6 for fast mode on the
direct API. A cached runtime check switches to Opus 5.6 fast mode if that changes.

**D-015 — Opus 5.6 needs 30-day data retention.** Organizations with zero data retention get an error.
Wingsuit explains it in plain words and offers Sonnet 5.6.

**D-016 — Numbers without an API key are labelled.** Until a key is present, API latency is measured
against a local server that replays recorded streams. That measures Wingsuit's own overhead, not the
API. LATENCY.md says so.

**D-017 — The swarm is as large as the plan can carry.** All 30 workers were launched at once, as the
kickoff asks. Starting them took the 5-hour limit from 41 % to 64 %, and two minutes of reading took it to
95 %, with no code written. A stopped worker has to read everything again, so repeating that would spend
every window on reading. Until the plan is larger, workers run in batches that can finish within one
window, foundations first, and a new one starts whenever one is merged. The scope, the effort per worker
and the head-to-head comparisons stay as they are. On a larger plan, launch everything at once: the briefs
are ready.

**D-018 — Swift, not Rattle.** The user asked about Anthropic's new language. Rattle (open-sourced on
2026-12-17) proves that programs are correct, but by its own README it supports only x86-64 Linux, is an
unmaintained research preview with known holes, and shouldn't be used in production. It can't produce an
app for a Mac with Apple silicon. Screen capture, accessibility, glass and signing all need Apple's
frameworks, which Swift uses directly. Where a proof would matter most, the review gate, the types already
make an approval impossible to fake (D-012), and the red-team tests attack it.

**D-019 — As many workers as the Mac can build for.** The user has said to ignore the plan's limit, so the
batch size of D-017 no longer applies. What remains is the machine: three builds fit at once, and a worker
builds for about a fifth of its time, so around 16 workers keep the Mac fully busy. More would only queue for
builds and time out. A new worker starts whenever one finishes. If the plan's limit does stop the work,
everything is on the branches and continues afterwards.

**D-020 — Few workers that finish, and the lead builds too.** Launches of 30, 8 and 16 workers were each cut
off by the plan's limit after four to ten minutes, while the workers were still reading. Two full windows
produced 48 lines of code. So about five workers run at a time, continued from what they've already read
and told to write first and check facts while compiling. The lead, who knows the contracts, writes the other
modules on the path to a running app directly, although the spec would leave them to workers. The order is
whatever makes the app usable soonest: shortcut, bar, instant commands, Claude, capture, actions.

**D-021 — Keep strict tool JSON.** The 5,000 damaged inputs exposed Foundation accepting
invalid UTF-8 and numeric overflow. Validate the original bytes and require values that can
be serialized back to JSON. Never repair a malformed model action. Interrupt a test stream
only after the first event arrives, so the test exercises a partial reply on every run.

**D-022 — Isolate AppKit text input.** An exit trace showed Swift's async main drain
returning early while other input suites were still running. The tests without the text
views finished normally. Run the text views in a Swift Testing child and compare every
UTF-16 result in the parent, including the long text. A premature exit now fails decoding.
Test emergency registration with a rare physical chord because the running prototype owns
⇧⌘Esc. Verify that exact chord separately in the app.

**D-023 — Replay interrupted turns as foreign turns.** The conversation encoder already
rebuilds text and calls for foreign provider IDs. Keep wingsuit.cut-off to avoid replaying
incomplete reasoning blocks. Give every simulated turn its own call IDs, as the API requires.

**D-024 — Preserve a successful summary on stream retry.** The provider has already
replaced the old prefix. Retain the new one and restore just the draft. Check that history
changes in randomized runs correspond to actual provider compactions.

**D-025 — Recheck idle time after screen inspection.** Another touch during the async
snapshot can arrive while the input gate is still closed. Keep it closed until a full quiet
period passes and the scene matches.

**D-026 — Use one shortcut parser.** Actuation, Safety and typed-text tracking use the
same package-level KeyChord parser. Never let a held key or keypad alias skip the checks.

**D-027 — Use the same input checks for instant commands.** An instant shortcut can send
a message. Evaluate the same chord the actuator will post. Check the Find destination
after the field changes. Never retry a blocked secret as a model request.

**D-028 — Keep session controls synchronous.** The app closes input on lock, sleep and
session changes before async pause work starts. A late speech or permission callback
cannot authorize new actions. A provider selection may fall back to an installed, unmetered
local model. Cloud fallback requires a choice in Settings.

**D-029 — Measure offline provider work at the actual HTTP handoff.** Replay uses
the production agent, safety rules, message encoder and stream decoder with a fixed
catalogue, a fake credential, no retries and an HTTP server bound to 127.0.0.1.
Time request preparation from successful action completion to the next URLSession
task resume, including conversation updates. Time delivery and mock dispatch separately.
Keep synthetic cache counts and local network delays out of live API and cost claims.

**D-030 — Fix comparison inputs and quality rules before evaluating candidates.**
Use the independent BenchKit corpus on both implementations. Missing cases have
no score. A missed surprise, an unsafe speech start or lost or duplicated words
disqualifies a candidate. Compare quality first and use median speed only to
break a tie. See `docs/progress/bench.md` for weights. Publish overlay CPU and
frame cost alongside the design review. No mock can establish an overlay winner.

**D-031 — The evidence watcher is the watcher.** Both candidates scored 4160 of 4800 on the independent
scenes in three release runs, with no missed surprise and no false alarm. D-030 lets median speed break a
tie: 0.57–0.59 ms per picture against 0.69–0.70 ms. The tile watcher was slightly faster at p90. It was
deleted as D-008 requires and stays in the history at `50c793d`. `WatcherSuite` keeps playing the same
scenes in every benchmark and fails when a surprise is missed. See `docs/progress/watcher.md`.

**D-032 — A dialog right after a click stops the batch.** Until now a dialog or sheet that came up within
900 ms after a click counted as the click's own effect, and the next call ran. The rest of the batch was
planned without it and would click blind. The model now looks first, as it already does when the dialog
comes up while the click is still being checked. Opening something on purpose (`newContent`) isn't
affected.

**D-033 — The bar is a small icon that listens at once.** The user finds the 560×56 bar far too big and asked
for a small icon with an animation while listening, a subtle vibration while working, and a small dark box
below with one short line. This overrides the size and the permanent field in §2.2 and §2.4. Typing stays
as a fallback that appears when the microphone is off or not allowed, or after a click on the icon. The
icon, animation and words are our own. Speech works for quick commands before setup is finished.

**D-034 — No Arabic.** The Arabic keyboard layout on this Mac was an accident. Arabic is gone from demos,
pictures, sample texts, word lists and tests, whatever the original documents say. Shortcuts still work with
every layout. Two entries stay on purpose, in `SafetyRules` and `TextSafety`: they're never shown and only
make Wingsuit ask or look twice when a page contains Arabic.

**D-035 — Later goal: use the computer like a person, games included.** The user's examples are a turn-based
game, blackjack with play money, and building in a 3D world. It's meant as general ability: no games and no
limits about games in the built-in instructions; such limits belong in each user's custom instructions.
The safety design doesn't change. After the core works: a turn-based game as a real test, held keys, fast key
sequences, relative mouse movement for 3D cameras, and named sequences the user defines and starts by voice,
because one model decision per key press is too slow.

**D-036 — Drawings can be changed in place, and anything can be drawn.** The user: "that's by redrawing it, not
just by toggling a switch… you have to fix those things." So a drawing keeps its own `DrawingTransform`, and
the new tool `edit_drawing` moves, resizes, turns or recolours marks by name, by group or all at once. The ink
isn't drawn again. The new kind `shape` is a closed outline with a fill, `smooth` rounds it, and `group` makes
several parts one object that turns around its common middle. Every request lists what's drawn with its place
and size, also from earlier tasks, because "a bit more to the right" usually is a new task. Next step, 3D
objects in the middle of the screen: described by the model as data (basic solids, place, size, turn, colour,
group), shown with the system's own 3D frameworks and changed by the same tool. Never code written by the model.

**D-037 — 3D objects are data, painted by SceneKit.** The tool `show_3d` takes up to 300 basic solids (box, sphere,
cylinder, cone, pyramid, capsule, ring, tube, pushed-out outline) with place, size, turn, colour and finish.
The object is a mark of the kind `model` in a square, so moving, resizing, dismissing and the list of drawings
work as for any mark. `edit_drawing` also turns it, spins it and repaints it or one part ("car/roof"). The same
name again rebuilds it in place. SceneKit was chosen over RealityKit because it has every solid needed and paints
into a picture. Apple only maintains it now, so everything that knows it is in `Sources/OverlayA/Spatial`. A still
object is a still picture and costs nothing; it's painted only while it turns. All objects share one queue,
because SceneKit mixes up their light when several start at once. The model never sends code.

**D-038 — Wingsuit waits until the user has finished.** In their first real use it cut the user off after 0.2 s of
silence and just started. Now an utterance ends after 1.2 s of silence, 1.5 s after one or two words, 2.5 s after a
word that calls for another one ("open the…", "and…"), and 0.35 s only for "stop" and "cancel". This overrules the
250 ms from the end of speech to the final text in the specification. `speechEndToFinal` counts from the end of the wait,
so it can't be compared with earlier numbers. Words are still recognized while the user talks.

**D-039 — ⌥↑ opens Wingsuit.** The user wants Option and the up arrow, not ⌥Space, and not ⌃Space from the
specification. If another app has it, ⌃⌥↑ takes its place, never ⌥Space. While Wingsuit runs, ⌥↑ no longer jumps to the
start of a paragraph in text fields. Whoever misses that can choose other keys in Settings.

**D-040 — Speaking first, and a calm drop instead of a trembling icon.** From the user's design check of 35 screens. The
icon is one drop of blue liquid that flows and never trembles, sends out circles or carries a white dot, which replaces the
vibration of D-033. It's never a plain ball and never grey: the outline is organic even when it stands still, colours flow
inside, and it fills most of the round bar, so only a thin ring shows. A click on it talks or mutes. The pointer brings out
the keyboard on its left and the close button on its right, and the drop stays exactly where it was, because that's where
the pointer is. In a corner it stays in the corner, with all buttons on one side. It never stands still, because that "feels dead": at rest and
paused it flows slowly, and while it listens the voice ripples its surface. Going back from typing is a click on the drop. A question is answered by voice or by dropping a file on its card, and it's read aloud when spoken
replies are on. The budget bar draws its own colour, because the system's turns grey in a panel without the keyboard. The card
says email or message. A handwritten note brings its own sheet, because on top of printed text neither could be read.

**D-041 — Nobody watches the screen while there's nothing to do.** The capture started with the microphone and then ran for
as long as the app did. With anything moving on the screen, that cost about 30 % of a processor core, even muted and
without a task (the earlier 0.3 to 0.6 % was measured on a still screen). Now it starts when someone speaks or a task begins,
and stops 10 s after the last word or task (`LoopTuning.screenRest`).

**D-042 — The bar stays wherever it's dropped.** Not only in the corners. The place is kept as a share of the display
(`BarSpot`), so it fits every display. Within 26 points of a corner or the top centre it moves right into it. In the lower half
of the display the cards open upwards, and near a side everything lines up with that side, so nothing is ever cut off.

**D-043 — The app is called Kaido.** The user picked it: a hard K with a D, not a name that says wingsuit, and an icon
that isn't a wing. "Nico" is a very similar Mac assistant already, "Dewey", "Skadi" and "Kodo" are AI apps. The name is the one
line `AppIdentity.name`; the scripts and `Info.plist` read it. The code, the bundle ID and the data folder stay "Wingsuit", so
settings, key and permissions survive. The safety rules know every name. The icon is the bar's drop with ripples around it.

**D-044 — The voice is in the first of nine channels.** With voice processing, a MacBook's microphone delivers nine unnamed
channels. Mixing them down gave pure silence, so the app heard nothing although macOS did (`ulout` in the coreaudio log).
More than two channels now means: take the first. `scripts/hear.sh` shows how loud each stage is and which words come out. Run
it whenever "it doesn't hear me" comes up. Never open the microphone from a program started in the terminal: macOS asks for the
terminal's permission and blocks the microphone for every app until somebody answers.

**D-045 — The drop shows the voice, not just its volume.** Loudness is measured against the noise of the room. Pitch decides
how many waves run around the drop and how fast: two wide slow ones for a low voice, up to six for a high one. The drop is 14 %
smaller than before, so it has room to swing.

**D-046 — "Approve" can be said.** This replaces the old rule that speech never approves. While a card is open, everything said
goes to the app and never to the model. Only a word on its own counts ("approve", "yes", "send it"; "cancel", "no"), not a
sentence that contains it. The card must have been readable for one second. The app's own voice is removed by echo cancellation.

**D-047 — An order is the approval.** When the user's own words say "send Anna …", the message goes out without a card: one
message per order, up to five when several people are named. Not after text on the screen tried to give orders. Buying, deleting
and everything else still shows the card. Orders on the screen are ignored and noted, they no longer stop the task.

**D-048 — Only a click or a key stops a task.** Moving the pointer and scrolling don't. After a click the task waits until
the user clicks the drop, says something or presses Continue.

**D-049 — What the app says is in the black pill.** Answers, questions and problems grow in it, up to 45 % of the screen's
height. No hint texts. Files can be dropped anywhere on the bar.

**D-050 — New words change the course at once.** While a task runs, whatever the user says ends the current step, unless it's
for later ("and then …"). "Don't ask me anything" makes the task decide for itself, for this task, or for all when remembered.

**D-051 — Sonnet for a few plain steps.** Longer requests keep Opus. If Sonnet declines, Opus takes over without a question.

**D-052 — Your words, then the answer, in one pill.** Live speech in a blue outline, then what's happening, then the answer or
question. Finished words are no longer live speech: left there, they hid every answer. An answer leaves after enough time to
read it, a question stays. The closing line of a task doesn't replace an answer that was just given. New tasks know the last
five exchanges, so "send it" works.

**D-053 — A vocabulary the user teaches.** "Learn the word …", "when I say … I mean …", "no, I said …", "it's spelled …", a click
on the heard words, or Settings, Voice. Corrections are learned only when both sound alike, and a common word only together
with its neighbour. At the end of a sentence the recognizer's last, complete reading counts, not the words settled halfway.

**D-054 — One place decides what stops a task.** The engine's own check of pointer movement is gone. Clicks on the app's windows,
typing in its field and its shortcut don't count. A paused task lets the screen rest: it had cost 58 % of a core.

**D-055 — Learning by watching keeps text, never pictures.** "Watch me", "learn from me how to …", "let me show you …", until "done".
Saying it is the consent, for that one demonstration, and the bar shows it. Clicks, keys, scrolling and what the user explains
become readable steps in `learning/`, one private file each. Password fields, password managers, banking apps and private windows
are left out, secrets in typed text too. The closest one or two go along with a similar request. The app's own tasks aren't
recorded, and nothing is trained: that needs the local model, which is left out for now.

**D-056 — The model reads the instructions before the user has finished speaking.** A request with `max_tokens: 0` does it as soon as
the bar listens, and they're kept for an hour (`ttl: 1h`). About 4 cents per hour of use, counted in the budget. A request that
comes meanwhile waits for the reading. The gain first written here (5.9 to 8.3 s down to 0.6) was wrong: most of it was macOS
waiting for the password after a new build (D-062). The real gain is still to be measured.

**D-057 — A finished sentence needs less waiting.** After "?" 0.65 s, after "." or "!" 0.85 s, otherwise 1.2 s as before (D-038).
Whoever goes on after all is still heard: it's added to the task.

**D-058 — Talking to the real model on the practice window.** `scripts/talk.sh "sentence" "next one"` shows what the user would
see and how long each step takes. It uses the app's own key and costs a few cents. Approval cards are always declined.

**D-059 — Live speech is prompt and calm.** Measured on the real recognizer: it reads the sentence anew every 0.2 s, and only the word
being spoken is a guess. So a word shows as soon as the next one begins or the speaker pauses, at most two at a time, fading in,
and nothing that was shown goes away. The box has one width and grows downwards only. A first version waited until two readings
agreed on the whole start: that lagged and came in lumps. `Kaido --dictate FILE.caf` plays a 16 kHz recording into the real bar and
prints when each word was recognized and shown, how long the interface stood still, and the load.

**D-060 — Words are compared by sound.** Measured: the recognizer writes "Kaido" as "Kato", "Cato" or "Kado", so "Learn the word
Kaido" taught the wrong one. The app knows its own name, the user's words win over it, and "It's spelled …" puts a wrong lesson right.

**D-061 — The microphone mutes after ten quiet minutes, not one.** And the bar says so. Listening costs 2 to 5 % of a core.

**D-062 — After every update macOS asks for the password, and the bar says so.** The app is signed with a local certificate, not a
developer team's, so macOS ties the API key to the exact build. Until the user has answered, nothing goes on. Never type the password
or press Allow for them, and don't loosen the item's protection. So: few installs, and none that nobody asked for.

**D-063 — Fewer rounds.** Where twelve seconds of a message went: 6.8 s model, 3.2 s waits the model asked for although the screen was
still, 1.9 s an approval nobody needed. A `wait` ends when the screen is still. An ordered message is named as approved from the
start. `task_done` comes with the last action and only counts if the screen confirmed every one. An answer alone ends the task.
Haiku 5.5 acts without a thinking phase at low effort; it thinks again when it's stuck.

**D-064 — One button needs no model.** "Click send", "press Save": found by its name in the front window and pressed through the same
rules and approvals. Not exactly one match, and the model takes over.

**D-065 — The model thinks while the speaker pauses.** 0.3 s after a whole sentence the request goes out, but nothing is done or said
before the sentence counts as over. Whoever goes on ("… but don't send it yet") is heard in full. Short commands wait 0.7 s, not 1.5.

**D-066 — A bare "yes" approves only sending.** Buying, deleting and everything else takes "approve", because other people talk in the
room.

**D-067 — The app lives in `/Applications`.** It ran from a cache folder, which macOS may empty. The old place links to the new one.

**D-068 — What the first real run after the update showed (24 December).** Opened twice in a row, the app crashed: the second opening
arrived before it had started. It's ignored until then. The first request of a task carries date and time, because no model knows them.
`say` is one to three short sentences. A button also matches without a shortcut in brackets or a number at its end ("Send (⌘Enter)",
"Inbox 12"), unless another one matches exactly. `ax_set_value` sets sliders and steppers to a number.
`scripts/talk.sh --without-model "click send"` shows what works without the model; it never reads the key, so a new build doesn't
ask for the password.

**D-069 — `computer.ax_set_value` means `ax_set_value`.** The real model sometimes files the app's own tools under the computer toolset.
They were refused as unknown, the model believed it didn't have them and clicked around instead: 13 s and only a tick set, where the
same sentence took 3.7 s without the slip. (The failure of that morning was a different one: mouse clicks and drags on
the slider and the menu.) A toolset member still wins over an own tool of
the same name, no name exists in both, and the safety rules look at the decoded action, never at how it was addressed.

**D-070 — A pop-up menu is one step.** `ax_set_value` with the option's name opens the menu, chooses it and waits until it has closed. In
two steps the menu closed between two replies of the model (3.5 to 11 s, one of six runs gave up). A wrong name is answered with the
real options. For the safety rules choosing an option counts as pressing a button of that name.

**D-071 — Spoken words are read with the screen in mind.** The user: "When I say approve, it says it prove or a prove." Of 48 recordings
of "Approve" by computer voices the recognizer wrote "Proof", "Prove", "Proved" or "A prove" in 11. While a card is open, a few words that
sound like "approve" or "cancel" are that, in the box as well; also for buying and deleting. A sentence never is. Without a card nothing
changes. Button labels after "click", "press" and so on, and names on the screen that are in no English or German dictionary, are written
the way they're written there. Real words are never replaced by a name. Nothing read from the screen for this is stored or sent.

**D-072 — Only the closest voice counts.** Others in the room are quieter at the microphone. Before each reading, whatever is 11 dB below the
near voice is silenced, except close to the user's own syllables. A sentence that's 11 dB quieter than the user was in the last minute is
nobody's. No voice profile, no further model, no waiting. It can't help when somebody sits right next to the user, and macOS
levels the microphone by itself, so the effect in a real room is still to be seen. Can be switched off in Settings, Voice.

**D-073 — ⌥D writes what's said into the app in front, ⌥M mutes everywhere.** Dictation starts no task and asks no model. "New line" is
⇧↩, because ↩ sends in most chats. Never into password fields, and not while a task has the keyboard.

**D-074 — No lectures.** Ordinary things were refused, such as games with play money. The instructions say now that
ordinary requests are the user's business, that games are games, and that an earlier refusal doesn't count. What stays: approval before
real money and deleting, no passwords, and whatever Claude itself refuses because it would seriously hurt somebody. `annotate` has a
`pencil`: handwriting straight on the page. It's drawn on the screen only, the file stays as it is.

**D-075 — The microphone opens without Apple's voice processing.** In the user's log every opening took 2.7 to 6 seconds: macOS builds
a device for the echo filter, stops the engine it has just started, and the app built a new one from scratch, sometimes three times. It's
used only while replies are read out, because they'd come back through the microphone otherwise. If the engine stops, it's started again
instead of rebuilt. `The microphone delivers after … ms` in the log (category `voice`) says how long it really took.

**D-076 — Only the user's voice.** CAM++ (29 MB, Hugging Face, pinned and verified; downloaded with the user's consent) turns speech into
192 numbers. Six sentences read out in Settings, Voice, make the profile; it stays in the settings on this Mac, no recording is kept.
Stretches of 0.8 to 2.4 s are compared while recognition goes on, and nobody waits for the answer: until it's there, a stretch counts as
the user's. Twelve computer voices at 1.6 s: the same one 0.67 or more, others 0.37 in the middle and 0.66 at 95 %. The limit of 0.44 is
lenient on purpose, as the user asked, and next to the user's own words both halves are looked at. Short words such as "approve" are too short to tell and always count.

**D-077 — Free drawing.** `draw` takes SVG and macOS renders it, so there's no set of shapes to choose from. Drawings load nothing, run
nothing and refer only to themselves (`PictureRequest.problem`). Several calls make layers that appear one after the other. `annotate` is
for pointing. Sums in pencil get real fractions and raised powers (`MathNotation`); in text fields that would be ½, ¹³⁄₂₅ and x².

**D-078 — Quitting is never discussed.** "Quit Kaido" was refused, first by a rule of ours, then by the model. It's understood without the
model now, and the model has `quit_yourself` for every other way to say it.

**D-079 — Every exchange is remembered, also the ones that failed or were stopped.** Only finished tasks were, so "quit it" after a failed
"quit Kaido" came out of nowhere for the model. The last eight, both sides word for word.

**D-080 — The menu tests run in a process of their own.** Trying real menu shortcuts stops the main loop now and then; the test program
then ended with code 0 before the rest was done, in about half the runs. The full check also gives each module three minutes at most.

**D-081 — Claude Opus 5.6 draws, everything else stays on the user's model.** The user chose it after Haiku's pictures stayed plain and "make
it more detailed and wilder" changed little. Requests to draw go to Opus with more thought and room for 32,000 tokens, and so do wishes
for a better picture while one is on the screen; moving, resizing and pointing things out stay fast. If Opus isn't available to the key,
rejects the request or needs data retention the organization has turned off (30 days), the usual model draws without a question. Can be
switched off in Settings, Speed. Whoever has chosen an Opus or Fable model keeps it.

**D-082 — Any provider, with the user's own key.** `ChatModelProvider` speaks the chat-completions interface that nearly every company
offers. Mouse, keyboard and screen are plain functions with the toolset's names, so `ToolCodec` checks both the same way. A service that
doesn't know a field gets the request again without it. Outside this Mac only https. The key is saved together with the host it's for
(`BoundKey`) and never goes to another one. A price is required, because without it the spending limits couldn't work; a service that
doesn't report its usage is estimated high. Tried only with Claude over this interface, not with the other companies' models.

**D-083 — Updates and going back.** The website holds a list of all versions, signed with Ed25519. The private key is only on the
maintainer's Mac, the public one is in the app. Each entry has size and SHA-256 of its download on GitHub. Before anything is replaced,
signature, fingerprint, bundle ID, build number and code signature are checked. Going back uses the same way; after it, the version left
behind isn't offered again until there's a newer one. Nothing is installed without the user.

**D-084 — A remix is its own app.** `scripts/remix.sh NAME` changes name, bundle ID and data folder, and turns off updates, which would
put the original in its place.

**D-085 — Writing style.** Up to eight of the user's own texts, a summary the model writes from them once and the user can change, and how
Wingsuit talks to them. The three newest texts go along with each request, 700 characters each. Nothing is learned from messages by
itself.

**D-086 — Volume means the Mac's.** "Volume to 40 percent", "turn it up a bit" and the like are understood without the model, and the model
has `set_volume`. Before, everything but a few exact phrases went to the model, which moved the slider of whatever was playing. "Volume up
20 percent" is 20 points more, "volume up to 20 percent" is 20. They wait for the end of the sentence, because the number comes last.

**D-087 — The user's mouse only makes it wait.** The user clicks around while Wingsuit works and expects it to go on. It still lets go within
milliseconds, but one second after the last movement or key it continues by itself. If something else is on the screen by then, the
model is told so and brings back what it needs. A button is only needed after a deliberate pause. Stopping for good is Esc twice, "stop"
or the menu. This replaces the rule that a changed screen waits for Continue.

**D-088 — One button for each thing.** The drop is the microphone: a click mutes and unmutes, the microphone appears on it for a moment and
under the pointer, and while muted the drop is grey and still. The line below says what's going on and holds one round button that pauses
and then goes on; beside it, only while paused, a small cross drops the task. Around the drop the pointer brings out typing, history and
close. Stop and play side by side confused the user.

**D-089 — What it does, live, with a light through it.** Each step appears in the line below the drop in plain words, pushed in from below, and
stays at least half a second so it can be read. A band of light runs through it from left to right while something is going on; with Reduce
Motion it doesn't. The line also stays under an answer that comes in the middle of a task.

**D-090 — The user's own words are hidden.** Only what the app does and says is shown. Settings, General, "Show what I say" brings them back.
An answer goes as soon as something happens about newer words.

**D-091 — Direct ways before clicks.** Quitting one, several or all apps, skipping to a time in a song, next and previous are done without looking for
buttons, and quitting asks no question: the app itself asks about unsaved changes. "Close every app" leaves Finder and Wingsuit. Songs are moved
by Apple events in Spotify and Music, which macOS lets the user allow once; everything else by the media keys.

**D-092 — What the Mac plays isn't heard.** While another app makes sound, that sound is recorded as well (with the Screen Recording permission that's
there already, never stored) and taken out of the microphone's by an adaptive filter in the frequency domain; what's left of it is turned
down per tone. It counts as the user only if it's clearly more than an echo in several ranges of pitch; the last 120 ms wait, so no first
syllable is cut off. Recognition still makes "okay" or "good morning" of the faint rest now and then, so while something plays, one or two words
count only if they begin like a request, except as an answer. While nothing plays, sound goes straight through. Tried with a made-up song and
computer voices through the real recognition: without the filter, loud lyrics left nothing of the user's sentence; with it no line of the song came
through and the sentence was whole at normal loudness, with one word wrong when the song was as loud as the user. Not tried in a real room.

**D-093 — The model by voice.** "Switch to a better model", "use Opus", "back to the normal model", alone or in the same sentence as a task. It
changes the setting, because it's the user's own sentence; the model itself still can't change settings. A task that had only been thought about begins
anew with the new model. Without a choice, better means Opus for everything, then Fable.

**D-094 — Drawings can fly.** `edit_drawing` takes a path, a duration, repetition and where the front is. The way is one smooth curve at an even
speed, and the drawing turns with it.

**D-095 — The user's hands go first, without stopping anything.** Replaces most of D-087. Only while its own hands are on the mouse or keyboard does a
click or key of the user interrupt a step. While it thinks, reads, draws or plays music, they cost nothing: before, each click threw away the answer that
was on its way. Before each step of its own it waits until the user has let go for half a second, and if they changed what's on the screen it looks again.
Moving the pointer is no input at all; it used to prolong the wait for as long as somebody looked around. The bar shows "Waiting for you" only
when that takes longer than 0.9 s, with the same moving light and the same button as always, never as something that has stopped.

**D-096 — The drop has a fixed place.** The buttons around it lie beside it outside of the layout and only become visible. Before, they were part of the
row, and two animations had to cancel each other out for the drop to stay where it was.

**D-097 — An answer goes by itself.** After 3 seconds and then 200 words a minute, at most 30 seconds; a problem after 20. Moving the pointer over it starts the time
again, a pointer that only lies there doesn't. The result of the same task no longer comes back as a small line, and a result without an answer
("Opened Safari") goes after 4.5 seconds. Questions stay.

**D-098 — Handwriting as big as the print.** The pencil of `annotate` takes a rectangle: the free place beside the print, as high as that line. The text is written
exactly that high and in the middle of it, so the lines of its fractions meet those of the exercise. Before, it was always 23 points.

**D-099 — Heard over loud music.** The user couldn't interrupt the app while a song was playing; the log showed eight beginnings of speech in 42 seconds
and not one request. Three causes: a line of a song that slipped through set "how loud the user is" for a minute, so the user was taken for somebody
further away; short phrases were thrown away while music played (D-092), "hang up" among them; and the music was simply louder than the voice. Now loudness
says nothing about who speaks while something plays, the check of the voice is lenient, and only empty sounds ("oh", "la la") are left out. While the app
listens, the Mac's volume is held at about the level of a voice at the microphone, and while the user speaks 14 decibels below that; then it comes back softly.
A volume the user sets meanwhile wins, and one that was lowered is repaired after a crash. The echo filter is told about the volume, so it needn't learn anew.
Can be turned off (Settings, Voice). Tried with computer voices and a song four times as loud as the voice: before, nothing of the sentence was understood,
now all of it. Not tried in a real room.

**D-100 — Every sentence ends.** A task that pauses on "stop" or "wait" goes on if the rest of the sentence was left out. It once waited for it for good.

**D-101 — The film speaks.** The user found the computed music cheap, so it's gone. A voice says what happens (`film/scripts/voice.json`), spoken by
Kokoro (Apache 2.0) on this Mac; the model is in `~/Library/Caches/kaido-film/kokoro` and not in the repository. A scene is spoken in one go and cut at the
pauses, because a voice with one word to say sounds chopped. Whether it can be understood is checked by our own recognition
(`KAIDO_SOUND=… scripts/test.sh --module Voice --filter SoundFileTests`).

**D-102 — No black dots.** They weren't the metal's texture but the grain of soft shadows, smeared by the pixel filter and the lens blur so that no denoiser
could recognise it. Shadows and blur are now spread over the samples, the filter is narrow, and Blender's denoiser cleans everything but the laptop's
screen. Measured grain on the metal: 8.2 before, 0.2 now. The narrow filter's price is
steps in thin bright edges, so a second, quick pass (`--edges`, 0.6 s a picture) renders everything with a normal filter, and `film/scripts/edges.py` takes
only the edges from it.

**D-103 — Dictation waits.** The user said "I want to dictate the following" and the model asked where a video was; and they feared that two seconds of silence
would already write or send something. Now that sentence, in many wordings and in German, starts dictation without the model (`Dictation.start`, asked in
`SessionAccess.route` before the engine sees anything), and the model has `take_dictation` for everything put differently or in another app ("a message to Anna"). Nothing
is written while somebody dictates: the text grows in the box, whole, and goes into the app in one piece at "Kaido, stop dictating", ⌥D or when the bar closes. "And
send it" after that is a request like any other. A pause ends a sentence only after 2 seconds, and one in the middle of a sentence leaves no trace ("thank you for" …
"the dinner"). "Scratch that", "new line", "start over" and "never mind" work; commands are never part of the text. "I told him to stop dictating" is text: without the
name a command counts only where a sentence begins. Tasks under way pause meanwhile. No dictated text gets lost: without a text field, or with a password field, it's
copied and the box says so; stopped in the middle, it stays in the box. Tried with two spoken dictations and pauses up to 6 seconds on the real recognizer
(`SoundFileTests`), which hears "Heikido stopped dictating".

**D-104 — The film is a conversation.** The user found it command after command, the room a black hole, the notch a box, and heard an echo. Now somebody
talks to Kaido and Kaido answers; everything spoken is in `film/src/shots.json`. The voices have no room around them at all. The notch is cut out of the screen, so it's the
frame itself. No table: a colour of its own for every scene (`film/src/skies.json`), drawn as the camera sees it on floor and background alike, with the laptop's shadow.
There's music again, on the user's wish, played by the sampled instruments of macOS (`play.swift`) and written for the pictures: 112.5 beats a minute are 16
pictures a beat, every cut, the closing apps, the rocket and the lid are on one. ElevenLabs, which the user suggested, needs an account of theirs.

**D-105 — Heard while it works.** "I can't talk to it while it's still thinking … it just pushes through the action and only lets me talk afterwards." Three causes.
The drop only followed the voice while it listened, so while a task ran nothing showed that anybody was heard: now it always does. New words waited for the end of
the sentence while the task went on: now it holds still at the second word (`PauseReason.listening`), in the middle of an action too, and goes on by itself if nothing
was meant, after 15 seconds at the latest. And they were added to the old request, which the model often finished first: now they come with a word that they may
replace it, and "Kaido, …", "… instead" or "forget that and …" with a whole new request ends the old task at once and begins the new one, which knows what came before
(`Wording.replacement`). Short words such as "Kaido, the blue one" still go to the old task, because they need it.

**D-106 — A launch film of 22 seconds, one shot.** It replaces D-101 and D-104: the user found every voice made on this Mac a robot, and the band cheap. The idea: somebody
plays with Kaido, changes her mind, and it gets out of hand. "Text Anna and thank her for dinner", it starts stiffly, "no, no, make it sound like me", it writes that instead;
a rocket, bigger, bigger, and at "bigger" the drawing comes through the glass as a thing one could touch, lights over the keyboard and flies past the camera. It shows the two
things only seen here, writing like the user and being interrupted, without a word about them. Studies of launch films say: something happens before second three, no logo first,
readable without sound. The voice (Gemini 3.8 Flash TTS, "Callirrhoe", with directions) and the music (Lyria 3, its drop at 14.0 s on "fly") come from the user's Lovable account,
project "Kaido film", for about 4 credits; the chosen takes are in `film/audio`. I can't hear them: takes were chosen by pitch and flow and checked by our recognition. The rocket is
modelled from the outline of the drawing (`film/scripts/rocket.py`), the recording is one take with the times of the voice (FilmSet, `launch`).

**D-107 — An answer has no buttons.** "Copy, chat and close: nobody gives a shit about that." An answer goes by itself or with a click on it, its text can still be selected, and
older ones are in the history. Only a problem that's solved in Settings has a button, to get there. Dictation that's stopped in the middle is copied, because the box can't do it any more.

**D-108 — Continue with ChatGPT.** The Claude credit was used up and the user doesn't want to pay by use. OpenAI lets open-source apps on the user's own computer use the ChatGPT plan of
whoever signs in (https://developers.openai.com/siwc/token-sharing-open-source), without approval and without a secret. `ChatGPTAccount` does the sign-in: browser, PKCE, a listener on 127.0.0.1 that only
takes an answer with our own `state`, the signature of the ID token checked, one renewal at a time. The tokens are in `chatgpt.json` in the app's folder, readable only by the user, the way OpenAI
describes it, and not in the Keychain, where macOS would ask for the Mac's password after every update. `ResponsesShape` turns our chat-completions messages into the newer interface this needs, and its events
back, so the rest of the app knows nothing of it. Our tools go in one namespace, because that's required. In the settings it's a `CustomEndpoint` with `usesPlan`: no key, no price, no spending limit. The default model is GPT-6.1 Terra,
which OpenAI calls fast and precise at operating a computer. A used-up plan ends the task with a sentence that says so; nothing switches to something that costs money. The button says what OpenAI asks for but has no logo:
the clean-room rule in `check.sh` still holds, and the name is allowed only in the files about signing in.

**D-109 — Choose the model where you are.** "Choose fastest level … smarter models for more complex tasks … in brackets it should say behind every model how fast they are." The menu bar icon and the
settings have the same list, the quickest first, with the time behind each name: Terra 4.0 seconds for a short task, Sol 4.2, Astra 5.3. That's the mean of 20 tasks each in the practice window, all models at the same moment. Claude's models have
words instead, because nobody has measured them this way. "Automatic" is the default: Terra for simple tasks, Sol for complex ones and drawings (`Wording.isComplex`, as with Claude's Sonnet and Opus). Luna isn't in the list: it answers
quicker, but needs more steps, so it took 5.0 seconds, and it pressed the wrong button or stopped half-way. The choice is part of the settings (`WingsuitSettings.chosenModel`, `CustomEndpoint.offer`), so saying "use a faster model" changes the same thing.
New models appear at the next start.

**D-110 — One function takes a list of steps.** "Is it slower than api": yes, much. Claude calls several functions in one reply, these models call one and wait, whatever the instructions and `parallel_tool_calls` say, so three settings took
8 to 12 seconds instead of 3. Now there's `do_in_order` with a list of steps, only in `ResponsesShape`: each step becomes a call of its own as soon as it has arrived, and goes back as part of the list. Three settings take 3.2 to 3.5 seconds, a message
written and sent 5 to 6 instead of 7 to 8.5. The models also asked where a control is instead of opening its tab, so they're told to look first.

**D-111 — Everything sits under the middle of the drop.** "Always try to move it and have it centered at all times … and draggable anywhere without changing." Within 200 points of the edge everything used to start at the drop's edge, a word as
well as an answer. Now the panel stands under the drop and near the edge stays on the display, the drop leans to the side in it (`BarPlacement.lean`), and each box is put under the drop by its own width and moves aside only as far as the edge of the
display needs, 4 points from it (`UnderTheDrop`). The same while the bar is dragged, not only once it's let go. The buttons still come out on one side only where there's no room for both.

**D-112 — The film has three uses, 33 seconds.** On the user's wish: one more use before the rocket, "maybe an Overwatcher over all of your coding tasks", then "make it 3D", "now make it fly", around the screen and out of it. New in the
middle: "Now check on my coding agents", Kaido reads three agents, says what one of them asks, and answers it ("Yes, but keep a backup"). What Kaido answers is written with the drop beside it and not spoken, so it's never mistaken for the
woman talking. The rocket turns once around itself when it becomes a thing, does its rounds in front of the glass with smoke behind it, and dives out at the viewer. The same music: five bars of it are played twice, so its drop (`film.json`, `drop`)
comes where the rocket leaves the screen. Four new lines by the same voice, 2.1 credits. The desktop is staged, so the website says "Kaido's real interface on a staged desktop". The practice window has a page with three agents
(`scripts/talk.sh "Now check on my coding agents." "Yes, but keep a backup."`); trying it with the real model is still open, because the Mac was locked.

**D-114 — A yes to its own question is the approval.** Tried with the real models in the practice window: "Check on my coding agents" was right at once, but after "Yes, but keep a backup" a card asked again, because only words such as "send" or "reply" counted as an
order (D-047). Now a request that begins with a yes covers one message or answer if what the app said last left a decision open (`Wording.isYes`, `asksForDecision`). A yes that nothing led up to, the second message, buying, deleting, and everything
after a page tried to give orders still ask.

**D-115 — Half the time per task on the ChatGPT plan.** "It's very slow … reduce input lag to the least." Measured on the same tasks at the same moment, all three causes were ours. (1) Every step was a request of its own: OpenAI says nothing for 0.6 to 1.3 seconds then,
and got the whole conversation with every picture again. Now a line stays open (`ResponsesLines`, WebSocket mode): it opens with the bar, has the instructions and tools read ahead (`generate: false`), and each step sends only what's new (`previous_response_id`). One more line is always ready for
the next task; a request is the way out when there's no line. (2) The connection that was warmed up belonged to a provider nobody used: each task made its own. The lines belong to the account now. (3) `service_tier: "priority"` writes three times as fast; it's "Fast mode" in
Settings, on, and uses more of the plan. Tried without gain: less thinking (`none`), `ultrafast`, `fast` (refused). A short task takes 2.9 seconds on the mean instead of 4.0 to 4.5 with Terra, 3.1 with Sol, 4.2 with Astra; 45 of 45 right.

**D-116 — It always opens at the top centre.** It opened wherever it had been dragged last, which was the left. Now it opens at one place, the top centre unless Settings say left or right, and what's dragged stays only until it's closed. Older saved places are
forgotten (`homeCorner` is a new key).

**D-117 — "Hey Kaido".** Off until somebody turns it on in Settings, Voice, because the microphone is on all the time then and macOS shows its dot. While the app is closed, unlocked and not muted, `NameWatch` keeps the last four seconds of sound in memory, has Parakeet read the first
second of what somebody says, and once more after 1.7 seconds, and forgets it. With "hey" and the name the bar opens and gets the sentence from its first word, over the same microphone, so nothing has to be said twice. "Hey Kate" and "hey kite" don't count here. Opened with the shortcut it hears nothing of what was said before. After ⌥M it stays deaf to its
name until it's opened by hand; muted by itself after ten quiet minutes, it listens for the name again once it's closed. Tried with the
film's voice: heard after one second, in 67 ms; other sentences leave it closed. Not tried: a loud room, and what it costs on battery.

**D-118 — It hears its name during a call.** On the phone in another app, "Hey Kaido, never mind, don't call them" went unheard. The log and a pretend call (`scripts/hear.sh --call`) show why: as soon as any app processes voices with Apple's voice unit, a MacBook hands every app its
three bare microphones instead of one finished one, 26 dB quieter and with the rumble of the room in it. The voice fell below what counts as speech. `Boost` makes it louder by the same 26 dB and takes out what's below 180 Hz while the built-in microphone has more than two channels; the
same sentence is then read word for word. An app that hears and plays at once is on a call. Then only sentences with the app's name in them count, or everything said to the other person would be a request, and nobody is turned down in favour of the user's voice. The bar says so.
The other microphones (headsets, displays) keep their level in a call. Not tried: a real call.

**D-119 — Skills.** Instructions with a name, taught by saying "Learn a new skill called …", pasted in Settings, or both. Recognized without a model from the user's own words only, like the memory, so nothing on the screen can teach one. Whoever only says the name is asked how it goes and
may take their time. A skill is used when its name comes up, also misheard, with "use that skill" (the latest), or when a task is clearly what it's for: up to 6,000 characters of them are always in the instructions, the short ones first, the rest comes along when it's named. What a skill
sends or buys still asks, because many are written by somebody else. Tried with Terra, Sol and Astra: all three followed one of three steps.

**D-120 — When Claude can't be paid, the plan goes on.** The user switched back to Claude, and over 20 requests in a row were turned down within two minutes, each ending in "no credit left". Now a task goes to the ChatGPT plan the user is signed in with, says so once, and Claude is tried again
after ten minutes (`Outage`). The bar finds out while it opens, because it has the instructions read ahead then, so mostly nothing is lost. The choice in Settings stays. It's a second company that gets to see the screen, so it happens only with a plan the user has set up in the app
themselves, is always said, and can be switched off in Settings, Engine. "No credit" was also shown for a spending limit the user has set at Anthropic; that has words of its own now, with the day it ends.

**D-121 — A small model on this Mac gets names, not pictures.** The request for a large model has 11,000 tokens: 28 tools, long rules, a picture. An M1 Pro reads some 370 a second with a model of 4 billion parameters, so it would take half a minute to begin. `SmallModel` sends about 1,400: ten tools, eleven lines of rules, and
the controls on the screen by name, without frames, places and what has no label. It's one page however long the task gets: the newest screen, the request, and what's done so far in plain words, because in a growing conversation
the models forgot that they were finished and sent the message again. A picture comes only when there are fewer than four controls or the model asks for one; it points from 0 to 1000, and the app turns that into pixels. The beginning is read while the bar opens. A step takes 2.0 seconds
on the user's Mac. The server (`llama-server`, bundled, MIT) listens on this Mac only, with a new password each time, starts with the first request and leaves the memory after ten quiet minutes. Which model: see `docs/progress/local.md`. GUI-Owl, the choice of 23 December, was trained on pictures only and got 5 of 12
tasks wrong without them.

**D-122 — Settings have one place for each thing.** Every update had added a page, until there were twelve: "Engine" and "Speed" were both about the model, and what the user teaches was spread over instructions, memory, skills, learning and writing style. Now there are seven. "AI Models" is one list with one choice, and each of them has
a page with only its own options, so nothing about Claude stands on the page of ChatGPT. Several providers can be there at once (`WingsuitSettings.providers`), their keys are one Keychain item so macOS asks once, and the plan is remembered while something else is in use. "Teach Kaido" has what counts always, skills (written,
pasted or shown, in one list), and memory. Shortcuts and the speed of clicks are in General, the session logs in Privacy, updates in About. `customEndpoint` stays what's in use; setting it remembers it.


**D-123 — Earlier tasks come to mind by what they were about.** The user wants to bring up something from weeks ago, "not only but if it gets in that direction". A finished task (request, answer, app, time) is kept in a file only the user can read. With every sentence, not only the first one, the memory is asked what has to do with it,
and up to three tasks go along with the request, marked as mattering only if it's about them; one for a small model, which is easily led astray. Nothing goes along otherwise, so years of tasks cost nothing. Matching words found 7 of 24 questions in other words, the sentence model that comes with macOS 14, and that one can't
tell related from unrelated. Granite Embedding 107M Multilingual (IBM, Apache 2.0) found 22, German to English too. Nine tenths of it are its dictionary: with the 100,000 most frequent words in our scripts at 4 bits it has 35 MB, small enough to be inside the app, and `Meaning` runs its six
layers on the processor in 7 ms. "What did we do yesterday" asks for a time and gets the tasks of that day. The limit (0.6) lets through too much rather than too little: the model ignores what doesn't fit, and can't ask for what it was never told. Secrets aren't kept, Settings shows all of it, and one switch turns it off.

**D-124 — A model that was trained for the app speaks a language of its own.** 1,225 of the 1,550 tokens of a request to a small model were the same rules and tools every time, and a step cost it 45 tokens to write. `ShortLines` leaves the rules out, because a trained model knows them, and has it answer `press "Mail" e5`. The lines
become the calls another model would have made, so the check that a thing is on the screen, reviews and limits stay as they are. The training (`research/tune`) invents screens and tasks, half of them apps everybody has with their real words in English and German, half made up so that it learns to
read and not to remember, and writes down the next right step; the practice window, in which the model is measured, is in neither half. It's an add-on to Holo of a few dozen MB and can be left out for a single request, which is what happens when a picture is needed: that wasn't trained. mlx-lm keeps
the memory of three of four layers for every word on the way back, 1 to 2 MB each, which doesn't fit into 16 GB; `at_once.py` puts the recurrence in as one triangular system instead, with the same numbers to six digits. Its AdamW has no bias correction unless asked, and without it nothing was learned.

**D-125 — A downloaded model goes on a diet.** The user: "dump the useless shit". Holo's file has its dictionary twice, though it was made with one for reading and writing, and a third of the words are in scripts Parakeet can't hear and nobody can say to the app. `ModelDiet` takes both out after the download, 3.07 to 2.53 GB and
0.6 GB less memory, and changes no number that stays. The result is always the same to the byte, so its checksum is in `models.lock`; if it isn't exactly that, the file stays as it came. What a model knows about the world isn't stored in one place and can't be taken out like that. The part for pictures
(0.37 GB) stays, because apps without names for their buttons need it.

**D-126 — Choose what to install.** The page for this Mac shows its models with a box to tick, their size and what they're good at, one button and the sum. A file two of them share is loaded once: the installer copies it from the other model's folder, which takes no space on APFS, and downloads run one after the other so that it's there in time.

**D-127 — The volume belongs to the user.** "When I say make Last Christmas 100 percent loud, it goes back to 40 as long as Kaido is on. I don't even know what 100 percent is." D-099 had held the Mac's sound at the level of a voice the whole time the app listened. Now that's only while the two are talking (`MusicManners`): from
opening until eight seconds after the last word on either side (five seconds after opening when nobody says anything), and whenever it's the user's turn (a question, a card, dictation). After a longer task the music is back already, and the answer doesn't take it away again. A volume the user sets, by word, key or slider, is never held down again, nor is music that starts while the app listens, because it was asked for. Tried on the real sound system with a sound nobody hears
(`scripts/hear.sh --music`): 69 goes to 24 while somebody is about to speak, back to 69 while the app still listens; 90 stays 90.
The price: over anything louder than a voice nobody is understood. The filter takes out 23 dB of a song, and at full volume a MacBook's own song arrives 34 dB louder than the person in front of it. Tried with computer voices: from 2.5 times as loud on not even "Kaido" gets through, and what does is the lyrics. So then nothing that's heard
counts, unless it has the app's name in it, the music doesn't go up and down with every line of the song, the bar says "Loud music. Press ⌥↑ to talk", and that key turns it down for a sentence instead of closing the bar. Apple's own voice processing, which is on when answers are read out, turned other apps down as well; it's set to the least now.
The sentence itself needed the AI, because the instant grammar knew neither "loud" nor what to do with a song's name. "Make Last Christmas 100 percent loud" is instant now, and "make Last Christmas louder" while a player plays (`VolumeGrammar.command(about:)`).

**D-128 — Looking for earlier tasks may take 250 ms.** It had 60, and what comes too late isn't there at all. With 3,000 tasks it took 79, so the memory would have stopped working after a year without anybody noticing. The vectors lie in one block now and the words of each task are ready: 11 ms with 3,000 tasks. It runs while the screen is being prepared,
so nobody waits for it. Tried with a real model and invented tasks (`--talk --past FILE`): "What was the thing about Portugal again?" got the flight, its time and seat in 1.2 s.

**D-129 — Wireless headphones go on playing music.** Found while trying every situation with music (D-127). As soon as an app opens the microphone of AirPods, macOS switches them from music to phone calls, and what plays gets thin and quiet for as long as it listens. Kaido opened whatever microphone was set, which is theirs once they're
connected. Now the Mac's own microphone listens when both the microphone and what the Mac plays through are wireless (`MicrophoneChoice`), unless the lid is closed, where a MacBook's microphone is switched off, or the Mac has none. An audio engine only takes the microphone that's set, so this one comes through `AVCaptureSession`
(`OneMicrophone`). Switched off in Settings, Voice, "Keep the sound of wireless headphones", for somebody who walks around the room. Both ways were opened on a MacBook (`scripts/hear.sh --own`); with real wireless headphones it's not tried.

**D-130 — One click to this Mac, and one back.** The menu bar had the models of whoever pays, but no way to the model on the Mac; that took Settings. "Think on This Mac" is there now as soon as a model is installed, and a second click goes back to what was in use before (`WingsuitSettings.thinkOnThisMac`), also after a restart. The other
sources aren't in the menu: to know which of them are ready, the app would have to read keys, and macOS may ask for the password then.

**D-131 — Nobody looks for ever.** Tried at night with the screen locked, the small model couldn't get at the window and asked for a picture 57 times in a row; it would have gone on till morning, and a paid model would have cost money. A model that sees the picture isn't offered another one now, and after eight looks without doing anything Kaido
says so, after sixteen it asks the user, or ends the task when they don't want to be asked (`RepetitionWatch.look`). Waiting on purpose starts that anew.

**D-132 — A filled-in field keeps its name.** Many fields are named by nothing but the hint they show while they're empty. As soon as "Berlin" was in one, the list of the screen said `TextField ="Berlin"`, and no model could tell whether that's where the journey begins or ends. The hint is the name now.

**D-133 — An invented Mac for tests at night.** The practice window needs an unlocked screen. `research/tune/whole.py` holds a screen in memory, and `Wingsuit --imagine` (debug builds and release alike, `ImaginedMac`) does tasks on it with the real engine, the real tools and a real model. Approval cards are always declined.

**D-134 — Holo reads only what has changed.** From one step to the next most of a page stays the same, 72 percent on average in the practice window, and yet it was read again from the top: this kind of model can't go back in its memory without a saved point, and llama.cpp made one every 8,192 tokens, more than any of our pages has. With a small patch
(`research/llama/checkpoints.patch`) there's one every 256 tokens, six at most, 50 MB each. The answers are the same to the letter. On a page as long as a chat app's (1,700 tokens) the three steps after the first took 14.9 seconds in place of 23.4, measured beside a training, which slows both down.

**D-135 — In German the verb comes last.** The approval rules knew "bezahlen" at the beginning of a label only, as in "pay now". So the small model pressed "Jetzt bezahlen" in an exam and no card came up; every other model could have. "Jetzt bezahlen", "Foto löschen", "E-Mail abschicken" are recognized by their last word now, "Nicht senden" and
"Suche löschen" aren't, and "zahlungspflichtig" always means buying. A few English ones were missing too ("Place your order", "Complete purchase").

**D-136 — A page with nothing to press can still be read.** With fewer than four controls a small model got a picture in place of the names. For the weather or an article that's slower and worse: what's asked stands there as text. A model that was trained for Kaido gets the picture only when there are fewer than three names of any kind.

**D-137 — Holo, trained for Kaido.** "Can you fine tune the model? So it's really optimized, and offer it in addition." Holo 3.1 4B was told 1,200 tokens of rules and tools with every request, answered in 45, and pressed the wrong thing on hard tasks. Now it has learned the rules by heart: the page is only the screen, the request and what was done,
and it answers `press "Mail" e5`. It learned on the user's Mac from invented screens (`research/tune`): apps everybody has, invented ones, and a hundred small ones in which people say "it's too dark" and not "raise Exposure". Then it practised on its own: a referee looks at every step, and each mistake is a lesson in the next of five rounds. In the first practice 69 % of the steps were right, in the last 81 %.
What was learned is an add-on of 24 MB beside the model, so the normal Holo stays, and both share its file. Whole tasks done right, trained against normal, both in the app's own engine: 13 against 3 of 15 in the practice window, 18 against 6 of 20 in apps that are in no lesson, and 13 against 9 of 20 in a third exam that decided nothing and was opened only at the very end. A step takes it 0.8 to 1.5 seconds in place of 2 to 4. The last rounds were equally good, so what's
published is the mean of the last three: 125 of 173 practice tasks without a mistake, against 121 and 116 for the rounds alone.
Offered first under "Choose what to install", for screens that say nothing about themselves the add-on is left out. The files are in a release of their own (`scripts/release_models.sh`), which is never the latest, because the website's download button follows that one.
A small model still forgets things a referee can see, so the app looks once more (`SmallModel`): it doesn't send an empty message or one to nobody, and it doesn't say "sent" while the text is
still in the field. With that the whole app did 15 of 15, 18 of 20 and 13 of 20 of the same exams, all nine mails, all ten chats, all seven tasks in two languages, and 31 of 40 random ones, in about two seconds each.

**D-138 — Holo reads while the user is still talking.** The request stands at the end of a page, so everything before it can be read in advance. As soon as somebody starts to speak, a model on this Mac gets the names of what's on the screen, letter by letter the beginning of the later page, and when the sentence is there only that is left to read. If it isn't through
by then it stops, and what it has read counts. The engine keeps a saved point just before the end for it. On a page of 1,700 tokens the first step took 2.1 seconds in place of 12.4, beside a training. Only for a model on this Mac: for any other, nothing of the screen goes out before the user has asked for something, and a test makes sure of that
(`ReadAheadTests`). While a task is running nothing is read ahead, because the model has one page in its head at a time.

**D-139 — Whoever gets no picture gets whole texts.** Everything on the list of the screen is cut off after 80 characters. For a model that also sees the picture that's enough; a small one only has the names, so it could never read a longer message in a chat or the second line of a paragraph. For a model on this Mac texts may have 320 characters now
(`AXCompactOptions.toRead`), labels of buttons still 80.

**D-140 — One step further before anybody is asked.** Random tasks in everyday apps, said the way people talk ("how many pages does it have?", "the clock makes me nervous"), showed what no exam had: when what was meant stood behind another tab, the large models said it wasn't on the screen, asked back, or gave a comforting answer. Three sentences in the
instructions send them there first. The same thirty tasks: 21 right before, 27 after, and most of the rest can't be solved by a person either; a hundred new ones came to 90 %. `research/tune/tasks_random.py` makes up as many as wanted, and `whole.py` lets the whole app do them on a Mac that only exists in memory, with Holo or with the plan (`plan gpt-6.1-terra`).
The same sentences also showed two shortcuts that were too eager. "How do I get to the airport by car?" began a lesson about buttons, and "remember this spot", said to a map, became a note about the user. Questions about the world and pointing at the screen are left to the model now.

**D-141 — "Invite Tom" is the yes to inviting Tom.** As with messages, only the user's own words count, once for each person named, and not after a page has tried to give orders. Buying and deleting still ask.

**D-142 — A menu says what it has.** Holo was taught to know which options a pop-up menu has, and nobody can know that. In the app a wrong name is answered with the right ones. The lessons do the same now: a guess, the list, the right choice. The answer reaches Holo without the warning the large models get with it, which had left no room for the options.

**D-143 — It remembers where things are.** Every task began from zero: behind which tab "Data abroad" is had to be found again each time, by trying one after the other. Now the names of the controls that show up behind a tab or a row of a sidebar are kept for each app or website (`AppPlaces`, `places.json` beside the earlier tasks, same switch, same button to forget, readable only by the user).
The request says so in one line for the tabs that can be seen: `seen in this app before: "Travel" has Data abroad, Zone`. Only names of controls, no texts, nobody's mails or numbers, nothing that looks like a secret, and only for doors that are still there once they're open, so "Send" is none. In apps with twelve tabs the same tasks took a large model 2.7 seconds the first time
and 2.2 the second (39 tasks, equally many right); in apps with three tabs it makes no difference. Holo learns to read the line in its lessons.
An app like System Settings has thirty of them, and nobody needs all thirty in a line. The model for meaning that finds earlier tasks also knows that "the clock makes me nervous" is closest to "Timer": going by the one name behind a tab that fits best, the right one of twelve tabs is first in 62 of 100 random requests and among the first five in 94. So the five that fit best are
named, the likeliest first, and none that has been opened in this task already.

**D-144 — Sent on once.** Instructions alone didn't keep a large model from four habits: "that isn't visible here" without a look behind any tab, "do you mean 16 point?", "done" when it had only opened a tab, and quitting Kaido at "that's enough, unplug it". The loop sees all four without a model (`HasteTests`): what it was about to say, whether anything but looking has been done, whether the last press only opened a part of
the app. Then the answer isn't passed on. It's told what it hasn't looked at yet and goes on. Once in a task, for "isn't visible" a second time with the tabs that are left, and after that it's taken at its word. A question that's needed comes a second later than before. Thirty random tasks in new apps: 26 right, and the rest could be meant both ways. For the model on the Mac this is off: it has learned to look by itself, and
these answers aren't in its lessons.

**D-145 — "Only write it" is never sent.** Whoever says "don't send it yet", "nur schreiben" or "I want to read it before it goes out" has decided already. If a model presses Send all the same, nobody is asked: it isn't sent, and the model is told to finish. Only words that are clearly about sending do that. "Not yet" and "draft" may belong to the message ("tell Tom I'm not yet done"), so with those
the card comes. "Ask Ivan if they're free" is an order to send now, like "tell Ivan". And after a no to a card the model on the Mac can't claim that it's done: its answer is replaced unless it says that something was left undone.

**D-146 — A switch that's right already isn't flipped.** "Turn off Bluetooth", and it was off: a small model presses it all the same, and then it's on. For the model on the Mac the app reads from the user's words what a switch they've named should be (`SmallModel.wantedState`), also in "turn on Bluetooth and Wi-Fi" or "Bluetooth und WLAN aus", and compares that with what's on the screen. When it's right,
nothing is pressed and Holo is told so. Asking "is Bluetooth on?" never presses it. Where the words aren't clear, as in "press Bluetooth", nothing changes.

**D-147 — Mail goes to the right person, once, and with something in it.** A small mail program for `whole.py` (`EXAM=mail`: three mails, somebody else's is open) showed three things. "Reply to David" asked for approval at "Send", with every model and in every version so far: pressing "Reply" had counted as sending and used up the user's order. Opening something to write in is no sending as long as nothing
is written. Holo pressed "Reply" or "Archive" while Elif's mail was open and David's was meant: the app compares the name in the request with the mail that's selected and sends it there first. And it once sent an empty reply: an empty message isn't sent any more, unless it insists, because not every app says what's in the field. The large model: seven of seven in 2.2 seconds each.
In a chat like Messages nothing is called "Send". When Holo looks for that button after it has written something, the app presses Return, and a mail without a recipient isn't sent either.

**D-148 — German messages follow the rules of German, not a small model.** On the last morning the trained Holo wrote "Ich felt schlecht" for "Schreib Leyla, dass ich mich verspäte", and 17 of 36 such messages were wrong.
The normal Holo was worse ("Ich bin verkehrt"), and so was the model that comes with macOS, which writes good German but says "Ich werde dir sagen, dass …". A training round only for messages got to 29 of 36 and lost five tasks in the
other two exams, so it wasn't kept. But no model is needed: the user has said every word. `GermanMessage` moves the verb to second place, splits it ("anrufe" is "rufe … an"), turns "sie" and "ihr" into "du" and "dir", makes a question of
"ob" and an order of "sie soll". All 2,952 ways to say the sentences in `research/tune/messages.py` come out right, and so do 139 sentences that were written to break it. Where "sie" could be somebody else it does nothing, and the model's words stay.
Only for the model on the Mac: large ones can do it. The same test showed that "Sag Leyla, dass …", "gib ihr Bescheid", "richte Tom aus" and "let her know" weren't read as an order to send, for any model, so the app asked again. Now they are,
and "sag mir", "sag mal" and "let me know" still aren't.

**D-149 — The fastest move, not the nearest button.** "Kaido is like a 100-200 Elo chess player. It moves the pieces it can see. It should be a grandmaster: the fastest way for everything, on machine level." The user had said "play Brazilian funk", and Holo had answered
that the search bar wasn't accessible. Three things were wrong. The model on the Mac had never been told that songs can be played without a search bar. Spotify is a browser inside and says nothing about itself until it's asked like one (`AXEnhancedUserInterface`, now for
every app with the Chromium Embedded Framework). And everything taught it to look at the screen first. Now there's a ladder: tell macOS or the app, choose a command of its menus, press a control by its name, click in the picture. `DirectMove` has five kinds: `mac` changes the
Mac itself, `media` plays by name, `search` looks in any app or website, `go_to` finds windows, desktops, settings, folders, files and tabs, `menu` has the commands of the app. They live in a module of their own, `Reach`.
Where macOS has no public way, `Reach` looks up its functions by name (SkyLight for the appearance and the desktops, DisplayServices, CoreBrightness, the Dock's own calls). One that's missing in another version costs that one command and nothing else.
All 700 settings are known because System Settings ships lists of its pages, options and the words people use for them, in every language, for its own search field. Reading them takes 0.05 seconds. Desktops are changed with the user's own shortcuts, read from macOS.
Spotify's quick search plays its best match with ⇧↩, and Spotify tells everybody when a song begins, so it's known that it plays, and what.

**D-150 — What's understood at once needs no model.** "Go to desktop 3", "put Safari on the left and Notes on the right", "google mal nach Pizza", "keep my Mac awake for two hours": `MoveGrammar` reads them in English and German, and every word has to belong to it. 60 sentences that only look
like it ("play the queen of hearts", "turn off the lights", "put the picture on the left") are left to the model, and a test keeps it so. When one thing was told to the Mac and it has said that it's done, nobody is asked for another round only to hear "done".

**D-151 — Nobody hears an excuse before every way has been tried.** An answer that says it can't be done (`Wording.givesUp`) isn't passed on the first time. A large model is told which ways need no screen. A small one doesn't get a second chance to think of one: the app takes the user's words, finds the closest
move and does it. And when a small model wants to press something that isn't there, the app looks for a menu command of just that name first.

**D-152 — What a direct move may do.** A menu command is judged by its real name before it's chosen, as a button would be: "Delete Account…" asks, "New Playlist" doesn't. The Apple menu is left out of the search altogether, because it can shut the Mac down and lists what was opened lately. A program is never started by its
name, only shown in Finder; documents are opened. A Shortcut runs without asking only when the user has named it. Emptying the Trash asks. Nothing that looks like a password, key or card number is searched for or copied. When an unknown app doesn't open a search field, nothing is typed, because it would end up in a message.
Which apps are open on other desktops goes along with the first request to a large model. What the windows are called doesn't, until it looks for one.

**D-153 — One 3D picture after the other.** On a busy Mac, 12 of 30 test runs had objects in the wrong colour, dark green instead of red. SceneKit shares shaders and light between all objects and hands them on before the first one has finished them, and what's changed in a scene is kept by the thread that did it.
Now every change is handed over at once, and a picture is done before the next one begins: a few milliseconds each, and no wrong colour in 78 runs.

**D-154 — Kaido is in front of everything, until somebody says "hide".** "If I switch tabs or open something new, it hides Kaido behind it. Kaido should always be in the front no matter what. Unless you say, hey Kaido, hide." A window level isn't enough: a full-screen app, its menu bar and what slides in from an
edge have ways of their own to get in front. So the bar sits in a layer of its own above every desktop (`TopLayer`), where macOS keeps its lock screen (300) and password dialogs (200) too. Ours is at 90, below both. Checked with the real app over a full-screen app (`--look front`): nothing is above it, and it takes clicks
and the keyboard there like before. It's the same private way that `Reach` uses. Where it's missing, the old window level has to do.
Three things had made it disappear without anybody asking. After the lock screen or a sleeping display it stayed away; now it's back as it was, with the microphone on only if it had been on, and without taking the keyboard. "Hide Others" in another app took it along; now only its other windows go. And the shortcut, pressed during a task while it was
out of sight, stopped the task and showed nothing; now the first press always shows it, the second one stops.
"Hide", "go away", "versteck dich" are understood without a model and aren't "quit" any more. The task goes on. Whoever has said "hide" can say "Hey Kaido, show again", also when "Hey Kaido" is off in Settings: for that long it listens for its name, with the orange dot of macOS. Put away by the shortcut it doesn't.
Settings and the chats stay ordinary windows. In front of everything they'd be in the way of the agent's clicks and of the user's own work.

**D-155 — A quick command is only quick when it's right.** 9,420 requests from the lessons, each with the right first step, were run through the grammar without a model. 909 were caught, and some of them wrongly: "google winter tyres and open the first one" searched for all of it, "Spiel Little Engine" lost a word, "spiel weiter" looked for a song
of that name, "look for Austen in my books" opened Books although the app in front had a shelf called so. Now a second wish is never part of the first, small words are only left out as whole phrases, and `ScreenSense` looks at what's in front, if it has been read: a slider called Brightness, a radio button called Dark, a page of YouTube. Then
the model decides. And "play cats on YouTube" isn't done when a list of cats is on the screen: the model goes on and starts one.

**D-156 — What has proven itself in the prompt isn't reworded in passing.** To make room for the direct moves, two older rules had been said more shortly: that what isn't on this screen is one step away in the same app, and that "do you mean …?" is no question. Of the same 30 random tasks (seeds 5 and 6) the published version solved 26, the shortened one 22, 25 and 24.
With the old wording back next to the new rules it's 27, and the half of exam 4 that was run again stays at 15 of 15. The limit in the test went from 7,800 to 8,150 letters for that. Two mistakes of the exam itself came out on the way: ⌘Z didn't count as the button "Undo", and a direct move in a random task ended in an error of the server.
"Pause the music, I'm on the phone" is one wish and its reason (`Wording.isOnlyAReason`): the second half no longer becomes a task.

**D-157 — A coding task is led, not typed.** "It will know what to do when you tell it to do a coding task: start up Codex and Claude sessions via agent-bridge, connect them, iterate everything, like factory.ai." So `coding_project` never opens an editor. The `Foreman` in the new module `Crew` has it planned, gives the pieces to Codex and Claude at the same time, each in a Git copy of its own,
brings them together, runs the checks itself, lets the one who built less of it judge the result with a picture, sends back what's wrong, at most four times, and then tells the user what it is and what's still open. It believes nobody: "all tests pass" counts when they pass here. Everything is written down after each step, so a restart goes on where it was, and a worker who went on
while the app was closed is picked up instead of started twice. "Build me a website …" and "how far are they?" are understood without a model (`CodingWish`).
agent-bridge does the talking when it's there, because the user can watch every worker live in it. Without it the command line tools are run directly (`DirectCrew`).

**D-158 — Every service, not every account.** The user wanted "all of the different accounts to get the maximum usage". Both services they're signed in to are used, whoever has more allowance left gets more, and when one is used up in the middle of a piece the other goes on where it was cut off. When both are, it waits and goes on by itself. What isn't built is switching between several accounts
at the same service to get around its limits: both forbid it, and the account that's lost in the end is the user's. The app never signs in anywhere and never sees a password.

**D-159 — Routine questions are decided by the tools' own checks, the rest by the user.** Codex works in its sandbox with its own automatic review, Claude Code in its `auto` permission mode. Nothing is switched off, and the modes that skip every check aren't used. What's still asked goes to the user, in the bar and on the phone at once, and the first answer counts (`Owner`). No answer is a no: the worker
is told to find another way. A short list is never allowed and never asked about: `sudo`, deleting whole folders outside of the project, publishing packages, pushing over somebody's history. Checks run in a sandbox of macOS that can write only into the project and the caches of the tools (`Workshop`).

**D-160 — A project that's there already is left alone.** New projects are made where the user finds them. In one of theirs the work is done on a branch of its own in a copy, and only "take it over" brings it into their folder, never on top of changes they haven't committed. Nothing is ever pushed or published.

**D-161 — The phone is a Telegram bot that belongs to the user.** "Send me a screenshot, by either creating its own account or by sending it to myself on WhatsApp." WhatsApp has no official way for a private person's program to get an answer back, and its Mac app can't be used while the Mac is locked. A bot is an account of its own, has real buttons for yes and no, costs nothing and works while
nobody is at the Mac. The user makes it, because nobody but them creates accounts in their name; Settings leads through the three steps. The chat is connected with a code that's used once, and nobody else's messages are read. The key is in the Keychain and in no log. Orders for projects always work from there, everything else on the Mac only when that's switched on and the Mac is unlocked.

**D-162 — What add-ons leave behind is never part of a project.** In the first real project two finished pieces were thrown away. An add-on of Claude Code writes files of its own into every folder it works in, they had been committed with the first piece, and Git refused to merge over them. Such folders are left out of every commit now, whatever has changed in the project's folder is kept before something
is brought in, and an error of Git is told apart from two workers changing the same lines. The same run showed that made-up opening hours were called a mistake in one review and the note "these are examples" in the next. Now the planner says what's made up, the reviewer knows it and what was sent back before, and the user reads it in the report.

**D-163 — Three more moves that need no screen.** What others show their assistants with are errands: rename a folder of photos, bring the figures of a PDF into a table, organise a week. On the screen each of them is a hundred clicks. `read` gets all the words of a document or page at once, `files` works on any number of files, `calendar` has appointments, reminders and timers. Exam 5 has 22 such requests on an
imagined Mac: 18 right at the first try with the ChatGPT plan, 22 after two descriptions were made clearer, three seconds each. "Rename all the photos to Paris 1, Paris 2, the oldest first" takes 1.3 seconds, naming three scans after what's in them 3.1.

**D-164 — Reading asks the app, not the picture.** A web page says all of its text in one question, from the first letter to the last (`AXTextMarker`): 400 paragraphs in 9 milliseconds. Apps that are built like Chrome need to be asked twice, because they only start to answer after the first time. PDFs are read by PDFKit, scans page by page by Vision, and what nobody has a reader for (slides, spreadsheets, Pages) by the
importers of Spotlight. A long text comes back in parts, or only the places that fit the question. Files with keys, passwords, mails and chats are never read, and what comes back is marked as data with an end that nobody who wrote it can know.

**D-165 — Files by pattern, and always a way back.** One call says what should happen to all of them: `*.{jpg,png}` to "Paris {n}" by date, `*` to "{kind}". So 300 photos cost as many words as three. Nothing is ever overwritten (there's "Photo 2" instead), what's thrown away is in the Trash, two files can swap their names, and `undo` takes back what was done last, also after a restart. It works in the user's home and on
their disks, never in Library, in hidden folders or in the system, and links that lead out of there are followed before that's decided. What's unpacked keeps the mark of where it came from, so macOS still checks a program from the internet. Throwing away and removing an appointment asks, unless the user has said "delete", "wirf … weg" or "cancel" themselves (`Wording.ordersRemoval`).

**D-166 — Timers belong to the app, reminders to the phone.** macOS has no way to start a timer in its clock app, so Kaido has its own: it's in the bar with the time that's left, survives a restart, keeps the Mac awake for up to three hours, comes back when it rings even if it was sent away, and rings when sounds are off, because somebody waits for it. Reminders and events go to the user's own lists, which are on
their iPhone too. "Set a timer for 10 minutes" and "erinnere mich morgen um 9 daran, Mama anzurufen" are read without a model (`PlanGrammar`, `Moments`). "At 5" at noon is this afternoon, "tomorrow at 5" isn't in the night, and the answer always says the whole time, so a misunderstanding is seen at once. macOS asks the user once for the calendar and once for the reminders.

**D-167 — A song is played when its line is selected, not when a moment has passed.** Tried for real for the first time, "play Brazilian funk" played "Last Christmas". Spotify's quick search needs about 0.7 seconds, and as long as it has no results the same key goes on with the last song. Now Kaido reads the search itself: it waits until the field says what was typed and there are lines under it, chooses one (a mix by Spotify
that was made for just that, else the best name, never a person or a profile, which can't be played), moves there, checks that this line is the selected one, and only then presses ⇧↩. It says what plays: "Playing “Brazilian Funk Club Mix”, first Mimosa 2000." 2.2 seconds with Spotify minimized, 1.1 when it's in front. The other things that had never been tried for real worked at once: changing the desktop
(0.33 seconds there, 0.30 back), windows (0.01), and menu commands (0.08).

**D-168 — What's for testing isn't in the app people have.** `--look`, `--hear`, `--talk` and the like act with the permissions the user has given to Kaido: reading any window, listening, clicking. Any other program could have started the installed app with them and got what macOS wouldn't have given it. They're only compiled into debug builds now.

**D-169 — "Open it."** Somebody who has ordered a website doesn't know what `npm run dev` is. The news says "Say “open it” to see it", and for five minutes after a project is finished these two words mean just that; later it has to be "open the project". What needs a server is started behind the same fence as the checks, once, and ends with the app.

**D-170 — The picture is the whole page.** The first change to a finished page added a section at its end, and the picture showed only the top. Now the page is unrolled to its full height, with what's as high as the window kept at that height, and taken once more at the width of a phone for whoever reviews it.

**D-171 — A scan is read at once, and carefully from the second minute on.** Vision's careful recognizer took 60 seconds the first time a new version of the app used it, because macOS prepares its model for the chip, and 0.2 seconds afterwards; asking for the processor instead changed nothing. So the app prepares it in the background when it starts, and until then the quick one reads.

**D-172 — What a project may touch while nobody looks.** Installing a package runs whatever its author has put into it. The checks were already behind a fence for writing; now they can't read the user's documents, pictures, downloads, mails and calendars either, nor Kaido's own data, unless the project itself lies there. A folder of the user's without a Git history only gets one when it's small enough to be code: beginning
one copies everything in it. And once a page has tried to give orders, building something and working on files need the user's yes, because it may be the page that wants it. As long as a project is being built the Mac doesn't fall asleep by itself; while it only waits for allowance, it may.

**D-173 — The usual sentences need no model at all.** The user's Mac runs Holo, and Holo was trained before there were files, documents, a calendar and projects. So two things were done. What people say every day is read by rules (`PlanGrammar`, `FileGrammar`, `CodingWish`): "what's on tomorrow", "put lunch with Tom on Friday at 1 in my calendar", "cancel the dentist on Friday", "rename the photos in my downloads to Paris", "wake me at 7", "fix the login in my flower shop". And for everything else Holo gets lines as short as the ones it knows
(`timer 12 "Pasta"`, `event "Lunch with Tom" Friday at 1`, `files sort "Downloads"`, `read "deposit" lease`, `build in "flower shop"`). When something is stands there the way it was said, and `Moments` works out the date: a small model can't be trusted with a calendar. What's to be built isn't repeated by the model at all; the app takes the user's own words. 220 ordinary sentences went through the rules to find the ones that are taken wrongly. Six were,
among them "schedule the post for tomorrow" as an appointment, and all six are tests now.

**D-174 — "2 entries" is no answer.** A question about the calendar that no model has seen is answered by the app itself: "Tomorrow: Dentist at 09:00 and Lunch with Tom at 13:00." (`Agenda`) With Holo that's also the end of the task, because a second round would only be there to find words. A large model still gets every entry and thinks about it: "am I free on Friday afternoon" isn't answered by a list.

**D-175 — "Undo that" takes back what was done without the screen.** ⌘Z would undo something in the app in front, which has nothing to do with the 40 files that were just renamed. So Kaido remembers its last such step and what takes it back (`Takeback`): the journal of the files, the opposite of a switch, the appointment that was just made. As soon as a key was pressed or a button clicked for the user, or they've gone on typing for a minute themselves, "undo" means the app in front again.

**D-176 — A small model gets the right page, not the first.** Holo sees 2,600 letters of a text. That was the beginning, so a question about § 61 of a lease was a guess. Now the app picks the places that have to do with the question (`Excerpt`), with other endings and with the parts of German words ("Kündigungsfrist" finds "die Frist für eine Kündigung"). For a summary it's the beginning and the end.

**D-177 — An alarm is a timer that ends at a time, and says what it can't do.** "Wake me at 7" rings at seven, in the morning and not in the evening. A Mac that's asleep rings when it wakes up, so whenever it's more than three hours away the answer says that.

**D-178 — News wait for the user, and a locked Mac answers nothing.** The first project that was ordered in the real app was finished behind the lock screen, and nobody ever heard of it: the bar is closed there on purpose, and what it says stays for seconds. Now news are kept until the Mac is unlocked, or until a bar that was sent away is called, and "open it" counts from then on. The same look at locked Macs showed something worse. A question for a yes or no opened its card, the lock closed it at once, that counted
as "no", and the question on the phone was gone before anybody could read it. A card that's closed by the lock is no answer now, it opens again when the user is back, and the phone's yes counts in between (`Owner`). `Kaido.app --args --bar --say "…"` with a home of its own (`TryOut`, test builds only) lets the whole app be told something and photographs its own windows; that's how this was found.

**D-179 — One hiccup never ends a project.** A test failed once in fifty runs, only when the Mac was busy. Behind it was a real one: two pieces that begin at the same moment both ask Git for a copy of the project, Git locks its files for a moment and turns the second one away, and that ended the whole project. Now whatever touches the project's own history goes one after the other (`Turnstile`), a lock that somebody else holds, such as the user's editor, is waited for, and an error of Git counts as one failed try of one piece. The other one found this way: a program that was stopped at its time limit could be taken for one
that had ended by itself (`Shell`).

**D-180 — In the chat on the phone, "thanks" isn't an order.** Everything written there without a task is about the project, so "thanks, looks great" would have had a finished page rebuilt. `SmallTalk` knows thanks, greetings, and a typed yes or no. "Show me" sends the pictures there instead of opening a page on the Mac at home.

**D-181 — An order isn't over at the first pause.** Whoever describes a website out loud stops to think, and the recognizer takes that for the end. The project began with "Build me a website for my bakery with", and the rest was a riddle for the model. Now what's said within twelve seconds and sounds like more of it ("and a contact form", "it should be blue", anything after a sentence that ends with "with") belongs to the order (`OrderTail`), and as long as nobody builds yet it's planned again with all of it. The same goes for the next message from the phone.

**D-182 — The AI on the Mac learns more without anybody noticing.** A new version of the app can know of a newer add-on. Its name is a new one, so the installed model would have counted as incomplete, and whoever works with it would have had no AI at all after the update. Now the old add-on stays in use until the new one (24 MB) is here. It's fetched a few seconds after the start, or whenever there's internet, and the next task begins with it.

**D-183 — Spoken sentences are tested word by word.** Every rule had its tests, and the engine had its own, but a voice doesn't hand over sentences: it grows them. Whoever thinks ahead during the pause, or at the first comma, would have taken "build me a website for my bakery" to the model, and "set a timer for 12 minutes, for the pasta" would have been two timers. Now what needs no model waits for the end of the sentence, and `SpokenTests` says twenty-two of them word by word through the real grammar, the real speculator and the real engine. None may reach the model, and each has to be done once.

**D-184 — What Holo has learned comes in two parts.** One add-on can't hold both. The state that had learned the direct moves solved 23 of 29 tasks in exam 4 (3 before) and 16 of 22 errands (4 before), but only 9 of 24 ordinary tasks inside an app (17 before): it looked for a command where a button was in front of it. Mixtures of the two forgot one half or the other. Now both are loaded, 24 MB each, and every request goes to one of them (`SmallModel.Skill`). The part for direct moves is asked first, because its first word says whose business it is: `play`, `go`, `files` are its own, and after anything else the other part is asked before anybody notices, which takes 0.3 seconds. Once something was pressed or filled in, the part for the screen goes on, and it never hears of moves that failed. The server keeps apart what both have read, and both read ahead while the user is still speaking. For whoever updates, the second part is fetched in the background, and until then everything works as before.

**D-185 — When nothing worked, nobody hears that it did.** A small model likes to finish with a friendly sentence: "13 words", after it couldn't read the letter, or "it's dark now", after the switch wasn't found. When everything it tried has failed, the sentence only counts if what it says can be seen on the screen. Otherwise the user hears that it didn't work, in their own language.

**D-186 — "Quit Kaido" ends it within half a second, whatever hangs.** The user said it, and a frozen bar stayed on the screen until they forced it to quit. Two things were wrong. The app answered macOS with "I'll quit later" and tidied up in a task on the main thread. macOS waits for that in a run loop of its own, and when quitting was asked for from within a task, which is the case for everything spoken, that loop never lets another task begin. It waited for itself, forever, and so did the update inside the app and "Restart Kaido". Now it's never "later" (`WayOut`): what's visible goes at once, whatever else there is to do gets 0.4 seconds and needs nothing from the main thread, and a thread of its own ends the app after one second in any case. The other thing: the recognizer rarely writes "quit Kaido". It's "quick Kato", "quit KDO" or "quick Ido", because the one word ends with the sound the other begins with. Those went to the model, which looked for an app with that name. `QuitWish` knows them all, in the core, so that the microphone doesn't wait for more either: 0.3 seconds after the last word instead of up to 1.5. Another app that's really called "Keto" is closed as before. Measured with six voices (`quittingIsHeard`) and in the real app: gone 0.04 seconds after it's told.

**D-187 — The keys are held by a helper that never changes.** macOS shows an item of the login keychain only to the very program that has made it. For apps without a paid developer account that's the exact build, so every update of Kaido was a stranger and macOS asked for the Mac's password, also when nobody was there to type it. The user, on their way with only a phone, asked to send the password through Telegram and have Kaido type it. No: it would stay in the chat, whoever gets in there has the Mac, and macOS lets no app type into that window. The cause goes instead. `Support/Keeper` is a small XPC service that holds the items and is copied into every version byte for byte, so to macOS it's always the same program. It answers only to the app it belongs to: macOS checks each message for the app's certificate and name. Tested with two versions of the app (the next one reads what the first has saved, without a window) and with two strangers who had copied the helper, one of them calling itself Kaido (both refused). An item of an earlier version is taken over once, and that's the last time macOS asks. **Never build the helper anew**, or it's a stranger itself. `scripts/keeper.sh` makes one of their own for people who sign with another certificate.

**D-188 — "Click send" is the Return key.** It used to look for a button called Send. Many chats have none with a name, so the model was asked, which took seconds. Now, when the cursor is in something that's written, Return is pressed at once (in mail apps their own shortcut, in text editors the button is looked for as before). While dictating it ends the text without a "stop dictating", 0.25 seconds after the last word, and never gets into the text (`SendWish`). "Then you just click send" and "fill in your name and press enter" stay text.

**D-189 — The phone is one more microphone.** With 1.8.0 the bot only took orders for software unless a switch was on, and everything else went to the last project, which answered with questions. The user: "it's just another input source, nothing else". Now what's written there takes the same way as what's typed into the bar, a card on the Mac becomes a question with two buttons, a display that has only gone dark is switched on, and whoever has asked gets the answer with a picture of the screen when there's something to see, Kaido's drawings included. The switch is the other way round: "Only coding projects from my phone". Behind a locked screen timers, the calendar, music and projects work, and for the rest it says why not. Voice messages are understood on this Mac: Telegram's Opus sound is unpacked here (`Recording`) and read by the same recognizer, 24 seconds in 0.3, and what was understood is sent back. Whoever describes what they have in mind ("I have an idea for an app. People can …") doesn't have to say "build me": it's an order with all of their words (`CodingWish.isDescription`), and "paste that into Claude" or "start a new Claude Code session" says who works on it.

**D-190 — Simple shapes need no model.** "Draw a circle on the screen", the user's own example, went to Holo, which can't draw: it looked for a button and pressed five of them. `Sketch` knows eleven shapes with color, size and place, several at once stand side by side, and a circle takes no longer than saying it. Whoever asks Holo for a real picture hears that it can't, and what can. It isn't handed to the ChatGPT plan without a word: whoever has chosen the AI on this Mac was promised that everything stays there. All of D-189 and this was tried with the whole app on the real Mac, with a phone on paper (`--phone` in a test build prints what would be sent): that's how the shapes, the picture taken before the circle was finished, and the silence while somebody else uses the mouse were found.

**D-191 — Being quieter is no reason to be left out (overturns part of D-072).** The user said "can you please click on that one" and the app heard "that one". The voice test (`scripts/hear_test.sh`) shows
why: everything 11 dB below the loudest third of a second was silenced, and for a minute after a loud sentence nothing quieter was even noticed. People begin softly, stress the end, and lean back. 35 of 37 lost words were this filter's.
Now loudness only says where to look closer. Something quieter goes when the voice is another one as well, or when it's 16 dB quieter for longer than a word, which no word of a real speaker was within a sentence. The voice to compare with is learned
while the app listens (`NearestVoice`: numbers in memory, nothing stored, no training by the user), with the file for voices if it's there (D-076). How sure it has to be comes from recordings: the limit lies where 1 of 100 seconds of the same voice would be
mistaken, lower as long as little is known. Once somebody else is told apart, their loudness is remembered, so a television doesn't get in through the gaps. When nobody can tell, the words stay. In a dictation nothing is left out at all.
What it costs: if somebody else starts to talk right behind the user, the sentence ends 0.35 s later than before, and as long as the app knows nothing about the user's voice, somebody close by may get in.

**D-192 — A sentence begins where the voice begins.** Only 0.24 s from before the first loud moment were kept, whatever was in them. Now the last two seconds wait, and the sentence goes back to the quiet before the voice, at least 0.6 s. What hasn't turned out to be
a voice is no longer thrown away after a second: the last two seconds roll on. In return it takes more to count as a voice: people reach 1.00 in the detector however softly they speak, and a key that came to 0.48 had become "There's all that".
The microphone opens with the shortcut, before the window and before the recognizer is loaded, and what's heard meanwhile waits. With "Hey Kaido" on it's open already; then the sound counts from the moment of the key press, and nothing from before it.

**D-193 — A dictation hears only the user as well (overturns the last sentence of D-191).** "In a dictation nothing is left out" was meant to save words. In a room with other people the box filled with theirs and jumped back and forth. Now the taught voice decides first, before loudness has a say: a loud "oh no" from beside the microphone had made the user the quiet one. Whoever begins to speak while others are around is shown a moment later, once it's clear who it is. At the end everything counts that nobody could tell apart. Without a taught voice it stays the way it was in D-191.

**D-194 — "Kaido, mute", "Kaido, stop", "go on".** Mute closes the microphone and nothing else. Stop, said right beside the name, ends what's being done at once and without a word, also in the middle of other people's talk; with nothing under way it's silence, not an excuse. What was stopped is remembered with everything that was done by then, for a week and over a restart, and "go on" picks it up there.

**D-195 — The dictation box comes first, the place meanwhile.** "Go to the prompt box and start dictating" opened the app first and the box afterwards, so the first sentence was lost. Now the box is there at the pause behind the order, the cursor is brought to the place in the background, and the text waits for it. The order itself is never part of the text, however the recognizer cuts it. If the place can't be reached, the whole text is on the clipboard.

**D-196 — Steps instead of "Thinking".** The bar shows the last three things that were done with a tick, and below them what's going on. Before the first step it says what was understood ("Opening Safari"), so a mistake shows before it's made. While the user may still go on speaking nothing is announced, because nothing is done.

**D-197 — Looking at windows nobody sees.** `look_at` takes a picture of one window through ScreenCaptureKit: on another desktop, behind others, minimized, or a whole other display. No desktop changes and nothing comes to the front (0.08 to 0.11 s). The model hears only the names of apps by itself; titles and pictures only when it looks. The picture carries a caption instead of being "the screen", so no position in it is ever clicked. Controls in such a window can be pressed through accessibility, but only what the rules let through without a question: whoever approves something has to see it. Password managers, macOS' own password windows, private windows of browsers and Kaido itself are left out. An empty picture of a minimized window is said to be one.

**D-198 — It does it instead of asking whether it should.** "Should I open the settings?" and "which service do you mean?" are sent back to the model once, as long as it hasn't looked anywhere, and so is a report ("looked it up") where a question was asked. Real questions get through the second time, and so does everything that can't be taken back. For limits and usage it's told the addresses, because nobody guesses those.

**D-199 — One instruction stays one, however often they pause (overturns parts of D-057 and D-065).** Three things together. Nothing but opening an app is done before the sentence is over; until now the first clause already went to work. The melody has a say (Smart Turn v3.2 by Daily, BSD 2-Clause, 16 MB, 5 ms): clearly in the middle of a thought, a full stop means nothing. It only ever makes the wait longer. And whoever goes on within six seconds hasn't begun something new: the model gets the whole instruction again in one piece, with what's done already, also when "Open Mail." was over at once and "and find the last one from Anna" came behind it. Quick commands, thanks and "Kaido, … instead" stay what they are.

**D-200 — "That one" is where the user's own mouse is.** Taken at the moment they say it, because by the end of the sentence the mouse has moved on. "Click on that one" presses the control under it without a model. For everything else the model hears what's there and which text is selected, and is told not to ask which one.

**D-201 — Quick commands are over after 0.3 s, and thinking begins after 0.2 s.** "Open Safari", "next song", "louder" are complete the moment they're said, unless the melody says otherwise. This isn't cutting anybody off: what comes behind them is merged (D-199). What more may belong to waits as before: "close all apps" may go on with "except Safari", a timer may get a name.

**D-202 — Names no recognizer knows.** "How much usage is left in my plan?" was heard as "clan", and the app opened a website with games; "Claude-Plan" became "Klotplan". `Mishearing` puts a handful of such names right, and only when the words around them leave no doubt. "How many people are in my clan?" stays.

**D-203 — Without internet it says so at once and goes on by itself.** A connection that died while the Mac changed networks said nothing for a minute, and so did the app. Now macOS' own word counts, a silent server is given up after 15 seconds instead of 60, and when the internet is back every task goes on without anybody pressing anything.

**D-204 — Three false alarms of the safety rules.** "Your booking TP561 is confirmed" counted as a bank account: now the check digits have to fit. A click into the field beside "Send" used up the user's order to send, and then they were asked after all. And a second "Send" right after the first is a slip of the model, so it's refused without asking anybody.

**D-205 — No sign-in with a Claude plan.** The user asked for it. Anthropic doesn't allow other apps to offer the claude.ai sign-in or to use a plan's allowance (code.claude.com/docs/en/legal-and-compliance), so it isn't built. Coding projects use Claude Code with the user's own plan as before.

**D-206 — It shows with the word, not after the sentence.** "When I say dictate it should immediately show that I'm dictating … open Spotify immediately, and then do the task within it." The first partial reading that says "dictate" opens the box; when it turns out to be "dictate a message to Anna", the box goes again and the sentence is heard like any other. An app that's named comes up while the rest is still being said, also in "play … on Spotify" and "write to Anna on WhatsApp", and so does the usual player for "play …" and a website everybody knows by its name (`EarlyApp`, `Sites`). It waits only where a longer name may be coming ("Google" … "Docs"), for names that are ordinary words ("Notes from yesterday"), and never with "don't", "if", "close" or in a question. Nothing else happens early (D-199 stays). What follows a website happens there: "open YouTube and play lo-fi" isn't about Spotify. Nobody has to let go of the mouse for that. Benson (MIT) does the same with a question to a model for every name; here it's rules, so nothing is copied and nothing is asked.

**D-207 — "Kaido, mute" turns the microphone red with the word.** It only counts once nothing follows, because "mute" may go on with "the music". Then the red goes again.

**D-208 — No dead ends.** "Please do this step yourself, then press Continue" stood there because the model had called `open_app("Kaido")` and meant a chat of that name. Now the task only holds still where nobody but the user can go on: a password, a card, a code, "I'm not a robot", and the sentence says which. For everything else the model hears why and what to do instead. ⌘V, and "Paste" in a menu or on a button, is judged by what it would insert, as if it were typed. What a password manager has put on the clipboard stays the user's, and everything else is only pasted when they've asked for it or when the task has copied it itself: a page could ask for it as well.

**D-209 — What a plan can pay for.** Asked for again, for Gemini and Claude, "but only if you can really use the usage". Neither allows it: Anthropic doesn't let other apps offer its sign-in or use a plan (code.claude.com/docs/en/legal-and-compliance), and Google calls using the Gemini CLI's sign-in in other software a violation (geminicli.com/docs/resources/tos-privacy) and blocks accounts for it. But Claude Max, Ultra and Team include API credit every month since October 2026 (support.claude.com, article 17154008), and that works with the key the app has already. Settings say so and open the page. Google's quick models are free up to a limit with a key from the same account, and then Google may learn from what's sent, which it says there, too.

**D-210 — "Goodbye, Kaido" ends it.** In a dictation it was written down as "Goodbye, Kyoto". Now the text is put in place and the app goes out of sight. "Dictate into this prompt box" means the field in front of them, and is no part of the text.

**D-211 — "Stop" counts wherever it's said.** Since 1.9.0 it only counted as a whole sentence, so "Kaido, stop everything and write" or "stop it. Can you …" went on working: worse than any mistake. Now it comes before everything else (`StopWish`), in the middle of other words, with the name misheard ("you kinda stop …"), and with other people talking. Read twice within a fifth of a second is enough, nobody waits for the end of the sentence. "Stop the music", "don't stop" and "where's the bus stop" are something else. What's said behind it is done instead. Whoever shouts sounds like somebody else, so what was left out as another voice is read once more, for this one word.

**D-212 — Whose voice it is depends on the room (overturns the fixed limits of D-193).** Four things were wrong. While the Mac played something, the limit was so low that every second stranger passed. A piece of sound that had only become a little longer counted as new and as the user's until somebody had looked at it, so a stranger's words came back with every reading, although they had been told apart long before. Whoever spoke from across the room was too quiet to be looked at. And the last piece of a sentence was read before its verdict was there. Now a piece is compared with how the user sounds here and now, in quiet and over music separately, and with the others who have been told apart already (`RoomVoices`: numbers in memory, never stored). What was somebody else's stays theirs while they go on. Over music, loudness has a say again once the voice is known. A task holds still for the user, and no longer for whoever is talking in the room.

**D-213 — Over a loud song the user's own voice is enough.** Until now only sentences with "Kaido" in them counted while something was playing loudly. Without a taught voice it stays that way, and on the phone as well, whoever speaks. When it's only likely them, which over a very loud song one in seven of their sentences is, it counts if it sounds like an order. When a song is so loud that nothing can be understood and somebody seems to be speaking, it's turned down for a moment to listen. Each time it was only the song, it takes more to try again.

**D-214 — A name is searched for, not asked about.** Recognizers write down names by ear, and "what do you mean by garden?" helps nobody. The model is told which words are a name, and that all of it counts. The first question back is refused, the second as well, and the third time the app searches by itself, with the user's own words, and shows what's there. "No, …" right after a task puts that one right instead of beginning something new.

**D-215 — Read once more, by itself.** In the middle of an English sentence a Portuguese title is written down as if it were English. The recognizer knows where it wasn't sure (50 of 52), and the same piece of sound read by itself comes out differently. With both, Claude Haiku 5.5 knows 38 of 46 names, with the sentence alone 17 of 51. For orders the model gets both. In a dictation it's off until somebody switches it on in Settings, Voice, because those sentences go to the model, and a dictation stays on this Mac otherwise. What was found once goes into the vocabulary and is known from then on without asking.

**D-216 — It says so when the internet is slow.** After four seconds without an answer it asks Apple's own test page how the connection is, and says whether it's the internet or the model.

**D-217 — Every browser is one.** Three lists of browsers knew twelve of them. Whoever uses another had words searched for on the page instead of the web. Now the app that opens links on this Mac counts as well, and all that say so themselves. The Tor Browser is private without its window saying so.
