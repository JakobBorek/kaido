"""Speaks the film's text with Kokoro (Apache 2.0), an open speech model that runs on this Mac.

    ~/Library/Caches/kaido-film/kokoro/venv/bin/python film/scripts/voice.py film/out/voice [--voice af_bella]

One file for each line in voice.json. Says how long each one is and whether it fits before the next.
"""
import json
import pathlib
import sys

import numpy as np
import soundfile
from kokoro_onnx import Kokoro

here = pathlib.Path(__file__).parent
models = pathlib.Path.home() / "Library/Caches/kaido-film/kokoro"
text = json.loads((here / "voice.json").read_text())
shots = json.loads((here / "../src/shots.json").read_text())
out = pathlib.Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
voice = sys.argv[sys.argv.index("--voice") + 1] if "--voice" in sys.argv else text["voice"]
start, total = {}, 0
for name, shot in shots.items():
    start[name] = total / 30
    total += shot["length"]
speaker = Kokoro(str(models / "kokoro-v1.0.onnx"), str(models / "voices-v1.0.bin"))


def cut(sound, rate, texts):
    """Cuts what was spoken in one go at its pauses, near where each sentence should end by its length."""
    step = int(0.01 * rate)
    level = np.array([np.sqrt(np.mean(sound[i:i + step] ** 2)) for i in range(0, len(sound), step)])
    quiet, gaps, begin = level < 0.012, [], None
    for i, q in enumerate(np.append(quiet, False)):
        if q and begin is None: begin = i
        if not q and begin is not None:
            if i - begin >= 9 and begin > 0 and i < len(quiet): gaps.append((begin, i))
            begin = None
    share = np.cumsum([len(t) for t in texts])[:-1] / sum(map(len, texts)) * len(level)
    places = [0]
    for where in share:
        best = max((g for g in gaps if g[0] > places[-1]), key=lambda g: (g[1] - g[0]) * 0.6 - abs((g[0] + g[1]) / 2 - where))
        places.append((best[0] + best[1]) // 2)
    places.append(len(level))
    return [sound[a * step:b * step] for a, b in zip(places, places[1:])]


# A whole scene in one go: a voice that has only one word to say sounds chopped.
spoken = []
for name in shots:
    texts = [line["say"] for line in text["lines"] if line["shot"] == name]
    if not texts: continue
    speed = next(line.get("speed", text["speed"]) for line in text["lines"] if line["shot"] == name)
    sound, rate = speaker.create(" ".join(texts), voice=voice, speed=speed, lang="en-us")
    spoken += cut(sound, rate, texts) if len(texts) > 1 else [sound]

places = [start[line["shot"]] + line["at"] for line in text["lines"]] + [total / 30]
for index, (line, sound) in enumerate(zip(text["lines"], spoken)):
    # Without the silence around it, so every line begins exactly where it should.
    loud = np.flatnonzero(np.abs(sound) > 0.01)
    sound = sound[max(0, loud[0] - int(0.03 * rate)): loud[-1] + int(0.12 * rate)]
    soundfile.write(out / f"{index:02d}.wav", sound, rate)
    room = places[index + 1] - places[index] - len(sound) / rate
    print(f"{places[index]:5.2f} s  {len(sound) / rate:4.2f} s long, {room:5.2f} s free after it  {'TOO LONG  ' if room < 0.12 else ''}{line['say']}")
