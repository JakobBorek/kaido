"""Speaks the film with Kokoro (Apache 2.0), an open speech model that runs on this Mac: somebody who talks to Kaido, and Kaido.

    ~/Library/Caches/kaido-film/kokoro/venv/bin/python film/scripts/voice.py film/out/voice

What they say is in film/src/shots.json. Writes one sound file for each line, and film/src/captions.json: when each word is on the screen.
"""
import json
import pathlib
import re
import sys

import numpy as np
import soundfile
from kokoro_onnx import Kokoro

from timing import FPS, HERE, SHOTS

VOICES = {"you": "af_heart", "kaido": "am_michael"}
models = pathlib.Path.home() / "Library/Caches/kaido-film/kokoro"
out = pathlib.Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
for old in out.glob("*.wav"): old.unlink()
speaker = Kokoro(str(models / "kokoro-v1.0.onnx"), str(models / "voices-v1.0.bin"))


def weight(word):
    """Roughly how long a word takes, with the pause after it."""
    return len(re.sub(r"\W", "", word)) + 1.5 + (7 if word.endswith("...") else 4.5 if word[-1] in ".?!" else 2.5 if word[-1] == "," else 0)


def captions(text, at, seconds, silence):
    """No more on the screen at once than one line. A new line begins with a sentence."""
    words = text.split()
    total = sum(map(weight, words)) - (weight(words[-1]) - len(words[-1]))
    moments, passed = [], 0.0
    for word in words:
        moments.append(at + silence * FPS + passed / total * (seconds - silence) * FPS); passed += weight(word)
    lines = [[]]
    for word, moment in zip(words, moments):
        sentence = lines[-1] and lines[-1][-1][0][-1] in ".?!" and not lines[-1][-1][0].endswith("...")
        if sentence and len(" ".join(w for w, _ in lines[-1])) + len(text) > 62: lines.append([])
        lines[-1].append([word.replace("...", "…").replace("'", "’"), round(moment, 1)])
    return lines


result, number = {}, 0
for name, shot in SHOTS.items():
    result[name], free = [], 0
    for index, line in enumerate(shot["lines"]):
        sound, rate = speaker.create(line["say"], voice=VOICES[line["who"]], speed=line.get("speed", 1.0), lang="en-us")
        loud = np.flatnonzero(np.abs(sound) > 0.012)
        sound = sound[max(0, loud[0] - int(0.02 * rate)): loud[-1] + int(0.08 * rate)]
        soundfile.write(out / f"{number:02d}.wav", sound, rate); number += 1
        seconds = len(sound) / rate
        ends = line["at"] + seconds * FPS
        limit = shot["lines"][index + 1]["at"] if index + 1 < len(shot["lines"]) else shot["length"] + 4
        print(f"{name:7} {line['at']:4d} – {ends:5.0f} of {shot['length']}  {'TOO LONG ' if ends > limit else ''}{line['who']}: {line['say']}")
        lines = captions(line["say"], line["at"], seconds, 0.02)
        for part, words in enumerate(lines):
            until = lines[part + 1][0][1] - 5 if part + 1 < len(lines) else min(ends + 16, limit - 6 if index + 1 < len(shot["lines"]) else shot["length"] - 4)
            result[name].append({"who": line["who"], "words": words, "until": round(until, 1)})
(HERE / "../src/captions.json").write_text(json.dumps(result, ensure_ascii=False, indent=1) + "\n")
