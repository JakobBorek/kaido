"""Writes the film's music and sounds, all of it computed: no samples, nothing to license.

    python3 scripts/sound.py public/sfx/film.wav
"""
import sys
import wave

import numpy as np

RATE, FPS, BEAT = 48_000, 60, 0.5
random = np.random.default_rng(7)
scenes = dict(hook=270, meet=210, message=330, write=330, teach=270, maths=300, ship=330, voice=150, providers=120, limit=150, letgo=120, end=270)
start, total = {}, 0
for name, length in scenes.items():
    start[name] = total / FPS
    total += length
LENGTH = total / FPS + 0.5
out = np.zeros((int(LENGTH * RATE), 2))
wet = np.zeros_like(out)


def time(seconds): return np.arange(int(seconds * RATE)) / RATE


def put(sound, at, gain=1.0, pan=0.0, room=0.0):
    i = int(at * RATE)
    if i < 0 or i >= len(out): return
    n = min(len(sound), len(out) - i)
    stereo = np.stack([sound[:n] * np.cos((pan + 1) * np.pi / 4), sound[:n] * np.sin((pan + 1) * np.pi / 4)], 1) * gain * 1.4
    out[i:i + n] += stereo
    if room: wet[i:i + n] += stereo * room


def band(signal, low=None, high=None):
    f = np.fft.rfftfreq(len(signal), 1 / RATE)
    s = np.fft.rfft(signal)
    if low: s *= 1 / (1 + (low / np.maximum(f, 1)) ** 6)
    if high: s *= 1 / (1 + (f / high) ** 6)
    return np.fft.irfft(s, len(signal))


def noise(seconds): return random.uniform(-1, 1, int(seconds * RATE))


def midi(n): return 440 * 2 ** ((n - 69) / 12)


def kick():
    t = time(0.32)
    return np.tanh(np.sin(2 * np.pi * (48 * t + 5.2 * (1 - np.exp(-t * 34)))) * np.exp(-t * 9) * 1.7) + noise(0.32) * np.exp(-t * 700) * 0.25


def clap():
    t = time(0.24)
    env = sum(np.where(t >= d, np.exp(-(t - d) * 60), 0) for d in (0, 0.011, 0.022)) + 0.5 * np.exp(-t * 22)
    return band(noise(0.24), 900, 6500) * env * 0.7


def hat(length=0.05): return band(noise(length + 0.05), 7500) * np.exp(-time(length + 0.05) * 3 / length)


def pluck(note, seconds=0.5, bright=1.0):
    t, f = time(seconds), midi(note)
    return sum(np.sin(2 * np.pi * f * k * t + k) / k * np.exp(-t * (5 + 3.4 * k / bright)) for k in range(1, 9)) * (1 - np.exp(-t * 900)) * 0.5


def bass(note, seconds):
    t, f = time(seconds), midi(note)
    tone = np.sin(2 * np.pi * f * t) + 0.45 * np.sin(4 * np.pi * f * t) + 0.18 * np.sin(6 * np.pi * f * t)
    return np.tanh(tone * 1.3) * np.minimum(1, t * 200) * np.clip((seconds - t) * 40, 0, 1) * 0.55


def pad(notes, seconds, soft=1400, attack=0.5):
    t, sound = time(seconds), 0
    for n in notes:
        for cents in (-7, 0, 6):
            phase = (midi(n) * 2 ** (cents / 1200) * t + random.random()) % 1
            sound = sound + (phase * 2 - 1)
    env = np.minimum(1, t / attack) * np.clip((seconds - t) / 0.45, 0, 1)
    return band(sound, 120, soft) * env / len(notes) * 0.45


def whoosh(seconds=0.4, up=True):
    t = np.linspace(0, 1, int(seconds * RATE))
    a, b = band(noise(seconds), 300, 1500), band(noise(seconds), 2000, 9000)
    m = t if up else 1 - t
    return (a * (1 - m) + b * m) * np.sin(np.pi * t) ** 2 * 1.3


def click(pitch=1.0):
    t = time(0.05)
    return (noise(0.05) * np.exp(-t * 900) * 0.7 + np.sin(2 * np.pi * 1900 * pitch * t) * np.exp(-t * 260) * 0.6)


def thock():
    t = time(0.2)
    return np.sin(2 * np.pi * (150 * t + 1.6 * (1 - np.exp(-t * 60)))) * np.exp(-t * 26) + noise(0.2) * np.exp(-t * 300) * 0.5


def impact(seconds=2.2):
    t = time(seconds)
    return np.tanh(np.sin(2 * np.pi * (38 * t + 6 * (1 - np.exp(-t * 14)))) * np.exp(-t * 2.4) * 1.8) + band(noise(seconds), 200, 5000) * np.exp(-t * 5) * 0.35


def scratch(seconds, soft=False):
    t = time(seconds)
    return band(noise(seconds), 1800 if soft else 1100, 6000 if soft else 3600) * (0.45 + 0.55 * np.abs(np.sin(t * 46))) * np.sin(np.pi * t / seconds) ** 0.5 * 0.5


def chime(notes, at, gain=0.3, gap=0.05):
    for i, n in enumerate(notes): put(pluck(n, 1.4, 2.4), at + i * gap, gain, (-1) ** i * 0.4, 0.8)


def frame(scene, f): return start[scene] + f / FPS


# Hook: the clicking gets faster to the ear because it climbs, then it all falls down.
for i in range(14):
    put(click(1 + i * 0.045), i * 11 / FPS, 0.55, (-0.5, 0.4, -0.2, 0.6)[i % 4], 0.1)
    put(thock(), i * 11 / FPS, 0.16 + i * 0.012)
put(pad([38, 45], 2.9, 500, 1.6), 0, 0.5)
put(whoosh(0.5, up=False), frame("hook", 158), 0.8)
put(impact(1.2), frame("hook", 176), 0.42, 0, 0.3)
for i in range(5): put(pluck(50 + i, 0.3), frame("hook", 180 + i * 5), 0.16, 0, 0.4)

# Meet: a warm chord, words, then the name.
put(whoosh(0.35), start["meet"] - 0.2, 0.7)
put(pad([53, 57, 60, 64, 67], 3.6, 1900, 0.25), start["meet"], 0.95, 0, 0.5)
chime([65, 72, 76], start["meet"], 0.34)
for i, n in enumerate([72, 74, 76, 79, 76, 81]): put(pluck(n, 0.5, 1.6), frame("meet", 16 + i * 6), 0.24, 0.3 * (-1) ** i, 0.5)
put(whoosh(0.6), frame("meet", 104), 0.75)
put(impact(1.6), frame("meet", 132), 0.55, 0, 0.35)
chime([77, 81, 84, 88], frame("meet", 134), 0.3, 0.06)
for i in range(8): put(clap(), frame("meet", 180) + i * 0.0625, 0.08 + i * 0.035)

# The beat, from the first task on. The storm gets a rest.
chords = [([50, 57, 60, 65, 69], 38), ([46, 53, 58, 62, 69], 34), ([41, 57, 60, 65, 67], 41), ([48, 55, 60, 64, 67], 36)]
lead = [74, 77, 81, 77, 79, 77, 74, 72]
first, last = start["message"], start["end"]
calm = (start["ship"], start["ship"] + 3.5)
for step in range(int((last - first) / (BEAT / 2))):
    at = first + step * BEAT / 2
    chord, root = chords[int((at - first) // 2) % 4]
    quiet = calm[0] - 0.01 <= at < calm[1]
    beat = step % 8
    if not quiet:
        if step % 2 == 0: put(kick(), at, 0.62)
        if beat in (2, 6): put(clap(), at, 0.36, 0, 0.15)
        put(hat(0.03 if step % 2 == 0 else 0.07), at, 0.12 if step % 2 == 0 else 0.2, 0.25)
        put(hat(0.02), at + BEAT / 4, 0.07, -0.3)
        if beat in (0, 3, 5, 6): put(bass(root if beat != 5 else root + 12, 0.24), at, 0.5)
    if step % 8 == 0: put(pad(chord, 2.3, 1700 if not quiet else 900, 0.06), at, 0.55, 0, 0.4)
    if not quiet or step % 2 == 0:
        put(pluck(lead[beat] + (0 if step % 16 < 8 else (5 if beat == 7 else 0)), 0.4, 1.2), at, 0.17 if not quiet else 0.1, 0.45 * (-1) ** step, 0.55)

for name in list(scenes)[2:]: put(whoosh(0.32), start[name] - 0.17, 0.55)

# What happens on screen.
for f in (146, 238): put(click(), frame("message", f), 0.7)
for i in range(18): put(click(0.7 + random.random() * 0.15), frame("message", 158 + i * 3), 0.13, 0.2)
put(whoosh(0.22), frame("message", 242), 0.5)
chime([81, 86], frame("message", 250), 0.32, 0.09)
for i in range(14): put(click(0.62 + random.random() * 0.1), frame("write", 72 + i * 3), 0.12, 0.2)
for f in (122, 134): put(scratch(0.24), frame("write", f), 0.55, 0.1)
put(whoosh(0.25, up=False), frame("write", 156), 0.4)
for i in range(20): put(click(0.8 + random.random() * 0.2), frame("write", 176 + i * 3), 0.13, 0.2)
for f, n in ((244, 24), (262, 16), (274, 8)): put(scratch(n / FPS), frame("write", f), 0.4, 0.2)
chime([77, 81, 86], frame("write", 238), 0.28, 0.07)
for f, n in ((104, 30), (140, 20), (158, 10), (162, 24), (186, 26)): put(scratch(n / FPS), frame("teach", f), 0.42, 0.2)
for f in (98, 108, 116, 122, 130, 140, 148, 158, 168, 178, 186, 200, 216, 226, 234, 252, 264): put(scratch(0.17, True), frame("maths", f), 0.36, 0.1)
chime([77, 81, 84], frame("maths", 272), 0.26, 0.07)
rumble = band(noise(2.4), 40, 260) * np.exp(-time(2.4) * 1.4)
put(band(noise(5.2), 200, 900) * np.sin(np.linspace(0, np.pi, int(5.2 * RATE))) * 0.16, start["ship"], 1.0, 0, 0.3)
put(rumble, frame("ship", 126), 2.4, -0.3, 0.4)
put(whoosh(0.8), frame("ship", 166), 0.7)
put(impact(), frame("ship", 206), 0.7, 0, 0.3)
for i in range(8): put(click(0.8 + i * 0.05), frame("providers", 10 + i * 12), 0.4)
t = time(1.15)
put(np.sin(2 * np.pi * (220 * t + 190 * t ** 2)) * np.minimum(1, t * 20) * 0.12, frame("limit", 24), 0.8)
put(thock(), frame("limit", 94), 1.0, 0, 0.2)
put(impact(0.9), frame("limit", 94), 0.45)
for f in (24, 40): put(thock(), frame("letgo", f), 1.0, 0.3, 0.1)

# The end rings out.
put(impact(2.6), last, 0.7, 0, 0.4)
put(pad([41, 53, 57, 60, 64, 67, 72], 4.4, 2300, 0.03), last, 1.15, 0, 0.6)
chime([77, 81, 84, 88, 93], last + 0.15, 0.34, 0.09)
chime([84, 89], last + 1.1, 0.24, 0.12)

# A room, then loudness.
tail = time(1.7)
for side in range(2):
    impulse = band(random.normal(size=len(tail)), 250, 6500) * np.exp(-tail * 4.2)
    impulse /= np.sqrt(np.sum(impulse ** 2))
    size = len(out) + len(impulse)
    out[:, side] += np.fft.irfft(np.fft.rfft(wet[:, side], size) * np.fft.rfft(impulse, size), size)[:len(out)] * 0.42
out = np.tanh(out / np.percentile(np.abs(out), 99.7) * 0.95)
fade = np.ones(len(out))
n = int(1.1 * RATE)
fade[-n - int(0.3 * RATE):-int(0.3 * RATE)] = np.linspace(1, 0, n) ** 1.5
fade[-int(0.3 * RATE):] = 0
out *= fade[:, None] * 0.7
with wave.open(sys.argv[1], "wb") as file:
    file.setnchannels(2)
    file.setsampwidth(2)
    file.setframerate(RATE)
    file.writeframes((out * 32767).astype("<i2").tobytes())
print(f"{LENGTH:.1f} s, starts {', '.join(f'{k} {v:.2f}' for k, v in start.items())}")
