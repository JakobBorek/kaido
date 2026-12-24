"""The film's music: a small band on the instruments of the Mac, 112.5 beats a minute, so four beats are exactly 64 pictures.

    python3 film/scripts/music.py film/out/music

Writes the notes and lets play.swift play them, one file for each instrument; sound.py mixes them under the voices. It follows the film: it
starts with the keys, stops for a moment when every app closes, gets quiet for the pencil, takes off with the rocket and ends with the lid.
"""
import json
import pathlib
import random
import subprocess
import sys

from timing import BEAT, FPS, HERE, STARTS, TOTAL

out = pathlib.Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
hand = random.Random(4)
SECOND = BEAT / FPS
beat = lambda shot, frame=0: (STARTS[shot] + frame) / BEAT
END = TOTAL / BEAT
parts = {}


def note(part, at, length, pitch, loud):
    """Nobody plays exactly on time or equally loud twice."""
    late = hand.gauss(0.004, 0.005) if part not in ("kick",) else 0
    parts.setdefault(part, []).append([round(max(0, at * SECOND + late), 4), round(length * SECOND, 4), pitch, round(loud + hand.gauss(0, 4))])


# D major, two bars each: warm, open, never quite settled until the end.
CHORDS = [
    ("D", 38, [54, 57, 61, 64]), ("Bm", 35, [54, 57, 62, 66]), ("G", 31, [54, 59, 62, 66]), ("A", 33, [52, 57, 61, 64]),
]
opening, dinner, close, gone, export, maths, rocket, launch, last = (beat("keys", 40), beat("dinner"), beat("close"), beat("close", 80), beat("export"), beat("maths"),
                                                                   beat("rocket"), beat("rocket", 192), beat("end"))
lid = beat("end", 128)


def chord(at): return CHORDS[int((at - dinner) // 4) % 4]


# Electric piano: soft chords that answer the beat instead of sitting on it.
for pitch in CHORDS[3][2]: note("keys", opening, 3.2, pitch, 46)
bar = dinner
while bar < last:
    _, _, tones = chord(bar)
    quiet = maths <= bar < rocket
    for at, length, loud in ((0, 1.4, 62), (1.5, 0.45, 50), (2.75, 1.1, 56)):
        if not (gone - 0.3 <= bar + at < gone + 2.5):
            for index, pitch in enumerate(tones): note("keys", bar + at + index * 0.012, length, pitch, loud - (12 if quiet else 0) + index * 2)
    bar += 4
# Bass: round and short, with room between the notes.
bar = dinner + 4
while bar < last:
    root = chord(bar)[1]
    for at, length, step, loud in ((0, 0.9, 0, 88), (1.5, 0.4, 12, 66), (2.5, 0.45, 0, 80), (3.5, 0.35, 7, 66)):
        where = bar + at
        if not (gone - 0.1 <= where < export) and not (maths <= where < maths + 8): note("bass", where, length, root + step, loud)
    bar += 4
# A muted guitar, eighth notes, from the third question on.
PICK = [0, 2, 1, 3, 2, 1, 3, 2]
at = export
while at < last:
    tones = chord(at)[2]; index = int(round((at - export) * 2))
    if not (maths <= at < maths + 8 and index % 2): note("guitar", at, 0.4, tones[PICK[index % 8]] + 12, (58 if index % 4 == 0 else 44) + (12 if at >= launch else 0))
    at += 0.5
# Marimba for the pencil: every stroke is a note going up.
for index, pitch in enumerate([74, 76, 78, 81, 83, 85, 86]): note("marimba", maths + 144 / BEAT + index * 0.5, 0.5, pitch, 58 + index * 3)
# The rocket takes off: a line that climbs with it.
for index, pitch in enumerate([74, 78, 81, 86, 85, 81, 86, 90]): note("marimba", launch + index * 0.5, 0.6, pitch, 66)
# Drums: a soft kick, finger snaps on two and four, a shaker in between.
at = dinner + 8
while at < last:
    if not (gone - 0.05 <= at < export) and not (maths <= at < maths + 8) and not (launch - 2 <= at < launch):
        note("kick", at, 0.3, 36, 82 if at < launch else 96)
    at += 1
at = dinner + 5
while at < last:
    if not (gone - 0.05 <= at < export) and not (launch - 2 <= at < launch): note("snap", at, 0.3, 39 if at >= launch else 37, 60 if at < launch else 74)
    at += 2
at = export
while at < last:
    index = int(round((at - export) * 4))
    if not (maths <= at < maths + 8) and not (launch - 1 <= at < launch): note("shaker", at, 0.12, 70, (34, 16, 26, 16)[index % 4] + (8 if at >= launch else 0))
    at += 0.25
# The end: everything stops, one chord while the lid comes down, and the last one when it's shut.
for pitch in (43, 54, 59, 62, 66): note("keys", last, 4, pitch, 52)
for pitch in (45, 52, 57, 61, 64): note("keys", last + 4, 3.8, pitch, 50)
for index, pitch in enumerate((38, 50, 54, 57, 61, 64, 69)): note("keys", lid + index * 0.03, END - lid, pitch, 62)
note("bass", lid, 5, 38, 80); note("marimba", lid + 0.02, 1, 86, 54); note("marimba", lid + 0.5, 1, 93, 40)

PROGRAMS = {"keys": 4, "bass": 33, "guitar": 28, "marimba": 12, "kick": 0, "snap": 0, "shaker": 0}
score = {"seconds": TOTAL / FPS, "parts": [{"name": n, "program": PROGRAMS[n], "drums": n in ("kick", "snap", "shaker"), "notes": sorted(v)} for n, v in parts.items()]}
(out / "notes.json").write_text(json.dumps(score))
subprocess.run(["swift", str(HERE / "play.swift"), str(out / "notes.json"), str(out)], check=True)
