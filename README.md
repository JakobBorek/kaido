# Kaido

Say what you want, and your Mac does it. Kaido listens, looks at your screen and works in your real apps while you
watch. It takes the fastest way there is: it tells macOS or an app directly, finds windows on other desktops, menu commands, settings and
files by name, and only clicks when nothing quicker exists. It types, writes in your style and draws on the screen. Use the mouse yourself and
it waits, then goes on. Press Esc twice and it stops. It stays in front of every window until you say "hide", and "Hey Kaido, show again" or the
shortcut brings it back.

- **Errands without clicking.** "Rename all the photos to Paris 1, Paris 2, the oldest first." "What's the notice period in my contract?" "Remind me
  tomorrow at 9 to call the bank." It reads whole documents at once, works on any number of files in one step, "undo that" puts them back, and it keeps
  your calendar, reminders and timers.
- **It's there with the word.** Say "open Spotify and play something calm", and Spotify opens while you're still talking. The dictation box opens
  with the word "dictate", and "Kaido, mute" turns the microphone red right away.
- **It listens to you, all of it.** Teach it your voice, and it can tell you from others in the room, in dictation too. Pause to think as often as you like:
  one instruction stays one. "Click on that one" is where your mouse is. "Stop" and "go on" mean just that, also over a loud song.
- **It looks names up.** Creators, songs and words of other languages are written down by ear and then searched for. No "What do you mean by that?"
- **Sees every window.** What's on another desktop, behind other windows or minimized is looked up in a tenth of a second, and nothing on your screen
  moves. "How much usage do I have left in my plan?" gets an answer, not a question.
- **Software, built while you do something else.** "Build me a website for my bakery." Kaido makes a plan and gives the pieces to Codex and Claude Code, on
  the plans you're signed in with, at the same time and each in a copy of its own. It runs the checks itself, lets one judge the other's work,
  sends back what's wrong, and shows you the finished thing. A project of yours is only changed on a branch until you say "take it over".
- **On your phone, too.** Connect a Telegram bot of your own and it's one more microphone: write or send a voice message, and Kaido does it
  on your Mac as if you were sitting there, with a picture of how it looks. When only you can decide, you get two buttons.

[**Download for Mac**](https://github.com/JakobBorek/kaido/releases/latest/download/Kaido.dmg) ·
[Website and film](https://kaido-assistant.vercel.app)

Needs Apple silicon, macOS 26 or later, and something to think with: a ChatGPT plan, your own key from Claude (Claude Max, Ultra and Team include
credit for it every month), OpenAI, Google, OpenRouter, xAI, Mistral or Groq, a model server on your Mac, or a small AI, trained for Kaido, that runs on your Mac, free and without internet. You set a budget
for the week and a limit for the day, and Kaido stops there.

Kaido isn't registered with Apple. The first time, macOS stops it: open System Settings, Privacy & Security, scroll down
and press **Open Anyway**.

## Make it your own

```bash
git clone https://github.com/JakobBorek/kaido.git && cd kaido
scripts/remix.sh "My Assistant"
```

That's a new app with your name, its own data and its own permissions, next to the original. It needs Apple's Command Line
Tools (`xcode-select --install`), not Xcode. The first build takes some minutes.

Good places to start:

| What | Where |
|---|---|
| What the model is told | `Sources/Providers/ClaudeProvider/Conversation/Prompts.swift` |
| The tools it has | `Sources/WingsuitCore/ToolCatalog.swift`, `Sources/AgentTools` |
| What it does without looking at the screen | `Sources/Reach`, and the sentences for it: `Sources/InstantLayer/MoveGrammar.swift` |
| Who builds software, and how they're led | `Sources/Crew` |
| Providers and prices | `Sources/WingsuitCore/ModelServices.swift`, `Sources/Providers/ClaudeProvider/Chat` |
| The AI on your Mac | `config/models.lock`, `Sources/Providers/LocalProvider`, how it was trained: `research/tune` |
| The bar, the icon, the cards | `Sources/ShellUI` |
| Settings | `Sources/SetupUI/Settings/Panes` |
| Colours, sizes, times | `Sources/WingsuitCore/DesignTokens.swift` |
| The website and the film | `site`, `film` |

Turn on **Settings, About, Developer mode** to watch every step live: tool calls, times and tokens. In the code the project
is called Wingsuit.

## Build and test

```bash
scripts/build_app.sh   # build the app
scripts/install.sh     # put it into Applications
scripts/test.sh        # run the tests
scripts/check.sh       # format, module boundaries, secrets, build and all tests
scripts/talk.sh "Set the level to 60"   # the real model on a practice window, costs a few cents
```

`scripts/setup_codesign.sh` makes a signing identity once, so macOS keeps the permissions between builds.

## How it's built

- [Design](docs/DESIGN.md): how it looks, moves and sounds
- [Contracts](docs/CONTRACTS.md): the modules and the protocols between them
- [Decisions](docs/DECISIONS.md): what was decided, and why
- [Latency](docs/LATENCY.md): what was measured

## What leaves your Mac

While a task runs, screenshots, text on the screen, the names of the apps you have open on other desktops and your request go to the provider you
chose. What a window or a file is called, and the picture of a window that isn't in front, only goes along when the model looks for it, and what's in
a document or your calendar only when you ask about it. In the background it never looks into password managers or private browser windows. Where
your mouse is and what you've selected goes along when you say "this" or "that one". With the AI on your Mac all of that stays on it. When you order software, your order and the project's files go to Codex (OpenAI) and Claude
Code (Anthropic), the way they always do when you use them. Messages to your phone go through Telegram, if you've connected it, and so do the pictures
of your screen that come with them. Speech becomes text on your Mac, and what you dictate stays on it. If you switch on
"Look up names and foreign words", a dictated sentence with a word in it that Kaido doesn't know goes to your provider. Your key is in the macOS Keychain, and your ChatGPT sign-in in a file only you
can read. So are your earlier tasks and the names of the buttons that stood behind the tabs of an app: only what fits goes along with a request, and
Settings, Teach has a switch for it. Once a day Kaido asks its website whether there's a new version, which you can switch off. There's no account and
no tracking.

## Help out

Ideas, bugs and pull requests are welcome. Run `scripts/check.sh` before you open one. Never put a real key into a test: test
keys start with `sk-ant-test`.

MIT licensed. The typefaces Caveat and Funnel are under the SIL Open Font License. Kaido is independent and doesn't belong
to any company named here.

<!-- wingsuit-bench:start -->
## Offline benchmark

Release build on Version 27.0.1 (Build 26A434), 8 cores, 16 GiB RAM.
Timings use synthetic input and exclude the first five warm-up runs.
These measurements do not establish end-to-end performance on a live Mac.

| Interval (ms) | Samples | p50 | p90 | Max | Target | Verdict |
|---|---:|---:|---:|---:|---:|---|
| Parse new tab to mock key post | 60 | 0.028 | 0.034 | 0.047 | 50.000 | pass |
| Simulated motion to engine pause | 60 | 0.702 | 0.870 | 1.003 | 16.000 | pass |
| Synthetic 3024 × 1964 frame encode | 60 | 10.508 | 10.756 | 11.222 | 15.000 | pass |
| Compact 120 supplied elements, excluding AX read | 60 | 0.464 | 0.498 | 0.612 | 80.000 | pass |
| Change watcher, per frame | 600 | 0.651 | 1.276 | 1.989 | 2.000 | pass |
| Last change to settled | 44 | 138.000 | 144.000 | 407.000 | 400.000 | pass |
| Replay tool result to next HTTP send (prefetched image) | 60 | 1.299 | 2.006 | 4.604 | 5.000 | pass |

### Local replay diagnostics

These intervals include only local work and loopback delivery. Live API timings remain separate.

| Interval (ms) | Samples | p50 | p90 | Max |
|---|---:|---:|---:|---:|
| Loopback final tool chunk to decoded call | 60 | 0.598 | 0.718 | 1.025 |
| Decoded call to mock click | 60 | 0.362 | 0.498 | 0.892 |
| Final tool chunk to mock click (60/60 before stream end) | 60 | 0.986 | 1.214 | 1.546 |

### Not measured

- Hotkey to bar visible and listening — No global shortcuts registered in the offline suite
- Speech end to final transcript — Speech recognizer unavailable
- API request to first action (Default) — No paid requests in the offline suite
- API request to first action (Fastest) — No paid requests in the offline suite
- API step (Fastest) — No paid requests in the offline suite
- Local step — Local runtime unavailable
- Capture start to first frame — No live screen capture in the offline suite
- Overlay, per frame — Overlay comparison pending
- Actionable partial to action posted — Speech prediction comparison pending
- Speculation decision — Speech prediction comparison pending
<!-- wingsuit-bench:end -->
