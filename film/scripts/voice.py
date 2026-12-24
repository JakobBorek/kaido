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
places = [start[line["shot"]] + line["at"] for line in text["lines"]] + [total / 30]
for index, line in enumerate(text["lines"]):
    sound, rate = speaker.create(line["say"], voice=voice, speed=line.get("speed", text["speed"]), lang="en-us")
    # Without the silence around it, so every line begins exactly where it should.
    loud = np.flatnonzero(np.abs(sound) > 0.01)
    sound = sound[max(0, loud[0] - int(0.02 * rate)): loud[-1] + int(0.12 * rate)]
    soundfile.write(out / f"{index:02d}.wav", sound, rate)
    room = places[index + 1] - places[index] - len(sound) / rate
    print(f"{places[index]:5.2f} s  {len(sound) / rate:4.2f} s long, {room:5.2f} s free after it  {'TOO LONG  ' if room < 0.12 else ''}{line['say']}")
