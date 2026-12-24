#!/usr/bin/env python3
"""Writes transcripts.json from sentences.txt. See README.md."""
import json, pathlib, random, re

here = pathlib.Path(__file__).parent
result = []
for number, line in enumerate(l for l in (here / "sentences.txt").read_text().splitlines()
                              if l.strip() and not l.startswith("#")):
    language, running, parts = (piece.strip() for piece in line.split("|", 2))
    dice = random.Random(number * 7919 + 13)
    words, kinds = [], []
    for part in parts.split(" ~ "):
        label, text = part.split(":", 1)
        plain = []
        for word in text.split():
            if word == "/":
                words[-1]["pause"] = True
                continue
            heard = re.fullmatch(r"\{(.+)>(.+)\}(\W*)", word)
            said = heard.group(2) + heard.group(3) if heard else word
            words.append({"first": heard.group(1) if heard else said, "said": said, "pause": False})
            plain.append(said)
        kinds.append({"kind": label.rstrip("!"), "text": " ".join(plain), "early": "!" not in label
                      and label != "w"})
    clock, heard_at = 0, []
    for word in words:
        clock += 130 + 34 * min(len(word["said"]), 9) + dice.randint(-30, 40)
        heard_at.append(clock)
        if word["pause"]:
            clock += dice.randint(500, 800)
    end = heard_at[-1]
    events = []
    # A word settles once two more have been heard, or after a pause.
    settled = 0
    for index, word in enumerate(words):
        settled = max(settled, index - 1)
        delay = dice.randint(70, 130)
        volatile = [w["first"] if i == index else w["said"]
                    for i, w in enumerate(words[: index + 1]) if i >= settled]
        events.append({"at": heard_at[index] + delay, "stable": " ".join(
            w["said"] for w in words[:settled]), "volatile": " ".join(volatile), "final": False})
        if word["pause"] and index + 1 < len(words):
            settled = index + 1
            events.append({"at": heard_at[index] + 420, "stable": " ".join(
                w["said"] for w in words[:settled]), "volatile": "", "final": False})
    events.append({"at": end + dice.randint(180, 260), "stable": " ".join(w["said"] for w in words),
                   "volatile": "", "final": True})
    result.append({"id": number + 1, "language": language, "running": running == "r",
                   "parts": kinds, "spokenEnd": end, "updates": events})
(here / "transcripts.json").write_text(json.dumps(result, ensure_ascii=False, indent=0) + "\n")
print(len(result), "transcripts")
