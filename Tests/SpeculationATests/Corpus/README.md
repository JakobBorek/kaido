# Timed transcripts

`transcripts.json` is what a streaming recognizer delivers for one spoken sentence, and what should happen
to it. `build.py` writes it from `sentences.txt`, where every line is one sentence:

    language | r if a task is already running | parts, separated by " ~ "

Each part begins with a letter that says what it is:

| Letter | The words… |
|---|---|
| `i` | open the app they name, with no model |
| `s` | are the first step for the model |
| `a` | are new work after the current step |
| `d` | only fill in the current step |
| `c` | replace what was started |
| `w` | mean something only as a whole: nothing may happen before the end |

An exclamation mark after the letter (`a!`) forbids handing the part over before the end, because it has
consequences. `{heard>said}` is a word that was first understood differently. `/` is a pause.

In the JSON, `updates` holds `at` in milliseconds, `stable`, `volatile` and `final`; `parts` holds `kind`, `text` and
`early`; `spokenEnd` is when the last word was over.
