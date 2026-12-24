"""Mixes the film's sound: two voices without any room around them, a small band far behind them, and what happens on the screen.

    python3 film/scripts/sound.py film/public/sfx/film.wav

With --voices nothing but the voices, to check them. They come from voice.py (film/out/voice), the band from music.py (film/out/music). `moments.json` holds when what happens in each
recording, in seconds of that recording.
"""
import json
import subprocess
import sys
import wave

import numpy as np

from timing import FPS, HERE, SHOTS, STARTS, TOTAL, moment

RATE = 48_000
moments = json.loads((HERE / "moments.json").read_text())
random = np.random.default_rng(7)
start = {name: at / FPS for name, at in STARTS.items()}
LENGTH = TOTAL / FPS
out = np.zeros((int(LENGTH * RATE), 2))


def time(seconds): return np.arange(int(seconds * RATE)) / RATE


def put(sound, at, gain=1.0, pan=0.0):
    i = int(at * RATE)
    if i < 0 or i >= len(out): return
    n = min(len(sound), len(out) - i)
    stereo = np.stack([sound[:n] * np.cos((pan + 1) * np.pi / 4), sound[:n] * np.sin((pan + 1) * np.pi / 4)], 1) * gain * 1.4
    out[i:i + n] += stereo


def band(signal, low=None, high=None):
    f = np.fft.rfftfreq(len(signal), 1 / RATE)
    s = np.fft.rfft(signal)
    if low: s *= 1 / (1 + (low / np.maximum(f, 1)) ** 6)
    if high: s *= 1 / (1 + (f / high) ** 6)
    return np.fft.irfft(s, len(signal))


def noise(seconds): return random.uniform(-1, 1, int(seconds * RATE))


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


def scratch(seconds, soft=False):
    t = time(seconds)
    return band(noise(seconds), 1800 if soft else 1100, 6000 if soft else 3600) * (0.45 + 0.55 * np.abs(np.sin(t * 46))) * np.sin(np.pi * t / seconds) ** 0.5 * 0.5


def at(scene, what):
    """When something in a recording is on the screen in the film."""
    return moment(scene, moments[scene][what])


# The two keys that start it.
for f, p in ((34, 0.1), (40, 0.35)): put(thock(), f / FPS, 0.62, p); put(click(0.55), f / FPS, 0.34, p)
for f, p in ((60, 0.1), (61, 0.35)): put(click(0.8), f / FPS, 0.2, p)

for name in moments:
    if "closes" in moments[name]:
        put(whoosh(0.34, up=False), at(name, "closes") - 0.05, 0.85); put(thock(), at(name, "closes") + 0.22, 0.7)
    for t in moments[name].get("clicks", []): put(click(), moment(name, t), 0.6, 0.1)
    for a, b in moments[name].get("typing", []):
        t, end = moment(name, a), moment(name, b)
        while t < end: put(click(0.66 + random.random() * 0.16), t, 0.16, 0.15); t += 0.055 + random.random() * 0.035
    for t, n in moments[name].get("marker", []): put(scratch(n), moment(name, t), 0.42, 0.25)
    for t, n in moments[name].get("pencil", []): put(scratch(n, True), moment(name, t), 0.5, -0.1)
put(whoosh(0.5), at("dinner", "sent"), 0.55)
flight = at("rocket", "flies")
put(band(noise(3.0), 50, 420) * np.sin(np.linspace(0, np.pi, int(3.0 * RATE))) ** 0.7, flight - 0.15, 1.5, -0.2)
put(whoosh(1.6), flight + 0.7, 0.8, 0.3)
# The lid.
put(thock(), start["end"] + 127 / FPS, 1.0)
out *= 0.15 / max(np.percentile(np.abs(out), 99.9), 1e-6)


def load(path):
    """Any sound file, two channels, 48 000 values a second."""
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", str(path), "-ar", str(RATE), "-ac", "2", "-f", "f32le", "-"], capture_output=True, check=True).stdout
    return np.frombuffer(raw, "<f4").reshape(-1, 2).astype(float)


def smooth(signal, seconds):
    size = int(seconds * RATE); window = np.hanning(size); return np.convolve(signal, window / window.sum(), "same")


# The voices. Every line equally loud, and nothing added: no room, no echo.
speech = np.zeros(len(out))
for index, (name, line) in enumerate((n, l) for n, shot in SHOTS.items() for l in shot["lines"]):
    data = load(HERE / f"../out/voice/{index:02d}.wav")[:, 0]
    data = band(data, 80) + 0.14 * band(data, 5200)
    edge = int(0.01 * RATE); data[:edge] *= np.linspace(0, 1, edge); data[-edge * 3:] *= np.linspace(1, 0, edge * 3)
    level = np.sqrt(np.mean(data[np.abs(data) > 0.02] ** 2))
    data *= (0.17 if line["who"] == "you" else 0.15) / level
    # Only the highest peaks are rounded off.
    loud = np.abs(data) > 0.5; data[loud] = np.sign(data[loud]) * (0.5 + 0.3 * np.tanh((np.abs(data[loud]) - 0.5) / 0.3))
    i = int((start[name] + line["at"] / FPS) * RATE); n = min(len(data), len(speech) - i); speech[i:i + n] += data[:n]
talking = np.clip(smooth((np.abs(speech) > 0.015).astype(float), 0.34) * 1.6, 0, 1)

# The band. How loud each one is, what's left of its sound (from, to), and where it sits.
BAND = {"keys": (0.050, 110, 4200, 0.0), "bass": (0.062, 40, 1100, 0.0), "guitar": (0.020, 240, 6500, -0.45), "marimba": (0.026, 260, 7000, 0.4),
        "kick": (0.060, 38, 2600, 0.0), "snap": (0.018, 350, 9000, 0.12), "shaker": (0.0075, 3500, 12000, 0.35)}
music, send = np.zeros_like(out), np.zeros_like(out)
for name, (level, low, high, side) in BAND.items():
    sound = load(HERE / f"../out/music/{name}.wav")[:len(out)]
    sound = np.pad(sound, ((0, len(out) - len(sound)), (0, 0)))
    sound = np.stack([band(sound[:, c], low, high) for c in (0, 1)], 1)
    strong = np.abs(sound).max(1); sound *= level / np.sqrt(np.mean(sound[strong > strong.max() * 0.08] ** 2))
    if name in ("keys", "bass"): sound = np.tanh(sound * 5) / 5
    sound *= np.array([np.cos((side + 1) * np.pi / 4), np.sin((side + 1) * np.pi / 4)]) * 1.414
    if name == "kick": pump = 1 - 0.42 * np.clip(smooth(np.abs(sound).max(1), 0.09) / 0.055, 0, 1)
    music += sound
    if name not in ("kick", "bass"): send += sound
music *= pump[:, None] * 0.35 + 0.65
# A small room for the band alone, so it sounds like people in one place.
tail = time(0.7)
for side in range(2):
    impulse = band(random.normal(size=len(tail)), 300, 5000) * np.exp(-tail * 9); impulse /= np.sqrt(np.sum(impulse ** 2))
    size = len(out) + len(impulse); music[:, side] += 0.20 * np.fft.irfft(np.fft.rfft(send[:, side], size) * np.fft.rfft(impulse, size), size)[:len(out)]
# While somebody talks, everything else steps back.
music *= (1 - 0.52 * talking)[:, None]
out *= (1 - 0.5 * talking)[:, None]
print(f"voices {20 * np.log10(np.sqrt(np.mean(speech[np.abs(speech) > 0.01] ** 2))):.1f} dB, band under them {20 * np.log10(np.sqrt(np.mean(music[talking > 0.9] ** 2))):.1f} dB, alone {20 * np.log10(np.sqrt(np.mean(music[talking < 0.1] ** 2))):.1f} dB")
if "--voices" in sys.argv: music *= 0; out *= 0
out += music + speech[:, None]
# As loud as other films: single hits are held back a little, so everything else can be louder.
out *= 1.55
over = np.abs(out).max(1); hold = np.minimum(1, 0.76 / np.maximum(over, 1e-9))
width = int(0.004 * RATE); lowest = np.min(np.stack([np.roll(hold, k) for k in range(-width, width + 1, 24)]), 0)
out *= np.minimum(smooth(lowest, 0.006), hold)[:, None]
n = int(0.6 * RATE); out[-n:] *= np.linspace(1, 0, n)[:, None] ** 1.5
with wave.open(sys.argv[1], "wb") as file:
    file.setnchannels(2)
    file.setsampwidth(2)
    file.setframerate(RATE)
    file.writeframes((out * 32767).astype("<i2").tobytes())
print(f"{LENGTH:.1f} s, starts {', '.join(f'{k} {v:.2f}' for k, v in start.items())}")
