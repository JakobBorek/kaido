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

## Hearing, 29 December 2026: the numbers from before
Version 1.8.1. `scripts/hear_test.sh`: 59 sentences read by seven computer voices, soft, loud, stressed, with pauses, with other people in the room, and
ten read by a person into the microphone of the Mac. All of them go through the real recognizer, and what comes out goes through the real engine at the speed it
was spoken, with a pretended model that answers after 1.2 s. "Lost" is a word nothing came out for. "First word" is whether the sentence still has its beginning.

| | Sentences | Words | First word kept | Lost | Words nobody said |
| --- | --- | --- | --- | --- | --- |
| Computer voices | 50 | 734 | 45 of 50 | 40 (5.4 %) | 1 |
| A person | 9 | 98 | 9 of 9 | 0 | 2 |
| A minute of dictation, six times (three by a person) | 6 | 534 | 6 of 6 | 0 | 6 |
| With somebody else talking in the room | 8 | 210 | 8 of 8 | 9 (4.3 %) | 3 |

Said within a minute after a louder sentence, "Can you please click on *that one*" came out as "Click on that one", or as nothing at all. That's the user's own example.

Which filter does it, 14 sentences with a soft beginning or end (144 words):

| Switched off | First word kept | Lost |
| --- | --- | --- |
| nothing | 9 of 14 | 37 |
| only the closest voice (`hearsOnlyNearVoice`) | 13 of 14 | 2 |
| what isn't a voice after a second is dropped | 9 of 14 | 37 |
| both | 13 of 14 | 2 |
| 0.6 s from before the first loud moment instead of 0.24 | 9 of 14 | 35 |
| all three | 13 of 14 | 2 |

The voice profile wasn't tested: the user has none, so it can't be the cause for them. The microphone of the installed app delivered after 194 ms (median of 14, 72 to 878).

Instructions with pauses to think (16 to 37 words, pauses of 0.5 to 1.5 s): **1 of 22 stayed one task with the full text.** In the others the app began to act 2 to 9
seconds before the end, with the first piece only.

### After step 2: nothing is left out unless it's somebody else (D-191, D-192)
The same sentences, the same test.

| | First word kept, before | now | Lost, before | now | Words nobody said, before | now |
| --- | --- | --- | --- | --- | --- | --- |
| Computer voices, 50 sentences, 734 words | 45 | **50** | 40 | **0** | 1 | 0 |
| A person, 9 sentences, 98 words | 9 | 9 | 0 | 0 | 2 | 2 |
| With somebody else in the room, 8 sentences, 210 words | 8 | 8 | 9 | **0** | 3 | 29 |

27 of the 29 come from one sentence: the user speaks so softly there that the other one is only 3 dB quieter. Nobody can tell them apart by then, so the words stay. When somebody else begins to talk right behind the user, the sentence ends 1.15 s after the last word
(before: 0.8). In a quiet room nothing changes: 0.6 to 0.86 s.

How alike a person's voice is to itself, seconds of the ten recordings against the mean of others, and against computer voices ("1 %": only 1 of 100 is below):

| The app knows | The same person, 1 % | middle | Others, middle | 95 % |
| --- | --- | --- | --- | --- |
| 1 s of the voice | 0.17 | 0.46 | 0.18 | 0.37 |
| 3 s | 0.34 | 0.59 | 0.23 | 0.38 |
| 8 s | 0.46 | 0.66 | 0.26 | 0.39 |

## 30 December 2026: after all six steps (D-193 to D-204)

The voice test, all sentences, with the user's voice taught (`scripts/hear_test.sh --taught`):

| | First word kept | Words lost | Words nobody said |
| --- | --- | --- | --- |
| Computer voices, 53 sentences, 1049 words | 53 of 53 | 0 | 0 |
| The user, 13 sentences and dictations from their ten recordings, 429 words | 13 of 13 | 2 (0.5 %) | 13 |
| With somebody else in the room, 10, 434 words | 10 of 10 | 4 (0.9 %) | 42 |

The four dictations of about a minute lost no word (427 words). Dictation with somebody else interjecting, 112 words of the user and 25 of the other: 0 or 1 lost, 3 to 10 of the others' words got in, whether they were 9 dB quieter or 5 dB louder.

| Instructions with pauses, 22 | Before | Now |
| --- | --- | --- |
| The model gets the full text in one piece | 1 | **22** |
| All in one task | 1 | 21 (in one the pretended model had finished the first half within the pause) |
| Something is done before they're through. Before, opening an app counted too; now only what's more than that | 21 | 11, all of them computer voices that end each sentence as if it were the last. None of the user's own recordings |

**From the last word to the first action.** `SPOKEN=1 scripts/errands.py`: sentences read by a computer voice, the real recognizer, the real engine, Claude Haiku 5.5, on a Mac that only exists in memory. So without the time a real screen needs.

| | Before | Now | Target |
| --- | --- | --- | --- |
| Ten quick commands, no model, median | 0.88 s | **0.41 s** | 0.5 |
| the slowest | 1.56 s | 0.68 s | |
| Eleven requests for the model, median | 1.59 s | **1.16 s** | 1.5 |
| nine of ten under | 1.85 s | 1.44 s | 2.5 |
| the slowest | 4.14 s | 1.55 s | |

Where the time goes now: 0.2 s until thinking begins, 0.6 to 0.7 s until the model's first word, 0.3 to 0.5 s until its first complete call. Uploading the picture isn't it: 43 Mbit/s up, 24 ms to the server.

**Looking at a window on another desktop:** 0.08 s (median of 7, the first 0.15), behind others 0.11 s, minimized 0.07 s. The front app, the desktop and the mouse stay where they are.

**Errands** (`scripts/errands.sh`): 11 of 11 done, twice typed and twice spoken, not one question back. Before these changes "how much usage do I have left in my plan?" ended with "which service do you mean?".

**Not measured:** the user's real apps with their real screen, a second display (none is connected), and Benson, which isn't installed on this Mac. All model runs together cost 0.14 dollars.

## 31 December 2026: from the word to what's seen

`scripts/word_test.sh`: 40 sentences of two computer voices through the real recognizer at the speed they speak, M1 Pro. Seconds after the end of the word itself; negative means it was already there while the word was still being said. "Before" is 1.8.1's rule in the same run. What macOS needs to start an app comes on top, and so does a tenth of a second for the box to fade in.

| From the word | Before, median | Now, median | Now, slowest |
|---|---:|---:|---:|
| "dictate" to the box | 0.58 s | -0.10 s | 0.04 s |
| The name of an app until it's opened | 1.79 s | 0.00 s | 0.31 s |
| "mute" to the red microphone | 0.34 s | -0.16 s | 0.04 s |

In 12 sentences about something else ("What does the word dictate mean", "Don't open Spotify", "Kaido, mute the music") nothing happened early. The slowest are apps with ordinary names ("Mail"), which wait for the next word.

## 1 January 2027: whose voice it is, and names nobody knows

`scripts/hear_test.sh --taught --short`, with and without `--music`: 56 sentences of eight computer voices through the real recognizer and the real engine. The app was taught the voice that's speaking; in six of them somebody else talks right behind it or all the time, 15 to 20 decibels quieter. "Before" is the same test in the state the work on 1.9.1 began with, after the limits had already been raised from those of 1.9.0.

| | Before | Now |
|---|---:|---:|
| Words of others that got in, six sentences, quiet | 18 | **0** |
| The same while the Mac plays something | 137 | **1** |
| The user's words lost, of 866, quiet and over music | 1 and 1 | 1 and 1 |
| Long instructions that stay one task, quiet | 10 of 19 | 18 of 19 |
| The same while the Mac plays something | 10 of 19 | 19 of 19 |

Dictations of 40 seconds into which others talk at every pause ("Dinner is ready", 3 and 9 decibels quieter and 5 louder than the user): no word of the user's lost, but 48 words of the others got in, more than half. That's the worst case, because all of them are computer voices, which resemble each other. The same remarks by 19 voices, compared with the voice of a real person: 8 of 110 get in, of those longer than a second 1 of 44. Short ones ("Oh no") nobody can tell apart.

Measured piece by piece (`VoiceLab`, 1.6 seconds each), against the voice of a real person instead of a computer's: 6 of 100 pieces of strangers pass, and 1 once the app has heard them before. Computer voices resemble each other more than people do: 24 of 100 pass, and 6 now.

**"Stop" in the middle of a long task**, with sound through the whole app and the real model (`KIND=stops SPOKEN=1`): "Stop" 0.35 s after the word, with more words around it before they're over, 0.31 s right after somebody else was talking. "No wait, stop that. Open Spotify" does both. The first run found that a bare "Stop" was thrown away as too quiet, because a single word was measured like a sentence.

**Names and words of other languages.** 60 sentences with a title, a dish or a phrase of another language, each said by a voice of that language in the middle of an English or German sentence:

| | Right |
|---|---:|
| As the recognizer writes them down | 8 of 60 |
| Claude Haiku 5.5, with the sentence | 17 of 51 |
| Claude Haiku 5.5, with the second hearing as well | **41 of 50** |

The recognizer notices by itself 50 of the 52 it gets wrong, and 1 of the 8 that are right. The second hearing takes 0.17 s, only in sentences with such a word, and the model's answer 2.4 s. In a dictation that's asked for while it goes on. "Play the song Bésame mucho", heard as "Mijamimu", played the right song 2.8 s after the last word, and so did all six of its kind (`KIND=foreign SPOKEN=1`).

All runs with the real model together since 29 December: about 0.40 dollars.
