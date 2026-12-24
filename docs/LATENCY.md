# Timings

## With the real model, on the practice window

23 and 24 December 2026, `scripts/talk.sh`, Claude Haiku 5.5, action speed Fast, M1 Pro at 7 to 8 % battery. One run each, so take them as
an order of magnitude. Not measured in the user's own apps.

| Interval | Measured | Target |
|---|---:|---:|
| Request sent to first tool call, median of 14 turns | 1.4 s | 1.5 s |
| A question, from the words to the answer | 1.0 to 1.7 s | |
| "Write to Anna …" until it's sent, mail page open | 4.9 to 5.3 s | |
| The same when the page had to be opened first | 8.7 to 10.3 s | |
| "Click send" and other named buttons | no model, no live measurement yet | |

**Two mistakes in earlier numbers.** The "first answer takes 6 to 24 s" of 23 December was measured with fresh builds. Each new build
makes macOS ask for the password before the API key can be read, and that wait was counted. What reading ahead (D-056) really saves
hasn't been measured. And the practice window's own pictures took up to 87 % of the main thread until 23:40, so typing and clicking there
looked slower than they are.

After the last sound of a sentence, real recognizer, computer voice:

| Sentence | Model starts | Counts as over |
|---|---:|---:|
| "Click send" | | 0.71 s |
| "How long is the flight to Rome?" | 0.31 s | 0.67 s |
| "Write to Anna that I am running late" | 0.29 s | 0.86 s |
| "Stop" | | 0.33 s |

# Offline timings

23 December 2026, local debug build. These tests use mock input, screen data and model responses.
They measure engine overhead. Live fixture and model measurements are still pending.

`WINGSUIT_TIMING_TESTS=1 scripts/test.sh --module Perception,Agent --filter TimingTests` takes the quiet-machine lock itself.

| Interval in milliseconds | Samples | p50 | p90 | Max |
|---|---:|---:|---:|---:|
| User input to actuator interrupt | 60 | 0.043 | 0.106 | 0.182 |
| User input to paused state | 60 | 0.648 | 0.953 | 1.276 |
| Screen settled to request sent | 60 | 0.437 | 1.055 | 4.146 |
| Tool call to mock action posted | 200 | 0.590 | 0.884 | 1.567 |

The 400 control labels in the offline Safety check took 0.074 ms at p50, 0.109 ms at p90 and 0.218 ms at p99.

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

## Real model, 24 December 2026
Version 636fb04, Haiku 5.5, `scripts/talk.sh`, practice window, one run each. From the request to the last word:

| Request | Seconds | Requests to the model |
| --- | --- | --- |
| "Send Anna the message See you at eight" (mail page open) | 1.9 | 1 |
| "Schreib Anna, dass ich zehn Minuten später komme, und schick es ab" (page closed) | 4.9 | 3 |
| "Write Anna a practice mail that says I'm ten minutes late" | 5.5 | 3 |
| "Go to page 3" | 2.4 | 2 |
| "Click Count twice" | 2.4 | 2 |
| "Open the sheet and close it again" | 3.0 | 2 |
| Level, priority and a tick in one request | 12.1, and only the tick was right | 5 |

The first action comes 1.2 to 1.7 s after the request. A single button without the model (D-064): 0.1 to 0.2 s, measured on the version
after it.

Version e475e8c, the same day, installed, practice window, one or two runs each:

| Request | Seconds |
| --- | --- |
| "What time is it?" | 1.0 |
| "Click send" | 0.3, no model |
| "Send Anna the message …", mail page open | 1.4 and 1.9 |
| The same, page closed | 3.5 (German), 5.3 (English) |
| "Set level to 80" / "Set the priority to High" | 2.1 / 2.7 |
| Level, priority and a tick in one request, eight runs | 3.5 to 13.1; right in six, the priority missing in two |

## Other people talking, 24 December 2026
Real recognizer, five sentences (36 words) by computer voices, another computer voice talking right after or over them.
`WINGSUIT_VOICE_NAMES=1 scripts/test.sh --module Voice --filter NamesBenchmark/others`. "Before" hears everything.

| The other voice | Foreign words before | now | The sentence stays open longer, before | now |
| --- | --- | --- | --- | --- |
| nobody | 0 | 0 | | |
| 20 dB quieter, afterwards | 89 | 0 | 3.4 s | 0 |
| 15 dB quieter, afterwards | 90 | 0 | 3.5 s | 0 |
| 12 dB quieter, afterwards | 90 | 7 | 3.5 s | 0.2 s |
| 15 dB quieter, at the same time | 12 | 0 | 1.6 s | 0 |

None of the user's words got lost, except one of 36 at 12 dB at the same time (two before). "Check box" for "checkbox" isn't counted. Not
measured with a real microphone, a real room or a person.

With the voice profile (D-076), the same sentences, five speakers. "Lost" are the user's words:

| The other voice | Foreign words before | now | Lost before | now |
| --- | --- | --- | --- | --- |
| nobody, or 15 dB quieter afterwards | 0 / 90 | 0 / 0 | 0 | 0 |
| 6 dB quieter, right afterwards | 90 | 31 | 0 | 2 |
| just as loud, right afterwards | 90 | 42 | 0 | 0 |
| 6 dB quieter, at the same time | 20 | 18 | 4 | 7 |

Two people talking at once stay a problem. A stricter limit let in 20 instead of 42, but cut five of the user's words.
Comparing a stretch takes 110 to 160 ms and runs next to recognition.

## Version 0bbeaa9, installed 24 December 2026, 12:19
Real Claude (Haiku 5.5), practice window, one run each:

| Request | Seconds |
| --- | --- |
| Level, priority and a tick in one sentence, all three right (12.1 and one right in the morning) | 1.9 |
| "Quit it" after another exchange / "I don't need you any more today, please go away" | 1.1 / 0.8 |
| A sum of four lines in pencil, with the answer | 3.2 |
| "Draw a beautiful night scene with a moon over the sea" | 6.2 |

The user's own microphone opened after 195 and 182 ms (12:38, version c03fb2b). In the morning it was 2.7 to 6 s. "The microphone delivers
after" in the log of the app has every later one.

Version c03fb2b, 12:28, the same way: "Draw a cat sleeping on a windowsill at sunset" 13.8 s (a good picture), "Draw a beautiful night scene …"
8.1 s, "Make it more detailed and wilder" 7.2 s (hardly better: it doesn't count as a request for a picture, so nothing is thought through),
the sum in pencil 2.2 s, now as one text with line breaks.


## Version 1.0.0 (24 December, afternoon)
Claude Haiku 5.5 over the interface of the other providers (`scripts/talk.sh --plain-interface`), one run: level, priority and box after
2.1 s, "How do I send this?" circled and answered after 3.1 s. Nothing is cached over that interface. Claude Opus 5.6 shows the first layer
of a drawing after 16 to 20 s and the second after 32 to 40 s; the practice run ends there, so the whole time and the cost weren't measured.
Loading, checking and swapping a published version took 2.4 s.
